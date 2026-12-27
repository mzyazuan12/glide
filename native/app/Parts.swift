// What the pages in the notch are made of: white words on black, quiet boxes, and
// controls that look the same whether or not the keyboard is here. The ones of
// macOS turn grey in a window that is not in front, and this one never is.

import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

extension Color {
  static let glide = Color(white: 0.96) // what is on or chosen: white, whatever colour the pointer has
  static let first = Color(nsColor: Ink.first), second = Color(nsColor: Ink.second), third = Color(nsColor: Ink.third)
  static let box = Color(nsColor: Ink.box), fill = Color(nsColor: Ink.fill), over = Color(nsColor: Ink.over), alarm = Color(nsColor: Ink.alarm)
}
extension Animation {
  static var quick: Animation? { calm ? nil : .spring(response: 0.26, dampingFraction: 0.86) }
  static var slide: Animation? { calm ? .easeOut(duration: 0.12) : .spring(response: 0.36, dampingFraction: 0.9) }
}

// ── Controls ─────────────────────────────────────────────────────────────

struct Push: ButtonStyle {
  var strong = false, small = false
  @Environment(\.isEnabled) private var enabled
  @State private var over = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: small ? 12 : 13, weight: .medium)).lineLimit(1)
      .foregroundStyle(strong ? Color.black : Color.first)
      .padding(.horizontal, small ? 11 : 16).frame(height: small ? 24 : 30)
      .background(Capsule().fill(strong ? Color.white.opacity(over ? 1 : 0.94) : over ? Color.over : Color.fill))
      .contentShape(Capsule())
      .opacity(enabled ? 1 : 0.38)
      .scaleEffect(configuration.isPressed && !calm ? 0.96 : 1)
      .animation(.spring(response: 0.22, dampingFraction: 0.75), value: configuration.isPressed)
      .onHover { over = $0 }
  }
}

struct Flip: ToggleStyle {
  func makeBody(configuration: Configuration) -> some View {
    Capsule().fill(configuration.isOn ? Color.glide : Color.white.opacity(0.2)).frame(width: 36, height: 22)
      .overlay(alignment: configuration.isOn ? .trailing : .leading) { Circle().fill(configuration.isOn ? Color.black : .white).padding(2).shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5) }
      .contentShape(Capsule())
      .onTapGesture { withAnimation(.quick) { configuration.isOn.toggle() } }
      .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
  }
}

// A choice from many.
struct Pick<Value: Hashable>: View {
  let all: [(value: Value, name: String)]
  @Binding var value: Value
  var line = 0 // a rule after this many
  @State private var over = false
  var body: some View {
    Menu {
      ForEach(Array(all.enumerated()), id: \.offset) { index, item in
        if line > 0 && index == line { Divider() }
        Button { value = item.value } label: { if item.value == value { Label(item.name, systemImage: "checkmark") } else { Text(item.name) } }
      }
    } label: {
      HStack(spacing: 6) {
        Text(all.first { $0.value == value }?.name ?? "").font(.system(size: 13)).lineLimit(1).truncationMode(.middle)
        Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Color.second)
      }
      .foregroundStyle(Color.first)
      .padding(.leading, 11).padding(.trailing, 9).frame(height: 26)
      .background(Capsule().fill(over ? Color.over : Color.fill))
      .contentShape(Capsule())
    }
    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).frame(maxWidth: 250, alignment: .trailing).fixedSize()
    .onHover { over = $0 }
  }
}

// A choice from two or three.
struct Segments<Value: Hashable>: View {
  let all: [(value: Value, name: String)]
  @Binding var value: Value
  @Namespace private var place
  var body: some View {
    HStack(spacing: 2) {
      ForEach(Array(all.enumerated()), id: \.offset) { _, item in
        Text(item.name).font(.system(size: 12, weight: .medium)).fixedSize().foregroundStyle(item.value == value ? Color.first : Color.second)
          .padding(.horizontal, 11).frame(height: 22)
          .background { if item.value == value { Capsule().fill(Color.white.opacity(0.18)).matchedGeometryEffect(id: "chosen", in: place) } }
          .contentShape(Capsule())
          .onTapGesture { withAnimation(.quick) { value = item.value } }
          .accessibilityAddTraits(item.value == value ? [.isButton, .isSelected] : .isButton)
      }
    }
    .padding(2).background(Capsule().fill(Color.box))
  }
}

