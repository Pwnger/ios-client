import SwiftUI

/// How long a photo stays on the screen, in seconds.
private let glance = 6.0

extension Content {
    /// The file of a film or a circle.
    var film: Int64? {
        switch self {
        case .video(let blob, _, _, _, _, _), .circle(let blob, _, _, _): blob
        default: nil
        }
    }

    var isCircle: Bool { if case .circle = self { true } else { false } }
}

private extension Own {
    /// Where it is, and once it is there, how many have seen it.
    var progress: String { if let percent, percent < 100 { said("story_going", Int(percent)) } else { said("story_seen", seen.count, Int(people)) } }
}

// MARK: In the list of chats

/// A ring around a face: a piece for every story, a bright one for each that has not been seen.
struct Halo: View {
    let seen: [Bool]
    let label: String
    let open: () -> Void
    @State private var drawn = 0.0

    var body: some View {
        let (count, fresh) = (Double(seen.count), seen.count { !$0 })
        // The round ends stick out of the arc by half of the pen.
        let gap = seen.count == 1 ? 0 : min(14 / 360, 0.5 / count)
        Button(action: open) {
            ZStack {
                ForEach(seen.indices, id: \.self) { i in
                    let from = Double(i) / count + gap / 2
                    Circle().trim(from: from, to: from + (1 / count - gap) * drawn).stroke(seen[i] ? Ink.faint.opacity(0.35) : Ink.primary, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                }
            }
            .rotationEffect(.degrees(-90))
            .padding(1.5)
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .frame(width: 54, height: 54)
        .onAppear { withAnimation(.spring(duration: 0.9, bounce: 0.1)) { drawn = 1 } }
        .animation(.glide, value: seen)
        .accessibilityLabel(fresh > 0 ? "\(label), \(said("stories_new", fresh))" : label)
    }
}

/// Our living stories, above the chats.
struct Ours: View {
    let last: Own

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "circle.dashed.inset.filled").font(.title).foregroundStyle(Ink.primary).frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text(said("own_stories")).font(.headline)
                Text(last.progress).font(.subheadline).foregroundStyle(Ink.faint).contentTransition(.numericText())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(Ink.card, in: .rect(cornerRadius: 24, style: .continuous))
        .contentShape(.rect)
        .animation(.glide, value: last.progress)
        .accessibilityElement(children: .combine)
    }
}

/// A small picture of a story.
struct Thumb: View {
    let content: Content
    let width: Double
    let height: Double
    @Environment(Core.self) private var core
    @State private var image: CGImage?

    var body: some View {
        let shape = content.isCircle ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 10, style: .continuous))
        let side = content.isCircle ? min(width, height) : height
        Ink.theirs
            .overlay { if let image { Image(decorative: image, scale: 1).resizable().scaledToFill().blur(radius: core.settings.blur ? 12 : 0).transition(.opacity) } }
            .frame(width: width, height: side)
            .clipShape(shape)
            .animation(.glide, value: image == nil)
            .task(id: content.file?.ready) {
                guard image == nil, case (let blob, true)? = content.file else { return }
                image = content.film == nil ? await core.picture(blob, side: 256) : await core.still(blob)
            }
            .accessibilityHidden(true)
    }
}

// MARK: Somebody's stories

/// A story on the whole screen. `drawn` is called when it is really there.
private struct Showing: View {
    let content: Content
    var play = true
    var drawn: () -> Void = {}
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema
    @State private var image: CGImage?
    @State private var damaged = false

    var body: some View {
        if let film = content.film {
            Screened(circle: content.isCircle)
                .onAppear { cinema.open(film, play: play) }
                .onDisappear { cinema.close(Cinema.place(film)) }
                .onChange(of: cinema.drawn) { if cinema.drawn, cinema.shows(film) { drawn() } }
        } else {
            ZStack {
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFit().ignoresSafeArea().transition(.opacity)
                } else if damaged {
                    Text(said("damaged")).padding(32)
                } else {
                    ProgressView()
                }
            }
            .animation(.glide, value: image == nil)
            .task {
                guard let blob = content.file?.blob else { return }
                let read = await core.picture(blob)
                // The next story is on the screen by now.
                guard !Task.isCancelled else { return }
                image = read
                if image != nil { drawn() } else { damaged = true }
            }
        }
    }
}

/// The stories of a contact one after another. Only the one on the screen is loaded, and only then does its author learn of it.
struct TalesPage: View {
    let contact: Int64
    @Environment(Core.self) private var core
    @State private var all: [Story]?

