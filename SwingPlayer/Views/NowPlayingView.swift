import SwiftUI

/// Full-window "In riproduzione" screen: big artwork and controls on the left,
/// synced lyrics on the right (or the queue when there are no lyrics).
struct NowPlayingView: View {
    @Environment(AppModel.self) private var app
    @State private var showQueue = false
    /// Fades the lyrics/queue column in while the sheet slides up.
    @State private var appeared = false

    private var lyrics: LyricsContent? { app.lyrics }
    private var hasLyrics: Bool { app.hasLyrics }

    /// Height of the title-bar strip. The whole screen extends under it, so the
    /// controls placed there are inside the sheet and slide with it; when they
    /// were pushed up from below with a negative offset they stuck out above the
    /// sheet's edge while it opened and closed.
    private static let stripHeight: CGFloat = 52
    /// Top inset of a control inside the strip.
    private static let stripOffset: CGFloat = 8

    private static func setWindowMovable(_ movable: Bool) {
        for window in NSApp.windows where window.canBecomeMain { window.isMovable = movable }
    }

    var body: some View {
        let player = app.player
        // No GeometryReader here: it learns its size a moment after the screen
        // appears, and inside the opening animation that made the left column
        // grow from nothing (the progress bar and "…" flew in from the corner).
        HStack(spacing: 64) {
            ControlsColumn()
                .containerRelativeFrame(.horizontal) { width, _ in min(400, width * 0.38) }
            rightColumn
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .opacity(appeared ? 1 : 0)
        }
        .padding(.horizontal, 64)
        .padding(.top, 8)
        .padding(.bottom, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, Self.stripHeight)
        .background(NowPlayingBackground(coverArt: player.currentSong?.coverArt).ignoresSafeArea())
        // The top controls sit in the title-bar strip, next to the window buttons.
        // The system toolbar is hidden while this screen is open (see
        // ToolbarButtonsHider), otherwise it would take the clicks up there.
        .overlay(alignment: .topLeading) {
            Button { app.showNowPlaying = false } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive())
            .keyboardShortcut(.cancelAction)
            .help("Chiudi (esc)")
            .padding(.leading, 92)
            .padding(.top, Self.stripOffset)
        }
        .overlay(alignment: .topTrailing) {
            @Bindable var player = app.player
            HStack(spacing: 10) {
                AirPlayButton(player: player.avPlayer)
                    .frame(width: 22, height: 22)
                Divider().frame(height: 18)
                Slider(value: $player.volume, in: 0...1)
                    .controlSize(.small)
                    .tint(.white)
                    .frame(width: 110)
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.8))
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .glassEffect()
            .onScrollWheel { player.changeVolume(by: $0) }
            // These controls sit in the title-bar strip, where a press also drags
            // the window: dragging the volume moved the whole app instead.
            .onHover { inside in Self.setWindowMovable(!inside) }
            .onDisappear { Self.setWindowMovable(true) }
            .padding(.trailing, 14)
            .padding(.top, Self.stripOffset)
        }
        .overlay(alignment: .bottomTrailing) {
            HStack(spacing: 2) {
                ToggleIcon(systemImage: "quote.bubble.fill", active: hasLyrics && !showQueue) { showQueue = false }
                    .disabled(!hasLyrics)
                ToggleIcon(systemImage: "list.bullet", active: !hasLyrics || showQueue) { showQueue = true }
            }
            .padding(3)
            .glassEffect()
            .padding(22)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .onAppear {
            withAnimation(.easeOut(duration: 0.3)) { appeared = true }
        }
        .task(id: player.currentSong?.id) {
            await app.loadLyrics(for: player.currentSong)
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    @ViewBuilder private var rightColumn: some View {
        let fade = LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: 0.12),
            .init(color: .black, location: 0.85),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)

        if showQueue || lyrics.map({ if case .unavailable = $0 { true } else { false } }) == true {
            VStack(alignment: .leading, spacing: 8) {
                Text("Successivi")
                    .font(.title2.bold())
                    .padding(.leading, 20)
                QueuePanel()
                    .listStyle(.plain)
            }
            .transition(.opacity)
        } else {
            switch lyrics {
            case .synced(let lines):
                SyncedLyrics(lines: lines, fontSize: 30)
                    .mask(fade)
            case .plain(let text):
                ScrollView {
                    Text(text)
                        .font(.system(size: 26, weight: .bold))
                        .lineSpacing(10)
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 80)
                        .padding(.horizontal, 20)
                }
                .mask(fade)
            default:
                ProgressView()
            }
        }
    }
}

