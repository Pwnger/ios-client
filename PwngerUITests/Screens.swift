import CoreLocation
import XCTest

private struct Lost: Error { let what: String }

/// A set by the letter of §9.9 of the specification, written without the core. All its stickers show the same picture, a strict file
/// that was made for a letter.
private func pack(_ name: String, _ stickers: [(word: String, emoji: [String])], of picture: Data) -> Data {
    func text(_ t: String) -> Data { Data([UInt8(t.utf8.count)]) + Data(t.utf8) }
    var all = Data("pwngerStick\u{1}".utf8) + [UInt8(stickers.count)] + text(name)
    for (word, emoji) in stickers { all += [UInt8(picture.count >> 16)] + text(word) + [UInt8(emoji.count)] + emoji.map(text).joined() }
    all += Data(count: 8192 - all.count)
    for _ in stickers { all += picture }
    return all
}

/// Walks through the whole app as a person does. The friend on the other side lives in the process of the test; the two meet on the
/// network of the tests. TEST_RUNNER_TONGUE names the language, and every picture carries its name.
@MainActor
final class Screens: XCTestCase {
    private let password = "correct horse battery"
    private let app = XCUIApplication()
    private var friend: Session!
    /// The film that our cameras have made.
    private var story = Data()
    /// The last letter of ours that has been checked: the next one has to be another.
    private var checked: Int64 = 0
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

    /// A place counted from the side where a line begins.
    private func side(_ dx: Double, _ dy: Double) -> CGVector { CGVector(dx: tongue == "ar" ? 1 - dx : dx, dy: dy) }

