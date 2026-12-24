// The engine is src/bar.js, run with Node: it asks the model and moves the mouse.
// It starts when somebody types or talks and leaves when nothing has happened for
// a while. The two exchange one JSON object per line.

import Foundation

final class Engine {
  var onMessage: ([String: Any]) -> Void = { _ in }
  private var process: Process?
  private var input: FileHandle?
  private var pending = Data()
  private var configured = false
  private var awaitingKey: [[String: Any]] = []
  private let loadKey: (String) -> Credentials.Result
  init(loadKey: @escaping (String) -> Credentials.Result = { account in
    testing == nil ? Credentials.login.key(account) : .value("test-key")
  }) { self.loadKey = loadKey }

  var waitingForAccess: Bool { !awaitingKey.isEmpty }
  private var idle: Timer?
  var busy = false { didSet { rest(); if !busy && stale { stale = false; stop() } } }
  private var stale = false

  static var color = "" // of its marks on the screen, like #3A7BFF

  // The settings changed: a new engine for the next task. One that works goes on.
  func renew() { if busy { stale = true } else { stop() } }

  // Load Node as soon as the microphone opens. Screen capture and the
  // provider connection still wait for speech or typing.
  func prime() {
    guard process == nil, !Settings.model.isEmpty else { return }
    if start() { rest() }
  }

  static var folder: String { ProcessInfo.processInfo.environment["GLIDE_ENGINE"] ?? Bundle.main.resourcePath! + "/engine" }

  // Where Node is: inside the app if it was downloaded, else written down when
  // Glide was built, then the usual places.
  private static var node: String? {
    let noted = (try? String(contentsOfFile: folder + "/node-path", encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    return ([folder + "/bin/node", noted].compactMap { $0 } + ["/opt/homebrew/bin/node", "/usr/local/bin/node"]).first { FileManager.default.isExecutableFile(atPath: $0) }
  }

  func send(_ message: [String: Any]) {
    if process == nil && !start() { return }
    rest()
    let type = message["type"] as? String ?? ""
    // Tool discovery, connections and opening an empty editor don't need a model secret.
    if ["find", "connections", "connect", "disconnect", "connections_key"].contains(type) || configured { write(message); return }
    if waitingForAccess {
      if type == "stop" { stop(); return }
      // On dismissal or switching to typing, discard earlier dictation before
      // it can trigger any speculative clicks. Retain explicit submissions.
      if type == "quiet" || type == "typing" {
        awaitingKey.removeAll { ["voice", "words", "settled", "busy"].contains($0["type"] as? String ?? "") }
      }
      if type == "prepare" { return }
      if type == "words", awaitingKey.last?["type"] as? String == type { awaitingKey.removeLast() }
      awaitingKey.append(message)
      return
    }
    guard !["stop", "quiet", "typing", "compose"].contains(type) else { return }
    let model = Settings.model, provider = Settings.provider(model)
    let custom = provider == "custom" && Settings.valid(Settings.endpoint)
    let endpoint = custom ? Settings.endpoint : ""
    let account = Settings.account(provider)
    guard Settings.needsKey(model) || custom else {
      configure(model: model, endpoint: endpoint, key: "")
      write(message)
      return
    }
    guard let process else { return }
    awaitingKey = [message]
    DispatchQueue.global(qos: .userInitiated).async { [weak self, loadKey] in
      let result = loadKey(account)
      DispatchQueue.main.async {
        guard let self, self.process === process else { return }
        let messages = self.awaitingKey
        self.awaitingKey = []
        switch result {
        case .value(let key): self.configure(model: model, endpoint: endpoint, key: key)
        case .missing where custom: self.configure(model: model, endpoint: endpoint, key: "")
        case .missing, .unavailable:
          let text = result == .missing ? "Add a model key in Settings." : "In Settings, choose Try it to unlock the key or paste it and choose Use for session."
          if messages.contains(where: { $0["type"] as? String == "check" }) {
            self.onMessage(["type": "checked", "ok": false, "text": text])
          }
          if messages.contains(where: { ["submit", "settled", "words"].contains($0["type"] as? String ?? "") }) {
            self.onMessage(["type": "state", "state": "finished", "outcome": "error", "text": text])
          }
          return
        }
        messages.forEach(self.write)
      }
    }
  }

  private func configure(model: String, endpoint: String, key: String) {
    configured = true
    write(["type": "setup", "model": model, "baseUrl": endpoint, "key": key, "effort": Settings.effort, "terminal": Settings.terminal,
           "helper": Self.folder + "/bin/livedesk", "pid": Int(getpid()), "color": Self.color])
  }

  private func write(_ message: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
    try? input?.write(contentsOf: data + Data([10]))
  }

  private func start() -> Bool {
    let folder = Engine.folder
    guard let node = Engine.node else { onMessage(["type": "state", "state": "finished", "outcome": "error", "text": "Node is missing. Install it from nodejs.org, then run ./build.sh again."]); return false }
    let process = Process(), toEngine = Pipe(), fromEngine = Pipe()
    process.executableURL = URL(fileURLWithPath: node)
    process.arguments = ["--max-semi-space-size=2", folder + "/src/bar.js"]
    process.standardInput = toEngine
    process.standardOutput = fromEngine
    fromEngine.fileHandleForReading.readabilityHandler = { [weak self] handle in
      let data = handle.availableData
      if data.isEmpty { handle.readabilityHandler = nil; return }
      DispatchQueue.main.async { if self?.process === process { self?.read(data) } }
    }
    process.terminationHandler = { [weak self] ended in DispatchQueue.main.async { self?.gone(ended) } }
    do { try process.run() } catch { return false }
    self.process = process
    input = toEngine.fileHandleForWriting
    pending = Data()
    configured = false
    awaitingKey = []
    return true
  }

  private func read(_ data: Data) {
    pending.append(data)
    while let end = pending.firstIndex(of: 10) {
      let line = pending[pending.startIndex..<end]
      if let message = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] { onMessage(message) }
      pending.removeSubrange(pending.startIndex...end)
    }
  }

  private func gone(_ ended: Process) {
    guard ended === process else { return }
    process = nil
    input = nil
    awaitingKey = []
    if !busy { onMessage(["type": "gone"]); if ended.terminationStatus != 0 { onMessage(["type": "state", "state": "finished", "outcome": "error", "text": "Glide's engine stopped by itself. Try again."]) } }
    if busy { busy = false; onMessage(["type": "state", "state": "finished", "outcome": "error", "text": "The engine stopped by itself. Try again."]) }
  }

  // Nothing to do for a minute: give the memory back.
  private func rest() {
    idle?.invalidate()
    guard process != nil, !busy else { return }
    idle = Timer.scheduledTimer(withTimeInterval: 300, repeats: false) { [weak self] _ in self?.stop() }
  }

  func stop() {
    idle?.invalidate()
    try? input?.close()
    input = nil
    awaitingKey = []
    process = nil
  }
}