    var body: some View {
        Dark {
            // Hidden again, the chat is no longer in the list, and so are its stories.
            if let talk = core.talks?.first(where: { $0.id == contact }) {
                if let all { Tales(talk: talk, tales: all) } else { ProgressView() }
            }
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .task { await core.watch(Core.tales) { [contact] in try $0.stories().filter { $0.contact == contact } } then: { all = $0 } }
    }
}

private struct Tales: View {
    private struct Shown: Equatable {
        let id: Data
        let on: Bool
    }

    let talk: Talk
    let tales: [Story]
    @Environment(Core.self) private var core
    @Environment(Cinema.self) private var cinema
    /// Whoever listens to VoiceOver turns the pages alone.
    @Environment(\.accessibilityVoiceOverEnabled) private var alone
    @Environment(\.layoutDirection) private var way
    @State private var now: Data?
    /// The one that is really on the screen: what could not be shown has not been seen.
    @State private var drawn: Data?
    /// How much of its time a photo has had.
    @State private var part = 0.0
    /// The words belong to the story they were typed under.
    @State private var texts: [Data: String] = [:]
    /// The disk has refused these, and nothing comes by itself.
    @State private var refused: Set<Data> = []
    @State private var width = 0.0
    @GestureState private var held = false
    @FocusState private var typing: Bool

    init(talk: Talk, tales: [Story]) {
        (self.talk, self.tales) = (talk, tales)
        _now = State(initialValue: (tales.first { !$0.seen } ?? tales.first)?.id)
    }

    private var page: Page { .tales(talk.id) }
    private var at: Int? { tales.firstIndex { $0.id == now } }

    var body: some View {
        ZStack { if let at { story(tales[at], at) } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: at == nil, initial: true) {
                // Its day is over, or its author has taken it back. The page may already be closing for another reason.
                guard at == nil else { return }
                if core.pages.last == page { core.say(said("story_over")) }
                core.leave(page)
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private func go(_ by: Int) {
        // On its way out already: nothing new is to be loaded or counted as seen.
        guard core.pages.last == page, let at else { return }
        typing = false
        if tales.indices.contains(at + by) { (now, part) = (tales[at + by].id, 0) } else if by > 0 { core.leave(page) }
    }

    private func open(_ tale: Story) async {
        if await core.ask({ [id = talk.id] in try $0.openStory(contact: id, story: tale.id) }) == nil { refused.insert(tale.id) } else { refused.remove(tale.id) }
    }

    @ViewBuilder private func story(_ tale: Story, _ at: Int) -> some View {
        let here = !core.closed && core.pages.last == page
        let still = held || typing || !here || !texts[tale.id, default: ""].isEmpty
        let photo = tale.content.film == nil
        let seen = Shown(id: tale.id, on: drawn == tale.id && here)
        let runs = Shown(id: tale.id, on: photo && drawn == tale.id && !still && !alone)
        let state: Loading = refused.contains(tale.id) && tale.state == .no ? .failed : tale.state
        ZStack {
            scene(tale, state, play: !still)
            Color.clear.contentShape(.rect).onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }.gesture(touch).allowsHitTesting(state != .failed)
                .accessibilityElement()
                .accessibilityLabel("\(said("stories_of", talk.title)), \(at + 1)/\(tales.count), \(tale.content.gist)")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(said("next_story"))
                .accessibilityAction { go(1) }
                .accessibilityAction(named: said("previous_story")) { go(-1) }
        }
        .safeAreaInset(edge: .top) { head(tale, at, photo).padding(.horizontal, 12).padding(.top, 4) }
        .safeAreaInset(edge: .bottom) { Replies(contact: talk.id, tale: tale.id, text: Binding { texts[tale.id, default: ""] } set: { texts[tale.id] = $0 }, typing: $typing).padding(12) }
        .task(id: tale.id) { if tale.state == .no { await open(tale) } }
        .onChange(of: seen, initial: true) { if seen.on, !tale.seen { core.tell { [id = talk.id] in try $0.watchStory(contact: id, story: tale.id) } } }
        .onChange(of: still) { if !photo { if still { cinema.pause() } else { cinema.play() } } }
        .onChange(of: cinema.ends) { if !photo, !alone, !still { go(1) } }
        // Begun anew with every change of the stories, or it would go on to one of those that were there before.
        .task(id: runs.on ? tales.map(\.id) + [tale.id] : []) {
            guard runs.on else { return }
            while part < 1 {
                guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
                part += 0.05 / glance
            }
            go(1)
        }
        // A film sees to it by itself.
        .onChange(of: runs.on || state != .ready && state != .failed, initial: true) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
    }

    /// Held, the story waits. A tap goes on, and on the first third of the screen back.
    private var touch: some Gesture {
        LongPressGesture(minimumDuration: 0.25).sequenced(before: DragGesture(minimumDistance: 0)).updating($held) { now, held, _ in if case .second = now { held = true } }
            .exclusively(before: SpatialTapGesture().onEnded { tap in if typing { typing = false } else { go((way == .rightToLeft ? width - tap.location.x : tap.location.x) < width / 3 ? -1 : 1) } })
    }

    @ViewBuilder private func scene(_ tale: Story, _ state: Loading, play: Bool) -> some View {
        switch state {
        case .no: ProgressView()
        case .comes(let percent):
            VStack(spacing: 12) {
                ProgressView()
                Text(said("percent", Int(percent))).monospacedDigit().contentTransition(.numericText(value: Double(percent))).animation(.glide, value: percent)
            }
        case .failed:
            VStack(spacing: 12) {
                Text(said("story_failed")).multilineTextAlignment(.center)
                Button(said("try_again")) { Task { await open(tale) } }.buttonStyle(.glass)
            }
            .padding(32)
            // The button lies over the place for the taps, and they go on or back here too.
            .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect).gesture(touch)
        case .ready: Showing(content: tale.content, play: play) { drawn = tale.id }.id(tale.id).transition(.opacity)
        }
    }