struct Line: ViewModifier {
  func body(content: Content) -> some View { content.textFieldStyle(.plain).font(.system(size: 13)).foregroundStyle(Color.first).padding(.horizontal, 10).frame(height: 28).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.white.opacity(0.09))) }
}
extension View { func line() -> some View { modifier(Line()) } }
// A line to fill in. Its hint has to be readable on black, which the usual one is not.
struct Entry: View {
  let hint: String
  @Binding var text: String
  var secret = false
  init(_ hint: String, text: Binding<String>, secret: Bool = false) { self.hint = hint; _text = text; self.secret = secret }
  var body: some View {
    Group { if secret { SecureField(hint, text: $text, prompt: Text(hint).foregroundColor(.third)) } else { TextField(hint, text: $text, prompt: Text(hint).foregroundColor(.third)) } }.line()
  }
}

// ── Boxes and rows ───────────────────────────────────────────────────────

struct Box<Content: View>: View {
  var title = ""
  @ViewBuilder var content: Content
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      if !title.isEmpty { Text(title).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.second).padding(.leading, 4).accessibilityAddTraits(.isHeader) }
      VStack(alignment: .leading, spacing: 0) { content }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.box))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
  }
}
struct Rule: View { var inset: CGFloat = 14; var body: some View { Rectangle().fill(Color.white.opacity(0.07)).frame(height: 1).padding(.leading, inset) } }
struct Row<Control: View>: View {
  let name: String
  var about = ""
  @ViewBuilder var control: Control
  var body: some View {
    HStack(spacing: 12) {
      VStack(alignment: .leading, spacing: 2) {
        Text(name).font(.system(size: 13)).foregroundStyle(Color.first)
        if !about.isEmpty { Hint(about) }
      }
      Spacer(minLength: 0)
      control
    }
    .padding(.horizontal, 14).padding(.vertical, about.isEmpty ? 6 : 9).frame(minHeight: 40)
  }
}
struct Hint: View {
  let text: String
  init(_ text: String) { self.text = text }
  var body: some View { Text(text).font(.system(size: 12)).foregroundStyle(Color.second).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true) }
}
struct Tick: View {
  var body: some View { Image(systemName: "checkmark").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Color.black).frame(width: 19, height: 19).background(Circle().fill(Color.glide)).transition(.scale(scale: 0.6).combined(with: .opacity)) }
}
// One of several rows that can be the chosen one.
struct Option<Extra: View>: View {
  let name: String, chosen: Bool
  var about = "", dim = false
  @ViewBuilder var extra: Extra
  let pick: () -> Void
  @State private var over = false
  var body: some View {
    Button(action: pick) {
      HStack(spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(dim ? Color.second : Color.first)
          if !about.isEmpty { Hint(about).multilineTextAlignment(.leading) }
        }
        Spacer(minLength: 0)
        extra
        ZStack { if chosen { Tick() } else { Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 1.2).frame(width: 19, height: 19) } }
      }
      .padding(.horizontal, 14).padding(.vertical, 9).frame(minHeight: 42)
      .background(over ? Color.white.opacity(0.05) : .clear).contentShape(Rectangle())
    }
    .buttonStyle(.plain).onHover { over = $0 }
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}
extension Option where Extra == EmptyView { init(name: String, chosen: Bool, about: String = "", dim: Bool = false, pick: @escaping () -> Void) { self.init(name: name, chosen: chosen, about: about, dim: dim, extra: { EmptyView() }, pick: pick) } }

// Puts views next to each other and goes on in the next line when it is full.
struct Flow: Layout {
  var gap: CGFloat = 6
  private func rows(_ width: CGFloat, _ views: Subviews) -> [(CGPoint, CGSize)] {
    var out: [(CGPoint, CGSize)] = [], x: CGFloat = 0, y: CGFloat = 0, tall: CGFloat = 0
    for view in views {
      var size = view.sizeThatFits(.unspecified)
      size.width = min(size.width, width)
      if x > 0 && x + size.width > width { x = 0; y += tall + gap; tall = 0 }
      out.append((CGPoint(x: x, y: y), size))
      x += size.width + gap
      tall = max(tall, size.height)
    }
    return out
  }
  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let rows = rows(proposal.width ?? 400, subviews)
    return CGSize(width: proposal.width ?? rows.map { $0.0.x + $0.1.width }.max() ?? 0, height: rows.map { $0.0.y + $0.1.height }.max() ?? 0)
  }
  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    for (view, row) in zip(subviews, rows(bounds.width, subviews)) { view.place(at: CGPoint(x: bounds.minX + row.0.x, y: bounds.minY + row.0.y), proposal: ProposedViewSize(row.1)) }
  }
}

