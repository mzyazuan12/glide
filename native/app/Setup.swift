// The first time somebody opens Glide: which AI, what macOS has to allow, a try
// at talking, the shortcut, and a first task. The yellow pointer shows what to
// press next. It goes on where it was after a restart, and every step can be
// left out but the first two.

import AppKit
import SwiftUI

final class SetupWindow: NSObject, NSWindowDelegate {
  enum Step: Int, CaseIterable { case welcome, tool, permissions, voice, shortcut, ready }
  var onFind: () -> Void = {}, onChange: () -> Void = {}, onDone: (String) -> Void = { _ in }, onCheck: () -> Void = {}
  fileprivate let choice = Choice(), access = Access(), voice = VoiceTry()
  private var window: Window?
  private var firstTask = FirstTask()
  private lazy var state = SetupState(self)

  func show(_ step: Step? = nil) {
    firstTask = FirstTask()
    if window == nil {
      let window = Window("Set up Glide", NSSize(width: 620, height: 520), SetupView(state: state, choice: choice, access: access, voice: voice))
      window.delegate = self
      self.window = window
      choice.onChange = { [weak self] in self?.onChange() }
      choice.onCheck = { [weak self] in self?.onCheck() }
    }
    choice.fill()
    choice.searching = true
    onFind()
    state.step = step ?? Step(rawValue: Settings.defaults.integer(forKey: "setup")) ?? .welcome
    window?.open(as: "setup")
    entered(state.step)
  }

  func toolsChanged() { choice.tools = Settings.tools; choice.searching = false; if choice.tool.isEmpty { if Settings.model.isEmpty, let first = Settings.tools.first { withAnimation { choice.tool = first.id } } else { choice.fill() } } }
  func engineGone() { choice.searching = false; if choice.checking { choice.checking = false; choice.check = (false, "It did not answer. Try again.") } }
  func checked(_ ok: Bool, _ text: String) { withAnimation { choice.checking = false; choice.check = (ok, text) } }

  // The shortcut was pressed while this window waits for it.
  func pressed() -> Bool {
    guard let window, window.isVisible, state.step == .shortcut else { return false }
    withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.55)) { state.pressed = true }
    return true
  }

  fileprivate func entered(_ step: Step) {
    Settings.defaults.set(step.rawValue, forKey: "setup")
    access.watch(step == .permissions)
    if step != .voice { voice.stop() }
    if step == .shortcut { state.pressed = false; if testing == nil { Shortcut.use() } }
  }

  fileprivate func finish(_ task: String) {
    guard state.step == .ready, window?.isVisible == true else { return }
    firstTask.choose(task) { selection in
      Settings.welcomed = true
      Settings.defaults.set(0, forKey: "setup")
      window?.close()
      onDone(selection)
    }
  }

  func close() { window?.close() }
  func windowWillClose(_ note: Notification) { access.watch(false); voice.stop() }
}

final class SetupState: ObservableObject {
  @Published var step = SetupWindow.Step.welcome
  @Published var pressed = false
  @Published var forward = true
  unowned let window: SetupWindow
  init(_ window: SetupWindow) { self.window = window }
  func go(_ by: Int) {
    guard let next = SetupWindow.Step(rawValue: step.rawValue + by) else { return }
    forward = by > 0
    withAnimation(calm ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.88)) { step = next }
    window.entered(next)
  }
}

struct SetupView: View {
  @ObservedObject var state: SetupState
  @ObservedObject var choice: Choice
  @ObservedObject var access: Access
  @ObservedObject var voice: VoiceTry

