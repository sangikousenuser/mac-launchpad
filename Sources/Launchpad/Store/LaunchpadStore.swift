import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class SwipeState: ObservableObject {
    @Published var offset: CGFloat = 0
}

@MainActor
final class DragPositionState: ObservableObject {
    @Published var location: CGPoint = .zero
}

@MainActor
final class LaunchpadStore: ObservableObject {
    @Published var pages: [[LaunchpadItem]] = [[]]
    @Published var currentPage: Int = 0

    // Isolated high-frequency motion states so 120Hz trackpad swipes & drags never re-render the whole view tree
    let swipeState = SwipeState()
    let dragPosition = DragPositionState()

    @Published var searchText: String = "" {
        didSet {
            if searchText != oldValue {
                selectedSearchIndex = 0
                if !searchText.isEmpty {
                    openFolderID = nil
                }
            }
        }
    }
    @Published var selectedSearchIndex: Int = 0
    @Published var openFolderID: UUID? = nil
    @Published var isWiggleMode: Bool = false
    @Published var isSettingsOpen: Bool = false
    @Published var searchFocusRequestID: Int = 0
    @Published var topSafeInset: CGFloat = 38
    @Published var settings: LaunchpadSettings = LaunchpadSettings()
    @Published var hiddenAppIDs: Set<String> = []
    @Published private(set) var allDiscoveredApps: [AppEntry] = []

    // Drag & Drop State
    @Published var draggingItem: LaunchpadItem? = nil
    @Published var draggingFromFolderID: UUID? = nil
    @Published var hoverFolderTargetID: String? = nil
    private var dragGrabOffset: CGSize = .zero

    var onDismissRequested: ((Bool) -> Void)?
    var onSettingsChanged: ((LaunchpadSettings) -> Void)?

    private let discoveryService = AppDiscoveryService()
    private var watcher: DirectoryWatcher?
    private var edgeFlipTask: Task<Void, Never>?
    private var edgeFlipDirection: Int = 0
    private var lastReorderTime: Date = .distantPast
    private var lastDragEndTime: Date = .distantPast
    private var pendingReorderTargetID: String? = nil
    private var pendingReorderStartTime: Date = .distantPast

    private let stateURL: URL

