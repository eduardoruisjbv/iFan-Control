import Charts
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

@main @MainActor final class IFan: NSObject, NSApplicationDelegate, NSMenuDelegate,
  ObservableObject
{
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
  let service = SMAppService.daemon(plistName: Session.daemon)
  @Published var serviceStatus = SMAppService.Status.notRegistered
  // The session runs through the approved background service instead of a password prompt.
  var background = false
  var sessionURL: URL { URL.homeDirectory.appending(path: Session.file) }
  var paused: Bool {
    get { UserDefaults.standard.bool(forKey: "paused") }
    set { UserDefaults.standard.set(newValue, forKey: "paused") }
  }
  @Published var logging = UserDefaults.standard.bool(forKey: "logging") {
    didSet { UserDefaults.standard.set(logging, forKey: "logging") }
  }
  var log: FileHandle?
  static let logs = URL.libraryDirectory.appending(path: "Logs/iFan Control")
  @Published var running = false
  @Published var message = "Monitoring"
  @Published var cpu = "–"
  @Published var gpu = "–"
  @Published var battery = "–"
  @Published var rpm = "–"
  @Published var visible = !UserDefaults.standard.bool(forKey: "hidden")
  @Published var customs = IFan.loadCustoms() {
    didSet { UserDefaults.standard.set(try? JSONEncoder().encode(customs), forKey: "customs") }
  }
  @Published var base = UserDefaults.standard.integer(forKey: "base") {
    didSet { UserDefaults.standard.set(base, forKey: "base") }
  }
  @Published var selected = 0
  @Published var active = 0
  @Published var detected: [String]?
  var names: [String] { ["Optimized", "Studio"] + customs.map(\.name) }

  static func loadCustoms() -> [Custom] {
    let d = UserDefaults.standard
    if let data = d.data(forKey: "customs") {
      return ((try? JSONDecoder().decode([Custom].self, from: data)) ?? []).filter(\.valid)
    }
    let migrated = migrateLegacy(
      d.array(forKey: "curves") as? [[Int]] ?? [], d.array(forKey: "games") as? [[String]] ?? [])
    if d.object(forKey: "base") == nil && d.integer(forKey: "profile") == studioMode {
      d.set(studioMode, forKey: "base")
    }
    for k in ["curves", "games", "profile", "automatic", "gamesOnly"] { d.removeObject(forKey: k) }
    d.set(try? JSONEncoder().encode(migrated), forKey: "customs")
    return migrated
  }
  func newProfile(name: String? = nil, app: String? = nil) {
    var title = name ?? "New Profile"
    var n = 2
    while names.contains(title) {
      title = (name ?? "New Profile") + " " + String(n)
      n += 1
    }
    customs.append(Custom(name: title, percentages: newCurve, apps: app.map { [$0] } ?? []))
    selected = customs.count + 1
  }
  func rename(_ i: Int, _ name: String) {
    var p = customs[i]
    p.name = name
    if p.valid && !customs.enumerated().contains(where: { $0.offset != i && $0.element.name == name })
    {
      customs[i] = p
    }
  }
  func bind(_ i: Int, _ app: String) {
    let a = app.trimmingCharacters(in: .whitespaces)
    var p = customs[i]
    guard !p.apps.contains(a) else { return }
    p.apps.append(a)
    if p.valid { customs[i] = p }
  }
  func bindApp(_ i: Int) {
    let panel = NSOpenPanel()
    panel.allowedContentTypes = [.applicationBundle]
    panel.directoryURL = URL(fileURLWithPath: "/Applications")
    guard panel.runModal() == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier
    else { return }
    bind(i, id)
  }
  func ignore(_ id: String) {
    let d = UserDefaults.standard
    d.set((d.stringArray(forKey: "ignored") ?? []) + [id], forKey: "ignored")
    detected = nil
  }
  // Bundle IDs and executable names of apps, plus every process name, so profiles can follow
  // games that are not app bundles.
  func runningNames() -> Set<String> {
    var names = Set<String>()
    for app in NSWorkspace.shared.runningApplications {
      if let id = app.bundleIdentifier { names.insert(id) }
      if let exe = app.executableURL?.lastPathComponent { names.insert(exe) }
    }
    var pids = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
    let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
    var buffer = [CChar](repeating: 0, count: 256)
    for pid in pids.prefix(max(0, Int(count))) where proc_name(pid, &buffer, 256) > 0 {
      names.insert(String(cString: buffer))
    }
    return names
  }
  func detect() {
    let bound = Set(customs.flatMap(\.apps))
    let ignored = Set(UserDefaults.standard.stringArray(forKey: "ignored") ?? [])
    let found = NSWorkspace.shared.runningApplications.lazy.compactMap { app -> [String]? in
      guard let id = app.bundleIdentifier, let url = app.bundleURL, !bound.contains(id),
        !ignored.contains(id),
        knownGames.contains(id) || url.path.contains("/steamapps/")
          || (Bundle(url: url)?.object(forInfoDictionaryKey: "LSApplicationCategoryType") as? String)?
            .contains("games") == true
      else { return nil }
      return [app.localizedName ?? url.deletingPathExtension().lastPathComponent, id]
    }.first
    if detected != found { detected = found }
  }
  func updateProfile() {
    let i = sessionProfile(
      customs.map(\.apps), customs.isEmpty ? [] : runningNames(), base: base)
    if active != i { active = i }
    if background {
      do {
        let dir = sessionURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try JSONEncoder().encode(
          Session(pid: getpid(), mode: i, curves: customs.map(\.percentages))
        ).write(to: sessionURL, options: .atomic)
      } catch { stop() }
      return
    }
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
    if ![optimizedMode, studioMode].contains(base) { base = optimizedMode }
    selected = base
    window = NSWindow(contentViewController: NSHostingController(rootView: Panel(m: self)))
    window.title = "iFan Control"
    window.styleMask = [.titled, .closable, .miniaturizable]
    window.isReleasedWhenClosed = false
    window.center()
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(stop), name: NSWorkspace.willSleepNotification, object: nil)
    NSWorkspace.shared.notificationCenter.addObserver(
      self, selector: #selector(resumeService), name: NSWorkspace.didWakeNotification, object: nil)
    serviceStatus = service.status
    display()
    resumeService()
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
      let menu = NSMenu()
      menu.delegate = self
      item?.menu = menu
      item?.button?.imagePosition = .imageLeading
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
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ title: String, _ action: Selector?, tag: Int = 0, on: Bool = false) {
      let i = NSMenuItem(title: title, action: action, keyEquivalent: "")
      i.target = self
      i.tag = tag
      i.state = on ? .on : .off
      menu.addItem(i)
    }
    add(running ? message : "Monitoring", nil)
    if running && active >= 2 && names.indices.contains(active) {
      add("Profile in use · " + names[active], nil)
    }
    menu.addItem(.separator())
    add("Optimized", #selector(pick(_:)), tag: optimizedMode, on: base == optimizedMode)
    add("Studio", #selector(pick(_:)), tag: studioMode, on: base == studioMode)
    menu.addItem(.separator())
    add(running ? "Stop and restore auto" : "Start session", #selector(toggleSession))
    add("Open iFan Control…", #selector(show))
    menu.addItem(.separator())
    add("Quit iFan Control", #selector(NSApplication.terminate(_:)))
    menu.items.last?.target = NSApp
  }
  @objc func pick(_ sender: NSMenuItem) { base = sender.tag }
  @objc func toggleSession() { running ? pause() : resume() }
  func pause() {
    paused = true
    stop()
  }
  func resume() {
    paused = false
    start()
  }
  // Starts a session by itself once the service is approved, at launch and after wake.
  @objc func resumeService() {
    if service.status == .enabled && !paused && !running { start() }
  }
  func setService(_ on: Bool) {
    do {
      if on {
        try service.register()
      } else {
        if background { stop() }
        try service.unregister()
      }
    } catch {
      if on && service.status == .requiresApproval {
        SMAppService.openSystemSettingsLoginItems()
      } else {
        message = error.localizedDescription
      }
    }
    serviceStatus = service.status
  }
  func record(_ a: Double?, _ b: Double?, _ c: Double?) {
    guard logging, token != nil else { return }
    if log == nil {
      let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
      let url = Self.logs.appending(path: "iFan " + stamp + ".csv")
      try? FileManager.default.createDirectory(at: Self.logs, withIntermediateDirectories: true)
      guard FileManager.default.createFile(
        atPath: url.path, contents: Data("time,profile,cpu,gpu,battery,fan0,fan1,manual\n".utf8))
      else { return }
      log = try? FileHandle(forWritingTo: url)
      _ = try? log?.seekToEnd()
    }
    let fans = ["F0Ac", "F1Ac"].map { smc.read($0) }
    let manual = ["F0Md", "F1Md"].allSatisfy { smc.read($0) == 1 }
    let name = names.indices.contains(active) ? names[active] : ""
    let fields =
      [ISO8601DateFormatter().string(from: Date()), "\"" + name.replacingOccurrences(of: "\"", with: "\"\"") + "\""]
      + ([a, b, c] + fans).map { $0.map { String(format: "%.1f", $0) } ?? "" } + [manual ? "1" : "0"]
    try? log?.write(contentsOf: Data((fields.joined(separator: ",") + "\n").utf8))
  }
  func temp(_ v: Double?) -> String { v.map { String(format: "%.0f°", $0) } ?? "–" }
  @objc func tick() {
    if token != nil {
      if conflict {
        stop()
        message = "Another controller is running"
      } else {
        updateProfile()
      }
    }
    let a = smc.cpu
    let b = smc.gpu
    let c = smc.battery
    record(a, b, c)
    if serviceStatus != service.status {
      serviceStatus = service.status
      resumeService()
    }
    // iGameMode shows these next to the game and treats data older than 10 s as iFan closed.
    UserDefaults.standard.set(
      [
        "cpu": a ?? -1, "gpu": b ?? -1, "battery": c ?? -1,
        "profile": token != nil && names.indices.contains(active) ? names[active] : "",
        "time": Date().timeIntervalSince1970,
      ], forKey: "live")
    if !visible && !window.isVisible { return }
    item?.button?.title = temp([a, b].compactMap { $0 }.max())
    item?.button?.image =
      running ? NSImage(systemSymbolName: "fan.fill", accessibilityDescription: "Fan session on") : nil
    if window.isVisible {
      cpu = temp(a)
      gpu = temp(b)
      battery = temp(c)
      rpm = ["F0Ac", "F1Ac"].map { smc.read($0).map { String(format: "%.0f", $0) } ?? "–" }.joined(
        separator: " / ")
      if !running { detect() }
      if token != nil {
        let modes = ["F0Md", "F1Md"].map { smc.read($0) }
        if modes.allSatisfy({ $0 == 1 }) {
          message = "Active"
        } else if active == studioMode && modes.allSatisfy({ [0, 3].contains($0) }) {
          message = "Studio · macOS below 70°"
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
    try? log?.close()
    log = nil
    guard token != nil else { return }
    token = nil
    if background {
      try? FileManager.default.removeItem(at: sessionURL)
      background = false
      running = false
      activity.map(ProcessInfo.processInfo.endActivity)
      activity = nil
      message = "Automatic"
    } else {
      unlink(path)
      message = "Stopping…"
    }
  }
  func start() {
    guard !running else { return }
    guard !conflict else {
      message = "Quit Macs Fan Control first."
      return
    }
    guard customs.count <= maxCustom, customs.allSatisfy(\.valid) else {
      message = "Check your profiles"
      return
    }
    if service.status == .enabled {
      token = "service"
      background = true
      updateProfile()
      guard token != nil else {
        message = "Could not write the session file"
        return
      }
      running = true
      activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep, reason: "Fan session heartbeat")
      message = "Starting…"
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
    updateProfile()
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
      ([quoted, String(getpid()), id] + customs.flatMap(\.percentages).map(String.init))
      .joined(separator: " ")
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

let descriptions = [
  "Health-first automatic control. Follows a 10-second average of the hottest CPU or GPU sensor to hold about 70–75 °C under sustained load, stays quiet in light use and adds airflow when the battery passes 35 °C. Full speed only above 90 °C or with a 40 °C battery.",
  "macOS controls the fans until 70 °C. Above that, a steady ramp for editing and long renders takes over, and macOS gets control back below 64 °C. Battery heat still adds airflow.",
]

struct Panel: View {
  @ObservedObject var m: IFan
  @State var process = ""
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
        metric("Battery", m.battery)
        Spacer()
        metric("Fans · RPM", m.rpm)
      }.padding().background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 12))
      if let d = m.detected, !m.running {
        HStack {
          Label(d[0] + " is running", systemImage: "gamecontroller")
          Spacer()
          Button("Create profile") { m.newProfile(name: d[0], app: d[1]) }
          Button("Ignore") { m.ignore(d[1]) }
        }.font(.callout)
      }
      Picker("Default", selection: $m.base) {
        Text("Optimized").tag(optimizedMode)
        Text("Studio").tag(studioMode)
      }.pickerStyle(.segmented)
      VStack(alignment: .leading, spacing: 12) {
        HStack {
          Picker("Profile", selection: $m.selected) {
            ForEach(m.names.indices, id: \.self) { i in Text(m.names[i]).tag(i) }
          }
          Button("New Profile") { m.newProfile() }.disabled(m.customs.count >= maxCustom)
        }
        if m.selected < 2 {
          Text(descriptions[m.selected]).font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
          Text(
            "Profiles you create take over while one of their apps or processes is running. Otherwise the default above applies."
          ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if m.customs.indices.contains(m.selected - 2) {
          editor(m.selected - 2)
        }
      }.disabled(m.running)
      if m.running && m.names.indices.contains(m.active) {
        Text("Current profile · " + m.names[m.active]).font(.caption)
      }
      HStack {
        if m.selected >= 2 {
          Button("Reset curve") { m.customs[m.selected - 2].percentages = newCurve }
            .disabled(m.running)
          Button("Delete profile") {
            let i = m.selected - 2
            m.selected = m.base
            m.customs.remove(at: i)
          }.disabled(m.running)
        }
        Spacer()
        Button(m.running ? "Stop and restore auto" : "Start session") {
          if m.running { m.pause() } else { m.resume() }
        }.buttonStyle(.borderedProminent)
      }
      Text(
        "Experimental manual control uses the hotter of CPU and GPU. Closing this window keeps the session running."
      ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Menu("Export…") {
          Button("Selected profile") { m.exportProfiles(all: false) }.disabled(m.selected < 2)
          Button("All profiles") { m.exportProfiles(all: true) }.disabled(m.customs.isEmpty)
        }.fixedSize()
        Button("Import…") { m.browse() }.disabled(m.running)
        Spacer()
        Text("Drop a profile JSON here").font(.caption).foregroundStyle(.secondary)
      }
      Divider()
      HStack {
        Toggle(
          "Control without password",
          isOn: Binding(
            get: { [.enabled, .requiresApproval].contains(m.serviceStatus) },
            set: { m.setService($0) })
        ).toggleStyle(.switch).controlSize(.small)
        Spacer()
        if m.serviceStatus == .requiresApproval {
          Button("Approve in Settings…") { SMAppService.openSystemSettingsLoginItems() }
        }
      }
      Text(
        m.serviceStatus == .requiresApproval
          ? "Allow iFan Control in Login Items & Extensions. Sessions then start with the app and resume after sleep."
          : "A background service, approved once in Login Items, starts sessions with the app and after sleep without the password. Fans return to macOS whenever iFan quits."
      ).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      HStack {
        Toggle("Record session log", isOn: $m.logging).toggleStyle(.switch).controlSize(.small)
        Spacer()
        Button("Show logs") {
          try? FileManager.default.createDirectory(at: IFan.logs, withIntermediateDirectories: true)
          NSWorkspace.shared.open(IFan.logs)
        }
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
    }.padding(22).frame(width: 480)
      .dropDestination(for: URL.self) { urls, _ in
        guard urls.count == 1, let url = urls.first else { return false }
        DispatchQueue.main.async { m.restore(url) }
        return true
      }
      .onChange(of: m.visible) { m.display() }
  }
  @ViewBuilder func editor(_ p: Int) -> some View {
    TextField("Name", text: Binding(get: { m.customs[p].name }, set: { m.rename(p, $0) }))
    VStack(alignment: .leading, spacing: 6) {
      Text("Runs with").font(.caption).foregroundStyle(.secondary)
      ForEach(m.customs[p].apps, id: \.self) { a in
        HStack {
          Text(a).lineLimit(1).truncationMode(.middle)
          Spacer()
          Button("Remove " + a, systemImage: "minus.circle") {
            m.customs[p].apps.removeAll { $0 == a }
          }.labelStyle(.iconOnly).buttonStyle(.borderless)
        }.font(.callout)
      }
      HStack {
        Button("Add app…") { m.bindApp(p) }
        TextField("or process name", text: $process).onSubmit {
          m.bind(p, process)
          process = ""
        }
        Button("Add") {
          m.bind(p, process)
          process = ""
        }.disabled(process.trimmingCharacters(in: .whitespaces).isEmpty)
      }
    }
    Chart(0..<5, id: \.self) { i in
      LineMark(x: .value("°C", points[i]), y: .value("%", m.customs[p].percentages[i])).symbol(
        .circle)
    }.chartYScale(domain: 0...100).chartXAxis { AxisMarks(values: points) }.frame(height: 105)
    ForEach(0..<5, id: \.self) { i in
      HStack {
        Text("\(points[i]) °C").frame(width: 48)
        if i < 4 {
          Slider(
            value: Binding(
              get: { Double(m.customs[p].percentages[i]) },
              set: { v in
                let c = m.customs[p].percentages
                let lower = max([26, 30, 40, 60][i], i == 0 ? 0 : c[i - 1])
                m.customs[p].percentages[i] = min(c[i + 1], max(lower, Int(v)))
              }), in: 25...100, step: 1
          ).accessibilityLabel("\(points[i]) degrees")
        } else {
          Text("Full speed").foregroundStyle(.secondary)
          Spacer()
        }
        Text("\(m.customs[p].percentages[i])%").frame(width: 48)
      }.monospacedDigit()
    }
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
      : "iFan " + names[selected].replacingOccurrences(of: "/", with: "-") + ".json"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do {
      try Profiles(all ? customs : [customs[selected - 2]]).save(url)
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
      let result = incoming.merged(into: customs)
      try Profiles(result).validate()
      let added = result.count - customs.count
      alert.messageText = "Import profiles?"
      alert.informativeText =
        "New: \(added)  ·  Replaced: \(incoming.entries.count - added)\n"
        + incoming.entries.prefix(6).map(\.name).joined(separator: ", ")
        + (incoming.entries.count > 6 ? "…" : "")
      alert.addButton(withTitle: "Import")
      alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
      guard alert.runModal() == .alertFirstButtonReturn, !running else { return }
      customs = result
      selected = (result.firstIndex { $0.name == incoming.entries[0].name } ?? -2) + 2
      message = "Profiles imported"
    } catch {
      alert.messageText = "Cannot import profiles"
      alert.informativeText =
        "Choose a valid iFan Control profile file with at least one app profile. Your profiles are unchanged."
      alert.runModal()
    }
  }
}
