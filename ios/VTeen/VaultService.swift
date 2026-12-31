import CommonCrypto
import CryptoKit
import Foundation
import Security

enum VaultError: LocalizedError {
    case invalidPassword
    case lockedOut(remainingSeconds: Int)
    case corruptedPayload
    case network(String)
    case invalidKeyDerivation

    var errorDescription: String? {
        switch self {
        case .invalidPassword:
            return "Mật khẩu không đúng."
        case .lockedOut(let sec):
            return "Nhập sai quá 5 lần. Thử lại sau \(sec) giây."
        case .corruptedPayload:
            return "Dữ liệu mã hóa không hợp lệ."
        case .network(let detail):
            return detail
        case .invalidKeyDerivation:
            return "Không thể tạo khóa giải mã."
        }
    }
}

/// Handles PBKDF2-SHA256 key derivation and AES-256-GCM decryption matching `vteen-core.js`.
/// Ciphertext layout: `IV (12 bytes) || ciphertext || GCM tag (16 bytes)`.
final class VaultService {
    static let shared = VaultService()

    private let session: URLSession
    private let keychainAccount = "vteen.vault.key.v1"
    private let keychainService = "shop.vteen.app"

    private let guardKey = "vteen.vault.guard.v1"
    private let catalogCacheName = "vteen_catalog_cache.json"

    private var cachedMeta: VaultMeta?
    private var memoryKey: SymmetricKey?

