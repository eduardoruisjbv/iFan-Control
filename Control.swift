import Foundation

@main struct Control {
  static func main() {
    let args = CommandLine.arguments
    if args.last == "test" {
      for c in [newCurve, [26, 30, 40, 60, 100]] {
        precondition(
          percent(85, c) == 100 && percent(40, c) == Double(c[0])
            && percent(60, c) == Double(c[1] + c[2]) / 2 && percent(110, c) == 100)
      }
      let s = SMC()
      print(s.cpu as Any, s.gpu as Any, s.battery as Any)
      return
    }
    guard geteuid() == 0, args.count >= 3, (args.count - 3) % 5 == 0,
      args.count <= 3 + 5 * maxCustom, let pid = Int32(args[1]), pid > 1,
      let token = UUID(uuidString: args[2])
    else { exit(1) }
    var curves = [[Int]]()
    for i in stride(from: 3, to: args.count, by: 5) {
      let curve = args[i..<i + 5].compactMap { Int($0) }
      guard validCurve(curve) else { exit(1) }
      curves.append(curve)
    }
    var model = [CChar](repeating: 0, count: 64)
    var n = model.count
    guard sysctlbyname("hw.model", &model, &n, nil, 0) == 0, String(cString: model) == "Mac14,10"
    else { exit(1) }
    let s = SMC()
    let fans = ["F0", "F1"]
    func automatic() -> Bool { fans.allSatisfy { [0, 3].contains(s.read($0 + "Md")) } }
    guard automatic() else {
      print("busy")
      return
    }
    let limits = fans.compactMap { s.read($0 + "Mx") }
    guard limits == [5349, 5777] else { exit(1) }
    var touched = [String]()
    func restore() -> Bool {
      var ok = true
      for f in touched {
        for attempt in 0..<30 {
          if attempt % 10 == 0 { _ = s.set(f + "Md", 0, 1) }
          usleep(120000)
          if [0, 3].contains(s.read(f + "Md")) { break }
        }
        if ![0, 3].contains(s.read(f + "Md")) {
          ok = false
          print("reset")
        }
      }
      if ok { touched.removeAll() }
      return ok
    }
    defer { _ = restore() }
    var last = 0.0
    var cycles = 0
    var average: Double?
    var engaged = false
    while kill(pid, 0) == 0 {
      var st = stat()
      guard lstat("/tmp/IFan-" + token.uuidString, &st) == 0,
        abs(time(nil) - st.st_mtimespec.tv_sec) < 10
      else { return }
      guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 else { return }
      let mode = Int(st.st_size)
      guard mode < 2 || curves.indices.contains(mode - 2) else { return }
      // Every curve is at full speed by its hottest point, so heat never ends the session.
      // Only a sensor failure or a critical thermal state hands control back.
      guard let cpu = s.cpu, let gpu = s.gpu,
        ProcessInfo.processInfo.thermalState != .critical
      else {
        print("thermal")
        return
      }
      let peak = max(cpu, gpu)
      let battery = s.battery
      let avg = smooth(average, peak)
      average = avg
      engaged =
        mode == studioMode
        ? studioEngaged(engaged, average: avg, peak: peak, battery: battery) : true
      if !engaged {
        guard restore() else { return }
        cycles = 0
        last = 0
        sleep(2)
        continue
      }
      if cycles == 0 && !automatic() {
        print("busy")
        return
      }
      let target = demand(
        mode, average: avg, peak: peak, battery: battery,
        curve: mode >= 2 ? curves[mode - 2] : nil)
      last = cycles == 0 ? target : ramp(last, target, peak: peak)
      for (i, f) in fans.enumerated() {
        guard let rpm = s.read(f + "Ac"), rpm >= 0, cycles < 6 || rpm > 800 else {
          print("rpm")
          return
        }
        if cycles == 0 {
          touched.append(f)
          guard s.set(f + "Md", 1, 1) else {
            print("mode", f, s.read(f + "Md") ?? -1)
            return
          }
          for _ in 0..<30 {
            if s.read(f + "Md") == 1 { break }
            usleep(100000)
          }
        }
        let target = min(limits[i], max(cycles == 0 ? rpm : 0, (limits[i] * last / 100).rounded()))
        guard s.read(f + "Md") == 1, let old = s.read(f + "Tg") else {
          print("mode", f, s.read(f + "Md") ?? -1)
          return
        }
        if abs(old - target) > 45 {
          guard s.set(f + "Tg", Float(target).bitPattern, 4) else {
            print("target")
            return
          }
          var confirmed = false
          for _ in 0..<25 {
            usleep(100000)
            if let check = s.read(f + "Tg"), abs(check - target) < 50 {
              confirmed = true
              break
            }
          }
          guard confirmed
          else {
            print("target", f, s.read(f + "Tg") ?? -1)
            return
          }
        }
      }
      cycles += 1
      sleep(2)
    }
  }
}
