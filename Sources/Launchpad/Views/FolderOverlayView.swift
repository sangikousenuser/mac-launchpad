import SwiftUI

struct FolderOverlayView: View {
    @ObservedObject var store: LaunchpadStore
    let folder: FolderEntry
    let rootSize: CGSize

    @State private var folderNameDraft: String = ""
    @State private var isShowingAddPicker: Bool = false
    @State private var pickerSearch: String = ""
    @FocusState private var isTitleFocused: Bool

    var body: some View {
        let panelWidth = min(rootSize.width * 0.72, 740)
        let panelHeight = min(rootSize.height * 0.62, 520)
        let iconSize = min(store.settings.iconSize, 86)
        let columns = Array(repeating: GridItem(.flexible(), spacing: 18), count: 5)

        ZStack {
            // Dimmed backdrop; clicking outside closes folder
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture {
                    commitTitle()
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        store.closeOpenFolder()
                    }
                }

            VStack(spacing: 20) {
                // Editable folder title right above the frosted panel (classic macOS Launchpad)
                TextField("フォルダ名", text: $folderNameDraft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 32, weight: .regular))
                    .foregroundColor(.white)
                    .multilineTextAlignment(.center)
                    .shadow(color: .black.opacity(0.5), radius: 4, y: 1)
                    .focused($isTitleFocused)
                    .onSubmit {
                        commitTitle()
                        isTitleFocused = false
                    }
                    .frame(maxWidth: panelWidth)

                // Frosted glass folder container
                VStack(spacing: 0) {
                    if isShowingAddPicker {
                        addAppsPickerView
                    } else if folder.apps.isEmpty {
                        VStack(spacing: 14) {
                            Spacer()
                            Image(systemName: "folder.badge.plus")
                                .font(.system(size: 40, weight: .light))
                                .foregroundColor(.white.opacity(0.55))
                            Text("このフォルダにアプリを追加してください")
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(.white.opacity(0.8))
                            Button {
                                withAnimation(.easeOut(duration: 0.16)) {
                                    isShowingAddPicker = true
                                }
                            } label: {
                                Label("アプリを選んで追加", systemImage: "plus")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 8)
                                    .background(Capsule().fill(Color.white.opacity(0.22)))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.35), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVGrid(columns: columns, spacing: 22) {
                                ForEach(folder.apps) { app in
                                    let item = LaunchpadItem.app(app)
                                    let isDraggingThis = store.draggingItem?.id == item.id

                                    AppInFolderTile(
                                        app: app,
                                        iconSize: iconSize,
                                        isDraggingSelf: isDraggingThis,
                                        onTap: {
                                            store.launchApp(app)
                                        },
                                        onRemoveFromFolder: {
                                            withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                                store.removeAppFromFolder(appID: app.id, folderID: folder.id)
                                            }
                                        },
                                        onRevealInFinder: {
                                            store.revealInFinder(app)
                                        },
                                        onHide: {
                                            store.hideApp(app)
                                        }
                                    )
                                    .background(
                                        GeometryReader { proxy in
                                            Color.clear.preference(
                                                key: FolderAppFramePreferenceKey.self,
                                                value: [app.id: proxy.frame(in: .global)]
                                            )
                                        }
                                    )
                                }
                            }
                            .padding(.horizontal, 36)
                            .padding(.top, 28)
                            .padding(.bottom, 16)
                        }
                    }

