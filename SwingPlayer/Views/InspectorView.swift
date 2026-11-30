import SwiftUI

struct InspectorView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            // Pulled up into the title-bar strip, level with the window buttons, so
            // the panel's content starts right at the top instead of under a gap.
            Picker("", selection: Binding(
                get: { app.inspector ?? .queue },
                set: { app.inspector = $0 }
            )) {
                Text("Testo").tag(InspectorMode.lyrics)
                Text("Coda").tag(InspectorMode.queue)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 12)
            .padding(.top, -38)
            .padding(.bottom, 6)

            Group {
                switch app.inspector ?? .queue {
                case .lyrics: LyricsPanel()
                case .queue: QueuePanel()
                }
            }
            // Fills the panel even when it only holds a short message, so the
            // picker stays pinned to the top.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(VisualEffectBackground(material: .sidebar).ignoresSafeArea())
    }
}

/// AppKit vibrancy so the panel lets the desktop show through, like the sidebar.
struct VisualEffectBackground: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .sidebar

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Queue

struct QueuePanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        // Headers are ordinary rows: the system's sticky section headers draw their
        // own material, which at times went see-through and showed the page behind.
        List {
            if let song = player.currentSong {
                QueueHeader { Text("In riproduzione") }
                QueueRow(song: song, highlighted: true)
            }
            QueueHeader {
                Text("Successivi")
                Spacer()
                if !player.upNext.isEmpty {
                    Button("Cancella") { player.clearUpNext() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                }
            }
            ForEach(player.upNext, id: \.index) { item in
                QueueRow(song: item.song, highlighted: false)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) { player.jump(to: item.index) }
                    .contextMenu {
                        Button("Riproduci ora") { player.jump(to: item.index) }
                        Button("Rimuovi dalla coda", role: .destructive) { player.remove(at: item.index) }
                    }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if !player.hasContent {
                ContentUnavailableView("La coda è vuota", systemImage: "list.bullet")
            }
        }
    }
}

private struct QueueHeader<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack { content() }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 8)
            .listRowSeparator(.hidden)
            .selectionDisabled()
    }
}

struct QueueRow: View {
    let song: Song
    let highlighted: Bool
    @AppStorage(QualityPrefs.inQueue) private var showQuality = true

    var body: some View {
        HStack(spacing: 10) {
            CoverArtView(coverArt: song.coverArt, size: 100, cornerRadius: 4)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 1) {
                Text(song.title)
                    .font(.system(size: 12, weight: highlighted ? .semibold : .regular))
                    .lineLimit(1)
                Text(song.artistName)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                if showQuality {
                    QualityLabel(song: song)
                        .padding(.top, 1)
                }
            }
            Spacer()
            Text(formatTime(Double(song.durationValue)))
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Lyrics

private struct LyricsPanel: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        Group {
            if let song = player.currentSong {
                Group {
                    switch app.lyrics {
                    case nil:
                        ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                    case .unavailable:
                        ContentUnavailableView("Testo non disponibile", systemImage: "quote.bubble")
                    case .plain(let text):
                        ScrollView {
                            Text(text)
                                .font(.system(size: 17, weight: .semibold))
                                .lineSpacing(6)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(20)
                        }
                    case .synced(let lines):
                        SyncedLyrics(lines: lines)
                    }
                }
                .task(id: song.id) { await app.loadLyrics(for: song) }
            } else {
                ContentUnavailableView("Nessun brano in riproduzione", systemImage: "quote.bubble")
            }
        }
    }
}

struct SyncedLyrics: View {
    @Environment(AppModel.self) private var app
    let lines: [TimedLyricLine]
    var fontSize: CGFloat = 20

    var body: some View {
        let player = app.player
        let current = lines.lastIndex { $0.time <= player.currentTime + 0.2 }
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                        Text(line.text.isEmpty ? "♪" : line.text)
                            .font(.system(size: fontSize, weight: .bold))
                            .foregroundStyle(i == current ? Color.primary : Color.secondary.opacity(0.45))
                            .scaleEffect(i == current ? 1 : 0.97, anchor: .leading)
                            .animation(.easeInOut(duration: 0.35), value: current)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture { player.seek(to: line.time) }
                            .id(i)
                    }
                }
                .padding(20)
                .padding(.vertical, 120)
            }
            .onChange(of: current) { _, new in
                guard let new else { return }
                withAnimation(.easeInOut(duration: 0.4)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }
}
