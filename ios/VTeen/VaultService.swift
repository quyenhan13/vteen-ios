import CommonCrypto
import CryptoKit
import Foundation
import Security

enum VaultError: LocalizedError {
    case invalidPassword
    case unauthorized
    case lockedOut(remainingSeconds: Int)
    case corruptedPayload
    case network(String)
    case invalidKeyDerivation

    var errorDescription: String? {
        switch self {
        case .invalidPassword:
            return "Sai tài khoản hoặc mật khẩu."
        case .unauthorized:
            return "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
        case .lockedOut(let sec):
            return "Nhập sai quá nhiều lần. Thử lại sau \(sec) giây."
        case .corruptedPayload:
            return "Dữ liệu phản hồi không hợp lệ."
        case .network(let detail):
            return detail
        case .invalidKeyDerivation:
            return "Không thể tạo khóa giải mã."
        }
    }
}

/// Handles `vteen.shop` REST API authentication (Primary: `vps-api.vteen.shop`,
/// Fallback: `api.vteen.shop`) with Keychain Bearer token persistence, plus legacy
/// AES-256-GCM Vault helpers for backward compatibility.
final class VaultService {
    static let shared = VaultService()

    private let session: URLSession
    private let keychainService = "shop.vteen.app"
    private let keychainTokenAccount = "vteen.api.token.v1"
    private let keychainUsernameKey = "vteen.api.username.v1"
    private let keychainKeyAccount = "vteen.vault.key.v1"

    private let catalogCacheName = "vteen_catalog_cache.json"

    private init() {
        // Use ephemeral session for API calls so they never read/write URLCache.shared (reserved for posters)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        config.urlCache = nil
        self.session = URLSession(configuration: config)
    }

    // MARK: - API Token Persistence