// ── The model that steers Glide ──────────────────────────────────────────

final class Choice: ObservableObject {
  static let own = "own"
  @Published var tools: [Settings.Tool] = Settings.tools
  @Published var searching = false
  @Published var tool = "" { didSet { if tool != oldValue && !filling { offer(); keep() } } } // a tool's id, or `own`
  @Published var model = "" { didSet {
    if Settings.provider(oldValue) != Settings.provider(model) { key = ""; check = nil }
    if model != oldValue && !filling { keep() }
  } }
  @Published var endpoint = Settings.endpoint { didSet {
    if endpoint != oldValue && !filling {
      key = ""; check = nil
      Settings.endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
      keep()
    }
  } }
  @Published var effort = Settings.effort { didSet { if effort != oldValue && !filling { Settings.effort = effort; onChange() } } }
  @Published var key = ""
  @Published var check: (ok: Bool, text: String)?
  @Published var checking = false
  var onChange: () -> Void = {}, onCheck: () -> Void = {}
  private var filling = false

  var chosen: Settings.Tool? { tools.first { $0.id == tool } }
  var models: [String] { chosen?.models ?? Settings.models }
  private var spec: String { let written = model.trimmingCharacters(in: .whitespaces); return chosen.map { "\($0.id):\(written.isEmpty ? $0.models[0] : written)" } ?? (tool == Choice.own ? written : "") }
  var provider: String { Settings.provider(spec) }
  var use: String { Settings.use(spec) }
  var share: String { Settings.share(spec) }
  func label(_ model: String) -> String {
    let use = Settings.use("\(tool):\(model)")
    return model == "default" ? "The one set there" : use.isEmpty ? model : "\(model), \(use)"
  }
  var saved: Bool { complete && Settings.hasSavedKey(Settings.account(provider)) }
  var hasKey: Bool { !Settings.needsKey(spec) || saved }
  var complete: Bool { !tool.isEmpty && spec.contains(":") && !spec.hasSuffix(":") && (provider != "custom" || Settings.valid(Settings.endpoint)) }
  var ready: Bool { complete && Settings.model == spec && hasKey }

  func fill() {
    filling = true
    tools = Settings.tools
    endpoint = Settings.endpoint
    let now = Settings.model, provider = Settings.provider(now)
    if now.isEmpty { tool = "" } else if tools.contains(where: { $0.id == provider }) { tool = provider; model = String(now.dropFirst(provider.count + 1)) } else if !Settings.ownSignIn.contains(provider) { tool = Choice.own; model = now }
    effort = Settings.effort
    filling = false
  }

  private func offer() { key = ""; filling = true; model = models[0]; filling = false }
  private func keep() {
    check = nil
    guard complete else { return }
    Settings.model = spec
    onChange()
  }
  var temporary: Bool { Credentials.login.sessionOnly(Settings.account(provider)) }
  func save(sessionOnly: Bool = false) {
    let pasted = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !pasted.isEmpty, !provider.isEmpty else { return }
    guard complete else { return }
    guard testing != nil || Credentials.login.save(pasted, for: Settings.account(provider), sessionOnly: sessionOnly) else {
      check = (false, "The key could not be saved on this Mac. Choose Use for session to go on.")
      return
    }
    key = ""
    keep()
    objectWillChange.send()
  }
  func test() {
    save()
    guard key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
    if testing == nil, saved { Credentials.login.retry(Settings.account(provider)) }
    checking = true
    check = nil
    onCheck()
  }
}

