import SwiftUI

struct SearchView: View {
    @EnvironmentObject private var store: AppStore

    @State private var query = ""
    @State private var selectedGenre: MovieGenre = .all

    private let columns = [
        GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12, alignment: .top)
    ]

    var body: some View {
        NavigationView {
            ZStack {
                Theme.background.ignoresSafeArea()

                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(Theme.secondaryText)
                            TextField("Tìm tên phim (có dấu hoặc không dấu)...", text: $query)
                                .foregroundColor(.white)
                                .autocapitalization(.none)
                                .disableAutocorrection(true)
                            if !query.isEmpty {
                                Button {
                                    query = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundColor(Theme.secondaryText)
                                }
                            }
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Theme.border, lineWidth: 1)
                        )
                        .padding(.horizontal, 16)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(MovieGenre.allCases) { genre in
                                    let active = selectedGenre == genre
                                    Button {
                                        selectedGenre = genre
                                    } label: {
                                        Text(genre.label)
                                            .font(.system(size: 12.5, weight: .bold))
                                            .foregroundColor(active ? .black : .white)
                                            .padding(.horizontal, 14)
                                            .padding(.vertical, 7)
                                            .background(
                                                Group {
                                                    if active {
                                                        Capsule().fill(Theme.cyanGradient)
                                                    } else {
                                                        Capsule().fill(Theme.surface)
                                                    }
                                                }
                                            )
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                        }

                        let results = store.filteredMovies(query: query, genre: selectedGenre, sort: .popular)
                        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

                        Text(trimmed.isEmpty ? "Gợi ý phổ biến" : "Kết quả: \(results.count) phim")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(Theme.secondaryText)
                            .padding(.horizontal, 16)

                        if results.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "film.stack")
                                    .font(.system(size: 38))
                                    .foregroundColor(Theme.tertiaryText)
                                Text("Không tìm thấy phim phù hợp")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(Theme.secondaryText)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 60)
                        } else {
                            LazyVGrid(columns: columns, spacing: 16) {
                                ForEach(trimmed.isEmpty ? Array(results.prefix(30)) : results) { movie in
                                    NavigationLink(destination: MovieDetailView(movie: movie)) {
                                        MoviePosterCard(movie: movie)
                                    }
                                    .buttonStyle(PlainButtonStyle())
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("Tìm kiếm")
            .navigationBarTitleDisplayMode(.large)
        }
        .navigationViewStyle(StackNavigationViewStyle())
    }
}