// MARK: - Left column

private struct ControlsColumn: View {
    @Environment(AppModel.self) private var app
    @AppStorage(QualityPrefs.inNowPlaying) private var showQuality = true

    var body: some View {
        let player = app.player
        VStack(spacing: 20) {
            Spacer(minLength: 0)

            artwork

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(player.currentSong?.title ?? player.radio?.name ?? String(localized: "Niente in riproduzione"))
                        .font(.system(size: 17, weight: .bold))
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(.easeInOut(duration: 0.3), value: player.currentSong?.id)
                    Group {
                        if let song = player.currentSong {
                            HStack(spacing: 5) {
                                ArtistLink(artists: song.artistRefs, text: song.artistDisplay)
                                if song.album != nil {
                                    Text("—")
                                    AlbumLink(albumId: song.albumId, text: song.albumName)
                                }
                            }
                        } else {
                            Text(subtitle)
                        }
                    }
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                }
                Spacer()
                if let song = player.currentSong {
                    Menu {
                        SongMenuItems(song: song) { }
                    } label: {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(.white.opacity(0.15), in: Circle())
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }

            if let song = player.currentSong {
                LargeScrubber()
                if showQuality {
                    QualityLabel(song: song, large: true)
                        .foregroundStyle(.white.opacity(0.7))
                        .frame(maxWidth: .infinity)
                        .padding(.top, -10)
                }
            } else if player.radio != nil {
                Label("IN DIRETTA", systemImage: "dot.radiowaves.left.and.right")
                    .font(.caption.bold())
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                ControlButton(systemImage: "shuffle", size: 17, active: player.shuffle) { player.toggleShuffle() }
                Spacer()
                ControlButton(systemImage: "backward.fill", size: 26) { player.previous() }
                Spacer()
                ControlButton(systemImage: player.isPlaying ? "pause.fill" : "play.fill", size: 38) { player.togglePlayPause() }
                    .frame(width: 44)
                Spacer()
                ControlButton(systemImage: "forward.fill", size: 26) { player.next() }
                Spacer()
                ControlButton(systemImage: player.repeatMode == .one ? "repeat.1" : "repeat", size: 17,
                              active: player.repeatMode != .off) { player.cycleRepeat() }
            }
            .padding(.horizontal, 4)
            .disabled(!player.hasContent)

            Spacer(minLength: 0)
        }
    }

    private var subtitle: String {
        let player = app.player
        if let song = player.currentSong {
            return [song.artist, song.album].compactMap { $0 }.joined(separator: " — ")
        }
        return player.radio != nil ? String(localized: "Radio") : ""
    }

    @ViewBuilder private var artwork: some View {
        let player = app.player
        Group {
            if let song = player.currentSong {
                CoverArtView(coverArt: song.coverArt, size: 800, cornerRadius: 12)
                    .onTapGesture { if let id = song.albumId { app.open(.album(id)) } }
                    .help("Vai all'album")
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.1))
                    Image(systemName: player.radio != nil ? "dot.radiowaves.left.and.right" : "music.note")
                        .font(.system(size: 80, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.5))
                }
                .aspectRatio(1, contentMode: .fit)
            }
        }
        .shadow(color: .black.opacity(0.45), radius: 30, y: 14)
        .scaleEffect(player.isPlaying ? 1 : 0.88)
        .animation(.spring(response: 0.45, dampingFraction: 0.75), value: player.isPlaying)
        .animation(.easeInOut(duration: 0.35), value: player.currentSong?.coverArt)
    }
}

