// The pages with settings. AI and Permissions are in Parts.swift because the setup
// uses them too, Voice is in VoiceSettings.swift.

import AppKit
import ServiceManagement
import SwiftUI

// ── Words ────────────────────────────────────────────────────────────────

struct WordsPage: View {
  @StateObject private var known = Known()
  @State private var say = ""
  @State private var write = ""
  @State private var learns = Settings.learns
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Names and words Glide listens for").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.second).padding(.leading, 4)
        AddWord()
        if known.words.isEmpty { Hint("Nothing here yet. Add names you say often, or put a word right once and it shows up by itself.").padding(.horizontal, 4) } else {
          Flow { ForEach(known.words, id: \.text) { word in Chip(text: word.text, learned: word.learned) { withAnimation(.quick) { Words.shared.remove(word.text) } } } }
        }
      }
      VStack(alignment: .leading, spacing: 8) {
        Text("When I say this, write that").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.second).padding(.leading, 4)
        HStack(spacing: 8) {
          Entry("my address", text: $say)
          Image(systemName: "arrow.right").font(.system(size: 10.5, weight: .bold)).foregroundStyle(Color.second)
          Entry("12 Garden Street", text: $write).onSubmit(add)
          Button("Add", action: add).buttonStyle(Push(small: true)).disabled(say.isEmpty || write.isEmpty)
        }
        if !known.swaps.isEmpty {
          Box {
            ForEach(Array(known.swaps.enumerated()), id: \.element.say) { index, swap in
              if index > 0 { Rule() }
              HStack(spacing: 8) {
                Text(swap.say).lineLimit(1)
                Image(systemName: "arrow.right").font(.system(size: 9.5, weight: .bold)).foregroundStyle(Color.second)
                Text(swap.write).lineLimit(1)
                Spacer(minLength: 0)
                Button { withAnimation(.quick) { Words.shared.swap(say: swap.say, write: "") } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(Color.second).frame(width: 20, height: 20).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Remove \(swap.say)")
              }.font(.system(size: 13)).foregroundStyle(Color.first).padding(.leading, 14).padding(.trailing, 10).frame(height: 36)
            }
          }
        }
      }
      Box { Row(name: "Remember words I put right", about: "On this Mac only. A word you take out stays out.") { Toggle("Remember words I put right", isOn: $learns).toggleStyle(Flip()).labelsHidden() } }
    }.onChange(of: learns) { Settings.learns = $0 }
  }
  private func add() { withAnimation(.quick) { Words.shared.swap(say: say, write: write) }; say = ""; write = "" }
}

// ── Look ─────────────────────────────────────────────────────────────────

struct LookPage: View {
  @ObservedObject var panel: Panel
  @State private var shape = Settings.shape
  @State private var tint = Settings.tint
  @State private var small = Settings.small
  @State private var follows = Settings.follows
  @State private var over: Shape?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Playground(shape: shape, tint: tint, small: small)
      HStack(spacing: 8) {
        ForEach(Shape.allCases, id: \.self) { one in
          Button { shape = one } label: {
            VStack(spacing: 5) {
              FigureView(shape: one, tint: tint, size: 42, run: over == one)
              Text(one.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(shape == one ? Color.first : Color.second)
            }
            .frame(maxWidth: .infinity).frame(height: 78)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(shape == one ? Color.white.opacity(0.16) : over == one ? Color.fill : Color.box))
            .contentShape(Rectangle())
          }.buttonStyle(.plain).onHover { over = $0 ? one : over == one ? nil : over }.accessibilityLabel(one.name).accessibilityAddTraits(shape == one ? .isSelected : [])
        }
      }
      HStack(spacing: 0) {
        ForEach(Tint.presets, id: \.hex) { preset in
          let color = Tint(hex: preset.hex)!, on = color == tint
          Button { tint = color } label: {
            Circle().fill(Color(nsColor: color.color)).frame(width: 22, height: 22)
              .padding(3).overlay(Circle().strokeBorder(Color.white, lineWidth: 1.8).opacity(on ? 1 : 0)).contentShape(Circle())
          }.buttonStyle(.plain).help(preset.name).accessibilityLabel(preset.name).accessibilityAddTraits(on ? .isSelected : [])
          Spacer(minLength: 0)
        }
        Well(tint: $tint, own: !Tint.presets.contains { $0.hex == tint.hex })
      }.padding(.horizontal, 14).frame(height: 46).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.box))
      Box {
        Row(name: "Size") { Segments(all: [(true, "Small"), (false, "Medium")], value: $small) }
        Rule()
        Row(name: "At rest") { Segments(all: [(true, "Follows my mouse"), (false, "Stays in the notch")], value: $follows) }
      }
    }
    .onChange(of: shape) { Settings.shape = $0; panel.onLook() }
    .onChange(of: tint) { Settings.tint = $0; panel.onLook() }
    .onChange(of: small) { Settings.small = $0; panel.onLook() }
    .onChange(of: follows) { Settings.follows = $0; panel.onPlace() }
  }
}

