import XCTest
@testable import PokeTokenBar

/// Which event a recording belongs to and who is listed, with made-up events; no test opens the real calendar.
final class MeetingCalendarTests: XCTestCase {
    private typealias Event = MeetingCalendar.Event
    private typealias Person = MeetingCalendar.Person

    /// 10:00 to 10:50.
    private let recording = DateInterval(start: Date(timeIntervalSince1970: 1_800_000_000), duration: 50 * 60)

    /// Minutes from the start of the recording.
    private func event(_ title: String, _ from: Double, _ to: Double) -> Event {
        Event(title: title, start: recording.start + from * 60, end: recording.start + to * 60)
    }

    private func chosen(_ events: Event...) -> String? { MeetingCalendar.event(during: recording, from: events)?.title }

    func testTheEventThatFitsTheRecordingBestIsChosen() {
        XCTAssertEqual(chosen(event("before", -60, 10), event("this", 10, 60), event("after", 45, 100)), "this")
        XCTAssertNil(chosen(event("over", -60, 0), event("later", 50, 80)), "touching is not sharing time")
        XCTAssertNil(chosen())
    }

    func testAMeetingWinsOverTheLongBlockAroundIt() {
        XCTAssertEqual(chosen(event("focus", -60, 480), event("meeting", 0, 60)), "meeting")
        XCTAssertEqual(chosen(event("meeting", 0, 60), event("focus", -60, 480)), "meeting")
    }

    /// The recording is minute 0 to 50; the meeting starts later or ends earlier than it.
    func testAMeetingWinsWhenTheRecordingStartsEarlyOrEndsLate() {
        for (name, from, to) in [("a minute early", 1.0, 61.0), ("a minute late", -11, 49), ("five minutes both", 5, 45)] {
            XCTAssertEqual(chosen(event("focus", -120, 420), event("meeting", from, to)), "meeting", name)
            XCTAssertEqual(chosen(event("meeting", from, to), event("focus", -120, 420)), "meeting", name)
        }
    }

    func testAllDayCancelledAndDeclinedEventsAreLeftOut() {
        var allDay = event("all day", -600, 840), cancelled = event("cancelled", 0, 60), declined = event("declined", 0, 60)
        allDay.isAllDay = true
        cancelled.isCancelled = true
        declined.people = [Person(name: "나", isMe: true, hasDeclined: true)]
        XCTAssertNil(chosen(allDay, cancelled, declined))
        XCTAssertEqual(chosen(allDay, cancelled, declined, event("short", 40, 60)), "short")

        var othersDeclined = event("others", 0, 60)
        othersDeclined.people = [Person(name: "소담", hasDeclined: true), Person(name: "나", isMe: true)]
        XCTAssertEqual(chosen(othersDeclined), "others")
    }

    private func names(_ people: Person...) -> [String] {
        var event = event("e", 0, 60)
        event.people = people
        return MeetingCalendar.attendees(of: event)
    }

    func testRoomsAndPeopleWhoDeclinedAreNotListed() {
        XCTAssertEqual(names(Person(name: "소담", email: "sodam@x.test"),
                             Person(name: "3층 회의실", email: "room@x.test", isResource: true),
                             Person(name: "큰 회의실", email: "c_1@resource.calendar.google.com"),
                             Person(name: "팀 캘린더", email: "c_2@group.calendar.google.com"),
                             Person(name: "미르", email: "mir@x.test", hasDeclined: true),
                             Person(name: "나", email: "me@x.test", isMe: true)), ["소담", "나"])
    }

    func testTheSamePersonIsListedOnce() {
        XCTAssertEqual(names(Person(name: "소담", email: "Sodam@x.test"), Person(email: "sodam@x.test"),
                             Person(name: "미르"), Person(name: "미르")), ["소담", "미르"])
        XCTAssertEqual(names(Person(name: "소담", email: "sodam@x.test"),
                             Person(name: "소담", email: "sodam@x.test", hasDeclined: true)), [], "an organizer who declined")
    }

    func testTwoPeopleOfTheSameNameAreBothListed() {
        XCTAssertEqual(names(Person(name: "소담", email: "sodam1@x.test"), Person(name: "소담", email: "sodam2@x.test"),
                             Person(name: "미르", email: "mir@x.test")), ["소담", "소담", "미르"])
        XCTAssertEqual(names(Person(email: "gaon@x.test"), Person(email: "gaon@y.test")), ["gaon", "gaon"])
        // Without an address the name decides, wherever that person stands.
        XCTAssertEqual(names(Person(name: "소담"), Person(name: "소담", email: "sodam1@x.test"),
                             Person(name: "소담", email: "sodam2@x.test"), Person(name: "소담")), ["소담", "소담"])
    }

    func testAnAddressIsNeverShownWhole() {
        XCTAssertEqual(names(Person(email: "haneul.kim@x.test"), Person(name: "mir@x.test", email: "mir@x.test"),
                             Person(name: " ", email: "gaon@x.test"), Person(name: "Lee, Narae", email: "n@x.test"),
                             Person(name: nil, email: nil)), ["haneul.kim", "mir", "gaon", "Lee Narae"])
    }

    /// Without this text in Info.plist the app never asks, and the fields would stay blank without a word.
    func testTheAppBundleSaysWhyItReadsTheCalendar() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let script = try String(contentsOf: root.appendingPathComponent("scripts/build-app.sh"), encoding: .utf8)
        XCTAssertTrue(script.contains("<key>\(MeetingCalendar.usageKey)</key><string>"))
    }
}
