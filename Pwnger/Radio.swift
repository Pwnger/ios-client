import CoreBluetooth
import SwiftUI
import Synchronization

/// The same service as in the other clients. Nothing changes them: Apple has not marked the type as safe to share.
private nonisolated(unsafe) let service = CBUUID(string: "8D0C41F7-53B2-4E6A-9B1E-F02C77A6D354")
/// What an iPhone answers with its name and its channel: iOS lets no program put them on the air.
private nonisolated(unsafe) let about = CBUUID(string: "8D0C41F9-53B2-4E6A-9B1E-F02C77A6D354")

/// The name of a device for now, and the channel it takes calls on.
nonisolated struct Call: Equatable {
    let name: UInt64
    let psm: UInt16

    init(name: UInt64, psm: UInt16) { (self.name, self.psm) = (name, psm) }

    init?(_ raw: Data?) {
        guard let raw, raw.count == 10 else { return nil }
        self.init(name: raw.prefix(8).reduce(0) { $0 << 8 | UInt64($1) }, psm: raw.suffix(2).reduce(0) { $0 << 8 | UInt16($1) })
    }

    var raw: Data { withUnsafeBytes(of: name.bigEndian) { Data($0) } + withUnsafeBytes(of: psm.bigEndian) { Data($0) } }
}

