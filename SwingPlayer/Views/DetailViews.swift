import SwiftUI

// MARK: - Shared header

struct CollectionHeader<Subtitle: View>: View {
    let coverArt: String?
    let title: String
    var placeholder = "music.note"
    var downloadID: String?
    var download: (() -> Void)?
    @ViewBuilder let subtitle: () -> Subtitle
    let play: () -> Void
    let shuffle: () -> Void

    @State private var width: CGFloat = 900
    private var coverSize: CGFloat { width >= 640 ? 250 : width >= 460 ? 170 : 110 }

    var body: some View {
        HStack(alignment: .bottom, spacing: width >= 460 ? 30 : 16) {
            CoverArtView(coverArt: coverArt, size: 600, cornerRadius: 10, placeholder: placeholder)
                .frame(width: coverSize, height: coverSize)
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 28, weight: .bold))
                    .lineLimit(3)
                    .textSelection(.enabled)
                subtitle()
                Spacer().frame(height: 14)
                HStack(spacing: 12) {
                    PlayShuffleButtons(play: play, shuffle: shuffle, compact: width < 600)
                    if let downloadID, let download {
                        DownloadButton(id: downloadID, action: download)
                    }
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

// MARK: - Album

struct AlbumDetailView: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var album: Album?
    @State private var error: String?

    var body: some View {
        ScrollView {
            LoadState(isLoading: album == nil, error: error, isEmpty: album == nil) {
                if let album {
                    let songs = album.song ?? []
                    VStack(alignment: .leading, spacing: 26) {
                        CollectionHeader(coverArt: album.coverArt, title: album.name,
                                         downloadID: album.id,
                                         download: { app.downloads.download(albumID: album.id) }) {
                            ArtistLink(artists: album.artistRefs, text: album.artistDisplay)
                                .font(.title2)
                                .foregroundStyle(Color.accentColor)
                            Text([album.genre?.uppercased(), album.year.map(String.init)]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        } play: {
                            app.player.play(songs)
                        } shuffle: {
                            app.player.play(songs, shuffled: true)
                        }

                        SongList(songs: songs, style: .album, albumArtist: album.artist)

                        Text("\(songs.count) brani, \(formatTotalDuration(album.duration ?? songs.reduce(0) { $0 + $1.durationValue }))")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 12)
                    }
                }
            }
            .pagePadding()
            .padding(.top, 8)
        }
        .task(id: id) {
            do { album = try await app.client?.album(id) }
            catch { if !error.isCancellation { self.error = error.localizedDescription } }
        }
    }
}

// MARK: - Playlist

struct PlaylistDetailView: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var playlist: Playlist?
    @State private var error: String?

    var body: some View {
        ScrollView {
            LoadState(isLoading: playlist == nil, error: error, isEmpty: playlist == nil) {
                if let playlist {
                    let songs = playlist.entry ?? []
                    VStack(alignment: .leading, spacing: 26) {
                        CollectionHeader(coverArt: playlist.coverArt, title: playlist.name, placeholder: "music.note.list",
                                         downloadID: playlist.id,
                                         download: { app.downloads.download(playlist: playlist) }) {
                            if let owner = playlist.owner {
                                Text(owner).font(.title2).foregroundStyle(Color.accentColor)
                            }
                            if let comment = playlist.comment, !comment.isEmpty {
                                Text(comment).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Text("\(songs.count) brani · \(formatTotalDuration(playlist.duration ?? 0))")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        } play: {
                            app.player.play(songs)
                        } shuffle: {
                            app.player.play(songs, shuffled: true)
                        }

                        if songs.isEmpty {
                            Text("Questa playlist è vuota.").foregroundStyle(.secondary)
                        } else {
                            SongList(songs: songs, style: .detailed)
                        }
                    }
                }
            }
            .pagePadding()
            .padding(.top, 8)
        }
        .task(id: id) {
            do { playlist = try await app.client?.playlist(id) }
            catch { if !error.isCancellation { self.error = error.localizedDescription } }
        }
    }
}

// MARK: - Artist

struct ArtistDetailView: View {
    @Environment(AppModel.self) private var app
    let id: String
    @State private var artist: Artist?
    @State private var topSongs: [Song] = []
    @State private var error: String?

    var body: some View {
        ScrollView {
            if let artist {
                VStack(alignment: .leading, spacing: 32) {
                    banner(artist)

                    VStack(alignment: .leading, spacing: 32) {
                        if !topSongs.isEmpty {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionHeader("Brani più popolari")
                                SongList(songs: Array(topSongs.prefix(10)), style: .detailed)
                            }
                        }
                        let albums = (artist.album ?? []).sorted { ($0.year ?? 0) > ($1.year ?? 0) }
                        if !albums.isEmpty {
                            VStack(alignment: .leading, spacing: 14) {
                                SectionHeader("Album")
                                LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 28) {
                                    ForEach(albums) { album in
                                        AlbumCard(album: album, subtitle: album.year.map(String.init) ?? "")
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
                }
            } else {
                LoadState(isLoading: true, error: error, isEmpty: true) { EmptyView() }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
        .task(id: id) {
            guard let client = app.client else { return }
            do {
                let loaded = try await client.artist(id)
                artist = loaded
                if let name = loaded?.name {
                    topSongs = (try? await client.topSongs(artist: name)) ?? []
                }
            } catch {
                if !error.isCancellation { self.error = error.localizedDescription }
            }
        }
    }

    private func banner(_ artist: Artist) -> some View {
        ZStack(alignment: .bottomLeading) {
            CoverBackdrop(coverArt: artist.coverArtID, shade: [.clear, .black.opacity(0.6)])
                .frame(maxWidth: .infinity)
                .frame(height: 340)

            HStack(alignment: .bottom, spacing: 24) {
                CoverArtView(coverArt: artist.coverArtID, size: 400, circular: true, placeholder: "music.microphone")
                    .frame(width: 150, height: 150)
                    .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
                VStack(alignment: .leading, spacing: 10) {
                    Text(artist.name)
                        .font(.system(size: 40, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    HStack(spacing: 12) {
                        Button {
                            if topSongs.isEmpty { app.playArtist(artist) } else { app.player.play(topSongs) }
                        } label: {
                            Label("Riproduci", systemImage: "play.fill").frame(minWidth: 96)
                        }
                        .buttonStyle(.borderedProminent)
                        Button { app.playArtist(artist, shuffle: true) } label: {
                            Label("Casuale", systemImage: "shuffle").frame(minWidth: 96)
                        }
                        .buttonStyle(.bordered)
                    }
                    .controlSize(.large)
                    .buttonBorderShape(.capsule)
                    .environment(\.colorScheme, .dark)
                }
                Spacer()
            }
            .padding(.horizontal, 32)
            .padding(.bottom, 28)
        }
        .frame(height: 340)
        .clipped()
    }
}
