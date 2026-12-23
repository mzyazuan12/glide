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
  private var results: [String: Result] = [:]
  private let lock = NSLock()
  private var saved: [String: Bool] = [:]

  init(inspect: @escaping (String) -> Bool, read: @escaping (String) -> Result, write: @escaping (String, String) -> Bool) {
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

  // Only an explicit Try it can request access again after a cancellation.
  func retry(_ account: String) {
    queue.async {
      if self.results[account] == .unavailable || self.results[account] == .missing {
        self.results.removeValue(forKey: account)
      }
    }
  }

  func save(_ key: String, for account: String) -> Bool {
    queue.sync {
      guard !account.isEmpty, !key.isEmpty, write(account, key) else { return false }
      results[account] = .value(key)
      lock.lock()
      saved[account] = true
      lock.unlock()
      return true
    }
  }

  private static func item(_ account: String) -> [CFString: Any] {
    [kSecClass: kSecClassGenericPassword, kSecAttrService: "Glide", kSecAttrAccount: account]
  }

  static let login = Credentials(inspect: { account in
    var query = item(account)
    let context = LAContext()
    context.interactionNotAllowed = true
    query[kSecUseAuthenticationContext] = context
    query[kSecReturnAttributes] = true
    var metadata: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &metadata)
    return status == errSecSuccess || status == errSecInteractionNotAllowed || status == errSecAuthFailed
  }, read: { account in
    var query = item(account)
    query[kSecReturnData] = true
    var found: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &found)
    if status == errSecItemNotFound { return .missing }
    guard status == errSecSuccess, let data = found as? Data else { return .unavailable }
    return .value(String(decoding: data, as: UTF8.self))
  }, write: { account, key in
    let data = Data(key.utf8)
    var query = item(account)
    let status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
    guard status == errSecItemNotFound else { return status == errSecSuccess }
    query[kSecValueData] = data
    query[kSecAttrLabel] = "Glide (\(account))"
    return SecItemAdd(query as CFDictionary, nil) == errSecSuccess
  })
}
