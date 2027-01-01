import SwiftUI

enum Theme {
    static let background = Color(red: 0.03, green: 0.03, blue: 0.05)
    static let surface = Color(red: 0.09, green: 0.09, blue: 0.14)
    static let surfaceElevated = Color(red: 0.14, green: 0.13, blue: 0.21)
    static let violet = Color(red: 0.45, green: 0.36, blue: 1.0)
    static let cyan = Color(red: 0.0, green: 0.91, blue: 1.0)
    static let magenta = Color(red: 1.0, green: 0.24, blue: 0.72)

    static let accentGradient = LinearGradient(
        colors: [violet, magenta],
        startPoint: .leading,
        endPoint: .trailing
    )

    static let cyanGradient = LinearGradient(
        colors: [Color(red: 0.78, green: 0.97, blue: 1.0), cyan],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )

    static let border = Color.white.opacity(0.09)
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.38)
}

/// In-memory + URLCache image loader so scrolling 900+ posters stays silky smooth (120fps)
/// without re-downloading or flickering.
final class PosterImageCache {
    static let shared = PosterImageCache()

    private let memory = NSCache<NSURL, UIImage>()
    private let session: URLSession

    private init() {
        memory.countLimit = 350
        memory.totalCostLimit = 60 * 1024 * 1024
        let config = URLSessionConfiguration.default
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.urlCache = URLCache.shared
        config.timeoutIntervalForRequest = 12
        self.session = URLSession(configuration: config)
    }

    func cached(for url: URL) -> UIImage? {
        memory.object(forKey: url as NSURL)
    }

    func load(url: URL) async -> UIImage? {
        if let hit = memory.object(forKey: url as NSURL) {
            return hit
        }
        var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 12)
        request.setValue("https://vteen.shop/", forHTTPHeaderField: "Referer")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode),
                  let image = UIImage(data: data) else {
                return nil
            }
            let cost = data.count
            memory.setObject(image, forKey: url as NSURL, cost: cost)
            return image
        } catch {
            return nil
        }
    }
}

/// Consistent poster image view with memory/disk caching and clean fallback.
/// Uses `overlay` over a flexible background so landscape images (e.g. 16:9 OG posters)
/// never expand their parent layout bounds inside grids or carousels.
struct PosterImageView: View {
    let url: URL?
    var cornerRadius: CGFloat = 12

    @State private var uiImage: UIImage?
    @State private var failed = false

    var body: some View {
        Theme.surface
            .overlay(
                Group {
                    if let img = uiImage ?? url.flatMap({ PosterImageCache.shared.cached(for: $0) }) {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFill()
                    } else if failed || url == nil {
                        placeholder
                    } else {
                        Theme.surface
                    }
                }
            )
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .task(id: url) {
                guard let url = url else { return }
                if let cached = PosterImageCache.shared.cached(for: url) {
                    uiImage = cached
                    failed = false
                    return
                }
                failed = false
                if let loaded = await PosterImageCache.shared.load(url: url) {
                    uiImage = loaded
                } else {
                    failed = true
                }
            }
    }

    private var placeholder: some View {
        VStack(spacing: 6) {
            Image(systemName: "film")
                .font(.system(size: 24, weight: .light))
                .foregroundColor(Theme.tertiaryText)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.surface)
    }
}

/// Compact reusable poster card used in grids and shelves.
struct MoviePosterCard: View {
    let movie: MovieItem

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Color.clear
                .aspectRatio(2 / 3, contentMode: .fit)
                .overlay(
                    PosterImageView(url: movie.resolvedPosterURL, cornerRadius: 12)
                )
                .overlay(
                    // Top badges
                    VStack {
                        HStack(spacing: 4) {
                            if let rating = movie.ratingText {
                                HStack(spacing: 2) {
                                    Image(systemName: "star.fill")
                                        .font(.system(size: 8))
                                        .foregroundColor(.yellow)
                                    Text(rating)
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundColor(.white)
                                }
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Color.black.opacity(0.72), in: Capsule())
                            }
                            Spacer(minLength: 0)
                            Text(movie.episodeBadge)
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 3)
                                .background(Theme.violet.opacity(0.88), in: Capsule())
                        }
                        .padding(6)
                        Spacer(minLength: 0)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Theme.border, lineWidth: 1)
                )
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

            Text(movie.displayName)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)

            if let year = movie.year, year > 0 {
                Text("\(String(year)) • \(movie.genreLabel)")
                    .font(.system(size: 10.5))
                    .foregroundColor(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }
}
