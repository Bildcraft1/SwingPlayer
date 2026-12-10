import SwiftUI

// MARK: - Cover art

struct CoverArtView: View {
    @Environment(AppModel.self) private var app
    let coverArt: String?
    var size: Int = 400
    var cornerRadius: CGFloat = 6
    var circular = false
    var placeholder = "music.note"

    /// The image on screen and the key it belongs to. It stays up while the
    /// next cover loads, so changing song never flashes the placeholder.
    @State private var shown: (key: String, image: NSImage)?

    /// Includes the server host so covers from different accounts never collide.
    private var key: String? { coverArt.map { "\(app.client?.displayHost ?? "")/\($0)@\(size)" } }

    var body: some View {
        let fresh = key.flatMap { ImageCache.shared.cached($0) }
        let image = (shown?.key == key ? shown?.image : nil) ?? fresh ?? shown?.image
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().scaledToFill()
                        .transition(.opacity)
                } else {
                    ZStack {
                        LinearGradient(colors: [Color(white: 0.42), Color(white: 0.26)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: placeholder)
                            .font(.system(size: 26, weight: .medium))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            }
            .clipShape(circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
            .overlay {
                (circular ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)))
                    .stroke(.primary.opacity(0.08), lineWidth: 0.5)
            }
            .task(id: key) {
                guard let coverArt, let key, let client = app.client else { shown = nil; return }
                if let cached = ImageCache.shared.cached(key) { shown = (key, cached); return }
                let image = await ImageCache.shared.image(for: client.coverURL(id: coverArt, size: size), key: key)
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { shown = image.map { (key, $0) } }
            }
    }
}

// MARK: - Titles

struct PageTitle: View {
    let title: LocalizedStringKey
    init(_ title: LocalizedStringKey) { self.title = title }
    var body: some View {
        Text(title)
            .font(.system(size: 34, weight: .bold))
            .padding(.top, 8)
    }
}

struct SectionHeader: View {
    let title: LocalizedStringKey
    var action: (() -> Void)?
    init(_ title: LocalizedStringKey, action: (() -> Void)? = nil) {
        self.title = title
        self.action = action
    }
    var body: some View {
        HStack(spacing: 4) {
            if let action {
                Button(action: action) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "chevron.right").font(.headline).foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            } else {
                Text(title)
            }
            Spacer()
        }
        .font(.title2.bold())
    }
}

// MARK: - Album card / grid / shelf

struct AlbumCard: View {
    @Environment(AppModel.self) private var app
    let album: Album
    var width: CGFloat?
    var subtitle: String?

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            CoverArtView(coverArt: album.coverArt, size: 400, cornerRadius: 8)
                .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                .overlay(alignment: .bottomLeading) {
                    if hovering {
                        HStack {
                            CircleIconButton(systemImage: "play.fill") { app.playAlbum(album.id) }
                            Spacer()
                            Menu {
                                AlbumMenuItems(album: album)
                            } label: {
                                Image(systemName: "ellipsis")
                                    .font(.system(size: 13, weight: .bold))
                                    .frame(width: 30, height: 30)
                                    .background(.ultraThinMaterial, in: Circle())
                            }
                            .menuStyle(.button)
                            .buttonStyle(.plain)
                            .menuIndicator(.hidden)
                            .fixedSize()
                        }
                        .padding(10)
                        .transition(.opacity)
                    }
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(album.name)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                Group {
                    if let subtitle {
                        Text(subtitle)
                    } else {
                        ArtistLink(artists: album.artistRefs, text: album.artistDisplay)
                    }
                }
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture { app.open(.album(album.id)) }
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
        .contextMenu { AlbumMenuItems(album: album) }
    }
}

struct AlbumMenuItems: View {
    @Environment(AppModel.self) private var app
    let album: Album
    var body: some View {
        Button("Riproduci", systemImage: "play") { app.playAlbum(album.id) }
        Button("Riproduzione casuale", systemImage: "shuffle") { app.playAlbum(album.id, shuffle: true) }
        Divider()
        Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") { app.enqueueAlbum(album.id, next: true) }
        Button("Aggiungi alla coda", systemImage: "text.line.last.and.arrowtriangle.forward") { app.enqueueAlbum(album.id, next: false) }
        Divider()
        Button("Scarica album", systemImage: "arrow.down.circle") { app.downloads.download(albumID: album.id) }
        if !album.artistRefs.isEmpty {
            Divider()
            GoToArtistMenuItem(artists: album.artistRefs)
        }
    }
}