private struct ControlButton: View {
    let systemImage: String
    var size: CGFloat
    var active = false
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .contentTransition(.symbolEffect(.replace.downUp, options: .speed(1.6)))
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(active ? Color.white : Color.white.opacity(isEnabled ? (size < 20 ? 0.55 : 0.95) : 0.3))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct ToggleIcon: View {
    let systemImage: String
    let active: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 36, height: 30)
                .background(.white.opacity(active ? 0.28 : 0), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct LargeScrubber: View {
    @Environment(AppModel.self) private var app
    @State private var dragValue: Double?
    @State private var hovering = false
    @State private var width: CGFloat = 1

    var body: some View {
        let player = app.player
        let total = max(player.duration, 0.001)
        let value = min(dragValue ?? player.currentTime, total)
        VStack(spacing: 5) {
            // Drawn as shapes instead of sized through a GeometryReader: that
            // one learns its width a moment after appearing, and inside the
            // opening animation the bar flew in from the corner.
            ZStack {
                Capsule().fill(.white.opacity(0.2))
                BarFill(fraction: value / total)
                    .fill(.white.opacity(hovering || dragValue != nil ? 0.95 : 0.7))
                    .animation(dragValue == nil ? .linear(duration: 0.25) : nil, value: value)
            }
            .frame(height: hovering || dragValue != nil ? 8 : 5)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { g in dragValue = min(max(g.location.x / max(width, 1), 0), 1) * total }
                    .onEnded { _ in
                        if let dragValue { player.seek(to: dragValue) }
                        dragValue = nil
                    }
            )
            .frame(height: 12)
            HStack {
                Text(formatTime(value))
                Spacer()
                Text("-" + formatTime(total - value))
            }
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
    }
}

/// The played part of the progress bar: a capsule as wide as `fraction` of the track.
private struct BarFill: Shape {
    var fraction: Double
    var animatableData: Double {
        get { fraction }
        set { fraction = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let width = rect.width * min(max(fraction, 0), 1)
        return Capsule().path(in: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height))
    }
}

// MARK: - Animated background

/// Apple Music–style backdrop: a 3×3 `MeshGradient` in the cover's colours whose
/// control points drift slowly. Drawn directly on the GPU each frame, so memory
/// stays flat (a live SwiftUI `.blur` on window-sized layers cost ~400 MB).
private struct NowPlayingBackground: View {
    let coverArt: String?
    var body: some View { CoverBackdrop(coverArt: coverArt, animated: true) }
}

/// Mesh gradient in a cover's colours; animated for Now Playing, still for banners.
struct CoverBackdrop: View {
    @Environment(AppModel.self) private var app
    let coverArt: String?
    var animated = false
    var shade: [Color] = [.black.opacity(0.2), .black.opacity(0.05), .black.opacity(0.35)]
    @State private var palette: CoverPalette.Result?
    /// Counts palette changes, to stack each new one above the previous.
    @State private var generation = 0

    /// Palettes already computed, so reopening Now Playing shows colours instantly.
    private static var cache: [String: CoverPalette.Result] = [:]

    init(coverArt: String?, animated: Bool = false,
         shade: [Color] = [.black.opacity(0.2), .black.opacity(0.05), .black.opacity(0.35)]) {
        self.coverArt = coverArt
        self.animated = animated
        self.shade = shade
        _palette = State(initialValue: coverArt.flatMap { Self.cache[$0] })
    }

    /// Computes (and caches) the palette ahead of time, e.g. when a song starts.
    static func warm(_ coverArt: String?, client: SubsonicClient?) async {
        guard let coverArt, let client, cache[coverArt] == nil else { return }
        let key = "\(client.displayHost)/\(coverArt)@100"
        guard let source = await ImageCache.shared.image(for: client.coverURL(id: coverArt, size: 100), key: key),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        if let result = await Task.detached(priority: .utility, operation: { CoverPalette.make(from: cg, id: coverArt) }).value {
            if cache.count > 200 { cache.removeAll() }
            cache[coverArt] = result
        }
    }

    var body: some View {
        ZStack {
            Color(white: 0.12)
            if let palette {
                Group {
                    if animated {
                        AnimatedMesh(colors: palette.colors)
                    } else {
                        MeshGradient(width: 3, height: 3, points: AnimatedMesh.points(at: 0),
                                     colors: palette.colors, smoothsColors: true)
                    }
                }
                // Keyed by the colours, not the cover: songs of one album have
                // their own cover ids but the same picture, so nothing changes.
                // A new palette fades in over the old one, which only leaves once
                // covered; fading both at once dipped to the dark base in between.
                .id(palette.colors)
                .zIndex(Double(generation))
                .transition(.asymmetric(
                    insertion: .opacity,
                    removal: .opacity.animation(.linear(duration: 0.05).delay(1.0))))
            }
            // Keeps white text legible on bright covers.
            LinearGradient(colors: shade, startPoint: .top, endPoint: .bottom)
                .zIndex(.greatestFiniteMagnitude)
        }
        .animation(.easeInOut(duration: 1.0), value: palette?.colors)
        .task(id: coverArt) {
            guard let coverArt else { palette = nil; return }
            await Self.warm(coverArt, client: app.client)
            if !Task.isCancelled, let cached = Self.cache[coverArt], cached.colors != palette?.colors {
                generation += 1
                palette = cached
            }
        }
    }
}

struct AnimatedMesh: View {
    let colors: [Color]   // 9, row-major top-left → bottom-right

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            MeshGradient(width: 3, height: 3, points: Self.points(at: t), colors: colors, smoothsColors: true)
        }
    }