    private init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 15
        config.timeoutIntervalForResource = 30
        config.requestCachePolicy = .reloadRevalidatingCacheData
        self.session = URLSession(configuration: config)
    }

    // MARK: - Keychain persistence

    func restoreSavedKey(using meta: VaultMeta) -> SymmetricKey? {
        if let key = memoryKey, verifyKey(key, meta: meta) {
            return key
        }
        guard let data = readKeychain() else { return nil }
        let key = SymmetricKey(data: data)
        guard verifyKey(key, meta: meta) else {
            deleteKeychain()
            return nil
        }
        memoryKey = key
        return key
    }

    func clearSavedKey() {
        memoryKey = nil
        deleteKeychain()
    }

    // MARK: - Metadata

    func fetchMeta(force: Bool = false) async -> VaultMeta? {
        if !force, let meta = cachedMeta { return meta }
        let bucket = Int(Date().timeIntervalSince1970 / 60)
        var components = URLComponents(url: AppConfig.baseURL.appendingPathComponent("data/vault/meta.json"), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "t", value: "\(bucket)")]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                return nil
            }
            let meta = try JSONDecoder().decode(VaultMeta.self, from: data)
            cachedMeta = meta
            return meta
        } catch {
            return nil
        }
    }

    // MARK: - Unlock

    func unlock(password: String, meta: VaultMeta) throws -> SymmetricKey {
        let now = Date().timeIntervalSince1970
        let state = readGuard()
        if state.lockUntil > now {
            throw VaultError.lockedOut(remainingSeconds: Int(ceil(state.lockUntil - now)))
        }

        let trimmed = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw VaultError.invalidPassword
        }

        guard let salt = Data(base64Encoded: meta.salt) else {
            throw VaultError.corruptedPayload
        }

        let iterations = max(meta.iterations, 1)
        let rawKey = try deriveKeyPBKDF2(password: trimmed, salt: salt, iterations: iterations, keyLength: 32)
        let key = SymmetricKey(data: rawKey)

        guard verifyKey(key, meta: meta) else {
            let next = recordFailure()
            if next.lockUntil > Date().timeIntervalSince1970 {
                throw VaultError.lockedOut(remainingSeconds: Int(AppConfig.lockoutDuration))
            }
            throw VaultError.invalidPassword
        }

        clearGuard()
        memoryKey = key
        saveKeychain(rawKey)
        return key
    }

    // MARK: - Catalog & Series fetching

    func fetchCatalog(meta: VaultMeta?, key: SymmetricKey?) async throws -> [MovieItem] {
        if let meta = meta {
            guard let key = key else { return [] }
            let hash = meta.catalogHash ?? "\(Int(Date().timeIntervalSince1970 / 60))"
            let plain = try await fetchAndDecrypt(
                path: "data/vault/catalog.enc",
                queryVersion: hash,
                key: key
            )
            let items = try JSONDecoder().decode([MovieItem].self, from: plain)
            saveCatalogCache(plain)
            return items
        }

        let url = AppConfig.baseURL.appendingPathComponent("data/catalog.json")
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VaultError.network("Không tải được danh sách phim.")
        }
        let items = try JSONDecoder().decode([MovieItem].self, from: data)
        saveCatalogCache(data)
        return items
    }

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

    func fetchSeries(slug: String, meta: VaultMeta?, key: SymmetricKey?) async throws -> SeriesDetail {
        let encoded = slug.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? slug
        if let meta = meta {
            guard let key = key else { throw VaultError.invalidPassword }
            let hash = meta.catalogHash ?? "\(Int(Date().timeIntervalSince1970 / 60))"
            let plain = try await fetchAndDecrypt(
                path: "data/vault/series/\(encoded).enc",
                queryVersion: hash,
                key: key
            )
            return try JSONDecoder().decode(SeriesDetail.self, from: plain)
        }

        let url = AppConfig.baseURL.appendingPathComponent("data/series/\(encoded).json")
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VaultError.network("Không tải được thông tin tập phim.")
        }
        return try JSONDecoder().decode(SeriesDetail.self, from: data)
    }

    // MARK: - Crypto primitives

    private func fetchAndDecrypt(path: String, queryVersion: String, key: SymmetricKey) async throws -> Data {
        var components = URLComponents(url: AppConfig.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "v", value: queryVersion)]
        guard let url = components?.url else {
            throw VaultError.network("Đường dẫn dữ liệu không hợp lệ.")
        }

        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw VaultError.network("Máy chủ trả lỗi \((response as? HTTPURLResponse)?.statusCode ?? 0).")
        }
        return try decryptAESGCM(payload: data, key: key)
    }

    private func verifyKey(_ key: SymmetricKey, meta: VaultMeta) -> Bool {
        guard let verifierData = Data(base64Encoded: meta.verifier),
              let plain = try? decryptAESGCM(payload: verifierData, key: key),
              let text = String(data: plain, encoding: .utf8) else {
            return false
        }
        return text == AppConfig.vaultVerifierText
    }

    private func decryptAESGCM(payload: Data, key: SymmetricKey) throws -> Data {
        // 12-byte IV + ciphertext + 16-byte tag
        guard payload.count > 28 else { throw VaultError.corruptedPayload }
        let ivRange = payload.startIndex..<(payload.startIndex + 12)
        let tagRange = (payload.endIndex - 16)..<payload.endIndex
        let ctRange = (payload.startIndex + 12)..<(payload.endIndex - 16)

        let nonce = try AES.GCM.Nonce(data: payload[ivRange])
        let box = try AES.GCM.SealedBox(
            nonce: nonce,
            ciphertext: payload[ctRange],
            tag: payload[tagRange]
        )
        return try AES.GCM.open(box, using: key)
    }

    private func deriveKeyPBKDF2(password: String, salt: Data, iterations: Int, keyLength: Int) throws -> Data {
        guard let passwordData = password.data(using: .utf8) else {
            throw VaultError.invalidKeyDerivation
        }
        var derived = Data(count: keyLength)
        let status = derived.withUnsafeMutableBytes { derivedBytes in
            salt.withUnsafeBytes { saltBytes in
                passwordData.withUnsafeBytes { pwBytes in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        pwBytes.bindMemory(to: Int8.self).baseAddress,
                        passwordData.count,
                        saltBytes.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        UInt32(iterations),
                        derivedBytes.bindMemory(to: UInt8.self).baseAddress,
                        keyLength
                    )
                }
            }
        }
        guard status == kCCSuccess else {
            throw VaultError.invalidKeyDerivation
        }
        return derived
    }

    // MARK: - Lockout guard

    private struct GuardState: Codable {
        var fails: Int
        var lockUntil: Double
    }

    private func readGuard() -> GuardState {
        guard let data = UserDefaults.standard.data(forKey: guardKey),
              let state = try? JSONDecoder().decode(GuardState.self, from: data) else {
            return GuardState(fails: 0, lockUntil: 0)
        }
        return state
    }

    private func recordFailure() -> GuardState {
        var state = readGuard()
        state.fails += 1
        if state.fails >= AppConfig.maxLoginAttempts {
            state.lockUntil = Date().timeIntervalSince1970 + AppConfig.lockoutDuration
            state.fails = 0
        }
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: guardKey)
        }
        return state
    }

    private func clearGuard() {
        UserDefaults.standard.removeObject(forKey: guardKey)
    }

    // MARK: - Cache file

    private func catalogCacheURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent(catalogCacheName)
    }

    private func saveCatalogCache(_ data: Data) {
        guard let url = catalogCacheURL() else { return }
        try? data.write(to: url, options: .atomic)
    }

    // MARK: - Keychain helpers

    private func saveKeychain(_ data: Data) {
        deleteKeychain()
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    private func readKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { return nil }
        return result as? Data
    }

    private func deleteKeychain() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(query as CFDictionary)
    }
}
