import Foundation

struct RemoteAppVersion: Codable, Equatable {
    let version: String
    let build: Int
    let downloadURL: String
    let releaseNotes: String?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case version, build
        case downloadURL = "download_url"
        case releaseNotes = "release_notes"
        case updatedAt = "updated_at"
    }
}

@MainActor
final class UpdateChecker: ObservableObject {
    static let versionFeedURL = URL(string: "https://raw.githubusercontent.com/quyenhan13/vteen-ios/main/version.json")!
    static let sourceFeedURLString = "https://raw.githubusercontent.com/quyenhan13/vteen-ios/main/source.json"

    @Published var availableUpdate: RemoteAppVersion?
    @Published var isChecking = false
    @Published var lastStatus: String?

    var currentVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? AppConfig.appVersion
    }

    var currentBuild: Int {
        let raw = (Bundle.main.infoDictionary?["CFBundleVersion"] as? String) ?? "0"
        return Int(raw) ?? 0
    }

    func check(silent: Bool = true) async {
        isChecking = true
        if !silent { lastStatus = nil }
        defer { isChecking = false }

        var components = URLComponents(url: Self.versionFeedURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: "\(Int(Date().timeIntervalSince1970 / 60))")]
        guard let url = components?.url else { return }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                if !silent { lastStatus = "Chưa có feed cập nhật." }
                return
            }
            let remote = try JSONDecoder().decode(RemoteAppVersion.self, from: data)
            if remote.build > currentBuild {
                availableUpdate = remote
                lastStatus = "Có bản mới v\(remote.version) (build \(remote.build))"
            } else {
                availableUpdate = nil
                if !silent { lastStatus = "Đang ở bản mới nhất (v\(currentVersion))." }
            }
        } catch {
            if !silent { lastStatus = "Không kiểm tra được bản cập nhật." }
        }
    }
}
