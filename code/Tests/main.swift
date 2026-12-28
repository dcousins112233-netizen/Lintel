// Checks for reading typed events. Run them with ./test.sh
import Foundation

var failures = 0, checks = 0
func expect(_ ok: Bool, _ message: @autoclosure () -> String) {
    checks += 1
    if !ok { failures += 1; print("FAILED: \(message())") }
}

var calendar = Calendar(identifier: .gregorian)
calendar.timeZone = TimeZone(identifier: "Europe/London")!
// Monday 28 December 2026, 10:00.
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 10))!
let parser = EventParser(now: now, calendar: calendar, monthFirst: true)

func show(_ note: String) -> String {
    guard let draft = parser.parse(note) else { return "nothing" }
    let p = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: draft.start)
    let day = String(format: "%d-%02d-%02d", p.year!, p.month!, p.day!)
    let minutes = Int(draft.end.timeIntervalSince(draft.start) / 60)
    let time = draft.isAllDay ? "all day" : String(format: "%02d:%02d", p.hour!, p.minute!) + " \(minutes)m"
    return "\(draft.title)|\(draft.location)|\(day) \(time)"
}

let cases: [(String, String)] = [
    // Everyday notes.
    ("gym monday 7am for 45 min", "Gym||2027-01-04 07:00 45m"),
    ("gym monday 7pm", "Gym||2026-12-28 19:00 60m"),
    ("lunch with sam tomorrow at 1", "Lunch with sam||2026-12-29 13:00 60m"),
    ("dentist fri 3pm", "Dentist||2027-01-01 15:00 60m"),
    ("dentist next friday 3pm", "Dentist||2027-01-08 15:00 60m"),
    ("call mum in 20 minutes", "Call mum||2026-12-28 10:20 60m"),
    ("trip in 3 days", "Trip||2026-12-31 all day"),
    ("holiday 4 jan for 2 weeks", "Holiday||2027-01-04 all day"),
    ("meeting monday 4 jan 2pm", "Meeting||2027-01-04 14:00 60m"),
    ("meeting mon 4 jan 2pm", "Meeting||2027-01-04 14:00 60m"),
    ("party at sam's tonight", "Party|sam's|2026-12-28 20:00 60m"),
    ("standup 11-1pm tomorrow", "Standup||2026-12-29 11:00 120m"),
    ("film 5pm for 1 hour 30", "Film||2026-12-28 17:00 90m"),
    ("review the day after tomorrow 9am", "Review||2026-12-30 09:00 60m"),
    ("call bank next week", "Call bank||2027-01-04 all day"),
    ("just some words", "nothing"),
    // Spelling slips are still fixed.
    ("gym tomorow 3pm", "Gym||2026-12-29 15:00 60m"),
    ("gym wendesday 3pm", "Gym||2026-12-30 15:00 60m"),
    // Ordinary words that look like days.
    ("SAT prep tomorrow 3pm", "SAT prep||2026-12-29 15:00 60m"),
    ("sun cream shopping tomorrow 5pm", "Sun cream shopping||2026-12-29 17:00 60m"),
    ("sundae with kids tomorrow 3pm", "Sundae with kids||2026-12-29 15:00 60m"),
    ("mourning service friday 2pm", "Mourning service||2027-01-01 14:00 60m"),
    ("SAT sutdying tommrow", "SAT sutdying||2026-12-29 all day"),
    ("SAT studying tommorow 3pm", "SAT studying||2026-12-29 15:00 60m"),
    ("sat studying tommrow 3pm", "Sat studying||2026-12-29 15:00 60m"),
    ("gym tommorrow 3pm", "Gym||2026-12-29 15:00 60m"),
    ("gym tomarow 3pm", "Gym||2026-12-29 15:00 60m"),
    ("gym tomrow 3pm", "Gym||2026-12-29 15:00 60m"),
    ("gym 2moro 3pm", "Gym||2026-12-29 15:00 60m"),
    ("lunch with Tomer friday 1pm", "Lunch with Tomer||2027-01-01 13:00 60m"),
    // The exam isn't Saturday, even before the day is typed.
    ("SAT studying", "nothing"),
    ("SAT sutdying 5pm", "SAT sutdying||2026-12-28 17:00 60m"),
    ("study for the SAT friday 5pm", "Study for the SAT||2027-01-01 17:00 60m"),
    ("SAT studying saturday 5pm", "SAT studying||2027-01-02 17:00 60m"),
    ("SAT studying sat 5pm", "SAT studying||2027-01-02 17:00 60m"),
    ("Sat study group 5pm", "Study group||2027-01-02 17:00 60m"),
    ("football SAT 3pm", "Football||2027-01-02 15:00 60m"),
    ("SAT prep tonight 8pm", "SAT prep||2026-12-28 20:00 60m"),
    ("SAT prep 5 jan 3pm", "SAT prep||2027-01-05 15:00 60m"),
    ("black friday shopping tomorrow 9am", "Black friday shopping||2026-12-29 09:00 60m"),
    ("lunch tuesday tomorrow 1pm", "Lunch||2026-12-29 13:00 60m"),
    ("sat 3pm football", "Football||2027-01-02 15:00 60m"),
    // Digits from other scripts, and numbers that used to crash.
    ("meet ٣/٤", "Meet||2027-03-04 all day"),
    ("gym ５pm", "Gym||2026-12-28 17:00 60m"),
    ("trip in 99999999999999999999 days", "nothing"),
    ("gym 5pm for 99999999999999999999 hours", "Gym for 99999999999999999999 hours||2026-12-28 17:00 60m"),
]
for (note, want) in cases { expect(show(note) == want, "\"\(note)\" gave \(show(note)), wanted \(want)") }

// Random notes: any crash stops the run, and every answer has to make sense.
struct Repeatable: RandomNumberGenerator {
    var state: UInt64 = 42
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
var random = Repeatable()
let pieces = ["in", "for", "at", "on", "the", "next", "from", "to", "-", "/", ":", ".", ",", "th", "am", "pm", "hours", "min", "days", "weeks", "h", "m", "a half", "half an", "and",
              "0", "1", "7", "12", "24", "31", "60", "99", "00", "2027", "2099", "9223372036854775807", "99999999999999999999", String(repeating: "9", count: 400), "1.5", "0.0001",
              "٣", "４", "𝟗", "½", "3️⃣", "e\u{301}", "👨‍👩‍👧", "monday", "sat", "tomorrow", "today", "feb", "september", "noon", "midnight", "tonight", "quarter to", "gym", "20", "29 feb", "\n"]
for _ in 0..<20000 {
    let note = (0..<Int.random(in: 1...8, using: &random)).map { _ in pieces.randomElement(using: &random)! + (Bool.random(using: &random) ? " " : "") }.joined()
    guard let draft = parser.parse(note) else { continue }
    expect(draft.end > draft.start, "\"\(note)\" ends before it starts")
    expect(!draft.title.isEmpty, "\"\(note)\" has no name")
}

print(failures == 0 ? "All \(checks) checks passed." : "\(failures) of \(checks) checks failed.")
exit(failures == 0 ? 0 : 1)