  private var ready: Bool {
    switch state.step {
    case .tool: return choice.ready
    case .permissions: return access.allowed.isSuperset(of: [.screen, .control])
    default: return true
    }
  }
  private var next: String {
    switch state.step {
    case .welcome: return "Set it up"
    case .voice: return voice.words.isEmpty ? "Skip" : "Continue"
    case .shortcut: return state.pressed ? "Continue" : "Skip"
    case .ready: return "Write my own"
    default: return "Continue"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ZStack {
        switch state.step {
        case .welcome: Welcome().transition(slide)
        case .tool: page("Which AI should steer it?", "Glide has none of its own. It asks one you already use, right on this Mac.") { ScrollView(showsIndicators: false) { ChoiceView(choice: choice).padding(.bottom, 4) } }.transition(slide)
        case .permissions: page("Let it see and click", "Glide checks what macOS already allows. You can change access in System Settings.") { AccessView(access: access) }.transition(slide)
        case .voice: page("Say something", "Try it: “Open Notes and write down three ideas for dinner.” If a word comes out wrong, click it and put it right. Glide remembers.") { VoiceView(voice: voice) }.transition(slide)
        case .shortcut: page("Call it from anywhere", "Click the yellow pointer in the notch to type, or press your shortcut to speak. Drag the pointer out or back in. The gear opens Settings.") { ShortcutView(state: state) }.transition(slide)
        case .ready: page("Try it", "Click a task to start it right away. Answers open near the center of your screen.") { Suggestions { state.window.finish($0) } }.transition(slide)
        }
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
      .clipped()
      HStack(spacing: 10) {
        Button("Back") { state.go(-1) }.buttonStyle(Push()).opacity(state.step == .welcome ? 0 : 1).disabled(state.step == .welcome)
        Spacer()
        HStack(spacing: 7) { ForEach(SetupWindow.Step.allCases, id: \.rawValue) { step in Capsule().fill(step == state.step ? Color.glide : Color.primary.opacity(0.18)).frame(width: step == state.step ? 20 : 7, height: 7) } }.accessibilityLabel("Step \(state.step.rawValue + 1) of 6")
        Spacer()
        Button(next) { state.step == .ready ? state.window.finish("") : state.go(1) }.buttonStyle(Push(strong: ready && next != "Skip")).disabled(!ready).keyboardShortcut(.defaultAction).guided(ready && next != "Skip" && state.step != .ready)
      }
      .padding(.horizontal, 28).padding(.bottom, 24).padding(.top, 14)
    }
    .frame(width: 620, height: 520)
    .background(Ground())
    .overlayPreferenceValue(Guided.self) { place in
      GeometryReader { room in
        if let place { let at = room[place]; Pointer().position(x: at.maxX - 5, y: at.maxY + 7).animation(calm ? nil : .spring(response: 0.6, dampingFraction: 0.78), value: at) }
      }.allowsHitTesting(false).ignoresSafeArea()
    }
  }

  private var slide: AnyTransition {
    calm ? .opacity : .asymmetric(insertion: .offset(x: state.forward ? 60 : -60).combined(with: .opacity), removal: .offset(x: state.forward ? -60 : 60).combined(with: .opacity))
  }

  private func page<Content: View>(_ title: String, _ about: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(title).font(.system(size: 26, weight: .bold)).padding(.bottom, 6)
      Text(about).font(.system(size: 13.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).lineSpacing(2).padding(.bottom, 20)
      content()
      Spacer(minLength: 0)
    }
    .padding(.horizontal, 44).padding(.top, 46)
  }
}

// A small Mac window in which the pointer does what the bubble says.
private struct Welcome: View {
  @State private var scene = 0
  @State private var letters = 0
  private let tasks = ["Rename the photos by date", "Turn on dark mode", "Point to the Wi-Fi settings"]
  private let clock = Timer.publish(every: 0.045, on: .main, in: .common).autoconnect()
  @State private var tick = 0

