import AVKit
import SwiftUI

/// Floating "glass" transport bar at the bottom of the window, à la Apple Music.
struct PlayerBar: View {
    @Environment(AppModel.self) private var app
    /// Secondary controls drop out as the bar narrows, so it never forces a
    /// minimum width on the window.
    @State private var width: CGFloat = 1000

    var body: some View {
        @Bindable var player = app.player
        let showSlider = width >= 760
        let showShuffleRepeat = width >= 620
        let showExtras = width >= 520
        HStack(spacing: width >= 620 ? 20 : 12) {
            HStack(spacing: 18) {
                if showShuffleRepeat {
                    BarButton(systemImage: "shuffle", active: player.shuffle, size: 13) { player.toggleShuffle() }
                }
                BarButton(systemImage: "backward.fill", size: 17) { player.previous() }
                BarButton(systemImage: player.isPlaying ? "pause.fill" : "play.fill", size: 22) { player.togglePlayPause() }
                    .frame(width: 26)
                BarButton(systemImage: "forward.fill", size: 17) { player.next() }
                if showShuffleRepeat {
                    BarButton(systemImage: player.repeatMode == .one ? "repeat.1" : "repeat",
                              active: player.repeatMode != .off, size: 13) { player.cycleRepeat() }
                }
            }
            .disabled(!player.hasContent)

            NowPlayingDisplay()
                .frame(minWidth: 0, maxWidth: .infinity)

            HStack(spacing: 16) {
                if showExtras {
                    BarButton(systemImage: "quote.bubble", active: app.inspector == .lyrics && app.hasLyrics, size: 15) {
                        app.toggleInspector(.lyrics)
                    }
                    .disabled(!app.hasLyrics)
                    .help(app.hasLyrics ? "Testo" : "Testo non disponibile")
                }
                BarButton(systemImage: "list.bullet", active: app.inspector == .queue, size: 15) {
                    app.toggleInspector(.queue)
                }
                if showExtras {
                    AirPlayButton(player: player.avPlayer)
                        .frame(width: 22, height: 22)
                }
                HStack(spacing: 6) {
                    Image(systemName: volumeSymbol(player.volume))
                        .font(.system(size: 13))
                        .frame(width: 18)
                        .foregroundStyle(.secondary)
                    if showSlider {
                        Slider(value: $player.volume, in: 0...1)
                            .controlSize(.mini)
                            .frame(width: 80)
                    }
                }
                .onScrollWheel { player.changeVolume(by: $0) }
                .help("Volume \(Int((player.volume * 100).rounded()))%")
            }
        }
        .padding(.horizontal, width >= 620 ? 22 : 16)
        .frame(minWidth: 0, maxWidth: .infinity)
        .frame(height: 60)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .glassEffect(.regular, in: .capsule)
        .task(id: player.currentSong?.id) {
            await CoverBackdrop.warm(player.currentSong?.coverArt, client: app.client)
            await app.loadLyrics(for: player.currentSong)
        }
        .onChange(of: app.hasLyrics) { _, has in
            if !has, app.lyrics != nil, app.inspector == .lyrics { app.inspector = .queue }
        }
    }

    private func volumeSymbol(_ v: Double) -> String {
        switch v {
        case 0: "speaker.slash.fill"
        case ..<0.34: "speaker.wave.1.fill"
        case ..<0.67: "speaker.wave.2.fill"
        default: "speaker.wave.3.fill"
        }
    }
}

private struct BarButton: View {
    let systemImage: String
    var active = false
    var size: CGFloat = 15
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .contentTransition(.symbolEffect(.replace.downUp, options: .speed(1.6)))
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : (isEnabled ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.5)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Center "LCD": artwork, title, artist and scrubber.
private struct NowPlayingDisplay: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let player = app.player
        HStack(spacing: 10) {
            if let song = player.currentSong {
                ExpandableArtwork(coverArt: song.coverArt) { app.showNowPlaying = true }
                VStack(spacing: 2) {
                    Text(song.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    HStack(spacing: 4) {
                        ArtistLink(artists: song.artistRefs, text: song.artistDisplay)
                        if song.album != nil {
                            Text("—")
                            AlbumLink(albumId: song.albumId, text: song.albumName)
                        }
                    }
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    Scrubber()
                }
                .frame(maxWidth: .infinity)
            } else if let radio = player.radio {
                ZStack {
                    RoundedRectangle(cornerRadius: 4).fill(Color.accentColor.gradient)
                    Image(systemName: "dot.radiowaves.left.and.right").foregroundStyle(.white)
                }
                .frame(width: 40, height: 40)
                VStack(spacing: 2) {
                    Text(radio.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("Radio in diretta").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: 20))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: 520)
    }
}

private struct Scrubber: View {
    @Environment(AppModel.self) private var app
    @State private var dragValue: Double?
    @State private var hovering = false

    var body: some View {
        let player = app.player
        let total = max(player.duration, 0.001)
        let value = min(dragValue ?? player.currentTime, total)
        HStack(spacing: 6) {
            Text(formatTime(value))
                .frame(width: 34, alignment: .trailing)
                .opacity(hovering ? 1 : 0)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.15))
                    Capsule().fill(Color.primary.opacity(hovering ? 0.75 : 0.5))
                        .frame(width: geo.size.width * CGFloat(value / total))
                        // Player time arrives in 0.25 s steps; glide between them.
                        .animation(dragValue == nil ? .linear(duration: 0.25) : nil, value: value)
                }
                .frame(height: hovering ? 5 : 3)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { g in
                            dragValue = min(max(g.location.x / geo.size.width, 0), 1) * total
                        }
                        .onEnded { _ in
                            if let dragValue { player.seek(to: dragValue) }
                            dragValue = nil
                        }
                )
            }
            .frame(height: 10)
            Text("-" + formatTime(total - value))
                .frame(width: 38, alignment: .leading)
                .opacity(hovering ? 1 : 0)
        }
        .font(.system(size: 9).monospacedDigit())
        .foregroundStyle(.secondary)
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { hovering = h } }
    }
}

struct AirPlayButton: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.player = player
        view.isRoutePickerButtonBordered = false
        return view
    }

    func updateNSView(_ view: AVRoutePickerView, context: Context) {
        view.player = player
    }
}

/// Mini artwork that, on hover, dims and shows an "expand" glyph — two arrows
/// sliding outward around a small square — hinting at the full-screen player.
private struct ExpandableArtwork: View {
    let coverArt: String?
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        CoverArtView(coverArt: coverArt, size: 120, cornerRadius: 4)
            .frame(width: 40, height: 40)
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .fill(.black.opacity(hovering ? 0.45 : 0))
                    ZStack {
                        RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                            .stroke(.white, lineWidth: 1.5)
                            .frame(width: 7, height: 7)
                        Image(systemName: "arrow.up.left")
                            .offset(x: hovering ? -8 : -4, y: hovering ? -8 : -4)
                        Image(systemName: "arrow.down.right")
                            .offset(x: hovering ? 8 : 4, y: hovering ? 8 : 4)
                    }
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .opacity(hovering ? 1 : 0)
                    .scaleEffect(hovering ? 1 : 0.6)
                }
            }
            .scaleEffect(hovering ? 1.06 : 1)
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { h in
                withAnimation(.spring(response: 0.3, dampingFraction: 0.65)) { hovering = h }
            }
            .help("Mostra In riproduzione (⇧⌘F)")
    }
}
