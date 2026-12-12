import EventKit
import Foundation
import Observation

struct CalendarDayItem: Identifiable, Hashable {
    let id: Int
    let date: Date
    let weekdayShort: String
    let dayNumber: Int
    let isToday: Bool
}

struct CalendarEventItem: Identifiable, Sendable {
    let id: String
    let title: String
    let timeRange: String
    let isAllDay: Bool
}

@MainActor
@Observable
final class CalendarManager {
    var now: Date = Date()
    var selectedDate: Date = Calendar.current.startOfDay(for: Date())
    var days: [CalendarDayItem] = []
    var eventsForSelectedDay: [CalendarEventItem] = []
    var hasCalendarAccess: Bool = false

    private var eventStore = EKEventStore()
    private var timer: Timer?

    init() {
        rebuildDays()
        checkAuthorizationAndLoadEvents()
        timer = Timer.scheduledTimer(withTimeInterval: 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
    }

    private func tick() {
        let current = Date()
        let cal = Calendar.current
        if !cal.isDate(current, inSameDayAs: now) {
            now = current
            selectedDate = cal.startOfDay(for: current)
            rebuildDays()
            loadEvents(for: selectedDate)
        } else {
            now = current
        }
    }

    func selectDay(_ day: CalendarDayItem) {
        selectedDate = day.date
        loadEvents(for: day.date)
    }

    func requestAccess() {
        eventStore = EKEventStore()
        eventStore.requestFullAccessToEvents { [weak self] granted, _ in
            Task { @MainActor in
                guard let self else { return }
                self.hasCalendarAccess = granted
                if granted {
                    self.loadEvents(for: self.selectedDate)
                }
            }
        }
    }

    func markAccessGranted() {
        eventStore = EKEventStore()
        hasCalendarAccess = true
        loadEvents(for: selectedDate)
        NotchLogger.log("Calendar", "markAccessGranted -> loaded \(eventsForSelectedDay.count) events")
    }

    func refreshAuthorization() {
        eventStore = EKEventStore()
        checkAuthorizationAndLoadEvents()
    }

    private func checkAuthorizationAndLoadEvents() {
        let status = EKEventStore.authorizationStatus(for: .event)
        NotchLogger.log("Calendar", "checkAuthorizationAndLoadEvents status=\(status.rawValue)")
        if status == .fullAccess || status.rawValue == 3 {
            hasCalendarAccess = true
            loadEvents(for: selectedDate)
            NotchLogger.log("Calendar", "loaded \(eventsForSelectedDay.count) events for selectedDate")
        } else {
            hasCalendarAccess = false
        }
    }

    private func loadEvents(for date: Date) {
        guard hasCalendarAccess else {
            eventsForSelectedDay = []
            return
        }
        let cal = Calendar.current
        let start = cal.startOfDay(for: date)
        guard let end = cal.date(byAdding: .day, value: 1, to: start) else { return }

        let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
        let ekEvents = eventStore.events(matching: predicate)
            .sorted { ($0.startDate ?? start) < ($1.startDate ?? start) }

        let timeFormatter = DateFormatter()
        timeFormatter.dateFormat = "HH:mm"

        eventsForSelectedDay = ekEvents.prefix(3).map { ev in
            let range: String
            if ev.isAllDay {
                range = "All day"
            } else if let s = ev.startDate {
                range = timeFormatter.string(from: s)
            } else {
                range = ""
            }
            return CalendarEventItem(
                id: ev.eventIdentifier ?? UUID().uuidString,
                title: ev.title ?? "Untitled",
                timeRange: range,
                isAllDay: ev.isAllDay
            )
        }
    }

    private func rebuildDays() {
        let cal = Calendar.current
        let today = cal.startOfDay(for: now)
        let weekdayFormatter = DateFormatter()
        weekdayFormatter.dateFormat = "EEE"

        var result: [CalendarDayItem] = []
        for offset in -2...10 {
            if let date = cal.date(byAdding: .day, value: offset, to: today) {
                let dayNum = cal.component(.day, from: date)
                let shortName = offset == 0
                    ? weekdayFormatter.string(from: date).uppercased()
                    : String(weekdayFormatter.string(from: date).prefix(1)).uppercased()
                result.append(
                    CalendarDayItem(
                        id: offset,
                        date: date,
                        weekdayShort: shortName,
                        dayNumber: dayNum,
                        isToday: offset == 0
                    )
                )
            }
        }
        days = result
    }

    var monthShort: String {
        let f = DateFormatter()
        f.dateFormat = "MMM"
        return f.string(from: selectedDate)
    }

    var isSelectedToday: Bool {
        Calendar.current.isDateInToday(selectedDate)
    }
}
