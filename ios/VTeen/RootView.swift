import Combine
import SwiftUI

struct RootView: View {
    @ObservedObject var browser: BrowserModel

    /// The floating controls stay out of the way: they appear on navigation and
    /// fade away again so they never cover the site's own player UI.
    @State private var navVisible = true
    @State private var hideWorkItem: DispatchWorkItem?

    private static let brand = LinearGradient(
        colors: [Color(red: 0.42, green: 0.36, blue: 1.0), Color(red: 1.0, green: 0.25, blue: 0.72)],
        startPoint: .leading,
        endPoint: .trailing
    )

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()

            WebKitView(browser: browser)
                .ignoresSafeArea(edges: .bottom)

            progressBar

            if let message = browser.errorMessage {
                errorOverlay(message)
            } else {
                navBar
            }
        }
        .onAppear { revealControls() }
        .onReceive(browser.$isLoading) { _ in revealControls() }
        .onReceive(browser.$progress) { _ in revealControls() }
        .onDisappear { hideWorkItem?.cancel() }
    }

    // MARK: - Controls visibility

    private func revealControls() {
        hideWorkItem?.cancel()
        withAnimation(.easeOut(duration: 0.2)) { navVisible = true }

        let work = DispatchWorkItem {
            withAnimation(.easeIn(duration: 0.35)) { navVisible = false }
        }
        hideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5, execute: work)
    }

    // MARK: - Progress

    @ViewBuilder
    private var progressBar: some View {
        if browser.isLoading && browser.progress > 0 && browser.progress < 1 {
            GeometryReader { proxy in
                Rectangle()
                    .fill(Self.brand)
                    .frame(width: proxy.size.width * browser.progress, height: 3)
                    .animation(.easeOut(duration: 0.2), value: browser.progress)
            }
            .frame(height: 3)
            .allowsHitTesting(false)
        }
    }

    // MARK: - Floating navigation

    private var navBar: some View {
        VStack {
            Spacer()
            HStack(spacing: 24) {
                navButton("chevron.backward", enabled: browser.canGoBack) { browser.goBack() }
                navButton("chevron.forward", enabled: browser.canGoForward) { browser.goForward() }
                navButton(browser.isLoading ? "xmark" : "arrow.clockwise", enabled: true) {
                    if browser.isLoading, browser.webView?.isLoading == true {
                        browser.webView?.stopLoading()
                    } else {
                        browser.reload()
                    }
                }
                navButton("house.fill", enabled: true) { browser.loadHome() }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
            .padding(.bottom, 10)
            .opacity(navVisible ? 1 : 0)
            .allowsHitTesting(navVisible)
        }
    }

    private func navButton(_ symbol: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button {
            action()
            revealControls()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(enabled ? Color.white : Color.white.opacity(0.28))
                .frame(width: 32, height: 32)
        }
        .disabled(!enabled)
    }

    // MARK: - Offline / error state

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 18) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))

            Text("Mất kết nối")
                .font(.system(size: 22, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)

            Text(message)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)

            Button {
                browser.reload()
            } label: {
                Text("THỬ LẠI")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 34)
                    .padding(.vertical, 13)
                    .background(Capsule().fill(Self.brand))
            }
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.96).ignoresSafeArea())
    }
}
