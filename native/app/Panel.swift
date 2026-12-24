// The open notch: a line to write in, what was done in this session, and every
// setting, as pages of one panel.

import AppKit
import SwiftUI

// Takes the first click, although another app is in front.
final class Host<Content: View>: NSHostingView<Content> { override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true } }

// One task of this session and how it ended.
struct Recent: Identifiable, Equatable {
  enum End { case done, answered, stopped, failed }
  let id = UUID()
  let task: String, text: String, end: End, at: Date
}

final class Panel: ObservableObject {
  enum Page: String, CaseIterable {
    case home, ai, voice, words, look, shortcut, connections, permissions, about
    var name: String { ["home": "Glide", "ai": "AI", "voice": "Voice", "words": "Words", "look": "Look", "shortcut": "Shortcut", "connections": "Connections", "permissions": "Permissions", "about": "About"][rawValue]! }
    var symbol: String { ["home": "house", "ai": "sparkles", "voice": "waveform", "words": "character.book.closed", "look": "paintpalette", "shortcut": "keyboard", "connections": "link", "permissions": "hand.raised", "about": "info.circle"][rawValue]! }
  }
  @Published var page = Page.home
  @Published var forward = true
  @Published var recents: [Recent] = []
  @Published var opened: UUID?          // the recent whose answer is unfolded
  @Published var composer: CGFloat = 58 // the line to write in lies over this much of the first page
  @Published var room: CGFloat = 520    // how high a page may get
  @Published var setup = false          // the first-time setup has the panel
  @Published var news = ""              // a newer version
  @Published var updating = ""
  @Published var pressed = false        // the shortcut was pressed while its page is open
  @Published var talk = Settings.talk   // voice mode
  let choice = Choice(), access = Access(), links = Links(), keys = KeyState()
  lazy var steps = SetupState(self)

  var onHeight: () -> Void = {}, onSave: () -> Void = {}, onLook: () -> Void = {}, onPlace: () -> Void = {}, onTalk: (Bool) -> Void = { _ in }
  var onTask: (String) -> Void = { _ in }, onGo: (Page) -> Void = { _ in }, onUpdate: () -> Void = {}, onCheck: (@escaping (String) -> Void) -> Void = { _ in }, onSetup: () -> Void = {}, onQuit: (Bool) -> Void = { _ in }
  var onDone: (String) -> Void = { _ in }
  var onAllowed: () -> Void = {}

  private(set) var heights: [String: CGFloat] = [:]
  private var name: String { setup ? "setup \(steps.step.rawValue)" : page.rawValue }
  static let foot: CGFloat = 58 // the buttons under a step of the setup
  var height: CGFloat { min(room, (heights[name] ?? (page == .home && !setup ? composer + 96 : 330)) + (setup ? Panel.foot : 0)) }
  func measured(_ name: String, _ height: CGFloat) {
    guard height > 1, abs((heights[name] ?? 0) - height) > 0.5 else { return }
    heights[name] = height
    if name == self.name { onHeight() }
  }

  func go(_ next: Page) {
    guard next != page else { return }
    let all = Page.allCases
    forward = all.firstIndex(of: next)! > all.firstIndex(of: page)!
    pressed = false
    withAnimation(.slide) { page = next }
    access.watch(next == .permissions)
    if next == .shortcut { keys.look() }
    onGo(next)
  }

  func add(_ recent: Recent) { recents.insert(recent, at: 0); if recents.count > 30 { recents.removeLast() } }
}

// A page as high as what is in it. Longer ones scroll, and fade out where they go on.
struct Measured<Content: View>: View {
  let name: String
  @ObservedObject var panel: Panel
  @ViewBuilder var content: Content
  var body: some View {
    let long = (panel.heights[name] ?? 0) > panel.room - (panel.setup ? Panel.foot : 0) + 1
    ScrollView(showsIndicators: false) {
      content.frame(maxWidth: .infinity, alignment: .topLeading)
        .background(GeometryReader { size in Color.clear.preference(key: Tall.self, value: size.size.height) })
    }
    .scrollDisabled(!long)
    .mask { VStack(spacing: 0) { Color.black; LinearGradient(colors: [.black, .black.opacity(long ? 0 : 1)], startPoint: .top, endPoint: .bottom).frame(height: 22) } }
    .onPreferenceChange(Tall.self) { height in DispatchQueue.main.async { panel.measured(name, height) } }
  }
}
private struct Tall: PreferenceKey { static var defaultValue: CGFloat = 0; static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) } }

