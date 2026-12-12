import SwiftUI

struct AudioVisualizerView: View {
    let isPlaying: Bool
    var style: VisualizerEffectStyle = .spectrograph
    var barCount: Int = 5
    var color: Color = .pink
    var maxHeight: CGFloat = 14
    var barWidth: CGFloat = 2.4
    var spacing: CGFloat = 2.0

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            switch style {
            case .spectrograph:
                spectrographBars(time: t)
            case .wave:
                waveShape(time: t)
            case .bars:
                classicBars(time: t)
            case .vibratingCircle:
                pulsingCircle(time: t)
            }
        }
    }

    private func spectrographBars(time: TimeInterval) -> some View {
        HStack(alignment: .center, spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { index in
                let height = barHeight(for: index, time: time, speedScale: 1.0)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [color, color.opacity(0.65)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: barWidth, height: height)
            }
        }
        .frame(height: maxHeight)
    }

    private func classicBars(time: TimeInterval) -> some View {
        HStack(alignment: .bottom, spacing: spacing + 0.5) {
            ForEach(0..<barCount, id: \.self) { index in
                let height = barHeight(for: index, time: time, speedScale: 1.35)
                RoundedRectangle(cornerRadius: 1, style: .continuous)
                    .fill(color)
                    .frame(width: barWidth + 0.4, height: height)
            }
        }
        .frame(height: maxHeight)
    }

    private func waveShape(time: TimeInterval) -> some View {
        Canvas { context, size in
            let midY = size.height / 2
            let amp: CGFloat = isPlaying ? (size.height * 0.36) : 1.0
            var path = Path()
            let steps = 20
            for i in 0...steps {
                let x = CGFloat(i) / CGFloat(steps) * size.width
                let normX = Double(i) / Double(steps)
                let envelope = sin(normX * .pi)
                let y = midY + CGFloat(sin(normX * 8.0 + time * 6.5) * envelope) * amp
                if i == 0 {
                    path.move(to: CGPoint(x: x, y: y))
                } else {
                    path.addLine(to: CGPoint(x: x, y: y))
                }
            }
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
        }
        .frame(width: CGFloat(barCount) * (barWidth + spacing) + 4, height: maxHeight)
    }

    private func pulsingCircle(time: TimeInterval) -> some View {
        let pulse: CGFloat = isPlaying ? (0.72 + 0.28 * CGFloat((sin(time * 5.5) + 1) / 2)) : 0.6
        return ZStack {
            Circle()
                .fill(color.opacity(0.28))
                .frame(width: maxHeight * pulse, height: maxHeight * pulse)
            Circle()
                .fill(color)
                .frame(width: maxHeight * 0.46, height: maxHeight * 0.46)
        }
        .frame(width: maxHeight, height: maxHeight)
    }

    private func barHeight(for index: Int, time: TimeInterval, speedScale: Double) -> CGFloat {
        guard isPlaying else {
            return max(3.0, maxHeight * 0.22)
        }
        let speeds: [Double] = [5.4, 7.2, 6.1, 8.0, 5.8]
        let phases: [Double] = [0.0, 1.3, 2.6, 0.7, 3.5]
        let speed = speeds[index % speeds.count] * speedScale
        let phase = phases[index % phases.count]
        let wave1 = sin(time * speed + phase)
        let wave2 = cos(time * (speed * 0.63) + phase * 1.7)
        let normalized = ((wave1 * 0.6 + wave2 * 0.4) + 1.0) / 2.0
        let minH = max(3.0, maxHeight * 0.22)
        return minH + CGFloat(normalized) * (maxHeight - minH)
    }
}