// Any other colour, in the colour panel of macOS. By itself that panel hides as soon
// as its app is not in front, and Glide never is.
private final class Colors: NSObject {
  static let shared = Colors()
  private var take: (Tint) -> Void = { _ in }
  func open(_ now: Tint, _ take: @escaping (Tint) -> Void) {
    self.take = take
    guard testing == nil else { return }
    let panel = NSColorPanel.shared
    panel.showsAlpha = false
    panel.hidesOnDeactivate = false
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 2)
    panel.color = now.color
    panel.setTarget(self)
    panel.setAction(#selector(changed))
    if !panel.isVisible, let screen = Displays.screen(at: NSEvent.mouseLocation)?.visibleFrame { panel.setFrameOrigin(NSPoint(x: min(screen.midX + Notch.open / 2 + 24, screen.maxX - panel.frame.width - 12), y: screen.maxY - panel.frame.height - 60)) }
    panel.orderFrontRegardless()
  }
  func close() { if NSColorPanel.sharedColorPanelExists { NSColorPanel.shared.orderOut(nil) } }
  @objc private func changed(_ panel: NSColorPanel) {
    guard let made = panel.color.usingColorSpace(.sRGB) else { return }
    take(Tint(made.redComponent, made.greenComponent, made.blueComponent))
  }
}
private struct Well: View {
  @Binding var tint: Tint
  let own: Bool
  var body: some View {
    Button { Colors.shared.open(tint) { tint = $0 } } label: {
      Circle().fill(AngularGradient(colors: [.red, .yellow, .green, .cyan, .blue, .purple, .red], center: .center)).frame(width: 22, height: 22)
        .overlay(Circle().fill(own ? Color(nsColor: tint.color) : .black).padding(4.5))
        .padding(3).overlay(Circle().strokeBorder(Color.white, lineWidth: 1.8).opacity(own ? 1 : 0)).contentShape(Circle())
    }.buttonStyle(.plain).help("Another colour").accessibilityLabel("Another colour").onDisappear { Colors.shared.close() }
  }
}

