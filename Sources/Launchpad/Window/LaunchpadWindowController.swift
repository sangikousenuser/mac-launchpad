import AppKit
import QuartzCore
import SwiftUI

final class LaunchpadPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class LaunchpadWindowController: NSObject {
    private let store: LaunchpadStore
    private let wallpaperService: WallpaperService
    private let gestureManager: TrackpadGestureManager
    private let updateService: UpdateService
    private var window: LaunchpadPanel?
    private nonisolated(unsafe) var keyMonitor: Any?
    private nonisolated(unsafe) var scrollMonitor: Any?
    private nonisolated(unsafe) var resignKeyObserver: Any?
    private nonisolated(unsafe) var workspaceActivateObserver: Any?

    private(set) var isVisible: Bool = false
    private var isAnimating: Bool = false
    private var previousApp: NSRunningApplication?
    private var lastToggleTime: Date = .distantPast

    // Scroll / Trackpad swipe state
    private var isTrackingSwipe: Bool = false
    private var swipeAccumulatedX: CGFloat = 0
    private var lastWheelFlipTime: Date = .distantPast

    init(
        store: LaunchpadStore,
        wallpaperService: WallpaperService,
        gestureManager: TrackpadGestureManager,
        updateService: UpdateService
    ) {
        self.store = store
        self.wallpaperService = wallpaperService
        self.gestureManager = gestureManager
        self.updateService = updateService
        super.init()
        setupWindow()
        installWindowObservers()
    }

