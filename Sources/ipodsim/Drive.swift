import Foundation
import IPodCore

/// Keeps what the iPod writes in memory, so that a session leaves the disk image alone.
final class Overlay: BlockStorage {
    let base: BlockStorage
    var changed: [Int: [UInt8]] = [:]
    var sectorCount: Int { base.sectorCount }
    var physicalSectorSize: Int { base.physicalSectorSize }
    init(_ base: BlockStorage) { self.base = base }
    func read(sector: Int, count: Int, into buffer: UnsafeMutableRawPointer) {
        base.read(sector: sector, count: count, into: buffer)
        guard !changed.isEmpty else { return }
        for i in 0..<count { if let b = changed[sector + i] { (buffer + i * 512).copyMemory(from: b, byteCount: 512) } }
    }
    func write(sector: Int, count: Int, from buffer: UnsafeRawPointer) {
        for i in 0..<count { changed[sector + i] = [UInt8](UnsafeRawBufferPointer(start: buffer + i * 512, count: 512)) }
    }
}

let driveHelp = """
Commands, one per line on standard input. Each answers with a line starting "ok" or "error".
  press B [seconds]     menu, play, next, previous or select; join with & for several
  down B / up B         press or let go
  scroll N              turn the wheel N positions; negative is up
  touch / lift          rest a finger on the wheel, or take it away
  run S                 let S seconds pass
  settle [Q] [MAX]      run until the picture has not changed for Q seconds
  shot FILE             save the screen
  save NAME / load NAME remember or return to a moment, disk included
  switch on|off         the Hold switch
  battery MV            battery voltage in millivolts
  pin PORT BIT 0|1      an input pin; PORT is a letter
  log LIST              write any of ata,video,dma,i2c,mmio to standard error; "log off" stops
  recent N              the last N program counters of the main processor
  break A,B             log arrivals at program counters; "break off" stops
  sound FILE            save the sound from here on; "sound off" ends the file
  state                 frame number, backlight and time
"""

/// Writes 16-bit stereo sound as a WAV file.
func writeSound(_ samples: [UInt32], to path: String) -> String {
    var d = Data()
    func le(_ v: Int, _ n: Int) { for b in 0..<n { d.append(UInt8(truncatingIfNeeded: v >> (b * 8))) } }
    func text(_ s: String) { d.append(Data(s.utf8)) }
    text("RIFF"); le(36 + samples.count * 4, 4); text("WAVEfmt "); le(16, 4); le(1, 2); le(2, 2); le(44100, 4); le(176400, 4); le(4, 2); le(16, 2)
    text("data"); le(samples.count * 4, 4)
    for s in samples { le(Int(s), 4) }
    guard FileManager.default.createFile(atPath: path, contents: d) else { return "could not write \(path)" }
    return "\(path): \(samples.count) frames, \(samples.filter { $0 != 0 }.count) not silent"
}

/// Runs one iPod under the control of another program.
func drive(_ firmware: FirmwareImage, _ path: String, _ configuration: Machine.Configuration) throws {
    let disk = Overlay(try DiskImage(path: path))
    let machine = Machine(configuration: configuration, disk: disk)
    try machine.boot(firmware)
    var saved: [String: (Data, [Int: [UInt8]])] = [:], place = 0
    let names: [Substring: WheelButtons] = ["menu": .menu, "play": .play, "next": .next, "previous": .previous, "select": .select]
    var sound: [UInt32] = [], soundFile: String?
    func run(_ s: Double) { for _ in 0..<max(1, Int(s * 500)) { machine.run(milliseconds: 2) } }
    func buttons(_ s: Substring) -> WheelButtons? {
        var b = WheelButtons()
        for n in s.split(separator: "&") { guard let one = names[n] else { return nil }; b.insert(one) }
        return b
    }
    while let line = readLine() {
        let w = line.split(separator: " "), number = { (i: Int, d: Double) in w.count > i ? Double(w[i]) ?? d : d }
        var answer = "ok"
        switch w.first ?? "" {
        case "press" where w.count > 1:
            guard let b = buttons(w[1]) else { print("error unknown button"); continue }
            machine.wheel.press(b); run(number(2, 0.12)); machine.wheel.release(b); run(0.05)
        case "down" where w.count > 1: machine.wheel.press(buttons(w[1]) ?? []); run(0.02)
        case "up" where w.count > 1: machine.wheel.release(buttons(w[1]) ?? []); run(0.02)
        case "scroll":
            let n = Int(number(1, 0))
            machine.wheel.touch(position: place); run(0.02)
            for _ in 0..<abs(n) { place += n.signum(); machine.wheel.touch(position: place); run(0.03) }
            run(0.08); machine.wheel.lift(); run(0.05)
        case "touch": machine.wheel.touch(position: place); run(0.02)
        case "lift": machine.wheel.lift(); run(0.02)
        case "run": run(number(1, 1))
        case "settle":
            let quiet = number(1, 0.4), most = number(2, 6)
            var last = machine.video.panel, still = 0.0, spent = 0.0
            while still < quiet, spent < most {
                run(0.05); spent += 0.05
                if machine.video.panel == last { still += 0.05 } else { still = 0; last = machine.video.panel }
            }
            answer = still >= quiet ? "ok still" : "ok moving"
        case "shot" where w.count > 1:
            let png = PNG.encode(rgb565: machine.video.panel, width: BCM2722.width, height: BCM2722.height)
            if !FileManager.default.createFile(atPath: String(line.dropFirst(5)), contents: Data(png)) { answer = "error not saved" }
        case "save" where w.count > 1: saved[String(w[1])] = (machine.save(clock: 0), disk.changed)
        case "load" where w.count > 1:
            guard let s = saved[String(w[1])] else { print("error no such moment"); continue }
            try machine.restore(s.0, clock: 0); disk.changed = s.1
        case "switch" where w.count > 1: machine.gpio.holdSwitch = w[1] == "on"; run(0.05)
        case "sound" where w.count > 1:
            machine.audio.onFrame = nil
            if let f = soundFile { answer = "ok " + writeSound(sound, to: f) }
            sound = []; soundFile = w[1] == "off" ? nil : String(line.dropFirst(6))
            if soundFile != nil { machine.audio.onFrame = { sound.append($0) } }
        case "battery": machine.i2c.batteryMillivolts = Int(number(1, 4050))
        case "pin" where w.count == 4: machine.gpio.setInput(port: Int(w[1].utf8.first! & 31) - 1, bit: 1 << UInt32(number(2, 0)), high: w[3] == "1")
        case "state": answer = "ok frame \(machine.video.frameCount) backlight \(machine.gpio.backlight) seconds \(Double(machine.microseconds) / 1e6) asleep \(machine.isAsleep(0)) reset \(machine.wheel.resetRequested)"
        case "log" where w.count > 1:
            let l = w[1].split(separator: ","), t = machine.trace
            t.log = l == ["off"] ? nil : { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
            t.logATA = l.contains("ata"); t.logVideo = l.contains("video"); t.logDMA = l.contains("dma"); t.logI2C = l.contains("i2c"); t.logMMIO = l.contains("mmio")
        case "recent":
            let n = Int(number(1, 100))
            machine.trace.recentLimit = n; run(0.02); machine.trace.recentLimit = 0
            answer = "ok " + machine.trace.recent[0].suffix(n).map(h).joined(separator: " ")
        case "break" where w.count > 1: machine.trace.breakpoints = w[1] == "off" ? [] : Set(w[1].split(separator: ",").map { hex($0) })
        case "quit": return
        default: answer = "error unknown command"
        }
        print(answer)
    }
}
