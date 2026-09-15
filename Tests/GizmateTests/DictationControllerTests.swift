import Foundation
import XCTest
@testable import Gizmate

final class DictationControllerTests: XCTestCase {
    @MainActor func testAlreadyCancelledTaskNeverRequestsPermission() async {
        var requests = 0
        let controller = DictationController(requestAuthorization: { requests += 1; return true },
                                             recordingStarter: { _, _, _ in XCTFail("must not start"); return {} })
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await controller.dictate(apiKey: "test")
        }
        let result = await task.value
        XCTAssertNil(result)
        XCTAssertEqual(requests, 0)
        XCTAssertFalse(controller.isRunning)
    }

    @MainActor func testCancellationAtPermissionReturnPreventsStartBeforeActorCleanup() async {
        var task: Task<String?, Never>?
        var starts = 0
        let controller = DictationController(requestAuthorization: {
            // Cancellation cleanup is enqueued on the main actor, but this
            // permission callback returns before that cleanup can execute.
            task?.cancel()
            return true
        }, recordingStarter: { _, _, _ in starts += 1; return {} })
        task = Task { await controller.dictate(apiKey: "test") }
        let result = await task?.value
        XCTAssertNil(result ?? nil)
        XCTAssertEqual(starts, 0)
        XCTAssertFalse(controller.isRunning)
    }

    @MainActor func testTaskCancellationWhilePermissionPendingCompletesAndCannotStartLater() async throws {
        let requested = expectation(description: "permission requested")
        let oldReturned = expectation(description: "old permission returned")
        let nextStarted = expectation(description: "next recording started")
        var permission: CheckedContinuation<Bool, Never>?
        var requests = 0
        var starts = 0
        var denied = 0
        let controller = DictationController(requestAuthorization: {
            requests += 1
            if requests == 1 {
                let result = await withCheckedContinuation { permission = $0; requested.fulfill() }
                oldReturned.fulfill()
                return result
            }
            return true
        }, recordingStarter: { _, _, _ in
            starts += 1
            nextStarted.fulfill()
            return {}
        })
        controller.onMicrophonePermissionDenied = { denied += 1 }
        let cancelled = expectation(description: "cancelled dictate completes without permission answer")
        let first = Task {
            let result = await controller.dictate(apiKey: "test")
            cancelled.fulfill()
            return result
        }
        await fulfillment(of: [requested], timeout: 2)
        first.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        let firstResult = await first.value
        XCTAssertNil(firstResult)
        XCTAssertFalse(controller.isRunning)
        XCTAssertEqual(starts, 0)

        let next = Task { await controller.dictate(apiKey: "test") }
        await fulfillment(of: [nextStarted], timeout: 2)
        permission?.resume(returning: true)
        await fulfillment(of: [oldReturned], timeout: 2)
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(denied, 0)
        XCTAssertTrue(controller.isRunning)
        controller.stop()
        let nextResult = await next.value
        XCTAssertNil(nextResult)
    }

    @MainActor func testStopDuringPermissionWaitCompletesAndIgnoresLateDenial() async {
        let requested = expectation(description: "permission requested")
        let returned = expectation(description: "permission returned")
        var permission: CheckedContinuation<Bool, Never>?
        var starts = 0
        var denied = 0
        let controller = DictationController(requestAuthorization: {
            let result = await withCheckedContinuation { permission = $0; requested.fulfill() }
            returned.fulfill()
            return result
        }, recordingStarter: { _, _, _ in starts += 1; return {} })
        controller.onMicrophonePermissionDenied = { denied += 1 }
        let task = Task { await controller.dictate(apiKey: "test") }
        await fulfillment(of: [requested], timeout: 2)
        controller.stop()
        controller.stop()
        let result = await task.value
        XCTAssertNil(result)
        permission?.resume(returning: false)
        await fulfillment(of: [returned], timeout: 2)
        XCTAssertEqual(starts, 0)
        XCTAssertEqual(denied, 0)
        XCTAssertFalse(controller.isRunning)
    }

    @MainActor func testCancelledRecordingDiscardsTextAndOldCallbacksCannotStopNewRecording() async {
        let started = expectation(description: "first recording")
        let nextStarted = expectation(description: "next recording")
        var phrases: [@MainActor (String) -> Void] = []
        var failures: [@MainActor () -> Void] = []
        var cleanups = 0
        let controller = DictationController(requestAuthorization: { true }, recordingStarter: { _, phrase, failure in
            phrases.append(phrase)
            failures.append(failure)
            if phrases.count == 1 { started.fulfill() } else { nextStarted.fulfill() }
            return { cleanups += 1 }
        })
        let first = Task { await controller.dictate(apiKey: "test") }
        await fulfillment(of: [started], timeout: 2)
        phrases[0]("discarded")
        first.cancel()
        let firstResult = await first.value
        XCTAssertNil(firstResult)
        XCTAssertEqual(cleanups, 1)
        let next = Task { await controller.dictate(apiKey: "test") }
        await fulfillment(of: [nextStarted], timeout: 2)
        phrases[0]("stale phrase")
        failures[0]()
        XCTAssertTrue(controller.isRunning)
        phrases[1]("new phrase")
        controller.stop()
        let nextResult = await next.value
        XCTAssertEqual(nextResult, "new phrase")
        XCTAssertEqual(cleanups, 2)
        failures[1]()
        controller.cancel()
        XCTAssertEqual(cleanups, 2)
    }

    @MainActor func testSynchronousStartFailureCleansUpExactlyOnce() async {
        var cleanups = 0
        let controller = DictationController(requestAuthorization: { true }, recordingStarter: { _, _, failure in
            failure()
            return { cleanups += 1 }
        })
        let result = await controller.dictate(apiKey: "test")
        XCTAssertNil(result)
        XCTAssertEqual(cleanups, 1)
        XCTAssertFalse(controller.isRunning)
        controller.stop()
        XCTAssertEqual(cleanups, 1)
    }
}
