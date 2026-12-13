import ApplicationServices
import Foundation

/// A player may expose seconds, milliseconds, percentages or a normalized range.
enum PlaybackSlider {
    struct Scale {
        let minimum: Double
        let maximum: Double
        let duration: Double

        func value(at fraction: Double) -> Double {
            minimum + fraction * (maximum - minimum)
        }

        func seconds(_ value: Double) -> Double {
            duration * (value - minimum) / (maximum - minimum)
        }
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }

    private static func number(_ element: AXUIElement, _ name: String) -> Double? {
        (attribute(element, name) as? NSNumber)?.doubleValue
    }

    static func isTimeline(label: String, maximum: Double, duration: Double) -> Bool {
        let text = label.lowercased()
        guard !["volume", "громк", "balance", "speed", "скорость"].contains(where: text.contains) else { return false }
        let named = ["time code", "timecode", "playback position", "seek", "elapsed", "scrub",
                     "progress", "таймкод", "перемот", "позиция", "время воспроизведения"].contains(where: text.contains)
        return named || (maximum > 10 && maximum != 100 && abs(maximum - duration) < 2)
    }

    private static func find(in app: AXUIElement, duration: Double) -> AXUIElement? {
        guard let windows = attribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        var visited = 0
        func search(_ element: AXUIElement, depth: Int) -> AXUIElement? {
            guard depth <= 24, visited < 1500, !Task.isCancelled else { return nil }
            visited += 1
            if attribute(element, kAXRoleAttribute) as? String == kAXSliderRole {
                let label = [kAXDescriptionAttribute, kAXTitleAttribute, kAXHelpAttribute]
                    .compactMap { attribute(element, $0) as? String }.joined(separator: " ")
                let maximum = number(element, kAXMaxValueAttribute) ?? 0
                if isTimeline(label: label, maximum: maximum, duration: duration) { return element }
            }
            if let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                for child in children.prefix(80).reversed() {
                    if let result = search(child, depth: depth + 1) { return result }
                }
            }
            return nil
        }
        for window in windows {
            if let result = search(window, depth: 0) { return result }
        }
        return nil
    }

    // AX actions and reads run off the main actor. Never send input to the focused window.
    static func seek(pid: pid_t, fraction: Double, duration: Double) async -> Double? {
        guard AXIsProcessTrusted(), !Task.isCancelled else { return nil }
        let app = AXUIElementCreateApplication(pid)
        guard let slider = find(in: app, duration: duration),
              let high = number(slider, kAXMaxValueAttribute) else { return nil }
        let low = number(slider, kAXMinValueAttribute) ?? 0
        guard high > low, high.isFinite, low.isFinite else { return nil }
        let scale = Scale(minimum: low, maximum: high, duration: duration)
        let target = scale.value(at: fraction)
        guard var current = number(slider, kAXValueAttribute), !Task.isCancelled else { return nil }

        // Some players acknowledge a value write but ignore it. Read back before choosing a fallback.
        if AXUIElementSetAttributeValue(slider, kAXValueAttribute as CFString, NSNumber(value: target)) == .success {
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled, let observed = number(slider, kAXValueAttribute) else { return nil }
            current = observed
        }
        var actions: CFArray?
        AXUIElementCopyActionNames(slider, &actions)
        let supported = actions as? [String] ?? []
        var step: Double?
        var stalled = 0
        let deadline = ContinuousClock.now + .seconds(5)
        while !Task.isCancelled, ContinuousClock.now < deadline {
            let delta = target - current
            if abs(scale.seconds(current) - duration * fraction) <= 0.6 { break }
            let action = delta > 0 ? kAXIncrementAction : kAXDecrementAction
            guard supported.contains(action) else { break }
            let count: Int
            if let step {
                if abs(delta) < step / 2 { break }
                count = Int(min(24, max(1, (abs(delta) / step).rounded(.down))))
            } else {
                count = 1
            }
            for _ in 0..<count {
                guard !Task.isCancelled, AXUIElementPerformAction(slider, action as CFString) == .success
                else { return scale.seconds(current) }
            }
            try? await Task.sleep(for: .milliseconds(55))
            guard !Task.isCancelled, let observed = number(slider, kAXValueAttribute) else { return nil }
            let movement = (observed - current) * (delta > 0 ? 1 : -1)
            current = observed
            if movement > 0 {
                if step == nil { step = movement }
                stalled = 0
            } else {
                stalled += 1
                if stalled >= 3 { break }
            }
        }
        return scale.seconds(current)
    }
}