/// Exchange with the devices nearby over Bluetooth, in the order of the core's `crates/bluetooth`. Android and Linux are heard by
/// what they put on the air, another iPhone has to be asked. Everything here happens on `queue`.
/// shortcut: a Mac and a Windows computer only call, and they do not hear an iPhone yet: let them ask it in the same way.
nonisolated final class Radio: NSObject, @unchecked Sendable {
    /// How long we try to get through to somebody, in seconds.
    private static let patience = 20
    /// So many people are answered at once: a crowd must not take all the memory.
    private static let guests = 3
    /// How long the answer of an iPhone is good for, in seconds (its name lives longer), and when one that gave none is asked again.
    private static let (holds, rests) = (Duration.seconds(300), Duration.seconds(30))

    private let queue = DispatchQueue(label: "pwnger.bluetooth")
    private let session: Session
    private var ears: CBCentralManager?
    private var voice: CBPeripheralManager?
    /// What we are on the air with. The channel goes together with the name: it would give away who has taken a new one.
    private var own: Call?
    /// A channel has been asked for, and the system has not named it yet.
    private var awaiting = false
    private var asked: [UUID: (call: Call?, until: ContinuousClock.Instant)] = [:]
    /// Whom we are calling: one at a time. `talks` — the channel is open.
    private var called: (device: CBPeripheral, call: Call?, talks: Bool)?
    private var limit = 0
    private var talks = 0
    private var over = false
    /// The same for the threads of the exchanges.
    private let ended = Atomic(false)

    /// The person has not allowed it.
    private let barred: @Sendable () -> Void

    init(_ session: Session, barred: @escaping @Sendable () -> Void) {
        (self.session, self.barred) = (session, barred)
        super.init()
        queue.async { [self] in
            // The first of them makes the system ask the person.
            ears = CBCentralManager(delegate: self, queue: queue)
            voice = CBPeripheralManager(delegate: self, queue: queue)
        }
        watch()
    }

    static var refused: Bool { CBManager.authorization == .denied || CBManager.authorization == .restricted }

    func stop() {
        ended.store(true, ordering: .relaxed)
        queue.async { [self] in
            over = true
            ears?.stopScan()
            if let called { ears?.cancelPeripheralConnection(called.device) }
            quiet()
            (ears, voice, called) = (nil, nil, nil)
        }
    }

    /// Takes a new name when it is time for it. An exchange is not broken off for that.
    private func watch() {
        queue.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self, !over else { return }
            if stale, let voice, voice.state == .poweredOn {
                if talks == 0, called == nil {
                    publish()
                } else {
                    voice.stopAdvertising()
                }
            }
            watch()
        }
    }

    /// We are on the air with a name that is over, or with none. Until there is a new one nobody is talked to: they would learn that both
    /// are ours.
    private var stale: Bool { own == nil || (try? session.nearbyName()) != own?.name }

    private func publish() {
        guard !over, !awaiting, let voice else { return }
        quiet()
        awaiting = true
        voice.publishL2CAPChannel(withEncryption: false)
    }

    private func quiet() {
        voice?.stopAdvertising()
        voice?.removeAllServices()
        if let own { voice?.unpublishL2CAPChannel(own.psm) }
        own = nil
    }

    private func listen() {
        guard !over, called == nil, let ears, ears.state == .poweredOn else { return }
        // Everyone: Apple says nothing of finding by a service that is only in the service data.
        ears.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
    }

    private func call(_ device: CBPeripheral, _ call: Call?) {
        guard let ears else { return }
        // Listening to everybody takes the air and the battery, and nobody else is called meanwhile.
        ears.stopScan()
        called = (device, call, false)
        limit += 1
        ears.connect(device)
        // The system itself would try for ever.
        queue.asyncAfter(deadline: .now() + .seconds(Self.patience)) { [weak self, limit] in
            if let self, limit == self.limit, called?.talks == false { hangUp() }
        }
    }

    private func hangUp() {
        if let called { ears?.cancelPeripheralConnection(called.device) }
        called = nil
        listen()
    }

    private func open() {
        guard let (device, call, _) = called, let call else { return hangUp() }
        device.openL2CAPChannel(call.psm)
    }

    /// An exchange on a thread of its own: the streams of a channel want one with a run loop.
    private func talk(_ channel: CBL2CAPChannel, first: Bool, then: @escaping @Sendable () -> Void) {
        talks += 1
        let line = Line(channel: channel)
        Thread.detachNewThread { [self] in
            if let from = line.channel.inputStream, let to = line.channel.outputStream { _ = Self.meet(session, from, to, first: first) { self.ended.load(ordering: .relaxed) } }
            queue.async { [self] in
                _ = line
                talks -= 1
                then()
            }
        }
    }

    /// Only one thread at a time has it.
    private struct Line: @unchecked Sendable { let channel: CBL2CAPChannel }

    /// Carries an exchange of the core over two streams: it needs an ordinary socket. Blocks until both sides have all.
    static func meet(_ session: Session, _ from: InputStream, _ to: OutputStream, first: Bool, until over: () -> Bool = { false }) -> Exchanged? {
        var ends: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &ends) == 0 else { return nil }
        let (ours, core) = (ends[0], ends[1])
        defer { close(ours) }
        var yes: Int32 = 1
        setsockopt(ours, SOL_SOCKET, SO_NOSIGPIPE, &yes, socklen_t(MemoryLayout<Int32>.size))
        _ = fcntl(ours, F_SETFL, O_NONBLOCK)
        let done = Mutex<(at: ContinuousClock.Instant, got: Exchanged?)?>(nil)
        let all = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .utility).async {
            let got = try? session.exchange(socket: core, initiator: first)
            close(core)
            done.withLock { $0 = (.now, got) }
            all.signal()
        }
        // Our goodbye may still be on its way: hanging up at once would cut it off.
        carry(from, to, ours) { over() || done.withLock { $0.map { $0.at.duration(to: .now) > .seconds(3) } ?? false } }
        // They have hung up: the core must not wait for them.
        shutdown(ours, SHUT_RDWR)
        all.wait()
        return done.withLock { $0?.got }
    }

    /// Neither side is ever waited for: a blocking read of such a stream is documented nowhere.
    private static func carry(_ from: InputStream, _ to: OutputStream, _ socket: Int32, until over: () -> Bool) {
        func ended(_ s: Stream) -> Bool { [.atEnd, .closed, .error].contains(s.streamStatus) }
        for end in [from, to] {
            end.schedule(in: .current, forMode: .default)
            end.open()
        }
        defer { for end in [from, to] { end.close() } }
        var (inward, outward, part, silent) = ([UInt8](), [UInt8](), [UInt8](repeating: 0, count: 4096), false)
        while !over(), !ended(to) {
            var moved = false
            if inward.isEmpty {
                if from.hasBytesAvailable {
                    // Nothing where something was promised is the end.
                    let n = from.read(&part, maxLength: part.count)
                    guard n > 0 else { return }
                    inward = Array(part[..<n])
                } else if ended(from) { return }
            }
            if !inward.isEmpty {
                let n = send(socket, inward, inward.count, 0)
                if n > 0 {
                    inward.removeFirst(n)
                    moved = true
                } else if errno != EAGAIN, errno != EINTR {
                    // The exchange is over: nobody needs the rest.
                    inward = []
                }
            }
            if outward.isEmpty, !silent {
                let n = recv(socket, &part, part.count, 0)
                if n > 0 { outward = Array(part[..<n]) } else if n == 0 || (errno != EAGAIN && errno != EINTR) { silent = true }
            }
            if !outward.isEmpty, to.hasSpaceAvailable {
                let n = to.write(outward, maxLength: outward.count)
                guard n >= 0 else { return }
                outward.removeFirst(n)
                moved = moved || n > 0
            }
            // shortcut: what we send waits up to 10 ms, for the run loop does not see the socket. A source of its own would.
            if !moved, !RunLoop.current.run(mode: .default, before: .now + 0.01) { Thread.sleep(forTimeInterval: 0.01) }
        }
    }
}

