import AppKit
import Carbon
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var store: LaunchpadStore!
    private var wallpaperService: WallpaperService!
    private var gestureManager: TrackpadGestureManager!
    private var updateService: UpdateService!
    private var windowController: LaunchpadWindowController!
    private var hotkeyManager: HotkeyManager!
    private var statusItem: NSStatusItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Accessory policy (paired with LSUIElement=true in Info.plist):
        // - No running indicator dot under the Dock icon (just like classic macOS Launchpad)
        // - Does not appear in Cmd+Tab or steal the menu bar
        // - Floats cleanly over any active app or Full-Screen Space without switching Spaces
        NSApp.setActivationPolicy(.accessory)

        store = LaunchpadStore()
        wallpaperService = WallpaperService()
        gestureManager = TrackpadGestureManager()
        updateService = UpdateService()
        windowController = LaunchpadWindowController(
            store: store,
            wallpaperService: wallpaperService,
            gestureManager: gestureManager,
            updateService: updateService
        )
        hotkeyManager = HotkeyManager()

        gestureManager.onPinchIn = { [weak self] in
            self?.windowController.show()
        }
        gestureManager.onPinchOut = { [weak self] in
            self?.windowController.hide(restorePreviousApp: true)
        }

        store.onDismissRequested = { [weak self] restorePrevious in
            self?.windowController.hide(restorePreviousApp: restorePrevious)
        }

        store.onSettingsChanged = { [weak self] settings in
            self?.applySettings(settings)
        }

        applySettings(store.settings)

        // When launched automatically as a macOS Login Item, stay quietly in the background
        // ready for Dock clicks, trackpad pinch, or global hotkey instead of popping open.
        if !wasLaunchedAsLoginItem(notification) {
            windowController.show()
        }
    }

    private func wasLaunchedAsLoginItem(_ notification: Notification) -> Bool {
        if CommandLine.arguments.contains("--background") {
            return true
        }
        if let event = NSAppleEventManager.shared().currentAppleEvent,
           event.eventID == AEEventID(kAEOpenApplication),
           let propData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)),
           propData.enumCodeValue == DescType(keyAELaunchedAsLogInItem) {
            return true
        }
        if let isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool,
           !isDefaultLaunch {
            return true
        }
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // Clicking the Dock icon toggles Launchpad open/closed while keeping no Dock running dot
        windowController.toggle()
        return false
    }

    func applicationDidResignActive(_ notification: Notification) {
        if store.settings.closeOnResignActive && windowController.isVisible {
            windowController.hide(animated: true, restorePreviousApp: false)
        }
    }

    private func applySettings(_ settings: LaunchpadSettings) {
        hotkeyManager.register(preset: settings.hotkey) { [weak self] in
            self?.windowController.toggle()
        }

        gestureManager.configure(
            enabled: settings.trackpadGestureEnabled,
            mode: settings.trackpadPinchMode,
            sensitivity: settings.gestureSensitivity
        )

        updateService.configureAutoCheck(enabled: settings.autoCheckUpdates)

        windowController.refreshWallpaper()

        if settings.showMenuBarIcon {
            setupStatusItemIfNeeded()
        } else if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
    }

    private func setupStatusItemIfNeeded() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.image = NSImage(systemSymbolName: "square.grid.3x3.fill", accessibilityDescription: "Launchpad")
            button.image?.isTemplate = true
        }

        let menu = NSMenu()
        let toggleItem = NSMenuItem(title: "Launchpad を表示 / 非表示", action: #selector(toggleLaunchpad), keyEquivalent: "")
        toggleItem.target = self
        menu.addItem(toggleItem)

        let refreshItem = NSMenuItem(title: "アプリ一覧を更新", action: #selector(refreshApps), keyEquivalent: "")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let permItem = NSMenuItem(title: "トラックパッドジェスチャー権限を開く...", action: #selector(openGesturePermission), keyEquivalent: "")
        permItem.target = self
        menu.addItem(permItem)

        let updateItem = NSMenuItem(title: "アップデートを確認...", action: #selector(checkUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(title: "設定...", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Launchpad を終了", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        item.menu = menu
        statusItem = item
    }

    @objc private func toggleLaunchpad() {
        windowController.toggle()
    }

    @objc private func refreshApps() {
        store.refreshApps()
    }

    @objc private func openGesturePermission() {
        gestureManager.requestPermissionAndOpenSettings()
    }

    @objc private func checkUpdates() {
        windowController.show()
        store.isSettingsOpen = true
        Task { @MainActor in
            await updateService.checkForUpdates(userInitiated: true)
        }
    }

    @objc private func openSettings() {
        windowController.show()
        store.isSettingsOpen = true
    }

    @objc private func quitApp() {
        NSApp.terminate(nil)
    }
}
