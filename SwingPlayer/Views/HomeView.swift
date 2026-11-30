import SwiftUI

struct HomeView: View {
    @Environment(AppModel.self) private var app

    @State private var newest: [Album] = []
    @State private var recent: [Album] = []
    @State private var frequent: [Album] = []
    @State private var random: [Album] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                PageTitle("Home")
                LoadState(isLoading: isLoading, error: error,
                          isEmpty: newest.isEmpty && random.isEmpty,
                          emptyTitle: "La libreria è vuota") {
                    VStack(alignment: .leading, spacing: 34) {
                        if let hero = random.first {
                            FeaturedCard(album: hero)
                        }
                        MixCard()
                        AlbumShelf(title: "Aggiunti di recente", albums: newest)
                        AlbumShelf(title: "Ascoltati di recente", albums: recent)
                        AlbumShelf(title: "I più ascoltati", albums: frequent)
                        AlbumShelf(title: "Da riscoprire", albums: Array(random.dropFirst()))
                    }
                }
            }
            .pagePadding()
        }
        .task { await load() }
    }

    private func load() async {
        guard let client = app.client else { return }
        do {
            async let n = client.albumList("newest", size: 24)
            async let r = client.albumList("recent", size: 24)
            async let f = client.albumList("frequent", size: 24)
            async let x = client.albumList("random", size: 25)
            (newest, recent, frequent, random) = try await (n, r, f, x)
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
        isLoading = false
    }
}

/// Large Apple Music–style banner featuring a single album.
struct FeaturedCard: View {
    @Environment(AppModel.self) private var app
    let album: Album
    /// Laid out from the width actually available, so the card never forces a
    /// minimum width on the window (which made the split view fight and crash).
    @State private var width: CGFloat = 900

    private var coverSize: CGFloat { width >= 640 ? 220 : width >= 460 ? 150 : 0 }

    var body: some View {
        ZStack(alignment: .leading) {
            CoverBackdrop(coverArt: album.coverArt,
                          shade: [.black.opacity(0.35), .black.opacity(0.15)])

            HStack(spacing: coverSize > 0 ? 30 : 0) {
                if coverSize > 0 {
                    CoverArtView(coverArt: album.coverArt, size: 600, cornerRadius: 10)
                        .frame(width: coverSize, height: coverSize)
                        .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                        .onTapGesture { app.open(.album(album.id)) }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("IN EVIDENZA")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.7))
                    Text(album.name)
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .onTapGesture { app.open(.album(album.id)) }
                    Text(album.artist ?? "")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.85))
                        .onTapGesture { if let id = album.artistId { app.open(.artist(id)) } }
                    Text([album.genre, album.year.map(String.init)].compactMap { $0 }.joined(separator: " · "))
                        .font(.callout)
                        .foregroundStyle(.white.opacity(0.65))
                    Spacer().frame(height: 6)
                    PlayShuffleButtons(play: { app.playAlbum(album.id) },
                                       shuffle: { app.playAlbum(album.id, shuffle: true) },
                                       compact: width < 560)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
            .padding(width >= 460 ? 36 : 22)
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 300)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .environment(\.colorScheme, .dark)
    }
}

/// Banner that starts a random mix from the whole library.
struct MixCard: View {
    @Environment(AppModel.self) private var app
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [.pink, .purple, .indigo],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "shuffle")
                    .font(.system(size: 30, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 84, height: 84)

            VStack(alignment: .leading, spacing: 4) {
                Text("Mix casuale").font(.title3.bold())
                Text("100 brani scelti a caso dalla tua libreria.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            CircleIconButton(systemImage: "play.fill", size: 40) { app.playRandomMix() }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(Color.primary.opacity(hovering ? 0.08 : 0.05)))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { app.playRandomMix() }
    }
}
