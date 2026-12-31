import Combine
import Foundation
import WebKit

/// Owns every piece of state the SwiftUI layer needs to mirror the web view.
/// All publication happens on the main queue so `@Published` never fires off-thread.
final class BrowserModel: NSObject, ObservableObject {
    static let homeURL = URL(string: "https://vteen.shop")!
    static let allowedHosts: Set<String> = ["vteen.shop", "www.vteen.shop"]

    @Published var progress: Double = 0
    @Published var isLoading: Bool = true
    @Published var errorMessage: String?
    @Published var canGoBack: Bool = false
    @Published var canGoForward: Bool = false

    weak var webView: WKWebView?

    private var observations: [NSKeyValueObservation] = []

    func attach(_ webView: WKWebView) {
        guard self.webView !== webView else { return }
        self.webView = webView

        observations = [
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                let value = view.estimatedProgress
                DispatchQueue.main.async { self?.progress = value }
            },
            webView.observe(\.canGoBack, options: [.new]) { [weak self] view, _ in
                let value = view.canGoBack
                DispatchQueue.main.async { self?.canGoBack = value }
            },
            webView.observe(\.canGoForward, options: [.new]) { [weak self] view, _ in
                let value = view.canGoForward
                DispatchQueue.main.async { self?.canGoForward = value }
            }
        ]
    }

    func loadHome() {
        errorMessage = nil
        webView?.load(URLRequest(url: Self.homeURL))
    }

    func open(_ url: URL) {
        errorMessage = nil
        webView?.load(URLRequest(url: url))
    }

    func reload() {
        errorMessage = nil
        if let current = webView?.url, current.absoluteString != "about:blank" {
            webView?.reload()
        } else {
            loadHome()
        }
    }

    func goBack() {
        guard webView?.canGoBack == true else { return }
        webView?.goBack()
    }

    func goForward() {
        guard webView?.canGoForward == true else { return }
        webView?.goForward()
    }

    func startLoading() {
        isLoading = true
        errorMessage = nil
    }

    func finishLoading() {
        isLoading = false
        progress = 1
    }

    /// `vteen://open`, `vteen://xem/<slug>` … are mapped onto the matching site path.
    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "vteen" else { return }

        guard let host = url.host?.lowercased(), !host.isEmpty, host != "open" else {
            loadHome()
            return
        }

        if Self.allowedHosts.contains(host) {
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            components?.scheme = "https"
            if let target = components?.url { open(target) } else { loadHome() }
            return
        }

        let path = url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let suffix = path.isEmpty ? "" : "/\(path)"
        if let target = URL(string: "https://vteen.shop/\(host)\(suffix)") {
            open(target)
        } else {
            loadHome()
        }
    }

    func present(error: Error) {
        let code = (error as NSError).code
        if code == NSURLErrorCancelled { return }

        let message: String
        switch code {
        case NSURLErrorNotConnectedToInternet:
            message = "Không có kết nối mạng. Kiểm tra Wi-Fi/4G rồi thử lại."
        case NSURLErrorTimedOut:
            message = "Máy chủ phản hồi quá lâu. Thử lại sau ít phút."
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed:
            message = "Không tìm thấy vteen.shop. Kiểm tra kết nối rồi thử lại."
        default:
            message = "Không tải được trang. Mã lỗi \(code)."
        }

        DispatchQueue.main.async {
            self.isLoading = false
            self.progress = 1
            self.errorMessage = message
        }
    }
}
