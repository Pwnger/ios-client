import XCTest

private struct Lost: Error { let what: String }

/// Walks through the whole app as a person does. The friend on the other side lives in the process of the test; the two meet on the
/// network of the tests. TEST_RUNNER_TONGUE names the language, and every picture carries its name.
@MainActor
final class Screens: XCTestCase {
    private let password = "correct horse battery"
    private let app = XCUIApplication()
    private var friend: Session!
    private let tongue = ProcessInfo.processInfo.environment["TONGUE"] ?? "en"
    private let folder = URL(filePath: "/tmp/pwnger-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)

    /// The texts of the program, from its source: what is on the screen is looked for by them.
    private static let texts: [String: Any] = {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appending(path: "Pwnger/Localizable.xcstrings")
        let whole = try! JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        return whole["strings"] as! [String: Any]
    }()

    private func said(_ key: String) -> String {
        let entry = Self.texts[key] as! [String: Any]
        let language = (entry["localizations"] as! [String: Any])[tongue] as! [String: Any]
        return (language["stringUnit"] as! [String: Any])["value"] as! String
    }

    override func setUp() async throws {
        continueAfterFailure = false
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setenv("MSGR_LAB", folder.path(percentEncoded: false), 1)
        friend = try Session.create(path: folder.appending(path: "friend").path(percentEncoded: false), password: password, words: nil)
        app.launchEnvironment["MSGR_LAB"] = folder.path(percentEncoded: false)
        app.launchEnvironment["PWNGER_FOLDER"] = folder.appending(path: "ours").path(percentEncoded: false)
        app.launchArguments = ["-AppleLanguages", "(\(tongue))", "-AppleLocale", tongue == "ru" ? "ru_RU" : "en_US"]
    }

    override func tearDown() async throws {
        friend.lock()
        try? FileManager.default.removeItem(at: folder)
    }

    private func shot(_ name: String) {
        let picture = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        picture.name = "\(name)-\(tongue)"
        picture.lifetime = .keepAlways
        add(picture)
    }

    @discardableResult
    private func see(_ what: XCUIElement, _ line: UInt = #line) -> XCUIElement {
        if !what.waitForExistence(timeout: 30) {
            shot("lost")
            XCTFail("not on the screen: \(what)\n\(app.debugDescription)", line: line)
        }
        return what
    }

    private func tap(_ key: String, _ line: UInt = #line) { see(app.buttons[said(key)].firstMatch, line).tap() }

    private func type(_ text: String, into field: XCUIElement, _ line: UInt = #line) {
        see(field, line).tap()
        field.typeText(text)
    }

    /// Something that comes to the friend over the network.
    private func until<T>(_ what: String, _ ready: () throws -> T?) throws -> T {
        for _ in 0..<300 {
            if let got = try ready() { return got }
            RunLoop.current.run(until: .now + 0.1)
        }
        shot("lost")
        throw Lost(what: what)
    }

    func testTheWholeWay() throws {
        app.launch()

        // The first start.
        see(app.buttons[said("go_on")])
        RunLoop.current.run(until: .now + 2)
        shot("01-welcome")
        tap("go_on")
        see(app.buttons[said("accept_and_go")])
        RunLoop.current.run(until: .now + 2)
        shot("02-facts")
        see(app.buttons[said("privacy_policy")]).tap()
        see(app.buttons[said("close")]).tap()
        see(button(said("asleep"))).tap()
        RunLoop.current.run(until: .now + 2)
        shot("03-asleep")
        tap("accept_and_go")
        type("Robin", into: app.textFields[said("your_name")])
        shot("04-profile")
        app.swipeDown()
        tap("make_profile")
        type(password, into: app.secureTextFields[said("password")])
        type(password, into: app.secureTextFields[said("password_again")])
        shot("05-password")
        tap("create")
        see(app.staticTexts[said("words_title")])
        // The words themselves are random, and nobody will ever use these.
        shot("06-words")
        // The switch itself is at the end of the line.
        see(app.switches[said("words_written")].firstMatch).coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        tap("go_on")
        see(app.buttons["add"])
        shot("07-empty")

        // A friend gives a link.
        let invitation = try friend.invite(name: "Robin")
        app.open(URL(string: invitation.link)!)
        type("Alice", into: app.textFields[said("contact_name")])
        shot("08-open")
        app.swipeDown()
        tap("accept")
        type(tongue == "ru" ? "Привет! Ты уже дома?" : "Hi! Are you home yet?", into: named("entry"))
        shot("09-typing")
        see(app.buttons["send"]).tap()
        let first = try until("the first letter") { try friend.messages(chat: invitation.contact, limit: 10).last }
        try friend.react(chat: invitation.contact, seq: first.seq, emoji: "👍")
        try friend.sendText(
            chat: invitation.contact, to: first.seq, words: Words(text: tongue == "ru" ? "Да, только вошла" : "Yes, just came in", marks: []))
        let secret = tongue == "ru" ? "Код от двери: 4816" : "The code of the door: 4816"
        let digits = Int32((secret as NSString).range(of: "4816").location)
        try friend.sendText(
            chat: invitation.contact, to: nil,
            words: Words(text: secret, marks: [Mark(start: digits, end: digits + 4, bold: false, italic: false, underline: false, strike: false, hidden: true)]))
        let veiled = see(button(String(secret.prefix(8))))
        RunLoop.current.run(until: .now + 1)
        XCTAssertFalse(veiled.label.contains("4816"), "the hidden words are read aloud")
        // Beside the hidden words nothing is uncovered.
        veiled.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertFalse(veiled.label.contains("4816"), "a tap on the other words uncovered them")
        shot("10-chat")
        veiled.press(forDuration: 1)
        see(app.buttons[said("reply")])
        RunLoop.current.run(until: .now + 1)
        shot("11-deeds")
        tap("show_hidden")
        RunLoop.current.run(until: .now + 1)
        XCTAssertTrue(veiled.label.contains("4816"), "the hidden words stay hidden")
        shot("12-uncovered")
        veiled.swipeLeft()
        see(app.buttons[said("no_reply")])
        shot("13-reply")

        // Who it is.
        see(app.buttons["top"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("14-about")
        back()
        back()

        // The other pages.
        see(app.buttons["beacon"])
        shot("15-chats")
        app.buttons["beacon"].tap()
        RunLoop.current.run(until: .now + 1)
        shot("16-connection")
        see(app.buttons["network_settings"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("17-network")
        back()
        see(app.buttons["settings"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("18-settings")
        see(button(said("profile"))).tap()
        RunLoop.current.run(until: .now + 1)
        shot("19-profile")
        back()
        back()
        back()
        see(app.buttons["add"]).tap()
        tap("invite")
        RunLoop.current.run(until: .now + 1)
        shot("20-invite")
        back()
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        RunLoop.current.run(until: .now + 1)
        shot("21-chats-dark")
        see(button("Alice")).tap()
        RunLoop.current.run(until: .now + 1)
        shot("22-chat-dark")
    }

    /// Whatever is pressed like a button and says this among other things.
    private func button(_ text: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    private func named(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }

    private func back() {
        let bar = app.navigationBars.firstMatch
        see(bar).buttons.element(boundBy: 0).tap()
        RunLoop.current.run(until: .now + 0.6)
    }
}
