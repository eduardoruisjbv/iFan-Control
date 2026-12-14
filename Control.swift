import Foundation

@main struct Control {
  static func main() {
    let args = CommandLine.arguments
    if args.last == "test" {
      precondition(choose(builtins, [], 1) == 1)
      precondition(choose(builtins, [builtins[0][1]], 1) == 2)
      precondition(choose(builtins, [builtins[1][1]], 0) == 3)
      precondition(choose(builtins + [["Test", "test"]], ["test"], 0) == 4)
      for c in defaults {
        precondition(percent(94, c) == 100 && percent(110, c) == 100)
        precondition(
          percent(85, c) == 100 && percent(40, c) == Double(c[0])
            && percent(60, c) == Double(c[1] + c[2]) / 2)
      }
      let s = SMC()
      print(s.cpu as Any, s.gpu as Any)
      return
    }
    guard geteuid() == 0, args.count >= 8, (args.count - 3) % 5 == 0, let pid = Int32(args[1]),
      pid > 1,
      let token = UUID(uuidString: args[2])
    else { exit(1) }
    guard args.count <= 3 + 5 * idleProfile else { exit(1) }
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
    guard fans.allSatisfy({ [0, 3].contains(s.read($0 + "Md")) }) else {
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
    while kill(pid, 0) == 0 {
      var st = stat()
      guard lstat("/tmp/IFan-" + token.uuidString, &st) == 0,
        abs(time(nil) - st.st_mtimespec.tv_sec) < 10
      else { return }
      guard st.st_mode & S_IFMT == S_IFREG, st.st_nlink == 1 else { return }
      if st.st_size == idleProfile {
        guard restore() else { return }
        cycles = 0
        last = 0
        sleep(2)
        continue
      }
      if cycles == 0 && !fans.allSatisfy({ [0, 3].contains(s.read($0 + "Md")) }) {
        print("busy")
        return
      }
      guard curves.indices.contains(Int(st.st_size)) else { return }
      let curve = curves[Int(st.st_size)]
      // Every valid curve is 100% from 85 °C, so heat keeps fans at full instead of ending
      // the session. Only a sensor failure or a critical thermal state hands control back.
      guard let cpu = s.cpu, let gpu = s.gpu,
        ProcessInfo.processInfo.thermalState != .critical
      else {
        print("thermal")
        return
      }
      let demand = percent(max(cpu, gpu), curve)
      last = max(demand, last - 3)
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