struct CircleIconButton: View {
    let systemImage: String
    var size: CGFloat = 30
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.accentColor, in: Circle())
                .shadow(radius: 3)
        }
        .buttonStyle(.plain)
    }
}

struct AlbumShelf: View {
    let title: LocalizedStringKey
    let albums: [Album]
    var seeAll: (() -> Void)?

    var body: some View {
        if !albums.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title, action: seeAll)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 20) {
                        ForEach(albums) { AlbumCard(album: $0, width: 170) }
                    }
                    .padding(.bottom, 4)
                }
                .scrollClipDisabled()
            }
        }
    }
}

let gridColumns = [GridItem(.adaptive(minimum: 160, maximum: 220), spacing: 22, alignment: .top)]

struct AlbumGrid: View {
    let albums: [Album]
    var body: some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 28) {
            ForEach(albums) { AlbumCard(album: $0) }
        }
    }
}

// MARK: - Artist card

struct ArtistCard: View {
    @Environment(AppModel.self) private var app
    let artist: Artist
    var width: CGFloat?

    var body: some View {
        VStack(spacing: 8) {
            CoverArtView(coverArt: artist.coverArtID, size: 400, circular: true, placeholder: "music.microphone")
                .shadow(color: .black.opacity(0.15), radius: 5, y: 2)
            Text(artist.name)
                .font(.system(size: 13, weight: .medium))
                .lineLimit(1)
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .onTapGesture { app.open(.artist(artist.id)) }
        .contextMenu {
            Button("Vai all'artista") { app.open(.artist(artist.id)) }
        }
    }
}

// MARK: - Play / shuffle buttons

struct PlayShuffleButtons: View {
    let play: () -> Void
    let shuffle: () -> Void
    /// Icon-only buttons for narrow layouts.
    var compact = false
    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            Button(action: play) {
                if compact {
                    Image(systemName: "play.fill").frame(width: 24)
                } else {
                    Label("Riproduci", systemImage: "play.fill").frame(minWidth: 96)
                }
            }
            .buttonStyle(.borderedProminent)
            .help("Riproduci")
            Button(action: shuffle) {
                if compact {
                    Image(systemName: "shuffle").frame(width: 24)
                } else {
                    Label("Casuale", systemImage: "shuffle").frame(minWidth: 96)
                }
            }
            .buttonStyle(.bordered)
            .help("Casuale")
        }
        .controlSize(.large)
        .buttonBorderShape(.capsule)
    }
}

// MARK: - Download button

struct DownloadButton: View {
    @Environment(AppModel.self) private var app
    let id: String
    let action: () -> Void

    var body: some View {
        if let progress = app.downloads.progress(id) {
            ProgressView(value: progress)
                .progressViewStyle(.circular)
                .controlSize(.small)
                .frame(width: 34, height: 34)
                .help("Download in corso…")
        } else {
            Button(action: action) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 34, height: 34)
                    .background(Color.primary.opacity(0.08), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Scarica…")
        }
    }
}

// MARK: - Song list

/// Optional columns of a song list, in display order.
enum SongColumn: String, CaseIterable, Identifiable {
    case artist, album, year, genre, plays, quality
    var id: String { rawValue }

    var title: String {
        switch self {
        case .artist: String(localized: "Artista")
        case .album: String(localized: "Album (colonna)")
        case .year: String(localized: "Anno")
        case .genre: String(localized: "Genere")
        case .plays: String(localized: "Riproduzioni")
        case .quality: String(localized: "Qualità")
        }
    }

    /// nil = flexible width, shared with the title.
    var width: CGFloat? {
        switch self {
        case .artist, .album: nil
        case .year: 44
        case .genre: 110
        case .plays: 84
        case .quality: 190
        }
    }
}

