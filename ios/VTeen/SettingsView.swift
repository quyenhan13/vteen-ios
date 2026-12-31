import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore

    @State private var showLockConfirm = false
    @State private var toastMessage: String?

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                List {
                    Section(header: Text("Kho phim")) {
                        row("Nguồn dữ liệu", value: "vteen.shop")
                        row("Tổng số phim", value: "\(store.catalog.count)")
                        row("Mã hóa Vault", value: store.vaultMeta != nil ? "AES-256-GCM" : "Không bật")
                        row("Phiên bản app", value: AppConfig.appVersion)
                    }
                    .listRowBackground(Theme.surface)

                    Section(header: Text("Bộ nhớ & Dữ liệu")) {
                        Button {
                            Task {
                                await store.refreshCatalog()
                                showToast("Đã làm mới danh sách phim")
                            }
                        } label: {
                            Label("Cập nhật danh sách phim", systemImage: "arrow.clockwise")
                                .foregroundColor(.white)
                        }

                        Button {
                            store.clearCache()
                            showToast("Đã xóa bộ nhớ đệm")
                        } label: {
                            Label("Xóa cache ảnh & danh mục", systemImage: "trash")
                                .foregroundColor(.white)
                        }
                    }
                    .listRowBackground(Theme.surface)

                    if store.vaultMeta != nil {
                        Section(header: Text("Bảo mật")) {
                            Button {
                                showLockConfirm = true
                            } label: {
                                Label("Khóa kho phim (đăng xuất)", systemImage: "lock.fill")
                                    .foregroundColor(.red.opacity(0.95))
                            }
                        }
                        .listRowBackground(Theme.surface)
                    }
                }
                .listStyle(InsetGroupedListStyle())
                .onAppear {
                    UITableView.appearance().backgroundColor = .clear
                }

                if let msg = toastMessage {
                    VStack {
                        Spacer()
                        Text(msg)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(Theme.cyanGradient, in: Capsule())
                            .padding(.bottom, 24)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle("Cài đặt")
            .navigationBarTitleDisplayMode(.large)
            .alert("Khóa kho phim?", isPresented: $showLockConfirm) {
                Button("Huỷ", role: .cancel) {}
                Button("Khóa", role: .destructive) { store.lockVault() }
            } message: {
                Text("Bạn sẽ cần nhập lại mật khẩu kho phim để tiếp tục xem.")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    private func row(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .foregroundColor(.white)
            Spacer()
            Text(value)
                .foregroundColor(Theme.secondaryText)
        }
    }

    private func showToast(_ text: String) {
        withAnimation { toastMessage = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation { toastMessage = nil }
        }
    }
}
