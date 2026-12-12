import AppKit
import Foundation
import Observation

struct ActiveTimer: Identifiable, Equatable {
    let id: UUID
    var totalSeconds: Int
    var remainingSeconds: Int
    var isPaused: Bool

    init(seconds: Int) {
        self.id = UUID()
        self.totalSeconds = max(seconds, 1)
        self.remainingSeconds = max(seconds, 1)
        self.isPaused = false
    }

    var formattedRemaining: String {
        let h = remainingSeconds / 3600
        let m = (remainingSeconds % 3600) / 60
        let s = remainingSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return 1.0 - (Double(remainingSeconds) / Double(totalSeconds))
    }
}

@MainActor
@Observable
final class TimerManager {
    var pickerHours: Int = 0
    var pickerMinutes: Int = 5
    var pickerSeconds: Int = 0
    var isAddingTimer: Bool = false

    var timers: [ActiveTimer] = []
    private var tickTimer: Timer?

    init() {
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    var hasActiveTimers: Bool {
        !timers.isEmpty
    }

    var primaryRunningTimer: ActiveTimer? {
        timers.first(where: { !$0.isPaused }) ?? timers.first
    }

    var shouldShowPicker: Bool {
        timers.isEmpty || isAddingTimer
    }

    func adjustHours(by delta: Int, haptic: Bool) {
        pickerHours = (pickerHours + delta + 24) % 24
        if haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
    }

    func adjustMinutes(by delta: Int, haptic: Bool) {
        pickerMinutes = (pickerMinutes + delta + 60) % 60
        if haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
    }

    func adjustSeconds(by delta: Int, haptic: Bool) {
        pickerSeconds = (pickerSeconds + delta + 60) % 60
        if haptic {
            NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
        }
    }

    func startPreset(minutes: Int) {
        startTimer(totalSeconds: minutes * 60)
    }

    func startPickedTimer() {
        let total = pickerHours * 3600 + pickerMinutes * 60 + pickerSeconds
        guard total > 0 else { return }
        startTimer(totalSeconds: total)
    }

    func startTimer(totalSeconds: Int) {
        timers.insert(ActiveTimer(seconds: totalSeconds), at: 0)
        isAddingTimer = false
    }

    func togglePause(_ timer: ActiveTimer) {
        guard let idx = timers.firstIndex(where: { $0.id == timer.id }) else { return }
        timers[idx].isPaused.toggle()
    }

    func remove(_ timer: ActiveTimer) {
        timers.removeAll { $0.id == timer.id }
        if timers.isEmpty {
            isAddingTimer = false
        }
    }

    private func tick() {
        guard !timers.isEmpty else { return }
        var finishedAny = false
        for i in timers.indices.reversed() {
            if timers[i].isPaused { continue }
            if timers[i].remainingSeconds > 1 {
                timers[i].remainingSeconds -= 1
            } else {
                timers.remove(at: i)
                finishedAny = true
            }
        }
        if finishedAny {
            NSSound(named: "Glass")?.play()
        }
    }
}
