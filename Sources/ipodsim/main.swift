import Foundation
import IPodCore

setvbuf(stdout, nil, _IOLBF, 0)
func die(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }
func hex<S: StringProtocol>(_ s: S) -> UInt32 { UInt32(s.hasPrefix("0x") ? String(s.dropFirst(2)) : String(s), radix: 16) ?? 0 }
func h(_ v: UInt32) -> String { String(v, radix: 16) }

let usage = """
usage:
  ipodsim info <firmware>
  ipodsim create-disk <firmware> <disk image> [5G|5.5G]
  ipodsim drive <firmware> <disk image> [5G|5.5G]   take commands from another program
  ipodsim run <firmware> <disk image> [options]
    --seconds N          emulated time to run (default 10)
    --wall N             stop after N seconds of real time (default 120)
    --mips N             instructions per microsecond for each core (default 40)
    --model 5G|5.5G      which iPod to be (default 5.5G)
    --memory 32|64       megabytes of SDRAM
    --shot T:FILE        write the screen to a PNG at T seconds; repeatable
    --at T:EVENT         input at T seconds; repeatable. EVENT is menu, play,
                         next, previous, select, scroll+N or scroll-N.
                         menu+2 holds for two seconds, menu&select holds both,
                         hold and unhold move the switch, down and up (or
                         down+2) act as arrow keys, pad-90 as a trackpad
    --watch A-B          log device accesses in a physical address range
    --break A,B          log arrivals at program counters
    --recent N           print the last N program counters of each core
    --dump A:N           print N words of memory at the end
    --log LIST           any of ata,video,dma,i2c,mmio
    --save FILE          write the machine's state at the end
    --load FILE          continue from a saved state instead of starting up
    --wav FILE           save the audio sent to the codec
"""

let args = Array(CommandLine.arguments.dropFirst())
guard let verb = args.first, args.count >= 2 else { die(usage) }
let firmware: FirmwareImage
do { firmware = try FirmwareImage(path: args[1]) } catch { die("\(error)") }

if verb == "info" {
    for e in firmware.entries {
        let ok = (try? firmware.payload(e.name)) != nil
        print("\(e.name)  offset 0x\(String(e.offset, radix: 16))  payload 0x\(String(e.payload, radix: 16))  length 0x\(String(e.length, radix: 16))  entry 0x\(h(e.entryOffset))  checksum 0x\(h(e.checksum)) \(ok ? "ok" : "not matched")")
    }
    exit(0)
}
guard args.count >= 3 else { die(usage) }
if verb == "create-disk" {
    do { try DiskImage.create(path: args[2], firmware: firmware.data, blockSize: (args.count > 3 ? Model(rawValue: args[3]) : nil)?.sectorSize ?? 2048) } catch { die("\(error)") }
    print("created \(args[2])")
    exit(0)
}
if verb == "drive" {
    print(driveHelp)
    var c = Machine.Configuration()
    if args.count > 3, let m = Model(rawValue: args[3]) { c.identity.modelNumber = m.modelNumber; c.identity.hardwareVersion = m.hardwareVersion }
    do { try drive(firmware, args[2], c) } catch { die("\(error)") }
    exit(0)
}
guard verb == "run" else { die(usage) }

