import Combine
import Foundation
import FoundationModels

/// Turns a typed note into an event to check. Saves only when Add is clicked.
@MainActor
final class EventComposer: ObservableObject {
    @Published var text = "" { didSet { if text != oldValue { changed() } } }
    @Published private(set) var draft: EventDraft?
    @Published private(set) var added: EventDraft?
    @Published private(set) var problem: String?

    private let feed: CalendarFeed
    private let names: (String) async -> (title: String, location: String)?
    private var tidying: Task<Void, Never>?
    private var undoAction: (() throws -> Void)?

    init(feed: CalendarFeed, names: @escaping (String) async -> (title: String, location: String)? = EventNamer.tidy) {
        self.feed = feed
        self.names = names
    }

    var isWriting: Bool { !text.isEmpty }

    private func changed() {
        tidying?.cancel()
        problem = nil
        if !text.isEmpty { added = nil; undoAction = nil }
        let old = draft
        draft = EventParser().parse(String(text.prefix(300)))
        guard let draft, !draft.words.isEmpty else { return }
        // Same words as before: keep the tidied name instead of flickering back.
        if let old, old.words == draft.words {
            self.draft?.title = old.title
            self.draft?.location = old.location
        }
        tidying = Task { [weak self, names] in
            try? await Task.sleep(for: .seconds(0.5))
            guard !Task.isCancelled, let better = await names(draft.words), !Task.isCancelled,
                  let self, self.draft?.words == draft.words else { return }
            self.draft?.title = better.title
            self.draft?.location = better.location
        }
    }

    func add() {
        guard let draft else { return }
        tidying?.cancel()
        do {
            let undo = try feed.add(draft)
            text = ""
            added = draft
            undoAction = undo
            // Undo stays on offer for a little while, even if the island closes.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                if self?.added == draft { self?.dismiss() }
            }
        } catch {
            problem = "Couldn't add it: \(error.localizedDescription)"
        }
    }

    /// Removes only the event that was just added.
    func undo() {
        do { try undoAction?(); added = nil; undoAction = nil } catch { problem = "Couldn't undo: \(error.localizedDescription)" }
    }

    func clear() { text = ""; problem = nil }
    func dismiss() { added = nil; undoAction = nil; problem = nil }
}

/// Tidies an event's name with Apple's on-device model. Nothing leaves the Mac, and if the
/// model is off or unsure, the words are used just as they were typed.
enum EventNamer {
    static func tidy(_ words: String) async -> (title: String, location: String)? {
        guard case .available = SystemLanguageModel.default.availability, let schema else { return nil }
        let session = LanguageModelSession(instructions: """
            The user typed a calendar event. Give its short name with spelling and capitals fixed, and its place if one is mentioned. \
            Use only the user's own words. Never invent a place: leave it empty when there isn't one.
            """)
        // Newer SDKs call this "samplingMode", but only "sampling" builds with all of them.
        guard let answer = try? await session.respond(to: words, schema: schema, options: GenerationOptions(sampling: .greedy)).content,
              let title = try? answer.value(String.self, forProperty: "title"),
              let location = try? answer.value(String.self, forProperty: "location") else { return nil }
        return check(title: title, location: location, words: words)
    }

    /// Models sometimes make things up, so anything the user didn't type is rejected.
    static func check(title: String, location: String, words: String) -> (title: String, location: String)? {
        let typed = parts(words), title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        var place = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let small: Set<String> = ["with", "at", "in", "the", "a", "an", "and", "to", "for", "of", "on"]
        func isTyped(_ word: String) -> Bool { small.contains(word) || typed.contains { $0 == word || (word.count >= 4 && EventParser.isOneSlip($0, word)) } }
        guard !title.isEmpty, title.count <= words.count + 12, parts(title).allSatisfy(isTyped) else { return nil }
        if !parts(place).allSatisfy(typed.contains) || place.lowercased() == title.lowercased() { place = "" }
        // Every meaningful word has to end up somewhere.
        let kept = parts(title) + parts(place)
        guard typed.allSatisfy({ word in word.count < 3 || small.contains(word) || kept.contains { $0 == word || EventParser.isOneSlip(word, $0) } }) else { return nil }
        return (title.prefix(1).uppercased() + title.dropFirst(), place)
    }

    private static func parts(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    private static let schema: GenerationSchema? = {
        let text = DynamicGenerationSchema(type: String.self)
        return try? GenerationSchema(root: DynamicGenerationSchema(name: "Event", properties: [
            .init(name: "title", description: "Short event name, without the place", schema: text),
            .init(name: "location", description: "The place, or an empty string", schema: text),
        ]), dependencies: [])
    }()
}
