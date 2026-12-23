import AppKit
import Security

let agentTag: Int64 = 0x474C4944 // on every event Glide sends itself (native/livedesk.m)
let yellow = NSColor(srgbRed: 1, green: 0.839, blue: 0.039, alpha: 1)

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
  static var talk: Bool { get { defaults.bool(forKey: "talk") } set { defaults.set(newValue, forKey: "talk") } }
  static var shortcut: String { get { defaults.string(forKey: "shortcut") ?? "" } set { defaults.set(newValue, forKey: "shortcut") } }
  // Keep a deliberately hidden or manually positioned pointer on upgrade.
  static var defaultDock: Bool { stays && defaults.object(forKey: "spot") == nil }
  static var docked: Bool { defaults.object(forKey: "docked") as? Bool ?? defaultDock }
  // Where the pointer rests, as a share of the screen: 0, 0 is bottom left, 1, 1 top right.
  static let spots: [(name: String, at: CGPoint)] = [
    ("Top left", CGPoint(x: 0, y: 1)), ("Top", CGPoint(x: 0.5, y: 1)), ("Top right", CGPoint(x: 1, y: 1)),
    ("Bottom left", CGPoint(x: 0, y: 0)), ("Bottom", CGPoint(x: 0.5, y: 0)), ("Bottom right", CGPoint(x: 1, y: 0)),
  ]
  static var spot: CGPoint {
    get { let kept = defaults.array(forKey: "spot") as? [Double] ?? []; return kept.count == 2 ? CGPoint(x: min(max(kept[0], 0), 1), y: min(max(kept[1], 0), 1)) : spots[2].at }
    set { defaults.set([Double(newValue.x), Double(newValue.y)], forKey: "spot") }
  }
  // Pressed anywhere, the shortcut opens Glide next to your mouse. Off: where it rests.
  static var comes: Bool { get { defaults.object(forKey: "comes") as? Bool ?? true } set { defaults.set(newValue, forKey: "comes") } }
  // The small pointer stays in its place while there is nothing to do. Off: it goes away.
  static var stays: Bool { get { defaults.object(forKey: "stays") as? Bool ?? true } set { defaults.set(newValue, forKey: "stays") } }
  // Speech services (Services.swift). "": this Mac hears, and Glide does not talk.
  static var hearing: String { get { defaults.string(forKey: "hearing") ?? "" } set { defaults.set(newValue, forKey: "hearing") } }
  static var voice: String { get { defaults.string(forKey: "voice") ?? "" } set { defaults.set(newValue, forKey: "voice") } }
  static func own(_ name: String) -> String { defaults.string(forKey: "speech " + name) ?? "" }
  static func own(_ name: String, _ value: String) { defaults.set(value.trimmingCharacters(in: .whitespaces), forKey: "speech " + name) }
  static var learns: Bool { get { defaults.object(forKey: "learns") as? Bool ?? true } set { defaults.set(newValue, forKey: "learns") } }
  static var welcomed: Bool { get { defaults.bool(forKey: "welcomed") } set { defaults.set(newValue, forKey: "welcomed") } } // the first-time setup is done
  static func provider(_ model: String) -> String { String(model.split(separator: ":", maxSplits: 1).first ?? "") }
  static func needsKey(_ model: String) -> Bool { !(["ollama", "lmstudio", "custom", ""] + ownSignIn).contains(provider(model)) }

  // Keys live in the Mac's keychain, one per provider.
  private static func item(_ provider: String) -> [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "Glide", kSecAttrAccount: provider] }
  static func key(for provider: String) -> String {
    var query = item(provider); query[kSecReturnData] = true
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data else { return "" }
    return String(decoding: data, as: UTF8.self)
  }
  static func save(key: String, for provider: String) {
    let data = Data(key.utf8)
    let status = SecItemUpdate(item(provider) as CFDictionary, [kSecValueData: data] as CFDictionary)
    if status == errSecItemNotFound {
      var query = item(provider); query[kSecValueData] = data; query[kSecAttrLabel] = "Glide (\(provider))"
      SecItemAdd(query as CFDictionary, nil)
    }
  }
}
