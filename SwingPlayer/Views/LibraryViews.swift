import SwiftUI

// MARK: - Recently added

struct RecentlyAddedView: View {
    @Environment(AppModel.self) private var app
    @State private var albums: [Album] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageTitle("Aggiunti di recente")
                LoadState(isLoading: isLoading, error: error, isEmpty: albums.isEmpty) {
                    AlbumGrid(albums: albums)
                }
            }
            .pagePadding()
        }
        .task {
            do { albums = try await app.client?.albumList("newest", size: 200) ?? [] }
            catch { if !error.isCancellation { self.error = error.localizedDescription } }
            isLoading = false
        }
    }
}

// MARK: - Albums

struct AlbumsView: View {
    /// Mirrors the sort options of Navidrome's album list.
    enum Sort: String, CaseIterable, Identifiable {
        case name, artist, year, recentlyAdded, recentlyPlayed, mostPlayed, starred, rating, random
        var id: String { rawValue }

        var label: String {
            switch self {
            case .name: String(localized: "Nome")
            case .artist: String(localized: "Artista")
            case .year: String(localized: "Anno")
            case .recentlyAdded: String(localized: "Aggiunti di recente")
            case .recentlyPlayed: String(localized: "Ascoltati di recente")
            case .mostPlayed: String(localized: "Più ascoltati")
            case .starred: String(localized: "Preferiti")
            case .rating: String(localized: "Valutazione")
            case .random: String(localized: "Casuale")
            }
        }

        var symbol: String {
            switch self {
            case .name: "textformat"
            case .artist: "music.microphone"
            case .year: "calendar"
            case .recentlyAdded: "calendar.badge.plus"
            case .recentlyPlayed: "clock.arrow.circlepath"
            case .mostPlayed: "flame"
            case .starred: "star"
            case .rating: "star.leadinghalf.filled"
            case .random: "shuffle"
            }
        }

        /// getAlbumList2 type plus any extra parameters.
        var request: (type: String, extra: [String: String]) {
            switch self {
            case .name: ("alphabeticalByName", [:])
            case .artist: ("alphabeticalByArtist", [:])
            case .year: ("byYear", ["fromYear": "0", "toYear": "9999"])
            case .recentlyAdded: ("newest", [:])
            case .recentlyPlayed: ("recent", [:])
            case .mostPlayed: ("frequent", [:])
            case .starred: ("starred", [:])
            case .rating: ("highest", [:])
            case .random: ("random", [:])
            }
        }

        /// Year is fetched oldest-first; Navidrome shows newest first by default.
        var serverOrderIsAscending: Bool { self != .year }
        var allowsDirection: Bool { self != .random }
    }

    @Environment(AppModel.self) private var app
    @AppStorage("albums.sort2") private var sort: Sort = .name
    @AppStorage("albums.descending") private var descending = false
    @State private var loaded: [Album] = []
    @State private var isLoading = true
    @State private var error: String?

    private var albums: [Album] {
        guard sort.allowsDirection else { return loaded }
        // "Descending" means the opposite of each sort's natural order.
        let reverse = sort.serverOrderIsAscending ? descending : !descending
        return reverse ? loaded.reversed() : loaded
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    PageTitle("Album")
                    if !loaded.isEmpty {
                        Text("\(loaded.count)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Picker("Ordina per", selection: $sort) {
                            ForEach(Sort.allCases) { Label($0.label, systemImage: $0.symbol).tag($0) }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Label(sort.label, systemImage: "arrow.up.arrow.down")
                    }
                    .fixedSize()
                    if sort.allowsDirection {
                        Button {
                            descending.toggle()
                        } label: {
                            Image(systemName: descending ? "arrow.down" : "arrow.up")
                                .frame(width: 16)
                        }
                        .help(descending ? "Ordine decrescente" : "Ordine crescente")
                    } else {
                        Button { Task { await load() } } label: {
                            Image(systemName: "arrow.clockwise").frame(width: 16)
                        }
                        .help("Rimescola")
                    }
                }
                LoadState(isLoading: isLoading, error: error, isEmpty: loaded.isEmpty,
                          emptyTitle: sort == .starred ? "Nessun album preferito" : "Nessun album") {
                    AlbumGrid(albums: albums)
                }
            }
            .pagePadding()
        }
        .task(id: sort) { await load() }
    }

    private func load() async {
        isLoading = true
        error = nil
        loaded = []
        do {
            let r = sort.request
            loaded = try await app.client?.allAlbums(r.type, extra: r.extra) ?? []
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
        isLoading = false
    }
}

// MARK: - Artists

struct ArtistsView: View {
    enum Source { case albumArtists, all }

    @Environment(AppModel.self) private var app
    let source: Source
    @State private var artists: [Artist] = []
    @State private var filter = ""
    @State private var isLoading = true
    @State private var error: String?

