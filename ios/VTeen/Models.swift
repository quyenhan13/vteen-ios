import Foundation

enum AppConfig {
    static let baseURL = URL(string: "https://vteen.shop")!
    static let apiBases: [URL] = [
        URL(string: "https://vps-api.vteen.shop")!,
        URL(string: "https://api.vteen.shop")!
    ]
    static let appVersion = "1.0.0"
    static let vaultVerifierText = "VTEEN_VAULT_OK_V1"
    static let maxLoginAttempts = 5
    static let lockoutDuration: TimeInterval = 5 * 60
}

// MARK: - REST API

struct APIUser: Codable, Equatable {
    let username: String
    let role: String?
}

struct LoginResponse: Codable {
    let ok: Bool?
    let token: String?
    let user: APIUser?
    let error: String?
}

struct CatalogAPIResponse: Codable {
    let items: [MovieItem]
}

struct PlayAPIResponse: Codable {
    let ok: Bool?
    let url: String?
    let error: String?
}

struct ServerOption: Identifiable, Equatable, Hashable {
    var id: Int { number }
    let number: Int // 1 or 2
    let label: String
    let directURL: URL?
}

// MARK: - Vault

struct VaultMeta: Codable {
    let v: Int?
    let alg: String?
    let kdf: String?
    let iterations: Int
    let salt: String
    let verifier: String
    let catalogHash: String?
    let seriesCount: Int?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case v, alg, kdf, iterations, salt, verifier
        case catalogHash = "catalog_hash"
        case seriesCount = "series_count"
        case updatedAt = "updated_at"
    }
}

// MARK: - Catalog & Series

struct MovieItem: Codable, Identifiable, Equatable, Hashable {
    var id: String { slug }

    let slug: String
    let displayName: String
    let poster: String?
    let type: String?
    let genre: String?
    let year: Int?
    let rating: Double?
    let popularity: Double?
    let totalEps: Int?
    let latestEp: Int?
    let updatedAt: String?

    enum CodingKeys: String, CodingKey {
        case slug, poster, type, genre, year, rating, popularity
        case displayName = "display_name"
        case totalEps = "total_eps"
        case latestEp = "latest_ep"
        case updatedAt = "updated_at"
    }

    var resolvedPosterURL: URL? {
        URLNormalizer.posterURL(from: poster)
    }

    var genreLabel: String {
        switch (genre ?? "").lowercased() {
        case "co-trang": return "Cổ trang"
        case "hien-dai": return "Hiện đại"
        default: return "Khác"
        }
    }

    var episodeBadge: String {
        let total = totalEps ?? latestEp ?? 0
        if (type ?? "") == "single" || total == 1 {
            return "Full"
        }
        return total > 0 ? "\(total) tập" : "Series"
    }

    var ratingText: String? {
        guard let r = rating, r > 0 else { return nil }
        return String(format: "%.1f", r)
    }
}

struct SeriesDetail: Codable, Identifiable, Equatable {
    var id: String { slug }

    let slug: String
    let seriesName: String
    let poster: String?
    let type: String?
    let description: String?
    let updatedAt: String?
    let episodes: [Episode]

    enum CodingKeys: String, CodingKey {
        case slug, poster, type, description, episodes
        case seriesName = "series_name"
        case updatedAt = "updated_at"
    }

    var resolvedPosterURL: URL? {
        URLNormalizer.posterURL(from: poster)
    }

    var sortedEpisodes: [Episode] {
        episodes.sorted { $0.episode < $1.episode }
    }
}

struct Episode: Codable, Identifiable, Equatable, Hashable {
    let id: Int
    let episode: Int
    let title: String?
    let embedLink: String?
    let embedLink2: String?
    let hasSV1: Bool?
    let hasSV2: Bool?
    let sv1Label: String?
    let sv2Label: String?

    enum CodingKeys: String, CodingKey {
        case id, episode, title
        case embedLink = "embed_link"
        case embedLink2 = "embed_link_2"
        case hasSV1 = "has_sv1"
        case hasSV2 = "has_sv2"
        case sv1Label = "sv1_label"
        case sv2Label = "sv2_label"
    }