  private var at: CGPoint { [CGPoint(x: 118, y: 84), CGPoint(x: 292, y: 132), CGPoint(x: 96, y: 136)][scene] }
  private var working: Bool { tick > 38 }

  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .topLeading) {
        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.18), radius: 18, y: 8)
        HStack(spacing: 7) { ForEach([Color.red, .yellow, .green], id: \.self) { Circle().fill($0.opacity(0.85)).frame(width: 9, height: 9) } }.padding(13)
        Group {
          if scene == 0 {
            HStack(spacing: 14) { ForEach(0..<4, id: \.self) { index in VStack(spacing: 6) { RoundedRectangle(cornerRadius: 6).fill(LinearGradient(colors: [[Color.teal, .blue], [.orange, .pink], [.indigo, .purple], [.green, .teal]][index], startPoint: .topLeading, endPoint: .bottomTrailing)).frame(width: 66, height: 48); Text(working ? "12 May, \(index + 1)" : "IMG_40\(index)7").font(.system(size: 9.5, weight: .medium)).contentTransition(.opacity) } } }.padding(.top, 48)
          } else if scene == 1 {
            VStack(alignment: .leading, spacing: 13) { setting("Dark mode", on: working); setting("Night Shift", on: false); setting("True Tone", on: true) }.padding(.top, 46)
          } else {
            VStack(alignment: .leading, spacing: 9) { ForEach(["General", "Bluetooth", "Wi-Fi", "Sound"], id: \.self) { name in Text(name).font(.system(size: 12, weight: .medium)).padding(.horizontal, 10).frame(width: 140, height: 23, alignment: .leading).background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05))).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.glide, lineWidth: 2.5).opacity(name == "Wi-Fi" && working ? 1 : 0)) } }.padding(.top, 38)
          }
        }.frame(width: 360, alignment: .center).transition(.opacity).id(scene)
        ZStack(alignment: .topLeading) {
          Pointer()
          HStack(spacing: 7) {
            Image(systemName: working ? "checkmark" : "mic.fill").font(.system(size: 10, weight: .bold)).frame(width: 12)
            Text(String(tasks[scene].prefix(letters))).font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize()
          }
          .padding(.horizontal, 11).frame(minWidth: 40).frame(height: 28)
          .background(Capsule().fill(.regularMaterial)).overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)).shadow(color: .black.opacity(0.2), radius: 7, y: 3)
          .offset(x: 17, y: 25)
        }
        .offset(x: working ? at.x : 208, y: working ? at.y : 182)
        .animation(calm ? nil : .spring(response: 0.6, dampingFraction: 0.8), value: working)
      }
      .frame(width: 360, height: 196)
      .padding(.top, 56).padding(.bottom, 40)
      .accessibilityHidden(true)
      Text("Tell your Mac what to do").font(.system(size: 30, weight: .bold)).padding(.bottom, 8)
      Text("Glide is a pointer that clicks, types and shows you around.\nSay it or type it, and watch it happen.").font(.system(size: 14)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineSpacing(3)
      Spacer(minLength: 0)
    }
    .onReceive(clock) { _ in
      guard testing == nil || tick < 60 else { return }
      tick += 1
      if tick <= 34 { letters = min(tasks[scene].count, tick) } else if tick == 39 || tick == 40 { withAnimation(.easeInOut(duration: 0.35).delay(0.45)) { letters = tasks[scene].count } }
      if tick > 96 { tick = 0; letters = 0; withAnimation(.easeInOut(duration: 0.3)) { scene = (scene + 1) % tasks.count } }
    }
  }

  private func setting(_ name: String, on: Bool) -> some View {
    HStack { Text(name).font(.system(size: 12.5, weight: .medium)); Spacer(); Capsule().fill(on ? Color.green : Color.primary.opacity(0.15)).frame(width: 34, height: 20).overlay(Circle().fill(.white).padding(2).shadow(radius: 1).offset(x: on ? 7 : -7)).animation(.spring(response: 0.3, dampingFraction: 0.8).delay(0.5), value: on) }.frame(width: 264)
  }
}

// ── Talking ──────────────────────────────────────────────────────────────

final class VoiceTry: ObservableObject {
  @Published var on = false
  @Published var level: CGFloat = 0
  @Published var words: [String] = []
  @Published var problem = ""
  @Published var learned: [String] = []
  private var heard = "", quiet: Timer?
  private let ears = Ears()