    init() {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let folder = appSupport.appendingPathComponent("MacLaunchpad", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.stateURL = folder.appendingPathComponent("state.json")

        loadInitialState()
        setupWatcher()
    }

    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var allVisibleApps: [AppEntry] {
        var result: [AppEntry] = []
        for page in pages {
            for item in page {
                switch item {
                case .app(let app):
                    result.append(app)
                case .folder(let folder):
                    result.append(contentsOf: folder.apps)
                }
            }
        }
        return result
    }

    var filteredApps: [AppEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return [] }
        return allVisibleApps
            .filter { $0.matches(query: query) }
            .sorted { lhs, rhs in
                let lPrefix = lhs.name.localizedLowercase.hasPrefix(query.localizedLowercase)
                    || lhs.englishName.localizedLowercase.hasPrefix(query.localizedLowercase)
                let rPrefix = rhs.name.localizedLowercase.hasPrefix(query.localizedLowercase)
                    || rhs.englishName.localizedLowercase.hasPrefix(query.localizedLowercase)
                if lPrefix != rPrefix { return lPrefix }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    var openFolder: FolderEntry? {
        guard let openFolderID else { return nil }
        for page in pages {
            for item in page {
                if case .folder(let folder) = item, folder.id == openFolderID {
                    return folder
                }
            }
        }
        return nil
    }

    var hiddenApps: [AppEntry] {
        allDiscoveredApps
            .filter { hiddenAppIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Loading & Syncing

    private func loadInitialState() {
        let discovered = discoveryService.discoverApps()
        self.allDiscoveredApps = discovered
        AppIconCache.shared.preload(apps: discovered)

        if let data = try? Data(contentsOf: stateURL),
           let saved = try? JSONDecoder().decode(PersistedLaunchpadState.self, from: data) {
            var loadedSettings = saved.settings
            if saved.version < 2 {
                loadedSettings.backgroundStyle = .frostedGlass
                loadedSettings.backgroundDimOpacity = 0.22
            }
            if saved.version < 3 && loadedSettings.hotkey == .optionSpace {
                loadedSettings.hotkey = .controlOptionL
            }
            self.settings = loadedSettings
            self.hiddenAppIDs = Set(saved.hiddenAppIDs)
            self.pages = reconcilePages(saved.pages, with: discovered)
            if saved.version < 3 {
                saveState()
            }
        } else {
            self.pages = buildDefaultLayout(from: discovered)
            saveState()
        }

        cleanupEmptyPages()
        currentPage = min(currentPage, max(0, pages.count - 1))
    }

    func refreshApps() {
        let service = discoveryService
        Task.detached(priority: .userInitiated) {
            let discovered = service.discoverApps()
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.allDiscoveredApps = discovered
                AppIconCache.shared.preload(apps: discovered)
                self.pages = self.reconcilePages(self.pages, with: discovered)
                self.cleanupEmptyPages()
                self.saveState()
            }
        }
    }

    private func setupWatcher() {
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        let paths = ["/Applications", "/System/Applications", homeApps]
        watcher = DirectoryWatcher(paths: paths) { [weak self] in
            Task { @MainActor [weak self] in
                self?.refreshApps()
            }
        }
    }

    private func buildDefaultLayout(from apps: [AppEntry]) -> [[LaunchpadItem]] {
        let visibleApps = apps.filter { !hiddenAppIDs.contains($0.id) }

        // Classic Apple core app priority order on page 1
        let preferredOrder: [String] = [
            "com.apple.Safari",
            "com.apple.AppStore",
            "com.apple.systempreferences",
            "com.apple.mail",
            "com.apple.MobileSMS",
            "com.apple.Maps",
            "com.apple.Photos",
            "com.apple.FaceTime",
            "com.apple.iCal",
            "com.apple.AddressBook",
            "com.apple.reminders",
            "com.apple.Notes",
            "com.apple.freeform",
            "com.apple.TV",
            "com.apple.Music",
            "com.apple.podcasts",
            "com.apple.iBooksX",
            "com.apple.weather",
            "com.apple.clock",
            "com.apple.calculator",
            "com.apple.Preview",
            "com.apple.TextEdit",
            "com.apple.QuickTimePlayerX",
            "com.apple.shortcuts",
            "com.apple.Passwords",
            "com.apple.VoiceMemos",
            "com.apple.findmy",
            "com.apple.Home",
            "com.apple.stocks"
        ]
        let orderMap = Dictionary(uniqueKeysWithValues: preferredOrder.enumerated().map { ($1, $0) })

        let utilityApps = visibleApps
            .filter { $0.isUtility }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let mainApps = visibleApps
            .filter { !$0.isUtility }
            .sorted { lhs, rhs in
                let lRank = lhs.bundleID.flatMap { orderMap[$0] }
                let rRank = rhs.bundleID.flatMap { orderMap[$0] }
                switch (lRank, rRank) {
                case let (l?, r?): return l < r
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil):
                    let lSys = lhs.path.hasPrefix("/System/")
                    let rSys = rhs.path.hasPrefix("/System/")
                    if lSys != rSys { return lSys }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            }

        var items: [LaunchpadItem] = mainApps.map { .app($0) }
        if !utilityApps.isEmpty {
            let otherFolder = FolderEntry(name: "その他", apps: utilityApps)
            // Place "その他" folder at end of page 1 (or right after system apps) like classic Launchpad
            let insertIndex = min(items.count, max(0, settings.itemsPerPage - 1))
            items.insert(.folder(otherFolder), at: insertIndex)
        }

        return paginate(items: items, perPage: settings.itemsPerPage)
    }

    private func reconcilePages(_ existingPages: [[LaunchpadItem]], with discovered: [AppEntry]) -> [[LaunchpadItem]] {
        let appByID = Dictionary(uniqueKeysWithValues: discovered.map { ($0.id, $0) })
        var accountedIDs = Set<String>()
        var updatedPages: [[LaunchpadItem]] = []

        for page in existingPages {
            var newPage: [LaunchpadItem] = []
            for item in page {
                switch item {
                case .app(let oldApp):
                    if let fresh = appByID[oldApp.id], !hiddenAppIDs.contains(fresh.id) {
                        newPage.append(.app(fresh))
                        accountedIDs.insert(fresh.id)
                    }
                case .folder(var folder):
                    folder.apps = folder.apps.compactMap { oldApp in
                        guard let fresh = appByID[oldApp.id], !hiddenAppIDs.contains(fresh.id) else {
                            return nil
                        }
                        accountedIDs.insert(fresh.id)
                        return fresh
                    }
                    if !folder.apps.isEmpty {
                        newPage.append(.folder(folder))
                    }
                }
            }
            if !newPage.isEmpty {
                updatedPages.append(newPage)
            }
        }

        // Newly installed apps go onto the last page with space (or new page)
        let newApps = discovered
            .filter { !accountedIDs.contains($0.id) && !hiddenAppIDs.contains($0.id) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        if updatedPages.isEmpty {
            updatedPages = [[]]
        }

        let capacity = settings.itemsPerPage
        for app in newApps {
            if let lastCount = updatedPages.last?.count, lastCount < capacity {
                updatedPages[updatedPages.count - 1].append(.app(app))
            } else {
                updatedPages.append([.app(app)])
            }
        }

        return updatedPages.isEmpty ? [[]] : updatedPages
    }

    private func paginate(items: [LaunchpadItem], perPage: Int) -> [[LaunchpadItem]] {
        guard !items.isEmpty else { return [[]] }
        let cap = max(1, perPage)
        var result: [[LaunchpadItem]] = []
        var idx = 0
        while idx < items.count {
            let end = min(idx + cap, items.count)
            result.append(Array(items[idx..<end]))
            idx = end
        }
        return result
    }

    func saveState() {
        let state = PersistedLaunchpadState(
            pages: pages,
            hiddenAppIDs: Array(hiddenAppIDs),
            settings: settings
        )
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: stateURL, options: .atomic)
        }
    }

    // MARK: - Settings & Layout Actions

    func updateSettings(_ mutate: (inout LaunchpadSettings) -> Void) {
        let oldPerPage = settings.itemsPerPage
        mutate(&settings)
        if settings.itemsPerPage != oldPerPage {
            reflowPages()
        }
        saveState()
        onSettingsChanged?(settings)
    }

    func reflowPages() {
        let allItems = pages.flatMap { $0 }
        pages = paginate(items: allItems, perPage: settings.itemsPerPage)
        currentPage = min(currentPage, max(0, pages.count - 1))
    }

    func resetLayout() {
        openFolderID = nil
        isWiggleMode = false
        hiddenAppIDs.removeAll()
        pages = buildDefaultLayout(from: allDiscoveredApps)
        currentPage = 0
        saveState()
    }

    // MARK: - Navigation & Opening

    func resetTransientState() {
        searchText = ""
        selectedSearchIndex = 0
        openFolderID = nil
        isWiggleMode = false
        isSettingsOpen = false
        swipeState.offset = 0
        cancelDrag()
    }

    func goToPage(_ index: Int, animated: Bool = true) {
        let clamped = max(0, min(index, pages.count - 1))
        if animated {
            withAnimation(.interpolatingSpring(stiffness: 290, damping: 30)) {
                currentPage = clamped
                swipeState.offset = 0
            }
        } else {
            currentPage = clamped
            swipeState.offset = 0
        }
    }

    func nextPage() {
        if currentPage < pages.count - 1 {
            goToPage(currentPage + 1)
        }
    }

    func previousPage() {
        if currentPage > 0 {
            goToPage(currentPage - 1)
        }
    }

    func launchApp(_ app: AppEntry) {
        // Never accidentally launch an app on the release frame of a drag gesture
        if draggingItem != nil || Date().timeIntervalSince(lastDragEndTime) < 0.18 {
            return
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        onDismissRequested?(false)
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
    }

    func launchSelectedSearchResult() {
        let results = filteredApps
        guard !results.isEmpty else { return }
        let idx = max(0, min(selectedSearchIndex, results.count - 1))
        launchApp(results[idx])
    }

    func revealInFinder(_ app: AppEntry) {
        onDismissRequested?(false)
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
    }

    // MARK: - Hide / Unhide

    func hideApp(_ app: AppEntry) {
        hiddenAppIDs.insert(app.id)
        for p in pages.indices {
            pages[p].removeAll { item in
                if case .app(let a) = item { return a.id == app.id }
                return false
            }
            for i in pages[p].indices {
                if case .folder(var folder) = pages[p][i] {
                    folder.apps.removeAll { $0.id == app.id }
                    if folder.apps.isEmpty {
                        pages[p][i] = .folder(folder)
                    } else {
                        pages[p][i] = .folder(folder)
                    }
                }
            }
            pages[p].removeAll { item in
                if case .folder(let f) = item { return f.apps.isEmpty }
                return false
            }
        }
        if openFolderID != nil, openFolder == nil {
            openFolderID = nil
        }
        cleanupEmptyPages()
        saveState()
    }

    func unhideApp(id: String) {
        hiddenAppIDs.remove(id)
        if let app = allDiscoveredApps.first(where: { $0.id == id }) {
            appendItem(.app(app), toPage: max(0, pages.count - 1))
        }
        saveState()
    }

    // MARK: - Folder Operations

    func renameFolder(id: UUID, newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "名称未設定フォルダ" : trimmed
        for p in pages.indices {
            for i in pages[p].indices {
                if case .folder(var folder) = pages[p][i], folder.id == id {
                    folder.name = finalName
                    pages[p][i] = .folder(folder)
                    saveState()
                    return
                }
            }
        }
    }

    func ungroupFolder(id: UUID) {
        for p in pages.indices {
            if let idx = pages[p].firstIndex(where: { $0.folderEntry?.id == id }),
               case .folder(let folder) = pages[p][idx] {
                pages[p].remove(at: idx)
                let unwrapped = folder.apps.map { LaunchpadItem.app($0) }
                pages[p].insert(contentsOf: unwrapped, at: idx)
                enforcePageCapacity(startingFrom: p)
                if openFolderID == id {
                    openFolderID = nil
                }
                cleanupEmptyPages()
                saveState()
                return
            }
        }
    }

    func removeAppFromFolder(appID: String, folderID: UUID, insertAtPage targetPage: Int? = nil) {
        for p in pages.indices {
            guard let fIdx = pages[p].firstIndex(where: { $0.folderEntry?.id == folderID }),
                  case .folder(var folder) = pages[p][fIdx],
                  let appIdx = folder.apps.firstIndex(where: { $0.id == appID }) else {
                continue
            }

            let removedApp = folder.apps.remove(at: appIdx)

            if folder.apps.isEmpty {
                pages[p].remove(at: fIdx)
                if openFolderID == folderID { openFolderID = nil }
            } else {
                pages[p][fIdx] = .folder(folder)
            }

            let destPage = max(0, min(targetPage ?? p, pages.count - 1))
            appendItem(.app(removedApp), toPage: destPage)
            cleanupEmptyPages()
            saveState()
            return
        }
    }

    @discardableResult
    func createFolder(from appA: AppEntry, and appB: AppEntry, replacingTargetID targetItemID: String) -> UUID? {
        // Remove dragged app (appA) from wherever it is
        removeItem(withID: "app:\(appA.id)")

        // Replace target app (appB) with a new folder containing [appB, appA]
        for p in pages.indices {
            if let idx = pages[p].firstIndex(where: { $0.id == targetItemID }) {
                let folder = FolderEntry(name: suggestFolderName(for: [appB, appA]), apps: [appB, appA])
                pages[p][idx] = .folder(folder)
                cleanupEmptyPages()
                saveState()
                return folder.id
            }
        }
        return nil
    }

    func createEmptyFolderOnCurrentPage() {
        let pageIdx = max(0, min(currentPage, max(0, pages.count - 1)))
        let folder = FolderEntry(name: "新規フォルダ", apps: [])
        if pages.isEmpty { pages = [[]] }
        pages[pageIdx].insert(.folder(folder), at: 0)
        enforcePageCapacity(startingFrom: pageIdx)
        openFolderID = folder.id
        saveState()
    }

    func closeOpenFolder() {
        if let folderID = openFolderID {
            // Clean up empty folder if user created one and closed without adding apps
            for p in pages.indices {
                pages[p].removeAll { item in
                    if case .folder(let f) = item, f.id == folderID {
                        return f.apps.isEmpty
                    }
                    return false
                }
            }
            openFolderID = nil
            cleanupEmptyPages()
            saveState()
        }
    }

    func addApp(_ app: AppEntry, toFolder folderID: UUID) {
        // Remove from main grid or any other folder first
        removeAppEverywhere(appID: app.id, exceptFolderID: folderID)
        for p in pages.indices {
            if let idx = pages[p].firstIndex(where: { $0.folderEntry?.id == folderID }),
               case .folder(var folder) = pages[p][idx] {
                if !folder.apps.contains(where: { $0.id == app.id }) {
                    folder.apps.append(app)
                }
                pages[p][idx] = .folder(folder)
                cleanupEmptyPages()
                saveState()
                return
            }
        }
    }

    private func removeAppEverywhere(appID: String, exceptFolderID: UUID) {
        removeItem(withID: "app:\(appID)")
        for p in pages.indices {
            for i in pages[p].indices {
                if case .folder(var f) = pages[p][i], f.id != exceptFolderID {
                    f.apps.removeAll { $0.id == appID }
                    pages[p][i] = .folder(f)
                }
            }
            pages[p].removeAll { item in
                if case .folder(let f) = item, f.id != exceptFolderID {
                    return f.apps.isEmpty
                }
                return false
            }
        }
    }

    func moveItemToNewFolder(_ app: AppEntry) {
        for p in pages.indices {
            if let idx = pages[p].firstIndex(where: { $0.id == "app:\(app.id)" }) {
                let folder = FolderEntry(name: suggestFolderName(for: [app]), apps: [app])
                pages[p][idx] = .folder(folder)
                openFolderID = folder.id
                saveState()
                return
            }
        }
    }

    func moveItem(withID itemID: String, toPage targetPage: Int) {
        guard let item = removeItem(withID: itemID) else { return }
        while pages.count <= targetPage {
            pages.append([])
        }
        appendItem(item, toPage: targetPage)
        cleanupEmptyPages()
        goToPage(min(targetPage, pages.count - 1))
        saveState()
    }

    func reorderAppInFolder(folderID: UUID, draggedAppID: String, targetAppID: String) {
        guard draggedAppID != targetAppID else { return }
        for p in pages.indices {
            if let fIdx = pages[p].firstIndex(where: { $0.folderEntry?.id == folderID }),
               case .folder(var folder) = pages[p][fIdx],
               let fromIdx = folder.apps.firstIndex(where: { $0.id == draggedAppID }),
               let toIdx = folder.apps.firstIndex(where: { $0.id == targetAppID }) {
                withAnimation(.spring(response: 0.25, dampingFraction: 0.82)) {
                    let moved = folder.apps.remove(at: fromIdx)
                    folder.apps.insert(moved, at: toIdx)
                    pages[p][fIdx] = .folder(folder)
                }
                saveState()
                return
            }
        }
    }

    // MARK: - Drag & Drop Engine (iOS-style overlap folder creation + dwell reorder)

    func beginDrag(
        item: LaunchpadItem,
        fromFolderID: UUID? = nil,
        globalLocation: CGPoint,
        rootFrame: CGRect,
        grabOffset: CGSize = .zero
    ) {
        draggingItem = item
        draggingFromFolderID = fromFolderID
        dragGrabOffset = grabOffset
        dragPosition.location = CGPoint(
            x: globalLocation.x - rootFrame.minX + grabOffset.width,
            y: globalLocation.y - rootFrame.minY + grabOffset.height
        )
        hoverFolderTargetID = nil
        pendingReorderTargetID = nil
    }

    func updateDragOnMainGrid(
        globalLocation: CGPoint,
        rootFrame: CGRect,
        itemGeometries: [String: ItemFrameGeometry]
    ) {
        guard let dragged = draggingItem else { return }

        let localPos = CGPoint(
            x: globalLocation.x - rootFrame.minX + dragGrabOffset.width,
            y: globalLocation.y - rootFrame.minY + dragGrabOffset.height
        )
        dragPosition.location = localPos

        let draggedCenter = CGPoint(
            x: globalLocation.x + dragGrabOffset.width,
            y: globalLocation.y + dragGrabOffset.height
        )

        // 1. Check screen edges for auto page flip
        let edgeMargin: CGFloat = 72
        if localPos.x < edgeMargin && currentPage > 0 {
            scheduleEdgeFlip(direction: -1)
        } else if localPos.x > rootFrame.width - edgeMargin {
            let canCreateNext = currentPage == pages.count - 1 && (pages[safe: currentPage]?.count ?? 0) > 1
            if currentPage < pages.count - 1 || canCreateNext {
                scheduleEdgeFlip(direction: 1)
            } else {
                cancelEdgeFlip()
            }
        } else {
            cancelEdgeFlip()
        }

        // 2. Hit test against current page icon/cell geometries (all in .global coordinates)
        var bestFolderTarget: (id: String, dist: CGFloat)? = nil
        var reorderTargetID: String? = nil

        for (itemID, geom) in itemGeometries {
            if itemID == dragged.id { continue }

            let iconCenter = CGPoint(x: geom.iconFrame.midX, y: geom.iconFrame.midY)
            let dist = hypot(draggedCenter.x - iconCenter.x, draggedCenter.y - iconCenter.y)
            let mergeRadius = max(geom.iconFrame.width * 0.65, 52)

            if dragged.appEntry != nil && dist <= mergeRadius {
                if bestFolderTarget == nil || dist < bestFolderTarget!.dist {
                    bestFolderTarget = (itemID, dist)
                }
            } else if geom.cellFrame.contains(draggedCenter) {
                reorderTargetID = itemID
            }
        }

        let foundFolderTarget = bestFolderTarget?.id
        if hoverFolderTargetID != foundFolderTarget {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.78)) {
                hoverFolderTargetID = foundFolderTarget
            }
        }

        // 3. Reorder only when NOT overlapping an icon's folder-merge radius, and after brief dwell
        if foundFolderTarget == nil, let targetID = reorderTargetID {
            let now = Date()
            if pendingReorderTargetID != targetID {
                pendingReorderTargetID = targetID
                pendingReorderStartTime = now
            } else if now.timeIntervalSince(pendingReorderStartTime) >= 0.13,
                      now.timeIntervalSince(lastReorderTime) > 0.22 {
                moveDraggedItem(dragged.id, toPositionOf: targetID, onPage: currentPage)
                lastReorderTime = now
                pendingReorderTargetID = nil
            }
        } else {
            pendingReorderTargetID = nil
        }
    }

    func updateDragInFolder(
        globalLocation: CGPoint,
        rootFrame: CGRect,
        folderPanelFrame: CGRect,
        appFrames: [String: CGRect]
    ) {
        guard let dragged = draggingItem,
              let app = dragged.appEntry,
              let folderID = draggingFromFolderID else { return }

        dragPosition.location = CGPoint(
            x: globalLocation.x - rootFrame.minX + dragGrabOffset.width,
            y: globalLocation.y - rootFrame.minY + dragGrabOffset.height
        )

        // If dragged clearly outside the folder box, pop the app out onto the main grid and continue dragging seamlessly!
        let expandedPanel = folderPanelFrame.insetBy(dx: -24, dy: -24)
        if folderPanelFrame != .zero && !expandedPanel.contains(globalLocation) {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                removeAppFromFolder(appID: app.id, folderID: folderID, insertAtPage: currentPage)
                openFolderID = nil
                draggingFromFolderID = nil
            }
            return
        }

        // Otherwise reorder inside folder
        if Date().timeIntervalSince(lastReorderTime) > 0.15 {
            for (targetAppID, frame) in appFrames {
                if targetAppID != app.id && frame.contains(globalLocation) {
                    reorderAppInFolder(folderID: folderID, draggedAppID: app.id, targetAppID: targetAppID)
                    lastReorderTime = Date()
                    break
                }
            }
        }
    }

