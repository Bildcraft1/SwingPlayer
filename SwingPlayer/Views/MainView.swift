import SwiftUI

struct MainView: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        @Bindable var app = app
        NavigationSplitView {
            SidebarView(selection: $app.selection)
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 320)
        } detail: {
            // Pages are stacked by hand instead of with NavigationStack: on macOS it
            // lost its destinations after going back (links stopped working, or a
            // page opened as a bare warning triangle). Every page stays alive
            // underneath, so going back restores it exactly as it was.
            ZStack {
                root
                    .id(app.selection)
                    .pageVisible(app.path.isEmpty)
                ForEach(app.path) { entry in
                    page(entry.route)
                        .pageVisible(entry.id == app.path.last?.id)
                        .transition(.asymmetric(
                            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.09)),
                            removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.2), value: app.path)
            .withPlayerBar()
            .toolbar {
                // Always declared and hidden when not needed: adding and removing
                // toolbar items on the fly is unreliable on macOS (the button
                // sometimes never came back).
                ToolbarItem(placement: .navigation) {
                    Button("Indietro", systemImage: "chevron.left") { app.goBack() }
                        .keyboardShortcut("[", modifiers: .command)
                        .disabled(app.path.isEmpty)
                }
                .hidden(app.path.isEmpty)
            }
            .inspector(isPresented: Binding(
                get: { app.inspector != nil },
                set: { if !$0 { app.inspectorDismissedBySystem() } }
            )) {
                InspectorView()
                    .inspectorColumnWidth(min: 280, ideal: 330, max: 460)
            }
        }
        .toolbar(removing: .title)
        // Opening the lyrics/queue panel made the toolbar's background turn solid
        // and stay that way, a dark strip that also showed over Now Playing.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .onChange(of: app.selection) { app.path = [] }
        .sheet(isPresented: $app.isAddingAccount) {
            LoginView(isSheet: true)
                .frame(width: 540, height: 600)
        }
        .alert("Download", isPresented: Binding(
            get: { app.downloads.lastError != nil },
            set: { if !$0 { app.downloads.lastError = nil } }
        )) {
            Button("OK") { app.downloads.lastError = nil }
        } message: {
            Text(app.downloads.lastError ?? "")
        }
        .task { await app.refreshPlaylists() }
    }

    @ViewBuilder private func page(_ route: Route) -> some View {
        switch route {
        case .album(let id): AlbumDetailView(id: id)
        case .artist(let id): ArtistDetailView(id: id)
        case .playlist(let id): PlaylistDetailView(id: id)
        case .genre(let name): GenreDetailView(name: name)
        }
    }

    @ViewBuilder private var root: some View {
        switch app.selection ?? .home {
        case .search: SearchView()
        case .home: HomeView()
        case .radio: RadioView()
        case .recentlyAdded: RecentlyAddedView()
        case .albums: AlbumsView()
        case .albumArtists: ArtistsView(source: .albumArtists)
        case .artists: ArtistsView(source: .all)
        case .genres: GenresView()
        case .songs: SongsView()
        case .playlists: PlaylistsView()
        case .playlist(let id, _): PlaylistDetailView(id: id)
        }
    }
}

struct SidebarView: View {
    @Environment(AppModel.self) private var app
    @Binding var selection: SidebarItem?
    @AppStorage("sidebar.playlistsExpanded") private var playlistsExpanded = true

    var body: some View {
        VStack(spacing: 0) {
        List(selection: $selection) {
            Label("Cerca", systemImage: "magnifyingglass").tag(SidebarItem.search)
            Label("Home", systemImage: "house").tag(SidebarItem.home)
            Label("Radio", systemImage: "dot.radiowaves.left.and.right").tag(SidebarItem.radio)

            Section("Libreria") {
                Label("Aggiunti di recente", systemImage: "clock").tag(SidebarItem.recentlyAdded)
                Label("Album", systemImage: "square.stack").tag(SidebarItem.albums)
                Label("Artisti album", systemImage: "person.2.crop.square.stack").tag(SidebarItem.albumArtists)
                Label("Artisti", systemImage: "music.microphone").tag(SidebarItem.artists)
                Label("Generi", systemImage: "guitars").tag(SidebarItem.genres)
                Label("Brani", systemImage: "music.note").tag(SidebarItem.songs)
            }

            Section("Playlist", isExpanded: $playlistsExpanded) {
                Label("Tutte le playlist", systemImage: "square.grid.3x3").tag(SidebarItem.playlists)
                ForEach(app.playlists) { playlist in
                    Label(playlist.name, systemImage: "music.note.list")
                        .tag(SidebarItem.playlist(id: playlist.id, name: playlist.name))
                        .contextMenu {
                            Button("Riproduci") { app.playPlaylist(playlist.id) }
                            Button("Riproduzione casuale") { app.playPlaylist(playlist.id, shuffle: true) }
                        }
                }
            }
        }
        .listStyle(.sidebar)

            ProfileView()
        }
    }
}

struct ProfileView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            Menu {
                Section("Account") {
                    ForEach(app.accounts) { account in
                        Button {
                            app.switchTo(account)
                        } label: {
                            if account.id == app.currentAccountID {
                                Label("\(account.username) — \(account.host)", systemImage: "checkmark")
                            } else {
                                Text("\(account.username) — \(account.host)")
                            }
                        }
                    }
                }
                Button("Aggiungi account…", systemImage: "plus") { app.isAddingAccount = true }
                Divider()
                Button("Aggiorna playlist") { Task { await app.refreshPlaylists() } }
                SettingsLink { Text("Impostazioni…") }
                Divider()
                Button("Esci da questo account", role: .destructive) { app.logout() }
            } label: {
                HStack(spacing: 10) {
                    AccountAvatar(name: app.client?.config.username ?? "")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.client?.config.username ?? "")
                            .font(.system(size: 13, weight: .semibold))
                        Text(app.client?.displayHost ?? "")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    .lineLimit(1)
                    Spacer(minLength: 0)
                    if app.accounts.count > 1 {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }
}

/// Coloured circle with the user's initial, stable per name.
struct AccountAvatar: View {
    let name: String
    var size: CGFloat = 30

    var body: some View {
        let colors: [Color] = [.pink, .orange, .purple, .blue, .teal, .green, .indigo, .red]
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0x7fffffff }
        Circle()
            .fill(colors[hash % colors.count].gradient)
            .frame(width: size, height: size)
            .overlay(
                Text(name.prefix(1).uppercased())
                    .font(.system(size: size * 0.45, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}

extension View {
    /// Floats the player bar over the detail column; scroll views inside get a
    /// bottom margin so their last rows are not covered.
    func withPlayerBar() -> some View {
        contentMargins(.bottom, 90, for: .scrollContent)
            .overlay(alignment: .bottom) {
                PlayerBar()
                    .padding(.horizontal, 20)
                    .padding(.bottom, 14)
            }
    }

    /// Keeps a covered page alive (scroll position, loaded data) but out of the way.
    func pageVisible(_ visible: Bool) -> some View {
        // The old page fades out first and the new one fades in right after, so the
        // two never sit on top of each other half-transparent.
        opacity(visible ? 1 : 0)
            .animation(visible ? .easeOut(duration: 0.2).delay(0.09) : .easeOut(duration: 0.1), value: visible)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
    }
}