  init() {
    ears.onLevel = { [weak self] level in self?.level = CGFloat(level) }
    ears.onText = { [weak self] text in self?.take(text) }
    ears.onVoice = { [weak self] on in
      self?.quiet?.invalidate()
      if !on { self?.quiet = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { _ in self?.close() } }
    }
  }
  private func take(_ text: String) {
    guard !text.isEmpty else { return }
    heard = Words.shared.fix(text, names: Names.known)
    withAnimation(.easeOut(duration: 0.12)) { words = heard.split(separator: " ").map(String.init) }
  }
  private func close() { Task { @MainActor in take(await ears.settle()) } }

  func toggle() { on ? stop() : start() }
  func start() {
    problem = ""
    learned = []
    on = true
    Task { @MainActor in do { try await ears.start() } catch { problem = error.localizedDescription; on = false } }
  }
  func stop() { on = false; level = 0; ears.stop() } // also while macOS still asks for the microphone

  func correct(_ index: Int, to text: String) {
    let text = text.trimmingCharacters(in: .whitespaces)
    guard words.indices.contains(index), !text.isEmpty, text != words[index] else { return }
    let before = words.joined(separator: " ")
    words[index] = text
    let new = Words.shared.learn(heard: before, corrected: words.joined(separator: " "))
    withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { learned = new }
  }
}

private struct VoiceView: View {
  @ObservedObject var voice: VoiceTry
  @StateObject private var known = Known()
  @State private var fixing: Int?
  @State private var text = ""
  @FocusState private var writing: Bool
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Card {
        HStack(alignment: .top, spacing: 14) {
          Button { voice.toggle() } label: {
            ZStack {
              Circle().fill(Color.glide.opacity(0.3)).scaleEffect(voice.on ? 1 + voice.level * 0.55 : 0.9).animation(.easeOut(duration: 0.09), value: voice.level)
              Circle().fill(Color.glide)
              Image(systemName: voice.on ? "waveform" : "mic.fill").font(.system(size: 18, weight: .semibold)).foregroundStyle(Color(white: 0.07))
            }.frame(width: 48, height: 48)
          }.buttonStyle(.plain).guided(!voice.on && voice.words.isEmpty).accessibilityLabel(voice.on ? "Stop listening" : "Talk")
          Group {
            if !voice.problem.isEmpty { Text(voice.problem).font(.system(size: 13)).foregroundStyle(.red) } else if voice.words.isEmpty { Text(voice.on ? "Listening…" : "Click the microphone and talk").font(.system(size: 15)).foregroundStyle(.secondary).padding(.top, 14) } else {
              Flow(gap: 3) {
                ForEach(Array(voice.words.enumerated()), id: \.offset) { index, word in
                  if fixing == index {
                    TextField("", text: $text).textFieldStyle(.plain).font(.system(size: 16, weight: .medium)).frame(width: max(70, CGFloat(text.count) * 10 + 18)).padding(.horizontal, 5).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 6).fill(Color.glide.opacity(0.35))).focused($writing).onSubmit { voice.correct(index, to: text); fixing = nil }.onExitCommand { fixing = nil }
                  } else {
                    Button(word) { voice.stop(); text = word; fixing = index; writing = true }.buttonStyle(.plain).font(.system(size: 16, weight: .medium)).padding(.horizontal, 3).padding(.vertical, 2).help("Click to put it right")
                  }
                }
              }.padding(.top, 11)
            }
          }.frame(maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
        }.padding(.vertical, 5)
      }
      if !voice.learned.isEmpty { HStack(spacing: 8) { Tick(); Text("Learned " + voice.learned.map { "“\($0)”" }.joined(separator: ", ")).font(.system(size: 13)); Button("Undo") { Words.shared.undo(voice.learned); voice.learned = [] }.buttonStyle(Push(small: true)) } }
      VStack(alignment: .leading, spacing: 8) {
        Text("Names you say often").font(.system(size: 13.5, weight: .semibold))
        AddWord(hint: "People, projects, apps…")
        ScrollView(showsIndicators: false) { Flow { ForEach(known.words, id: \.text) { word in Chip(text: word.text, learned: word.learned) { withAnimation { Words.shared.remove(word.text) } } } } }.frame(maxHeight: 66)
      }
    }
  }
}