    private func head(_ tale: Story, _ at: Int, _ photo: Bool) -> some View {
        VStack(spacing: 10) {
            TimelineView(.animation(paused: photo || !cinema.playing)) { _ in
                HStack(spacing: 4) {
                    ForEach(tales.indices, id: \.self) { i in
                        Capsule().fill(.white.opacity(0.35)).frame(height: 3)
                            .overlay { Capsule().fill(.white).scaleEffect(x: i < at ? 1 : i > at ? 0 : photo ? min(part, 1) : cinema.part, anchor: .leading) }
                    }
                }
            }
            .accessibilityHidden(true)
            HStack(spacing: 10) {
                HStack(spacing: 10) {
                    Face(talk: talk, size: 36)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(talk.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(clock(tale.timeMs)).font(.caption2)
                    }
                }
                .padding(.leading, 6)
                .padding(.trailing, 18)
                .padding(.vertical, 6)
                .glassEffect(.regular, in: .capsule)
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
                Button(said("close"), systemImage: "xmark") { core.leave(page) }.labelStyle(.iconOnly).font(.headline).frame(width: 30, height: 30).buttonStyle(.glass).buttonBorderShape(.circle)
            }
        }
    }
}

/// The answers go to the chat with the author.
private struct Replies: View {
    let contact: Int64
    let tale: Data
    @Binding var text: String
    let typing: FocusState<Bool>.Binding
    @Environment(Core.self) private var core
    @State private var busy = false

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(usualReactions().prefix(6), id: \.self) { emoji in
                    Button { answer(emoji, true) } label: { Text(emoji).font(.title).frame(width: 46, height: 46) }.buttonStyle(.plain).accessibilityLabel("\(said("react")): \(emoji)")
                }
            }
            .padding(.horizontal, 8)
            .glassEffect(.regular, in: .capsule)
            HStack(alignment: .bottom, spacing: 8) {
                TextField(said("story_reply"), text: $text, axis: .vertical).lineLimit(1...4).focused(typing).padding(.horizontal, 20).padding(.vertical, 14).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 25, style: .continuous))
                    .accessibilityIdentifier("story-reply")
                if !text.isBlank {
                    Button(said("send"), systemImage: "arrow.up") { answer(text, false) }.labelStyle(.iconOnly).font(.title3.weight(.bold)).foregroundStyle(Ink.onPrimary).frame(width: 50, height: 50)
                        .glassEffect(.regular.tint(Ink.primary).interactive(), in: .circle).transition(.scale.combined(with: .opacity))
                }
            }
            .buttonStyle(.plain)
            .frame(maxWidth: 640)
        }
        .animation(.leap, value: text.isBlank)
        .disabled(busy)
    }

    private func answer(_ words: String, _ smile: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            if await core.ask({ [contact, tale] in try $0.answerStory(contact: contact, story: tale, words: Words(text: words, marks: []), reaction: smile) }) != nil {
                if !smile, text.hasPrefix(words) { text.removeFirst(words.count) }
                typing.wrappedValue = false
                core.say(said("story_sent"))
            }
            busy = false
        }
    }
}

