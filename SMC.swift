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
// The titles iGameMode recognizes; detection also uses the app's own game category.
let knownGames = ["com.riotgames.LeagueofLegends.GameClient", "com.blizzard.worldofwarcraft"]
let newCurve = [35, 55, 76, 92, 100]
let points = [45, 55, 65, 75, 85]
let maxCustom = 254

func interpolate(_ t: Double, _ xs: [Double], _ ys: [Double]) -> Double {
  if t <= xs[0] { return ys[0] }
  for i in 1..<xs.count where t <= xs[i] {
    return ys[i - 1] + (ys[i] - ys[i - 1]) * (t - xs[i - 1]) / (xs[i] - xs[i - 1])
  }
  return ys[ys.count - 1]
}
func percent(_ t: Double, _ c: [Int]) -> Double {
  interpolate(t, points.map(Double.init), c.map(Double.init))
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
  var battery: Double? { peak("TB0T TB1T TB2T") }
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

// Heartbeat sizes: 0 Optimized, 1 Studio, 2... the user's profiles in order.
let optimizedMode = 0
let studioMode = 1
// Optimized holds about 70–75 °C under sustained load and stays quiet when light.
let optimizedChip: ([Double], [Double]) = ([50, 60, 70, 78, 86], [26, 35, 55, 80, 100])
// Studio takes over from macOS at 70 °C with a steady ramp for long renders.
let studioChip: ([Double], [Double]) = ([64, 70, 76, 82, 88], [30, 40, 58, 78, 100])
// Lithium cells age faster above about 35 °C, so battery heat adds airflow in every mode.
let batteryHeat: ([Double], [Double]) = ([34, 35, 38, 40], [0, 35, 60, 100])
let emergencyC = 90.0

func demand(_ mode: Int, average: Double, peak: Double, battery: Double?, curve: [Int]?)
  -> Double
{
  if peak >= emergencyC || (battery ?? 0) >= 40 { return 100 }
  let chip =
    mode == optimizedMode
    ? interpolate(average, optimizedChip.0, optimizedChip.1)
    : mode == studioMode
      ? interpolate(average, studioChip.0, studioChip.1) : percent(average, curve ?? newCurve)
  return max(chip, battery.map { interpolate($0, batteryHeat.0, batteryHeat.1) } ?? 0)
}
// Engage at 70 °C, release below 64 °C, so Studio never flaps at the edge.
func studioEngaged(_ was: Bool, average: Double, peak: Double, battery: Double?) -> Bool {
  let b = battery ?? 0
  return was
    ? !(average <= 64 && b < 37 && peak < 85) : (average >= 70 || b >= 39 || peak >= emergencyC)
}
// Up to 10 points per 2 s cycle up, 3 down; heat emergencies jump straight to full speed.
func ramp(_ last: Double, _ target: Double, peak: Double) -> Double {
  peak >= emergencyC ? 100 : target > last ? min(target, last + 10) : max(target, last - 3)
}
// About a 10 s moving average at the helper's 2 s cycle, so brief core spikes do not pulse fans.
func smooth(_ average: Double?, _ peak: Double) -> Double {
  average.map { $0 + 0.18 * (peak - $0) } ?? peak
}
func sessionProfile(_ bindings: [[String]], _ running: Set<String>, base: Int) -> Int {
  bindings.firstIndex { !running.isDisjoint(with: $0) }.map { $0 + 2 } ?? base
}

// What the app asks the background service for. The service trusts it only from the
// signed-in user's own copy of iFan Control in the same bundle, and only while it stays fresh.
struct Session: Codable, Equatable {
  let pid: Int32
  let mode: Int
  let curves: [[Int]]
  var valid: Bool {
    pid > 1 && curves.count <= maxCustom && curves.allSatisfy(validCurve)
      && (0..<2 + curves.count).contains(mode)
  }
  static let folder = "Library/Application Support/iFan Control"
  static let file = folder + "/session.json"
  static let daemon = "io.github.eduardoruisjbv.iFanControl.daemon.plist"
}
