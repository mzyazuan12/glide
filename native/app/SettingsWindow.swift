import AppKit
import ServiceManagement
import Speech
import SwiftUI

final class SettingsWindow: NSObject {
  enum Page: String, CaseIterable { case general = "General", voice = "Voice", words = "Your words", access = "Permissions" }
  var onPlacement: () -> Void = {}, onSave: () -> Void = {}, onFind: () -> Void = {}, onSetup: () -> Void = {}, onCheck: () -> Void = {}
  private let choice = Choice(), access = Access(), state = PageState()
  private var window: Window?
  private var closing: NSObjectProtocol?

  func close() {
    window?.close()
    access.watch(false)
    if let closing { NotificationCenter.default.removeObserver(closing) }
  }
  func show(_ page: Page = .general) {
    if window == nil {
      let window = Window("Glide Settings", NSSize(width: 520, height: 600), SettingsView(state: state, choice: choice, access: access, save: { [weak self] in self?.onPlacement() }, setup: { [weak self] in self?.window?.close(); self?.onSetup() }))
      closing = NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] _ in self?.access.watch(false) }
      choice.onChange = { [weak self] in self?.onSave() }
      choice.onCheck = { [weak self] in self?.onCheck() }
      self.window = window
    }
    choice.fill()
    state.page = page
    choice.searching = Settings.tools.isEmpty
    onFind()
    access.watch(true)
    window?.open(as: "settings")
  }
  func toolsChanged() { choice.searching = false; choice.fill() }
  func checked(_ ok: Bool, _ text: String) { withAnimation { choice.checking = false; choice.check = (ok, text) } }
}

final class PageState: ObservableObject { @Published var page = SettingsWindow.Page.general }

private struct SettingsView: View {
  @ObservedObject var state: PageState
  @ObservedObject var choice: Choice
  @ObservedObject var access: Access
  let save: () -> Void, setup: () -> Void
  @Namespace private var place
  var body: some View {
    VStack(spacing: 0) {
      HStack(spacing: 4) {
        ForEach(SettingsWindow.Page.allCases, id: \.self) { page in
          Text(page.rawValue).font(.system(size: 13, weight: .medium)).padding(.horizontal, 14).frame(height: 28)
            .background { if state.page == page { Capsule().fill(Color.primary.opacity(0.12)).matchedGeometryEffect(id: "page", in: place) } }
            .contentShape(Capsule())
            .onTapGesture { withAnimation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.82)) { state.page = page } }
            .accessibilityAddTraits(.isButton)
        }
      }.padding(.top, 12).padding(.bottom, 14)
      ScrollView(showsIndicators: false) {
        Group {
          switch state.page {
          case .general: General(choice: choice, save: save, setup: setup)
          case .voice: VoiceSettings()
          case .words: WordsView()
          case .access: AccessView(access: access)
          }
        }.padding(.horizontal, 28).padding(.bottom, 24)
      }
    }
    .frame(width: 520)
    .frame(maxHeight: .infinity)
    .ignoresSafeArea()
    .background(Ground())
  }
}

private struct Section<Content: View>: View {
  let title: String
  @ViewBuilder var content: Content
  var body: some View { VStack(alignment: .leading, spacing: 8) { Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary); content }.padding(.bottom, 20) }
}

private struct General: View {
  @ObservedObject var choice: Choice
  let save: () -> Void, setup: () -> Void
  @State private var shortcut = Settings.shortcut
  @AppStorage("docked") private var docked = Settings.defaultDock
  @State private var comes = Settings.comes
  @AppStorage("stays") private var stays = true
  @State private var login = SMAppService.mainApp.status == .enabled
  private var clash: String? { testing == nil ? Shortcut.owner(of: shortcut).map { "\($0) already uses \(shortcut). Pick a different one, or free it there." } : nil }
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Section(title: "The AI that steers it") { ChoiceView(choice: choice) }
      Section(title: "Calling it") {
        Card {
          VStack(alignment: .leading, spacing: 11) {
            row("Shortcut") { Picker("", selection: $shortcut) { ForEach(Shortcut.choices, id: \.name) { Text($0.name).tag($0.name) } }.labelsHidden().fixedSize() }
            if let clash { Text(clash).font(.system(size: 12)).foregroundStyle(.red) }
            row("Dock Glide in the notch") { Toggle("Dock Glide in the notch", isOn: $docked).toggleStyle(.switch).labelsHidden().tint(.glide) }
            if !docked {
              row("Opens next to my pointer") { Toggle("", isOn: $comes).toggleStyle(.switch).labelsHidden().tint(.glide) }
              row("Stays on screen while it rests") { Toggle("", isOn: $stays).toggleStyle(.switch).labelsHidden().tint(.glide) }
            }
            row("Opens when I log in") { Toggle("", isOn: $login).toggleStyle(.switch).labelsHidden().tint(.glide) }
          }
        }
      }
      Button("Go through the setup again") { setup() }.buttonStyle(Push(small: true))
    }
    .onChange(of: shortcut) { name in Settings.shortcut = name; if testing == nil { Shortcut.use() } }
    .onChange(of: docked) { _ in save() }
    .onChange(of: comes) { Settings.comes = $0 }
    .onChange(of: stays) { _ in save() }
    .onChange(of: login) { on in guard testing == nil else { return }; do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } } catch { login = SMAppService.mainApp.status == .enabled } }
  }
  private func row<Control: View>(_ name: String, @ViewBuilder _ control: () -> Control) -> some View { HStack { Text(name).font(.system(size: 13.5)); Spacer(); control() }.frame(minHeight: 24) }
}

private struct WordsView: View {
  @StateObject private var known = Known()
  @State private var say = ""
  @State private var write = ""
  @State private var learns = Settings.learns
  var body: some View {
    VStack(alignment: .leading, spacing: 0) {
      Section(title: "Names and words Glide listens for") {
        AddWord()
        if known.words.isEmpty { Text("Nothing here yet. Add the names you say often, or correct a word once and it shows up by itself.").font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.top, 4) }
        Flow { ForEach(known.words, id: \.text) { word in Chip(text: word.text, learned: word.learned) { withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.8)) { Words.shared.remove(word.text) } } } }
      }
      Section(title: "When I say this, write that") {
        HStack(spacing: 8) {
          TextField("my address", text: $say).line()
          Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
          TextField("12 Garden Street", text: $write).line().onSubmit(add)
          Button("Add", action: add).buttonStyle(Push(small: true)).disabled(say.isEmpty || write.isEmpty)
        }
        ForEach(known.swaps, id: \.say) { swap in
          Card { HStack(spacing: 8) { Text(swap.say); Image(systemName: "arrow.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary); Text(swap.write); Spacer(); Button { withAnimation { Words.shared.swap(say: swap.say, write: "") } } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary) }.buttonStyle(.plain).accessibilityLabel("Remove") }.font(.system(size: 13)) }
        }
      }
      Section(title: "Learning") {
        Card {
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 3) {
              Text("Remember words I put right").font(.system(size: 13.5))
              Text("When you fix a name in Glide or in text it typed for you, it remembers that name, on this Mac only. A word you take out stays out.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Toggle("", isOn: $learns).toggleStyle(.switch).labelsHidden().tint(.glide)
          }
        }
      }
    }.onChange(of: learns) { Settings.learns = $0 }
  }
  private func add() { withAnimation { Words.shared.swap(say: say, write: write) }; say = ""; write = "" }
}
