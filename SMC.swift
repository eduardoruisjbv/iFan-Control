import Foundation
import IOKit

final class SMC {
  var port: io_connect_t = 0
  init() {
    let s = IOServiceGetMatchingService(0, IOServiceMatching("AppleSMC"))
    if s != 0 {
      IOServiceOpen(s, mach_task_self_, 0, &port)
      IOObjectRelease(s)
    }
  }
  deinit { if port != 0 { IOServiceClose(port) } }
  func call(_ key: UInt32, _ op: UInt8, _ size: UInt32 = 0, _ value: UInt32 = 0) -> Data? {
    var input = Data(count: 80)
    var output = Data(count: 80)
    var n = 80
    input.withUnsafeMutableBytes { (p: UnsafeMutableRawBufferPointer) in
      p.storeBytes(of: key, as: UInt32.self)
      p.storeBytes(of: size, toByteOffset: 28, as: UInt32.self)
      p[42] = op
      p.storeBytes(of: value, toByteOffset: op == 8 ? 44 : 48, as: UInt32.self)
    }
    let status = input.withUnsafeBytes { a in
      output.withUnsafeMutableBytes { b in
        IOConnectCallStructMethod(port, 2, a.baseAddress, 80, b.baseAddress, &n)
      }
    }
    if op == 6 && (status != 0 || output[40] != 0) { print("write", status, output[40]) }
    return status == 0 && n == 80 && output[40] == 0 ? output : nil
  }
  func id(_ k: String) -> UInt32 { k.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
  func read(_ k: String) -> Double? {
    guard let info = call(id(k), 9), let d = call(id(k), 5, info.word(28)) else { return nil }
    switch info.word(32) {
    case id("flt "): return Double(Float(bitPattern: d.word(48)))
    case id("ui8 "): return Double(d[48])
    case id("ui32"): return Double(d.word(48).bigEndian)
    default: return nil
    }
  }
}
extension Data {
  func word(_ i: Int) -> UInt32 {
    withUnsafeBytes { $0.loadUnaligned(fromByteOffset: i, as: UInt32.self) }
  }
}
let defaults = [
  // Optimized: full speed from 65 °C to hold the hottest sensor under about 70 °C.
  [40, 70, 100, 100, 100], [26, 34, 50, 72, 100], [30, 48, 70, 88, 100], [38, 60, 82, 96, 100],
]
let builtins = [
  ["League of Legends", "com.riotgames.LeagueofLegends.GameClient"],
  ["World of Warcraft", "com.blizzard.worldofwarcraft"],
]
func choose(_ games: [[String]], _ apps: [String], _ fallback: Int) -> Int {
  games.firstIndex(where: { apps.contains($0[1]) }).map { $0 + 2 } ?? fallback
}
let points = [45, 55, 65, 75, 85]
func percent(_ t: Double, _ c: [Int]) -> Double {
  let x = min(4, max(0, (t - 45) / 10))
  let i = min(3, Int(x))
  return Double(c[i]) + Double(c[i + 1] - c[i]) * (x - Double(i))
}
extension SMC {
  func peak(_ keys: String) -> Double? {
    let values = keys.split(separator: " ").compactMap { read(String($0)) }.filter {
      (12...120).contains($0)
    }
    return values.max()
  }
  var cpu: Double? { peak("Tp1A Tp1E Tp1I Tp1M Tp1g Tp1k Tp1o Tp1s Te04 TCDX") }
  var gpu: Double? { peak("Tg0W Tg0e Tg0i Tg1g Tg1k") }
  func set(_ key: String, _ value: UInt32, _ size: UInt32) -> Bool {
    guard let info = call(id(key), 9), info.word(28) == size,
      info.word(32) == id(size == 1 ? "ui8 " : "flt ")
    else { return false }
    return call(id(key), 6, size, value) != nil
  }
}

func validCurve(_ c: [Int]) -> Bool {
  c.count == 5 && c == c.sorted() && c.last == 100
    && zip(c, [26, 30, 40, 60, 100]).allSatisfy { $0 >= $1 }
}

// The idle value is outside the valid curve indices. It never requests an RPM.
let idleProfile = 256
// gamesOnly gates control; perGame picks each game's own curve instead of the selected profile.
func sessionProfile(
  _ games: [[String]], _ apps: [String], fallback: Int, gamesOnly: Bool, perGame: Bool
) -> Int {
  let game = choose(games, apps, idleProfile)
  if game == idleProfile { return gamesOnly ? idleProfile : fallback }
  return perGame ? game : fallback
}