extension Radio: CBCentralManagerDelegate, CBPeripheralDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        // Switched off, it has forgotten everybody.
        if central.state != .poweredOn { called = nil }
        listen()
    }

    func centralManager(_ central: CBCentralManager, didDiscover device: CBPeripheral, advertisementData data: [String: Any], rssi: NSNumber) {
        guard !over, called == nil, talks == 0, data[CBAdvertisementDataIsConnectable] as? Bool != false else { return }
        if let call = Call((data[CBAdvertisementDataServiceDataKey] as? [CBUUID: Data])?[service]) {
            if !stale, session.hears(peer: call.name) { self.call(device, call) }
        } else if (data[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID])?.contains(service) == true {
            if let (call, until) = asked[device.identifier], until > .now {
                if let call, !stale, session.hears(peer: call.name) { self.call(device, call) }
            } else if !stale {
                if asked.count > 256 { asked = [:] }
                // Until it answers: one at the edge of hearing would take all the time.
                asked[device.identifier] = (nil, .now + Self.rests)
                self.call(device, nil)
            }
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect device: CBPeripheral) {
        guard device == called?.device else { return }
        guard !stale else { return hangUp() }
        device.delegate = self
        if called?.call == nil { device.discoverServices([service]) } else { open() }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect device: CBPeripheral, error: (any Error)?) { gone(device) }
    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral device: CBPeripheral, error: (any Error)?) { gone(device) }

    /// While we talk, the thread of the talk sees it by itself.
    private func gone(_ device: CBPeripheral) { if device == called?.device, called?.talks == false { hangUp() } }

    func peripheral(_ device: CBPeripheral, didDiscoverServices error: (any Error)?) {
        guard device == called?.device else { return }
        if let ours = device.services?.first(where: { $0.uuid == service }) { device.discoverCharacteristics([about], for: ours) } else { hangUp() }
    }

    func peripheral(_ device: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: (any Error)?) {
        guard device == called?.device else { return }
        if let card = service.characteristics?.first(where: { $0.uuid == about }) { device.readValue(for: card) } else { hangUp() }
    }

    func peripheral(_ device: CBPeripheral, didUpdateValueFor card: CBCharacteristic, error: (any Error)?) {
        guard device == called?.device, called?.talks == false else { return }
        // It may be taking a new name just now: asked again in half a minute.
        guard error == nil, !stale else { return hangUp() }
        guard let call = Call(card.value) else {
            // Somebody else with our service.
            asked[device.identifier] = (nil, .now + Self.holds)
            return hangUp()
        }
        asked[device.identifier] = (call, .now + Self.holds)
        called?.call = call
        if session.hears(peer: call.name) { open() } else { hangUp() }
    }

    func peripheral(_ device: CBPeripheral, didOpen channel: CBL2CAPChannel?, error: (any Error)?) {
        guard device == called?.device else { return }
        guard let channel else {
            asked[device.identifier] = nil
            return hangUp()
        }
        guard !stale else { return hangUp() }
        called?.talks = true
        talk(channel, first: true) { [weak self, who = device.identifier] in if let self, called?.device.identifier == who { hangUp() } }
    }
}

extension Radio: CBPeripheralManagerDelegate {
    func peripheralManagerDidUpdateState(_ air: CBPeripheralManager) {
        if air.state == .poweredOn { if own == nil { publish() } } else { (own, awaiting) = (nil, false) }
        if air.state == .unauthorized, !over { barred() }
    }

