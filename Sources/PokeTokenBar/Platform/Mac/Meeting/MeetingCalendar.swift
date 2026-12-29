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

    /// The event whose time fits the recording best: the time they share out of the time they span together. Shared time
    /// alone would prefer the day-long block around a meeting as soon as the recording starts a minute early.
    static func event(during recording: DateInterval, from events: [Event]) -> Event? {
        func overlap(_ event: Event) -> TimeInterval {
            min(event.end, recording.end).timeIntervalSince(max(event.start, recording.start))
        }
        func fit(_ event: Event) -> Double {
            overlap(event) / max(event.end, recording.end).timeIntervalSince(min(event.start, recording.start))
        }
        return events
            .filter { event in
                !event.isAllDay && !event.isCancelled && overlap(event) > 0
                    && !event.people.contains { $0.isMe && $0.hasDeclined }
            }
            .max { fit($0) < fit($1) }
    }

    /// Each person once, without rooms and people who declined. The address tells people apart; the name only does where
    /// one of the two has no address, so two people of the same name are both listed.
    static func attendees(of event: Event) -> [String] {
        let declined = Set(event.people.filter(\.hasDeclined).compactMap { $0.email?.lowercased() })
        var listed: [(name: String, email: String)] = []
        for person in event.people {
            let email = person.email?.lowercased() ?? ""
            guard !person.isResource, !person.hasDeclined, !declined.contains(email),
                  // Google's rooms, and shared calendars that "organize" their own events.
                  !email.hasSuffix("calendar.google.com"),
                  let name = shownName(person) else { continue }
            let same = listed.firstIndex {
                $0.email.isEmpty || email.isEmpty ? $0.name == name : $0.email == email
            }
            guard let same else {
                listed.append((name, email))
                continue
            }
            if listed[same].email.isEmpty { listed[same].email = email }
        }
        return listed.map(\.name)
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

    /// EventKit reads the calendars before it returns and cannot be stopped, so it gets a thread that may be stuck.
    static func events(during interval: DateInterval) async -> [Event] {
        await withCheckedContinuation { answer in
            DispatchQueue.global(qos: .userInitiated).async {
                let store = EKEventStore()
                let predicate = store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil)
                answer.resume(returning: store.events(matching: predicate).map(Event.init))
            }
        }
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