    private var filtered: [Artist] {
        filter.isEmpty ? artists : artists.filter { $0.name.localizedCaseInsensitiveContains(filter) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    PageTitle(source == .albumArtists ? "Artisti album" : "Artisti")
                    if !artists.isEmpty {
                        Text("\(artists.count)").foregroundStyle(.secondary)
                    }
                    Spacer()
                    TextField("Filtra", text: $filter)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 200)
                }
                LoadState(isLoading: isLoading, error: error, isEmpty: artists.isEmpty) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140, maximum: 190), spacing: 22, alignment: .top)],
                              alignment: .leading, spacing: 26) {
                        ForEach(filtered) { ArtistCard(artist: $0) }
                    }
                }
            }
            .pagePadding()
        }
        .task {
            guard let client = app.client else { return }
            do {
                artists = switch source {
                case .albumArtists: try await client.artists()
                case .all: try await client.allArtists()
                }
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
            isLoading = false
        }
    }
}

// MARK: - Genres

private func genreColors(_ name: String) -> [Color] {
    let palettes: [[Color]] = [
        [.pink, .red], [.orange, .pink], [.purple, .indigo], [.teal, .blue],
        [.green, .teal], [.indigo, .blue], [.red, .orange], [.mint, .green],
        [.blue, .purple], [.yellow, .orange], [.cyan, .teal], [.brown, .orange],
    ]
    let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
    return palettes[hash % palettes.count]
}

struct GenresView: View {
    @Environment(AppModel.self) private var app
    @State private var genres: [Genre] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageTitle("Generi")
                LoadState(isLoading: isLoading, error: error, isEmpty: genres.isEmpty,
                          emptyTitle: "Nessun genere", emptySymbol: "guitars") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190, maximum: 260), spacing: 18)],
                              alignment: .leading, spacing: 18) {
                        ForEach(genres) { GenreTile(genre: $0) }
                    }
                }
            }
            .pagePadding()
        }
        .task {
            do {
                genres = try await app.client?.genres()
                    .filter { ($0.albumCount ?? 0) > 0 || ($0.songCount ?? 0) > 0 }
                    .sorted { $0.value.localizedStandardCompare($1.value) == .orderedAscending } ?? []
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
            isLoading = false
        }
    }
}

private struct GenreTile: View {
    @Environment(AppModel.self) private var app
    let genre: Genre
    @State private var hovering = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: genreColors(genre.value), startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 54, weight: .bold))
                .foregroundStyle(.white.opacity(0.16))
                .rotationEffect(.degrees(-12))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .padding(12)
            VStack(alignment: .leading, spacing: 2) {
                Text(genre.value)
                    .font(.title3.bold())
                    .lineLimit(2)
                Text("\(genre.albumCount ?? 0) album · \(genre.songCount ?? 0) brani")
                    .font(.caption)
                    .opacity(0.8)
            }
            .foregroundStyle(.white)
            .padding(14)
        }
        .aspectRatio(1.7, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .scaleEffect(hovering ? 1.02 : 1)
        .shadow(color: .black.opacity(hovering ? 0.22 : 0.1), radius: hovering ? 9 : 4, y: 3)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture { app.open(.genre(genre.value)) }
        .contextMenu {
            Button("Riproduzione casuale", systemImage: "shuffle") { app.playGenre(genre.value) }
        }
    }
}

struct GenreDetailView: View {
    @Environment(AppModel.self) private var app
    let name: String
    @State private var albums: [Album] = []
    @State private var isLoading = true
    @State private var error: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .center, spacing: 18) {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(LinearGradient(colors: genreColors(name), startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 84, height: 84)
                        .overlay(Image(systemName: "music.quarternote.3").font(.system(size: 34, weight: .bold)).foregroundStyle(.white))
                    VStack(alignment: .leading, spacing: 10) {
                        Text(name).font(.system(size: 30, weight: .bold))
                        Button { app.playGenre(name) } label: {
                            Label("Riproduzione casuale", systemImage: "shuffle")
                        }
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.large)
                    }
                }
                LoadState(isLoading: isLoading, error: error, isEmpty: albums.isEmpty) {
                    AlbumGrid(albums: albums)
                }
            }
            .pagePadding()
            .padding(.top, 8)
        }
        .task(id: name) {
            do {
                albums = try await app.client?.allAlbums("byGenre", extra: ["genre": name])
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } ?? []
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
            isLoading = false
        }
    }
}

// MARK: - Songs