struct ChoiceView: View {
  @ObservedObject var choice: Choice
  private func says(_ id: String) -> String { ["claude-code": "Uses your Claude sign-in", "codex": "Uses your ChatGPT sign-in", "grok": "Uses the Grok CLI account. Charges depend on your plan", "cursor": "Uses your Cursor sign-in", "opencode": "Uses the models you set up there"][id] ?? "" }
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Box {
        ForEach(choice.tools, id: \.id) { tool in
          Option(name: tool.name, chosen: choice.tool == tool.id, about: says(tool.id)) { withAnimation(.quick) { choice.tool = tool.id } }
          Rule()
        }
        Option(name: "A key of my own", chosen: choice.tool == Choice.own, about: "An API provider, a local model or your own server") { withAnimation(.quick) { choice.tool = Choice.own } }
      }
      if choice.searching && choice.tools.isEmpty { Hint("Looking for AI tools on this Mac…").padding(.leading, 4) }
      if !choice.tool.isEmpty { details.transition(.opacity) }
    }
  }

  @ViewBuilder private var details: some View {
    Box {
      if choice.tool == Choice.own {
        Row(name: "Provider") { Pick(all: Settings.providers.map { ($0.id, $0.name) }, value: Binding(get: { choice.provider }, set: { id in
          guard id != choice.provider else { return }
          choice.model = id + ":" + (Settings.providers.first { $0.id == id }?.example ?? "")
        })) }
        VStack(alignment: .leading, spacing: 8) {
          if choice.provider == "custom" { Entry("https://… address for chat completions", text: $choice.endpoint) }
          Entry("Model ID", text: Binding(get: { String(choice.model.dropFirst(choice.provider.count + 1)) }, set: { choice.model = choice.provider + ":" + $0 })).accessibilityLabel("Model ID")
          if Settings.needsKey(choice.model) || choice.provider == "custom" {
            HStack(spacing: 8) {
              Entry(choice.temporary ? "In memory until Glide quits" : choice.saved ? "Key saved. Paste a new one to replace it" : choice.provider == "custom" ? "Key, if it needs one" : "Paste your key", text: $choice.key, secret: true).onSubmit { choice.save() }
              if !choice.key.isEmpty {
                Button("Save") { choice.save() }.buttonStyle(Push(small: true)).disabled(!choice.complete).help("Keeps the key in your Keychain")
                Button("Use for session") { choice.save(sessionOnly: true) }.buttonStyle(Push(small: true)).disabled(!choice.complete).help("Keeps the key in memory until Glide quits")
              }
            }
          }
          Hint(choice.provider == "xai" ? "Billed by the xAI API. The model has to accept pictures." : "The model has to accept pictures. Keys stay in your Keychain.")
          if !choice.use.isEmpty { Hint("Usually \(choice.use). Your provider bills it.") }
        }.padding(.horizontal, 14).padding(.bottom, 12)
      } else {
        Row(name: "Model", about: choice.share.isEmpty ? "" : "A task usually takes \(choice.share).") {
          Pick(all: (choice.models.contains(choice.model) ? choice.models : choice.models + [choice.model]).map { ($0, choice.label($0)) }, value: $choice.model)
        }
        Rule()
        Row(name: "Reasoning") { Segments(all: Settings.efforts.map { ($0.value, $0.name) }, value: $choice.effort) }
      }
    }
    HStack(spacing: 10) {
      Button(choice.checking ? "Asking…" : "Try it") { choice.test() }.buttonStyle(Push(small: true)).disabled(!choice.complete || choice.checking || !choice.hasKey && choice.key.isEmpty)
      if let check = choice.check { Text(check.text).font(.system(size: 12)).foregroundStyle(check.ok ? Color.first : Color.alarm).fixedSize(horizontal: false, vertical: true) } else { Hint("Sends one small test picture.") }
    }.padding(.leading, 2)
  }
}

// ── What macOS has to allow ──────────────────────────────────────────────

final class Access: ObservableObject {
  enum Kind: String, CaseIterable { case screen, control, microphone, files }
  @Published var allowed: Set<Kind> = []
  @Published var asked: Set<Kind> = []
  private var timer: Timer?

  static var microphoneAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

  // macOS has no question for this one. Its own list of permissions opens only for an app that
  // has it, and trying puts Glide into the list in System Settings.
  static var files: Bool {
    let list = open(NSHomeDirectory() + "/Library/Application Support/com.apple.TCC/TCC.db", O_RDONLY)
    guard list >= 0 else { return false }
    close(list)
    return true
  }