// MARK: Our own ones

/// Our stories: how to publish one, who sees them, and who has seen each.
struct OwnPage: View {
    @Environment(Core.self) private var core
    @State private var own: [Own] = []
    @State private var readers: Int32?
    @State private var what: Choosing.What?
    @State private var busy = false
    @State private var deleting: Own?

    var body: some View {
        Form {
            Section { Text(said("stories_about")).foregroundStyle(Ink.faint).bare() }
            Section(said("new_story")) {
                row("photo", "photo.on.rectangle") { what = .photo }
                if Camera.here { row("camera", "camera") { what = .camera } }
                row("video", "film", said("story_video_about")) { what = .film }
                row("circle", "video.circle") { core.go(.shoot) }
            }
            .disabled(busy)
            Section { row("audience", "eye", readers.map { said("story_readers", Int($0)) }) { core.go(.audience) } }
            let makings = core.studio.makings.filter { $0.chat == ours() }
            if !makings.isEmpty { Section { ForEach(makings) { Preparing(making: $0).bare() } } }
            if !own.isEmpty { Section(said("own_stories")) { ForEach(own.reversed(), id: \.seq) { published($0) } } }
        }
        .page(said("stories"))
        .animation(.glide, value: own)
        .animation(.glide, value: core.studio.makings.count)
        .modifier(Choosing(chat: ours(), mayVanish: false, what: $what, busy: $busy, send: { file, _ in
            // After what the person has changed about them just before.
            guard let to = await core.inLine({ try $0.whoSees() }) else { return false }
            return await core.ask { try $0.publishPhoto(file: file, to: to) } != nil
        }, film: { clip, _, _ in core.studio.publish(clip) }))
        .task { await core.watch(Core.tales) { try $0.ownStories() } then: { own = $0 } }
        .task { await core.watch(Core.tales) { try $0.readers() } then: { readers = $0 } }
        .sure(said("delete_story_title"), said("delete_story_about"), said("delete"), Binding { deleting != nil } set: { if !$0 { deleting = nil } }) {
            if let seq = deleting?.seq { core.tell { try $0.dropStory(seq: seq) } }
        }
    }

    private func row(_ name: String, _ sign: String, _ more: String? = nil, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(said(name)).foregroundStyle(Color.primary)
                    if let more { Text(more).font(.caption).foregroundStyle(Ink.faint) }
                }
            } icon: {
                Image(systemName: sign).foregroundStyle(Ink.primary)
            }
        }
    }

    /// A tap on the count tells who has seen it.
    private func published(_ story: Own) -> some View {
        HStack(spacing: 14) {
            Button { core.go(.mine(story.seq)) } label: { Thumb(content: story.content, width: 52, height: 72) }.accessibilityLabel("\(said("open_story")): \(story.content.gist)")
            Button { core.go(.viewers(story.seq)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(story.progress).contentTransition(.numericText())
                    Text(clock(story.timeMs)).font(.caption).foregroundStyle(Ink.faint)
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(.rect)
            }
            .disabled(story.seen.isEmpty)
            Button(said("delete_story"), systemImage: "trash") { deleting = story }.labelStyle(.iconOnly).foregroundStyle(Ink.error).frame(width: 44, height: 44)
        }
        // Several buttons in one row: else a tap on any place of it presses all of them.
        .buttonStyle(.plain)
    }
}

/// Our own story the way others see it.
struct MinePage: View {
    let seq: Int64
    @Environment(Core.self) private var core
    @State private var story: Own?

    var body: some View {
        Dark { if let story { Showing(content: story.content) } }
            .safeAreaBar(edge: .bottom) { if story?.content.film != nil { Controls().padding(16) } }
            .task {
                await core.watch(Core.tales) { [seq] in try $0.ownStories().first { $0.seq == seq } } then: { now in
                    story = now
                    if now == nil { core.leave(.mine(seq)) }
                }
            }
    }
}

/// Everybody who has seen a story of ours. A tap opens the chat, and the way back from it leads to the list of chats.
struct ViewersPage: View {
    let seq: Int64
    @Environment(Core.self) private var core
    @State private var story: Own?
    @State private var words = ""

