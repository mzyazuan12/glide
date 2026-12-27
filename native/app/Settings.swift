import AppKit

let agentTag: Int64 = 0x474C4944 // on every event Glide sends itself (native/livedesk.m)

// Tests: "yes" or a scene name. Windows stay behind the others and nothing is pressed.
let testing = ProcessInfo.processInfo.environment["GLIDE_QA"]

enum Settings {
  static let defaults = UserDefaults.standard
  struct Provider: Decodable, Identifiable {
    let id: String, name: String, example: String
  }
  private static func list<Entry: Decodable>(_ file: String) -> [Entry] {
    let url = URL(fileURLWithPath: Engine.folder).appendingPathComponent("src/\(file).json")
    return (try? JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))) ?? []
  }
  static let providers: [Provider] = list("providers") + [Provider(id: "custom", name: "Custom · OpenAI compatible", example: "")]
  // What a spoken task of two to five steps came to with a model (docs/measured.md): the share of a plan's limit,
  // or US cents for whoever pays for the tokens.
  private struct Use: Decodable { let models: [String], cents: Double, plan: String }
  private static let uses: [Use] = list("uses")
  static func share(_ model: String) -> String { uses.first { $0.models.contains(model) }?.plan ?? "" }
  static func use(_ model: String) -> String {
    guard let use = uses.first(where: { $0.models.contains(model) }) else { return "" }
    if ownSignIn.contains(provider(model)) { return use.plan.components(separatedBy: " of ")[0] + " a task" }
    return "about \(use.cents < 10 ? String(format: "%.1f", use.cents) : String(Int(use.cents.rounded()))) ¢ a task"
  }
  static var models: [String] { providers.map { $0.id + ":" + $0.example } }
  static var endpoint: String {
    get { defaults.string(forKey: "endpoint") ?? "" }
    set { defaults.set(newValue, forKey: "endpoint") }
  }
  static func valid(_ address: String) -> Bool {
    guard let url = URLComponents(string: address), let host = url.host, !host.isEmpty,
          url.user == nil, url.password == nil, url.query == nil, url.fragment == nil, url.url != nil else { return false }
    return url.scheme == "https" || (url.scheme == "http" && ["localhost","127.0.0.1","[::1]"].contains(host))
  }
  static func account(_ provider: String) -> String { provider == "custom" ? "custom " + endpoint : provider }
  // AI tools that bring their own sign-in (src/agents.js), and the ones found on this Mac.
  struct Tool { let id: String, name: String, models: [String] }
  static let ownSignIn = ["claude-code", "codex", "grok", "cursor", "opencode"]
  static var tools: [Tool] = []
  static func found(_ list: [[String: Any]]) {
    tools = list.compactMap { tool in
      guard let id = tool["id"] as? String, let name = tool["name"] as? String, let models = tool["models"] as? [String], !models.isEmpty else { return nil }
      return Tool(id: id, name: name, models: models)
    }
  }
  static let efforts = [(name: "High", value: "high"), (name: "Medium", value: "medium"), (name: "Low", value: "low")]
  static var effort: String { get { defaults.string(forKey: "effort") ?? "low" } set { defaults.set(newValue, forKey: "effort") } }
  static var model: String { get { defaults.string(forKey: "model") ?? "" } set { defaults.set(newValue, forKey: "model") } }
  static var language: String { get { defaults.string(forKey: "language") ?? "" } set { defaults.set(newValue, forKey: "language") } } // spoken; "": the Mac's own
  // How much Glide does by itself: ask, auto or bypass (src/loop.js).
  static var permission: String { get { defaults.string(forKey: "permission") ?? "auto" } set { defaults.set(newValue, forKey: "permission") } }
  static let permissions = [(value: "ask", name: "Ask"), (value: "auto", name: "Auto"), (value: "bypass", name: "Bypass")]
  // Apps that Glide neither sees nor uses, by bundle id.
  static var privateApps: [String] { get { defaults.stringArray(forKey: "private") ?? [] } set { defaults.set(newValue, forKey: "private") } }
  static var terminal: Bool { get { defaults.string(forKey: "terminal") != "off" } set { defaults.set(newValue ? "on" : "off", forKey: "terminal") } }
  // Voice mode: the microphone stays on, and the model knows what was meant for it.
  static var open: Bool { get { defaults.string(forKey: "listen") == "always" } set { defaults.set(newValue ? "always" : "key", forKey: "listen") } }
  // Or the shortcut calls it for one request only.
  static var once: Bool { get { defaults.bool(forKey: "one request") } set { defaults.set(newValue, forKey: "one request") } }
  // Where its bar is, from 0 to 1, counted from the lower left.
  static var spot: CGPoint {
    get { let at = defaults.array(forKey: "voice window") as? [Double] ?? []; return at.count == 2 ? CGPoint(x: at[0], y: at[1]) : CGPoint(x: 1, y: 0) }
    set { defaults.set([Double(newValue.x), Double(newValue.y)], forKey: "voice window") }
  }
  // Parakeet hears you, when it is on this Mac (QuickEars.swift). Off: Apple's recogniser.
  static var quick: Bool { get { defaults.object(forKey: "quick ears") as? Bool ?? true } set { defaults.set(newValue, forKey: "quick ears") } }
  // The pointer rides beside your mouse. Off: it rests in the notch.
  static var follows: Bool { get { defaults.object(forKey: "follows") as? Bool ?? true } set { defaults.set(newValue, forKey: "follows") } }
  static var hinted: Bool { get { defaults.bool(forKey: "hinted") } set { defaults.set(newValue, forKey: "hinted") } } // it was said once where Glide lives
  // Speech services (Services.swift). "": this Mac hears, and Glide does not talk.
  static var hearing: String { get { defaults.string(forKey: "hearing") ?? "" } set { defaults.set(newValue, forKey: "hearing") } }
  static var voice: String { get { defaults.string(forKey: "voice") ?? "" } set { defaults.set(newValue, forKey: "voice") } }
  static func own(_ name: String) -> String { defaults.string(forKey: "speech " + name) ?? "" }
  static func own(_ name: String, _ value: String) { defaults.set(value.trimmingCharacters(in: .whitespaces), forKey: "speech " + name) }
  static var learns: Bool { get { defaults.object(forKey: "learns") as? Bool ?? true } set { defaults.set(newValue, forKey: "learns") } }
  static var welcomed: Bool { get { defaults.bool(forKey: "welcomed") } set { defaults.set(newValue, forKey: "welcomed") } } // the first-time setup is done
  static func provider(_ model: String) -> String { String(model.split(separator: ":", maxSplits: 1).first ?? "") }
  static func needsKey(_ model: String) -> Bool { !(["ollama", "lmstudio", "custom", ""] + ownSignIn).contains(provider(model)) }

  static func hasSavedKey(_ account: String) -> Bool {
    testing == nil && Credentials.login.contains(account)
  }
}