  // macOS tells a running app about the screen only after a restart, a new
  // program at once. The helper is started again for every task anyway.
  static func screen() -> Bool {
    if CGPreflightScreenCaptureAccess() { return true }
    let helper = Process(), out = Pipe()
    helper.executableURL = URL(fileURLWithPath: Engine.folder + "/bin/livedesk")
    helper.arguments = ["access"]
    helper.standardOutput = out
    helper.standardError = FileHandle.nullDevice
    guard (try? helper.run()) != nil else { return false }
    helper.waitUntilExit()
    return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).contains("\"screen\":true")
  }

  func look() {
    if let testing { allowed = testing.hasSuffix("+") ? Set(Kind.allCases) : [.control]; return }
    DispatchQueue.global(qos: .userInitiated).async {
      var now: Set<Kind> = []
      if Access.screen() { now.insert(.screen) }
      if AXIsProcessTrusted() { now.insert(.control) }
      if Access.microphoneAllowed { now.insert(.microphone) }
      if Access.files { now.insert(.files) }
      DispatchQueue.main.async { if now != self.allowed { withAnimation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.7)) { self.allowed = now }; Shortcut.shared.check() } }
    }
  }
  func watch(_ on: Bool) {
    timer?.invalidate()
    timer = nil
    guard on else { return }
    look()
    timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in self?.look() }
  }

  func ask(_ kind: Kind) {
    guard !allowed.contains(kind) else { return }
    asked.insert(kind)
    guard testing == nil else { return }
    switch kind {
    case .screen: if !CGRequestScreenCaptureAccess() { Access.page(kind) }
    case .control: if !AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary) { Access.page(kind) }
    case .microphone:
      if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined { AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.look() } } } else { Access.page(kind) }
    case .files: Access.page(kind)
    }
  }

  static func page(_ kind: Kind) {
    let page = [Kind.screen: "Privacy_ScreenCapture", .control: "Privacy_Accessibility", .microphone: "Privacy_Microphone", .files: "Privacy_AllFiles"][kind]!
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
  }
}

struct AccessView: View {
  @ObservedObject var access: Access
  private let rows: [(Access.Kind, String, String, String)] = [
    (.screen, "rectangle.dashed.badge.record", "Screen Recording", "To see what is on your screen, only while it works"),
    (.control, "cursorarrow", "Accessibility", "To move the pointer, click and type for you"),
    (.microphone, "mic", "Microphone", "If you want to talk. Speech stays on this Mac"),
    (.files, "folder", "Full Disk Access", "To find, open and move files anywhere on your Mac"),
  ]
  static func next(_ access: Access) -> Access.Kind? { Access.Kind.allCases.first { !access.allowed.contains($0) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Box {
        ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
          let (kind, symbol, name, about) = row, on = access.allowed.contains(kind)
          if index > 0 { Rule(inset: 50) }
          HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.first).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
              Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first)
              Hint(about)
            }.frame(maxWidth: .infinity, alignment: .leading)
            if on { Tick().accessibilityLabel("Allowed") } else { Button("Allow") { access.ask(kind) }.buttonStyle(Push(strong: AccessView.next(access) == kind, small: true)).guided(AccessView.next(access) == kind).accessibilityLabel("Allow \(name)") }
          }.padding(.horizontal, 14).padding(.vertical, 10)
        }
      }
      let waits = access.asked.subtracting(access.allowed)
      if !waits.isEmpty { Hint("Turn on Glide in the list macOS shows. The tick appears here by itself\(waits.contains(.files) ? ", for Full Disk Access once macOS has opened Glide again" : ""). If it is on already, switch it off and on once.").padding(.horizontal, 4).transition(.opacity) }
    }
  }
}

// How much Glide does by itself. Only a click here changes it: neither a model nor
// something that was heard can.
struct PermissionLevel: View {
  @ObservedObject var panel: Panel
  var full = false // with its explanation, and Terminal commands
  @State private var terminal = Settings.terminal
  static func about(_ level: String) -> String {
    switch level {
    case "ask": return "Glide waits for your yes before it sends, pays, deletes, posts, installs or changes something."
    case "bypass": return "Glide never asks and never waits. It also sends, pays, deletes and installs right away when a task needs it."
    default: return "Glide does what you ask for. It checks with you only when something risky was not part of it."
    }
  }
  var body: some View {
    let level = Binding(get: { panel.permission }, set: { guard $0 != "bypass" || Hand.pressed else { return }; panel.permission = $0; Settings.permission = $0; panel.choice.onChange() })
    VStack(alignment: .leading, spacing: 8) {
      Box {
        Row(name: "Permission") { Segments(all: Settings.permissions.map { ($0.value, $0.name) }, value: level) }
        if full { Rule(); Row(name: "Terminal commands") { Toggle("Terminal commands", isOn: $terminal).toggleStyle(Flip()).labelsHidden() } }
      }
      if full || panel.permission == "bypass" { Hint(PermissionLevel.about(panel.permission)).padding(.horizontal, 4) }
      if full { Hint(panel.permission == "bypass" ? "Three things stay off: administrator commands, erasing disks, and reading your saved passwords and keys. Esc twice stops Glide at any time." : "Deleted files go to the Trash.").padding(.horizontal, 4) }
    }.onChange(of: terminal) { value in
      guard value != Settings.terminal else { return }
      guard !value || Hand.pressed else { terminal = false; return }
      Settings.terminal = value
      panel.choice.onChange()
    }
  }
}

