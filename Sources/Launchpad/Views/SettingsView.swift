import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: LaunchpadStore
    @ObservedObject var gestureManager: TrackpadGestureManager
    @ObservedObject var updateService: UpdateService
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)
    @State private var showResetConfirmation = false

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) {
                        store.isSettingsOpen = false
                    }
                }

            VStack(spacing: 0) {
                // Header
                HStack {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.system(size: 18))
                        .foregroundColor(.white.opacity(0.9))
                    Text("Launchpad 設定")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            store.isSettingsOpen = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 16)

                Divider().overlay(Color.white.opacity(0.18))

                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Layout section
                        sectionHeader("グリッド表示")

                        HStack {
                            Text("列数（横）: \(store.settings.columns)")
                            Spacer()
                            Stepper("", value: Binding(
                                get: { store.settings.columns },
                                set: { val in store.updateSettings { $0.columns = val } }
                            ), in: 5...9)
                            .labelsHidden()
                        }

                        HStack {
                            Text("行数（縦）: \(store.settings.rows)")
                            Spacer()
                            Stepper("", value: Binding(
                                get: { store.settings.rows },
                                set: { val in store.updateSettings { $0.rows = val } }
                            ), in: 4...7)
                            .labelsHidden()
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("アイコンサイズ")
                                Spacer()
                                Text("\(Int(store.settings.iconSize)) px")
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            Slider(value: Binding(
                                get: { store.settings.iconSize },
                                set: { val in store.updateSettings { $0.iconSize = val } }
                            ), in: 64...112, step: 4)
                        }

                        Divider().overlay(Color.white.opacity(0.15))

                        // Background section
                        sectionHeader("背景デザイン")

                        Picker("背景スタイル", selection: Binding(
                            get: { store.settings.backgroundStyle },
                            set: { val in store.updateSettings { $0.backgroundStyle = val } }
                        )) {
                            ForEach(BackgroundStyle.allCases) { style in
                                Text(style.label).tag(style)
                            }
                        }
                        .pickerStyle(.menu)

                        if store.settings.backgroundStyle == .wallpaperBlur {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("ぼかしの強さ")
                                    Spacer()
                                    Text("\(Int(store.settings.backgroundBlurRadius))")
                                        .foregroundColor(.white.opacity(0.7))
                                }
                                Slider(value: Binding(
                                    get: { store.settings.backgroundBlurRadius },
                                    set: { val in store.updateSettings { $0.backgroundBlurRadius = val } }
                                ), in: 8...60, step: 2)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("背景の暗さ")
                                Spacer()
                                Text("\(Int(store.settings.backgroundDimOpacity * 100))%")
                                    .foregroundColor(.white.opacity(0.7))
                            }
                            Slider(value: Binding(
                                get: { store.settings.backgroundDimOpacity },
                                set: { val in store.updateSettings { $0.backgroundDimOpacity = val } }
                            ), in: 0.05...0.75, step: 0.05)
                        }

                        Divider().overlay(Color.white.opacity(0.15))

                        // Trackpad Gesture Section
                        sectionHeader("トラックパッドジェスチャー")

                        Toggle("ピンチインで表示 / ピンチアウトで閉じる", isOn: Binding(
                            get: { store.settings.trackpadGestureEnabled },
                            set: { val in store.updateSettings { $0.trackpadGestureEnabled = val } }
                        ))

                        if store.settings.trackpadGestureEnabled {
                            Picker("指の本数", selection: Binding(
                                get: { store.settings.trackpadPinchMode },
                                set: { val in store.updateSettings { $0.trackpadPinchMode = val } }
                            )) {
                                ForEach(TrackpadPinchMode.allCases) { mode in
                                    Text(mode.label).tag(mode)
                                }
                            }
                            .pickerStyle(.menu)

                            Picker("感度", selection: Binding(
                                get: { store.settings.gestureSensitivity },
                                set: { val in store.updateSettings { $0.gestureSensitivity = val } }
                            )) {
                                ForEach(GestureSensitivity.allCases) { sens in
                                    Text(sens.label).tag(sens)
                                }
                            }
                            .pickerStyle(.menu)

                            HStack(spacing: 10) {
                                if gestureManager.isGlobalTapActive {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundColor(.green)
                                    Text("有効（他のアプリ上でもジェスチャー待機中）")
                                        .font(.system(size: 12))
                                        .foregroundColor(.white.opacity(0.85))
                                } else {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .foregroundColor(.yellow)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("他のアプリ上で使うにはアクセシビリティ許可が必要です")
                                            .font(.system(size: 12))
                                            .foregroundColor(.white.opacity(0.9))
                                        Text("許可後、自動で有効になります")
                                            .font(.system(size: 11))
                                            .foregroundColor(.white.opacity(0.6))
                                    }
                                    Spacer()
                                    Button("許可を開く") {
                                        gestureManager.requestPermissionAndOpenSettings()
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .controlSize(.small)
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.white.opacity(0.08))
                            )
                        }

                        Divider().overlay(Color.white.opacity(0.15))

                        // Shortcuts & behavior
                        sectionHeader("ショートカットと動作")

                        Picker("表示切替ショートカット", selection: Binding(
                            get: { store.settings.hotkey },
                            set: { val in store.updateSettings { $0.hotkey = val } }
                        )) {
                            ForEach(HotkeyPreset.allCases) { preset in
                                Text(preset.label).tag(preset)
                            }
                        }
                        .pickerStyle(.menu)

                        Toggle("メニューバーにアイコンを表示", isOn: Binding(
                            get: { store.settings.showMenuBarIcon },
                            set: { val in store.updateSettings { $0.showMenuBarIcon = val } }
                        ))

                        Toggle("ログイン時に自動で起動", isOn: $launchAtLogin)
                            .onChange(of: launchAtLogin) { _, enabled in
                                do {
                                    if enabled {
                                        try SMAppService.mainApp.register()
                                    } else {
                                        try SMAppService.mainApp.unregister()
                                    }
                                } catch {
                                    launchAtLogin = (SMAppService.mainApp.status == .enabled)
                                }
                            }

                        Divider().overlay(Color.white.opacity(0.15))

                        // Hidden apps
                        if !store.hiddenApps.isEmpty {
                            sectionHeader("非表示にしたアプリ (\(store.hiddenApps.count))")
                            VStack(spacing: 8) {
                                ForEach(store.hiddenApps) { app in
                                    HStack {
                                        AppIconImageView(path: app.path, size: 22)
                                        Text(app.name)
                                            .lineLimit(1)
                                        Spacer()
                                        Button("表示に戻す") {
                                            store.unhideApp(id: app.id)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                    }
                                }
                            }
                            Divider().overlay(Color.white.opacity(0.15))
                        }

                        // Updates Section
                        sectionHeader("アップデート (現在: v\(updateService.currentVersion))")

                        Toggle("起動時にアップデートを自動でチェック", isOn: Binding(
                            get: { store.settings.autoCheckUpdates },
                            set: { val in store.updateSettings { $0.autoCheckUpdates = val } }
                        ))

                        updateStatusBox

                        Divider().overlay(Color.white.opacity(0.15))

                        // Maintenance
                        sectionHeader("管理")
                        HStack(spacing: 12) {
                            Button {
                                store.refreshApps()
                            } label: {
                                Label("アプリを再スキャン", systemImage: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)

                            Spacer()

                            Button(role: .destructive) {
                                showResetConfirmation = true
                            } label: {
                                Label("レイアウトを初期化", systemImage: "arrow.counterclockwise")
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .foregroundColor(.white)
                    .font(.system(size: 13.5))
                    .padding(22)
                }
            }
            .frame(width: 460, height: 560)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.ultraThinMaterial)
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.black.opacity(0.45))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
            )
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .preferredColorScheme(.dark)
            .onAppear {
                gestureManager.refreshPermissionStatus()
            }
            .alert("レイアウトを初期化しますか？", isPresented: $showResetConfirmation) {
                Button("キャンセル", role: .cancel) {}
                Button("初期化する", role: .destructive) {
                    store.resetLayout()
                }
            } message: {
                Text("作成したフォルダやアイコンの並び順、非表示設定が初期状態に戻ります。")
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(.white.opacity(0.65))
            .textCase(.uppercase)
    }

    @ViewBuilder
    private var updateStatusBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch updateService.status {
            case .idle:
                HStack {
                    Text("GitHub Releases の最新バージョンを確認できます")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.75))
                    Spacer()
                    Button("今すぐ確認") {
                        Task { await updateService.checkForUpdates(userInitiated: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .checking:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("アップデートを確認中...")
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.85))
                }

            case .upToDate:
                HStack {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundColor(.green)
                    Text("最新バージョン (v\(updateService.currentVersion)) を使用中です")
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.9))
                    Spacer()
                    Button("再確認") {
                        Task { await updateService.checkForUpdates(userInitiated: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

            case .available(let release):
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Image(systemName: "arrow.down.circle.fill")
                            .foregroundColor(.blue)
                        Text("新しいバージョン v\(release.cleanVersion) が利用可能です")
                            .font(.system(size: 13, weight: .semibold))
                        Spacer()
                    }
                    if let body = release.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                        Text(body)
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.72))
                            .lineLimit(4)
                    }
                    HStack(spacing: 10) {
                        Button("今すぐアップデート") {
                            updateService.downloadAndInstallUpdate()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button("GitHub で見る") {
                            updateService.openReleasePage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

            case .downloading(let progress):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("アップデートをダウンロード中...")
                            .font(.system(size: 12.5))
                        Spacer()
                        Text("\(Int(progress * 100))%")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(0.8))
                    }
                    ProgressView(value: progress)
                }

            case .installing:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("インストールして再起動しています...")
                        .font(.system(size: 12.5))
                }

            case .failed(let message):
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundColor(.yellow)
                        Text(message)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.9))
                    }
                    HStack {
                        Button("再試行") {
                            Task { await updateService.checkForUpdates(userInitiated: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        Button("GitHub を開く") {
                            updateService.openReleasePage()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(0.08))
        )
    }
}