    /// Corners stay pinned; edge midpoints slide along their edge and the centre wanders.
    static func points(at t: Double) -> [SIMD2<Float>] {
        func f(_ v: Double) -> Float { Float(v) }
        return [
            [0, 0], [f(0.5 + 0.2 * sin(t * 0.17)), 0], [1, 0],
            [0, f(0.5 + 0.2 * cos(t * 0.16))],
            [f(0.5 + 0.22 * sin(t * 0.13)), f(0.5 + 0.22 * cos(t * 0.11))],
            [1, f(0.5 + 0.2 * sin(t * 0.15))],
            [0, 1], [f(0.5 + 0.2 * cos(t * 0.12)), 1], [1, 1],
        ]
    }
}

nonisolated enum CoverPalette {
    struct Result: Sendable {
        let id: String
        let colors: [Color]
    }

    private struct HSB { var h: Double, s: Double, b: Double }

    /// Nine colours laid out like the cover (3×3 grid averages), with near-neutral
    /// areas pulled towards the cover's dominant vivid colour so the result is
    /// rich rather than grey.
    static func make(from image: CGImage, id: String) -> Result? {
        let n = 24
        var px = [UInt8](repeating: 0, count: n * n * 4)
        guard let ctx = CGContext(data: &px, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))

        func rgb(_ x: Int, _ y: Int) -> (Double, Double, Double) {
            let i = (y * n + x) * 4      // row 0 = top of the image
            return (Double(px[i]) / 255, Double(px[i + 1]) / 255, Double(px[i + 2]) / 255)
        }

        // Dominant vivid colour: hue histogram weighted by saturation² × brightness.
        var weight = [Double](repeating: 0, count: 12)
        var sums = [(h: (Double, Double), s: Double, b: Double)](repeating: ((0, 0), 0, 0), count: 12)
        for y in 0..<n { for x in 0..<n {
            let c = hsb(rgb(x, y))
            guard c.s > 0.2, c.b > 0.15 else { continue }
            let bin = min(Int(c.h * 12), 11)
            let w = c.s * c.s * c.b
            weight[bin] += w
            sums[bin].h.0 += cos(c.h * 2 * .pi) * w
            sums[bin].h.1 += sin(c.h * 2 * .pi) * w
            sums[bin].s += c.s * w
            sums[bin].b += c.b * w
        }}
        var dominant: HSB?
        if let best = weight.indices.max(by: { weight[$0] < weight[$1] }), weight[best] > Double(n * n) * 0.004 {
            let w = weight[best]
            var h = atan2(sums[best].h.1, sums[best].h.0) / (2 * .pi)
            if h < 0 { h += 1 }
            dominant = HSB(h: h, s: sums[best].s / w, b: sums[best].b / w)
        }

        // 3×3 grid averages.
        var colors: [Color] = []
        let cell = n / 3
        for gy in 0..<3 { for gx in 0..<3 {
            var r = 0.0, g = 0.0, b = 0.0
            for y in gy * cell..<(gy + 1) * cell { for x in gx * cell..<(gx + 1) * cell {
                let c = rgb(x, y); r += c.0; g += c.1; b += c.2
            }}
            let count = Double(cell * cell)
            var c = hsb((r / count, g / count, b / count))
            if let d = dominant, c.s < 0.4 {
                let t = (0.4 - c.s) / 0.4 * 0.7
                if c.s < 0.15 || t > 0.35 { c.h = d.h }
                c.s += (d.s - c.s) * t
                c.b += (d.b - c.b) * t * 0.6
            }
            // Alternate a little brightness so the mesh has depth.
            let depth = (gx + gy).isMultiple(of: 2) ? 0.9 : 0.7
            colors.append(Color(hue: c.h,
                                saturation: min(c.s * 1.2 + 0.05, 1),
                                brightness: min(max(c.b * depth, 0.16), 0.78)))
        }}
        return Result(id: id, colors: colors)
    }

    private static func hsb(_ c: (Double, Double, Double)) -> HSB {
        let (r, g, b) = c
        let mx = max(r, g, b), mn = min(r, g, b), d = mx - mn
        var h = 0.0
        if d > 0 {
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h /= 6
            if h < 0 { h += 1 }
        }
        return HSB(h: h, s: mx == 0 ? 0 : d / mx, b: mx)
    }
}
