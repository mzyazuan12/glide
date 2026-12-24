import Foundation
import Security

// Render-time queries never request password data. Actual reads are serialized
// and shared by the model, speech clients and subsequent Node processes.
final class Credentials {
  enum Result: Equatable { case value(String), missing, unavailable }
  private let queue = DispatchQueue(label: "dev.glide.credentials", qos: .userInitiated)
  private let inspect: (String) -> Bool
  private let read: (String) -> Result
  private let write: (String, String) -> Bool
  private let unlock: ((String) -> Result)?
  private var temporary = Set<String>()
  private var results: [String: Result] = [:]
  private let lock = NSLock()
  private var saved: [String: Bool] = [:]

  init(inspect: @escaping (String) -> Bool, read: @escaping (String) -> Result, write: @escaping (String, String) -> Bool,
       unlock: ((String) -> Result)? = nil) {
    self.unlock = unlock
    self.inspect = inspect
    self.read = read
    self.write = write
  }

  func contains(_ account: String) -> Bool {
    guard !account.isEmpty else { return false }
    lock.lock()
    defer { lock.unlock() }
    if let known = saved[account] { return known }
    let exists = inspect(account)
    saved[account] = exists
    return exists
  }

  // Never hold the metadata lock over an interactive Keychain call.
  func key(_ account: String) -> Result {
    queue.sync {
      if let result = results[account] { return result }
      let result = read(account)
      results[account] = result
      lock.lock()
      saved[account] = result != .missing
      lock.unlock()
      return result
    }
  }

  // Only a click on Try it can authorize one interactive lookup. Never
  // leave a flag that could turn some later background read into a prompt.
  func retry(_ account: String) {
    queue.async {
      if case .value = self.results[account] { return }
      let silent = self.read(account)
      let result = silent == .unavailable ? self.unlock?(account) ?? silent : silent
      self.results[account] = result
      self.lock.lock()
      self.saved[account] = result != .missing
      self.lock.unlock()
    }
  }

  func sessionOnly(_ account: String) -> Bool {
    lock.lock()
    defer { lock.unlock() }
    return temporary.contains(account)
  }

  func save(_ key: String, for account: String, sessionOnly: Bool = false) -> Bool {
    queue.sync {
      guard !account.isEmpty, !key.isEmpty, sessionOnly || write(account, key) else { return false }
      results[account] = .value(key)
      lock.lock()
      if sessionOnly { temporary.insert(account) } else { temporary.remove(account) }
      saved[account] = true
      lock.unlock()
      return true
    }
  }

  // Keys live in one file that only this account can read, next to Glide's
  // settings. The Mac's login keychain ties a password to one exact build of an
  // app without an Apple certificate, so it asked again after every update and
  // sometimes without end.
  struct Vault {
    let file: URL
    static var folder: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Glide") }

    func all() -> [String: String] {
      guard let data = try? Data(contentsOf: file) else { return [:] }
      return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }
    func set(_ account: String, _ key: String) -> Bool {
      let files = FileManager.default, folder = file.deletingLastPathComponent()
      var keys = all()
      keys[account] = key
      guard let data = try? JSONEncoder().encode(keys) else { return false }
      try? files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
      // Made private before anything is in it, then swapped in whole.
      let fresh = folder.appendingPathComponent(".keys-\(UUID().uuidString)")
      guard files.createFile(atPath: fresh.path, contents: nil, attributes: [.posixPermissions: 0o600]) else { return false }
      defer { try? files.removeItem(at: fresh) }
      do {
        try data.write(to: fresh)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fresh.path)
        if files.fileExists(atPath: file.path) { _ = try files.replaceItemAt(file, withItemAt: fresh) } else { try files.moveItem(at: fresh, to: file) }
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        return true
      } catch { return false }
    }
  }

  private static func item(_ account: String) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Glide", kSecAttrAccount: account]
  }

  // A key from an older Glide is asked for once, and moves to the file. "Deny"
  // is remembered too: then the key is pasted again, and nothing asks.
  private static func moved(_ account: String, to vault: Vault) -> Result {
    let mark = "keychain asked " + account
    guard !UserDefaults.standard.bool(forKey: mark) else { return .missing }
    var query = item(account)
    query[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    UserDefaults.standard.set(true, forKey: mark)
    guard status == errSecSuccess, let data = found as? Data else { return .missing }
    let key = String(decoding: data, as: UTF8.self)
    _ = vault.set(account, key)
    return .value(key)
  }
  private static func waits(_ account: String) -> Bool {
    guard !UserDefaults.standard.bool(forKey: "keychain asked " + account) else { return false }
    var query = item(account)
    query[kSecReturnAttributes] = true // no password is read, so nothing asks
    var found: CFTypeRef?
    return SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess
  }

  static let login: Credentials = {
    let vault = Vault(file: Vault.folder.appendingPathComponent("keys.json"))
    return Credentials(
      inspect: { vault.all()[$0] != nil || waits($0) },
      read: { account in vault.all()[account].map { .value($0) } ?? moved(account, to: vault) },
      write: { vault.set($0, $1) })
  }()
}
