import EventKit

/// The Mac's calendar event a recording belongs to. It only fills in the window that ends a recording: the app reads
/// it once, writes nothing to the calendar and logs nothing of it.
enum MeetingCalendar {
    /// The part of an `EKEvent` the choice needs; EventKit's own objects cannot be made in a test.
    struct Event: Sendable {
        var title: String
        var start: Date
        var end: Date
        var isAllDay = false
        var isCancelled = false
        /// The organizer and everyone invited. The same person may be in it twice.
        var people: [Person] = []
    }

    struct Person: Sendable {
        var name: String?
        var email: String?
        var isMe = false
        var hasDeclined = false
        /// A meeting room or other equipment.
        var isResource = false
    }

    /// The event that shares the most time with the recording. When several cover it equally, the shortest: a meeting
    /// rather than the day-long block around it.
    static func event(during recording: DateInterval, from events: [Event]) -> Event? {
        func overlap(_ event: Event) -> TimeInterval {
            min(event.end, recording.end).timeIntervalSince(max(event.start, recording.start))
        }
        func isBetter(_ a: Event, _ b: Event) -> Bool {
            if overlap(a) != overlap(b) { return overlap(a) > overlap(b) }
            return a.end.timeIntervalSince(a.start) < b.end.timeIntervalSince(b.start)
        }
        return events
            .filter { event in
                !event.isAllDay && !event.isCancelled && overlap(event) > 0
                    && !event.people.contains { $0.isMe && $0.hasDeclined }
            }
            .min(by: isBetter)
    }

    /// Each person once, without rooms and people who declined.
    static func attendees(of event: Event) -> [String] {
        let declined = Set(event.people.filter(\.hasDeclined).compactMap { $0.email?.lowercased() })
        var emails = Set<String>(), names = Set<String>()
        return event.people.compactMap { person in
            let email = person.email?.lowercased() ?? ""
            guard !person.isResource, !person.hasDeclined, !declined.contains(email),
                  // Google's rooms, and shared calendars that "organize" their own events.
                  !email.hasSuffix("calendar.google.com"),
                  let name = shownName(person), email.isEmpty || emails.insert(email).inserted,
                  names.insert(name).inserted else { return nil }
            return name
        }
    }

    /// An address is never shown whole: some calendars put it in the name too. A comma would split the name in two.
    private static func shownName(_ person: Person) -> String? {
        for text in [person.name, person.email] {
            let local = (text ?? "").prefix { $0 != "@" }
            let name = MeetingRecorder.attendees(String(local)).joined(separator: " ")
            if !name.isEmpty { return name }
        }
        return nil
    }
}

extension MeetingCalendar {
    static let usageKey = "NSCalendarsFullAccessUsageDescription"

    /// macOS asks once; after that it answers with what was chosen.
    static func requestAccess() async -> Bool {
        // Without the usage text in Info.plist (swift run, tests) there is nothing to ask with.
        guard Bundle.main.object(forInfoDictionaryKey: usageKey) != nil else { return false }
        return (try? await EKEventStore().requestFullAccessToEvents()) ?? false
    }

    /// Off the main actor: EventKit reads the calendars before it returns.
    static func events(during interval: DateInterval) async -> [Event] {
        let store = EKEventStore()
        let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
        return store.events(matching: predicate).map(Event.init)
    }
}

private extension MeetingCalendar.Event {
    init(_ event: EKEvent) {
        self.init(title: event.title ?? "", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
                  isCancelled: event.status == .canceled,
                  people: ([event.organizer].compactMap { $0 } + (event.attendees ?? [])).map(MeetingCalendar.Person.init))
    }
}

private extension MeetingCalendar.Person {
    init(_ participant: EKParticipant) {
        let url = participant.url
        self.init(name: participant.name,
                  email: url.scheme?.lowercased() == "mailto" ? url.absoluteString.dropFirst("mailto:".count).removingPercentEncoding : nil,
                  isMe: participant.isCurrentUser, hasDeclined: participant.participantStatus == .declined,
                  isResource: [.room, .resource].contains(participant.participantType))
    }
}