    func peripheralManager(_ air: CBPeripheralManager, didPublishL2CAPChannel psm: CBL2CAPPSM, error: (any Error)?) {
        awaiting = false
        guard error == nil else { return }
        guard !over, own == nil, let name = try? session.nearbyName() else { return air.unpublishL2CAPChannel(psm) }
        own = Call(name: name, psm: psm)
        let card = CBMutableCharacteristic(type: about, properties: .read, value: nil, permissions: .readable)
        let ours = CBMutableService(type: service, primary: true)
        ours.characteristics = [card]
        air.add(ours)
        air.startAdvertising([CBAdvertisementDataServiceUUIDsKey: [service]])
    }

    // Nobody would hear us or learn our name: the watch tries again.
    func peripheralManager(_ air: CBPeripheralManager, didAdd service: CBService, error: (any Error)?) { if error != nil { quiet() } }
    func peripheralManagerDidStartAdvertising(_ air: CBPeripheralManager, error: (any Error)?) { if error != nil { quiet() } }

    func peripheralManager(_ air: CBPeripheralManager, didReceiveRead request: CBATTRequest) {
        guard !stale, let raw = own?.raw, request.offset <= raw.count else { return air.respond(to: request, withResult: .invalidOffset) }
        request.value = raw.dropFirst(request.offset)
        air.respond(to: request, withResult: .success)
    }

    func peripheralManager(_ air: CBPeripheralManager, didOpen channel: CBL2CAPChannel?, error: (any Error)?) {
        // Dropped, a channel closes.
        guard let channel, !over, !stale, channel.psm == own?.psm, talks < Self.guests else { return }
        talk(channel, first: false) {}
    }
}

/// Messages without the internet: with people nearby, or carried in a file.
struct NearbyPage: View {
    @Environment(Core.self) private var core
    @State private var lent: URL?
    @State private var choosing = false

    var body: some View {
        Form {
            Section { Text(said("nearby_about")).foregroundStyle(Ink.faint).bare() }
            Section {
                Toggle(isOn: Binding { core.status?.offline == true } set: { on in
                    // Forbidden once, it is allowed only in the settings of the phone.
                    if on, Radio.refused { core.say(said("nearby_refused")) } else { core.tell { try $0.setOffline(on: on) } }
                }) { line("nearby_exchange", "nearby_exchange_about", "dot.radiowaves.left.and.right") }
                Toggle(isOn: Binding { core.status?.share == true } set: { on in core.tell { try $0.setShare(on: on) } }) { line("share_net", "share_net_about", "globe") }
            }
            .disabled(core.status == nil)
            Section {
                Button(said("save_bundle"), systemImage: "square.and.arrow.up") { 
                    Task {
                        let new = await core.lendBundle()
                        lent = Core.first(lent, new)
                    }
                 }
                Button(said("open_bundle"), systemImage: "square.and.arrow.down") { choosing = true }
            } header: {
                Text(said("by_file"))
            } footer: {
                Text(said("by_file_about"))
            }
        }
        .page(said("nearby"))
        .modifier(Saving(file: $lent, done: "bundle_saved"))
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.data]) { if let file = try? $0.get() { Task { await core.take(bundle: Gift(file)) } } }
    }

    private func line(_ title: String, _ more: String, _ sign: String) -> some View {
        Label {
            VStack(alignment: .leading) {
                Text(said(title))
                Text(said(more)).font(.caption).foregroundStyle(Ink.faint)
            }
        } icon: {
            Image(systemName: sign).foregroundStyle(Ink.primary)
        }
    }
}

/// Keeps the radio on for as long as the database is open and the person wants it.
struct OnAir: ViewModifier {
    @Environment(Core.self) private var core

    func body(content: Self.Content) -> some View {
        // Begun anew after each absence: nothing is promised about what the system brings back.
        content.task(id: core.status?.offline == true && !core.gone) {
            guard core.status?.offline == true, !core.gone, let session = core.session else { return }
            // Nobody would know otherwise why no one is ever near.
            @MainActor @Sendable func off() {
                core.say(said("nearby_refused"))
                core.tell { try $0.setOffline(on: false) }
            }
            guard !Radio.refused else { return off() }
            let radio = Radio(session) { Task { @MainActor in if core.session === session, core.status?.offline == true { off() } } }
            while (try? await Task.sleep(for: .seconds(86_400))) != nil {}
            radio.stop()
        }
    }
}
