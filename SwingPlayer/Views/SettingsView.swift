import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Audio", systemImage: "slider.vertical.3") {
                EqualizerSettings()
            }
            Tab("Aspetto", systemImage: "list.bullet.rectangle") {
                QualitySettings()
            }
            Tab("Testi", systemImage: "quote.bubble") {
                LyricsSettings()
            }
            Tab("Discord", systemImage: "bubble.left.and.bubble.right") {
                DiscordSettings()
            }
            Tab("Account", systemImage: "person.crop.circle") {
                AccountSettings()
            }
        }
        .frame(width: 620)
    }
}

private struct EqualizerSettings: View {
    @Environment(AppModel.self) private var app

    @AppStorage(PlaybackPrefs.gapless) private var gapless = true

    private let labels = ["32", "64", "125", "250", "500", "1K", "2K", "4K", "8K", "16K"]

    var body: some View {
        @Bindable var eq = app.equalizer
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Riproduzione senza pause (gapless)", isOn: $gapless)
                    .toggleStyle(.switch)
                Text("Poco prima della fine di un brano prepara i primi 20 secondi del successivo, così parte senza silenzio in mezzo.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            HStack {
                Toggle("Attiva equalizzatore", isOn: $eq.enabled)
                    .toggleStyle(.switch)
                Spacer()
                Picker("Preset", selection: Binding(
                    get: { eq.currentPreset?.name ?? "" },
                    set: { name in
                        if let preset = Equalizer.presets.first(where: { $0.name == name }) { eq.apply(preset) }
                    }
                )) {
                    if eq.currentPreset == nil { Text("Personalizzato").tag("") }
                    ForEach(Equalizer.presets) { Text($0.name).tag($0.name) }
                }
                .fixedSize()
                Button("Reimposta") { eq.reset() }
            }

            HStack(alignment: .bottom, spacing: 0) {
                BandSlider(label: "Preamp", value: $eq.preamp)
                    .padding(.trailing, 14)
                Divider().frame(height: 200)
                    .padding(.trailing, 10)
                ForEach(0..<eqBandCount, id: \.self) { i in
                    BandSlider(label: labels[i], value: Binding(
                        get: { eq.gains[i] },
                        set: { eq.gains[i] = $0 }
                    ))
                    .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 8)
            .disabled(!eq.enabled)
            .opacity(eq.enabled ? 1 : 0.45)

            Text("Le modifiche si applicano subito al brano in riproduzione. Se il suono distorce con molti bassi o alti, abbassa il Preamp.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
    }
}

private struct BandSlider: View {
    let label: String
    @Binding var value: Float

    var body: some View {
        VStack(spacing: 8) {
            Text(String(format: "%+.0f", value))
                .font(.system(size: 10, weight: .medium).monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 34)
            VerticalSlider(value: $value)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 44)
        }
        .help("Trascina o usa la rotella; doppio clic per azzerare")
    }
}

private struct QualitySettings: View {
    @AppStorage(QualityPrefs.inQueue) private var inQueue = true
    @AppStorage(QualityPrefs.inNowPlaying) private var inNowPlaying = true
    @AppStorage(QualityPrefs.format) private var format = true
    @AppStorage(QualityPrefs.bitrate) private var bitrate = true
    @AppStorage(QualityPrefs.sampleRate) private var sampleRate = true
    @AppStorage(QualityPrefs.size) private var size = false

    private let sample = Song(
        id: "preview", title: "Anteprima", album: nil, albumId: nil, artist: nil, artistId: nil,
        track: nil, discNumber: nil, year: nil, genre: nil, duration: nil, coverArt: nil,
        suffix: "flac", bitRate: 2304, starred: nil, samplingRate: 96_000, bitDepth: 24,
        channelCount: 2, size: 64_000_000, contentType: "audio/flac", playCount: nil,
        artists: nil, displayArtist: nil, albumArtists: nil
    )

