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

/// Hides the whole system toolbar (sidebar toggle, back button, panel picker)
/// while Now Playing covers the window, and lets clicks through to the controls
/// Now Playing draws in the title-bar strip. Only the view is hidden: hiding the
/// toolbar or its items "properly" makes the window re-lay itself out.
struct ToolbarButtonsHider: NSViewRepresentable {
    let hidden: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        let hidden = hidden
        DispatchQueue.main.async {
            guard let root = view.window?.contentView?.superview else { return }
            for toolbar in Self.toolbarViews(in: root) { toolbar.isHidden = hidden }
        }
    }

    private static func toolbarViews(in view: NSView) -> [NSView] {
        if String(describing: type(of: view)) == "NSToolbarView" { return [view] }
        return view.subviews.flatMap(toolbarViews)
    }
}
