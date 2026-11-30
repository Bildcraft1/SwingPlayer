import SwiftUI

@main struct MyApp: App {
    @State private var app = AppModel()

    var body: some Scene {
        Window("SwingPlayer", id: "main") {
            RootView()
                .environment(app)
                .frame(minWidth: 980, minHeight: 620)
        }
        .defaultSize(width: 1240, height: 800)
        .commands { PlayerCommands(app: app) }

        Settings {
            SettingsView()
                .environment(app)
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var app
    /// Toolbar items (sidebar toggle, back) are hidden only once Now Playing fully
    /// covers the window, so the content underneath never visibly shifts.

    var body: some View {
        if app.client == nil {
            LoginView()
        } else {
            ZStack {
                // The library stays alive underneath: closing Now Playing is instant
                // instead of rebuilding the whole interface.
                MainView()
                    .id(app.currentAccountID)
                    .background(ToolbarButtonsHider(hidden: app.toolbarHidden))
                    // No allowsHitTesting toggle here: switching it on the split view makes
                    // it drop its title-bar inset, and the whole library jumps up behind the
                    // sheet. The sheet's opaque background already swallows the clicks.

                if app.showNowPlaying {
                    NowPlayingView()
                        .transition(.move(edge: .bottom))
                        .zIndex(1)
                }
            }
            .animation(.smooth(duration: 0.42), value: app.showNowPlaying)
            .onChange(of: app.showNowPlaying) { _, showing in
                if showing {
                    // The buttons sit above everything, so they go as the sheet starts rising…
                    app.toolbarHidden = true
                } else {
                    // …and come back once it has slid away.
                    Task {
                        try? await Task.sleep(for: .milliseconds(380))
                        if !app.showNowPlaying { app.toolbarHidden = false }
                    }
                }
            }
        }
    }
}

struct PlayerCommands: Commands {
    let app: AppModel

    var body: some Commands {
        CommandMenu("Controlli") {
            Button(app.player.isPlaying ? "Pausa" : "Riproduci") { app.player.togglePlayPause() }
            Button("Brano successivo") { app.player.next() }
                .keyboardShortcut(.rightArrow, modifiers: .command)
            Button("Brano precedente") { app.player.previous() }
                .keyboardShortcut(.leftArrow, modifiers: .command)
            Divider()
            Button("Alza volume") { app.player.changeVolume(by: 0.1) }
                .keyboardShortcut(.upArrow, modifiers: .command)
            Button("Abbassa volume") { app.player.changeVolume(by: -0.1) }
                .keyboardShortcut(.downArrow, modifiers: .command)
            Divider()
            Button(app.player.shuffle ? "Disattiva riproduzione casuale" : "Attiva riproduzione casuale") {
                app.player.toggleShuffle()
            }
            Button("Cambia modalità ripeti") { app.player.cycleRepeat() }
            Divider()
            Button(app.showNowPlaying ? "Chiudi In riproduzione" : "Mostra In riproduzione") {
                app.showNowPlaying.toggle()
            }
            .keyboardShortcut("f", modifiers: [.command, .shift])
            .disabled(!app.player.hasContent && !app.showNowPlaying)
            Button("Mostra testo") { app.toggleInspector(.lyrics) }
                .keyboardShortcut("l", modifiers: [.command, .shift])
            Button("Mostra coda") { app.toggleInspector(.queue) }
                .keyboardShortcut("u", modifiers: [.command, .option])
        }
    }
}