struct SongsView: View {
    @Environment(AppModel.self) private var app
    @State private var songs: [Song] = []
    @State private var selection = Set<Song.ID>()
    @State private var sortOrder = [KeyPathComparator(\Song.title, comparator: .localizedStandard)]
    @State private var isLoading = true
    @State private var loadedCount = 0
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                PageTitle("Brani")
                if !songs.isEmpty {
                    Text("\(songs.count) brani").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Riproduzione casuale", systemImage: "shuffle") {
                    app.player.play(songs, shuffled: true)
                }
                .disabled(songs.isEmpty)
            }
            .padding(.horizontal, 32)
            .padding(.top, 12)

            if let error {
                ContentUnavailableView("Impossibile caricare", systemImage: "exclamationmark.triangle", description: Text(error))
            } else if isLoading && songs.isEmpty {
                VStack(spacing: 10) {
                    ProgressView()
                    if loadedCount > 0 {
                        Text("Caricamento… \(loadedCount) brani")
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(songs, selection: $selection, sortOrder: $sortOrder) {
                    TableColumn("Titolo", value: \.title, comparator: .localizedStandard) { song in
                        HStack(spacing: 6) {
                            if app.player.currentSong?.id == song.id {
                                Image(systemName: "speaker.wave.2.fill")
                                    .font(.caption)
                                    .foregroundStyle(Color.accentColor)
                            }
                            Text(song.title)
                        }
                    }
                    TableColumn("Artista", value: \.artistName, comparator: .localizedStandard)
                    TableColumn("Album", value: \.albumName, comparator: .localizedStandard)
                    TableColumn("Durata", value: \.durationValue) { song in
                        Text(formatTime(Double(song.durationValue))).monospacedDigit()
                    }
                    .width(60)
                }
                .contextMenu(forSelectionType: Song.ID.self) { ids in
                    let picked = songs.filter { ids.contains($0.id) }
                    Button("Riproduci") { play(ids) }
                    Button("Riproduci dopo") { app.player.playNext(picked) }
                    Button("Aggiungi alla coda") { app.player.addToQueue(picked) }
                    if picked.count == 1, let song = picked.first {
                        Divider()
                        Button("Scarica", systemImage: "arrow.down.circle") { app.downloads.download(song: song) }
                        if let albumId = song.albumId {
                            Button("Vai all'album", systemImage: "square.stack") { app.open(.album(albumId)) }
                        }
                        GoToArtistMenuItem(artists: song.artistRefs)
                    }
                } primaryAction: { ids in
                    play(ids)
                }
                .onChange(of: sortOrder) { _, order in
                    let current = songs
                    Task {
                        let sorted = await Task.detached(priority: .userInitiated) { current.sorted(using: order) }.value
                        if order == sortOrder { songs = sorted }
                    }
                }
            }
        }
        .task { await load() }
    }

    private func play(_ ids: Set<Song.ID>) {
        if ids.count == 1, let id = ids.first, let index = songs.firstIndex(where: { $0.id == id }) {
            app.player.play(songs, startAt: index)
        } else {
            app.player.play(songs.filter { ids.contains($0.id) })
        }
    }

    /// Fetches the whole library page by page without touching the Table, then
    /// sorts off the main thread and publishes the result in one go — appending
    /// to a live Table thousands of rows at a time is what froze the UI.
    private func load() async {
        guard let client = app.client else { return }
        var all: [Song] = []
        var seen = Set<String>()
        do {
            while !Task.isCancelled {
                let page = try await client.songsPage(offset: all.count, size: 1000)
                let fresh = page.filter { seen.insert($0.id).inserted }
                // Stop if the server ignores the offset and repeats a page.
                if fresh.isEmpty { break }
                all += fresh
                loadedCount = all.count
                if page.count < 1000 { break }
            }
            guard !Task.isCancelled else { return }
            let order = sortOrder
            let snapshot = all
            songs = await Task.detached(priority: .userInitiated) { snapshot.sorted(using: order) }.value
        } catch {
            if !error.isCancellation { self.error = error.localizedDescription }
        }
        isLoading = false
    }
}

// MARK: - Playlists

struct PlaylistsView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PageTitle("Tutte le playlist")
                if app.playlists.isEmpty {
                    ContentUnavailableView("Nessuna playlist", systemImage: "music.note.list",
                                           description: Text("Crea delle playlist in Navidrome per vederle qui."))
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else {
                    LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 28) {
                        ForEach(app.playlists) { PlaylistCard(playlist: $0) }
                    }
                }
            }
            .pagePadding()
        }
        .task { await app.refreshPlaylists() }
    }
}

struct PlaylistCard: View {
    @Environment(AppModel.self) private var app
    let playlist: Playlist
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverArtView(coverArt: playlist.coverArt, size: 400, cornerRadius: 8, placeholder: "music.note.list")
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                .overlay(alignment: .bottomLeading) {
                    if hovering {
                        CircleIconButton(systemImage: "play.fill") { app.playPlaylist(playlist.id) }
                            .padding(10)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(playlist.name).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Text("\(playlist.songCount ?? 0) brani").font(.system(size: 13)).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { app.open(.playlist(playlist.id)) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Riproduci") { app.playPlaylist(playlist.id) }
            Button("Riproduzione casuale") { app.playPlaylist(playlist.id, shuffle: true) }
        }
    }
}