    func endDrag() {
        cancelEdgeFlip()
        pendingReorderTargetID = nil
        lastDragEndTime = Date()

        if let dragged = draggingItem,
           let draggedApp = dragged.appEntry,
           let targetID = hoverFolderTargetID,
           draggingFromFolderID == nil {
            // Find target item on current page
            if let targetItem = pages[safe: currentPage]?.first(where: { $0.id == targetID }) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                    switch targetItem {
                    case .app(let targetApp):
                        if let newFolderID = createFolder(from: draggedApp, and: targetApp, replacingTargetID: targetID) {
                            // Open newly created folder immediately like classic macOS Launchpad so user can rename it
                            openFolderID = newFolderID
                        }
                    case .folder(let targetFolder):
                        addApp(draggedApp, toFolder: targetFolder.id)
                    }
                }
            }
        }

        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
            draggingItem = nil
            draggingFromFolderID = nil
            hoverFolderTargetID = nil
        }
        cleanupEmptyPages()
        saveState()
    }

    func cancelDrag() {
        cancelEdgeFlip()
        pendingReorderTargetID = nil
        draggingItem = nil
        draggingFromFolderID = nil
        hoverFolderTargetID = nil
    }

    private func scheduleEdgeFlip(direction: Int) {
        if edgeFlipDirection == direction && edgeFlipTask != nil { return }
        cancelEdgeFlip()
        edgeFlipDirection = direction
        edgeFlipTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 550_000_000)
            guard let self, !Task.isCancelled, let dragged = self.draggingItem else { return }
            let nextIdx = self.currentPage + direction
            guard nextIdx >= 0 else { return }

            if nextIdx >= self.pages.count {
                self.pages.append([])
            }

            if let moved = self.removeItem(withID: dragged.id) {
                self.appendItem(moved, toPage: nextIdx)
            }
            self.goToPage(nextIdx)
            self.edgeFlipDirection = 0
            self.edgeFlipTask = nil
        }
    }

    private func cancelEdgeFlip() {
        edgeFlipTask?.cancel()
        edgeFlipTask = nil
        edgeFlipDirection = 0
    }

    private func moveDraggedItem(_ draggedID: String, toPositionOf targetID: String, onPage pageIndex: Int) {
        guard pages.indices.contains(pageIndex),
              let fromIdx = pages[pageIndex].firstIndex(where: { $0.id == draggedID }),
              let toIdx = pages[pageIndex].firstIndex(where: { $0.id == targetID }),
              fromIdx != toIdx else {
            return
        }

        withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
            let item = pages[pageIndex].remove(at: fromIdx)
            pages[pageIndex].insert(item, at: toIdx)
        }
    }

    // MARK: - Helpers

    @discardableResult
    private func removeItem(withID itemID: String) -> LaunchpadItem? {
        for p in pages.indices {
            if let idx = pages[p].firstIndex(where: { $0.id == itemID }) {
                return pages[p].remove(at: idx)
            }
        }
        return nil
    }

    private func appendItem(_ item: LaunchpadItem, toPage pageIndex: Int) {
        let idx = max(0, min(pageIndex, max(0, pages.count - 1)))
        if pages.isEmpty { pages = [[]] }
        pages[idx].append(item)
        enforcePageCapacity(startingFrom: idx)
    }

    private func enforcePageCapacity(startingFrom startPage: Int) {
        let capacity = settings.itemsPerPage
        var p = startPage
        while p < pages.count {
            if pages[p].count > capacity {
                let overflow = pages[p].removeLast()
                if p + 1 >= pages.count {
                    pages.append([overflow])
                } else {
                    pages[p + 1].insert(overflow, at: 0)
                }
            }
            p += 1
        }
    }

    private func cleanupEmptyPages() {
        // Don't remove empty page while actively dragging onto it
        if draggingItem != nil { return }
        pages.removeAll { $0.isEmpty }
        if pages.isEmpty {
            pages = [[]]
        }
        if currentPage >= pages.count {
            currentPage = max(0, pages.count - 1)
        }
    }

    private func suggestFolderName(for apps: [AppEntry]) -> String {
        if apps.allSatisfy({ $0.isUtility }) {
            return "ユーティリティ"
        }
        if apps.allSatisfy({ ($0.bundleID ?? "").hasPrefix("com.adobe.") }) {
            return "Adobe"
        }
        if apps.allSatisfy({ ($0.bundleID ?? "").hasPrefix("com.microsoft.") }) {
            return "Microsoft"
        }
        return "フォルダ"
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