struct PanelBody: View {
  @ObservedObject var panel: Panel
  var body: some View {
    ZStack(alignment: .top) {
      if panel.setup { SetupView(panel: panel, state: panel.steps, choice: panel.choice, access: panel.access) } else {
        switch panel.page {
        case .home: Measured(name: "home", panel: panel) { Home(panel: panel) }.transition(move)
        case .ai: page("ai") { ChoiceView(choice: panel.choice) }
        case .voice: page("voice") { VoiceSettings(panel: panel) }
        case .words: page("words") { WordsPage() }
        case .look: page("look") { LookPage(panel: panel) }
        case .shortcut: page("shortcut") { ShortcutPage(panel: panel, keys: panel.keys) }
        case .connections: page("connections") { ConnectionsPage(links: panel.links) }
        case .permissions: page("permissions") { VStack(alignment: .leading, spacing: 14) { AccessView(access: panel.access); TerminalChoice(change: panel.choice.onChange) } }
        case .about: page("about") { AboutPage(panel: panel) }
        }
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .environment(\.colorScheme, .dark)
    .tint(Color.white)
  }
  private func page<Content: View>(_ name: String, @ViewBuilder _ content: @escaping () -> Content) -> some View {
    Measured(name: name, panel: panel) { content().padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14) }.transition(move)
  }
  private var move: AnyTransition {
    calm ? .opacity : .asymmetric(insertion: .offset(x: panel.forward ? 46 : -46).combined(with: .opacity), removal: .offset(x: panel.forward ? -46 : 46).combined(with: .opacity))
  }
}

// ── The first page ───────────────────────────────────────────────────────

private struct Home: View {
  @ObservedObject var panel: Panel
  private let ideas = ["Change my wallpaper to a mountain lake", "Open Notes and write a packing list for a weekend by the sea", "How much space is left on this Mac?"]
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Color.clear.frame(height: panel.composer)
      VoiceMode(panel: panel, keys: panel.keys).padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 8)
      if panel.recents.isEmpty {
        Text("Try").font(.system(size: 12, weight: .medium)).foregroundStyle(Color.second).padding(.leading, 20).padding(.top, 6).padding(.bottom, 2)
        ForEach(ideas, id: \.self) { idea in Item(symbol: "arrow.turn.down.right", tone: .second, title: idea) { panel.onTask(idea) }.accessibilityHint("Starts this task") }
      } else {
        ForEach(panel.recents.prefix(panel.opened == nil ? 5 : 30)) { recent in RecentRow(panel: panel, recent: recent) }
      }
    }.padding(.bottom, 8)
  }
}

// The one switch for talking without any key.
struct VoiceMode: View {
  @ObservedObject var panel: Panel
  @ObservedObject var keys: KeyState
  var body: some View {
    let on = Binding(get: { panel.talk }, set: { panel.onTalk($0) }), press = keys.chord.action
    HStack(spacing: 12) {
      Image(systemName: panel.talk ? "waveform" : "mic.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(panel.talk ? Color.black : Color.first)
        .frame(width: 32, height: 32).background(Circle().fill(panel.talk ? Color.white : Color.fill))
      VStack(alignment: .leading, spacing: 2) {
        Text("Voice mode").font(.system(size: 13, weight: .medium)).foregroundStyle(Color.first)
        Hint(panel.talk ? "On. Just talk. Glide starts when you pause." : "Off. \(press) and say it.")
      }
      Spacer(minLength: 0)
      Toggle("Voice mode", isOn: on).toggleStyle(Flip()).labelsHidden()
    }
    .padding(.horizontal, 12).padding(.vertical, 10)
    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.box))
    .contentShape(Rectangle())
    .accessibilityElement(children: .contain)
  }
}

