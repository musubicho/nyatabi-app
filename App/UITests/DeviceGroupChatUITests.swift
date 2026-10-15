import XCTest

final class DeviceGroupChatUITests: DeviceGroupUITestCase {
    func testA0CreatesTheTrip() throws {
        let app = try launch(fresh: true, arguments: ["-debug-seed-live"])
        openTrip(app)
        app.buttons["More"].firstMatch.tap()
        app.buttons["Invite"].firstMatch.tap()
        XCTAssertTrue(app.descendants(matching: .any)["invite-link"].waitForExistence(timeout: 60), "the invite link was never created")
        keep(app, "a0-invite")
        Thread.sleep(forTimeInterval: 5)
    }

    func testB0JoinsTheTrip() throws {
        let app = try launch(fresh: true)
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "nyatabi://join?token=\(try XCTUnwrap(env["E2E_JOIN"]))")))
        if springboard.buttons["Open"].waitForExistence(timeout: 3) { springboard.buttons["Open"].tap() }
        XCTAssertTrue(app.staticTexts["Which one are you?"].firstMatch.waitForExistence(timeout: 60), "the join sheet never opened")
        app.buttons["neko"].firstMatch.tap()
        XCTAssertTrue(app.buttons["ledger-group-chat"].waitForExistence(timeout: 90), "the trip never opened after joining")
        keep(app, "b0-joined")
        Thread.sleep(forTimeInterval: 5)
    }

    func testA1GetsTheBannerAndReplies() throws {
        let app = try launch()
        let banner = text(app, "\(tag) hello")
        XCTAssertTrue(banner.waitForExistence(timeout: 300), "no banner for the other phone's message")
        keep(app, "a1-banner")
        banner.tap()
        XCTAssertTrue(app.collectionViews["group-chat-list"].waitForExistence(timeout: 10), "the banner did not open the chat")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "\(tag) hello")).firstMatch.waitForExistence(timeout: 10))
        menu(on: "\(tag) hello", in: app, choose: "👍")
        XCTAssertTrue(app.buttons["👍, 1"].waitForExistence(timeout: 15), "the reaction never landed")
        menu(on: "\(tag) hello", in: app, choose: "Reply")
        mention(app, "neko")
        type(app, "\(tag) reply")
        send(app)
        delivered(app, "\(tag) reply")
        keep(app, "a1-replied")
    }

    func testB1SaysHelloAndSeesTheReply() throws {
        let app = try launch()
        openChat(app)
        type(app, "\(tag) hello")
        send(app)
        delivered(app, "\(tag) hello")
        XCTAssertTrue(text(app, "\(tag) reply").waitForExistence(timeout: 240), "the reply never arrived")
        XCTAssertTrue(app.buttons["👍, 1"].waitForExistence(timeout: 10), "the reaction never arrived")
        keep(app, "b1-reply")
    }

    func testB2SendsTwoPhotos() throws {
        let app = try launch()
        openChat(app)
        app.buttons["Add Attachment"].tap()
        let photo = app.buttons.matching(NSPredicate(format: "label IN {'Photo', 'Photo Library'}")).firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 5), "no photo item in the attachment menu")
        photo.tap()
        for label in ["Allow", "允许"] where springboard.buttons[label].waitForExistence(timeout: 3) {
            springboard.buttons[label].tap()
        }
        let library = app.buttons["Photo Library"].firstMatch
        if library.waitForExistence(timeout: 10) { library.tap() }
        XCTAssertTrue(app.images.firstMatch.waitForExistence(timeout: 20), "the photo picker never opened")
        Thread.sleep(forTimeInterval: 2)
        keep(app, "b2-picker")
        let cells = app.images.allElementsBoundByIndex.filter { $0.frame.width > 80 && $0.isHittable }.prefix(2)
        XCTAssertEqual(cells.count, 2, "the photo library has fewer than two photos")
        cells.forEach { $0.tap() }
        let add = app.buttons.matching(NSPredicate(format: "label IN {'Add', 'Done'}")).firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        Thread.sleep(forTimeInterval: 2)
        send(app)
        XCTAssertTrue(app.staticTexts["Sending…"].waitForNonExistence(timeout: 120), "the photos never finished sending")
        XCTAssertFalse(text(app, "Couldn't send").exists || text(app, "too large").exists || text(app, "storage is full").exists, "the photos failed")
        keep(app, "b2-sent")
    }

    func testA2SeesThePhotosOnTheTripPage() throws {
        let app = try launch()
        openTrip(app)
        let row = app.buttons["ledger-group-chat"]
        for _ in 0..<6 where !row.exists { app.swipeUp() }
        let preview = expectation(for: NSPredicate(format: "label CONTAINS '2 photos'"), evaluatedWith: row)
        wait(for: [preview], timeout: 60)
        keep(app, "a2-row")
        row.tap()
        XCTAssertTrue(app.collectionViews["group-chat-list"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 8)
        keep(app, "a2-photos")
    }

    func testA2bOpensAPhotoInTheViewer() throws {
        let app = try launch()
        openChat(app)
        let photo = app.buttons["group-photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "no photo bubble in the chat")
        photo.tap()
        XCTAssertTrue(app.buttons["media-viewer-close"].waitForExistence(timeout: 10), "the viewer did not open")
        XCTAssertTrue(app.staticTexts["media-viewer-page"].label.hasSuffix("/ 2"), "the viewer does not page through both photos")
        XCTAssertTrue(app.buttons["media-viewer-more"].waitForExistence(timeout: 60), "the original never loaded")
        keep(app, "a2b-viewer")
        app.swipeLeft()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertEqual(app.staticTexts["media-viewer-page"].label, "2 / 2")
        XCTAssertTrue(app.buttons["media-viewer-more"].waitForExistence(timeout: 60), "the second original never loaded")
        keep(app, "a2b-second")
        app.buttons["media-viewer-close"].tap()
        XCTAssertTrue(app.collectionViews["group-chat-list"].waitForExistence(timeout: 10))
    }

    func testA3GetsAPushInTheBackground() throws {
        let app = try launch()
        XCUIDevice.shared.press(.home)
        let push = springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "\(tag) away")).firstMatch
        XCTAssertTrue(push.waitForExistence(timeout: 300), "no push notification arrived")
        keep(springboard, "a3-banner")
        Thread.sleep(forTimeInterval: 8)
        springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.005))
            .press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.7)))
        XCTAssertTrue(push.waitForExistence(timeout: 10), "the notification is not in Notification Center")
        keep(springboard, "a3-push")
        push.tap()
        if !app.wait(for: .runningForeground, timeout: 5) {
            Thread.sleep(forTimeInterval: 1)
            push.tap()
        }
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(app.collectionViews["group-chat-list"].waitForExistence(timeout: 15), "the push did not open the chat")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "\(tag) away")).firstMatch.waitForExistence(timeout: 15))
    }

    func testB3SendsWhileTheOtherPhoneIsAway() throws {
        let app = try launch()
        openChat(app)
        type(app, "\(tag) away")
        send(app)
        delivered(app, "\(tag) away")
    }

    func testB4SeesTheEditThenTheRecall() throws {
        let app = try launch()
        openChat(app)
        XCTAssertTrue(text(app, "\(tag) edited").waitForExistence(timeout: 300), "the edit never arrived")
        XCTAssertTrue(app.staticTexts["Edited"].firstMatch.exists)
        keep(app, "b4-edited")
        XCTAssertTrue(app.staticTexts["innei recalled a message"].firstMatch.waitForExistence(timeout: 240), "the recall never arrived")
        XCTAssertFalse(text(app, "\(tag) edited").exists)
        keep(app, "b4-recalled")
    }

    func testA4EditsThenRecalls() throws {
        let app = try launch()
        openChat(app)
        menu(on: "\(tag) reply", in: app, choose: "Edit")
        type(app, String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        type(app, "\(tag) edited")
        send(app)
        XCTAssertTrue(text(app, "\(tag) edited").waitForExistence(timeout: 15))
        XCTAssertTrue(app.staticTexts["Edited"].firstMatch.waitForExistence(timeout: 15), "the edit was not confirmed")
        Thread.sleep(forTimeInterval: 15)
        menu(on: "\(tag) edited", in: app, choose: "Recall")
        let alert = app.alerts["Recall this message?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Recall"].tap()
        XCTAssertTrue(app.staticTexts["You recalled a message"].firstMatch.waitForExistence(timeout: 15))
        Thread.sleep(forTimeInterval: 10)
    }

    func testA5MutesAndOnlyTheMentionDropsIn() throws {
        let app = try launch()
        openChat(app)
        app.buttons["Group Settings"].tap()
        let mute = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mute'")).firstMatch
        XCTAssertTrue(mute.waitForExistence(timeout: 10))
        mute.tap()
        app.buttons["For 1 Hour"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Until'")).firstMatch.waitForExistence(timeout: 15), "mute did not save")
        keep(app, "a5-muted")
        while !app.buttons["home-add"].exists, app.buttons["BackButton"].exists { app.buttons["BackButton"].tap() }
        XCTAssertTrue(app.buttons["home-add"].waitForExistence(timeout: 10))
        let quiet = text(app, "\(tag) quiet")
        let ping = text(app, "\(tag) ping")
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline, !ping.exists {
            XCTAssertFalse(quiet.exists, "a muted chat still dropped a banner")
            Thread.sleep(forTimeInterval: 0.3)
        }
        XCTAssertTrue(ping.exists, "the mention did not drop a banner in a muted chat")
        keep(app, "a5-mention")
        XCTAssertTrue(app.staticTexts["hero-chat-badge"].waitForExistence(timeout: 10) || app.otherElements["hero-chat-badge"].exists, "no unread badge on the hero card")
    }

    func testB5SendsQuietThenMentions() throws {
        let app = try launch()
        openChat(app)
        type(app, "\(tag) quiet")
        send(app)
        delivered(app, "\(tag) quiet")
        Thread.sleep(forTimeInterval: 20)
        mention(app, "innei")
        type(app, "\(tag) ping")
        send(app)
        delivered(app, "\(tag) ping")
    }
}
