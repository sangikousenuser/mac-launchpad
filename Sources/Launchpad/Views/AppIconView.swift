import AppKit
import SwiftUI

struct ItemFrameGeometry: Equatable {
    let cellFrame: CGRect
    let iconFrame: CGRect
}

struct ItemFramePreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [String: ItemFrameGeometry] = [:]

    static func reduce(value: inout [String: ItemFrameGeometry], nextValue: () -> [String: ItemFrameGeometry]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct FolderAppFramePreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: [String: CGRect] = [:]

    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct FolderPanelFramePreferenceKey: PreferenceKey {
    nonisolated(unsafe) static var defaultValue: CGRect = .zero

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}

struct VisualEffectView: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode
    var state: NSVisualEffectView.State = .active
    var forceDarkAppearance: Bool = true

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = state
        if forceDarkAppearance {
            view.appearance = NSAppearance(named: .darkAqua)
        }
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
        nsView.state = state
        if forceDarkAppearance {
            nsView.appearance = NSAppearance(named: .darkAqua)
        } else {
            nsView.appearance = nil
        }
    }
}

struct AppIconImageView: View {
    let path: String
    let size: CGFloat

    var body: some View {
        // Baked icon bitmap includes subtle padding for its pre-rendered shadow, so expand slightly to match visual size
        let visualSize = size * 1.14
        Image(nsImage: AppIconCache.shared.icon(for: path))
            .resizable()
            .interpolation(.medium)
            .aspectRatio(contentMode: .fit)
            .frame(width: visualSize, height: visualSize)
    }
}

struct FolderPreviewIconView: View {
    let folder: FolderEntry
    let size: CGFloat
    var isDropTarget: Bool = false

    var body: some View {
        let cornerRadius = size * 0.22
        let padding = size * 0.11
        let spacing = size * 0.055
        let miniSize = (size - padding * 2 - spacing * 2) / 3.0
        let previewApps = Array(folder.apps.prefix(9))

        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDropTarget ? 0.36 : 0.24),
                            Color.white.opacity(isDropTarget ? 0.22 : 0.13)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            Color.white.opacity(isDropTarget ? 0.85 : 0.34),
                            lineWidth: isDropTarget ? 2.0 : 1.0
                        )
                )

            LazyVGrid(
                columns: Array(repeating: GridItem(.fixed(miniSize), spacing: spacing), count: 3),
                spacing: spacing
            ) {
                ForEach(0..<9, id: \.self) { index in
                    if index < previewApps.count {
                        Image(nsImage: AppIconCache.shared.icon(for: previewApps[index].path))
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: miniSize * 1.12, height: miniSize * 1.12)
                            .frame(width: miniSize, height: miniSize)
                    } else {
                        Color.clear.frame(width: miniSize, height: miniSize)
                    }
                }
            }
            .padding(padding)
        }
        .frame(width: size, height: size)
        .scaleEffect(isDropTarget ? 1.12 : 1.0)
        .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isDropTarget)
    }
}

struct LaunchpadItemTile: View {
    let item: LaunchpadItem
    let iconSize: CGFloat
    let isWiggleMode: Bool
    let isDraggingSelf: Bool
    let isFolderDropTarget: Bool
    let isKeyboardSelected: Bool
    let pagesCount: Int
    let foldersOnAllPages: [FolderEntry]

    let onTap: () -> Void
    let onHideApp: ((AppEntry) -> Void)?
    let onRevealInFinder: ((AppEntry) -> Void)?
    let onMoveToNewFolder: ((AppEntry) -> Void)?
    let onAddToFolder: ((AppEntry, UUID) -> Void)?
    let onUngroupFolder: ((UUID) -> Void)?
    let onMoveToPage: ((Int) -> Void)?
    let onToggleWiggle: () -> Void

    @State private var isHovered = false
    @State private var wigglePhase = false

    var body: some View {
        VStack(spacing: 8) {
            ZStack {
                // iOS-style expanding frosted folder creation box when another app overlaps this icon
                if isFolderDropTarget, item.appEntry != nil {
                    RoundedRectangle(cornerRadius: iconSize * 0.25, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.36),
                                    Color.white.opacity(0.18)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: iconSize * 0.25, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.92), lineWidth: 2.2)
                        )
                        .shadow(color: .white.opacity(0.28), radius: 14)
                        .frame(width: iconSize * 1.24, height: iconSize * 1.24)
                        .transition(.scale(scale: 0.72).combined(with: .opacity))
                }