    private func setupWindow() {
        let initialScreen = activeMouseScreen() ?? NSScreen.main
        store.topSafeInset = computeTopSafeInset(for: initialScreen)
        let initialFrame = initialScreen?.frame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let panel = LaunchpadPanel(
            contentRect: initialFrame,
            styleMask: [.borderless, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.worksWhenModal = true
        // Float above normal apps, full-screen Spaces, and Dock (level 20),
        // while staying at mainMenuWindow (level 24) so Spotlight and system overlays are never covered.
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = false
        panel.acceptsMouseMovedEvents = true

        let rootView = LaunchpadRootView(
            store: store,
            wallpaperService: wallpaperService,
            gestureManager: gestureManager,
            updateService: updateService
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = NSRect(origin: .zero, size: initialFrame.size)
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.allowedTouchTypes = [.indirect]
        hostingView.wantsRestingTouches = false
        panel.contentView = hostingView
        panel.layoutIfNeeded()

        self.window = panel
    }

    func toggle() {
        let now = Date()
        guard now.timeIntervalSince(lastToggleTime) > 0.16 else { return }
        lastToggleTime = now

        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    func show() {
        guard let window, !isAnimating else { return }
        if isVisible {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Remember the active app underneath so we can hand focus right back on dismiss
        if let front = NSWorkspace.shared.frontmostApplication,
           front.bundleIdentifier != Bundle.main.bundleIdentifier {
            previousApp = front
        }

        let screen = activeMouseScreen() ?? NSScreen.main
        store.topSafeInset = computeTopSafeInset(for: screen)
        if let screen, window.frame != screen.frame {
            window.setFrame(screen.frame, display: false)
        }

        if store.settings.backgroundStyle == .wallpaperBlur {
            wallpaperService.refresh(for: screen, blurRadius: store.settings.backgroundBlurRadius)
        }
        store.swipeState.offset = 0

        isVisible = true
        isAnimating = true
        lastToggleTime = Date()

        window.alphaValue = 0
        if let layer = window.contentView?.layer {
            let bounds = layer.bounds
            layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            layer.position = CGPoint(x: bounds.midX, y: bounds.midY)
            layer.transform = CATransform3DMakeScale(1.025, 1.025, 1.0)
        }

        window.orderFrontRegardless()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        installEventMonitors()
        store.searchFocusRequestID &+= 1

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            window.animator().alphaValue = 1.0
            if let layer = window.contentView?.layer {
                let anim = CABasicAnimation(keyPath: "transform")
                anim.fromValue = layer.transform
                anim.toValue = CATransform3DIdentity
                anim.duration = 0.16
                anim.timingFunction = CAMediaTimingFunction(name: .easeOut)
                layer.transform = CATransform3DIdentity
                layer.add(anim, forKey: "openScale")
            }
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                self?.isAnimating = false
            }
        })
    }

    func hide(animated: Bool = true, restorePreviousApp: Bool = true) {
        guard let window, isVisible, !isAnimating else { return }
        isVisible = false
        removeEventMonitors()

        let appToRestore = restorePreviousApp ? previousApp : nil
        previousApp = nil

        if !animated {
            window.orderOut(nil)
            store.resetTransientState()
            appToRestore?.activate()
            return
        }

        isAnimating = true
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.13
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            window.animator().alphaValue = 0.0
            if let layer = window.contentView?.layer {
                let targetTransform = CATransform3DMakeScale(1.02, 1.02, 1.0)
                let anim = CABasicAnimation(keyPath: "transform")
                anim.fromValue = layer.transform
                anim.toValue = targetTransform
                anim.duration = 0.13
                anim.timingFunction = CAMediaTimingFunction(name: .easeIn)
                layer.transform = targetTransform
                layer.add(anim, forKey: "closeScale")
            }
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.window?.orderOut(nil)
                self.window?.contentView?.layer?.transform = CATransform3DIdentity
                self.store.resetTransientState()
                self.isAnimating = false
                appToRestore?.activate()
            }
        })
    }

    func refreshWallpaper() {
        guard store.settings.backgroundStyle == .wallpaperBlur else { return }
        let screen = window?.screen ?? activeMouseScreen() ?? NSScreen.main
        wallpaperService.refresh(for: screen, blurRadius: store.settings.backgroundBlurRadius)
    }

    private func activeMouseScreen() -> NSScreen? {
        let mouseLocation = NSEvent.mouseLocation
        return NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
    }

    /// Returns the exact top safe inset (MacBook hardware notch or menu bar height)
    /// so the centered search bar never overlaps the notch.
    private func computeTopSafeInset(for screen: NSScreen?) -> CGFloat {
        guard let screen else { return 38 }
        let notchInset = screen.safeAreaInsets.top
        let menuBarHeight = max(0, screen.frame.maxY - screen.visibleFrame.maxY)
        return max(notchInset, menuBarHeight)
    }

    // MARK: - Observers & Event Monitors (Keyboard + Trackpad Swipe)

    private func installWindowObservers() {
        if let window {
            resignKeyObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.isVisible,
                          !self.isAnimating,
                          !self.store.isSettingsOpen,
                          self.store.settings.closeOnResignActive else {
                        return
                    }
                    // Dismiss immediately when Spotlight or another system overlay takes key focus
                    self.hide(animated: true, restorePreviousApp: false)
                }
            }
        }

        workspaceActivateObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let activatedBundleID = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            Task { @MainActor [weak self] in
                guard let self,
                      self.isVisible,
                      activatedBundleID != Bundle.main.bundleIdentifier,
                      self.store.settings.closeOnResignActive else {
                    return
                }
                self.hide(animated: true, restorePreviousApp: false)
            }
        }
    }

    private func installEventMonitors() {
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self else { return event }
                return self.handleKeyDown(event)
            }
        }

        if scrollMonitor == nil {
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self else { return event }
                return self.handleScrollWheel(event)
            }
        }
    }

    private func removeEventMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        guard isVisible else { return event }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let keyCode = event.keyCode
        let isEditingText = (window?.firstResponder is NSTextView)
        let hasMarkedIME = (window?.firstResponder as? NSTextView)?.hasMarkedText() ?? false

        if hasMarkedIME {
            return event
        }

        // If user invokes Spotlight (Cmd+Space / Opt+Cmd+Space) while Launchpad is open,
        // dismiss Launchpad immediately and pass the shortcut straight through to macOS.
        if keyCode == 49 && flags.contains(.command) {
            hide(animated: true, restorePreviousApp: false)
            return event
        }

        // Cmd+, -> toggle settings
        if flags == .command && keyCode == 43 {
            withAnimation(.easeOut(duration: 0.16)) {
                store.isSettingsOpen.toggle()
            }
            return nil
        }

        // Cmd+R -> refresh apps
        if flags == .command && keyCode == 15 {
            store.refreshApps()
            return nil
        }

        // Escape
        if keyCode == 53 {
            if store.isSettingsOpen {
                withAnimation(.easeOut(duration: 0.16)) { store.isSettingsOpen = false }
            } else if store.openFolderID != nil {
                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { store.closeOpenFolder() }
            } else if !store.searchText.isEmpty {
                store.searchText = ""
            } else if store.isWiggleMode {
                withAnimation(.easeOut(duration: 0.16)) { store.isWiggleMode = false }
            } else {
                hide(restorePreviousApp: true)
            }
            return nil
        }

        if store.isSettingsOpen || store.openFolderID != nil {
            return event
        }

        // Search results keyboard navigation
        if store.isSearching {
            let count = store.filteredApps.count
            switch keyCode {
            case 36, 76: // Return / Enter
                store.launchSelectedSearchResult()
                return nil
            case 123: // Left
                if count > 0 {
                    store.selectedSearchIndex = max(0, store.selectedSearchIndex - 1)
                }
                return nil
            case 124: // Right
                if count > 0 {
                    store.selectedSearchIndex = min(count - 1, store.selectedSearchIndex + 1)
                }
                return nil
            case 125: // Down
                if count > 0 {
                    store.selectedSearchIndex = min(count - 1, store.selectedSearchIndex + store.settings.columns)
                }
                return nil
            case 126: // Up
                if count > 0 {
                    store.selectedSearchIndex = max(0, store.selectedSearchIndex - store.settings.columns)
                }
                return nil
            case 51: // Backspace when search field isn't focused
                if !isEditingText && !store.searchText.isEmpty {
                    store.searchText.removeLast()
                    return nil
                }
                return event
            default:
                break
            }
        } else {
            // Not searching: Left / Right arrows switch pages
            if keyCode == 123 || keyCode == 116 {
                store.previousPage()
                return nil
            }
            if keyCode == 124 || keyCode == 121 {
                store.nextPage()
                return nil
            }
        }

        // Type-anywhere to search when no TextField is focused
        if !isEditingText,
           flags.isDisjoint(with: [.command, .control, .option]),
           let chars = event.characters,
           !chars.isEmpty,
           chars.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) }) {
            store.searchText.append(chars)
            return nil
        }

        return event
    }

    private func handleScrollWheel(_ event: NSEvent) -> NSEvent? {
        guard isVisible,
              !store.isSearching,
              !store.isSettingsOpen,
              store.openFolderID == nil,
              store.draggingItem == nil else {
            return event
        }

        let pageWidth = window?.frame.width ?? 1440

        if event.hasPreciseScrollingDeltas {
            if event.momentumPhase != [] {
                return nil
            }

            if event.phase == .began {
                isTrackingSwipe = true
                swipeAccumulatedX = 0
            }

            let dx = event.scrollingDeltaX
            let dy = event.scrollingDeltaY

            if event.phase == .changed || (event.phase == [] && abs(dx) > 0) {
                if !isTrackingSwipe && abs(dx) > abs(dy) {
                    isTrackingSwipe = true
                    swipeAccumulatedX = 0
                }
                if isTrackingSwipe {
                    let delta = abs(dx) >= abs(dy) * 0.5 ? dx : 0
                    swipeAccumulatedX += delta

                    var effectiveOffset = swipeAccumulatedX
                    if (store.currentPage == 0 && effectiveOffset > 0)
                        || (store.currentPage == store.pages.count - 1 && effectiveOffset < 0) {
                        effectiveOffset *= 0.25
                    }
                    // Direct 120Hz update to isolated SwipeState — zero SwiftUI grid re-evaluation!
                    store.swipeState.offset = effectiveOffset
                }
            }

            if event.phase == .ended || event.phase == .cancelled {
                if isTrackingSwipe {
                    let threshold = min(130, pageWidth * 0.09)
                    if swipeAccumulatedX < -threshold && store.currentPage < store.pages.count - 1 {
                        store.goToPage(store.currentPage + 1)
                    } else if swipeAccumulatedX > threshold && store.currentPage > 0 {
                        store.goToPage(store.currentPage - 1)
                    } else {
                        withAnimation(.interpolatingSpring(stiffness: 300, damping: 30)) {
                            store.swipeState.offset = 0
                        }
                    }
                    isTrackingSwipe = false
                    swipeAccumulatedX = 0
                }
            }
            return nil
        } else {
            let now = Date()
            guard now.timeIntervalSince(lastWheelFlipTime) > 0.26 else { return nil }
            let delta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
                ? event.scrollingDeltaX
                : event.scrollingDeltaY
            if delta < -1.0 {
                store.nextPage()
                lastWheelFlipTime = now
            } else if delta > 1.0 {
                store.previousPage()
                lastWheelFlipTime = now
            }
            return nil
        }
    }

    deinit {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
        }
        if let resignKeyObserver {
            NotificationCenter.default.removeObserver(resignKeyObserver)
        }
        if let workspaceActivateObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(workspaceActivateObserver)
        }
    }
}