// ── The shortcut, and a first task ───────────────────────────────────────

private struct ShortcutView: View {
  @ObservedObject var state: SetupState
  @AppStorage("docked") private var docked = Settings.defaultDock
  @State private var chosen = Settings.shortcut
  private var keys: [String] { chosen.split(separator: "+").map(String.init) }
  var body: some View {
    VStack(spacing: 20) {
      HStack(spacing: 10) {
        ForEach(keys, id: \.self) { key in
          VStack(spacing: 3) {
            Text(["Control": "⌃", "Shift": "⇧", "Option": "⌥"][key] ?? "").font(.system(size: 15)).frame(height: key == "Space" || key == "G" ? 0 : 18)
            Text(key.lowercased()).font(.system(size: 13, weight: .medium))
          }
          .foregroundStyle(state.pressed ? Color(white: 0.07) : Color.primary)
          .frame(width: key == "Space" ? 190 : 78, height: 66)
          .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(state.pressed ? Color.glide : Color(nsColor: .controlBackgroundColor)).shadow(color: .black.opacity(state.pressed ? 0.08 : 0.22), radius: state.pressed ? 1 : 2.5, y: state.pressed ? 0.5 : 2.5))
          .offset(y: state.pressed ? 2 : 0)
        }
      }.padding(.top, 14)
      Text(state.pressed ? "That's it." : Shortcut.works || testing != nil ? "Press these keys together now." : "Another app uses this one. Pick a different one below.").font(.system(size: 14, weight: .medium)).contentTransition(.opacity)
      HStack(spacing: 8) {
        Text("Use a different one").font(.system(size: 12.5)).foregroundStyle(.secondary)
        Picker("", selection: $chosen) { ForEach(Shortcut.choices, id: \.name) { Text($0.name).tag($0.name) } }.labelsHidden().fixedSize()
      }
      Toggle("Dock Glide in the notch", isOn: $docked).toggleStyle(.switch).tint(.glide)
        .onChange(of: docked) { _ in state.window.onChange() }
    }
    .frame(maxWidth: .infinity)
    .onChange(of: chosen) { name in Settings.shortcut = name; state.pressed = false; if testing == nil { Shortcut.use() }; state.objectWillChange.send() }
    .onAppear { chosen = Settings.shortcut.isEmpty ? Shortcut.choices[0].name : Settings.shortcut }
  }
}

private struct Suggestions: View {
  let pick: (String) -> Void
  private let tasks = [("hand.point.up.left", "Point to where I change my wallpaper", "It shows you the place and explains."), ("note.text", "Open Notes and write a packing list for a weekend by the sea", "It opens the app and types."), ("safari", "Look up how tall the Eiffel Tower is", "It uses your browser.")]
  var body: some View {
    VStack(spacing: 8) {
      ForEach(Array(tasks.enumerated()), id: \.offset) { index, task in
        Button { pick(task.1) } label: {
          Card { HStack(spacing: 13) { Image(systemName: task.0).font(.system(size: 17, weight: .medium)).frame(width: 26); VStack(alignment: .leading, spacing: 2) { Text(task.1).font(.system(size: 13.5, weight: .semibold)); Text(task.2).font(.system(size: 12)).foregroundStyle(.secondary) }; Spacer(minLength: 0) }.padding(.vertical, 4) }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Starts this task immediately").guided(index == 0)
      }
      Text("Press Escape twice to stop a task.").font(.system(size: 12)).foregroundStyle(.secondary).padding(.top, 10).frame(maxWidth: .infinity, alignment: .leading)
    }
  }
}
