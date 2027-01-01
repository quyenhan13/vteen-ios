import SwiftUI

struct MovieDetailView: View {
    let movie: MovieItem

    @EnvironmentObject private var store: AppStore

    @State private var detail: SeriesDetail?
    @State private var isLoading = true
    @State private var errorMessage: String?

    private let episodeColumns = [
        GridItem(.adaptive(minimum: 74, maximum: 100), spacing: 10)
    ]

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 20) {
                    headerBanner

                    VStack(alignment: .leading, spacing: 16) {
                        actionButtons

                        if let desc = detail?.description, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("Nội dung")
                                    .font(.system(size: 16, weight: .bold))
                                    .foregroundColor(.white)
                                Text(desc)
                                    .font(.system(size: 14))
                                    .foregroundColor(Theme.secondaryText)
                                    .lineSpacing(4)
                            }
                        }

                        episodesSection
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 32)
            }
            .refreshable {
                await loadDetail(force: true)
            }
        }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    store.toggleFavorite(movie.slug)
                } label: {
                    Image(systemName: store.isFavorite(movie.slug) ? "heart.fill" : "heart")
                        .foregroundColor(store.isFavorite(movie.slug) ? Theme.magenta : .white)
                }
            }
        }
        .task(id: movie.slug) {
            await loadDetail(force: true)
        }
    }

    // MARK: - Header

    private var headerBanner: some View {
        ZStack(alignment: .bottomLeading) {
            PosterImageView(url: detail?.resolvedPosterURL ?? movie.resolvedPosterURL, cornerRadius: 0)
                .frame(height: 320)
                .frame(maxWidth: .infinity)

            LinearGradient(
                colors: [
                    Color.black.opacity(0.2),
                    Theme.background.opacity(0.75),
                    Theme.background
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            HStack(alignment: .bottom, spacing: 14) {
                PosterImageView(url: detail?.resolvedPosterURL ?? movie.resolvedPosterURL, cornerRadius: 12)
                    .frame(width: 102, height: 152)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.55), radius: 14, y: 6)

                VStack(alignment: .leading, spacing: 8) {
                    Text(detail?.seriesName ?? movie.displayName)
                        .font(.system(size: 22, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(3)

                    HStack(spacing: 8) {
                        if let rating = movie.ratingText {
                            Label(rating, systemImage: "star.fill")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundColor(.yellow)
                        }
                        if let year = movie.year, year > 0 {
                            badge(String(year))
                        }
                        badge(movie.genreLabel)
                    }

                    if let count = detail?.episodes.count, count > 0 {
                        Text("\(count) tập sẵn sàng")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(Theme.cyan)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .bold))
            .foregroundColor(.white.opacity(0.9))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.white.opacity(0.12), in: Capsule())
    }

    // MARK: - Actions

    private var actionButtons: some View {
        let saved = store.historyEntry(for: movie.slug)
        let targetEp = detail?.sortedEpisodes.first { $0.episode == saved?.episodeNumber } ?? detail?.sortedEpisodes.first

        return HStack(spacing: 12) {
            Button {
                if let d = detail, let ep = targetEp {
                    store.play(series: d, episode: ep, serverIndex: 0)
                }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill")
                    Text(saved != nil ? "Tiếp tục tập \(saved!.episodeNumber)" : "Xem ngay")
                        .font(.system(size: 15, weight: .heavy))
                }
                .foregroundColor(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(Theme.cyanGradient, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .disabled(targetEp == nil || detail == nil)
            .opacity(targetEp == nil ? 0.5 : 1)

            Button {
                store.toggleFavorite(movie.slug)
            } label: {
                Image(systemName: store.isFavorite(movie.slug) ? "heart.fill" : "heart")
                    .font(.system(size: 18, weight: .bold))
                    .foregroundColor(store.isFavorite(movie.slug) ? Theme.magenta : .white)
                    .frame(width: 50, height: 50)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Theme.border, lineWidth: 1)
                    )
            }
        }
    }

    // MARK: - Episodes

    @ViewBuilder
    private var episodesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Danh sách tập")
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(.white)

            if isLoading {
                HStack(spacing: 10) {
                    ProgressView().tint(Theme.cyan)
                    Text("Đang tải danh sách tập...")
                        .font(.system(size: 13))
                        .foregroundColor(Theme.secondaryText)
                }
                .padding(.vertical, 24)
            } else if let err = errorMessage {
                VStack(alignment: .leading, spacing: 10) {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundColor(Color(red: 1, green: 0.55, blue: 0.55))
                    Button("Thử lại") {
                        Task { await loadDetail() }
                    }
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(Theme.cyan)
                }
                .padding(.vertical, 12)
            } else if let d = detail, !d.sortedEpisodes.isEmpty {
                let currentEpNum = store.historyEntry(for: movie.slug)?.episodeNumber

                LazyVGrid(columns: episodeColumns, spacing: 10) {
                    ForEach(d.sortedEpisodes) { ep in
                        let isCurrent = currentEpNum == ep.episode
                        let hasLinks = ep.hasAnyServer

                        Button {
                            store.play(series: d, episode: ep, serverIndex: 0)
                        } label: {
                            VStack(spacing: 2) {
                                Text("Tập \(ep.episode)")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(isCurrent ? .black : (hasLinks ? .white : Theme.tertiaryText))

                                if let sv = ep.availableServerOptions.first?.label {
                                    Text(shortLabel(sv))
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundColor(isCurrent ? .black.opacity(0.75) : Theme.secondaryText)
                                        .lineLimit(1)
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 48)
                            .background(
                                Group {
                                    if isCurrent {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.cyanGradient)
                                    } else {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface)
                                    }
                                }
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(isCurrent ? Color.clear : Theme.border, lineWidth: 1)
                            )
                        }
                        .disabled(!hasLinks)
                    }
                }
            } else {
                Text("Bộ phim này chưa có tập nào.")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.secondaryText)
            }
        }
    }

    private func shortLabel(_ raw: String) -> String {
        let upper = raw.uppercased()
        if upper.contains("THUY") { return "TM" }
        if upper.contains("VIET") { return "VS" }
        if upper.contains("LỒNG") || upper.contains("LONG") { return "LT" }
        return String(upper.prefix(6))
    }

    private func loadDetail(force: Bool = false) async {
        // Show cached detail immediately (stale-while-revalidate) while fetching fresh episodes from API
        if detail == nil, let cached = store.cachedSeries(slug: movie.slug) {
            detail = cached
            isLoading = false
        } else if detail == nil {
            isLoading = true
        }
        errorMessage = nil
        do {
            detail = try await store.loadSeries(slug: movie.slug, forceRefresh: force)
        } catch {
            if detail == nil {
                errorMessage = error.localizedDescription
            }
        }
        isLoading = false
    }
}
