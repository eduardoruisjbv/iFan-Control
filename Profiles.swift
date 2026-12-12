import Foundation

struct Profiles: Codable, Equatable {
  struct Entry: Codable, Equatable {
    let name: String
    let bundleID: String?
    let percentages: [Int]
    var key: String { bundleID.map { "app:" + $0 } ?? name }
  }
  let version: Int
  let temperaturesC: [Int]
  var entries: [Entry]

  init(_ curves: [[Int]], _ games: [[String]], only index: Int? = nil) {
    version = 1
    temperaturesC = points
    entries = curves.indices.filter { index == nil || index == $0 }.map { i in
      Entry(
        name: i < 2 ? ["Gaming", "Studio"][i] : games[i - 2][0],
        bundleID: i < 2 ? nil : games[i - 2][1], percentages: curves[i])
    }
  }

  enum Invalid: Error { case file }
  func validate() throws {
    guard version == 1, temperaturesC == points, (1...256).contains(entries.count),
      Set(entries.map(\.key)).count == entries.count
    else { throw Invalid.file }
    for e in entries {
      guard validCurve(e.percentages), (1...128).contains(e.name.utf8.count),
        e.name.rangeOfCharacter(from: .controlCharacters) == nil
      else { throw Invalid.file }
      if let id = e.bundleID {
        guard (1...255).contains(id.utf8.count),
          id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
              || [45, 46, 95].contains($0)
          })
        else { throw Invalid.file }
      } else if !["Gaming", "Studio"].contains(e.name) {
        throw Invalid.file
      }
    }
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
    let result = try JSONDecoder().decode(Self.self, from: data)
    try result.validate()
    return result
  }
  func merging(_ incoming: Profiles) throws -> Profiles {
    try incoming.validate()
    var result = self
    for e in incoming.entries {
      if let i = result.entries.firstIndex(where: { $0.key == e.key }) {
        let old = result.entries[i]
        result.entries[i] = Entry(
          name: old.name, bundleID: old.bundleID, percentages: e.percentages)
      } else {
        result.entries.append(e)
      }
    }
    try result.validate()
    return result
  }
}
