import AVFoundation
import Foundation
import IPodCore

/// Runs the machine on its own thread and hands results to the main thread.
final class Emulator {
    enum State: Equatable { case stopped, starting, running, failed(String) }

    // Called on the main thread.
    var onState: ((State) -> Void)?
    var onFrame: (([UInt16]) -> Void)?
    var onBacklight: ((Bool) -> Void)?
    /// How the iPod is put together, asked for at each start.
    struct Plan { let configuration: Machine.Configuration, firmware: FirmwareImage, disk: DiskImage, saved: URL? }

    private(set) var state = State.stopped { didSet { if state != oldValue { onState?(state) } } }

    private let lock = NSLock()
    private var commands: [(inout WheelInput, Machine, Double) -> Void] = []
    private var generation = 0
    private var paused = false
    private var keepIn: URL?
    private var kept: ((Bool) -> Void)?
    /// Held by a running machine, so a new one never shares the disk with it.
    private let busy = NSLock()
    private let sound = Sound()
    private var activity: NSObjectProtocol?

    /// From 0 to 1.
    var volume: Double { get { sound.volume } set { sound.volume = newValue } }

    func start(_ plan: @escaping () throws -> Plan) {
        stop()
        state = .starting
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiatedAllowingIdleSystemSleep], reason: "Running the iPod")
        lock.lock(); let run = generation; paused = false; lock.unlock()
        let thread = Thread { [weak self] in self?.loop(run, plan) }
        thread.name = "iPod"
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    func stop() {
        lock.lock(); generation += 1; commands = []; lock.unlock()
        if let a = activity { ProcessInfo.processInfo.endActivity(a); activity = nil }
        sound.stop()
        state = .stopped
    }

    /// Stops and writes the iPod's state to `file`, to continue from there next time.
    func suspend(to file: URL, then done: @escaping (Bool) -> Void) {
        guard state == .running || state == .starting else { stop(); done(false); return }
        lock.lock(); keepIn = file; kept = done; lock.unlock()
        stop()
    }

    func setPaused(_ p: Bool) {
        lock.lock(); paused = p; lock.unlock()
        if p { sound.stop() }
    }

    /// Input reaches the wheel through the same path as the tests use.
    func input(_ body: @escaping (inout WheelInput, Double) -> Void) { send { i, _, now in body(&i, now) } }
    func setHold(_ on: Bool) { send { _, m, _ in m.gpio.holdSwitch = on } }

    private func send(_ c: @escaping (inout WheelInput, Machine, Double) -> Void) {
        lock.lock(); commands.append(c); lock.unlock()
    }

    private func publish(_ run: Int, _ body: @escaping (Emulator) -> Void) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.lock.lock(); let current = self.generation == run; self.lock.unlock()
            if current { body(self) }
        }
    }

    private static var clock: Int {
        let now = Date()
        return Int(now.timeIntervalSince1970) + TimeZone.current.secondsFromGMT(for: now)
    }

    private func assemble(_ p: Plan) -> Machine {
        var c = p.configuration
        c.localTime = Self.clock
        let m = Machine(configuration: c, disk: p.disk)
        let sound = sound
        m.audio.onFrame = { sound.push($0) }
        m.audio.onClicker = { sound.click($0) }
        return m
    }

    /// Saved states are used once. A state that no longer fits its disk could damage it.
    private func resume(_ p: Plan) -> Machine? {
        guard let file = p.saved, let packed = try? Data(contentsOf: file) else { return nil }
        try? FileManager.default.removeItem(at: file)
        guard let data = try? (packed as NSData).decompressed(using: .lzfse) as Data else { return nil }
        let m = assemble(p)
        return (try? m.restore(data, clock: Self.clock)) == nil ? nil : m
    }

    private func finish(_ m: Machine) {
        lock.lock(); let file = keepIn, done = kept; keepIn = nil; kept = nil; lock.unlock()
        guard let file, let done else { return }
        // Nothing stays pressed while the iPod is put away.
        m.wheel.release([.select, .menu, .next, .previous, .play]); m.wheel.lift()
        m.run(milliseconds: 60)
        let ok = (try? (m.save(clock: Self.clock) as NSData).compressed(using: .lzfse).write(to: file, options: .atomic)) != nil
        DispatchQueue.main.async { done(ok) }
    }

    private func loop(_ run: Int, _ make: () throws -> Plan) {
        busy.lock()
        defer { busy.unlock() }
        do {
            let plan = try make()
            var machine: Machine
            if let m = resume(plan) { machine = m } else { machine = assemble(plan); try machine.boot(plan.firmware) }
            var wheel = WheelInput()
            var frame = 0, light = false, started = false
            var clock = DispatchTime.now().uptimeNanoseconds, target = machine.microseconds
            while true {
                lock.lock()
                let live = generation == run, hold = paused, pending = commands
                commands = []
                lock.unlock()
                guard live else { finish(machine); return }
                let host = Double(DispatchTime.now().uptimeNanoseconds) / 1e6
                for c in pending { c(&wheel, machine, host) }
                for a in wheel.advance(to: host) { machine.wheel.apply(a) }
                if hold {
                    Thread.sleep(forTimeInterval: 0.02)
                    clock = DispatchTime.now().uptimeNanoseconds; target = machine.microseconds
                    continue
                }
                machine.run(milliseconds: 4)

                if machine.wheel.resetRequested {
                    // Menu and Select were held. Whatever is still down stays down.
                    let held = wheel.pressed
                    let hold = machine.gpio.holdSwitch
                    machine = assemble(plan)
                    try machine.boot(plan.firmware)
                    machine.gpio.holdSwitch = hold
                    if !held.isEmpty { wheel.releaseAll(); _ = wheel.advance(to: host) }
                    frame = 0; started = false; light = false
                    clock = DispatchTime.now().uptimeNanoseconds; target = machine.microseconds
                    publish(run) { $0.state = .starting }
                    continue
                }
                if machine.video.frameCount != frame {
                    frame = machine.video.frameCount
                    let panel = machine.video.panel
                    publish(run) { $0.onFrame?(panel) }
                    if !started {
                        started = true
                        sound.start()
                        clock = DispatchTime.now().uptimeNanoseconds; target = machine.microseconds
                        publish(run) { $0.state = .running }
                    }
                }
                if machine.gpio.backlight != light {
                    light = machine.gpio.backlight
                    let on = light
                    publish(run) { $0.onBacklight?(on) }
                }
                // Starting up runs as fast as the Mac allows. After that, keep to real time.
                guard started else { continue }
                let real = (DispatchTime.now().uptimeNanoseconds - clock) / 1000
                let emulated = machine.microseconds - target
                if emulated > real { Thread.sleep(forTimeInterval: Double(emulated - real) / 1e6) }
                else if real - emulated > 200_000 { // fell behind, so do not rush to catch up
                    clock = DispatchTime.now().uptimeNanoseconds; target = machine.microseconds
                }
            }
        } catch {
            lock.lock(); let done = kept; keepIn = nil; kept = nil; lock.unlock()
            if let done { DispatchQueue.main.async { done(false) } }
            let text = (error as? LocalizedError)?.errorDescription ?? "\(error)"
            publish(run) { $0.state = .failed(text) }
        }
    }
}

