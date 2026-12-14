import Charts
import SwiftUI
import UniformTypeIdentifiers

@main @MainActor final class IFan: NSObject, NSApplicationDelegate, ObservableObject {
  static func main() {
    if LoginToggle.handleCommand() { return }
    let app = NSApplication.shared
    let delegate = IFan()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
  let smc = SMC()
  var item: NSStatusItem?
  var window: NSWindow!
  var timer: Timer?
  var token: String?
  // App Nap could stretch the 3 s heartbeat past the helper's 10 s limit and end the session.
  var activity: NSObjectProtocol?
  var path: String { "/tmp/IFan-" + (token ?? "") }
  @Published var running = false
  @Published var message = "Monitoring"
  @Published var cpu = "–"
  @Published var gpu = "–"
  @Published var rpm = "–"
  @Published var visible = !UserDefaults.standard.bool(forKey: "hidden")
  @Published var profile = UserDefaults.standard.integer(forKey: "profile")
  @Published var curves = (UserDefaults.standard.array(forKey: "curves") as? [[Int]]) ?? defaults
  @Published var games = (UserDefaults.standard.array(forKey: "games") as? [[String]]) ?? builtins
  // Same game list as iGameMode: a running game uses its own profile, otherwise the selected one.
  @Published var automatic = UserDefaults.standard.object(forKey: "automatic") as? Bool ?? true
  @Published var active = 0
  @Published var gamesOnly = UserDefaults.standard.bool(forKey: "gamesOnly")
  @Published var waiting = false
  // Profile files keep the key "Gaming" so exports from earlier versions still import.
  var names: [String] { ["Optimized", "Studio"] + games.map { $0[0] } }
  func addGame() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier
    else { return }
    if let i = games.firstIndex(where: { $0[1] == id }) {
      profile = i + 2
      return
    }
    curves.append(defaults[0])
    games.append([url.deletingPathExtension().lastPathComponent, id])
    profile = curves.count - 1
  }
  func updateGame() {
    let apps =
      (automatic || gamesOnly)
      ? NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier } : []
    let i = sessionProfile(games, apps, fallback: profile, gamesOnly: gamesOnly, perGame: automatic)
    if waiting != (i == idleProfile) { waiting = i == idleProfile }
    if i != idleProfile && active != i { active = i }
    let fd = open(path, O_WRONLY | O_NOFOLLOW | O_NONBLOCK)
    guard fd >= 0 else {
      stop()
      return
    }
    defer { close(fd) }
    guard ftruncate(fd, off_t(i)) == 0, futimes(fd, nil) == 0 else {
      stop()
      return
    }
  }
  func applicationDidFinishLaunching(_ n: Notification) {
    if !curves.indices.contains(profile) { profile = 0 }
    if games.contains(where: { $0.count != 2 }) || curves.count != games.count + 2
      || curves.contains(where: { !validCurve($0) })
    {
      curves = defaults
      games = builtins
      profile = 0
    }
    window = NSWindow(contentViewController: NSHostingController(rootView: Panel(m: self)))
    window.title = "iFan Control"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    window.center()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(stop), name: NSWorkspace.willSleepNotification, object: nil)
    display()
    if !LoginToggle.launchedAtLogin && !UserDefaults.standard.bool(forKey: "seen") {
      show()
      UserDefaults.standard.set(true, forKey: "seen")
    }
  }
  func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool
  {
    show()
    return true
  }
  func applicationWillTerminate(_ n: Notification) { stop() }
  @objc func show() {
    window.makeKeyAndOrderFront(nil)
    NSApp.activate(ignoringOtherApps: true)
    tick()
  }
  func display() {
    UserDefaults.standard.set(!visible, forKey: "hidden")
    if visible && item == nil {
      item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      item?.button?.target = self
      item?.button?.action = #selector(show)
      item?.button?.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
      item?.button?.toolTip = "iFan Control · Peak CPU or GPU temperature"
    } else if !visible, let i = item {
      NSStatusBar.system.removeStatusItem(i)
      item = nil
    }
    timer?.invalidate()
    timer = Timer.scheduledTimer(
      timeInterval: 3, target: self, selector: #selector(tick), userInfo: nil, repeats: true)
    timer?.tolerance = 0.5
    tick()
  }
  func temp(_ v: Double?) -> String { v.map { String(format: "%.0f°", $0) } ?? "–" }
  @objc func tick() {
    if token != nil {
      if conflict {
        stop()
        message = "Another controller is running"
      } else {
        updateGame()
      }
    }
    if !visible && !window.isVisible { return }
    let a = smc.cpu
    let b = smc.gpu
    item?.button?.title = temp([a, b].compactMap { $0 }.max())
    if window.isVisible {
      cpu = temp(a)
      gpu = temp(b)
      rpm = ["F0Ac", "F1Ac"].map { smc.read($0).map { String(format: "%.0f", $0) } ?? "–" }.joined(
        separator: " / ")
      if token != nil {
        let modes = ["F0Md", "F1Md"].map { smc.read($0) }
        if waiting {
          message =
            modes.allSatisfy { [0, 3].contains($0) }
            ? "Automatic · waiting for game" : "Restoring automatic…"
        } else if modes.allSatisfy({ $0 == 1 }) {
          message = "Active"
        } else {
          message = "Waiting for manual mode…"
        }
      }
    }
  }
  var conflict: Bool {
    NSWorkspace.shared.runningApplications.contains {
      $0.bundleURL?.lastPathComponent == "Macs Fan Control.app"
    }
  }
  @objc func stop() {
    if token != nil {
      unlink(path)
      token = nil
      message = "Stopping…"
    }
  }
  func start() {
    guard !running else { return }
    guard !conflict else {
      message = "Quit Macs Fan Control first."
      return
    }
    let id = UUID().uuidString
    token = id
    let fd = open(path, O_CREAT | O_EXCL | O_WRONLY, 0o600)
    guard fd >= 0 else {
      token = nil
      message = "Could not start session"
      return
    }
    close(fd)
    updateGame()
    guard token != nil else {
      message = "Session heartbeat unavailable"
      return
    }
    running = true
    activity = ProcessInfo.processInfo.beginActivity(
      options: .userInitiatedAllowingIdleSystemSleep, reason: "Fan session heartbeat")
    message = "Waiting for authorization…"
    let helper = Bundle.main.bundlePath + "/Contents/MacOS/control"
    let quoted = "'" + helper.replacingOccurrences(of: "'", with: "'\\''") + "'"
    let cmd =
      quoted + " " + String(getpid()) + " " + id + " "
      + curves.flatMap { $0 }.map(String.init).joined(separator: " ")
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
    process.arguments = [
      "-e", "on run argv", "-e", "do shell script (item 1 of argv) with administrator privileges",
      "-e", "end run", cmd,
    ]
    process.standardOutput = pipe
    process.standardError = pipe
    process.terminationHandler = { p in
      let result = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
      DispatchQueue.main.async {
        let stopped = self.token == nil
        self.stop()
        self.running = false
        self.activity.map(ProcessInfo.processInfo.endActivity)
        self.activity = nil
        if result.contains("reset") || ["F0Md", "F1Md"].contains(where: { self.smc.read($0) == 1 })
        {
          self.message = "Manual mode detected. Check fans and restart."
        } else if stopped {
          self.message = "Session ended"
        } else if result.contains("thermal") {
          self.message = "Stopped due to thermal state or sensor error"
        } else {
          if result.contains("mode") {
            self.message = "Manual mode unconfirmed. Check fan status."
          } else if result.contains("target") {
            self.message = "Fan speed request was not confirmed."
          } else if result.contains("rpm") {
            self.message = "Fan speed feedback failed."
          } else if result.contains("busy") {
            self.message = "Fans unavailable or already controlled."
          } else if result.contains("-128") {
            self.message = "Authorization cancelled."
          } else {
            self.message = "Session interrupted or access denied."
          }
        }
      }
    }
    do { try process.run() } catch {
      stop()
      running = false
      activity.map(ProcessInfo.processInfo.endActivity)
      activity = nil
      message = "Authorization failed"
    }
  }
}
struct Panel: View {
  @ObservedObject var m: IFan
  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      HStack {
        Label("M2 Pro", systemImage: "fan").font(.title2.bold())
        Spacer()
        Text(m.message).foregroundStyle(.secondary).font(.callout)
      }
      HStack {
        metric("CPU", m.cpu)
        Spacer()
        metric("GPU", m.gpu)
        Spacer()
        metric("Fans · RPM", m.rpm)
      }.padding().background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
      VStack(spacing: 12) {
        HStack {
          Picker("Profile", selection: $m.profile) {
            ForEach(m.names.indices, id: \.self) { i in Text(m.names[i]).tag(i) }
          }
          Button("Add game…") { m.addGame() }.disabled(m.curves.count >= 256)
          if m.profile >= 4 {
            Button("Remove") {
              let i = m.profile
              m.profile = 0
              m.games.remove(at: i - 2)
              m.curves.remove(at: i)
            }
          }
        }
        Toggle("Control fans only while a listed game is running", isOn: $m.gamesOnly)
        Toggle("Use each game's own profile", isOn: $m.automatic)
        Text(
          (m.automatic ? "A running game uses its own profile." : "Games use the selected profile.")
            + (m.gamesOnly
              ? " Between games, macOS controls both fans. Sleep or quit ends the session." : "")
        ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if m.running && !m.waiting { Text("Current profile · " + m.names[m.active]).font(.caption) }
        Chart(0..<5, id: \.self) { i in
          LineMark(x: .value("°C", points[i]), y: .value("%", m.curves[m.profile][i])).symbol(
            .circle)
        }.chartYScale(domain: 0...100).chartXAxis { AxisMarks(values: points) }.frame(height: 105)
        ForEach(0..<5, id: \.self) { i in
          HStack {
            Text("\(points[i]) °C").frame(width: 48)
            if i < 4 {
              Slider(
                value: Binding(
                  get: { Double(m.curves[m.profile][i]) },
                  set: { v in
                    let lower = max([26, 30, 40, 60][i], i == 0 ? 0 : m.curves[m.profile][i - 1])
                    m.curves[m.profile][i] = min(m.curves[m.profile][i + 1], max(lower, Int(v)))
                  }), in: 25...100, step: 1
              ).accessibilityLabel("\(points[i]) degrees")
            } else {
              Text("Full speed").foregroundStyle(.secondary)
              Spacer()
            }
            Text("\(m.curves[m.profile][i])%").frame(width: 48)
          }.monospacedDigit()
        }
      }.disabled(m.running)
      HStack {
        Button("Reset profile") { m.curves[m.profile] = defaults[m.profile < 4 ? m.profile : 0] }
          .disabled(m.running)
        Spacer()
        Button(m.running ? "Stop and restore auto" : "Start session") {
          if m.running { m.stop() } else { m.start() }
        }.buttonStyle(.borderedProminent)
      }
      Text(
        "Experimental manual control uses the hotter of CPU and GPU. Closing this window keeps the session running."
      ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Menu("Export…") {
          Button("Selected profile") { m.exportProfiles(all: false) }
          Button("All profiles") { m.exportProfiles(all: true) }
        }.fixedSize()
        Button("Import…") { m.browse() }.disabled(m.running)
        Spacer()
        Text("Drop a profile JSON here").font(.caption).foregroundStyle(.secondary)
      }
      Divider()
      HStack {
        LoginToggle()
        Toggle("Menu bar temperature", isOn: $m.visible).toggleStyle(.switch).controlSize(
          .small)
        Spacer()
        Button("Quit") { NSApp.terminate(nil) }
      }
      Text("Open iFan Control from Spotlight when hidden.").font(.caption).foregroundStyle(
        .secondary)
    }.padding(22).frame(width: 460)
      .dropDestination(for: URL.self) { urls, _ in
        guard urls.count == 1, let url = urls.first else { return false }
        DispatchQueue.main.async { m.restore(url) }
        return true
      }
      .onChange(of: m.games) { UserDefaults.standard.set(m.games, forKey: "games") }
      .onChange(of: m.gamesOnly) { UserDefaults.standard.set(m.gamesOnly, forKey: "gamesOnly") }
      .onChange(of: m.automatic) { UserDefaults.standard.set(m.automatic, forKey: "automatic") }
      .onChange(of: m.visible) { m.display() }
      .onChange(of: m.profile) { UserDefaults.standard.set(m.profile, forKey: "profile") }
      .onChange(of: m.curves) { UserDefaults.standard.set(m.curves, forKey: "curves") }
  }
  func metric(_ name: String, _ value: String) -> some View {
    VStack(alignment: .leading) {
      Text(name).foregroundStyle(.secondary)
      Text(value).font(.title2.monospacedDigit().weight(.medium))
    }
  }
}

