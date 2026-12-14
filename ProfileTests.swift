import Foundation

@main struct ProfileTests {
  static func main() throws {
    testControl()
    testSelection()
    testSession()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    let game = Custom(
      name: "Test 🎮", percentages: [28, 33, 48, 90, 100], apps: ["com.example.test", "wine64"])
    let edit = Custom(name: "Edit", percentages: newCurve, apps: ["com.apple.FinalCut"])
    let source = Profiles([game, edit])
    try source.save(url)
    let loaded = try Profiles.load(url)
    precondition(loaded == source)
    var changed = game
    changed.percentages = [40, 61, 80, 97, 100]
    precondition(Profiles([changed]).merged(into: [game, edit]) == [changed, edit])
    precondition(Profiles([edit]).merged(into: [game]) == [game, edit])

    // Version 1 files: only game entries survive, bound to their bundle ID.
    let v1 = """
      {"version":1,"temperaturesC":[45,55,65,75,85],"entries":[
      {"name":"Gaming","percentages":[35,55,76,92,100]},
      {"name":"Game","bundleID":"com.example.game","percentages":[30,48,70,88,100]}]}
      """
    try Data(v1.utf8).write(to: url)
    let legacy = try Profiles.load(url)
    precondition(
      legacy.entries == [
        Custom(name: "Game", percentages: [30, 48, 70, 88, 100], apps: ["com.example.game"])
      ])

    for bad in [
      [25, 40, 60, 90, 100], [30, 55, 40, 90, 100], [30, 45, 60, 80, 99], [30, 55, 60, 80, 101], [],
    ] {
      precondition(!validCurve(bad))
    }
    for bad in [
      Custom(name: "", percentages: newCurve, apps: []),
      Custom(name: "  ", percentages: newCurve, apps: []),
      Custom(name: "a\nb", percentages: newCurve, apps: []),
      Custom(name: "a", percentages: newCurve, apps: ["x", "x"]),
    ] {
      precondition(!bad.valid)
    }
    try JSONEncoder().encode(Profiles([game, game])).write(to: url)
    precondition((try? Profiles.load(url)) == nil)
    try Data("{}".utf8).write(to: url)
    precondition((try? Profiles.load(url)) == nil)

    // Migration drops untouched built-ins and keeps tuned or added games.
    let builtins = [
      ["League of Legends", "com.riotgames.LeagueofLegends.GameClient"],
      ["World of Warcraft", "com.blizzard.worldofwarcraft"],
    ]
    let old = [[40, 70, 100, 100, 100], [26, 34, 50, 72, 100], [30, 48, 70, 88, 100]]
    precondition(migrateLegacy(old + [[38, 60, 82, 96, 100]], builtins).isEmpty)
    precondition(
      migrateLegacy(old + [[40, 60, 82, 96, 100], newCurve], builtins + [["X", "x.y"]]).map(\.name)
        == ["World of Warcraft", "X"])
    precondition(migrateLegacy(old, builtins).isEmpty)
    print("Profile tests passed")
  }
}

private func testSession() {
  let ok = Session(pid: 500, mode: 2, curves: [newCurve])
  precondition(ok.valid && Session(pid: 500, mode: studioMode, curves: []).valid)
  for bad in [
    Session(pid: 1, mode: 0, curves: []), Session(pid: 500, mode: 2, curves: []),
    Session(pid: 500, mode: -1, curves: []), Session(pid: 500, mode: 0, curves: [[1, 2, 3, 4, 5]]),
    Session(pid: 500, mode: 0, curves: Array(repeating: newCurve, count: maxCustom + 1)),
  ] {
    precondition(!bad.valid)
  }
  let data = try! JSONEncoder().encode(ok)
  precondition(try! JSONDecoder().decode(Session.self, from: data) == ok)
}

private func testSelection() {
  let bindings = [["com.a"], ["b-process", "com.b"]]
  precondition(sessionProfile(bindings, [], base: studioMode) == studioMode)
  precondition(sessionProfile(bindings, ["com.b"], base: optimizedMode) == 3)
  precondition(sessionProfile(bindings, ["com.a", "b-process"], base: optimizedMode) == 2)
  precondition(sessionProfile([], ["com.a"], base: optimizedMode) == optimizedMode)
}

private func testControl() {
  func optimized(_ t: Double, battery: Double? = 30) -> Double {
    demand(optimizedMode, average: t, peak: t, battery: battery, curve: nil)
  }
  // Quiet in light use, firm around 70–78 °C, full speed only near the top.
  precondition(optimized(45) == 26 && optimized(55) < 35 && optimized(70) == 55)
  precondition(optimized(78) == 80 && optimized(86) == 100)
  // Battery heat adds airflow on a cool chip; a missing battery sensor is ignored.
  precondition(optimized(50, battery: 36) > 40 && optimized(50, battery: 40) == 100)
  precondition(optimized(50, battery: nil) == 26)
  // Short spikes: emergency only on a real peak, the average drives the curve.
  precondition(demand(optimizedMode, average: 60, peak: 91, battery: 30, curve: nil) == 100)
  precondition(demand(optimizedMode, average: 60, peak: 84, battery: 30, curve: nil) == 35)
  precondition(demand(2, average: 60, peak: 60, battery: 30, curve: newCurve) == 65.5)
  precondition(demand(studioMode, average: 70, peak: 70, battery: 30, curve: nil) == 40)

  // Studio: macOS below 70 °C, hands back below 64 °C, no flapping in between.
  precondition(!studioEngaged(false, average: 69, peak: 80, battery: 30))
  precondition(studioEngaged(false, average: 70, peak: 70, battery: 30))
  precondition(studioEngaged(true, average: 66, peak: 66, battery: 30))
  precondition(!studioEngaged(true, average: 63, peak: 63, battery: 30))
  precondition(studioEngaged(false, average: 50, peak: 50, battery: 39))
  precondition(studioEngaged(false, average: 50, peak: 91, battery: 30))

  precondition(ramp(30, 80, peak: 70) == 40 && ramp(80, 30, peak: 70) == 77)
  precondition(ramp(30, 40, peak: 95) == 100)
  var avg: Double?
  for _ in 0..<5 { avg = smooth(avg, 60) }
  avg = smooth(avg, 90)
  precondition(avg! > 60 && avg! < 67)
}
