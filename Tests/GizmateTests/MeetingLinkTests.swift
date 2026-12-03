@testable import Gizmate
import XCTest

/// calendar.events' `meeting`: the video-call link in an event.
final class MeetingLinkTests: XCTestCase {
    func testFindsTheCallInNotesOrPlace() {
        XCTAssertEqual(CalendarComponent.meetingLink(in: [nil, "Room 4", "Join: https://us02web.zoom.us/j/8123456789?pwd=abc\nThanks"]),
                       "https://us02web.zoom.us/j/8123456789?pwd=abc")
        XCTAssertEqual(CalendarComponent.meetingLink(in: ["https://meet.google.com/abc-defg-hij", nil, nil]), "https://meet.google.com/abc-defg-hij")
        XCTAssertEqual(CalendarComponent.meetingLink(in: [nil, nil, "<https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0>"]),
                       "https://teams.microsoft.com/l/meetup-join/19%3ameeting_x/0")
    }

    func testAnOrdinaryLinkIsNotACall() {
        XCTAssertNil(CalendarComponent.meetingLink(in: ["https://zoom.us/pricing", "https://example.com/agenda", nil]))
    }
}