    override func setUp() async throws {
        continueAfterFailure = true
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        setenv("MSGR_LAB", folder.path(percentEncoded: false), 1)
        friend = try Session.create(path: folder.appending(path: "friend").path(percentEncoded: false), password: password, words: nil)
        app.launchEnvironment["MSGR_LAB"] = folder.path(percentEncoded: false)
        app.launchEnvironment["PWNGER_FOLDER"] = folder.appending(path: "ours").path(percentEncoded: false)
        // The machines of the tests have neither a microphone nor cameras.
        app.launchEnvironment["PWNGER_TONE"] = "1"
        app.launchEnvironment["PWNGER_CAMERA"] = "two"
        // Another run on the same phone is asked anew.
        for what in [XCUIProtectedResource.microphone, .camera, .location, .photos] { app.resetAuthorizationStatus(for: what) }
        app.launchArguments = ["-AppleLanguages", "(\(tongue))", "-AppleLocale", ["ru": "ru_RU", "es": "es_ES", "hi": "hi_IN", "ar": "ar_AE", "zh-Hans": "zh_CN", "pt": "pt_BR", "uk": "uk_UA", "cs": "cs_CZ", "vi": "vi_VN", "ja": "ja_JP", "sw": "sw_KE"][tongue] ?? "en_US"]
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
    private func see(_ what: XCUIElement, _ line: UInt = #line) throws -> XCUIElement {
        if what.waitForExistence(timeout: 30) { return what }
        throw Lost(what: "\(what) in line \(line)")
    }

    private func tap(_ key: String, _ line: UInt = #line) throws { try see(app.buttons[said(key)].firstMatch, line).tap() }

    private func type(_ text: String, into field: XCUIElement, _ line: UInt = #line) throws {
        try see(field, line).tap()
        field.typeText(text)
    }

    /// One obstacle must not hide the next: the program starts anew, and the way goes on.
    private func part(_ name: String, chat: Bool = true, _ way: () throws -> Void) throws {
        do { try way() } catch {
            shot("lost-\(name)")
            let why = XCTAttachment(string: "\(error)")
            why.name = "why-\(name)-\(tongue)"
            why.lifetime = .keepAlways
            add(why)
            XCTFail("\(name): \(error)\n\(app.debugDescription)")
            try again()
            if chat { try see(button("Alice")).tap() }
        }
    }

    private func again() throws {
        app.terminate()
        app.launch()
        try type(password, into: app.secureTextFields[said("password")])
        try tap("unlock")
        try see(app.buttons["beacon"])
    }

    /// The phone asks whether we may, and "no" or "once" comes first. A tap on a question that still flies in is lost.
    private func allow() throws {
        let question = try see(XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch)
        for _ in 0..<5 where question.exists {
            question.buttons.element(boundBy: 1).tap()
            if question.waitForNonExistence(timeout: 2) { return }
        }
    }

    /// What lies below the edge of a page: lines there may not exist yet.
    private func scroll(to what: XCUIElement) throws -> XCUIElement {
        _ = what.waitForExistence(timeout: 2)
        for _ in 0..<6 where !what.exists || !what.isHittable { app.swipeUp() }
        return try see(what)
    }

    /// Something that comes to the friend over the network.
    private func until<T>(_ what: String, _ ready: () throws -> T?) throws -> T {
        for _ in 0..<300 {
            if let got = try ready() { return got }
            RunLoop.current.run(until: .now + 0.1)
        }
        throw Lost(what: what)
    }

    func testTheWholeWay() throws {
        app.launch()

        // The first start.
        try see(app.buttons[said("go_on")])
        RunLoop.current.run(until: .now + 2)
        shot("01-welcome")
        try tap("go_on")
        try see(app.buttons[said("accept_and_go")])
        RunLoop.current.run(until: .now + 2)
        shot("02-facts")
        try see(app.buttons[said("privacy_policy")]).tap()
        try see(app.buttons[said("close")]).tap()
        try see(button(said("asleep"))).tap()
        RunLoop.current.run(until: .now + 2)
        shot("03-asleep")
        try tap("accept_and_go")
        try type("Robin", into: app.textFields[said("your_name")])
        shot("04-profile")
        app.swipeDown()
        try tap("make_profile")
        try type(password, into: app.secureTextFields[said("password")])
        try type(password, into: app.secureTextFields[said("password_again")])
        shot("05-password")
        try tap("create")
        try see(app.staticTexts[said("words_title")])
        // The words themselves are random, and nobody will ever use these.
        shot("06-words")
        app.swipeUp()
        // The switch itself stands inside the line with its words.
        let written = try see(app.switches[said("words_written")].firstMatch)
        written.switches.firstMatch.tap()
        XCTAssertEqual(written.value as? String, "1", "it does not turn")
        try tap("go_on")
        XCTAssertTrue(app.staticTexts[said("words_title")].waitForNonExistence(timeout: 30))
        try see(app.buttons["add"])
        shot("07-empty")

        // A friend gives a link.
        let invitation = try friend.invite(name: "Robin")
        // The link starts the app anew and waits until the password is in.
        app.open(URL(string: invitation.link)!)
        try type(password, into: app.secureTextFields[said("password")])
        try tap("unlock")
        try type("Alice", into: app.textFields[said("contact_name")])
        shot("08-open")
        app.swipeDown()
        try tap("accept")
        try type(tongue == "ru" ? "Привет! Ты уже дома?" : "Hi! Are you home yet?", into: named("entry"))
        shot("09-typing")
        try see(app.buttons["send"]).tap()
        let first = try until("the first letter") { try friend.messages(chat: invitation.contact, limit: 10).last }
        try friend.react(chat: invitation.contact, seq: first.seq, emoji: "👍")
        try friend.sendText(
            chat: invitation.contact, to: first.seq, words: Words(text: tongue == "ru" ? "Да, только вошла" : "Yes, just came in", marks: []))
        let secret = tongue == "ru" ? "Код от двери: 4816" : "The code of the door: 4816"
        let digits = Int32((secret as NSString).range(of: "4816").location)
        try friend.sendText(
            chat: invitation.contact, to: nil,
            words: Words(text: secret, marks: [Mark(start: digits, end: digits + 4, bold: false, italic: false, underline: false, strike: false, hidden: true)]))
        let veiled = try see(button(String(secret.prefix(8))))
        RunLoop.current.run(until: .now + 1)
        XCTAssertFalse(veiled.label.contains("4816"), "the hidden words are read aloud")
        // Beside the hidden words nothing is uncovered.
        veiled.coordinate(withNormalizedOffset: side(0.15, 0.5)).tap()
        XCTAssertFalse(veiled.label.contains("4816"), "a tap on the other words uncovered them")
        shot("10-chat")
        veiled.press(forDuration: 1)
        try see(app.buttons[said("reply")])
        RunLoop.current.run(until: .now + 1)
        shot("11-deeds")
        try tap("show_hidden")
        RunLoop.current.run(until: .now + 1)
        XCTAssertTrue(veiled.label.contains("4816"), "the hidden words stay hidden")
        shot("12-uncovered")
        if tongue == "ar" { veiled.swipeRight() } else { veiled.swipeLeft() }
        try see(app.buttons[said("no_reply")])
        shot("13-reply")
        try tap("no_reply")
        // Hidden from the first letter to the last: a tap on it uncovers it.
        try friend.sendText(
            chat: invitation.contact, to: nil,
            words: Words(text: "31415926535", marks: [Mark(start: 0, end: 11, bold: false, italic: false, underline: false, strike: false, hidden: true)]))
        let whole = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Alice: ' AND NOT label CONTAINS %@", String(secret.prefix(8)))).element(boundBy: 1)
        try see(whole).coordinate(withNormalizedOffset: side(0.2, 0.5)).tap()
        try see(button("31415926535"))
        let friendly = invitation.contact
        try part("photos") { try photos(with: friendly) }
        try part("voices") { try voices(with: friendly) }
        try part("films") { try films(with: friendly) }
        try part("places") { try places(with: friendly) }
        try part("lists") { try lists(with: friendly) }
        try part("stickers") { try stickers(with: friendly) }
        try part("search") { try look(in: friendly) }
        // The toy languages of the test network are English and Russian among others, but not every one the app speaks.
        if ["en", "ru"].contains(tongue) { try part("tongues") { try tongues(with: friendly) } }
        try part("about", chat: false) { try about() }
        try part("stories", chat: false) { try stories(of: friendly) }
        try part("pages", chat: false) { try pages() }
        try part("channels", chat: false) { try channels() }
        try part("file", chat: false) { try file(from: friendly) }
        try part("share", chat: false) { try share(with: friendly) }
    }

    private func tongues(with chat: Int64) throws {
        try friend.sendText(chat: chat, to: nil, words: Words(text: "Ahoj, jak se máš?", marks: []))
        let first = try see(button("Alice: Ahoj"))
        first.press(forDuration: 1)
        // Nothing has been downloaded yet, and the way there is offered. The language of the phone is the own one.
        try tap("translate")
        try see(app.alerts.firstMatch)
        shot("72-missing")
        try tap("to_languages")
        try see(app.buttons["take-en"])
        RunLoop.current.run(until: .now + 1)
        shot("73-languages")
        try see(app.buttons["take-cs"]).tap()
        try see(app.buttons[said("tongue_tor")])
        shot("73-download")
        try tap("tongue_direct")
        try see(app.images[said("tongue_ready")].firstMatch)
        back()

        first.press(forDuration: 1)
        try tap("translate")
        let turned = tongue == "ru" ? "Привет, как дела?" : "Hi, how are you?"
        try see(button(turned))

        // From now on by themselves, and the language has been found by itself too.
        try see(app.buttons["top"]).tap()
        let name = tongue == "ru" ? "Чешский" : "Czech"
        try see(app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", said("translate_new"))).firstMatch).switches.firstMatch.tap()
        try see(app.switches.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch)
        RunLoop.current.run(until: .now + 1)
        shot("75-chat-language")
        back()
        try friend.sendText(chat: chat, to: nil, words: Words(text: "Uvidíme se večer", marks: []))
        try see(button(tongue == "ru" ? "Увидимся вечером" : "See you tonight"))
        RunLoop.current.run(until: .now + 1)
        shot("76-translated")
        try see(button(turned)).press(forDuration: 1)
        try tap("show_original")
        try see(first)
    }

    private func about() throws {

        // Who it is.
        try see(app.buttons["top"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("14-about")
        try friend.setPhoto(file: picture())
        try see(app.buttons[said("open_photo")]).tap()
        RunLoop.current.run(until: .now + 1.5)
        shot("77-portrait")
        back()
        button("\(said("photos")): ").tap()
        RunLoop.current.run(until: .now + 1.5)
        shot("47-photos")
        app.segmentedControls.buttons[said("sounds")].tap()
        RunLoop.current.run(until: .now + 1)
        shot("48-sounds")
        back()
        back()
        back()

        // The other pages.
        try see(app.buttons["beacon"])
        shot("15-chats")
    }

    private func pages() throws {
        try see(app.buttons["beacon"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("16-connection")
        try see(button(said("nearby"))).tap()
        try see(button(said("save_bundle")))
        RunLoop.current.run(until: .now + 1)
        shot("71-nearby")
        back()
        try see(app.buttons["network_settings"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("17-network")
        back()
        try see(app.buttons["settings"]).tap()
        RunLoop.current.run(until: .now + 1)
        shot("18-settings")
        try scroll(to: button(said("backup"))).tap()
        try see(app.buttons[said("save_backup")])
        RunLoop.current.run(until: .now + 1)
        shot("70-backup")
        back()
        try scroll(to: button(said("profile"))).tap()
        RunLoop.current.run(until: .now + 1)
        shot("19-profile")
        back()
        back()
        back()
        try see(app.buttons["add"]).tap()
        try tap("invite")
        RunLoop.current.run(until: .now + 1)
        shot("20-invite")
        back()
    }

    /// A channel of our own, and one that we read.
    private func channels() throws {
        try again()
        let russian = tongue == "ru"
        try see(app.buttons["add"]).tap()
        try tap("new_channel")
        try type(russian ? "Дачные вести" : "Village news", into: app.textFields[said("title")])
        app.swipeDown()
        try tap("create")
        let react = app.switches.matching(NSPredicate(format: "label BEGINSWITH %@", said("channel_react"))).firstMatch
        try scroll(to: react).switches.firstMatch.tap()
        RunLoop.current.run(until: .now + 1)
        shot("79-channel")
        back()
        try type(russian ? "Воду дадут в шесть" : "Water is back at six", into: named("entry"))
        try see(app.buttons["send"]).tap()
        try see(button(russian ? "Воду дадут" : "Water is back"))
        RunLoop.current.run(until: .now + 1)
        shot("80-own-channel")
        back()

        let feed = try friend.createChannel(name: russian ? "Погода" : "Weather")
        try friend.sendText(chat: feed, to: nil, words: Words(text: russian ? "Завтра снег" : "Snow tomorrow", marks: []))
        try friend.setChannelReactions(channel: feed, on: true)
        let link = try XCTUnwrap(friend.channels().first { $0.id == feed }?.link)
        XCUIDevice.shared.system.open(URL(string: link)!)
        try tap("accept")
        let post = try see(button(russian ? "Завтра снег" : "Snow tomorrow"))
        _ = try until("we are counted") { try friend.messages(chat: feed, limit: 1).last?.views == 1 ? true : nil }
        try friend.pinLetter(chat: feed, seq: XCTUnwrap(friend.messages(chat: feed, limit: 1).last).seq, on: true)
        RunLoop.current.run(until: .now + 2)
        post.press(forDuration: 1)
        let fire = try see(app.buttons["🔥"].firstMatch)
        XCTAssertFalse(app.buttons[said("reply")].exists, "nobody can answer in a channel")
        RunLoop.current.run(until: .now + 1)
        shot("81-react")
        fire.tap()
        _ = try until("the owner hears of the reaction") {
            try friend.messages(chat: feed, limit: 5).contains { $0.reactions.contains { $0.emoji == "🔥" && $0.count == 1 && !$0.mine } } ? true : nil
        }
        RunLoop.current.run(until: .now + 2)
        shot("82-read-channel")
        back()
    }

    private func file(from chat: Int64) throws {
        XCUIDevice.shared.appearance = .dark
        defer { XCUIDevice.shared.appearance = .light }
        // The system needs a moment for it, and a program that starts anew certainly knows.
        RunLoop.current.run(until: .now + 2)
        try again()
        RunLoop.current.run(until: .now + 1)
        shot("21-chats-dark")
        try see(button("Alice")).tap()
        RunLoop.current.run(until: .now + 1)
        shot("22-chat-dark")

        // A file is saved to where the person says: the system asks for that on a page of its own.
        let blob = try friend.newFile()
        try friend.writeFile(blob: blob, at: 0, data: Data(repeating: 7, count: 48_000))
        try friend.sendFile(chat: chat, to: nil, blob: blob, shape: .file(name: tongue == "ru" ? "Билеты.pdf" : "Tickets.pdf"), once: false)
        let file = try see(button(tongue == "ru" ? "Билеты.pdf" : "Tickets.pdf"))
        RunLoop.current.run(until: .now + 2)
        shot("37-file")
        // The line is as wide as the screen, and the letter stands on its left.
        file.coordinate(withNormalizedOffset: side(0.2, 0.5)).tap()
        RunLoop.current.run(until: .now + 3)
        shot("38-saving")
    }

    /// Another program hands over a file of a kind that nobody else knows; here it is the system itself.
    private func share(with chat: Int64) throws {
        try again()
        let file = folder.appending(path: "Route.track")
        try Data(repeating: 7, count: 30_000).write(to: file)
        XCUIDevice.shared.system.open(file)
        try see(app.staticTexts[said("share_about")])
        RunLoop.current.run(until: .now + 1)
        shot("78-share")
        try see(button("Alice")).tap()
        try tap("send")
        try last(chat, "the shared file") { if case .file = $0 { true } else { false } }
    }

    private func stickers(with chat: Int64) throws {
        named("panel").tap()
        RunLoop.current.run(until: .now + 1.5)
        shot("42-smiles")
        app.segmentedControls.buttons[said("stickers")].tap()
        let all = try XCTUnwrap(friend.stickerSets().first).stickers
        let first = try see(app.buttons["\(all[0].about.name) \(all[0].about.emoji.joined())"].firstMatch)
        RunLoop.current.run(until: .now + 2)
        shot("43-stickers")
        first.tap()
        try last(chat, "our sticker") { if case .sticker = $0 { true } else { false } }
        // The only emoji in the field brings up what goes with it.
        named("panel").tap()
        let like = try XCTUnwrap(friend.matchingStickers(text: "👍").first).about
        try type("👍", into: named("entry"))
        let fit = try see(app.buttons["\(like.name) \(like.emoji.joined())"].firstMatch)
        RunLoop.current.run(until: .now + 1)
        shot("44-suggested")
        fit.tap()
        try last(chat, "the one that was suggested") { if case .sticker(_, _, "👍") = $0 { true } else { false } }
        XCTAssertFalse((named("entry").value as? String ?? "").contains("👍"), "what was typed has become a sticker")

        // A set from the friend, made of one of their own stickers.
        let dot = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: { $0.scale = 1; return $0 }(UIGraphicsImageRendererFormat())).pngData {
            UIColor.systemPink.setFill()
            $0.cgContext.fillEllipse(in: CGRect(x: 16, y: 16, width: 224, height: 224))
        }
        try friend.sendOwnSticker(chat: chat, to: nil, file: dot)
        guard case .ownSticker(let blob, _, _, _, _) = try friend.messages(chat: chat, limit: 1).last?.content else { return XCTFail("no sticker") }
        let raw = try pack("Dots", [("Dot", ["🔴"]), ("Point", ["📍"]), ("Ball", ["🏀"])], of: friend.readFile(blob: blob, at: 0, len: Int32(friend.fileSize(blob: blob))))
        try friend.sendSet(chat: chat, to: nil, pack: openPack(name: nil, file: raw))
        let set = try see(button(said("pack_of").replacing("%1$@", with: "Dots")))
        RunLoop.current.run(until: .now + 2)
        shot("45-set-in-chat")
        set.tap()
        try see(app.buttons[said("pack_add")])
        RunLoop.current.run(until: .now + 1)
        shot("46-set")
        try tap("pack_add")
        try see(app.buttons[said("pack_remove")])
        try tap("close")
    }

    private func look(in chat: Int64) throws {
        try tap("search")
        try type("4816", into: see(app.textFields[said("search")]))
        try see(app.staticTexts["1/1"])
        RunLoop.current.run(until: .now + 1.5)
        shot("49-search")
        // The chat has gone up to the letter that was sought.
        XCTAssertTrue(try see(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", tongue == "ru" ? "Код от двери" : "The code of the door")).firstMatch).isHittable)
        app.buttons[said("close")].firstMatch.tap()
        try tap("to_latest")
    }

    private func lists(with chat: Int64) throws {
        let ru = tongue == "ru"
        let list = Listed(title: ru ? "В дорогу" : "For the road", points: ru ? ["Билеты", "Вода", "Карта города", "Зарядка"] : ["Tickets", "Water", "City map", "Charger"])
        try friend.sendList(chat: chat, to: nil, list: list)
        let here = try see(button(list.title))
        let sent = try XCTUnwrap(friend.messages(chat: chat, limit: 1).last)
        try friend.tick(chat: chat, seq: sent.seq, point: 1, on: true)
        // The third point, by its place: to those who do not see it the letter is a single thing.
        here.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.63)).tap()
        _ = try until("our tick") { try friend.messages(chat: chat, limit: 1).last?.ticks.contains { !$0.mine } == true ? true : nil }
        RunLoop.current.run(until: .now + 1)
        shot("39-list-in-chat")

        try attach()
        try tap("checklist")
        let food = ru ? ["Хлеб", "Сыр", "Яблоки"] : ["Bread", "Cheese", "Apples"]
        for n in food.indices {
            app.textFields.matching(NSPredicate(format: "placeholderValue == %@", said("point"))).element(boundBy: n).tap()
            app.typeText(food[n])
        }
        RunLoop.current.run(until: .now + 1)
        shot("40-new-list")
        named("send-list").tap()
        try last(chat, "our list") { if case .checklist(let list) = $0 { list.points.count == 3 } else { false } }

        // A word is made bold in the menu that stands over it.
        let entry = try see(named("entry"))
        try type(ru ? "Это важно" : "Mind this", into: entry)
        entry.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).doubleTap()
        try see(named(said("format"))).tap()
        shot("41-format")
        try see(named(said("bold"))).tap()
        named("send").tap()
        try last(chat, "a bold word") { if case .text(let words, _, _, _) = $0 { words.marks.first?.bold == true } else { false } }
    }

    private func voices(with chat: Int64) throws {
        let speech = try friend.dictate(chat: chat)
        for part in 0..<40 {
            let piece = (0..<1600).map { i in Int16(14_000 * sin(Double(part * 1600 + i) * 0.07) * abs(sin(Double(part * 1600 + i) / 3400)) * abs(cos(Double(part) / 7))) }
            _ = try speech.add(sound: piece.withUnsafeBytes { Data($0) })
        }
        try speech.finish()
        try friend.sendVoice(chat: chat, to: nil, fromMs: 0, toMs: .max, once: false)
        let voice = try see(button("Alice: \(said("voice_of").prefix { $0 != "%" })"))
        RunLoop.current.run(until: .now + 1.5)
        shot("32-voice-in-chat")
        voice.coordinate(withNormalizedOffset: side(0.12, 0.5)).tap()
        RunLoop.current.run(until: .now + 1)
        shot("33-voice-plays")

        // The first time the phone asks whether we may, and the finger comes back after that.
        let mic = try see(named("mic"))
        mic.press(forDuration: 1)
        try allow()
        let middle = mic.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 1, thenDragTo: middle.withOffset(CGVector(dx: 0, dy: -140)))
        try see(app.buttons[said("stop")])
        RunLoop.current.run(until: .now + 2)
        shot("34-recording")
        try tap("stop")
        try see(app.buttons[said("discard")])
        RunLoop.current.run(until: .now + 1.5)
        let end = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", said("trim"))).element(boundBy: 1)
        try see(end).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.95)))
        shot("35-review")
        named("send").tap()
        try last(chat, "our voice") { if case .voice(_, _, true) = $0 { true } else { false } }
        // A finger that is lifted sends at once.
        let count = try friend.messages(chat: chat, limit: 100).count
        try see(named("mic")).press(forDuration: 1.5)
        _ = try until("another one") { try friend.messages(chat: chat, limit: 100).count > count ? true : nil }
        RunLoop.current.run(until: .now + 1)
        shot("36-voice-sent")
    }

    /// The next letter of ours, as the friend has it, once it is this.
    @discardableResult private func last(_ chat: Int64, _ what: String, _ fits: (Content) -> Bool) throws -> Letter {
        let letter = try until(what) {
            try friend.messages(chat: chat, limit: 5).last { !$0.outgoing }.flatMap { $0.seq > checked && fits($0.content) ? $0 : nil }
        }
        checked = letter.seq
        return letter
    }

    private func films(with chat: Int64) throws {
        // A tap turns the microphone into a camera, and a finger that goes up leaves it running.
        named("mic").tap()
        let camera = try see(named("mic")).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        camera.press(forDuration: 1, thenDragTo: camera.withOffset(CGVector(dx: 0, dy: -140)))
        try tap("both_cameras")
        try see(app.buttons[said("one_camera")])
        RunLoop.current.run(until: .now + 2)
        shot("50-circle-filmed")
        try tap("flip_camera")
        RunLoop.current.run(until: .now + 1)
        try tap("stop")
        let window = try see(named(said("move_window")))
        RunLoop.current.run(until: .now + 1.5)
        try tap("play")
        RunLoop.current.run(until: .now + 1.5)
        shot("51-circle-review")
        window.coordinate(withNormalizedOffset: CGVector(dx: 0.73, dy: 0.73)).press(forDuration: 0.1, thenDragTo: window.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)))
        RunLoop.current.run(until: .now + 1)
        shot("52-window-moved")
        named("send").tap()
        let circle = try last(chat, "our circle") { if case .circle(_, _, _, true) = $0 { true } else { false } }
        guard case .circle(let blob, let ms, _, _) = circle.content else { return }
        named("mic").tap()

        // The friend sends the same film back: as a circle, as a video and for one viewing.
        let film = try friend.file(blob: blob)
        func back(_ shape: Shape, once: Bool) throws {
            let copy = try friend.newFile()
            try friend.writeFile(blob: copy, at: 0, data: film)
            try friend.sendFile(chat: chat, to: nil, blob: copy, shape: shape, once: once)
        }
        try back(.circle(ms: ms), once: false)
        let round = try see(button("Alice: \(said("circle_of").prefix { $0 != "%" })"))
        RunLoop.current.run(until: .now + 2)
        shot("53-circle-in-chat")
        round.tap()
        RunLoop.current.run(until: .now + 1.2)
        shot("54-circle-plays")
        try back(.video(width: 480, height: 480, ms: ms), once: false)
        let video = try see(button("Alice: \(said("video_of").prefix { $0 != "%" })"))
        RunLoop.current.run(until: .now + 2)
        shot("55-video-in-chat")
        video.tap()
        try see(app.buttons[said("pause")])
        RunLoop.current.run(until: .now + 1)
        shot("56-video")
        try tap("to_phone")
        try see(app.staticTexts[said("saved_open")])
        self.back()

        // It is the only one in the gallery.
        try attach()
        try tap("video")
        let all = app.images.matching(NSPredicate(format: "label BEGINSWITH[c] 'video' OR label BEGINSWITH[c] 'видео'"))
        try see(all.firstMatch)
        RunLoop.current.run(until: .now + 2)
        press(all.firstMatch)
        let go = try see(named("send-film"))
        RunLoop.current.run(until: .now + 1.5)
        shot("57-send-video")
        go.tap()
        try last(chat, "our video") { if case .video(_, _, _, _, _, true) = $0 { true } else { false } }
        RunLoop.current.run(until: .now + 1)
        shot("58-video-sent")

        try back(.video(width: 480, height: 480, ms: ms), once: true)
        let sealed = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Alice: \(said("video_of").prefix { $0 != "%" })"))
        _ = try until("the film for one viewing") { sealed.count > 1 ? true : nil }
        RunLoop.current.run(until: .now + 2)
        sealed.element(boundBy: sealed.count - 1).tap()
        try see(app.staticTexts[said("once_closing")])
        RunLoop.current.run(until: .now + 1.5)
        shot("59-film-once")
        self.back()
        try see(app.buttons["attach"])
        story = film
    }

    private func places(with chat: Int64) throws {
        XCUIDevice.shared.location = XCUILocation(location: CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 41.8902, longitude: 12.4922), altitude: 20, horizontalAccuracy: 12, verticalAccuracy: 5, timestamp: .now))
        try attach()
        try tap("spot")
        try allow()
        let send = try see(named("send-spot"))
        _ = try until("the phone knows the place") { send.isEnabled ? true : nil }
        RunLoop.current.run(until: .now + 1)
        shot("68-locating")
        send.tap()
        try last(chat, "our place") { if case .spot = $0 { true } else { false } }
        RunLoop.current.run(until: .now + 1)
        try see(button("\(said("you")): \(said("spot"))")).tap()
        try see(app.buttons["OpenStreetMap"])
        RunLoop.current.run(until: .now + 1)
        shot("69-maps")
        // Beside the question: the system shows no button that would close it.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.03, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["OpenStreetMap"].waitForNonExistence(timeout: 5))
    }

    private func stories(of chat: Int64) throws {
        if story.isEmpty { throw Lost(what: "no film was left by the part before") }
        try friend.publishPhoto(file: picture(), to: friend.whoSees())
        let blob = try friend.newFile()
        try friend.writeFile(blob: blob, at: 0, data: story)
        try friend.publishFiles(parts: [Part(blob: blob, shape: .circle(ms: 3000))], to: friend.whoSees())
        let ring = try see(button(String(format: said("stories_of").replacing("%@", with: "Alice"))))
        _ = try until("both stories") { ring.label.contains("2") ? true : nil }
        RunLoop.current.run(until: .now + 1)
        shot("60-ring")
        ring.tap()
        RunLoop.current.run(until: .now + 3)
        shot("61-story")
        app.coordinate(withNormalizedOffset: side(0.8, 0.4)).tap()
        RunLoop.current.run(until: .now + 2)
        // Typed words hold the story, and it waits under the keyboard.
        try type(tongue == "ru" ? "Красиво!" : "Beautiful!", into: named("story-reply"))
        shot("62-story-circle")
        app.buttons[said("send")].firstMatch.tap()
        _ = try until("the answer to the story") { try friend.messages(chat: chat, limit: 1).last?.tale != nil ? true : nil }
        // At its end the page closes by itself.
        try see(app.buttons["add"]).tap()
        try tap("new_story")
        try see(button(said("circle"))).tap()
        try see(named("shoot")).tap()
        RunLoop.current.run(until: .now + 2)
        shot("63-story-filmed")
        try tap("stop")
        try see(app.buttons[said("discard")])
        RunLoop.current.run(until: .now + 1)
        try see(named("shoot")).tap()
        let ours = try until("our story") { try friend.stories().first }
        try friend.openStory(contact: ours.contact, story: ours.id)
        _ = try until("the whole of it") { if case .ready = try friend.stories().first?.state { true } else { nil } }
        try friend.watchStory(contact: ours.contact, story: ours.id)
        let count = try see(button(said("story_seen").replacing("%1$lld", with: "1").replacing("%2$lld", with: "1")))
        RunLoop.current.run(until: .now + 1)
        shot("64-own-stories")
        count.tap()
        try see(app.staticTexts["Alice"])
        RunLoop.current.run(until: .now + 1)
        shot("65-viewers")
        back()
        button(said("audience")).tap()
        RunLoop.current.run(until: .now + 1)
        shot("66-audience")
        try tap("new_list")
        try type(tongue == "ru" ? "Друзья" : "Friends", into: app.textFields["list-name"])
        app.switches.firstMatch.coordinate(withNormalizedOffset: side(0.93, 0.5)).tap()
        shot("67-list")
        app.swipeDown()
        try tap("save")
        try see(app.switches.matching(NSPredicate(format: "label CONTAINS %@", tongue == "ru" ? "Друзья" : "Friends")).firstMatch)
        back()
        back()
        try see(app.buttons["beacon"])
    }

    /// An evening over hills.
    private func picture() -> Data {
        UIGraphicsImageRenderer(size: CGSize(width: 1600, height: 1200), format: { $0.scale = 1; return $0 }(UIGraphicsImageRendererFormat())).jpegData(withCompressionQuality: 0.9) { canvas in
            let colors = [UIColor(red: 0.16, green: 0.2, blue: 0.42, alpha: 1), .systemPink, .systemOrange].map(\.cgColor)
            let sky = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.6, 1])!
            canvas.cgContext.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: 900), options: .drawsAfterEndLocation)
            UIColor(red: 1, green: 0.9, blue: 0.7, alpha: 1).setFill()
            canvas.cgContext.fillEllipse(in: CGRect(x: 1050, y: 520, width: 200, height: 200))
            for (n, top) in [700.0, 840, 980].enumerated() {
                let hill = UIBezierPath()
                hill.move(to: CGPoint(x: 0, y: 1200))
                for x in stride(from: 0.0, through: 1600, by: 20) { hill.addLine(to: CGPoint(x: x, y: top + 70 * sin(x / 210 + Double(n) * 2))) }
                hill.addLine(to: CGPoint(x: 1600, y: 1200))
                UIColor(red: 0.16 - 0.05 * Double(n), green: 0.2 - 0.06 * Double(n), blue: 0.3 - 0.08 * Double(n), alpha: 1).setFill()
                hill.fill()
            }
        }
    }

    private func photos(with chat: Int64) throws {
        let photo = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Alice: \(said("photo"))"))
        try friend.sendPhoto(chat: chat, to: nil, file: picture(), once: false)
        try see(photo.firstMatch)
        RunLoop.current.run(until: .now + 1)
        shot("23-photo-in-chat")
        photo.firstMatch.tap()
        try see(app.buttons[said("to_phone")])
        RunLoop.current.run(until: .now + 1)
        shot("24-photo")
        app.doubleTap()
        RunLoop.current.run(until: .now + 1)
        try tap("to_phone")
        try allow()
        try see(app.staticTexts[said("saved_open")])
        back()

        try friend.sendPhoto(chat: chat, to: nil, file: picture(), once: true)
        _ = try until("the photo for one viewing") { photo.count == 2 ? true : nil }
        RunLoop.current.run(until: .now + 1)
        shot("25-once-in-chat")
        photo.element(boundBy: 1).tap()
        try see(app.staticTexts[said("once_closing")])
        RunLoop.current.run(until: .now + 1)
        shot("26-once")
        back()

        // The one that was saved a moment ago is the first one in the gallery.
        try attach()
        try tap("gallery")
        let all = app.images.matching(NSPredicate(format: "label BEGINSWITH[c] 'photo' OR label BEGINSWITH[c] 'фото'"))
        try see(all.firstMatch)
        RunLoop.current.run(until: .now + 2)
        shot("27-gallery")
        press(all.firstMatch)
        try see(named("send-photo"))
        try tap("draw")
        let board = try see(app.images[said("photo")].exists ? app.images[said("photo")] : named(said("photo")))
        board.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3)).press(forDuration: 0.05, thenDragTo: board.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5)))
        try see(app.buttons[said("undo")])
        shot("28-draw")
        try tap("turn")
        try tap("crop")
        RunLoop.current.run(until: .now + 1)
        let frame = try see(named(said("crop_frame")))
        frame.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.02)).press(forDuration: 0.05, thenDragTo: frame.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.2)))
        shot("29-crop")
        try tap("close")
        try tap("cancel")
        try tap("once")
        try see(app.staticTexts[said("once_about")])
        shot("30-once-chosen")
        named("send-photo").tap()
        _ = try until("our photo") {
            let last = try friend.messages(chat: chat, limit: 1).last
            return if let last, last.once, case .photo(_, let width, let height, true) = last.content, width < height { last } else { nil }
        }
        try see(app.buttons["attach"])
        RunLoop.current.run(until: .now + 1)
        shot("31-photo-sent")
    }

    /// By its place: the gallery is another program, and its pictures do not always say that they can be pressed.
    private func press(_ picture: XCUIElement) { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }

    /// Whatever is pressed like a button and says this among other things.
    private func button(_ text: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    private func named(_ name: String) -> XCUIElement { app.descendants(matching: .any)[name].firstMatch }

    /// The keyboard may still be on its way, and the button with it: a tap meant for it would come down on a key.
    private func attach() throws {
        for _ in 0..<3 {
            let clip = try see(app.buttons["attach"])
            var last = CGRect.null
            for _ in 0..<20 where clip.frame != last {
                last = clip.frame
                RunLoop.current.run(until: .now + 0.5)
            }
            clip.tap()
            if app.buttons[said("gallery")].waitForExistence(timeout: 5) { return }
            // It has come up even later, and what was typed has put the button away.
            if !clip.exists { app.keys["delete"].tap() }
        }
    }

    private func back() {
        let bar = app.navigationBars.firstMatch
        _ = bar.waitForExistence(timeout: 30)
        bar.buttons.element(boundBy: 0).tap()
        RunLoop.current.run(until: .now + 0.6)
    }
}