// A little ground on which it follows your mouse, or strolls about by itself.
private struct Playground: NSViewRepresentable {
  let shape: Shape, tint: Tint, small: Bool
  final class Ground: Sheet {
    var figure: Figure = Arrow(), shape: Shape?, scale: CGFloat = 1
    private var pose = Pose(), x = Spring(0, response: 0.3, damping: 0.8), y = Spring(0, response: 0.3, damping: 0.8), side = Spring(1, response: 0.28, damping: 0.86), time = 0.0, hand: CGPoint?
    lazy var ticker = Ticker(self) { [weak self] time in self?.step(time) ?? false }
    private func step(_ dt: CGFloat) -> Bool {
      guard window?.isVisible == true, bounds.width > 40 else { return false }
      time += Double(dt)
      // A round of ten seconds: there, a rest, back, a rest.
      let part = (time / 4.6).truncatingRemainder(dividingBy: 2), left = bounds.width * 0.2, right = bounds.width * 0.74
      let goal = hand.map { CGPoint(x: $0.x + 12, y: $0.y + 14) } ?? CGPoint(x: part < 1 ? right : left, y: bounds.midY - 17 * scale)
      if hand == nil { x.feel(0.95, 1); y.feel(0.6, 1) } else { x.feel(0.25, 0.8); y.feel(0.25, 0.8) }
      x.goal = min(max(goal.x, 6), bounds.width - 44); y.goal = min(max(goal.y, 6), bounds.height - 40)
      if x.value == 0 { x.jump(left); y.jump(goal.y) }
      let old = x.value
      x.step(dt); y.step(dt)
      let speed = dt > 0 ? (x.value - old) / dt : 0
      if abs(speed) > 40 { side.goal = speed > 0 ? -1 : 1 } else if hand != nil { side.goal = 1 }
      side.step(dt)
      pose.pace += (min(1, abs(speed) / 420) - pose.pace) * min(1, dt * 10)
      pose.phase += dt * (1.1 + 2.6 * pose.pace)
      pose.face = side.value
      pose.lean = max(-0.2, min(0.2, -speed / 4000))
      let blink = (time / 3.1).truncatingRemainder(dividingBy: 1) * 3.1 / 0.17
      pose.blink = blink < 1 ? CGFloat(sin(Double.pi * blink)) : 0
      pose.breath = CGFloat(0.5 - 0.5 * cos(time * 2.4))
      place()
      return true
    }
    func place() {
      figure.set(pose)
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      figure.root.transform = CATransform3DMakeScale(scale, scale, 1)
      figure.root.position = CGPoint(x: x.value + (22 - figure.hot.x) * scale, y: y.value + (22 - figure.hot.y) * scale)
      CATransaction.commit()
    }
    func dress(_ shape: Shape, _ tint: Tint, _ small: Bool) {
      if self.shape != shape { figure.root.removeFromSuperlayer(); figure = shape.make(); figure.root.isGeometryFlipped = false; layer?.addSublayer(figure.root); self.shape = shape }
      figure.tint = tint
      scale = small ? 0.74 : 1
      if calm { x.jump(bounds.midX - 14); y.jump(bounds.midY - 17); place() } else { place(); ticker.start() }
    }
    override func layout() { super.layout(); if calm { x.jump(bounds.midX - 14); y.jump(bounds.midY - 17); place() } else { ticker.start() } }
    override func viewDidMoveToWindow() { if window == nil { ticker.stop() } }
    override func updateTrackingAreas() { trackingAreas.forEach(removeTrackingArea); addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)) }
    override func mouseMoved(with event: NSEvent) { hand = convert(event.locationInWindow, from: nil); ticker.start() }
    override func mouseExited(with event: NSEvent) { hand = nil }
  }
  func makeNSView(context: Context) -> Ground {
    let view = Ground()
    view.wantsLayer = true
    view.layer?.cornerRadius = 14
    view.layer?.cornerCurve = .continuous
    view.layer?.masksToBounds = true
    let ground = CAGradientLayer()
    ground.colors = [CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1), CGColor(srgbRed: 0.78, green: 0.83, blue: 0.9, alpha: 1), CGColor(srgbRed: 0.2, green: 0.24, blue: 0.33, alpha: 1)]
    ground.locations = [0, 0.5, 0.5]
    ground.startPoint = CGPoint(x: 0, y: 0.5)
    ground.endPoint = CGPoint(x: 1, y: 0.5)
    ground.frame = CGRect(x: 0, y: 0, width: 600, height: 84)
    view.layer?.addSublayer(ground)
    view.setAccessibilityLabel("Preview")
    return view
  }
  func updateNSView(_ view: Ground, context: Context) { view.dress(shape, tint, small); (view.layer?.sublayers?.first as? CAGradientLayer)?.frame = CGRect(x: 0, y: 0, width: 436, height: 84) }
  func sizeThatFits(_ proposal: ProposedViewSize, nsView: Ground, context: Context) -> CGSize? { CGSize(width: proposal.width ?? 436, height: 84) }
}

// ── Shortcut ─────────────────────────────────────────────────────────────

final class KeyState: ObservableObject {
  @Published var chord = Settings.chord
  @Published var offers: [Shortcuts.Offer] = []
  @Published var works = true
  @Published var clash = ""
  @Published var spare = false
  @Published var secret = false
  @Published var recording = false
  private var watch: NSObjectProtocol?, monitor: Any?
  var takeKeys: () -> Void = {} // keys that are recorded have to come here
  init() { watch = NotificationCenter.default.addObserver(forName: Shortcut.changed, object: nil, queue: .main) { [weak self] _ in self?.read() } }
  deinit { if let watch { NotificationCenter.default.removeObserver(watch) } }

  func look() { offers = Shortcut.offers(); read() }
  private func read() {
    chord = Settings.chord
    works = testing != nil || Shortcut.shared.works
    clash = Shortcut.shared.clash
    spare = Shortcut.shared.spare
    secret = Shortcut.shared.secret
  }
  func choose(_ next: Chord) {
    Settings.chord = next
    if testing == nil { Shortcut.shared.use() }
    withAnimation(.quick) { read() }
  }