    var body: some View {
        Form {
            Section {
                Toggle("Coda", isOn: $inQueue)
                Toggle("Schermata In riproduzione", isOn: $inNowPlaying)
            } header: {
                Text("Qualità audio: dove mostrarla")
            } footer: {
                Text("Negli elenchi dei brani aggiungi la colonna «Qualità» con un clic destro sull'intestazione delle colonne.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Qualità audio: cosa mostrare") {
                Toggle("Formato (e badge Lossless / Hi-Res)", isOn: $format)
                Toggle("Profondità di bit e frequenza di campionamento", isOn: $sampleRate)
                Toggle("Bitrate (kbps)", isOn: $bitrate)
                Toggle("Dimensione del file", isOn: $size)
            }
            Section("Anteprima") {
                QualityLabel(song: sample, large: true)
            }
        }
        .formStyle(.grouped)
        .frame(height: 440)
    }
}

private struct AccountSettings: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Form {
            Section("Server Navidrome") {
                ForEach(app.accounts) { account in
                    HStack(spacing: 10) {
                        AccountAvatar(name: account.username, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(account.username).fontWeight(.semibold)
                            Text(account.url).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if account.id == app.currentAccountID {
                            Text("In uso").font(.caption).foregroundStyle(.secondary)
                        } else {
                            Button("Usa") { app.switchTo(account) }
                        }
                        Button(role: .destructive) { app.remove(account) } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .help("Rimuovi account")
                    }
                }
            }
            Button("Aggiungi account…") { app.isAddingAccount = true }
        }
        .formStyle(.grouped)
        .frame(height: 320)
    }
}

private struct DiscordSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(DiscordPrefs.enabled) private var enabled = false
    @AppStorage(DiscordPrefs.clientID) private var clientID = ""
    @AppStorage(DiscordPrefs.imageKey) private var imageKey = ""
    @AppStorage(DiscordPrefs.showCover) private var showCover = true

    var body: some View {
        Form {
            Section {
                Toggle("Mostra su Discord cosa stai ascoltando", isOn: $enabled)
                TextField("Application ID", text: $clientID, prompt: Text("1234567890123456789"))
                    .autocorrectionDisabled()
            } footer: {
                Text("L'Application ID è il numero che trovi nella pagina «General Information» della tua applicazione sul Discord Developer Portal.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                Toggle("Mostra la copertina dell'album", isOn: $showCover)
            } footer: {
                Text("Discord scarica la copertina da un link pubblico del tuo server Navidrome: il link non contiene le tue credenziali, ma l'indirizzo del server diventa visibile a chi guarda il tuo profilo. Funziona solo se il server è raggiungibile da internet in https.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section {
                TextField("Nome dell'immagine", text: $imageKey, prompt: Text("Facoltativo"))
                    .autocorrectionDisabled()
            } footer: {
                Text("Facoltativo: il nome di un'immagine caricata in «Rich Presence → Art Assets», usata quando non c'è una copertina.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Section("Stato") {
                HStack(spacing: 8) {
                    Circle().fill(statusColor).frame(width: 8, height: 8)
                    Text(statusText)
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 520)
    }

    private var statusColor: Color {
        switch app.discord.status {
        case .connected: .green
        case .rejected: .red
        case .discordNotRunning: .orange
        case .off: .gray
        }
    }

    private var statusText: String {
        if !enabled { return String(localized: "Disattivato") }
        if clientID.trimmingCharacters(in: .whitespaces).isEmpty { return String(localized: "Inserisci l'Application ID") }
        switch app.discord.status {
        case .connected: return String(localized: "Collegato a Discord")
        case .discordNotRunning: return String(localized: "Discord non è aperto su questo Mac")
        case .rejected(let message): return String(localized: "Discord ha risposto con un errore: \(message)")
        case .off: return String(localized: "In attesa…")
        }
    }
}

private struct LyricsSettings: View {
    @Environment(AppModel.self) private var app
    @AppStorage(LyricsPrefs.lrclibEnabled) private var enabled = false
    @AppStorage(LyricsPrefs.preferSynced) private var preferSynced = true

    var body: some View {
        Form {
            Section {
                Toggle("Cerca i testi mancanti su LRCLIB", isOn: $enabled)
                Toggle("Usa i testi sincronizzati di LRCLIB quando il server ha solo il testo semplice", isOn: $preferSynced)
                    .disabled(!enabled)
            } header: {
                Text("Testi online")
            } footer: {
                Text("LRCLIB è un archivio gratuito di testi curato dalla comunità. I testi del tuo server hanno sempre la precedenza. Per ogni ricerca vengono inviati a lrclib.net titolo, artista, album e durata del brano.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(height: 240)
        .onChange(of: enabled) { app.reloadLyrics() }
        .onChange(of: preferSynced) { app.reloadLyrics() }
    }
}
