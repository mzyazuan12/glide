// What the setup and the settings are made of, in the look of the bubble.

import AppKit
import AVFoundation
import ServiceManagement
import SwiftUI

private let gold = yellow
extension Color { static let glide = Color(nsColor: gold) }

// The ground of a window: the desktop shines through a little, words stay clear.
struct Ground: View { var body: some View { ZStack { Backdrop(); Color(nsColor: .windowBackgroundColor).opacity(0.62) }.ignoresSafeArea() } }

final class Window: NSWindow {
  init(_ title: String, _ size: NSSize, _ content: some View) {
    super.init(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: true)
    self.title = title
    titleVisibility = .hidden
    titlebarAppearsTransparent = true
    isMovableByWindowBackground = true
    isReleasedWhenClosed = false
    contentView = NSHostingView(rootView: content)
    center()
  }
  override func constrainFrameRect(_ frame: NSRect, to screen: NSScreen?) -> NSRect { testing == nil ? super.constrainFrameRect(frame, to: screen) : frame }

  // Brings it to the front. In tests it stays off the screen.
  func open(as name: String) {
    if testing != nil { ignoresMouseEvents = true; setFrameOrigin(NSPoint(x: 2 - frame.width, y: 200)); orderBack(nil); FileHandle.standardError.write(Data("\(name) \(windowNumber)\n".utf8)); return }
    NSApp.activate(ignoringOtherApps: true)
    makeKeyAndOrderFront(nil)
  }
}

private struct Backdrop: NSViewRepresentable {
  func makeNSView(context: Context) -> NSVisualEffectView { let view = NSVisualEffectView(); view.material = .underWindowBackground; view.blendingMode = .behindWindow; view.state = .active; return view }
  func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

struct Push: ButtonStyle {
  var strong = false, small = false
  @Environment(\.isEnabled) private var enabled
  @State private var over = false
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.system(size: small ? 12 : 13.5, weight: .medium))
      .foregroundStyle(strong ? Color(white: 0.07) : Color.primary)
      .padding(.horizontal, small ? 11 : 17).frame(height: small ? 24 : 32)
      .background(Capsule().fill(strong ? Color.glide.opacity(over ? 0.86 : 1) : Color.primary.opacity(over ? 0.16 : 0.09)))
      .opacity(enabled ? 1 : 0.4)
      .scaleEffect(configuration.isPressed && !calm ? 0.95 : 1)
      .animation(.spring(response: 0.22, dampingFraction: 0.7), value: configuration.isPressed)
      .onHover { over = $0 }
  }
}

struct Card<Content: View>: View {
  var chosen = false
  @ViewBuilder var content: Content
  var body: some View {
    content
      .padding(.horizontal, 14).padding(.vertical, 11)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(chosen ? 0.1 : 0.055)))
      .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.glide, lineWidth: 2).opacity(chosen ? 1 : 0))
      .contentShape(RoundedRectangle(cornerRadius: 12))
  }
}

struct Line: ViewModifier { func body(content: Content) -> some View { content.textFieldStyle(.plain).font(.system(size: 13.5)).padding(.horizontal, 10).frame(height: 30).background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.primary.opacity(0.08))) } }
extension View { func line() -> some View { modifier(Line()) } }

