import Foundation

struct EventDraft: Equatable {
    var title: String
    var location: String
    var start: Date
    var end: Date
    var isAllDay: Bool
    /// The note with its date and time taken out, for tidying the name.
    var words: String

    var when: String {
        let day = Calendar.current.isDate(start, equalTo: Date(), toGranularity: .year)
            ? start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
            : start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
        if isAllDay {
            let days = Int((end.timeIntervalSince(start) / 86400).rounded())
            return days > 1 ? "\(day), \(days) days" : "\(day), all day"
        }
        return "\(day), \(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
    }
}

/// Reads the date, time and length out of a note such as "gym monday 7am for 45 min".
/// Plain rules rather than AI, so the same words always give the same day.
struct EventParser {
    var now = Date()
    var calendar = Calendar.current
    var monthFirst = (DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: .current) ?? "M").hasPrefix("M")

    private static let weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
    private static let months = ["january", "february", "march", "april", "may", "june", "july", "august", "september", "october", "november", "december"]
    private static let monthPattern = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    /// Long, distinctive words that are safe to correct when one letter is off.
    private static let correctable = weekdays + months.filter { $0.count > 5 } + ["tomorrow", "evening", "afternoon", "morning", "tonight"]

    func parse(_ note: String) -> EventDraft? {
        var text = Self.corrected(note)
        var day: Date?, exact: Date?, minutes: Int?, wholeDays: Int?
        var time: (hour: Int, minute: Int)?, end: (hour: Int, minute: Int)?
        let today = calendar.startOfDay(for: now)
        func shift(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: days, to: today) }

        // Length, and "in 20 minutes".
        let number = "(half an|an|a|\\d+(?:\\.\\d+)?)", unit = "(hours?|hrs?|h|minutes?|mins?|m|days?|weeks?)"
        if let m = Self.take("\\bin \(number)\\s*\(unit)\\b", &text), let amount = Self.amount(m[1]) {
            switch m[2]!.prefix(1).lowercased() {
            case "h": exact = now.addingTimeInterval(amount * 3600)
            case "m": exact = now.addingTimeInterval(amount * 60)
            case "d": day = shift(Int(amount))
            default: day = shift(Int(amount * 7))
            }
        }
        if let m = Self.take("\\bfor (?:about )?\(number)\\s*\(unit)(?:\\s*(?:and )?(a half|\\d+)\\s*(?:minutes?|mins?|m)?)?\\b", &text)
            ?? Self.take("\\b(\\d+(?:\\.\\d+)?)[\\s-]*(hours?|hrs?|minutes?|mins?)\\b", &text), let amount = Self.amount(m[1]) {
            let extra = m.count > 3 ? m[3] : nil
            switch m[2]!.prefix(1).lowercased() {
            case "h": minutes = Int(amount * 60) + (extra == "a half" ? 30 : Int(extra ?? "") ?? 0)
            case "m": minutes = Int(amount)
            case "d": wholeDays = Int(amount)
            default: wholeDays = Int(amount * 7)
            }
        }

        // The day.
        let suffix = "(?:st|nd|rd|th)?"
        if let m = Self.take("\\b(?:on )?(20\\d{2})-(\\d{1,2})-(\\d{1,2})\\b", &text) {
            day = date(year: Int(m[1]!), month: Int(m[2]!)!, day: Int(m[3]!)!)
        } else if let m = Self.take("\\b(?:on )?(?:the )?\(Self.monthPattern)\\.? (?:the )?(\\d{1,2})\(suffix)(?:,? (20\\d{2}))?\\b(?!:)", &text) {
            day = date(year: m[3].flatMap { Int($0) }, month: Self.month(m[1]!), day: Int(m[2]!)!)
        } else if let m = Self.take("\\b(?:on )?(?:the )?(\\d{1,2})\(suffix) (?:of )?\(Self.monthPattern)\\b(?:,? (20\\d{2}))?", &text) {
            day = date(year: m[3].flatMap { Int($0) }, month: Self.month(m[2]!), day: Int(m[1]!)!)
        } else if let m = Self.take("\\b(?:on )?(\\d{1,2})/(\\d{1,2})(?:/(\\d{4}|\\d{2}))?\\b", &text) {
            let a = Int(m[1]!)!, b = Int(m[2]!)!
            let year = m[3].flatMap { Int($0) }.map { $0 < 100 ? $0 + 2000 : $0 }
            day = monthFirst ? date(year: year, month: a, day: b) ?? date(year: year, month: b, day: a)
                             : date(year: year, month: b, day: a) ?? date(year: year, month: a, day: b)
        } else if let m = Self.take("\\b(?:on )?the (\\d{1,2})(?:st|nd|rd|th)\\b", &text) {
            day = nextMonthly(Int(m[1]!)!)
        }
        var weekday: Int?, nextWeek = false
        // Taken even when there's also a date, as in "monday 4 jan", so it doesn't end up in the name.
        let spare = day != nil
        if let m = Self.take("\\b(?:on )?(?:(next|this|coming) )?(\(Self.weekdays.joined(separator: "|")))\\b", &text)
            ?? Self.take("\\b(?:on )?(?:(next|this|coming) )?(mon|tues?|wed|thu(?:rs?)?|fri|sat|sun)\\b", &text) {
            if !spare { weekday = Self.weekdays.firstIndex { $0.hasPrefix(m[2]!.lowercased().prefix(3)) }; nextWeek = m[1]?.lowercased() == "next" }
        } else if Self.take("\\b(?:the )?day after tomorrow\\b", &text) != nil { day = shift(2)
        } else if Self.take("\\b(?:tomorrow|tmrw|tmr|tmw)\\b", &text) != nil { day = shift(1)
        } else if Self.take("\\btoday\\b", &text) != nil { day = today
        } else if Self.take("\\bnext week\\b", &text) != nil { day = shift(7) }

        // The time of day.
        var part: String?
        if Self.take("\\b(?:tonight|at night)\\b", &text) != nil { part = "tonight"; if day == nil, weekday == nil { day = today } }
        else if let m = Self.take("\\b(in the |this )?(morning|afternoon|evening)\\b", &text) {
            part = m[2]!.lowercased()
            if m[1]?.lowercased() == "this ", day == nil, weekday == nil { day = today }
        }
        let half = "(am|pm|a\\.m\\.|p\\.m\\.)?"
        if let m = Self.take("\\b(from |at )?(\\d{1,2})(?:[:.](\\d{2}))?\\s*\(half)\\s*(?:-|–|to|until|till)\\s*(\\d{1,2})(?:[:.](\\d{2}))?\\s*\(half)(?!\\w|:)", &text, where: { m in
            m[1] != nil || m[3] != nil || m[4] != nil || m[6] != nil || m[7] != nil
        }) {
            let last = Self.clock(m[5], m[6], m[7] ?? (m[4]?.lowercased().hasPrefix("p") == true ? "pm" : nil), part)
            var first = Self.clock(m[2], m[3], m[4] ?? m[7], part)
            // "11-1pm" starts in the morning.
            if m[4] == nil, m[7] != nil, let a = first, let b = last, a.hour * 60 + a.minute >= b.hour * 60 + b.minute { first = (a.hour % 12, a.minute) }
            time = first
            end = last
        } else if let m = Self.take("\\b(?:at )?(half past|quarter past|quarter to) (\\d{1,2})\\s*\(half)(?!\\w)", &text), let base = Self.clock(m[2], nil, m[3], part) {
            switch m[1]!.lowercased() {
            case "half past": time = (base.hour, 30)
            case "quarter past": time = (base.hour, 15)
            default: time = ((base.hour + 23) % 24, 45)
            }
        } else if let m = Self.take("\\b(?:at )?(\\d{1,2})[:.](\\d{2})\\s*\(half)(?!\\w)", &text) { time = Self.clock(m[1], m[2], m[3], part)
        } else if let m = Self.take("\\b(?:at )?(\\d{1,2})\\s*(am|pm|a\\.m\\.|p\\.m\\.)(?!\\w)", &text) { time = Self.clock(m[1], nil, m[2], part)
        } else if let m = Self.take("\\bat (\\d{1,2})(?:\\s*o'?clock)?\\b", &text) { time = Self.clock(m[1], nil, nil, part)
        } else if Self.take("\\b(?:at )?(?:noon|midday)\\b", &text) != nil { time = (12, 0)
        } else if Self.take("\\b(?:at )?midnight\\b", &text) != nil { time = (24, 0) }
        if time == nil, let part { time = ["morning": (9, 0), "afternoon": (14, 0), "evening": (19, 0), "tonight": (20, 0)][part] }

        // Put them together.
        func moment(_ day: Date, _ clock: (hour: Int, minute: Int)) -> Date? {
            let base = clock.hour >= 24 ? calendar.date(byAdding: .day, value: 1, to: day) ?? day : day
            return calendar.date(bySettingHour: clock.hour % 24, minute: clock.minute, second: 0, of: base)
        }
        if let weekday {
            let current = calendar.component(.weekday, from: now) - 1
            var ahead = (weekday - current + 7) % 7
            if nextWeek {
                // The one in next week, counting weeks from Monday.
                ahead = 7 - (current + 6) % 7 + (weekday + 6) % 7
            } else if ahead == 0, let time, let start = moment(today, time), start <= now { ahead = 7 }
            day = shift(ahead)
        }
        let words = Self.tidy(text)
        let named = words.isEmpty ? "New event" : words.prefix(1).uppercased() + words.dropFirst()
        var draft = EventDraft(title: named, location: "", start: now, end: now, isAllDay: false, words: words)
        if let split = words.range(of: "\\s(?:at|@|in)\\s+(?=\\S)", options: [.regularExpression, .caseInsensitive]) {
            draft.location = String(words[split.upperBound...])
            draft.title = String(named.prefix(words.distance(from: words.startIndex, to: split.lowerBound)))
        }
        if let exact {
            draft.start = calendar.date(bySetting: .second, value: 0, of: exact) ?? exact
        } else if let time {
            guard var start = moment(day ?? today, time) else { return nil }
            // "7am" said at 4pm means tomorrow.
            if day == nil, weekday == nil, start <= now { start = calendar.date(byAdding: .day, value: 1, to: start) ?? start }
            draft.start = start
        } else if let day {
            draft.start = day
            draft.end = calendar.date(byAdding: .day, value: max(1, wholeDays ?? 1), to: day) ?? day
            if let minutes { draft.end = day.addingTimeInterval(Double(minutes) * 60) } else { draft.isAllDay = true; return draft }
            return nil  // A length but no time: ask rather than guess.
        } else {
            return nil
        }
        if let end, let finish = moment(calendar.startOfDay(for: draft.start), end) {
            draft.end = finish > draft.start ? finish : calendar.date(byAdding: .day, value: 1, to: finish) ?? finish
        } else {
            draft.end = draft.start.addingTimeInterval(Double(max(1, minutes ?? wholeDays.map { $0 * 1440 } ?? 60)) * 60)
        }
        return draft
    }

    // MARK: Pieces

    /// Removes the first match and returns its groups.
    private static func take(_ pattern: String, _ text: inout String, where accept: ([String?]) -> Bool = { _ in true }) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            let groups = (0..<match.numberOfRanges).map { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
            guard accept(groups), let range = Range(match.range, in: text) else { continue }
            text.replaceSubrange(range, with: " ")
            return groups
        }
        return nil
    }

    private static func amount(_ text: String?) -> Double? {
        switch text?.lowercased() {
        case "a", "an": 1
        case "half an": 0.5
        case let other?: Double(other)
        case nil: nil
        }
    }

    private static func month(_ name: String) -> Int { (months.firstIndex { $0.hasPrefix(name.lowercased().prefix(3)) } ?? 0) + 1 }

    /// Without am or pm, 1 to 7 are taken as afternoon and 8 to 11 as morning.
    private static func clock(_ hour: String?, _ minute: String?, _ half: String?, _ part: String?) -> (hour: Int, minute: Int)? {
        guard let hour, let value = Int(hour), let minutes = Int(minute ?? "0"), value <= 24, minutes < 60 else { return nil }
        if let half {
            guard (1...12).contains(value) else { return (value % 24, minutes) }
            return (value % 12 + (half.lowercased().hasPrefix("p") ? 12 : 0), minutes)
        }
        if value > 12 || value == 0 || hour.hasPrefix("0") { return (value, minutes) }
        switch part {
        case "morning": return (value % 12, minutes)
        case "afternoon", "evening", "tonight": return (value % 12 + 12, minutes)
        default: return (value < 8 ? value + 12 : value, minutes)
        }
    }

    private func date(year: Int?, month: Int, day: Int) -> Date? {
        let today = calendar.startOfDay(for: now), current = calendar.component(.year, from: now)
        // Far enough ahead to reach the next 29 February.
        for candidate in year.map({ [$0] }) ?? Array(current...(current + 8)) {
            let parts = DateComponents(year: candidate, month: month, day: day)
            guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == day, calendar.component(.month, from: date) == month else { continue }
            if year != nil || date >= today { return date }
        }
        return nil
    }

    private func nextMonthly(_ day: Int) -> Date? {
        let parts = calendar.dateComponents([.year, .month], from: now)
        for ahead in 0..<12 {
            let index = parts.month! - 1 + ahead
            if let found = date(year: parts.year! + index / 12, month: index % 12 + 1, day: day), found >= calendar.startOfDay(for: now) { return found }
        }
        return nil
    }

    private static func tidy(_ text: String) -> String {
        var words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        let loose: Set<String> = ["at", "on", "in", "from", "for", "by", "the", "this", "next", "of", "and", "-", "–", ",", ".", "to", "until", "@"]
        while let last = words.last, loose.contains(last.lowercased()) { words.removeLast() }
        while let first = words.first, ["at", "on", "from", "for", "by", "and", "-", "–", ",", ".", "until"].contains(first.lowercased()) { words.removeFirst() }
        return words.joined(separator: " ").replacingOccurrences(of: " ,", with: ",").trimmingCharacters(in: CharacterSet(charactersIn: " ,"))
    }

    // MARK: Spelling

    private static func corrected(_ note: String) -> String {
        note.split(whereSeparator: \.isWhitespace).map { word in
            let plain = word.lowercased()
            guard plain.count >= 5, !correctable.contains(plain) else { return String(word) }
            return correctable.first { isOneSlip(plain, $0) } ?? String(word)
        }.joined(separator: " ")
    }

    /// One letter missing, added, wrong or swapped with its neighbour.
    static func isOneSlip(_ a: String, _ b: String) -> Bool {
        let a = Array(a), b = Array(b)
        guard abs(a.count - b.count) <= 1, a.first == b.first else { return false }
        var i = 0
        while i < min(a.count, b.count), a[i] == b[i] { i += 1 }
        if a.count == b.count {
            if a[(i + 1)...].elementsEqual(b[(i + 1)...]) { return true }
            return i + 1 < a.count && a[i] == b[i + 1] && a[i + 1] == b[i] && a[(i + 2)...].elementsEqual(b[(i + 2)...])
        }
        return a.count > b.count ? a[(i + 1)...].elementsEqual(b[i...]) : a[i...].elementsEqual(b[(i + 1)...])
    }
}