    var body: some View {
        // Hidden or deleted meanwhile: not named.
        let all = (story?.seen ?? []).compactMap { viewer in core.talks?.first { $0.id == viewer.contact }.map { (talk: $0, at: viewer.timeMs) } }
        let found = all.filter { words.isBlank || $0.talk.name.localizedStandardContains(words.trimmed) }
        List {
            Section(story?.progress ?? "") {
                ForEach(found, id: \.talk.id) { talk, at in
                    Button { core.visit(talk.id) } label: {
                        HStack(spacing: 12) {
                            Face(talk: talk, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(talk.title)
                                Text(clock(at)).font(.caption).foregroundStyle(Ink.faint)
                            }
                        }
                    }
                    .foregroundStyle(Color.primary)
                }
            }
        }
        .overlay { if story != nil, found.isEmpty { ContentUnavailableView(said("not_found"), systemImage: "magnifyingglass") } }
        .page(said("stories"))
        .searchable(text: $words, prompt: said("search"))
        .autocorrectionDisabled()
        .task {
            await core.watch(Core.tales) { [seq] in try $0.ownStories().first { $0.seq == seq } } then: { now in
                story = now
                if now == nil { core.leave(.viewers(seq)) }
            }
        }
    }
}

/// A circle for a story: filmed and looked through like in a chat, but it goes only after a look.
struct ShootPage: View {
    @Environment(Core.self) private var core

    var body: some View {
        let take = core.studio.take.flatMap { $0.chat == ours() ? $0 : nil }
        let review = take == nil ? core.studio.reviews[ours()] : nil
        Dark {
            if take == nil, review == nil { Text(said("story_circle_about")).multilineTextAlignment(.center).padding(32).transition(.opacity) }
            Staged(chat: ours())
        }
        .safeAreaBar(edge: .bottom) {
            HStack(spacing: 8) {
                if let take {
                    Recording(take: take, mayVanish: false) { Task { _ = await core.studio.end(.keep) } }.glassEffect(.regular, in: .capsule).transition(.opacity)
                } else if let review {
                    Reviewing(review: review, chat: ours(), mayVanish: false).glassEffect(.regular, in: .capsule).transition(.opacity)
                }
                if take == nil, review?.damaged != true {
                    Button(said(review == nil ? "shoot" : "publish"), systemImage: review == nil ? "video.fill" : "arrow.up") { if review == nil { shoot() } else { publish() } }
                        .labelStyle(.iconOnly).contentTransition(.symbolEffect(.replace)).font(.title2.weight(.bold)).foregroundStyle(review == nil ? Ink.onSignal : Ink.onPrimary).frame(width: 60, height: 60)
                        .glassEffect(.regular.tint(review == nil ? Ink.signal : Ink.primary).interactive(), in: .circle)
                        .buttonStyle(.plain)
                        .disabled(!core.studio.knows(ours()) || review?.busy == true)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityIdentifier("shoot")
                }
            }
            .padding(16)
            .animation(.leap, value: take == nil)
            .animation(.leap, value: review == nil)
        }
        .task { await core.studio.look(ours()) }
        .task(id: core.studio.knows(ours())) { await core.studio.learn(ours()) }
        .onDisappear { core.studio.rest() }
    }

    private func shoot() { if core.mayRecord(circle: true), core.studio.record(ours(), circle: true) { core.studio.take?.locked = true } }

    private func publish() {
        Task { _ = await core.studio.send(ours(), to: nil) }
        core.leave(.shoot)
    }
}

// MARK: Who sees them

private extension Core {
    /// Those who can be chosen: the hidden ones are not in the list, and the core remembers them by itself.
    var people: [Talk] { (talks ?? []).filter { $0.contact?.confirmed == true }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }
}

private extension [Int64] {
    func turned(_ id: Int64) -> [Int64] { contains(id) ? filter { $0 != id } : self + [id] }
}

/// Who sees the stories published from now on.
struct AudiencePage: View {
    @Environment(Core.self) private var core
    @State private var now: Audience?
    @State private var lists: [Roster] = []
    @State private var readers: Int32?