extension IFan {
  func exportProfiles(all: Bool) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.json]
    panel.nameFieldStringValue =
      all
      ? "iFan Profiles.json"
      : "iFan " + names[profile].replacingOccurrences(of: "/", with: "-") + ".json"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Profiles(curves, games, only: all ? nil : profile).save(url)
    } catch { NSAlert(error: error).runModal() }
  }
  func browse() {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.json]
    if panel.runModal() == .OK, let url = panel.url { restore(url) }
  }
  func restore(_ url: URL) {
    let alert = NSAlert()
    guard !running else {
      alert.messageText = "Stop the session before importing."
      alert.runModal()
      return
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    do {
      let incoming = try Profiles.load(url)
      let old = Profiles(curves, games)
      let result = try old.merging(incoming)
      let added = result.entries.count - old.entries.count
      let changed = zip(result.entries, old.entries).filter { $0 != $1 }.count
      alert.messageText = "Import profiles?"
      alert.informativeText =
        "New: \(added)  ·  Replaced: \(changed)\n"
        + incoming.entries.prefix(6).map(\.name).joined(separator: ", ")
        + (incoming.entries.count > 6 ? "…" : "")
      alert.addButton(withTitle: "Import")
      alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
      guard alert.runModal() == .alertFirstButtonReturn, !running else { return }
      curves = result.entries.map(\.percentages)
      games = result.entries.dropFirst(2).compactMap { e in e.bundleID.map { [e.name, $0] } }
      profile = result.entries.firstIndex(where: { $0.key == incoming.entries[0].key }) ?? 0
      message = "Profiles imported"
    } catch {
      alert.messageText = "Cannot import profiles"
      alert.informativeText =
        "Choose a valid iFan Control v1 JSON file. Your profiles are unchanged."
      alert.runModal()
    }
  }
}
