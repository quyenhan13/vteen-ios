import SwiftUI

struct LibraryView: View {
    @EnvironmentObject private var store: AppStore

    @State private var segment = 0
    @State private var showClearConfirm = false

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12, alignment: .top)
    ]

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                VStack(spacing: 14) {
                    Picker("Thư viện", selection: $segment) {
                        Text("Yêu thích (\(store.favoriteMovies.count))").tag(0)
                        Text("Lịch sử (\(store.history.count))").tag(1)
                    }
                    .pickerStyle(SegmentedPickerStyle())
                    .padding(.horizontal, 16)

                    if segment == 0 {
                        favoritesList
                    } else {
                        historyList
                    }
                }
                .padding(.top, 8)
            }
            .navigationTitle("Thư viện")
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    if segment == 1 && !store.history.isEmpty {
                        Button("Xóa hết") {
                            showClearConfirm = true
                        }
                        .foregroundColor(.red.opacity(0.9))
                    }
                }
            }
            .alert("Xóa lịch sử xem?", isPresented: $showClearConfirm) {
                Button("Huỷ", role: .cancel) {}
                Button("Xóa", role: .destructive) { store.clearHistory() }
            } message: {
                Text("Toàn bộ tiến độ xem gần đây sẽ bị xóa khỏi thiết bị.")
            }
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }

    @ViewBuilder
    private var favoritesList: some View {
        let items = store.favoriteMovies
        if items.isEmpty {
            emptyState(
                icon: "heart.slash",
                title: "Chưa có phim yêu thích",
                subtitle: "Bấm biểu tượng trái tim trong trang chi tiết phim để lưu vào đây."
            )
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(items) { movie in
                        NavigationLink(destination: MovieDetailView(movie: movie)) {
                            MoviePosterCard(movie: movie)
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(16)
            }
        }
    }

    @ViewBuilder
    private var historyList: some View {
        if store.history.isEmpty {
            emptyState(
                icon: "clock.arrow.circlepath",
                title: "Chưa có lịch sử xem",
                subtitle: "Những bộ phim bạn xem sẽ tự động lưu lại tập đang xem dở."
            )
        } else {
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: 12) {
                    ForEach(store.history) { entry in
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
                            HStack(spacing: 12) {
                                PosterImageView(url: entry.resolvedPosterURL, cornerRadius: 10)
                                    .frame(width: 72, height: 96)

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.displayName)
                                        .font(.system(size: 15, weight: .bold))
                                        .foregroundColor(.white)
                                        .lineLimit(2)

                                    Text("Đang xem Tập \(entry.episodeNumber)")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundColor(Theme.cyan)

                                    if entry.durationSeconds > 1 {
                                        ProgressView(value: entry.progressFraction)
                                            .tint(Theme.cyan)
                                        Text("\(formatTime(entry.positionSeconds)) / \(formatTime(entry.durationSeconds))")
                                            .font(.system(size: 11))
                                            .foregroundColor(Theme.secondaryText)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(Theme.tertiaryText)
                            }
                            .padding(10)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Theme.border, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PlainButtonStyle())
                    }
                }
                .padding(16)
            }
        }
    }

    private func emptyState(icon: String, title: String, subtitle: String) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon)
                .font(.system(size: 42))
                .foregroundColor(Theme.tertiaryText)
            Text(title)
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(.white)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundColor(Theme.secondaryText)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        let m = (total % 3600) / 60
        let s = total % 60
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }
}
