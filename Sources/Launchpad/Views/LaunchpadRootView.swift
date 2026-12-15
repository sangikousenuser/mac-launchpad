import SwiftUI

struct LaunchpadRootView: View {
    @ObservedObject var store: LaunchpadStore
    @ObservedObject var wallpaperService: WallpaperService
    @ObservedObject var gestureManager: TrackpadGestureManager
    @ObservedObject var updateService: UpdateService

    @State private var itemGeometries: [String: ItemFrameGeometry] = [:]
    @State private var folderAppFrames: [String: CGRect] = [:]
    @State private var folderPanelFrame: CGRect = .zero
    @State private var didCheckDragStart: Bool = false
    @State private var topToolbarHovered = false
    @FocusState private var isSearchFocused: Bool

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // 1. Background layer (frosted overlay over active apps, or blurred wallpaper)
                backgroundLayer(size: geo.size)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        handleBackgroundTap()
                    }

                // 2. Main Launchpad Content
                VStack(spacing: 0) {
                    // Top Bar: Centered Search + Subtle Top-Right Controls
                    ZStack {
                        searchBar
                        HStack {
                            if store.isWiggleMode {
                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) {
                                        store.isWiggleMode = false
                                    }
                                } label: {
                                    Label("完了", systemImage: "checkmark")
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.white.opacity(0.24)))
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, 28)
                            } else if let release = updateService.availableRelease {
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) {
                                        store.isSettingsOpen = true
                                    }
                                } label: {
                                    Label("アップデート v\(release.cleanVersion)", systemImage: "arrow.down.circle.fill")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(Capsule().fill(Color.blue.opacity(0.75)))
                                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.38), lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, 28)
                            }
                            Spacer()
                            topRightControls
                                .padding(.trailing, 28)
                        }
                    }
                    .padding(.top, max(24, store.topSafeInset + 18))
                    .padding(.bottom, 16)

                    // Grid Content (Search Results vs Windowed 120fps Paged Grid)
                    if store.isSearching {
                        searchResultsView(size: geo.size)
                    } else {
                        pagedGridSection(size: geo.size)
                    }

                    // Bottom Page Dots (or live folder-creation hint pill during drag)
                    if !store.isSearching {
                        ZStack {
                            pageIndicatorBar
                                .opacity(store.hoverFolderTargetID == nil ? 1 : 0)

                            if let targetID = store.hoverFolderTargetID,
                               let target = store.pages[safe: store.currentPage]?.first(where: { $0.id == targetID }) {
                                Label(
                                    target.folderEntry != nil ? "ドロップして「\(target.displayName)」に追加" : "ドロップしてフォルダを作成",
                                    systemImage: "folder.badge.plus"
                                )
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 7)
                                .background(Capsule().fill(Color.white.opacity(0.24)))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.42), lineWidth: 1))
                                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                            }
                        }
                        .padding(.top, 8)
                        .padding(.bottom, 30)
                    } else {
                        Spacer().frame(height: 36)
                    }
                }
                .opacity(store.openFolder != nil ? 0.25 : 1.0)
                .scaleEffect(store.openFolder != nil ? 0.96 : 1.0)
                .animation(.easeOut(duration: 0.20), value: store.openFolder != nil)

                // 3. Open Folder Modal Overlay
                if let folder = store.openFolder {
                    FolderOverlayView(store: store, folder: folder, rootSize: geo.size)
                        .transition(.opacity.combined(with: .scale(scale: 0.93)))
                        .zIndex(20)
                }

                // 4. Floating Dragged Icon Layer (isolated from grid updates for 120fps drag!)
                if let dragged = store.draggingItem {
                    FloatingDragPreviewView(
                        item: dragged,
                        iconSize: store.settings.iconSize,
                        dragPosition: store.dragPosition
                    )
                    .zIndex(40)
                }

                // 5. Settings Overlay
                if store.isSettingsOpen {
                    SettingsView(store: store, gestureManager: gestureManager, updateService: updateService)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        .zIndex(50)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .simultaneousGesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
                    .onChanged { value in
                        handleRootDragChanged(value: value, rootFrame: geo.frame(in: .global))
                    }
                    .onEnded { _ in
                        didCheckDragStart = false
                        if store.draggingItem != nil {
                            store.endDrag()
                        }
                    }
            )
            .onPreferenceChange(ItemFramePreferenceKey.self) { geoms in
                itemGeometries = geoms
            }
            .onPreferenceChange(FolderAppFramePreferenceKey.self) { frames in
                folderAppFrames = frames
            }
            .onPreferenceChange(FolderPanelFramePreferenceKey.self) { frame in
                folderPanelFrame = frame
            }
            .onChange(of: store.searchFocusRequestID) { _, _ in
                if store.openFolderID == nil && !store.isSettingsOpen {
                    isSearchFocused = true
                }
            }
            .onChange(of: store.openFolderID) { _, newValue in
                if newValue != nil {
                    isSearchFocused = false
                }
            }
            .onChange(of: store.isSettingsOpen) { _, isOpen in
                if isOpen {
                    isSearchFocused = false
                }
            }
        }
        .ignoresSafeArea()
    }

    // MARK: - Background

    @ViewBuilder
    private func backgroundLayer(size: CGSize) -> some View {
        ZStack {
            switch store.settings.backgroundStyle {
            case .frostedGlass:
                VisualEffectView(material: .fullScreenUI, blendingMode: .behindWindow, forceDarkAppearance: true)
                Color.black.opacity(store.settings.backgroundDimOpacity)

            case .wallpaperBlur:
                if let wp = wallpaperService.blurredWallpaper {
                    Image(nsImage: wp)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size.width, height: size.height)
                        .clipped()
                } else {
                    VisualEffectView(material: .fullScreenUI, blendingMode: .behindWindow, forceDarkAppearance: true)
                }
                Color.black.opacity(store.settings.backgroundDimOpacity)

            case .darkGlass:
                VisualEffectView(material: .hudWindow, blendingMode: .behindWindow, forceDarkAppearance: true)
                Color.black.opacity(min(0.85, store.settings.backgroundDimOpacity + 0.34))
            }
        }
    }

    // MARK: - Top Search Bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(.white.opacity(0.75))

            TextField("", text: $store.searchText, prompt: Text("検索").foregroundColor(.white.opacity(0.6)))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundColor(.white)
                .focused($isSearchFocused)
                .onSubmit {
                    store.launchSelectedSearchResult()
                }

            if !store.searchText.isEmpty {
                Button {
                    store.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13.5))
                        .foregroundColor(.white.opacity(0.65))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(width: 260, height: 32)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.white.opacity(0.14))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private var topRightControls: some View {
        HStack(spacing: 10) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    store.createEmptyFolderOnCurrentPage()
                }
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("新規フォルダを作成")

            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    store.isWiggleMode.toggle()
                }
            } label: {
                Image(systemName: store.isWiggleMode ? "checkmark.circle.fill" : "square.and.pencil")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(store.isWiggleMode ? 1.0 : 0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(store.isWiggleMode ? 0.28 : 0.14)))
            }
            .buttonStyle(.plain)
            .help("並べ替え・非表示モード")

            Button {
                withAnimation(.easeOut(duration: 0.18)) {
                    store.isSettingsOpen = true
                }
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Color.white.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("Launchpad 設定 (⌘,)")
        }
        .opacity(topToolbarHovered || store.isWiggleMode ? 1.0 : 0.55)
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                topToolbarHovered = hovering
            }
        }
    }

    // MARK: - Windowed 120fps Paged Main Grid

    private func pagedGridSection(size: CGSize) -> some View {
        let foldersOnAllPages = allFolders()
        let horizontalPadding = max(72, size.width * 0.085)

        // Mount only active page + immediate neighbors (at most 3 pages instead of all 7+)
        let lower = max(0, store.currentPage - 1)
        let upper = min(max(0, store.pages.count - 1), store.currentPage + 1)
        let visiblePageIndices = Array(lower...upper)

        return ZStack {
            SwipeOffsetContainer(swipeState: store.swipeState) {
                ZStack {
                    ForEach(visiblePageIndices, id: \.self) { pageIndex in
                        let items = store.pages[safe: pageIndex] ?? []
                        pageView(
                            pageIndex: pageIndex,
                            items: items,
                            size: size,
                            horizontalPadding: horizontalPadding,
                            foldersOnAllPages: foldersOnAllPages
                        )
                        .frame(width: size.width)
                        .offset(x: CGFloat(pageIndex - store.currentPage) * size.width)
                    }
                }
                .frame(width: size.width)
            }

            // Subtle Left / Right page navigation arrows for mouse users
            HStack {
                if store.currentPage > 0 {
                    pageArrowButton(systemName: "chevron.left") {
                        store.previousPage()
                    }
                    .padding(.leading, 18)
                }
                Spacer()
                if store.currentPage < store.pages.count - 1 {
                    pageArrowButton(systemName: "chevron.right") {
                        store.nextPage()
                    }
                    .padding(.trailing, 18)
                }
            }
            .allowsHitTesting(store.draggingItem == nil)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func pageView(
        pageIndex: Int,
        items: [LaunchpadItem],
        size: CGSize,
        horizontalPadding: CGFloat,
        foldersOnAllPages: [FolderEntry]
    ) -> some View {
        let columnsCount = store.settings.columns
        let rowsCount = store.settings.rows
        let availableHeight = max(300, size.height - (max(24, store.topSafeInset + 18) + 148))
        let cellHeight = availableHeight / CGFloat(rowsCount)
        let iconSize = min(store.settings.iconSize, max(54, cellHeight - 54))
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: columnsCount)
        let isCurrentPage = (pageIndex == store.currentPage)

        return VStack(spacing: 0) {
            LazyVGrid(columns: columns, spacing: 0) {
                ForEach(items) { item in
                    let isDraggingSelf = (store.draggingItem?.id == item.id)
                    let isFolderTarget = (store.hoverFolderTargetID == item.id)

                    LaunchpadItemTile(
                        item: item,
                        iconSize: iconSize,
                        isWiggleMode: store.isWiggleMode,
                        isDraggingSelf: isDraggingSelf,
                        isFolderDropTarget: isFolderTarget,
                        isKeyboardSelected: false,
                        pagesCount: store.pages.count,
                        foldersOnAllPages: foldersOnAllPages,
                        onTap: {
                            switch item {
                            case .app(let app):
                                store.launchApp(app)
                            case .folder(let folder):
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                    store.openFolderID = folder.id
                                }
                            }
                        },
                        onHideApp: { app in
                            withAnimation(.easeOut(duration: 0.18)) {
                                store.hideApp(app)
                            }
                        },
                        onRevealInFinder: { app in
                            store.revealInFinder(app)
                        },
                        onMoveToNewFolder: { app in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                store.moveItemToNewFolder(app)
                            }
                        },
                        onAddToFolder: { app, folderID in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                store.addApp(app, toFolder: folderID)
                            }
                        },
                        onUngroupFolder: { folderID in
                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                store.ungroupFolder(id: folderID)
                            }
                        },
                        onMoveToPage: { targetPage in
                            store.moveItem(withID: item.id, toPage: targetPage)
                        },
                        onToggleWiggle: {
                            withAnimation(.easeOut(duration: 0.16)) {
                                store.isWiggleMode.toggle()
                            }
                        }
                    )
                    .frame(height: cellHeight)
                    .background {
                        if isCurrentPage {
                            GeometryReader { proxy in
                                let cell = proxy.frame(in: .global)
                                let iconBoxSize = iconSize * 1.14
                                let totalContentHeight = iconBoxSize + 8 + 34
                                let topOffset = max(0, (cell.height - totalContentHeight) * 0.5)
                                let iconRect = CGRect(
                                    x: cell.midX - iconSize * 0.5,
                                    y: cell.minY + topOffset + (iconBoxSize - iconSize) * 0.5,
                                    width: iconSize,
                                    height: iconSize
                                )
                                Color.clear.preference(
                                    key: ItemFramePreferenceKey.self,
                                    value: [item.id: ItemFrameGeometry(cellFrame: cell, iconFrame: iconRect)]
                                )
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, horizontalPadding)
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            handleBackgroundTap()
        }
    }

    // MARK: - Search Results View

    private func searchResultsView(size: CGSize) -> some View {
        let results = store.filteredApps
        let columnsCount = store.settings.columns
        let horizontalPadding = max(72, size.width * 0.085)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: columnsCount)
        let iconSize = store.settings.iconSize

        return Group {
            if results.isEmpty {
                VStack(spacing: 12) {
                    Spacer()
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 40, weight: .light))
                        .foregroundColor(.white.opacity(0.45))
                    Text("「\(store.searchText)」に一致するアプリがありません")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture {
                    handleBackgroundTap()
                }
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(columns: columns, spacing: 24) {
                        ForEach(Array(results.enumerated()), id: \.element.id) { index, app in
                            LaunchpadItemTile(
                                item: .app(app),
                                iconSize: iconSize,
                                isWiggleMode: false,
                                isDraggingSelf: false,
                                isFolderDropTarget: false,
                                isKeyboardSelected: index == store.selectedSearchIndex,
                                pagesCount: store.pages.count,
                                foldersOnAllPages: [],
                                onTap: { store.launchApp(app) },
                                onHideApp: { store.hideApp($0) },
                                onRevealInFinder: { store.revealInFinder($0) },
                                onMoveToNewFolder: nil,
                                onAddToFolder: nil,
                                onUngroupFolder: nil,
                                onMoveToPage: nil,
                                onToggleWiggle: {}
                            )
                        }
                    }
                    .padding(.horizontal, horizontalPadding)
                    .padding(.top, 16)
                    .padding(.bottom, 40)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Page Indicator & Helpers

    private var pageIndicatorBar: some View {
        HStack(spacing: 10) {
            ForEach(0..<store.pages.count, id: \.self) { idx in
                let isSelected = (idx == store.currentPage)
                Button {
                    store.goToPage(idx)
                } label: {
                    Circle()
                        .fill(Color.white.opacity(isSelected ? 0.95 : 0.38))
                        .frame(width: isSelected ? 9 : 7.5, height: isSelected ? 9 : 7.5)
                        .padding(3)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .animation(.easeOut(duration: 0.16), value: isSelected)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    private func pageArrowButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(.white.opacity(0.6))
                .frame(width: 40, height: 64)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
    }

    private func handleRootDragChanged(value: DragGesture.Value, rootFrame: CGRect) {
        guard !store.isSettingsOpen, !store.isSearching else { return }

        // On first drag frame, hit-test startLocation against visible icons (either inside open folder or on main grid)
        if !didCheckDragStart {
            didCheckDragStart = true
            let start = value.startLocation

            if let openFolder = store.openFolder {
                for app in openFolder.apps {
                    if let frame = folderAppFrames[app.id], frame.contains(start) {
                        let grabOffset = CGSize(width: frame.midX - start.x, height: frame.midY - start.y)
                        store.beginDrag(
                            item: .app(app),
                            fromFolderID: openFolder.id,
                            globalLocation: value.location,
                            rootFrame: rootFrame,
                            grabOffset: grabOffset
                        )
                        break
                    }
                }
            } else if let currentItems = store.pages[safe: store.currentPage] {
                for item in currentItems {
                    if let geom = itemGeometries[item.id], geom.cellFrame.contains(start) {
                        let grabOffset = CGSize(
                            width: geom.iconFrame.midX - start.x,
                            height: geom.iconFrame.midY - start.y
                        )
                        store.beginDrag(
                            item: item,
                            fromFolderID: nil,
                            globalLocation: value.location,
                            rootFrame: rootFrame,
                            grabOffset: grabOffset
                        )
                        break
                    }
                }
            }
        }

        guard store.draggingItem != nil else { return }

        if store.draggingFromFolderID != nil {
            store.updateDragInFolder(
                globalLocation: value.location,
                rootFrame: rootFrame,
                folderPanelFrame: folderPanelFrame,
                appFrames: folderAppFrames
            )
        } else {
            store.updateDragOnMainGrid(
                globalLocation: value.location,
                rootFrame: rootFrame,
                itemGeometries: itemGeometries
            )
        }
    }

    private func handleBackgroundTap() {
        if store.isSettingsOpen {
            store.isSettingsOpen = false
        } else if store.openFolderID != nil {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                store.closeOpenFolder()
            }
        } else if store.isWiggleMode {
            withAnimation(.easeOut(duration: 0.16)) {
                store.isWiggleMode = false
            }
        } else if store.settings.hideOnClickOutside {
            store.onDismissRequested?(true)
        }
    }

    private func allFolders() -> [FolderEntry] {
        store.pages.flatMap { page in
            page.compactMap { $0.folderEntry }
        }
    }
}

/// Tiny isolated wrapper that observes ONLY `SwipeState` so 120Hz trackpad horizontal
/// swipes move the GPU layer directly without re-evaluating LaunchpadRootView or icon grids.
private struct SwipeOffsetContainer<Content: View>: View {
    @ObservedObject var swipeState: SwipeState
    let content: Content

    init(swipeState: SwipeState, @ViewBuilder content: () -> Content) {
        self.swipeState = swipeState
        self.content = content()
    }

    var body: some View {
        content
            .offset(x: swipeState.offset)
    }
}