var seconds = 10.0, wall = 120.0, config = Machine.Configuration()
var shots: [(Double, String)] = [], inputs: [(Double, String)] = []
var watch: [ClosedRange<UInt32>] = [], breaks: Set<UInt32> = [], logs: Set<String> = [], wav: String?
var save: String?, load: String?
var recent = 0, dumps: [(UInt32, Int)] = [], limit = 2000
var i = 3
while i < args.count {
    guard i + 1 < args.count else { die(usage) }
    let v = args[i + 1]
    func timed() -> (Double, String) {
        let p = v.split(separator: ":", maxSplits: 1)
        guard p.count == 2, let t = Double(p[0]) else { die("bad value for \(args[i]): \(v)") }
        return (t, String(p[1]))
    }
    switch args[i] {
    case "--seconds": seconds = Double(v) ?? seconds
    case "--wall": wall = Double(v) ?? wall
    case "--mips": config.ticksPerMicrosecond = UInt64(v) ?? 40
    case "--memory": config.memoryMegabytes = Int(v) ?? 32
    case "--model":
        guard let m = Model(rawValue: v) else { die("unknown model \(v)") }
        config.identity.modelNumber = m.modelNumber; config.identity.hardwareVersion = m.hardwareVersion
    case "--fiq-mask": config.fiqMask = hex(v)
    case "--shot": shots.append(timed())
    case "--at": inputs.append(timed())
    case "--watch":
        let p = v.split(separator: "-")
        watch.append(hex(p[0])...hex(p[p.count - 1]))
    case "--limit": limit = Int(v) ?? limit
    case "--break": breaks = Set(v.split(separator: ",").map { hex($0) })
    case "--log": logs = Set(v.split(separator: ",").map(String.init))
    case "--recent": recent = Int(v) ?? 0
    case "--dump":
        let p = v.split(separator: ":")
        dumps.append((hex(p[0]), p.count > 1 ? Int(p[1]) ?? 16 : 16))
    case "--wav": wav = v
    case "--save": save = v
    case "--load": load = v
    default: die("unknown option \(args[i])\n" + usage)
    }
    i += 2
}

let machine: Machine
do {
    machine = Machine(configuration: config, disk: try DiskImage(path: args[2]))
    if let load { try machine.restore(Data(contentsOf: URL(fileURLWithPath: load)), clock: Int(Date().timeIntervalSince1970)) } else { try machine.boot(firmware) }
} catch { die("\(error)") }
let trace = machine.trace
if !logs.isEmpty || !watch.isEmpty || !breaks.isEmpty { trace.log = { print($0) } }
trace.logATA = logs.contains("ata"); trace.logVideo = logs.contains("video"); trace.logDMA = logs.contains("dma")
trace.logI2C = logs.contains("i2c"); trace.logMMIO = logs.contains("mmio")
trace.watch = watch; trace.watchLimit = limit; trace.breakLimit = limit
trace.breakpoints = breaks
trace.recentLimit = recent
var samples: [UInt32] = []
if wav != nil { machine.audio.onFrame = { samples.append($0) } }

// Expand scripted input into press, release and wheel steps.
let names: [String: WheelButtons] = ["menu": .menu, "play": .play, "next": .next, "previous": .previous, "select": .select]
var actions: [(Double, () -> Void)] = []
var wheel = 0
var input = WheelInput()
for (t, e) in inputs {
    if let b = names[e] {
        actions.append((t, { machine.wheel.press(b) }))
        actions.append((t + 0.12, { machine.wheel.release(b) }))
    } else if e == "hold" || e == "unhold" {
        actions.append((t, { machine.gpio.holdSwitch = e == "hold" }))
    } else if let plus = e.firstIndex(of: "+"), let s = Double(e[e.index(after: plus)...]), e[..<plus].split(separator: "&").allSatisfy({ names[String($0)] != nil }) {
        let b = e[..<plus].split(separator: "&").reduce(into: WheelButtons()) { $0.insert(names[String($1)]!) }
        actions.append((t, { machine.wheel.press(b) }))
        actions.append((t + s, { machine.wheel.release(b) }))
    } else if e.hasPrefix("down") || e.hasPrefix("up") {
        let d: WheelInput.Direction = e.hasPrefix("down") ? .down : .up
        let s = e.firstIndex(of: "+").flatMap { Double(e[e.index(after: $0)...]) } ?? 0.05
        actions.append((t, { input.startTurning(d, at: Double(machine.microseconds) / 1000) }))
        actions.append((t + s, { input.stopTurning(d) }))
    } else if e.hasPrefix("pad"), let points = Double(e.dropFirst(3)) {
        for k in 0..<16 { actions.append((t + Double(k) * 0.016, { input.scroll(points: points / 16, momentum: false) })) }
    } else if e.hasPrefix("scroll"), let n = Int(e.dropFirst(6)), n != 0 {
        actions.append((t, { machine.wheel.touch(position: wheel) }))
        for k in 1...abs(n) { actions.append((t + Double(k) * 0.012, { wheel += n.signum(); machine.wheel.touch(position: wheel) })) }
        actions.append((t + Double(abs(n) + 2) * 0.012, { machine.wheel.lift() }))
    } else { die("unknown input \(e)") }
}
for (t, file) in shots {
    actions.append((t, {
        let panel = machine.video.panel
        let png = PNG.encode(rgb565: panel, width: BCM2722.width, height: BCM2722.height)
        let saved = FileManager.default.createFile(atPath: file, contents: Data(png))
        print("\(saved ? "" : "NOT SAVED ")\(file): \(panel.filter { $0 != 0 }.count) lit pixels, \(Set(panel).count) colors, frame \(machine.video.frameCount)")
    }))
}
actions.sort { $0.0 < $1.0 }