private struct Item: View {
  let symbol: String, tone: Color, title: String
  var time = ""
  let press: () -> Void
  @State private var over = false
  var body: some View {
    Button(action: press) {
      HStack(spacing: 10) {
        Image(systemName: symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(tone).frame(width: 16)
        Text(title).font(.system(size: 13)).foregroundStyle(Color.first).lineLimit(1).truncationMode(.tail)
        Spacer(minLength: 0)
        if !time.isEmpty { Text(time).font(.system(size: 11.5)).monospacedDigit().foregroundStyle(Color.third) }
      }
      .padding(.horizontal, 12).frame(height: 34)
      .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(over ? Color.box : .clear))
      .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { over = $0 }.padding(.horizontal, 10)
  }
}

private struct RecentRow: View {
  @ObservedObject var panel: Panel
  let recent: Recent
  @State private var copied = false
  private var open: Bool { panel.opened == recent.id }
  private var look: (String, Color) { [.done: ("checkmark", Color.second), .answered: ("text.bubble", Color.second), .stopped: ("stop.fill", Color.third), .failed: ("exclamationmark.triangle", Color.alarm)][recent.end]! }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Item(symbol: look.0, tone: look.1, title: recent.task, time: recent.at.formatted(date: .omitted, time: .shortened)) { withAnimation(.slide) { panel.opened = open ? nil : recent.id } }
        .accessibilityLabel("\(recent.task), \(recent.end == .failed ? "failed" : recent.end == .stopped ? "stopped" : "done")")
      if open {
        VStack(alignment: .leading, spacing: 10) {
          Text(recent.text.isEmpty ? "Done" : recent.text).font(.system(size: 13)).foregroundStyle(Color.first.opacity(0.86)).lineSpacing(3).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
          HStack(spacing: 8) {
            Button("Do it again") { panel.onTask(recent.task) }.buttonStyle(Push(small: true))
            if !recent.text.isEmpty { Button(copied ? "Copied" : "Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(recent.text, forType: .string); copied = true }.buttonStyle(Push(small: true)) }
          }
        }.padding(.leading, 48).padding(.trailing, 24).padding(.top, 2).padding(.bottom, 12).transition(.opacity)
      }
    }
  }
}

// ── The icons at the bottom ──────────────────────────────────────────────

struct Rail: View {
  static let height: CGFloat = 50
  @ObservedObject var panel: Panel
  @Namespace private var place
  @State private var over: Panel.Page?
  var body: some View {
    VStack(spacing: 0) {
      Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
      HStack(spacing: 0) {
        ForEach(Panel.Page.allCases, id: \.self) { page in
          let on = panel.page == page
          Button { panel.go(page) } label: {
            Image(systemName: page.symbol).symbolVariant(on ? .fill : .none).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.first : over == page ? Color.first : Color.second)
              .frame(width: 38, height: 30)
              .background { if on { Capsule().fill(Color.fill).matchedGeometryEffect(id: "page", in: place) } }
              .overlay(alignment: .topTrailing) { if page == .about && !panel.news.isEmpty { Circle().fill(Color.glide).frame(width: 6, height: 6).offset(x: -7, y: 4) } }
              .contentShape(Rectangle())
          }
          .buttonStyle(.plain).help(page.name).accessibilityLabel(page.name).accessibilityAddTraits(on ? .isSelected : [])
          .onHover { over = $0 ? page : over == page ? nil : over }
          .frame(maxWidth: .infinity)
        }
      }.padding(.horizontal, 14).frame(maxHeight: .infinity)
    }
    .frame(height: Rail.height)
    .background(alignment: .bottom) { Color.black.frame(height: Rail.height + 40).offset(y: 40) } // pages end behind it
    .environment(\.colorScheme, .dark)
  }
}
