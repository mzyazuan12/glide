import Foundation
import LocalAuthentication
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

  private static func item(_ account: String) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Glide", kSecAttrAccount: account]
  }

  // The login keychain still uses the file-based macOS API. A noninteractive
  // LAContext on its own doesn't cover that backend. Restore the previous
  // interaction setting even when lookup/update fails.
  private static let interaction = NSLock()
  static func silent<T>(_ unavailable: T, _ body: () -> T) -> T {
    interaction.lock()
    defer { interaction.unlock() }
    var previous: DarwinBoolean = false
    guard SecKeychainGetUserInteractionAllowed(&previous) == errSecSuccess,
          SecKeychainSetUserInteractionAllowed(false) == errSecSuccess else { return unavailable }
    defer { SecKeychainSetUserInteractionAllowed(previous.boolValue) }
    return body()
  }

  private static func lookup(_ account: String, prompting: Bool) -> Result {
    var query = item(account)
    if !prompting {
      let context = LAContext()
      context.interactionNotAllowed = true
      query[kSecUseAuthenticationContext] = context
    }
    query[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return .missing }
    guard status == errSecSuccess, let data = found as? Data else { return .unavailable }
    return .value(String(decoding: data, as: UTF8.self))
  }

  static let login = Credentials(inspect: { account in
    silent(false) {
      var query = item(account)
      let context = LAContext()
      context.interactionNotAllowed = true
      query[kSecUseAuthenticationContext] = context
      query[kSecReturnAttributes] = true
      var metadata: CFTypeRef?
      let status = SecItemCopyMatching(query as CFDictionary, &metadata)
      return status == errSecSuccess || status == errSecInteractionNotAllowed || status == errSecAuthFailed
    }
  }, read: { account in
    silent(Result.unavailable) { lookup(account, prompting: false) }
  }, write: { account, key in
    silent(false) {
      let data = Data(key.utf8)
      var query = item(account)
      let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
      guard status == errSecItemNotFound else { return status == errSecSuccess }
      query[kSecValueData] = data
      query[kSecAttrLabel] = "Glide (\(account))"
      return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
    }
  }, unlock: { account in
    interaction.lock()
    defer { interaction.unlock() }
    return lookup(account, prompting: true)
  })
}
