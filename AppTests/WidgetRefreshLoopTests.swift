import Foundation
import KhanaKit
import XCTest
@testable import KhanaKyaBanau

/// Answers every week GET with an empty plan for that week, and counts them.
///
/// URLProtocol runs off the main thread, hence the lock.
final class WeekCountingURLProtocol: URLProtocol {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var _weekRequests = 0

    static var weekRequests: Int { lock.withLock { _weekRequests } }
    static func reset() { lock.withLock { _weekRequests = 0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        let isWeek = request.httpMethod == "GET" && url.path.hasPrefix("/api/meals/")
        if isWeek { Self.lock.withLock { Self._weekRequests += 1 } }

        let body = isWeek
            ? Data(#"{"weekStartDate":"\#(url.lastPathComponent)","meals":{}}"#.utf8)
            : Data("{}".utf8)
        let response = HTTPURLResponse(
            url: url, statusCode: isWeek ? 200 : 404, httpVersion: nil, headerFields: nil
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// The widget writer reads weeks through the same repository whose change hook
/// asks it to rebuild. On 2 December 2026 that loop ran for three hours in one
/// app session — about three week GETs a second, 640k Firestore reads — and it
/// had shipped in every build since the widget did. These pin it shut.
@MainActor
final class WidgetRefreshLoopTests: XCTestCase {

    private var container: WidgetContainer!

    override func setUp() async throws {
        WeekCountingURLProtocol.reset()
        container = WidgetContainer(
            root: FileManager.default.temporaryDirectory
                .appendingPathComponent("widget-loop-\(UUID().uuidString)", isDirectory: true)
        )
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: container.root)
    }

    private func makeAPI() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [WeekCountingURLProtocol.self]
        return APIClient(session: URLSession(configuration: config), tokenProvider: { "stub-token" })
    }

    /// Waits until `condition` holds, or fails after `timeout`.
    private func waitUntil(
        timeout: Duration = .seconds(5), _ condition: () -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            guard ContinuousClock.now < deadline else {
                return XCTFail("Timed out waiting")
            }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    /// The case that ran away: every thumbnail already cached (here, none to
    /// fetch), so the rebuild finishes before the hook its own reads fired gets
    /// to run — and the re-entrancy guard has already been lowered by then.
    func testOneWeekLoadRebuildsTheWidgetOnceNotForever() async throws {
        let api = makeAPI()
        let settings = SettingsRepository(
            api: api, defaults: UserDefaults(suiteName: "widget-loop-\(UUID().uuidString)")!
        )
        let meals = MealRepository(api: api)
        var rebuilds = 0
        let writer = WidgetSnapshotWriter.following(
            meals,
            settings: settings,
            container: container,
            isAuthenticated: { true },
            reloadTimelines: { rebuilds += 1 }
        )
        let thisWeek = try XCTUnwrap(WidgetWindow.weeks(from: .today()).first.map(WeekDates.format))

        _ = try await meals.week(thisWeek)
        try await waitUntil { rebuilds >= 1 }
        // Long enough for the loop to have gone round dozens of times.
        try await Task.sleep(for: .milliseconds(500))

        XCTAssertEqual(rebuilds, 1, "One week load is one widget rebuild")
        XCTAssertEqual(
            WeekCountingURLProtocol.weekRequests, 3,
            "The load itself, then this week and next for the widget — nothing more"
        )
        withExtendedLifetime(writer) {}
    }
}