struct Tick: View {
  var body: some View { Image(systemName: "checkmark").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color(white: 0.07)).frame(width: 21, height: 21).background(Circle().fill(Color.glide)).transition(.scale(scale: 0.3).combined(with: .opacity)) }
}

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
      check = (false, "Couldn’t save to Keychain. Choose Use for session to continue.")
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
  var compact = false
  private func says(_ id: String) -> String { ["claude-code": "Uses your Claude sign-in", "codex": "Uses your ChatGPT sign-in", "grok": "Uses your Grok sign-in", "cursor": "Uses your Cursor sign-in", "opencode": "Uses the models you set up there"][id] ?? "" }
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      ForEach(choice.tools, id: \.id) { tool in
        row(tool.id, tool.name, tool.id == "grok" ? "Uses the Grok CLI account. Usage and charges depend on your plan and model." : says(tool.id) + ". Your plan’s limits apply.")
      }
      row(Choice.own, "A key of my own", "Choose an API provider, local model or custom server.")
      if choice.searching { Text("Looking for AI tools on this Mac…").font(.system(size: 12)).foregroundStyle(.secondary).padding(.leading, 4) }
    }
  }

  private func row(_ id: String, _ name: String, _ about: String) -> some View {
    let chosen = choice.tool == id
    return Card(chosen: chosen) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: 10) {
          VStack(alignment: .leading, spacing: 1.5) {
            Text(name).font(.system(size: 13.5, weight: .semibold))
            Text(about).font(.system(size: 12)).foregroundStyle(.secondary)
          }
          Spacer(minLength: 0)
          if chosen { Tick() }
        }
        if chosen {
          if id == Choice.own {
            Picker("Provider", selection: Binding(get: { choice.provider }, set: { id in
              guard id != choice.provider else { return }
              choice.model = id + ":" + (Settings.providers.first { $0.id == id }?.example ?? "")
            })) {
              ForEach(Settings.providers) { item in Text(item.name).tag(item.id) }
            }
            if choice.provider == "custom" {
              TextField("Full HTTPS chat completions URL or local server URL", text: $choice.endpoint).line()
            }
            TextField("Model ID from your provider", text: Binding(
              get: { String(choice.model.dropFirst(choice.provider.count + 1)) },
              set: { choice.model = choice.provider + ":" + $0 }
            )).line()
            Text("Choose a model that accepts screenshots. Try it sends a small test image.")
              .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if choice.provider == "xai" { Text("Uses xAI API billing. For Grok Build, select the signed-in CLI above if installed.").font(.caption).fixedSize(horizontal: false, vertical: true) }
            if Settings.needsKey(choice.model) || choice.provider == "custom" {
              HStack(spacing: 8) {
                SecureField(choice.temporary ? "In memory until Glide fully quits" : choice.saved ? "Saved. Paste a new one to replace it" : choice.provider == "custom" ? "Optional key for this URL" : "Paste your key", text: $choice.key).line().onSubmit { choice.save() }
                Button("Save") { choice.save() }.buttonStyle(Push(small: true)).disabled(!choice.complete || choice.key.isEmpty)
              }
              if !choice.key.isEmpty {
                Button("Use for session") { choice.save(sessionOnly: true) }.buttonStyle(Push(small: true)).disabled(!choice.complete)
              }
              Text("Save uses Keychain. Try it may ask to unlock a saved key. Use for session keeps a pasted key in memory until Glide fully quits.").font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
          } else {
            HStack(spacing: 14) {
              pick("Model", choice.models.contains(choice.model) ? choice.models : choice.models + [choice.model], $choice.model) { $0 == "default" ? "The one set there" : $0 }
              pick("Thinking", Settings.efforts.map(\.value), $choice.effort) { value in Settings.efforts.first { $0.value == value }?.name ?? value }
            }
          }
          HStack(spacing: 10) {
            Button(choice.checking ? "Asking…" : "Try it") { choice.test() }.buttonStyle(Push(small: true)).disabled(!choice.complete || choice.checking || !choice.hasKey && choice.key.isEmpty)
            if let check = choice.check { Text(check.text).font(.system(size: 12)).foregroundStyle(check.ok ? Color.primary : Color.red).fixedSize(horizontal: false, vertical: true) }
          }
        }
      }
    }
    .onTapGesture { withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.82)) { choice.tool = id } }
    .accessibilityElement(children: .contain)
    .accessibilityLabel(name)
  }

  private func pick(_ name: String, _ all: [String], _ value: Binding<String>, _ shown: @escaping (String) -> String) -> some View {
    HStack(spacing: 6) {
      Text(name).font(.system(size: 12)).foregroundStyle(.secondary)
      Picker("", selection: value) { ForEach(all, id: \.self) { Text(shown($0)).tag($0) } }.labelsHidden().fixedSize()
    }
  }
}

// ── What macOS has to allow ──────────────────────────────────────────────

final class Access: ObservableObject {
  enum Kind: String, CaseIterable { case screen, control, microphone }
  @Published var allowed: Set<Kind> = []
  @Published var asked: Set<Kind> = []
  private var timer: Timer?

  static var microphoneAllowed: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

  // macOS tells a running app about the screen only after a restart, a new
  // program at once. The helper is started again for every task anyway.
  private static func screen() -> Bool {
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
    if let testing, testing.hasPrefix("setup") { allowed = testing.hasSuffix("+") ? [.control, .screen, .microphone] : [.control]; return }
    DispatchQueue.global(qos: .userInitiated).async {
      var now: Set<Kind> = []
      if Access.screen() { now.insert(.screen) }
      if AXIsProcessTrusted() { now.insert(.control) }
      if Access.microphoneAllowed { now.insert(.microphone) }
      DispatchQueue.main.async { if now != self.allowed { withAnimation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.7)) { self.allowed = now } } }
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
    }
  }

  static func page(_ kind: Kind) {
    let page = [Kind.screen: "Privacy_ScreenCapture", .control: "Privacy_Accessibility", .microphone: "Privacy_Microphone"][kind]!
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(page)")!)
  }
}

