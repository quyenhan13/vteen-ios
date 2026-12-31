import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: AppStore

    @State private var selectedGenre: MovieGenre = .all
    @State private var selectedSort: MovieSort = .popular
    @State private var activeDeepLinkMovie: MovieItem?

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12, alignment: .top)
    ]

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                if store.catalog.isEmpty && store.isLoadingCatalog {
                    VStack(spacing: 14) {
                        ProgressView().tint(Theme.cyan)
                        Text("Đang tải kho phim...")
                            .font(.system(size: 14))
                            .foregroundColor(Theme.secondaryText)
                    }
                } else if store.catalog.isEmpty, let err = store.catalogError {
                    errorState(err)
                } else {
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVStack(alignment: .leading, spacing: 22) {
                            if let hero = store.heroMovie {
                                heroBanner(hero)
                            }

                            if !store.history.isEmpty {
                                continueWatchingSection
                            }

                            filterBar

                            catalogGrid
                        }
                        .padding(.bottom, 28)
                    }
                    .refreshable {
                        await store.refreshCatalog()
                    }
                }

                // Hidden NavigationLink for deep links (`vteen://xem/<slug>`)
                NavigationLink(
                    isActive: Binding(
                        get: { activeDeepLinkMovie != nil },
                        set: { if !$0 { activeDeepLinkMovie = nil } }
                    ),
                    destination: {
                        if let movie = activeDeepLinkMovie {
                            MovieDetailView(movie: movie)
                        }
                    },
                    label: { EmptyView() }
                )
            }
            .navigationTitle("VTEEN")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        ForEach(MovieSort.allCases) { option in
                            Button {
                                selectedSort = option
                            } label: {
                                if selectedSort == option {
                                    Label(option.label, systemImage: "checkmark")
                                } else {
                                    Text(option.label)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down.circle")
                            .font(.system(size: 18))
                            .foregroundColor(.white)
                    }
                }
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
        .onChange(of: store.pendingDeepLinkSlug) { slug in
            guard let slug = slug else { return }
            if let match = store.catalog.first(where: { $0.slug == slug }) {
                activeDeepLinkMovie = match
            } else {
                activeDeepLinkMovie = MovieItem(
                    slug: slug,
                    displayName: slug,
                    poster: nil,
                    type: "series",
                    genre: nil,
                    year: nil,
                    rating: nil,
                    popularity: nil,
                    totalEps: nil,
                    latestEp: nil,
                    updatedAt: nil
                )
            }
            store.pendingDeepLinkSlug = nil
        }
    }

    // MARK: - Hero Banner

    private func heroBanner(_ movie: MovieItem) -> some View {
        NavigationLink(destination: MovieDetailView(movie: movie)) {
            ZStack(alignment: .bottomLeading) {
                PosterImageView(url: movie.resolvedPosterURL, cornerRadius: 20)
                    .frame(height: 250)
                    .frame(maxWidth: .infinity)

                LinearGradient(
                    colors: [
                        Color.black.opacity(0.05),
                        Color.black.opacity(0.55),
                        Color.black.opacity(0.94)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("NỔI BẬT")
                            .font(.system(size: 10, weight: .black))
                            .foregroundColor(.black)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Theme.cyanGradient, in: Capsule())

                        if let rating = movie.ratingText {
                            HStack(spacing: 3) {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10))
                                    .foregroundColor(.yellow)
                                Text(rating)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(.white)
                            }
                        }

                        if let year = movie.year, year > 0 {
                            Text(String(year))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.white.opacity(0.85))
                        }

                        Text(movie.episodeBadge)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(.white.opacity(0.85))
                    }

                    Text(movie.displayName)
                        .font(.system(size: 24, weight: .black, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(2)

                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                            .font(.system(size: 12, weight: .bold))
                        Text("Xem ngay")
                            .font(.system(size: 13, weight: .bold))
                    }
                    .foregroundColor(.black)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(Color.white, in: Capsule())
                    .padding(.top, 2)
                }
                .padding(18)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )
            .padding(.horizontal, 16)
        }
        .buttonStyle(PlainButtonStyle())
    }

    // MARK: - Continue Watching

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tiếp tục xem")
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(store.history.prefix(12)) { entry in
                        NavigationLink(
                            destination: MovieDetailView(
                                movie: store.catalog.first(where: { $0.slug == entry.slug }) ?? MovieItem(
                                    slug: entry.slug,
                                    displayName: entry.displayName,
                                    poster: entry.poster,
                                    type: "series",
                                    genre: nil,
                                    year: nil,
                                    rating: nil,
                                    popularity: nil,
                                    totalEps: nil,
                                    latestEp: entry.episodeNumber,
                                    updatedAt: nil
                                )
                            )
                        ) {
                            continueCard(entry)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private func continueCard(_ entry: WatchHistoryEntry) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomLeading) {
                PosterImageView(url: entry.resolvedPosterURL, cornerRadius: 12)
                    .frame(width: 156, height: 96)

                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(0.75)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Tập \(entry.episodeNumber)")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.black.opacity(0.65), in: Capsule())
                        Spacer()
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 20))
                            .foregroundColor(.white)
                    }
                    if entry.progressFraction > 0.01 {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.28))
                                Capsule().fill(Theme.cyan)
                                    .frame(width: geo.size.width * entry.progressFraction)
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(8)
            }
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Theme.border, lineWidth: 1)
            )

            Text(entry.displayName)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .frame(width: 156, alignment: .leading)
        }
    }

    // MARK: - Filter Bar

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(MovieGenre.allCases) { genre in
                    let active = selectedGenre == genre
                    Button {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            selectedGenre = genre
                        }
                    } label: {
                        Text(genre.label)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundColor(active ? .black : .white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(
                                Group {
                                    if active {
                                        Capsule().fill(Theme.cyanGradient)
                                    } else {
                                        Capsule().fill(Theme.surface)
                                    }
                                }
                            )
                            .overlay(
                                Capsule().stroke(active ? Color.clear : Theme.border, lineWidth: 1)
                            )
                    }
                }

                Divider()
                    .frame(height: 18)
                    .background(Theme.border)
                    .padding(.horizontal, 4)

                Text(selectedSort.label)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(Theme.secondaryText)
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: - Grid

    private var catalogGrid: some View {
        let items = store.filteredMovies(query: "", genre: selectedGenre, sort: selectedSort)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("\(items.count) phim")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Theme.secondaryText)
                Spacer()
            }
            .padding(.horizontal, 16)

            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(items) { movie in
                    NavigationLink(destination: MovieDetailView(movie: movie)) {
                        MoviePosterCard(movie: movie)
                    }
                    .buttonStyle(PlainButtonStyle())
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 40))
                .foregroundColor(Theme.secondaryText)
            Text(message)
                .font(.system(size: 14))
                .foregroundColor(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 32)
            Button {
                Task { await store.refreshCatalog() }
            } label: {
                Text("THỬ LẠI")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 11)
                    .background(Theme.cyanGradient, in: Capsule())
            }
        }
    }
}