  // The next keys that are pressed. One key alone counts when it is let go.
  func record(_ on: Bool) {
    recording = on
    if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
    Shortcut.shared.recorder = on ? { _, _ in } : nil // meanwhile the old shortcut does nothing
    guard on, testing == nil else { return }
    takeKeys()
    var alone: Int?
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
      guard let self else { return event }
      let code = Int(event.keyCode), flags = event.modifierFlags
      if event.type == .flagsChanged {
        let names: [Int: [String]] = [54: ["right ⌘"], 61: ["right ⌥"], 62: ["right ⌃"], 60: ["right ⇧"], 63: ["fn"]]
        let one = Chord(kind: .modifier, key: code, caps: names[code] ?? [])
        if names[code] != nil, UInt64(event.cgEvent?.flags.rawValue ?? 0) & one.mask != 0 { alone = code } else if alone == code { self.record(false); self.choose(one) } else { alone = nil }
        return nil
      }
      alone = nil
      if code == 53 && flags.intersection([.command, .option, .control, .shift]).isEmpty { self.record(false); return nil } // Escape
      var modifiers = 0, caps: [String] = []
      for (flag, number, cap) in [(NSEvent.ModifierFlags.control, Chord.control, "⌃"), (.option, Chord.option, "⌥"), (.shift, Chord.shift, "⇧"), (.command, Chord.command, "⌘")] where flags.contains(flag) { modifiers |= number; caps.append(cap) }
      let function = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113].contains(code)
      guard modifiers & ~Chord.shift != 0 || function else { NSSound.beep(); return nil } // a letter alone would be typed all day
      caps.append(KeyState.cap(code, event.charactersIgnoringModifiers ?? ""))
      self.record(false)
      self.choose(Chord(kind: .combination, key: code, modifiers: modifiers, caps: caps))
      return nil
    }
  }
  private static func cap(_ code: Int, _ letters: String) -> String {
    let names = [49: "Space", 36: "↩", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑", 122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15"]
    return names[code] ?? letters.uppercased()
  }
}

// The keys, as they are on the keyboard. They go down when you press them.
struct Caps: View {
  let chord: Chord, pressed: Bool
  var body: some View {
    HStack(spacing: 8) {
      ForEach(Array(chord.caps.enumerated()), id: \.offset) { _, cap in
        let wide = cap == "Space", side = cap.hasPrefix("right "), sign = side ? String(cap.dropFirst(6)) : cap
        let word = ["⌥": "option", "⌘": "command", "⌃": "control", "⇧": "shift"][sign]
        ZStack(alignment: side ? .bottomLeading : .center) {
          RoundedRectangle(cornerRadius: 11, style: .continuous).fill(pressed ? Color.glide : Color(white: 0.17))
            .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(LinearGradient(colors: [.white.opacity(pressed ? 0.5 : 0.22), .white.opacity(0.03)], startPoint: .top, endPoint: .bottom), lineWidth: 1))
            .shadow(color: pressed ? Color.glide.opacity(0.55) : .black, radius: pressed ? 14 : 0, y: pressed ? 0 : 3)
          if side || word != nil && chord.kind == .modifier {
            VStack(alignment: .leading) { Text(sign).font(.system(size: 15, weight: .medium)); Spacer(minLength: 0); Text(word ?? "").font(.system(size: 11.5, weight: .medium)) }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          } else if cap == "fn" { VStack(alignment: .leading) { Text("fn").font(.system(size: 13, weight: .medium)); Spacer(minLength: 0); Image(systemName: "globe").font(.system(size: 13, weight: .medium)) }.padding(.horizontal, 10).padding(.vertical, 8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading) } else { Text(wide ? "space" : cap).font(.system(size: wide ? 11.5 : 16, weight: .medium)) }
        }
        .foregroundStyle(pressed ? Color.black : Color.first)
        .frame(width: wide ? 150 : side ? 84 : word != nil && chord.kind == .modifier ? 76 : 54, height: 54)
        .offset(y: pressed ? 2 : 0)
      }
    }
    .animation(calm ? nil : .spring(response: 0.2, dampingFraction: 0.6), value: pressed)
    .accessibilityElement(children: .ignore).accessibilityLabel(chord.name)
  }
}

