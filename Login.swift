import ServiceManagement
import SwiftUI

struct LoginToggle: View {
  @State private var state = SMAppService.mainApp.status
  @State private var failure: String?
  static var launchedAtLogin: Bool {
    let event = NSAppleEventManager.shared().currentAppleEvent
    return event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
      == AEKeyword(keyAELaunchedAsLogInItem)
  }
  static func handleCommand() -> Bool {
    guard CommandLine.arguments.count == 2 else { return false }
    let option = CommandLine.arguments[1]
    guard ["--enable-login", "--login-status"].contains(option) else { return false }
    let service = SMAppService.mainApp
    if option == "--enable-login" && (service.status == .notRegistered || service.status == .notFound) {
      do { try service.register() } catch {
        print(error)
        exit(1)
      }
    }
    print("Login status:", service.status.rawValue, "enabled:", service.status == .enabled)
    return true
  }
  var body: some View {
    HStack {
      Toggle(
        "Open at login",
        isOn: Binding(
          get: { state == .enabled },
          set: { on in
            let service = SMAppService.mainApp
            do {
              if on { try service.register() } else { try service.unregister() }
            } catch { failure = error.localizedDescription }
            state = service.status
          })
      ).toggleStyle(.switch).controlSize(.small).disabled(state == .requiresApproval)
      if state == .requiresApproval {
        Button("Review in Settings…") { SMAppService.openSystemSettingsLoginItems() }
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification))
    { _ in state = SMAppService.mainApp.status }
    .alert(
      "Login item could not be updated",
      isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })
    ) {
      Button("OK") { failure = nil }
    } message: {
      Text(failure ?? "")
    }
  }
}
