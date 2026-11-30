import AppKit
import SwiftUI

/// Artist name that opens the artist page. With several artists (well-tagged
/// collaborations) a click shows a menu to pick which one to open.
struct ArtistLink: View {
    @Environment(AppModel.self) private var app
    let artists: [ArtistRef]
    let text: String
    @State private var hovering = false

    var body: some View {
        if artists.isEmpty {
            Text(text)
        } else if artists.count == 1 {
            // A real button rather than a tap gesture: a tap is dropped if the pointer
            // moves a little between press and release, a button click is not.
            Button { app.open(.artist(artists[0].id)) } label: {
                Text(text).underline(hovering).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .pointerStyle(.link)
        } else {
            Menu {
                ForEach(artists) { artist in
                    Button(artist.name, systemImage: "music.microphone") { app.open(.artist(artist.id)) }
                }
            } label: {
                Text(text).underline(hovering)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .onHover { hovering = $0 }
            .pointerStyle(.link)
        }
    }
}

/// Album title that opens the album page.
struct AlbumLink: View {
    @Environment(AppModel.self) private var app
    let albumId: String?
    let text: String
    @State private var hovering = false

    var body: some View {
        if let albumId {
            Button { app.open(.album(albumId)) } label: {
                Text(text).underline(hovering).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .pointerStyle(.link)
        } else {
            Text(text)
        }
    }
}

/// "Go to artist" menu entry: a plain button for one artist, a submenu for several.
struct GoToArtistMenuItem: View {
    @Environment(AppModel.self) private var app
    let artists: [ArtistRef]

    var body: some View {
        if artists.count > 1 {
            Menu("Vai all'artista", systemImage: "music.microphone") {
                ForEach(artists) { artist in
                    Button(artist.name) { app.open(.artist(artist.id)) }
                }
            }
        } else if let artist = artists.first {
            Button("Vai all'artista", systemImage: "music.microphone") { app.open(.artist(artist.id)) }
        }
    }
}

/// Hides the toolbar buttons (sidebar toggle, back) while Now Playing covers
/// the window. Only the views are hidden: removing or hiding the toolbar *items* makes the
/// toolbar re-lay itself out.
struct ToolbarButtonsHider: NSViewRepresentable {
    let hidden: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let hidden = hidden
        DispatchQueue.main.async {
            guard let root = view.window?.contentView?.superview else { return }
            // Hidden as plain views: the toolbar keeps their slots, so nothing moves.
            for viewer in Self.itemViewers(in: root) { viewer.isHidden = hidden }
        }
    }

    private static func itemViewers(in view: NSView) -> [NSView] {
        // The platter is the glass bubble around a button; fading only the button
        // itself would leave an empty bubble behind.
        let name = String(describing: type(of: view))
        if name.contains("ToolbarPlatterView") { return [view] }
        if name.contains("ToolbarItemViewer") { return [view] }
        return view.subviews.flatMap(itemViewers)
    }
}