struct AccessView: View {
  @ObservedObject var access: Access
  private let rows: [(Access.Kind, String, String, String)] = [
    (.screen, "rectangle.dashed.badge.record", "Screen Recording", "So it can see what is on your screen. Only while it works."),
    (.control, "cursorarrow", "Accessibility", "So it can move the pointer, click and type for you."),
    (.microphone, "mic.fill", "Microphone", "Speech stays on this Mac unless you choose a cloud service."),
  ]
  static func next(_ access: Access) -> Access.Kind? { [.screen, .control, .microphone].first { !access.allowed.contains($0) } }
  var body: some View {
    VStack(spacing: 8) {
      ForEach(rows, id: \.0) { kind, symbol, name, about in
        let on = access.allowed.contains(kind)
        Card {
          VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
              Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(width: 24)
              VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) { Text(name).font(.system(size: 13.5, weight: .semibold)); if kind == .microphone { Text("if you want to talk").font(.system(size: 12)).foregroundStyle(.secondary) } }
                Text(about).font(.system(size: 12)).foregroundStyle(.secondary)
              }
              Spacer(minLength: 0)
              if on { Tick() } else { Button("Allow") { access.ask(kind) }.buttonStyle(Push(strong: AccessView.next(access) == kind, small: true)).guided(AccessView.next(access) == kind) }
            }
            if !on && access.asked.contains(kind) {
              HStack(spacing: 8) {
                Text("If Glide is already on, check again.").font(.system(size: 12)).foregroundStyle(.secondary)
                Button("Check again") { access.look() }.buttonStyle(.plain).font(.system(size: 12)).underline()
              }.padding(.leading, 36)
            }
          }
        }
      }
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
      Text(text).font(.system(size: 13)).lineLimit(1)
      Button(action: remove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary).frame(width: 14, height: 14).contentShape(Rectangle()) }.buttonStyle(.plain).opacity(over ? 1 : 0.55).accessibilityLabel("Remove \(text)")
    }
    .padding(.leading, 11).padding(.trailing, 7).frame(height: 26)
    .background(Capsule().fill(Color.primary.opacity(over ? 0.14 : 0.08)))
    .onHover { over = $0 }
    .help(learned ? "Learned from a correction" : "Added by you")
    .transition(.scale(scale: 0.7).combined(with: .opacity))
  }
}

struct AddWord: View {
  @State private var word = ""
  var hint = "Add a name or a word"
  var body: some View {
    HStack(spacing: 8) {
      TextField(hint, text: $word).line().onSubmit(add)
      Button("Add", action: add).buttonStyle(Push(small: true)).disabled(word.trimmingCharacters(in: .whitespaces).count < 2)
    }
  }
  private func add() {
    withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.75)) { word.split(separator: ",").forEach { Words.shared.add(String($0)) } }
    word = ""
  }
}

// ── The pointer that shows what to do next ───────────────────────────────

struct Guided: PreferenceKey {
  static var defaultValue: Anchor<CGRect>?
  static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) { value = nextValue() ?? value }
}
extension View { func guided(_ on: Bool = true) -> some View { anchorPreference(key: Guided.self, value: .bounds) { on ? $0 : nil } } }

struct Pointer: View {
  var scale: CGFloat = 1.35
  private var shape: Path { Path(Dart.path(scale, tip: CGPoint(x: 4, y: 4), up: true)) }
  var body: some View {
    ZStack {
      shape.stroke(.white, style: StrokeStyle(lineWidth: 6, lineJoin: .round))
      shape.stroke(Color(white: 0.045), style: StrokeStyle(lineWidth: 3.6, lineJoin: .round))
      shape.fill(LinearGradient(colors: [Color(red: 1, green: 0.907, blue: 0.443), .glide], startPoint: .topLeading, endPoint: .center))
    }
    .frame(width: 4 + 16 * scale, height: 4 + 17 * scale)
    .shadow(color: .black.opacity(0.3), radius: 3, y: 1.5)
  }
}