                iconGraphic
                    .scaleEffect(
                        isFolderDropTarget && item.appEntry != nil
                            ? 0.74
                            : (isKeyboardSelected ? 1.06 : (isHovered ? 1.04 : 1.0))
                    )
                    .animation(.spring(response: 0.22, dampingFraction: 0.72), value: isFolderDropTarget)
                    .overlay(
                        Group {
                            if isKeyboardSelected {
                                RoundedRectangle(cornerRadius: iconSize * 0.24, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.9), lineWidth: 2.5)
                                    .padding(-5)
                            }
                        }
                    )
            }
            .overlay(alignment: .topLeading) {
                if isWiggleMode, let app = item.appEntry {
                    Button {
                        onHideApp?(app)
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.black.opacity(0.85))
                            .frame(width: 22, height: 22)
                            .background(Circle().fill(Color.white.opacity(0.9)))
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain)
                    .offset(x: -4, y: -4)
                    .help("Launchpadから非表示")
                }
            }
            .frame(width: iconSize * 1.14, height: iconSize * 1.14)
            .rotationEffect(.degrees(isWiggleMode ? (wigglePhase ? 1.8 : -1.8) : 0))
            .animation(
                isWiggleMode
                    ? .easeInOut(duration: 0.13).repeatForever(autoreverses: true)
                    : .default,
                value: wigglePhase
            )

            Text(item.displayName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.65), radius: 1, x: 0, y: 1)
                .frame(width: max(iconSize + 36, 118), height: 34, alignment: .top)
        }
        .opacity(isDraggingSelf ? 0.08 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .onAppear {
            if isWiggleMode {
                wigglePhase = true
            }
        }
        .onChange(of: isWiggleMode) { _, active in
            wigglePhase = active
        }
        .onTapGesture {
            if !isWiggleMode {
                onTap()
            }
        }
        .contextMenu {
            contextMenuContent
        }
    }

    @ViewBuilder
    private var iconGraphic: some View {
        switch item {
        case .app(let app):
            AppIconImageView(path: app.path, size: iconSize)
        case .folder(let folder):
            FolderPreviewIconView(folder: folder, size: iconSize, isDropTarget: isFolderDropTarget)
        }
    }

    @ViewBuilder
    private var contextMenuContent: some View {
        switch item {
        case .app(let app):
            Button("開く") { onTap() }
            if let onRevealInFinder {
                Button("Finderで表示") { onRevealInFinder(app) }
            }
            Divider()
            if let onMoveToNewFolder {
                Button("新規フォルダに入れる") { onMoveToNewFolder(app) }
            }
            if !foldersOnAllPages.isEmpty, let onAddToFolder {
                Menu("フォルダに移動") {
                    ForEach(foldersOnAllPages) { folder in
                        Button(folder.name) {
                            onAddToFolder(app, folder.id)
                        }
                    }
                }
            }
            if let onMoveToPage {
                Menu("ページを移動") {
                    ForEach(0..<pagesCount, id: \.self) { p in
                        Button("ページ \(p + 1)") { onMoveToPage(p) }
                    }
                    Divider()
                    Button("新しいページへ") { onMoveToPage(pagesCount) }
                }
            }
            Divider()
            Button(isWiggleMode ? "並べ替えを終了" : "並べ替えモード") { onToggleWiggle() }
            if let onHideApp {
                Button("Launchpadから非表示", role: .destructive) { onHideApp(app) }
            }

        case .folder(let folder):
            Button("開く") { onTap() }
            if let onUngroupFolder {
                Button("フォルダを解除") { onUngroupFolder(folder.id) }
            }
            if let onMoveToPage {
                Menu("ページを移動") {
                    ForEach(0..<pagesCount, id: \.self) { p in
                        Button("ページ \(p + 1)") { onMoveToPage(p) }
                    }
                    Divider()
                    Button("新しいページへ") { onMoveToPage(pagesCount) }
                }
            }
            Divider()
            Button(isWiggleMode ? "並べ替えを終了" : "並べ替えモード") { onToggleWiggle() }
        }
    }
}

struct FloatingDragPreviewView: View {
    let item: LaunchpadItem
    let iconSize: CGFloat
    @ObservedObject var dragPosition: DragPositionState

    var body: some View {
        ZStack {
            switch item {
            case .app(let app):
                AppIconImageView(path: app.path, size: iconSize)
            case .folder(let folder):
                FolderPreviewIconView(folder: folder, size: iconSize)
            }
        }
        .overlay(alignment: .bottom) {
            Text(item.displayName)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .lineLimit(1)
                .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                .fixedSize()
                .offset(y: 22)
        }
        .scaleEffect(1.12)
        .position(dragPosition.location)
        .allowsHitTesting(false)
    }
}