let begin = Date()
func advance(to t: Double) -> Bool {
    while Double(machine.microseconds) < t * 1e6 {
        for a in input.advance(to: Double(machine.microseconds) / 1000) { machine.wheel.apply(a) }
        machine.run(milliseconds: 2)
        if Date().timeIntervalSince(begin) > wall { print("stopped at the real-time limit"); return false }
    }
    return true
}
var running = true
for (t, act) in actions where running { running = advance(to: t); if running { act() } }
if running { _ = advance(to: seconds) }
if let save { FileManager.default.createFile(atPath: save, contents: machine.save(clock: Int(Date().timeIntervalSince1970))) }

let elapsed = Date().timeIntervalSince(begin), emulated = Double(machine.microseconds) / 1e6
let total = Double(machine.instructions[0] + machine.instructions[1])
print("emulated \(emulated) s in \((elapsed * 100).rounded() / 100) s (\((emulated / elapsed * 100).rounded() / 100)x), \((total / elapsed / 1e5).rounded() / 10) MIPS, instructions \(machine.instructions[0]) + \(machine.instructions[1])")
for c in machine.cores {
    print("core \(c.index): pc \(h(c.pc)) lr \(h(c.r[14])) sp \(h(c.r[13])) cpsr \(h(c.cpsr)) asleep \(machine.isAsleep(c.index)) undefined \(c.undefinedCount) last \(h(c.lastUndefined.pc)):\(h(c.lastUndefined.op))")
}
print("disk: \(machine.disk.commandCounts.sorted { $0.key < $1.key }.map { "\(String($0.key, radix: 16))x\($0.value)" }.joined(separator: " ")), read \(machine.disk.sectorsRead), wrote \(machine.disk.sectorsWritten)")
print("video: boots \(machine.video.bootCount), requests \(machine.video.requestCount), frames \(machine.video.frameCount); wheel frames \(machine.wheel.framesDelivered); audio frames \(machine.audio.framesWritten)")
if !trace.serialText.isEmpty { print("serial: \(trace.serialText)") }
for (k, n) in trace.notes.sorted(by: { $0.value > $1.value }).prefix(30) { print("note: \(k) x\(n)") }
if logs.contains("mmio") { for (k, n) in trace.unhandledCounts.sorted(by: { $0.value > $1.value }) { print("unmodeled \(k) x\(n)") } }
if recent > 0 { for c in 0..<2 { print("recent \(c): " + trace.recent[c].suffix(recent).map(h).joined(separator: " ")) } }
for (a, n) in dumps {
    for row in stride(from: 0, to: n, by: 4) {
        print("\(h(a + UInt32(row * 4))): " + (row..<min(n, row + 4)).map { h(machine.peek32(a + UInt32($0 * 4))) }.joined(separator: " "))
    }
}
if let wav {
    var d = Data()
    func le(_ v: Int, _ n: Int) { for b in 0..<n { d.append(UInt8(truncatingIfNeeded: v >> (b * 8))) } }
    func text(_ s: String) { d.append(Data(s.utf8)) }
    text("RIFF"); le(36 + samples.count * 4, 4); text("WAVEfmt "); le(16, 4); le(1, 2); le(2, 2); le(44100, 4); le(176400, 4); le(4, 2); le(16, 2)
    text("data"); le(samples.count * 4, 4)
    for s in samples { le(Int(s), 4) }
    FileManager.default.createFile(atPath: wav, contents: d)
    print("\(wav): \(samples.count) frames, \(samples.filter { $0 != 0 }.count) not silent")
}