    var body: some View {
        Form {
            Section { Text(said("audience_about")).foregroundStyle(Ink.faint).bare() }
            if let now {
                Section {
                    // Not a picker: that one does not hear a tap on what was chosen a moment ago.
                    ForEach([true, false], id: \.self) { all in
                        Button { keep { $0.all = all } } label: {
                            HStack {
                                Text(said(all ? "all_but" : "only_these")).foregroundStyle(Color.primary)
                                Spacer()
                                if now.all == all { Image(systemName: "checkmark").transition(.scale) }
                            }
                        }
                        .accessibilityAddTraits(now.all == all ? .isSelected : [])
                    }
                } header: { Text(said("show_to")) } footer: { if let readers { Text(said("story_readers", Int(readers))).contentTransition(.numericText()) } }
                Section(said("lists")) {
                    ForEach(lists, id: \.id) { list in
                        HStack {
                            Toggle(isOn: Binding { now.lists.contains(list.id) } set: { _ in keep { $0.lists = $0.lists.turned(list.id) } }) {
                                Text(list.name)
                                Text(said("contact_count", list.people.count))
                            }
                            Button(said("change_list"), systemImage: "pencil") { core.go(.roster(list.id)) }.labelStyle(.iconOnly).buttonStyle(.borderless).frame(width: 44, height: 44).accessibilityLabel("\(said("change_list")): \(list.name)")
                        }
                    }
                    Button(said("new_list"), systemImage: "person.2.badge.plus") { core.go(.roster(nil)) }
                }
                let people = core.people
                if !people.isEmpty {
                    Section {
                        ForEach(people) { one in
                            Toggle(isOn: Binding { now.people.contains(one.id) } set: { _ in keep { $0.people = $0.people.turned(one.id) } }) { Person(talk: one) }
                        }
                    } header: { Text(said("contacts")) } footer: { Text(said("lists_about")) }
                }
            }
        }
        .page(said("audience"))
        .animation(.glide, value: now)
        .animation(.glide, value: lists)
        .animation(.glide, value: readers)
        .task { await core.watch(Core.tales) { try $0.audience() } then: { now = $0 } }
        .task { await core.watch(Core.tales) { try $0.rosters() } then: { lists = $0 } }
        .task { await core.watch(Core.tales) { try $0.readers() } then: { readers = $0 } }
    }

    /// One after the other, and each on top of what is there: a second tap may come before the first has been read back.
    private func keep(_ change: @escaping @Sendable (inout Audience) -> Void) {
        Task {
            _ = await core.inLine { s in
                var now = try s.audience()
                change(&now)
                try s.setAudience(now: now)
            }
        }
    }
}

private struct Person: View {
    let talk: Talk

    var body: some View {
        HStack(spacing: 12) {
            Face(talk: talk, size: 34, dot: false)
            Text(talk.title)
        }
    }
}

/// The name and the people of one list.
struct RosterPage: View {
    let id: Int64?
    @Environment(Core.self) private var core
    @State private var name = ""
    @State private var chosen: [Int64] = []
    @State private var ready = false
    @State private var busy = false
    @State private var saved = false
    @State private var here = false
    @State private var asked = false

    var body: some View {
        Form {
            if ready {
                Section { TextField(said("list_name"), text: $name).accessibilityIdentifier("list-name") }
                Section(said("contacts")) {
                    ForEach(core.people) { one in Toggle(isOn: Binding { chosen.contains(one.id) } set: { _ in chosen = chosen.turned(one.id) }) { Person(talk: one) } }
                    if core.people.isEmpty { Text(said("nobody")).foregroundStyle(Ink.faint) }
                }
                Main(said("save"), busy: busy, enabled: !name.isBlank) { save() }.bare()
                if let id {
                    Section { Button(said("delete_list"), systemImage: "trash", role: .destructive) { asked = true }.tint(Ink.error) }
                        .sure(said("delete_list"), said("delete_list_about"), said("delete"), $asked) {
                            core.leave(.roster(id))
                            Task { _ = await core.inLine { try $0.dropRoster(roster: id) } }
                        }
                }
            }
        }
        // What is changed now would not be saved with the rest.
        .disabled(busy)
        .page(said(id == nil ? "new_list" : "change_list"))
        .task {
            guard !ready else { return }
            // After a change that is still being saved.
            if let id {
                // Not read, it must not be saved empty.
                guard let all = await core.inLine({ try $0.rosters() }) else { return }
                guard let old = all.first(where: { $0.id == id }) else { return core.leave(.roster(id)) }
                (name, chosen) = (old.name, old.people)
            }
            ready = true
        }
        // Saved under another page, it has nothing more to do here: a second press would make a second list.
        .onAppear {
            here = true
            if saved { core.leave(.roster(id)) }
        }
        .onDisappear { here = false }
    }

    /// Saved even if the person leaves at once: somebody may have been taken out of those who see the stories.
    private func save() {
        busy = true
        Task { [name, chosen] in
            let done = await core.inLine { [id] in try $0.putRoster(roster: id, name: name, people: chosen) }
            saved = done != nil
            // Another one like this may have been opened over it meanwhile.
            if saved, here { core.leave(.roster(id)) }
            busy = saved
        }
    }
}
