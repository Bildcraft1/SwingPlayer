import SwiftUI

// MARK: - Search

struct SearchView: View {
    @Environment(AppModel.self) private var app
    @AppStorage("search.lastQuery") private var query = ""
    @State private var result: SearchResult?
    @State private var isSearching = false
    @FocusState private var focused: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageTitle("Cerca")

                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Artisti, album, brani", text: $query)
                        .textFieldStyle(.plain)
                        .font(.system(size: 16))
                        .focused($focused)
                    if isSearching { ProgressView().controlSize(.small) }
                    if !query.isEmpty {
                        Button { query = "" } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
                .frame(maxWidth: .infinity)

                if let result {
                    results(result)
                } else if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ContentUnavailableView("Cerca nella tua libreria", systemImage: "magnifyingglass",
                                           description: Text("Trova artisti, album e brani sul tuo server Navidrome."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                }
            }
            .pagePadding()
        }
        .onAppear { focused = true }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard !q.isEmpty else { result = nil; return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let client = app.client else { return }
            isSearching = true
            let r = try? await client.search(q)
            if !Task.isCancelled { result = r }
            isSearching = false
        }
    }

    @ViewBuilder private func results(_ r: SearchResult) -> some View {
        let artists = r.artist ?? [], albums = r.album ?? [], songs = r.song ?? []
        if artists.isEmpty && albums.isEmpty && songs.isEmpty {
            ContentUnavailableView.search(text: query)
                .frame(maxWidth: .infinity, minHeight: 300)
        } else {
            VStack(alignment: .leading, spacing: 32) {
                if !artists.isEmpty {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader("Artisti")
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 22) {
                                ForEach(artists) { ArtistCard(artist: $0, width: 130) }
                            }
                        }
                        .scrollClipDisabled()
                    }
                }
                AlbumShelf(title: "Album", albums: albums)
                if !songs.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader("Brani")
                        SongList(songs: songs, style: .detailed)
                    }
                }
            }
        }
    }
}

// MARK: - Radio

struct RadioView: View {
    @Environment(AppModel.self) private var app
    @State private var stations: [RadioStation] = []
    @State private var isLoading = true
    @State private var error: String?

    private let palettes: [[Color]] = [
        [.pink, .red], [.orange, .pink], [.purple, .indigo], [.teal, .blue],
        [.green, .teal], [.indigo, .blue], [.red, .orange], [.mint, .green],
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageTitle("Radio")
                MixCard()

                VStack(alignment: .leading, spacing: 14) {
                    SectionHeader("Stazioni")
                    LoadState(isLoading: isLoading, error: error, isEmpty: stations.isEmpty,
                              emptyTitle: "Nessuna stazione radio", emptySymbol: "dot.radiowaves.left.and.right") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 20)],
                                  alignment: .leading, spacing: 20) {
                            ForEach(Array(stations.enumerated()), id: \.element.id) { i, station in
                                RadioCard(station: station, colors: palettes[i % palettes.count])
                            }
                        }
                    }
                }
            }
            .pagePadding()
        }
        .task {
            do { stations = try await app.client?.radioStations() ?? [] }
            catch { if !error.isCancellation { self.error = error.localizedDescription } }
            isLoading = false
        }
    }
}

struct RadioCard: View {
    @Environment(AppModel.self) private var app
    let station: RadioStation
    let colors: [Color]
    @State private var hovering = false

    private var isCurrent: Bool { app.player.radio?.id == station.id }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 70, weight: .bold))
                .foregroundStyle(.white.opacity(0.18))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(14)
            VStack(alignment: .leading, spacing: 3) {
                if isCurrent {
                    Label("IN RIPRODUZIONE", systemImage: "waveform")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Text(station.name)
                    .font(.title3.bold())
                    .foregroundStyle(.white)
                    .lineLimit(2)
            }
            .padding(16)
        }
        .aspectRatio(1.6, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(hovering ? 1.02 : 1)
        .shadow(color: .black.opacity(hovering ? 0.25 : 0.12), radius: hovering ? 10 : 5, y: 3)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { app.player.playRadio(station) }
    }
}
