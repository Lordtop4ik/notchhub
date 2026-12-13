import SwiftUI

enum VinylDirection { case forward, backward }

struct VinylSkip {
    let direction: VinylDirection
    let fromTrack: String
    let issued = Date()

    func direction(leaving track: String, at now: Date) -> VinylDirection {
        // Previous can restart the same song. Don't reverse an unrelated later change.
        guard track == fromTrack, now.timeIntervalSince(issued) < 4 else { return .forward }
        return direction
    }
}

struct VinylChange {
    let lift: Double
    let offset: Double
    let incoming: Bool

    init(elapsed: Double, direction: VinylDirection = .forward, incomingDirection: VinylDirection? = nil) {
        func ease(_ t: Double) -> Double {
            let x = min(1, max(0, t))
            return x * x * (3 - 2 * x)
        }
        lift = ease(elapsed / 0.42) - ease((elapsed - 1.22) / 0.46)
        incoming = elapsed >= 0.84
        let travel = incoming ? ease((elapsed - 0.84) / 0.45) - 1 : ease((elapsed - 0.37) / 0.47)
        let movement = incoming ? incomingDirection ?? direction : direction
        offset = movement == .forward ? travel : -travel
    }
}

struct VinylArtworkView: View {
    let artwork: NSImage?
    let track: String
    var skip: VinylSkip?
    let playing: Bool
    let visible: Bool
    let progress: Double
    let accent: Color
    let glow: Bool
    let diameter: CGFloat

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previous: NSImage?
    @State private var changeStart: Date?
    @State private var direction = VinylDirection.forward
    @State private var pendingDirection: VinylDirection?

    private struct Face: Equatable {
        let track: String
        let image: NSImage?
    }

    var body: some View {
        let scale = diameter / 74
        let running = visible && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !running || changeStart == nil)) { tick in
            let elapsed = changeStart.map { tick.date.timeIntervalSince($0) } ?? 2
            let change = VinylChange(elapsed: reduceMotion ? 2 : elapsed, direction: direction,
                                     incomingDirection: pendingDirection)
            VinylSurface(cover: change.incoming ? artwork : previous, change: change,
                         spinning: playing && running, playing: playing, progress: progress,
                         accent: accent, glow: glow && playing && visible)
        }
        .frame(width: 90, height: 76)
        .scaleEffect(scale)
        .frame(width: 90 * scale, height: 76 * scale)
        .onChange(of: Face(track: track, image: artwork)) { old, new in
            // Late artwork for the current song replaces only its stationary label.
            guard old.track != new.track, !reduceMotion else { return }
            // While the first disc is leaving, another skip only changes the incoming cover.
            let now = Date()
            let nextDirection = skip?.direction(leaving: old.track, at: now) ?? .forward
            if let changeStart, !VinylChange(elapsed: now.timeIntervalSince(changeStart)).incoming {
                // Keep the outgoing disc moving. The newest skip decides where its replacement enters.
                pendingDirection = nextDirection
                return
            }
            direction = nextDirection
            pendingDirection = nil
            previous = old.image
            self.changeStart = now
        }
        .task(id: changeStart) {
            guard changeStart != nil else { return }
            do { try await Task.sleep(for: .milliseconds(1720)) } catch { return }
            previous = nil
            changeStart = nil
        }
    }
}

