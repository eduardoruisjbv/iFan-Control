import Foundation

struct Custom: Codable, Equatable {
  var name: String
  var percentages: [Int]
  var apps: [String]
  var valid: Bool {
    validCurve(percentages) && Custom.clean(name, 128) && apps.count <= 64
      && Set(apps).count == apps.count && apps.allSatisfy { Custom.clean($0, 255) }
  }
  static func clean(_ s: String, _ limit: Int) -> Bool {
    (1...limit).contains(s.utf8.count) && s.rangeOfCharacter(from: .controlCharacters) == nil
      && !s.trimmingCharacters(in: .whitespaces).isEmpty
  }
}

struct Profiles: Codable, Equatable {
  var version = 2
  var temperaturesC = points
  var entries: [Custom]
  init(_ entries: [Custom]) { self.entries = entries }

  enum Invalid: Error { case file }
  func validate() throws {
    guard version == 2, temperaturesC == points, (1...maxCustom).contains(entries.count),
      Set(entries.map(\.name)).count == entries.count, entries.allSatisfy(\.valid)
    else { throw Invalid.file }
  }
  func save(_ url: URL) throws {
    try validate()
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    try encoder.encode(self).write(to: url, options: .atomic)
  }
  static func load(_ url: URL) throws -> Profiles {
    guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
    else { throw Invalid.file }
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: 524289), data.count <= 524288 else {
      throw Invalid.file
    }
    let result =
      try (try? JSONDecoder().decode(Self.self, from: data))
      ?? Self(legacy: JSONDecoder().decode(Legacy.self, from: data))
    try result.validate()
    return result
  }
  // Version 1 files: game entries become profiles bound to their app; Gaming and Studio
  // curves have no equivalent now that both are automatic.
  struct Legacy: Codable {
    struct Entry: Codable {
      let name: String
      let bundleID: String?
      let percentages: [Int]
    }
    let version: Int
    let temperaturesC: [Int]
    let entries: [Entry]
  }
  init(legacy: Legacy) throws {
    guard legacy.version == 1, legacy.temperaturesC == points else { throw Invalid.file }
    entries = legacy.entries.compactMap { e in
      e.bundleID.map { Custom(name: e.name, percentages: e.percentages, apps: [$0]) }
    }
  }
  func merged(into current: [Custom]) -> [Custom] {
    var result = current
    for e in entries {
      if let i = result.firstIndex(where: { $0.name == e.name }) {
        result[i] = e
      } else {
        result.append(e)
      }
    }
    return result
  }
}

// Before 0.2, League and WoW were built in. Keep only games the user added or tuned.
func migrateLegacy(_ curves: [[Int]], _ games: [[String]]) -> [Custom] {
  let builtins = [
    "com.riotgames.LeagueofLegends.GameClient": [30, 48, 70, 88, 100],
    "com.blizzard.worldofwarcraft": [38, 60, 82, 96, 100],
  ]
  guard curves.count == games.count + 2, games.allSatisfy({ $0.count == 2 }) else { return [] }
  var seen = Set<String>()
  return zip(games, curves.dropFirst(2)).compactMap { g, c in
    let p = Custom(name: g[0], percentages: c, apps: [g[1]])
    return builtins[g[1]] != c && p.valid && seen.insert(g[0]).inserted ? p : nil
  }
}