    func savedToken() -> String? {
        guard let data = readKeychain(account: keychainTokenAccount),
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    func savedUsername() -> String? {
        UserDefaults.standard.string(forKey: keychainUsernameKey)
    }

    func clearSession() {
        deleteKeychain(account: keychainTokenAccount)
        deleteKeychain(account: keychainKeyAccount)
        UserDefaults.standard.removeObject(forKey: keychainUsernameKey)
    }

    // MARK: - REST API Auth

    func login(username: String, password: String) async throws -> APIUser {
        let cleanUser = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanUser.isEmpty, !password.isEmpty else {
            throw VaultError.invalidPassword
        }

        let body = try JSONSerialization.data(withJSONObject: [
            "username": cleanUser,
            "password": password
        ])

        let (data, status) = try await apiRequest(
            path: "/api/login",
            method: "POST",
            body: body,
            includeAuth: false
        )

        if status == 429 {
            let msg = (try? JSONDecoder().decode(LoginResponse.self, from: data))?.error
            throw VaultError.network(msg ?? "Quá nhiều lần thử. Vui lòng chờ rồi thử lại.")
        }

        guard let parsed = try? JSONDecoder().decode(LoginResponse.self, from: data) else {
            throw VaultError.corruptedPayload
        }

        guard status == 200, parsed.ok == true, let user = parsed.user else {
            throw VaultError.network(parsed.error ?? "Sai tài khoản hoặc mật khẩu.")
        }

        if let token = parsed.token, !token.isEmpty, let tokenData = token.data(using: .utf8) {
            saveKeychain(tokenData, account: keychainTokenAccount)
        }
        UserDefaults.standard.set(user.username, forKey: keychainUsernameKey)
        return user
    }

    func logout() async {
        if savedToken() != nil {
            _ = try? await apiRequest(path: "/api/logout", method: "POST", body: nil, includeAuth: true)
        }
        clearSession()
    }

    // MARK: - REST API Data

    func fetchCatalogAPI() async throws -> [MovieItem] {
        let (data, status) = try await apiRequest(path: "/api/catalog", method: "GET", body: nil, includeAuth: true)
        if status == 401 {
            throw VaultError.unauthorized
        }
        guard status == 200 else {
            throw VaultError.network("Không tải được danh sách phim (mã \(status)).")
        }

        if let wrapped = try? JSONDecoder().decode(CatalogAPIResponse.self, from: data) {
            if let encoded = try? JSONEncoder().encode(wrapped.items) {
                saveCatalogCache(encoded)
            }
            return wrapped.items
        }
        if let direct = try? JSONDecoder().decode([MovieItem].self, from: data) {
            saveCatalogCache(data)
            return direct
        }
        throw VaultError.corruptedPayload
    }

    func fetchSeriesAPI(slug: String) async throws -> SeriesDetail {
        let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        let (data, status) = try await apiRequest(
            path: "/api/series/\(encoded)",
            method: "GET",
            body: nil,
            includeAuth: true
        )
        if status == 401 {
            throw VaultError.unauthorized
        }
        guard status == 200 else {
            throw VaultError.network("Không tải được thông tin phim (mã \(status)).")
        }
        do {
            let direct = try JSONDecoder().decode(SeriesDetail.self, from: data)
            if !direct.slug.isEmpty || !direct.episodes.isEmpty {
                return direct
            }
            if let wrapped = try? JSONDecoder().decode(SeriesAPIWrapper.self, from: data),
               let s = wrapped.series {
                return s
            }
            return direct
        } catch {
            if let wrapped = try? JSONDecoder().decode(SeriesAPIWrapper.self, from: data),
               let s = wrapped.series {
                return s
            }
            throw VaultError.network("Lỗi đọc dữ liệu phim: \(error.localizedDescription)")
        }
    }

    private struct SeriesAPIWrapper: Decodable {
        let series: SeriesDetail?
    }

    func fetchPlayURL(slug: String, episode: Int, serverNumber: Int) async throws -> URL {
        let encodedSlug = slug.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? slug
        let sv = serverNumber == 2 ? 2 : 1
        let (data, status) = try await apiRequest(
            path: "/api/play?slug=\(encodedSlug)&ep=\(max(episode, 1))&sv=\(sv)",
            method: "GET",
            body: nil,
            includeAuth: true
        )
        if status == 401 {
            throw VaultError.unauthorized
        }
        if status == 429 {
            throw VaultError.network("Bạn chuyển tập quá nhanh. Chờ vài giây rồi thử lại.")
        }
        guard let parsed = try? JSONDecoder().decode(PlayAPIResponse.self, from: data) else {
            throw VaultError.corruptedPayload
        }
        guard status == 200, let raw = parsed.url, let normalized = URLNormalizer.streamURL(from: raw) else {
            throw VaultError.network(parsed.error ?? "Chưa có link phim trên server này.")
        }
        return normalized
    }

    // MARK: - HTTP Failover Helper

    private func apiRequest(
        path: String,
        method: String,
        body: Data?,
        includeAuth: Bool
    ) async throws -> (Data, Int) {
        var lastError: Error?

        for base in AppConfig.apiBases {
            guard let url = URL(string: base.absoluteString + path) else { continue }
            var request = URLRequest(url: url)
            request.httpMethod = method
            request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
            request.timeoutInterval = (base == AppConfig.apiBases.first) ? 5 : 12
            request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")

            if let body = body {
                request.httpBody = body
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }
            if includeAuth, let token = savedToken(), !token.isEmpty {
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }

            do {
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else {
                    continue
                }
                if http.statusCode >= 500 && base != AppConfig.apiBases.last {
                    continue
                }
                return (data, http.statusCode)
            } catch {
                lastError = error
            }
        }

        throw VaultError.network(lastError?.localizedDescription ?? "Không kết nối được máy chủ API.")
    }

    // MARK: - Cache file

    func loadCachedCatalog() -> [MovieItem] {
        guard let url = catalogCacheURL(),
              let data = try? Data(contentsOf: url),
              let items = try? JSONDecoder().decode([MovieItem].self, from: data) else {
            return []
        }
        return items
    }

    func clearCatalogCache() {
        if let url = catalogCacheURL() {
            try? FileManager.default.removeItem(at: url)
        }
    }

    private func catalogCacheURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(catalogCacheName)
    }

    private func saveCatalogCache(_ data: Data) {
        guard let url = catalogCacheURL() else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Keychain helpers

    private func saveKeychain(_ data: Data, account: String) {
        deleteKeychain(account: account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func readKeychain(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteKeychain(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
