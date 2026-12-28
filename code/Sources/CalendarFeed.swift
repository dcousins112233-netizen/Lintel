import AppKit
import Combine
@preconcurrency import EventKit

struct CalendarEvent: Identifiable, Equatable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let color: NSColor
    /// A link to a known video-call service, if the event has one.
    let join: URL?
    var isAllDay = false
    var location = ""

    func when(_ now: Date) -> String {
        if isAllDay {
            if start <= now { return "Today, all day" }
            return "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), all day"
        }
        if start <= now { return "Now, until \(end.formatted(date: .omitted, time: .shortened))" }
        let minutes = Int((start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes < 60 { return "In \(minutes) min" }
        let time = start.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDate(start, inSameDayAs: now) { return "Today, \(time)" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(start, inSameDayAs: tomorrow) { return "Tomorrow, \(time)" }
        if start.timeIntervalSince(now) > 6 * 86400 { return "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))), \(time)" }
        return "\(start.formatted(.dateTime.weekday(.abbreviated))), \(time)"
    }
}

/// The next few events from the Calendar app. Reads only while the island is open, and only
/// after you connect it. Adds events you confirm, and never changes existing ones.
@MainActor
class CalendarFeed: ObservableObject {
    enum State: Equatable { case notConnected, denied, ready }
    @Published var state = State.notConnected
    @Published var events: [CalendarEvent] = []
    @Published private(set) var now = Date()
    /// Events lasting all day, kept apart so "next" is always something with a time.
    @Published var allDay: [CalendarEvent] = []
    /// The month in the small calendar, as any day in it, and what's on each of its days.
    @Published private(set) var month = Date()
    @Published var byDay: [Date: [CalendarEvent]] = [:]
    /// The day picked in the small calendar. nil shows what's coming up.
    @Published var picked: Date?

    private var store: EKEventStore?
    private var viewers = 0
    private var timer: Timer?
    private var observer: NSObjectProtocol?
    private let queue = DispatchQueue(label: "local.lintel.calendar", qos: .userInitiated)

    func begin() {
        viewers += 1
        guard viewers == 1 else { return }
        refresh()
        let timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func end() {
        viewers = max(0, viewers - 1)
        if viewers == 0 { timer?.invalidate(); timer = nil; picked = nil; month = Date() }
    }

    /// Moves the small calendar by whole months.
    func turn(_ months: Int) {
        let calendar = Calendar.current
        guard let first = calendar.dateInterval(of: .month, for: month)?.start, let next = calendar.date(byAdding: .month, value: months, to: first) else { return }
        month = calendar.isDate(next, equalTo: Date(), toGranularity: .month) ? Date() : next
        byDay = [:]
        picked = nil
        refresh()
    }

    /// The days in the small calendar's rows, with nil before the 1st.
    static func days(of month: Date, _ calendar: Calendar = .current) -> [Date?] {
        guard let first = calendar.dateInterval(of: .month, for: month)?.start, let count = calendar.range(of: .day, in: .month, for: month)?.count else { return [] }
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        return Array(repeating: nil, count: lead) + (0..<count).map { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    /// What the list shows.
    var listed: [CalendarEvent] { picked.map { byDay[$0] ?? [] } ?? allDay + events }

    /// Shows macOS's permission question. Only ever called from the Connect button.
    func connect() {
        nonisolated(unsafe) let store = self.store ?? EKEventStore()
        self.store = store
        NSApp.activate()
        store.requestFullAccessToEvents { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.refresh() } }
        }
    }

    /// Saves a confirmed event to the default calendar. Returns a way to take back that one event.
    func add(_ draft: EventDraft) throws -> () throws -> Void {
        let store = self.store ?? EKEventStore()
        self.store = store
        guard let calendar = store.defaultCalendarForNewEvents else { throw CocoaError(.fileNoSuchFile, userInfo: [NSLocalizedDescriptionKey: "there's no calendar to add to."]) }
        let event = EKEvent(eventStore: store)
        event.title = draft.title
        event.location = draft.location.isEmpty ? nil : draft.location
        event.startDate = draft.start
        // An all-day event ends on its last day, not the morning after.
        event.endDate = draft.isAllDay ? draft.end.addingTimeInterval(-60) : draft.end
        event.isAllDay = draft.isAllDay
        event.calendar = calendar
        try store.save(event, span: .thisEvent, commit: true)
        refresh()
        return { [weak self] in
            try store.remove(event, span: .thisEvent, commit: true)
            self?.refresh()
        }
    }

    /// Where a new event would go, such as "Home".
    var destination: String? { state == .ready ? store?.defaultCalendarForNewEvents?.title : nil }

    func refresh() {
        now = Date()
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: state = .ready
        case .notDetermined: state = .notConnected; return
        default: state = .denied; events = []; allDay = []; byDay = [:]; return
        }
        nonisolated(unsafe) let store = self.store ?? EKEventStore()
        self.store = store
        if observer == nil {
            observer = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { if let self, self.viewers > 0 { self.refresh() } }
            }
        }
        let start = now, month = month, calendar = Calendar.current
        queue.async {
            let range = store.predicateForEvents(withStart: start, end: start.addingTimeInterval(7 * 86400), calendars: nil)
            let found = Self.read(store, range).filter { $0.end > start }
            let timed = Array(found.filter { !$0.isAllDay }.prefix(10)), whole = Array(found.filter(\.isAllDay).prefix(5))
            var byDay: [Date: [CalendarEvent]] = [:]
            if let span = calendar.dateInterval(of: .month, for: month) {
                for event in Self.read(store, store.predicateForEvents(withStart: span.start, end: span.end, calendars: nil)) {
                    // An event over several days counts on each of them.
                    var day = calendar.startOfDay(for: max(event.start, span.start))
                    repeat {
                        byDay[day, default: []].append(event)
                        guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                        day = next
                    } while day < min(event.end, span.end)
                }
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    if self.events != timed { self.events = timed }
                    if self.allDay != whole { self.allDay = whole }
                    if self.month == month, self.byDay != byDay { self.byDay = byDay }
                }
            }
        }
    }

    private nonisolated static func read(_ store: EKEventStore, _ range: NSPredicate) -> [CalendarEvent] {
        store.events(matching: range)
            .filter { $0.status != .canceled && $0.attendees?.first(where: \.isCurrentUser)?.participantStatus != .declined }
            .sorted { $0.startDate < $1.startDate }
            .map { event in
                CalendarEvent(id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)", title: event.title ?? "Untitled",
                              start: event.startDate, end: event.endDate, color: event.calendar?.color ?? .systemBlue,
                              join: joinLink(in: [event.url?.absoluteString, event.location, event.notes]),
                              isAllDay: event.isAllDay, location: event.location ?? "")
            }
    }

    private nonisolated static let services = ["zoom.us", "meet.google.com", "teams.microsoft.com", "teams.live.com", "webex.com", "facetime.apple.com", "whereby.com"]

    /// Invitations are written by other people, so only secure links to known call services count.
    nonisolated static func joinLink(in texts: [String?]) -> URL? {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return nil }
        for text in texts.compactMap({ $0 }) {
            for match in detector.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                guard let url = match.url, url.scheme?.lowercased() == "https", url.user == nil, url.path.count > 1,
                      let host = url.host()?.lowercased() else { continue }
                if services.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return url }
            }
        }
        return nil
    }
}
