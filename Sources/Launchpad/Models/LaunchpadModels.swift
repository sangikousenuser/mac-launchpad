import Foundation
import Carbon

struct AppEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: String          // Stable identifier (bundleID if unique, else normalized path)
    let bundleID: String?
    var path: String
    var name: String        // Localized display name (e.g., "計算機")
    var englishName: String // Canonical / filename without .app (e.g., "Calculator")
    var isUtility: Bool

    var url: URL {
        URL(fileURLWithPath: path)
    }

    func matches(query: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return true }
        if name.localizedCaseInsensitiveContains(q) { return true }
        if englishName.localizedCaseInsensitiveContains(q) { return true }
        if let bundleID, bundleID.localizedCaseInsensitiveContains(q) { return true }
        // Hiragana / Katakana insensitive match
        let normalizedQuery = q.applyingTransform(.hiraganaToKatakana, reverse: false) ?? q
        let normalizedName = name.applyingTransform(.hiraganaToKatakana, reverse: false) ?? name
        if normalizedName.localizedCaseInsensitiveContains(normalizedQuery) { return true }
        return false
    }
}

struct FolderEntry: Identifiable, Codable, Equatable, Hashable, Sendable {
    let id: UUID
    var name: String
    var apps: [AppEntry]

    init(id: UUID = UUID(), name: String, apps: [AppEntry]) {
        self.id = id
        self.name = name
        self.apps = apps
    }
}

enum LaunchpadItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    case app(AppEntry)
    case folder(FolderEntry)

    var id: String {
        switch self {
        case .app(let app):
            return "app:\(app.id)"
        case .folder(let folder):
            return "folder:\(folder.id.uuidString)"
        }
    }

    var displayName: String {
        switch self {
        case .app(let app): return app.name
        case .folder(let folder): return folder.name
        }
    }

    var appEntry: AppEntry? {
        if case .app(let app) = self { return app }
        return nil
    }

    var folderEntry: FolderEntry? {
        if case .folder(let folder) = self { return folder }
        return nil
    }
}

enum BackgroundStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case wallpaperBlur = "wallpaperBlur"
    case frostedGlass = "frostedGlass"
    case darkGlass = "darkGlass"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .frostedGlass: return "すりガラス（アプリの上に重ねる）"
        case .wallpaperBlur: return "壁紙ぼかし（クラシック）"
        case .darkGlass: return "ダーク透過"
        }
    }
}

enum HotkeyPreset: String, Codable, CaseIterable, Identifiable, Sendable {
    case controlOptionL = "controlOptionL"
    case commandShiftL = "commandShiftL"
    case f4 = "f4"
    case optionSpace = "optionSpace"
    case none = "none"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .controlOptionL: return "⌃⌥ L（推奨）"
        case .commandShiftL: return "⌘⇧ L"
        case .f4: return "F4"
        case .optionSpace: return "⌥ Space（Spotlight等と競合注意）"
        case .none: return "なし"
        }
    }

    var keyCode: UInt32? {
        switch self {
        case .optionSpace: return UInt32(kVK_Space)
        case .controlOptionL: return UInt32(kVK_ANSI_L)
        case .commandShiftL: return UInt32(kVK_ANSI_L)
        case .f4: return UInt32(kVK_F4)
        case .none: return nil
        }
    }

    var modifiers: UInt32 {
        switch self {
        case .optionSpace: return UInt32(optionKey)
        case .controlOptionL: return UInt32(controlKey | optionKey)
        case .commandShiftL: return UInt32(cmdKey | shiftKey)
        case .f4: return 0
        case .none: return 0
        }
    }
}

enum TrackpadPinchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case fourOrFiveFingers = "fourOrFive"
    case fourFingersOnly = "fourOnly"
    case fiveFingersOnly = "fiveOnly"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fourOrFiveFingers: return "4本指・5本指ピンチ（本家と同じ）"
        case .fourFingersOnly: return "4本指ピンチのみ"
        case .fiveFingersOnly: return "5本指ピンチのみ"
        }
    }

    var minFingers: Int {
        switch self {
        case .fourOrFiveFingers, .fourFingersOnly: return 4
        case .fiveFingersOnly: return 5
        }
    }

    var maxFingers: Int {
        switch self {
        case .fourOrFiveFingers, .fiveFingersOnly: return 5
        case .fourFingersOnly: return 4
        }
    }
}

enum GestureSensitivity: String, Codable, CaseIterable, Identifiable, Sendable {
    case low = "low"
    case medium = "medium"
    case high = "high"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .low: return "低（しっかりつまむ）"
        case .medium: return "標準"
        case .high: return "高（軽くつまむ）"
        }
    }

    var relativeThreshold: CGFloat {
        switch self {
        case .low: return 0.27
        case .medium: return 0.20
        case .high: return 0.14
        }
    }

    var absoluteThreshold: CGFloat {
        switch self {
        case .low: return 0.065
        case .medium: return 0.045
        case .high: return 0.030
        }
    }
}

struct LaunchpadSettings: Codable, Equatable, Sendable {
    var columns: Int = 7
    var rows: Int = 5
    var iconSize: Double = 88
    var backgroundStyle: BackgroundStyle = .frostedGlass
    var backgroundBlurRadius: Double = 28
    var backgroundDimOpacity: Double = 0.22
    var hotkey: HotkeyPreset = .controlOptionL
    var trackpadGestureEnabled: Bool = true
    var trackpadPinchMode: TrackpadPinchMode = .fourOrFiveFingers
    var gestureSensitivity: GestureSensitivity = .medium
    var autoCheckUpdates: Bool = true
    var showMenuBarIcon: Bool = true
    var hideOnClickOutside: Bool = true
    var closeOnResignActive: Bool = true

    var itemsPerPage: Int {
        max(1, columns * rows)
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        columns = try c.decodeIfPresent(Int.self, forKey: .columns) ?? 7
        rows = try c.decodeIfPresent(Int.self, forKey: .rows) ?? 5
        iconSize = try c.decodeIfPresent(Double.self, forKey: .iconSize) ?? 88
        backgroundStyle = try c.decodeIfPresent(BackgroundStyle.self, forKey: .backgroundStyle) ?? .frostedGlass
        backgroundBlurRadius = try c.decodeIfPresent(Double.self, forKey: .backgroundBlurRadius) ?? 28
        backgroundDimOpacity = try c.decodeIfPresent(Double.self, forKey: .backgroundDimOpacity) ?? 0.22
        hotkey = try c.decodeIfPresent(HotkeyPreset.self, forKey: .hotkey) ?? .controlOptionL
        trackpadGestureEnabled = try c.decodeIfPresent(Bool.self, forKey: .trackpadGestureEnabled) ?? true
        trackpadPinchMode = try c.decodeIfPresent(TrackpadPinchMode.self, forKey: .trackpadPinchMode) ?? .fourOrFiveFingers
        gestureSensitivity = try c.decodeIfPresent(GestureSensitivity.self, forKey: .gestureSensitivity) ?? .medium
        autoCheckUpdates = try c.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? true
        showMenuBarIcon = try c.decodeIfPresent(Bool.self, forKey: .showMenuBarIcon) ?? true
        hideOnClickOutside = try c.decodeIfPresent(Bool.self, forKey: .hideOnClickOutside) ?? true
        closeOnResignActive = try c.decodeIfPresent(Bool.self, forKey: .closeOnResignActive) ?? true
    }
}

struct PersistedLaunchpadState: Codable, Sendable {
    var version: Int = 3
    var pages: [[LaunchpadItem]]
    var hiddenAppIDs: [String]
    var settings: LaunchpadSettings
}