struct ShortcutPage: View {
  @ObservedObject var panel: Panel
  @ObservedObject var keys: KeyState
  var brief = false // in the setup
  private var says: (String, Color) {
    if keys.recording { return ("Press the keys you want. Escape keeps the old ones.", .first) }
    if panel.pressed { return ("That’s it.", .first) }
    if !keys.works { return (keys.clash + (keys.spare ? " Until then, use Control+Option+G." : ""), .alarm) }
    if keys.secret { return ("A password field has the keyboard and hides it from Glide. Until it is closed, use Control+Option+G.", .second) }
    return ("\(keys.chord.action) and say it: it starts when you pause. \(keys.chord.hold) it to talk as long as you like. Twice switches voice mode.", .second)
  }
  var body: some View {
    VStack(spacing: 14) {
      VStack(spacing: 14) {
        Caps(chord: keys.chord, pressed: panel.pressed || keys.recording).opacity(keys.recording ? 0.45 : 1)
        Text(says.0).font(.system(size: 12.5)).foregroundStyle(says.1).multilineTextAlignment(.center).lineSpacing(1.5).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 340)
      }.frame(maxWidth: .infinity).padding(.top, 10).padding(.bottom, 4)
      Box {
        ForEach(Array(keys.offers.prefix(brief ? 4 : 9).enumerated()), id: \.offset) { index, offer in
          if index > 0 { Rule() }
          Option(name: offer.chord.kind == .modifier ? offer.chord.action : offer.chord.name, chosen: keys.chord == offer.chord, about: offer.clash ?? "", dim: offer.clash != nil, extra: { if index == 0 && offer.clash == nil { Text("Best here").font(.system(size: 11, weight: .medium)).foregroundStyle(Color.second) } }) { panel.pressed = false; keys.choose(offer.chord) }
        }
        Rule()
        if !Chord.offered.contains(keys.chord) { Option(name: keys.chord.name, chosen: true, about: "Your own") {}; Rule() }
        Button { keys.record(!keys.recording) } label: { HStack { Text(keys.recording ? "Listening for keys…" : "Record your own…").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first); Spacer() }.padding(.horizontal, 14).frame(height: 42).contentShape(Rectangle()) }.buttonStyle(.plain)
      }
    }
    .onAppear { keys.look() }
    .onDisappear { keys.record(false) }
  }
}

// ── Connections ──────────────────────────────────────────────────────────

// Apps Glide can work with directly, through Composio. The engine does it; this only shows it.
final class Links: ObservableObject {
  struct App: Identifiable, Equatable { let id: String, name: String; var connected: Bool; let icon: URL? }
  @Published var apps: [App] = []
  @Published var ready: Bool? // nil: not known yet
  @Published var problem = ""
  @Published var busy: Set<String> = []
  var send: ([String: Any]) -> Void = { _ in }

  func ask() { send(["type": "connections"]) }
  func take(_ message: [String: Any]) {
    withAnimation(.quick) {
      ready = message["ready"] as? Bool ?? false
      problem = message["error"] as? String ?? ""
      if let all = message["apps"] as? [[String: Any]] {
        apps = all.compactMap { one in
          guard let id = one["id"] as? String, !id.isEmpty else { return nil }
          return App(id: id, name: one["name"] as? String ?? id.capitalized, connected: one["connected"] as? Bool ?? false, icon: (one["icon"] as? String).flatMap(URL.init(string:)).flatMap { $0.scheme == "https" ? $0 : nil })
        }.sorted { ($0.connected ? 0 : 1, $0.name.lowercased()) < ($1.connected ? 0 : 1, $1.name.lowercased()) }
      }
      busy = []
    }
  }
  func set(_ app: String, _ on: Bool) {
    busy.insert(app)
    if on { Settings.never.removeAll { $0 == app } }
    send(["type": on ? "connect" : "disconnect", "app": app])
    DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in self?.busy.remove(app) } // the browser was closed
  }
}

