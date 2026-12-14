import Foundation

@main struct ProfileTests {
  static func main() throws {
    testStandby()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    var custom = defaults
    custom[3] = [40, 61, 80, 97, 100]
    custom.append([28, 33, 48, 90, 100])
    let games = builtins + [["Test 🎮", "com.example.test"]]
    let source = Profiles(custom, games)
    let fresh = Profiles(defaults, builtins)
    try source.save(url)
    let imported = try fresh.merging(Profiles.load(url))
    precondition(imported == source)
    let one = Profiles(custom, games, only: 3)
    try one.save(url)
    let single = try fresh.merging(Profiles.load(url))
    precondition(single.entries.count == 4 && single.entries[3] == source.entries[3])
    let again = try imported.merging(one)
    precondition(again == source)
    for bad in [
      [25, 40, 60, 90, 100], [30, 55, 40, 90, 100], [30, 45, 60, 80, 99], [30, 55, 60, 80, 101], [],
    ] {
      precondition(!validCurve(bad))
    }
    var duplicate = source
    duplicate.entries.append(source.entries[0])
    try JSONEncoder().encode(duplicate).write(to: url)
    precondition((try? Profiles.load(url)) == nil)
    try Data("{}".utf8).write(to: url)
    precondition((try? Profiles.load(url)) == nil)
    print("Profile tests passed")
  }
}

private func testStandby() {
  for perGame in [false, true] {
    precondition(
      sessionProfile(builtins, [], fallback: 1, gamesOnly: true, perGame: perGame) == idleProfile)
    precondition(
      sessionProfile(builtins, ["launcher"], fallback: 1, gamesOnly: false, perGame: perGame) == 1)
  }
  for i in builtins.indices {
    for gamesOnly in [false, true] {
      let id = [builtins[i][1]]
      precondition(
        sessionProfile(builtins, id, fallback: 0, gamesOnly: gamesOnly, perGame: true) == i + 2)
      // The selected (edited) profile must drive the fans while a game runs.
      precondition(
        sessionProfile(builtins, id, fallback: 0, gamesOnly: gamesOnly, perGame: false) == 0)
    }
  }
}