    var displayTitle: String {
        let t = (title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? "Tập \(episode)" : t
    }

    var availableServerOptions: [ServerOption] {
        var list: [ServerOption] = []
        let u1 = URLNormalizer.streamURL(from: embedLink)
        let u2 = URLNormalizer.streamURL(from: embedLink2)
        let sv1Available = (hasSV1 == true) || u1 != nil
        let sv2Available = (hasSV2 == true) || u2 != nil

        let label1 = nonEmpty(sv1Label) ?? "VIETSUB"
        if sv1Available {
            list.append(ServerOption(number: 1, label: label1, directURL: u1))
        }
        if sv2Available {
            let fallback2 = (label1.uppercased().contains("THUY") || label1.uppercased().contains("LỒNG")) ? "VIETSUB" : "DỰ PHÒNG"
            let label2 = nonEmpty(sv2Label) ?? fallback2
            list.append(ServerOption(number: 2, label: label2, directURL: u2))
        }
        return list
    }

    var hasAnyServer: Bool {
        !availableServerOptions.isEmpty
    }

    var servers: [StreamServer] {
        availableServerOptions.compactMap { opt in
            guard let url = opt.directURL else { return nil }
            return StreamServer(id: opt.number, label: opt.label, url: url)
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let v = value?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else {
            return nil
        }
        return v
    }
}

struct StreamServer: Identifiable, Equatable, Hashable {
    let id: Int
    let label: String
    let url: URL

    var isDirectVideo: Bool {
        let lower = url.absoluteString.lowercased()
        if lower.contains(".m3u8") { return true }
        let ext = url.pathExtension.lowercased()
        return ["mp4", "mov", "m4v", "webm"].contains(ext)
    }

    var youtubeID: String? {
        let host = (url.host ?? "").lowercased()
        guard host.contains("youtube.com") || host.contains("youtube-nocookie.com") || host == "youtu.be" else {
            return nil
        }
        if let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let v = components.queryItems?.first(where: { $0.name == "v" })?.value,
           !v.isEmpty {
            return v
        }
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        if host == "youtu.be" { return parts.first }
        if let idx = parts.firstIndex(where: { $0 == "embed" || $0 == "v" }), idx + 1 < parts.count {
            return parts[idx + 1]
        }
        return nil
    }
}

// MARK: - Playback request

struct PlaybackRequest: Identifiable, Equatable {
    var id: String { "\(series.slug)-\(episode.episode)-\(initialServerIndex)" }
    let series: SeriesDetail
    let episode: Episode
    let initialServerIndex: Int
    let startTime: Double
}

// MARK: - Local persistence

struct WatchHistoryEntry: Codable, Identifiable, Equatable {
    var id: String { slug }
    let slug: String
    let displayName: String
    let poster: String?
    let episodeNumber: Int
    let episodeTitle: String
    let positionSeconds: Double
    let durationSeconds: Double
    let updatedAt: Date

    var progressFraction: Double {
        guard durationSeconds > 1 else { return 0 }
        return min(max(positionSeconds / durationSeconds, 0), 1)
    }

    var resolvedPosterURL: URL? {
        URLNormalizer.posterURL(from: poster)
    }
}

// MARK: - Filters

enum MovieGenre: String, CaseIterable, Identifiable {
    case all = "all"
    case coTrang = "co-trang"
    case hienDai = "hien-dai"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .all: return "Tất cả"
        case .coTrang: return "Cổ trang"
        case .hienDai: return "Hiện đại"
        }
    }
}

enum MovieSort: String, CaseIterable, Identifiable {
    case popular
    case newest
    case rating
    case title

    var id: String { rawValue }

    var label: String {
        switch self {
        case .popular: return "Phổ biến"
        case .newest: return "Mới nhất"
        case .rating: return "Đánh giá cao"
        case .title: return "Tên A–Z"
        }
    }
}

// MARK: - Helpers

enum URLNormalizer {
    static func posterURL(from raw: String?) -> URL? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("http://") || trimmed.hasPrefix("https://") {
            return URL(string: trimmed)
        }
        let cleaned = trimmed.hasPrefix("/") ? String(trimmed.dropFirst()) : trimmed
        return AppConfig.baseURL.appendingPathComponent(cleaned)
    }

    static func streamURL(from raw: String?) -> URL? {
        guard var link = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !link.isEmpty else {
            return nil
        }
        let lower = link.lowercased()
        if lower.hasPrefix("javascript:") || lower.hasPrefix("vbscript:") || lower.hasPrefix("data:") {
            return nil
        }
        if let id = firstCapture(in: link, pattern: #"clbphimxua\.com/clbpx\.html\?v=([A-Za-z0-9_-]+)"#) {
            link = "https://abysscdn.com/?v=\(id)"
        } else if let id = firstCapture(in: link, pattern: #"short\.icu/([A-Za-z0-9_-]+)"#) {
            link = "https://abysscdn.com/?v=\(id)"
        } else if let id = firstCapture(in: link, pattern: #"drive\.google\.com/.*?/d/([a-zA-Z0-9_-]+)"#) {
            link = "https://drive.google.com/file/d/\(id)/preview"
        } else if let id = firstCapture(in: link, pattern: #"ok\.ru/video/(\d+)"#) {
            link = "https://ok.ru/videoembed/\(id)"
        } else if let id = firstCapture(in: link, pattern: #"(?:(?:www\.|geo\.)?dailymotion\.com/(?:embed/video/|video/|player(?:/[a-z0-9]+)?\.html\?video=)|dai\.ly/)([a-z0-9]+)"#) {
            link = "https://geo.dailymotion.com/player/xtv3w.html?video=\(id)"
        }
        guard let url = URL(string: link), let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else {
            return nil
        }
        return url
    }

    private static func firstCapture(in text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, range: range),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }
}

extension String {
    /// Lowercased Vietnamese-friendly folded string for accent-insensitive search.
    var searchFolded: String {
        folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "vi_VN"))
            .replacingOccurrences(of: "đ", with: "d")
            .replacingOccurrences(of: "Đ", with: "d")
            .lowercased()
    }
}
