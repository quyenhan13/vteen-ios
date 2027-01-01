import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var updateChecker = UpdateChecker()

    var body: some View {
        Group {
            switch store.phase {
            case .bootstrapping:
                splashView
            case .locked:
                UnlockView()
            case .ready:
                mainTabs
            }
        }
        .environmentObject(updateChecker)
        .fullScreenCover(item: $store.activePlayback) { request in
            PlayerView(request: request)
                .environmentObject(store)
        }
        .alert(
            "Có bản cập nhật mới",
            isPresented: Binding(
                get: { updateChecker.availableUpdate != nil },
                set: { if !$0 { updateChecker.availableUpdate = nil } }
            ),
            presenting: updateChecker.availableUpdate
        ) { update in
            Button("Tải ngay") {
                if let url = URL(string: update.downloadURL) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Để sau", role: .cancel) {}
        } message: { update in
            Text("VTEEN v\(update.version) (build \(update.build))\n\(update.releaseNotes ?? "Đã có bản nâng cấp mới trên GitHub Releases.")")
        }
        .task {
            await store.bootstrap()
            await updateChecker.check(silent: true)
        }
    }

    private var splashView: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 18) {
                Text("VTEEN")
                    .font(.system(size: 38, weight: .black, design: .rounded))
                    .foregroundColor(.white)
                ProgressView()
                    .tint(Theme.cyan)
            }
        }
    }

    private var mainTabs: some View {
        TabView(selection: $store.selectedTab) {
            HomeView()
                .tabItem {
                    Label("Trang chủ", systemImage: "house.fill")
                }
                .tag(0)

            SearchView()
                .tabItem {
                    Label("Tìm kiếm", systemImage: "magnifyingglass")
                }
                .tag(1)

            LibraryView()
                .tabItem {
                    Label("Thư viện", systemImage: "bookmark.fill")
                }
                .tag(2)

            SettingsView()
                .tabItem {
                    Label("Cài đặt", systemImage: "gearshape.fill")
                }
                .tag(3)
        }
        .accentColor(Theme.cyan)
    }
}