struct ConnectionsPage: View {
  @ObservedObject var links: Links
  @State private var key = ""
  @State private var search = ""
  private var shown: [Links.App] { search.isEmpty ? links.apps : links.apps.filter { $0.name.localizedCaseInsensitiveContains(search) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Hint("With a connected app Glide works directly, without clicking through it. The connection is made by Composio, in your browser.").padding(.horizontal, 4)
      if links.ready == false {
        Box {
          VStack(alignment: .leading, spacing: 9) {
            Text("Composio key").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first)
            HStack(spacing: 8) {
              Entry("Paste your key", text: $key, secret: true).onSubmit(save)
              if key.isEmpty { Button("Get a key") { NSWorkspace.shared.open(URL(string: "https://composio.dev")!) }.buttonStyle(Push(small: true)) } else { Button("Save", action: save).buttonStyle(Push(strong: true, small: true)) }
            }
            Hint("You need it once. It is kept by Glide on this Mac.")
          }.padding(14)
        }
      }
      if !links.problem.isEmpty { Text(links.problem).font(.system(size: 12)).foregroundStyle(Color.alarm).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4) }
      if links.apps.count > 8 { Entry("Find an app", text: $search) }
      if !shown.isEmpty {
        Box {
          ForEach(Array(shown.enumerated()), id: \.element.id) { index, app in
            if index > 0 { Rule(inset: 52) }
            HStack(spacing: 12) {
              Badge(app: app)
              VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first).lineLimit(1)
                if app.connected { Hint("Connected") }
              }
              Spacer(minLength: 0)
              Button(links.busy.contains(app.id) ? (app.connected ? "Removing…" : "In your browser…") : app.connected ? "Disconnect" : "Connect") { links.set(app.id, !app.connected) }
                .buttonStyle(Push(small: true)).disabled(links.busy.contains(app.id) || (links.ready == false && !app.connected)).accessibilityLabel(app.connected ? "Disconnect \(app.name)" : "Connect \(app.name)")
            }.padding(.horizontal, 14).frame(height: 46)
          }
        }
      } else if links.ready == nil { Hint("Asking which apps there are…").padding(.horizontal, 4) } else if !search.isEmpty { Hint("No app with that name.").padding(.horizontal, 4) }
    }.onAppear { links.ask() }
  }
  private func save() {
    let text = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    links.send(["type": "connections_key", "key": text])
    key = ""
  }
}

struct Badge: View {
  let app: Links.App
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 7, style: .continuous).fill(app.icon == nil ? Color.fill : .white)
      if let icon = app.icon { AsyncImage(url: icon) { image in image.resizable().scaledToFit().padding(4) } placeholder: { Text(app.name.prefix(1)).foregroundStyle(.black) } } else { Text(app.name.prefix(1)).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.first) }
    }.frame(width: 26, height: 26).accessibilityHidden(true)
  }
}

// ── About ────────────────────────────────────────────────────────────────

struct AboutPage: View {
  @ObservedObject var panel: Panel
  @State private var login = testing == nil && SMAppService.mainApp.status == .enabled
  @State private var answer = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        FigureView(size: 40)
        VStack(alignment: .leading, spacing: 2) {
          Text("Glide \(Update.version)").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color.first)
          Hint(!panel.updating.isEmpty ? panel.updating : !panel.news.isEmpty ? "Glide \(panel.news) is ready. Your settings and permissions stay." : answer.isEmpty ? "Free and open source" : answer)
        }
        Spacer(minLength: 0)
        if !panel.news.isEmpty { Button("Update") { panel.onUpdate() }.buttonStyle(Push(strong: true)).disabled(!panel.updating.isEmpty) } else if Update.ready { Button("Check for updates") { answer = "Asking GitHub…"; panel.onCheck { answer = $0 } }.buttonStyle(Push(small: true)) }
      }.padding(.horizontal, 4).padding(.vertical, 6)
      Box {
        Row(name: "Open Glide when I log in") { Toggle("Open Glide when I log in", isOn: $login).toggleStyle(Flip()).labelsHidden() }
        Rule()
        link("Go through the setup again") { panel.onSetup() }
        Rule()
        link("Glide on GitHub", symbol: "arrow.up.right") { NSWorkspace.shared.open(URL(string: "https://github.com/mzyazuan12/glide")!) }
      }
      Box {
        if Shortcut.works { link("Quit, and keep the shortcut") { panel.onQuit(false) }; Rule() }
        link("Quit Glide completely") { panel.onQuit(true) }
      }
    }
    .onChange(of: login) { on in guard testing == nil else { return }; do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { login = SMAppService.mainApp.status == .enabled } }
  }
  private func link(_ name: String, symbol: String = "chevron.right", _ press: @escaping () -> Void) -> some View {
    Button(action: press) { HStack { Text(name).font(.system(size: 13)).foregroundStyle(Color.first); Spacer(); Image(systemName: symbol).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Color.third) }.padding(.horizontal, 14).frame(height: 40).contentShape(Rectangle()) }.buttonStyle(.plain)
  }
}
