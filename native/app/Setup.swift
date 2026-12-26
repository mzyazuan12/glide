// The first time somebody opens Glide: which AI, what macOS has to allow, a try
// at talking, the shortcut, and a first task. It all happens in the notch, where
// Glide lives from then on, and the pointer shows what to press next. It goes on
// where it was after a restart, and only the first two steps are needed.

import AppKit
import SwiftUI

final class SetupState: ObservableObject {
  enum Step: Int, CaseIterable { case tool = 1, permissions, voice, shortcut, ready }
  @Published var step = Step.tool
  @Published var forward = true
  // Only the permissions, for somebody who has been through the rest.
  enum Again { case no, updated, missing }
  @Published private(set) var again = Again.no
  private unowned let panel: Panel
  let voice = VoiceTry()
  private var first = FirstTask()
  init(_ panel: Panel) { self.panel = panel }

  func begin(_ step: Step? = nil, again: Again = .no) {
    first = FirstTask()
    self.again = again
    self.step = step ?? Step(rawValue: Settings.defaults.integer(forKey: "setup")) ?? .tool
    entered()
  }
  func go(_ by: Int) {
    guard let next = Step(rawValue: step.rawValue + by) else { return }
    forward = by > 0
    withAnimation(.slide) { step = next }
    entered()
    panel.onHeight()
  }
  private func entered() {
    if testing == nil && again == .no { Settings.defaults.set(step.rawValue, forKey: "setup") }
    panel.access.watch(step == .permissions)
    panel.pressed = false
    if step != .voice { voice.stop() }
    if step == .shortcut { Shortcut.shared.use(); panel.keys.look() }
  }
  func leave() { panel.access.watch(false); voice.stop() }

  func allowed() { leave(); panel.onAllowed() }

  // One click on a task is enough, and the second one of a double click does nothing.
  func finish(_ task: String) {
    guard step == .ready else { return }
    first.choose(task) { selection in
      if testing == nil { Settings.welcomed = true; Settings.defaults.set(0, forKey: "setup") }
      leave()
      panel.onDone(selection)
    }
  }
}

struct SetupView: View {
  @ObservedObject var panel: Panel
  @ObservedObject var state: SetupState
  @ObservedObject var choice: Choice
  @ObservedObject var access: Access
  @ObservedObject private var voice: VoiceTry
  init(panel: Panel, state: SetupState, choice: Choice, access: Access) { self.panel = panel; self.state = state; self.choice = choice; self.access = access; voice = state.voice }

  private var ready: Bool {
    switch state.step {
    case .tool: return choice.ready
    case .permissions: return access.allowed.isSuperset(of: [.screen, .control])
    default: return true
    }
  }
  private var next: String {
    if state.again != .no { return "Done" }
    switch state.step {
    case .voice: return voice.words.isEmpty ? "Skip" : "Continue"
    case .shortcut: return panel.pressed ? "Continue" : "Skip"
    case .ready: return "Write my own"
    default: return "Continue"
    }
  }

  var body: some View {
    VStack(spacing: 0) {
      ZStack(alignment: .top) {
        switch state.step {
        case .tool: page("Which AI should steer it?", "Glide is a pointer that clicks, types and shows you around. The thinking is done by an AI you already use.") { ChoiceView(choice: choice) }
        case .permissions: page(state.again == .updated ? "Allow Glide one last time" : state.again == .missing ? "Glide can't work yet" : "Let it see and click", state.again == .updated ? "This version has a lasting signature. macOS asks once more, and remembers it after every update from now on." : state.again == .missing ? "macOS has some of this switched off. Turn it on, and Glide goes on where it was." : "macOS asks you once. Glide looks and acts only while it works for you.") { AccessView(access: access) }
        case .voice: page("Say something", "For example “Open Notes and write down three ideas for dinner.” Is a word wrong? Click it and put it right. Glide remembers.") { VoiceView(voice: voice) }
        case .shortcut: page("Call it from anywhere", "") { ShortcutPage(panel: panel, keys: panel.keys, brief: true) }
        case .ready: page("Try it", "One click starts it. Escape twice stops it.") { Suggestions { state.finish($0) } }
        }
      }.frame(maxHeight: .infinity, alignment: .top).clipped()
      HStack(spacing: 10) {
        Button("Back") { state.go(-1) }.buttonStyle(Push()).opacity(state.step == .tool || state.again != .no ? 0 : 1).disabled(state.step == .tool || state.again != .no)
        Spacer()
        HStack(spacing: 6) { ForEach(SetupState.Step.allCases, id: \.rawValue) { step in Capsule().fill(step == state.step ? Color.first : Color.white.opacity(0.2)).frame(width: step == state.step ? 16 : 6, height: 6) } }.accessibilityElement().accessibilityLabel("Step \(state.step.rawValue) of 5").opacity(state.again == .no ? 1 : 0).accessibilityHidden(state.again != .no)
        Spacer()
        Button(next) { state.again != .no ? state.allowed() : state.step == .ready ? state.finish("") : state.go(1) }.buttonStyle(Push(strong: ready && ["Continue", "Done"].contains(next))).disabled(!ready).guided(ready && ["Continue", "Done"].contains(next))
      }.padding(.horizontal, 20).frame(height: Panel.foot)
    }
    .overlayPreferenceValue(Guided.self) { place in
      GeometryReader { room in
        if let place { let at = room[place]; FigureView(size: 30, point: !Settings.shape.plain).position(x: at.maxX - 5, y: at.midY + 13).animation(calm ? nil : .spring(response: 0.55, dampingFraction: 0.8), value: at) }
      }.allowsHitTesting(false).accessibilityHidden(true)
    }
  }

