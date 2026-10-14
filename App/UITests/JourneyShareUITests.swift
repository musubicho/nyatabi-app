import Network
import Synchronization
import XCTest

final class JourneyShareUITests: XCTestCase {
    private let token = String(repeating: "a", count: 43)

    @MainActor
    func testCompactSharingSheet() {
        let app = XCUIApplication()
        app.launchArguments = ["-debug-seed", "-debug-open", "open-journey-share", "-debug-hold-sync",
                               "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launch()
        let share = app.buttons["create-journey-share"]
        XCTAssertTrue(share.waitForExistence(timeout: 15))
        XCTAssertTrue(share.isHittable)
        XCTAssertFalse(app.buttons["停止所有行程分享"].exists)
        keep(app, "compact-sharing-sheet")
        app.buttons["journey-sharing-settings"].tap()
        XCTAssertTrue(app.buttons["停止所有行程分享"].waitForExistence(timeout: 5))
        app.buttons["停止所有行程分享"].tap()
        XCTAssertTrue(app.alerts.firstMatch.waitForExistence(timeout: 5))
        app.alerts.buttons["取消"].tap()
        let preview = app.buttons["preview-journey-share"]
        let originalPosition = preview.frame.minY
        for x in [0.9, 0.5] {
            preview.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
            XCTAssertTrue(app.buttons["shared-journey-tab-overview"].waitForExistence(timeout: 5))
            keep(app, "opened-sharing-preview")
            app.buttons["close-journey-preview"].tap()
            XCTAssertTrue(preview.waitForExistence(timeout: 5))
            XCTAssertTrue(share.isHittable)
            XCTAssertEqual(preview.frame.minY, originalPosition, accuracy: 2)
        }
    }

    @MainActor
    func testClipBrowsesWithoutJoiningAndClearsRevokedContent() throws {
        let relay = try JourneyShareRelay()
        defer { relay.stop() }
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho.Clip")
        app.launchArguments = ["-relayBaseURL", "http://127.0.0.1:39381", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launchEnvironment["_XCAppClipURL"] = "https://appclip.apple.com/id?p=dev.innei.musubicho.Clip&journey=\(token)"
        app.launch()
        XCTAssertTrue(app.navigationBars["Kansai · 7 Days"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Temple walk"].exists)
        XCTAssertFalse(app.buttons["Add Expense"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["shared-journey-day-2026-10-01"].exists)
        app.buttons["shared-journey-tab-2026-10-01"].tap()
        app.collectionViews["shared-journey-page-2026-10-01"].staticTexts["Temple walk"].tap()
        XCTAssertTrue(app.buttons["Open in Maps"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "shared-day-route"
        shot.lifetime = .keepAlways
        add(shot)
        relay.state.withLock { $0 = true }
        app.terminate()
        app.launch()
        XCTAssertTrue(app.staticTexts["This share is unavailable"].waitForExistence(timeout: 15))
        XCTAssertFalse(app.staticTexts["Temple walk"].exists)
        XCTAssertTrue(app.buttons["Retry"].exists)
        keep(app, "share-unavailable")
    }

    @MainActor
    func testMultiDayOverviewAndDateSwitching() throws {
        let relay = try JourneyShareRelay()
        defer { relay.stop() }
        let app = XCUIApplication(bundleIdentifier: "dev.innei.musubicho.Clip")
        app.launchArguments = ["-relayBaseURL", "http://127.0.0.1:39381", "-AppleLanguages", "(zh-Hans)", "-AppleLocale", "zh_CN"]
        app.launchEnvironment["_XCAppClipURL"] = "https://api.nyatabi.app/s/\(token)"
        app.launch()
        XCTAssertTrue(app.navigationBars["Kansai · 7 Days"].waitForExistence(timeout: 15))
        keep(app, "multi-day-overview")
        let overview = app.collectionViews["shared-journey-page-overview"]
        let mapTop = overview.cells["shared-journey-map-card"].frame.minY
        overview.swipeUp()
        let scrolledMap = overview.cells["shared-journey-map-card"]
        XCTAssertTrue(!scrolledMap.exists || scrolledMap.frame.minY < mapTop - 100,
                      "map must scroll with the itinerary")
        keep(app, "multi-day-scrolled-header")
        XCTAssertTrue(app.buttons["shared-journey-tab-2026-10-02"].isHittable)
        overview.swipeDown()
        app.buttons["shared-journey-tab-2026-10-02"].tap()
        XCTAssertTrue(app.staticTexts["Bamboo grove"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Temple walk"].exists)
        keep(app, "multi-day-second-day")
        let second = app.collectionViews["shared-journey-page-2026-10-02"]
        second.swipeUp()
        let hotel = second.staticTexts["Kyoto riverside hotel"].firstMatch
        XCTAssertTrue(hotel.waitForExistence(timeout: 5))
        let offset = hotel.frame.minY
        second.swipeLeft()
        XCTAssertTrue(app.buttons["shared-journey-tab-2026-10-03"].isSelected)
        XCTAssertTrue(app.staticTexts["Kyoto riverside hotel"].waitForExistence(timeout: 5))
        keep(app, "multi-day-checkout")
        app.collectionViews["shared-journey-page-2026-10-03"].swipeRight()
        XCTAssertTrue(app.buttons["shared-journey-tab-2026-10-02"].isSelected)
        XCTAssertEqual(hotel.frame.minY, offset, accuracy: 12, "each page should retain its scroll position")
        let tabs = app.scrollViews["shared-journey-dates"]
        tabs.swipeLeft()
        tabs.swipeLeft()
        app.buttons["shared-journey-tab-2026-10-07"].tap()
        XCTAssertTrue(app.collectionViews["shared-journey-page-2026-10-07"].staticTexts["Last morning coffee"].waitForExistence(timeout: 5))
        keep(app, "week-seventh-day")
        app.collectionViews["shared-journey-page-2026-10-07"].swipeRight()
        XCTAssertTrue(app.buttons["shared-journey-tab-2026-10-06"].isSelected)
        tabs.swipeRight()
        tabs.swipeRight()
        app.buttons["shared-journey-tab-overview"].tap()
        overview.cells["shared-journey-map-card"].tap()
        XCTAssertTrue(app.navigationBars["路线地图"].waitForExistence(timeout: 5))
    }

    @MainActor
    private func keep(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    @MainActor
    func testInstalledAppOpensTheSameReadOnlyLink() throws {
        let relay = try JourneyShareRelay()
        defer { relay.stop() }
        let app = XCUIApplication()
        app.launchArguments = ["-relayBaseURL", "http://127.0.0.1:39381", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        app.open(try XCTUnwrap(URL(string: "https://appclip.apple.com/id?p=dev.innei.musubicho.Clip&journey=\(token)")))
        XCTAssertTrue(app.navigationBars["Kansai · 7 Days"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.staticTexts["Temple walk"].exists)
    }
}

private final class JourneyShareRelay: @unchecked Sendable {
    let state = Mutex(false)
    private let listener: NWListener
    private static let body = """
    {
      "name": "Kansai · 7 Days",
      "timeZone": "Asia/Tokyo",
      "startsOn": "2026-10-01",
      "endsOn": "2026-10-07",
      "plans": [
        {
          "id": "1",
          "kind": "sight",
          "title": "Temple walk",
          "placeId": "4",
          "startDate": "2026-10-01",
          "startTime": "10:00"
        },
        {
          "id": "2",
          "kind": "meal",
          "title": "Lunch by the river",
          "placeId": "5",
          "startDate": "2026-10-01",
          "startTime": "12:00"
        },
        {
          "id": "3",
          "kind": "lodging",
          "title": "Kyoto riverside hotel",
          "placeId": "6",
          "startDate": "2026-10-01",
          "startTime": "15:00",
          "endDate": "2026-10-03",
          "endTime": "09:00"
        },
        {
          "id": "10",
          "kind": "sight",
          "title": "Bamboo grove",
          "placeId": "7",
          "startDate": "2026-10-02",
          "startTime": "09:30"
        },
        {
          "id": "11",
          "kind": "meal",
          "title": "Arashiyama lunch",
          "placeId": "8",
          "startDate": "2026-10-02",
          "startTime": "12:00"
        },
        {
          "id": "12",
          "kind": "sight",
          "title": "Golden Pavilion",
          "placeId": "9",
          "startDate": "2026-10-02",
          "startTime": "15:00"
        },
        {
          "id": "13",
          "kind": "sight",
          "title": "Fushimi Inari gates",
          "placeId": "14",
          "startDate": "2026-10-03",
          "startTime": "10:00"
        },
        {
          "id": "15",
          "kind": "meal",
          "title": "Nishiki Market",
          "placeId": "16",
          "startDate": "2026-10-03",
          "startTime": "13:00"
        },
        {
          "id": "17",
          "kind": "train",
          "title": "Train to Osaka",
          "placeId": "18",
          "endPlaceId": "19",
          "startDate": "2026-10-03",
          "startTime": "16:00",
          "endDate": "2026-10-03",
          "endTime": "16:30"
        },
        {
          "id": "30",
          "kind": "sight",
          "title": "Osaka Castle gardens",
          "placeId": "20",
          "startDate": "2026-10-04",
          "startTime": "09:30"
        },
        {
          "id": "31",
          "kind": "meal",
          "title": "Dotonbori dinner",
          "placeId": "21",
          "startDate": "2026-10-04",
          "startTime": "18:00"
        },
        {
          "id": "32",
          "kind": "lodging",
          "title": "Osaka hotel",
          "placeId": "22",
          "startDate": "2026-10-03",
          "startTime": "18:00",
          "endDate": "2026-10-07",
          "endTime": "09:00"
        },
        {
          "id": "33",
          "kind": "sight",
          "title": "Nara deer walk",
          "placeId": "23",
          "startDate": "2026-10-05",
          "startTime": "10:00"
        },
        {
          "id": "34",
          "kind": "meal",
          "title": "Naramachi lunch",
          "placeId": "24",
          "startDate": "2026-10-05",
          "startTime": "12:30"
        },
        {
          "id": "35",
          "kind": "sight",
          "title": "Kobe harbor stroll",
          "placeId": "25",
          "startDate": "2026-10-06",
          "startTime": "10:00"
        },
        {
          "id": "36",
          "kind": "sight",
          "title": "Kitano neighborhood",
          "placeId": "26",
          "startDate": "2026-10-06",
          "startTime": "14:00"
        },
        {
          "id": "37",
          "kind": "meal",
          "title": "Last morning coffee",
          "placeId": "27",
          "startDate": "2026-10-07",
          "startTime": "09:30"
        },
        {
          "id": "38",
          "kind": "train",
          "title": "Return to Kyoto",
          "placeId": "19",
          "startDate": "2026-10-07",
          "startTime": "13:00",
          "endPlaceId": "18",
          "endDate": "2026-10-07",
          "endTime": "13:30"
        }
      ],
      "places": [
        {
          "id": "4",
          "name": "Kiyomizu-dera",
          "address": "Higashiyama, Kyoto",
          "latitude": 34.9948,
          "longitude": 135.785
        },
        {
          "id": "5",
          "name": "Kamo River",
          "latitude": 35.003,
          "longitude": 135.771
        },
        {
          "id": "6",
          "name": "Kyoto riverside hotel",
          "latitude": 35.009,
          "longitude": 135.771
        },
        {
          "id": "7",
          "name": "Arashiyama Bamboo Grove",
          "latitude": 35.017,
          "longitude": 135.671
        },
        {
          "id": "8",
          "name": "Togetsukyo Bridge",
          "latitude": 35.012,
          "longitude": 135.678
        },
        {
          "id": "9",
          "name": "Kinkaku-ji",
          "latitude": 35.039,
          "longitude": 135.729
        },
        {
          "id": "14",
          "name": "Fushimi Inari Taisha",
          "latitude": 34.967,
          "longitude": 135.773
        },
        {
          "id": "16",
          "name": "Nishiki Market",
          "latitude": 35.005,
          "longitude": 135.765
        },
        {
          "id": "18",
          "name": "Kyoto Station",
          "latitude": 34.985,
          "longitude": 135.758
        },
        {
          "id": "19",
          "name": "Osaka Station",
          "latitude": 34.702,
          "longitude": 135.495
        },
        {
          "id": "20",
          "name": "Osaka Castle",
          "latitude": 34.687,
          "longitude": 135.526
        },
        {
          "id": "21",
          "name": "Dotonbori",
          "latitude": 34.669,
          "longitude": 135.501
        },
        {
          "id": "22",
          "name": "Osaka hotel",
          "latitude": 34.7,
          "longitude": 135.496
        },
        {
          "id": "23",
          "name": "Nara Park",
          "latitude": 34.685,
          "longitude": 135.843
        },
        {
          "id": "24",
          "name": "Naramachi",
          "latitude": 34.677,
          "longitude": 135.83
        },
        {
          "id": "25",
          "name": "Kobe Harbor",
          "latitude": 34.68,
          "longitude": 135.186
        },
        {
          "id": "26",
          "name": "Kitano",
          "latitude": 34.702,
          "longitude": 135.189
        },
        {
          "id": "27",
          "name": "Umeda cafe",
          "latitude": 34.704,
          "longitude": 135.498
        }
      ]
    }
    """

    init() throws {
        listener = try NWListener(using: .tcp, on: 39381)
        listener.newConnectionHandler = { [weak self] connection in
            connection.start(queue: .main)
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, _, _ in
                let request = String(decoding: data ?? Data(), as: UTF8.self)
                let valid = request.hasPrefix("GET /s/") && self?.state.withLock({ $0 }) == false
                let body = valid ? Self.body : "{}"
                let status = valid ? "200 OK" : "404 Not Found"
                let response = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
                connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        listener.start(queue: .main)
    }

    func stop() { listener.cancel() }
}
