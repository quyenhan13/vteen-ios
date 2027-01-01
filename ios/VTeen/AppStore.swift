import Foundation
import SwiftUI

@MainActor
final class AppStore: ObservableObject {
    enum Phase: Equatable {
        case bootstrapping
        case locked
        case ready
    }

    @Published var phase: Phase = .bootstrapping
    @Published var catalog: [MovieItem] = []
    @Published var isLoadingCatalog = false
    @Published var catalogError: String?
    @Published var unlockError: String?
    @Published var isUnlocking = false
    @Published var currentUsername: String?

    @Published var selectedTab: Int = 0
    @Published var pendingDeepLinkSlug: String?

    @Published var favorites: Set<String> = []
    @Published var history: [WatchHistoryEntry] = []
    @Published var activePlayback: PlaybackRequest?

    private var seriesCache: [String: SeriesDetail] = [:]

    private let favoritesKey = "vteen.favorites.v1"
    private let historyKey = "vteen.history.v1"

    init() {
        loadLocalState()
    }

    // MARK: - Bootstrap & Auth

    func bootstrap() async {
        phase = .bootstrapping
        catalogError = nil
        unlockError = nil

        if VaultService.shared.savedToken() != nil {
            currentUsername = VaultService.shared.savedUsername()
            phase = .ready
            let cached = VaultService.shared.loadCachedCatalog()
            if !cached.isEmpty { catalog = cached }
            await refreshCatalog()
        } else {
            phase = .locked
        }
    }

    func login(username: String, password: String) async {
        isUnlocking = true
        unlockError = nil
        defer { isUnlocking = false }

        do {
            let user = try await VaultService.shared.login(username: username, password: password)
            currentUsername = user.username
            phase = .ready
            await refreshCatalog()
        } catch {
            unlockError = error.localizedDescription
        }
    }

    func lockVault() {
        Task {
            await VaultService.shared.logout()
        }
        currentUsername = nil
        catalog = []
        seriesCache.removeAll()
        phase = .locked
    }

    func refreshCatalog() async {
        isLoadingCatalog = true
        catalogError = nil
        defer { isLoadingCatalog = false }

        do {
            let items = try await VaultService.shared.fetchCatalogAPI()
            catalog = items
            // Always drop cached series details on catalog refresh so updated episodes/links appear immediately
            seriesCache.removeAll()
        } catch VaultError.unauthorized {
            VaultService.shared.clearSession()
            currentUsername = nil
            unlockError = "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
            phase = .locked
        } catch {
            if catalog.isEmpty {
                catalogError = error.localizedDescription
            }
        }
    }

    func clearCache() {
        VaultService.shared.clearCatalogCache()
        seriesCache.removeAll()
        URLCache.shared.removeAllCachedResponses()
    }

    // MARK: - Series detail

    func cachedSeries(slug: String) -> SeriesDetail? {
        seriesCache[slug]
    }

    func loadSeries(slug: String, forceRefresh: Bool = false) async throws -> SeriesDetail {
        if !forceRefresh, let cached = seriesCache[slug] {
            return cached
        }
        do {
            let detail = try await VaultService.shared.fetchSeriesAPI(slug: slug)
            seriesCache[slug] = detail
            return detail
        } catch VaultError.unauthorized {
            VaultService.shared.clearSession()
            currentUsername = nil
            unlockError = "Phiên đăng nhập đã hết hạn. Vui lòng đăng nhập lại."
            phase = .locked
            throw VaultError.unauthorized
        }
    }

    // MARK: - Filtering & Sorting

    func filteredMovies(query: String, genre: MovieGenre, sort: MovieSort) -> [MovieItem] {
        var list = catalog
        if genre != .all {
            list = list.filter { ($0.genre ?? "").lowercased() == genre.rawValue }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let folded = trimmed.searchFolded
            list = list.filter { item in
                item.displayName.searchFolded.contains(folded) ||
                item.slug.lowercased().contains(folded)
            }
        }

        switch sort {
        case .popular:
            list.sort { ($0.popularity ?? 0) > ($1.popularity ?? 0) }
        case .newest:
            list.sort {
                let y0 = $0.year ?? 0
                let y1 = $1.year ?? 0
                if y0 != y1 { return y0 > y1 }
                return ($0.popularity ?? 0) > ($1.popularity ?? 0)
            }
        case .rating:
            list.sort {
                let r0 = $0.rating ?? 0
                let r1 = $1.rating ?? 0
                if r0 != r1 { return r0 > r1 }
                return ($0.popularity ?? 0) > ($1.popularity ?? 0)
            }
        case .title:
            list.sort { $0.displayName.localizedCompare($1.displayName) == .orderedAscending }
        }
        return list
    }

    var heroMovie: MovieItem? {
        catalog.max { ($0.popularity ?? 0) < ($1.popularity ?? 0) }
    }

    var favoriteMovies: [MovieItem] {
        catalog.filter { favorites.contains($0.slug) }
    }

    // MARK: - Favorites

    func isFavorite(_ slug: String) -> Bool {
        favorites.contains(slug)
    }

    func toggleFavorite(_ slug: String) {
        if favorites.contains(slug) {
            favorites.remove(slug)
        } else {
            favorites.insert(slug)
        }
        saveFavorites()
    }

    // MARK: - Watch history

    func historyEntry(for slug: String) -> WatchHistoryEntry? {
        history.first { $0.slug == slug }
    }

    func recordProgress(
        series: SeriesDetail,
        episode: Episode,
        position: Double,
        duration: Double
    ) {
        let entry = WatchHistoryEntry(
            slug: series.slug,
            displayName: series.seriesName,
            poster: series.poster,
            episodeNumber: episode.episode,
            episodeTitle: episode.displayTitle,
            positionSeconds: max(0, position),
            durationSeconds: max(0, duration),
            updatedAt: Date()
        )
        history.removeAll { $0.slug == series.slug }
        history.insert(entry, at: 0)
        if history.count > 50 {
            history = Array(history.prefix(50))
        }
        saveHistory()
    }

    func clearHistory() {
        history.removeAll()
        saveHistory()
    }

    // MARK: - Playback

    func play(series: SeriesDetail, episode: Episode, serverIndex: Int = 0) {
        let saved = historyEntry(for: series.slug)
        let resume = (saved?.episodeNumber == episode.episode && (saved?.positionSeconds ?? 0) > 10)
            ? (saved?.positionSeconds ?? 0)
            : 0
        activePlayback = PlaybackRequest(
            series: series,
            episode: episode,
            initialServerIndex: serverIndex,
            startTime: resume
        )
    }

    // MARK: - Deep links (`vteen://xem/<slug>`)

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "vteen" else { return }
        let host = (url.host ?? "").lowercased()
        let parts = url.pathComponents.filter { $0 != "/" && !$0.isEmpty }
        if host == "xem" || host == "phim", let slug = parts.first {
            pendingDeepLinkSlug = slug
            selectedTab = 0
        }
    }

    // MARK: - Persistence helpers

    private func loadLocalState() {
        if let savedFavs = UserDefaults.standard.array(forKey: favoritesKey) as? [String] {
            favorites = Set(savedFavs)
        }
        if let data = UserDefaults.standard.data(forKey: historyKey),
           let decoded = try? JSONDecoder().decode([WatchHistoryEntry].self, from: data) {
            history = decoded
        }
    }

    private func saveFavorites() {
        UserDefaults.standard.set(Array(favorites), forKey: favoritesKey)
    }

    private func saveHistory() {
        if let data = try? JSONEncoder().encode(history) {
            UserDefaults.standard.set(data, forKey: historyKey)
        }
    }
}