  private func page<Content: View>(_ title: String, _ about: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
    Measured(name: "setup \(state.step.rawValue)", panel: panel) {
      VStack(alignment: .leading, spacing: 0) {
        Text(title).font(.system(size: 20, weight: .semibold)).foregroundStyle(Color.first).padding(.bottom, 4).accessibilityAddTraits(.isHeader)
        if !about.isEmpty { Text(about).font(.system(size: 13)).foregroundStyle(Color.second).fixedSize(horizontal: false, vertical: true).lineSpacing(2) }
        content().padding(.top, 14)
      }.padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 6)
    }
    .transition(calm ? .opacity : .asymmetric(insertion: .offset(x: state.forward ? 46 : -46).combined(with: .opacity), removal: .offset(x: state.forward ? -46 : 46).combined(with: .opacity)))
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
      Box {
        HStack(alignment: .top, spacing: 14) {
          Button { voice.toggle() } label: {
            ZStack {
              Circle().fill(Color.white.opacity(0.22)).scaleEffect(voice.on ? 1 + voice.level * 0.5 : 0.9).animation(.easeOut(duration: 0.09), value: voice.level)
              Circle().fill(Color.white)
              Image(systemName: voice.on ? "waveform" : "mic.fill").font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.black)
            }.frame(width: 44, height: 44)
          }.buttonStyle(.plain).guided(!voice.on && voice.words.isEmpty).accessibilityLabel(voice.on ? "Stop listening" : "Talk")
          Group {
            if !voice.problem.isEmpty { Text(voice.problem).font(.system(size: 13)).foregroundStyle(Color.alarm).padding(.top, 13) } else if voice.words.isEmpty { Text(voice.on ? "Listening…" : "Click the microphone and talk").font(.system(size: 14)).foregroundStyle(Color.second).padding(.top, 13) } else {
              Flow(gap: 2) {
                ForEach(Array(voice.words.enumerated()), id: \.offset) { index, word in
                  if fixing == index {
                    TextField("", text: $text).textFieldStyle(.plain).font(.system(size: 15, weight: .medium)).frame(width: max(70, CGFloat(text.count) * 9 + 18)).padding(.horizontal, 5).padding(.vertical, 2).background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.2))).focused($writing).onSubmit { voice.correct(index, to: text); fixing = nil }.onExitCommand { fixing = nil }
                  } else {
                    Button(word) { voice.stop(); text = word; fixing = index; writing = true }.buttonStyle(.plain).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.first).padding(.horizontal, 3).padding(.vertical, 2).help("Click to put it right")
                  }
                }
              }.padding(.top, 10)
            }
          }.frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        }.padding(14)
      }
      if !voice.learned.isEmpty { HStack(spacing: 8) { Tick(); Text("Learned " + voice.learned.map { "“\($0)”" }.joined(separator: ", ")).font(.system(size: 13)).foregroundStyle(Color.first); Button("Undo") { Words.shared.undo(voice.learned); voice.learned = [] }.buttonStyle(Push(small: true)) } }
      VStack(alignment: .leading, spacing: 8) {
        Text("Names you say often").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.second).padding(.leading, 4)
        AddWord(hint: "People, projects, apps")
        if !known.words.isEmpty { Flow { ForEach(known.words.prefix(12), id: \.text) { word in Chip(text: word.text, learned: word.learned) { withAnimation(.quick) { Words.shared.remove(word.text) } } } } }
      }
    }
  }
}

// ── A first task ─────────────────────────────────────────────────────────

private struct Suggestions: View {
  let pick: (String) -> Void
  private let tasks = [("play.rectangle", "Open YouTube and search for rain sounds", "One new tab, with the search already in it"), ("note.text", "Open Notes and write a packing list for a weekend by the sea", "It opens the app and types"), ("safari", "Look up how tall the Eiffel Tower is", "It uses your browser")]
  var body: some View {
    Box {
      ForEach(Array(tasks.enumerated()), id: \.offset) { index, task in
        if index > 0 { Rule(inset: 50) }
        Start(symbol: task.0, name: task.1, about: task.2) { pick(task.1) }.guided(index == 0)
      }
    }
  }
}
private struct Start: View {
  let symbol: String, name: String, about: String, press: () -> Void
  @State private var over = false
  var body: some View {
    Button(action: press) {
      HStack(spacing: 12) {
        Image(systemName: symbol).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.first).frame(width: 24)
        VStack(alignment: .leading, spacing: 2) { Text(name).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first).multilineTextAlignment(.leading); Hint(about) }
        Spacer(minLength: 0)
      }.padding(.horizontal, 14).padding(.vertical, 11).background(over ? Color.white.opacity(0.05) : .clear).contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { over = $0 }.accessibilityHint("Starts this task immediately")
  }
}