// Apps that stay out of every picture, and that Glide never reads or uses.
struct PrivateApps: View {
  @ObservedObject var panel: Panel
  @State private var apps = Settings.privateApps
  private static func at(_ id: String) -> URL? { NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) }
  private static func name(_ id: String) -> String { at(id).map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? id }
  private func keep(_ next: [String]) { withAnimation(.easeOut(duration: 0.16)) { apps = next }; Settings.privateApps = next; panel.choice.onChange() }
  // The ones that are open now, which is where somebody looks first.
  private var open: [(id: String, name: String)] {
    NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.processIdentifier != getpid() }.compactMap { app in app.bundleIdentifier.map { ($0, app.localizedName ?? $0) } }
      .filter { one in !apps.contains(one.0) }.sorted { $0.1.localizedCaseInsensitiveCompare($1.1) == .orderedAscending }.map { (id: $0.0, name: $0.1) }
  }
  private func pick() {
    let ask = NSOpenPanel()
    ask.directoryURL = URL(fileURLWithPath: "/Applications")
    ask.allowedContentTypes = [.application]
    ask.prompt = "Keep private"
    NSApp.activate(ignoringOtherApps: true)
    ask.begin { answer in if answer == .OK, let url = ask.url, let id = Bundle(url: url)?.bundleIdentifier, !apps.contains(id) { keep(apps + [id]) } }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Box {
        Row(name: "Private apps") {
          Menu("Add") { ForEach(open, id: \.id) { one in Button(one.name) { keep(apps + [one.id]) } }; Divider(); Button("Other…") { pick() } }
            .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Add a private app")
        }
        ForEach(apps, id: \.self) { id in
          Rule(inset: 46)
          HStack(spacing: 10) {
            Image(nsImage: PrivateApps.at(id).map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage()).resizable().frame(width: 20, height: 20)
            Text(PrivateApps.name(id)).font(.system(size: 13)).foregroundStyle(Color.first).lineLimit(1)
            Spacer(minLength: 0)
            Button { keep(apps.filter { $0 != id }) } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.second).frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Remove \(PrivateApps.name(id))")
          }.padding(.horizontal, 14).frame(height: 36)
        }
      }
      Hint("Glide can't see these apps, and doesn't click or type in them. Good for a password manager or a bank.").padding(.horizontal, 4)
    }
  }
}

// ── The names it knows ───────────────────────────────────────────────────

final class Known: ObservableObject {
  @Published var words = Words.shared.words
  @Published var swaps = Words.shared.swaps
  init() { Words.shared.onChange = { [weak self] in DispatchQueue.main.async { self?.words = Words.shared.words; self?.swaps = Words.shared.swaps } } }
}

struct Chip: View {
  let text: String, learned: Bool, remove: () -> Void
  @State private var over = false
  var body: some View {
    HStack(spacing: 5) {
      Text(text).font(.system(size: 12.5)).foregroundStyle(Color.first).lineLimit(1)
      Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color.second).frame(width: 14, height: 14).contentShape(Rectangle()) }.buttonStyle(.plain).opacity(over ? 1 : 0.6).accessibilityLabel("Remove \(text)")
    }
    .padding(.leading, 11).padding(.trailing, 7).frame(height: 26)
    .background(Capsule().fill(over ? Color.over : Color.fill))
    .onHover { over = $0 }
    .help(learned ? "Learned from a correction" : "Added by you")
    .transition(.scale(scale: 0.9).combined(with: .opacity))
  }
}

struct AddWord: View {
  @State private var word = ""
  var hint = "Add a name or a word"
  var body: some View {
    HStack(spacing: 8) {
      Entry(hint, text: $word).onSubmit(add)
      Button("Add", action: add).buttonStyle(Push(small: true)).disabled(word.trimmingCharacters(in: .whitespaces).count < 2)
    }
  }
  private func add() {
    withAnimation(.quick) { word.split(separator: ",").forEach { Words.shared.add(String($0)) } }
    word = ""
  }
}

// ── The pointer that shows what to do next ───────────────────────────────

struct Guided: PreferenceKey {
  static var defaultValue: Anchor<CGRect>?
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
extension View { func guided(_ on: Bool = true) -> some View { anchorPreference(key: Guided.self, value: .bounds) { on ? $0 : nil } } }
