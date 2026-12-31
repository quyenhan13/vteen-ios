import SwiftUI

struct RootView: View {
    @EnvironmentObject private var store: AppStore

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
        .fullScreenCover(item: $store.activePlayback) { request in
            PlayerView(request: request)
                .environmentObject(store)
        }
        .task {
            await store.bootstrap()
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