/// Plays the codec's samples and the clicker through the Mac's output.
final class Sound {
    private let engine = AVAudioEngine()
    private let lock = NSLock()
    private var ring = [UInt32](repeating: 0, count: 32768)
    private var head = 0, tail = 0, primed = false
    private var tone = 0.0, toneLeft = 0, phase = 0.0
    private var attached = false
    var volume: Double {
        get { lock.lock(); defer { lock.unlock() }; return Double(gain) }
        set { lock.lock(); gain = Float(min(1, max(0, newValue))); lock.unlock() }
    }
    private var gain: Float = 1

    func push(_ frame: UInt32) {
        lock.lock()
        ring[head & 32767] = frame
        head += 1
        if head - tail > 8820 { tail = head - 4410 } // stay within 200 ms of the machine
        lock.unlock()
    }

    func click(_ hertz: Double) {
        guard hertz > 0 else { return }
        lock.lock(); tone = min(hertz, 8000); toneLeft = 130; phase = 0; lock.unlock() // about 3 ms
    }

    func start() {
        if !attached {
            attached = true
            let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
            let node = AVAudioSourceNode(format: format) { [unowned self] _, _, count, buffers in
                self.fill(UnsafeMutableAudioBufferListPointer(buffers), Int(count))
                return noErr
            }
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        lock.lock(); tail = head; primed = false; lock.unlock()
        try? engine.start()
    }

    func stop() { engine.pause() }

    private func fill(_ out: UnsafeMutableAudioBufferListPointer, _ count: Int) {
        guard out.count == 2, let left = out[0].mData?.assumingMemoryBound(to: Float.self),
              let right = out[1].mData?.assumingMemoryBound(to: Float.self) else { return }
        lock.lock()
        defer { lock.unlock() }
        if !primed && head - tail >= 2205 { primed = true }
        for i in 0..<count {
            var l: Float = 0, r: Float = 0
            if primed {
                if tail < head {
                    let v = ring[tail & 32767]
                    tail += 1
                    l = Float(Int16(truncatingIfNeeded: v)) / 32768
                    r = Float(Int16(truncatingIfNeeded: v >> 16)) / 32768
                } else { primed = false }
            }
            if toneLeft > 0 {
                toneLeft -= 1
                phase += tone / 44100
                let s: Float = phase.truncatingRemainder(dividingBy: 1) < 0.5 ? 0.12 : -0.12
                l += s; r += s
            }
            left[i] = l * gain
            right[i] = r * gain
        }
    }
}
