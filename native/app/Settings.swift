import AppKit

let agentTag: Int64 = 0x474C4944 // on every event Glide sends itself (native/livedesk.m)

// Tests: "yes" or a scene name. Windows stay behind the others and nothing is pressed.
let testing = ProcessInfo.processInfo.environment["GLIDE_QA"]

enum Settings {
  static let defaults = UserDefaults.standard
  struct Provider: Decodable, Identifiable {
    let id: String, name: String, example: String
  }
  static let providers: [Provider] = {
    let url = URL(fileURLWithPath: Engine.folder).appendingPathComponent("src/providers.json")
    let catalog = (try? JSONDecoder().decode([Provider].self, from: Data(contentsOf: url))) ?? []
    return catalog + [Provider(id: "custom", name: "Custom · OpenAI compatible", example: "")]
  }()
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
  static let efforts = [(name: "Quick", value: "low"), (name: "Balanced", value: "medium"), (name: "Careful", value: "high")]
  static var effort: String { get { defaults.string(forKey: "effort") ?? "low" } set { defaults.set(newValue, forKey: "effort") } }
  static var model: String { get { defaults.string(forKey: "model") ?? "" } set { defaults.set(newValue, forKey: "model") } }
  static var language: String { get { defaults.string(forKey: "language") ?? "" } set { defaults.set(newValue, forKey: "language") } } // spoken; "": the Mac's own
  static var terminal: String { get { defaults.string(forKey: "terminal") ?? "ask" } set { defaults.set(newValue, forKey: "terminal") } } // ask, always, off (src/shell.js)
  static var talk: Bool { get { defaults.bool(forKey: "talk") } set { defaults.set(newValue, forKey: "talk") } }
  // The pointer rides beside your mouse. Off: it rests in the notch.
  static var follows: Bool { get { defaults.object(forKey: "follows") as? Bool ?? true } set { defaults.set(newValue, forKey: "follows") } }
  static var hinted: Bool { get { defaults.bool(forKey: "hinted") } set { defaults.set(newValue, forKey: "hinted") } } // it was said once where Glide lives
  // Apps Glide shall not offer to connect again.
  static var never: [String] { get { defaults.stringArray(forKey: "never connect") ?? [] } set { defaults.set(newValue, forKey: "never connect") } }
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
