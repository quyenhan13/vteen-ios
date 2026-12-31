import SwiftUI

struct UnlockView: View {
    @EnvironmentObject private var store: AppStore

    @State private var password = ""
    @State private var showPassword = false
    @FocusState private var isFocused: Bool

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            // Subtle cinema ambient glow
            RadialGradient(
                colors: [Theme.cyan.opacity(0.16), Color.clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 340
            )
            .ignoresSafeArea()

            RadialGradient(
                colors: [Theme.violet.opacity(0.22), Color.clear],
                center: .bottomTrailing,
                startRadius: 20,
                endRadius: 360
            )
            .ignoresSafeArea()

            VStack(spacing: 24) {
                Spacer(minLength: 20)

                ZStack {
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(Theme.cyan.opacity(0.12))
                        .frame(width: 78, height: 78)
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .stroke(Theme.cyan.opacity(0.32), lineWidth: 1)
                        )
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                }

                VStack(spacing: 8) {
                    Text("VTEEN")
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundColor(.white)

                    Text("Nhập mật khẩu kho phim để giải mã danh sách và xem phim trực tiếp.")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 11))
                    Text("AES-256-GCM • PBKDF2-SHA256")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(Color(red: 0.2, green: 0.85, blue: 0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(red: 0.06, green: 0.72, blue: 0.5).opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(Color(red: 0.06, green: 0.72, blue: 0.5).opacity(0.32), lineWidth: 1))

                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        Group {
                            if showPassword {
                                TextField("Mật khẩu kho phim", text: $password)
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            } else {
                                SecureField("Mật khẩu kho phim", text: $password)
                            }
                        }
                        .focused($isFocused)
                        .submitLabel(.go)
                        .onSubmit { submit() }
                        .foregroundColor(.white)
                        .font(.system(size: 15, weight: .medium))

                        Button {
                            showPassword.toggle()
                        } label: {
                            Image(systemName: showPassword ? "eye.slash" : "eye")
                                .foregroundColor(Theme.secondaryText)
                        }
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isFocused ? Theme.cyan.opacity(0.6) : Theme.border, lineWidth: 1)
                    )

                    if let error = store.unlockError {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 12))
                            Text(error)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.55))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                    }

                    Button(action: submit) {
                        HStack(spacing: 10) {
                            if store.isUnlocking {
                                ProgressView()
                                    .tint(.black)
                            } else {
                                Image(systemName: "lock.open.fill")
                                    .font(.system(size: 14, weight: .bold))
                            }
                            Text(store.isUnlocking ? "Đang giải mã..." : "MỞ KHO PHIM")
                                .font(.system(size: 15, weight: .heavy))
                        }
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Theme.cyanGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(store.isUnlocking || password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(password.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.55 : 1)
                }
                .padding(20)
                .background(Theme.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )

                if let count = store.vaultMeta?.seriesCount, count > 0 {
                    Text("\(count) bộ phim sẵn sàng phát native HLS")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.tertiaryText)
                }

                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                isFocused = true
            }
        }
    }

    private func submit() {
        isFocused = false
        let current = password
        Task {
            await store.unlock(password: current)
        }
    }
}