struct VinylSurface: View {
    let cover: NSImage?
    let change: VinylChange
    let spinning: Bool
    let playing: Bool
    let progress: Double
    let accent: Color
    let glow: Bool

    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                Circle().fill(Color(white: 0.09)).strokeBorder(Color(white: 0.24), lineWidth: 0.6)
                Circle().fill(Color.gray).frame(width: 4, height: 4)
                ZStack {
                    VinylGrooves(spinning: spinning)
                    Circle().fill(.black).frame(width: 53.6, height: 53.6)
                    Circle().strokeBorder(.white.opacity(0.55), lineWidth: 0.4).frame(width: 52.6, height: 52.6)
                    Group {
                        if let cover {
                            Image(nsImage: cover).resizable().scaledToFill()
                        } else {
                            Circle().fill(accent.gradient).overlay {
                                Image(systemName: "music.note").font(.system(size: 22)).foregroundStyle(.white)
                            }
                        }
                    }
                    .frame(width: 50, height: 50)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.65), lineWidth: 0.45))
                }
                .offset(y: change.offset * 78)
            }
            .frame(width: 74, height: 74)
            .clipped()
            .artworkGlow(cover, cornerRadius: 37, enabled: glow, settled: abs(change.offset) < 0.1)
            .offset(y: 1)

            tonearm
                .rotationEffect(.radians(0.225 + min(1, max(0, progress)) * 0.085 - 0.39 * (playing ? change.lift : 1)),
                                anchor: UnitPoint(x: 0.5, y: 0.2))
                .animation(.easeInOut(duration: 0.38), value: playing)
                .offset(x: 73, y: 4)
        }
        .frame(width: 90, height: 76, alignment: .topLeading)
    }

    private var tonearm: some View {
        let steel = LinearGradient(colors: [.gray, .white, .gray, Color(white: 0.2)],
                                   startPoint: .leading, endPoint: .trailing)
        return ZStack {
            Capsule().fill(steel).frame(width: 3, height: 33).position(x: 8, y: 24)
            Capsule().fill(steel).frame(width: 3, height: 10).rotationEffect(.degrees(29)).position(x: 6, y: 42)
            RoundedRectangle(cornerRadius: 1).fill(steel).frame(width: 6, height: 10).position(x: 8, y: 5)
            Circle().fill(steel).strokeBorder(.black, lineWidth: 1).frame(width: 13, height: 13)
                .overlay(Circle().fill(Color(white: 0.14)).frame(width: 8, height: 8))
                .overlay(Circle().fill(.white).frame(width: 2, height: 2)).position(x: 8, y: 11)
            RoundedRectangle(cornerRadius: 1).fill(steel).frame(width: 5, height: 10)
                .overlay(alignment: .bottom) { Rectangle().fill(Color(red: 1, green: 0.38, blue: 0.26)).frame(height: 3) }
                .rotationEffect(.degrees(29)).position(x: 3, y: 48)
        }
        .frame(width: 16, height: 55)
        .shadow(color: .black.opacity(0.85), radius: 1, x: 1, y: 2)
    }
}

// Only this layer ticks during normal playback. Rasterize the grooves once for both sizes.
private struct VinylGrooves: View {
    let spinning: Bool
    @State private var started: Date?
    @State private var rotation = 0.0

    private static let texture: NSImage? = {
        let renderer = ImageRenderer(content: grooves)
        renderer.proposedSize = ProposedViewSize(width: 74, height: 74)
        renderer.scale = 3
        return renderer.nsImage
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: !spinning)) { tick in
            let elapsed = started.map { tick.date.timeIntervalSince($0) } ?? 0
            Group {
                if let texture = Self.texture {
                    Image(nsImage: texture).resizable().interpolation(.high)
                } else {
                    Self.grooves
                }
            }
            .rotationEffect(.radians(rotation + elapsed * 2.4))
        }
        .frame(width: 74, height: 74)
        .onChange(of: spinning, initial: true) { _, active in
            let now = Date()
            if let started { rotation += now.timeIntervalSince(started) * 2.4 }
            started = active ? now : nil
        }
    }

    private static var grooves: Canvas<EmptyView> {
        Canvas { context, _ in
            let center = CGPoint(x: 37, y: 37)
            func ring(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: 37 - radius, y: 37 - radius, width: radius * 2, height: radius * 2))
            }
            let shades: [Double] = [0.06, 0.14, 0.07, 0.38, 0.14, 0.06, 0.14, 0.06,
                                    0.14, 0.06, 0.36, 0.13, 0.06, 0.16, 0.06]
            context.fill(ring(36.8), with: .conicGradient(Gradient(colors: shades.map { Color(white: $0) }),
                                                          center: center, angle: .radians(0.25)))
            for radius in stride(from: 27.0, through: 36.0, by: 0.62) {
                context.stroke(ring(radius), with: .color(.black.opacity(0.6)), lineWidth: 0.26)
            }
            for radius in [27.4, 31.2, 35.0] {
                context.stroke(ring(radius), with: .color(.black), lineWidth: 0.65)
                context.stroke(ring(radius + 0.4), with: .color(.white.opacity(0.28)), lineWidth: 0.24)
            }
            context.stroke(ring(36.6), with: .color(.white.opacity(0.45)), lineWidth: 0.5)
            for start in [0.0, 120.0, 240.0] {
                var glint = Path()
                glint.addArc(center: center, radius: 36, startAngle: .degrees(start),
                             endAngle: .degrees(start + 9), clockwise: false)
                context.stroke(glint, with: .color(.white.opacity(0.72)), lineWidth: 0.6)
            }
        }
    }
}
