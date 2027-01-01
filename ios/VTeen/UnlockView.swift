import SwiftUI

struct UnlockView: View {
    @EnvironmentObject private var store: AppStore

    @State private var username = "vteen"
    @State private var password = ""
    @State private var showPassword = false
    @FocusState private var focusedField: Field?

    private enum Field {
        case username
        case password
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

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
                    Image(systemName: "play.tv.fill")
                        .font(.system(size: 32, weight: .semibold))
                        .foregroundColor(Theme.cyan)
                }

                VStack(spacing: 8) {
                    Text("VTEEN")
                        .font(.system(size: 32, weight: .black, design: .rounded))
                        .foregroundColor(.white)

                    Text("Đăng nhập tài khoản vteen.shop để tải danh sách phim và xem trực tiếp.")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                }

                HStack(spacing: 6) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 11))
                    Text("VTEEN REST API • HTTPS")
                        .font(.system(size: 11, weight: .bold))
                }
                .foregroundColor(Color(red: 0.2, green: 0.85, blue: 0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color(red: 0.06, green: 0.72, blue: 0.5).opacity(0.12), in: Capsule())
                .overlay(Capsule().stroke(Color(red: 0.06, green: 0.72, blue: 0.5).opacity(0.32), lineWidth: 1))

                VStack(spacing: 14) {
                    HStack(spacing: 10) {
                        Image(systemName: "person.fill")
                            .foregroundColor(Theme.secondaryText)
                        TextField("Tài khoản", text: $username)
                            .focused($focusedField, equals: .username)
                            .autocapitalization(.none)
                            .disableAutocorrection(true)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .password }
                            .foregroundColor(.white)
                            .font(.system(size: 15, weight: .medium))
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 52)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(focusedField == .username ? Theme.cyan.opacity(0.6) : Theme.border, lineWidth: 1)
                    )

                    HStack(spacing: 10) {
                        Image(systemName: "lock.fill")
                            .foregroundColor(Theme.secondaryText)
                        Group {
                            if showPassword {
                                TextField("Mật khẩu", text: $password)
                                    .autocapitalization(.none)
                                    .disableAutocorrection(true)
                            } else {
                                SecureField("Mật khẩu", text: $password)
                            }
                        }
                        .focused($focusedField, equals: .password)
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
                            .stroke(focusedField == .password ? Theme.cyan.opacity(0.6) : Theme.border, lineWidth: 1)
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
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.system(size: 15, weight: .bold))
                            }
                            Text(store.isUnlocking ? "Đang đăng nhập..." : "ĐĂNG NHẬP")
                                .font(.system(size: 15, weight: .heavy))
                        }
                        .foregroundColor(.black)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Theme.cyanGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .disabled(store.isUnlocking || isFormIncomplete)
                    .opacity(isFormIncomplete ? 0.55 : 1)
                }
                .padding(20)
                .background(Theme.surface.opacity(0.72), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )

                Spacer()
            }
            .padding(.horizontal, 24)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
                focusedField = .password
            }
        }
    }

    private var isFormIncomplete: Bool {
        username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || password.isEmpty
    }

    private func submit() {
        focusedField = nil
        let user = username
        let pass = password
        Task {
            await store.login(username: user, password: pass)
        }
    }
}