                    // Bottom action bar inside folder
                    Divider().overlay(Color.white.opacity(0.15))
                    HStack(spacing: 12) {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isShowingAddPicker.toggle()
                                pickerSearch = ""
                            }
                        } label: {
                            Label(
                                isShowingAddPicker ? "フォルダに戻る" : "アプリを追加",
                                systemImage: isShowingAddPicker ? "chevron.left" : "plus"
                            )
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(.white.opacity(0.9))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)

                        Spacer()

                        if !isShowingAddPicker && !folder.apps.isEmpty {
                            Text("枠外へドラッグで取り出し")
                                .font(.system(size: 11.5))
                                .foregroundColor(.white.opacity(0.55))
                        }

                        Spacer()

                        if !folder.apps.isEmpty {
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
                                    store.ungroupFolder(id: folder.id)
                                }
                            } label: {
                                Text("フォルダを解除")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white.opacity(0.75))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 6)
                                    .background(Capsule().fill(Color.white.opacity(0.10)))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 12)
                }
                .frame(width: panelWidth, height: panelHeight)
                .background(
                    RoundedRectangle(cornerRadius: 34, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .overlay(
                            RoundedRectangle(cornerRadius: 34, style: .continuous)
                                .fill(Color.white.opacity(0.14))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 34, style: .continuous)
                                .strokeBorder(Color.white.opacity(0.32), lineWidth: 1.2)
                        )
                        .shadow(color: .black.opacity(0.45), radius: 30, y: 12)
                )
                .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                .background(
                    GeometryReader { proxy in
                        Color.clear.preference(
                            key: FolderPanelFramePreferenceKey.self,
                            value: proxy.frame(in: .global)
                        )
                    }
                )
            }
        }
        .onAppear {
            folderNameDraft = folder.name
            if folder.apps.isEmpty {
                isShowingAddPicker = true
            }
        }
        .onChange(of: folder.name) { _, newVal in
            if !isTitleFocused {
                folderNameDraft = newVal
            }
        }
        .onDisappear {
            commitTitle()
        }
    }

    private var addAppsPickerView: some View {
        let folderAppIDs = Set(folder.apps.map(\.id))
        let candidates = store.allVisibleApps
            .filter { app in
                pickerSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || app.matches(query: pickerSearch)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        return VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundColor(.white.opacity(0.65))
                TextField("", text: $pickerSearch, prompt: Text("追加するアプリを検索").foregroundColor(.white.opacity(0.5)))
                    .textFieldStyle(.plain)
                    .foregroundColor(.white)
                    .font(.system(size: 13.5))
                if !pickerSearch.isEmpty {
                    Button { pickerSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.6))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.14)))
            .padding(.horizontal, 24)
            .padding(.top, 20)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(candidates) { app in
                        let isInThisFolder = folderAppIDs.contains(app.id)
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                if isInThisFolder {
                                    store.removeAppFromFolder(appID: app.id, folderID: folder.id)
                                } else {
                                    store.addApp(app, toFolder: folder.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 12) {
                                AppIconImageView(path: app.path, size: 28)
                                Text(app.name)
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: isInThisFolder ? "checkmark.circle.fill" : "plus.circle")
                                    .font(.system(size: 17))
                                    .foregroundColor(isInThisFolder ? .green : .white.opacity(0.6))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(isInThisFolder ? 0.16 : 0.06))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 14)
            }
        }
    }

    private func commitTitle() {
        if folderNameDraft != folder.name {
            store.renameFolder(id: folder.id, newName: folderNameDraft)
        }
    }
}

private struct AppInFolderTile: View {
    let app: AppEntry
    let iconSize: CGFloat
    let isDraggingSelf: Bool
    let onTap: () -> Void
    let onRemoveFromFolder: () -> Void
    let onRevealInFinder: () -> Void
    let onHide: () -> Void

    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 8) {
            AppIconImageView(path: app.path, size: iconSize)
                .scaleEffect(isHovered ? 1.05 : 1.0)
                .frame(width: iconSize * 1.14, height: iconSize * 1.14)

            Text(app.name)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .truncationMode(.tail)
                .shadow(color: .black.opacity(0.65), radius: 1, y: 1)
                .frame(width: 112, height: 34, alignment: .top)
        }
        .opacity(isDraggingSelf ? 0.08 : 1.0)
        .contentShape(Rectangle())
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovered = hovering
            }
        }
        .onTapGesture {
            onTap()
        }
        .contextMenu {
            Button("開く") { onTap() }
            Button("Finderで表示") { onRevealInFinder() }
            Divider()
            Button("フォルダから出す") { onRemoveFromFolder() }
            Button("Launchpadから非表示", role: .destructive) { onHide() }
        }
    }
}