extension View {
    /// Column cell sizing: fixed columns shrink (down to 0) instead of imposing a
    /// minimum width; flexible ones share the remaining space with the title.
    func columnFrame(_ column: SongColumn) -> some View {
        Group {
            if let width = column.width {
                frame(minWidth: 0, idealWidth: width, maxWidth: width, alignment: .leading)
            } else {
                frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// A set of columns that can live in @AppStorage.
struct ColumnSet: RawRepresentable, Equatable {
    private(set) var columns: [SongColumn]

    init(_ columns: [SongColumn]) {
        self.columns = SongColumn.allCases.filter(columns.contains)
    }

    init?(rawValue: String) {
        self.init(rawValue.split(separator: ",").compactMap { SongColumn(rawValue: String($0)) })
    }

    var rawValue: String { columns.map(\.rawValue).joined(separator: ",") }

    func contains(_ c: SongColumn) -> Bool { columns.contains(c) }

    mutating func toggle(_ c: SongColumn) {
        self = ColumnSet(contains(c) ? columns.filter { $0 != c } : columns + [c])
    }

    static let albumDefault = ColumnSet([])
    static let detailedDefault = ColumnSet([.album])
}

struct SongList: View {
    enum Style { case album, detailed }

    @Environment(AppModel.self) private var app
    let songs: [Song]
    var style: Style = .detailed
    /// Album artist, used to show track artists that differ from it (compilations).
    var albumArtist: String?

    @AppStorage("columns.album") private var albumColumns = ColumnSet.albumDefault
    @AppStorage("columns.detailed") private var detailedColumns = ColumnSet.detailedDefault
    @AppStorage("columns.album.inlineArtist") private var albumInlineArtist = true
    @AppStorage("columns.detailed.inlineArtist") private var detailedInlineArtist = true

    private var columns: Binding<ColumnSet> {
        style == .album ? $albumColumns : $detailedColumns
    }

    private var inlineArtist: Binding<Bool> {
        style == .album ? $albumInlineArtist : $detailedInlineArtist
    }

    private var multiDisc: Bool { Set(songs.compactMap(\.discNumber)).count > 1 }

    private func showsInlineArtist(_ song: Song) -> Bool {
        guard inlineArtist.wrappedValue, !columns.wrappedValue.contains(.artist) else { return false }
        if style == .detailed { return true }
        guard let albumArtist, let artist = song.artist else { return false }
        return artist.localizedCaseInsensitiveCompare(albumArtist) != .orderedSame
    }

    var body: some View {
        let anyInline = style == .album && songs.contains(where: showsInlineArtist)
        LazyVStack(spacing: 0) {
            SongListHeader(style: style, columns: columns, inlineArtist: inlineArtist)
            ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                if style == .album, multiDisc, index == 0 || songs[index - 1].discNumber != song.discNumber {
                    Text("Disco \(song.discNumber ?? 1)")
                        .font(.headline)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, index == 0 ? 6 : 18)
                        .padding(.bottom, 6)
                        .padding(.horizontal, 12)
                }
                SongRow(song: song, index: index, style: style, striped: index.isMultiple(of: 2),
                        columns: columns.wrappedValue.columns,
                        inlineArtist: showsInlineArtist(song),
                        tall: style == .detailed || anyInline) {
                    app.player.play(songs, startAt: index)
                }
            }
        }
    }
}

/// Column titles; right-click (or the menu button) to choose which columns to show.
private struct SongListHeader: View {
    let style: SongList.Style
    @Binding var columns: ColumnSet
    @Binding var inlineArtist: Bool

    var body: some View {
        HStack(spacing: 12) {
            Text(style == .album ? "#" : "")
                .frame(width: style == .album ? 24 : 38)
            Text("Titolo")
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            ForEach(columns.columns) { column in
                Text(column.title).columnFrame(column)
            }
            Menu {
                ColumnMenuItems(columns: $columns, inlineArtist: $inlineArtist, style: style)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Scegli le colonne")
            Image(systemName: "clock")
                .frame(width: 44, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 28)
        .overlay(alignment: .bottom) { Divider() }
        .contentShape(Rectangle())
        .contextMenu { ColumnMenuItems(columns: $columns, inlineArtist: $inlineArtist, style: style) }
        .padding(.bottom, 4)
    }
}

private struct ColumnMenuItems: View {
    @Binding var columns: ColumnSet
    @Binding var inlineArtist: Bool
    let style: SongList.Style

    var body: some View {
        // Checkmarks always mirror what is on screen: the inline artist and the
        // artist column are two separate, explicit choices.
        Toggle(style == .album ? "Artista sotto il titolo (se diverso dall'artista dell'album)" : "Artista sotto il titolo",
               isOn: Binding(get: { inlineArtist && !columns.contains(.artist) }, set: { inlineArtist = $0 }))
            .disabled(columns.contains(.artist))
        Section("Colonne") {
            ForEach(SongColumn.allCases) { column in
                Toggle(column.title, isOn: Binding(
                    get: { columns.contains(column) },
                    set: { _ in columns.toggle(column) }
                ))
            }
        }
        Divider()
        Button("Ripristina predefinite") {
            columns = style == .album ? .albumDefault : .detailedDefault
            inlineArtist = true
        }
    }
}

struct SongRow: View {
    @Environment(AppModel.self) private var app
    let song: Song
    let index: Int
    let style: SongList.Style
    let striped: Bool
    var columns: [SongColumn] = []
    var inlineArtist = false
    var tall = false
    let play: () -> Void

    @State private var hovering = false

    private var isCurrent: Bool { app.player.currentSong?.id == song.id }

    var body: some View {
        HStack(spacing: 12) {
            leading
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                    .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                    .lineLimit(1)
                if inlineArtist {
                    ArtistLink(artists: song.artistRefs, text: song.artistDisplay)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            ForEach(columns) { column in
                cell(column)
            }

            Menu {
                SongMenuItems(song: song, play: play)
            } label: {
                // The whole cell is the target, not just the three small dots.
                Image(systemName: "ellipsis")
                    .frame(width: 28, height: tall ? 50 : 38)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering ? 1 : 0)

            Text(formatTime(Double(song.durationValue)))
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.horizontal, 12)
        .frame(height: tall ? 50 : 38)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.08) : (striped ? Color.primary.opacity(0.035) : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: play)
        .contextMenu { SongMenuItems(song: song, play: play) }
    }

    @ViewBuilder private func cell(_ column: SongColumn) -> some View {
        let content: AnyView = switch column {
        case .artist: AnyView(ArtistLink(artists: song.artistRefs, text: song.artistDisplay))
        case .album: AnyView(AlbumLink(albumId: song.albumId, text: song.albumName))
        case .year: AnyView(Text(song.year.map(String.init) ?? "").monospacedDigit())
        case .genre: AnyView(Text(song.genre ?? ""))
        case .plays: AnyView(Text(song.playCount.map(String.init) ?? "").monospacedDigit())
        case .quality: AnyView(QualityLabel(song: song))
        }
        content
        .columnFrame(column)
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    @ViewBuilder private var leading: some View {
        let slot: CGFloat = style == .album ? 24 : 38
        ZStack {
            if style == .detailed {
                CoverArtView(coverArt: song.coverArt, size: 100, cornerRadius: 4)
                    .opacity(hovering || isCurrent ? 0.35 : 1)
            }
            if hovering {
                Button(action: play) {
                    Image(systemName: "play.fill").font(.system(size: 12))
                }
                .buttonStyle(.plain)
            } else if isCurrent {
                Image(systemName: app.player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.accentColor)
            } else if style == .album {
                Text(song.track.map(String.init) ?? "\(index + 1)")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: slot, height: slot)
    }
}

struct SongMenuItems: View {
    @Environment(AppModel.self) private var app
    let song: Song
    let play: () -> Void
    var body: some View {
        Button("Riproduci", systemImage: "play", action: play)
        Button("Riproduci dopo", systemImage: "text.line.first.and.arrowtriangle.forward") { app.player.playNext([song]) }
        Button("Aggiungi alla coda", systemImage: "text.line.last.and.arrowtriangle.forward") { app.player.addToQueue([song]) }
        Divider()
        Button("Scarica", systemImage: "arrow.down.circle") { app.downloads.download(song: song) }
        Divider()
        if let albumId = song.albumId {
            Button("Vai all'album", systemImage: "square.stack") { app.open(.album(albumId)) }
        }
        GoToArtistMenuItem(artists: song.artistRefs)
    }
}

// MARK: - Loading / error states

struct LoadState<Content: View>: View {
    let isLoading: Bool
    let error: String?
    let isEmpty: Bool
    var emptyTitle: LocalizedStringKey = "Nessun contenuto"
    var emptySymbol = "music.note"
    @ViewBuilder let content: () -> Content

    var body: some View {
        // Loaded content fades in instead of popping.
        Group { state }
            .animation(.easeOut(duration: 0.25), value: isLoading)
    }

    @ViewBuilder private var state: some View {
        if let error {
            ContentUnavailableView("Impossibile caricare", systemImage: "exclamationmark.triangle", description: Text(error))
                .frame(maxWidth: .infinity, minHeight: 300)
        } else if isLoading && isEmpty {
            ProgressView().frame(maxWidth: .infinity, minHeight: 300)
        } else if isEmpty {
            ContentUnavailableView(emptyTitle, systemImage: emptySymbol)
                .frame(maxWidth: .infinity, minHeight: 300)
        } else {
            content()
                .transition(.opacity)
        }
    }
}

extension View {
    /// Standard page padding used by every screen in the detail column.
    /// Also pins content to the leading edge: without this a page whose content is
    /// narrower than the window (e.g. Search while typing) got centred by its ScrollView.
    func pagePadding() -> some View {
        frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 24)
    }
}
