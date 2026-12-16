// Jarvis: names, models, Keychain and UI language (Kazakh, Russian, English).
import Foundation
import Security

enum AppInfo {
  static let name = "Jarvis"
  static let bundleId = "io.github.dinfy07.jarvis"
  static let keychainService = "jarvis.gemini-api-key"
  static let keychainAccount = "gemini"
  static let supportDir = "Library/Application Support/Jarvis"
  static let logFile = "Library/Logs/Jarvis/jarvis.log"
  static let keyPage = URL(string: "https://aistudio.google.com/apikey")!
  static let repo = URL(string: "https://github.com/dinfy07/jarvis")!

  // Cheapest models that do the job (shared/config.json). Override: defaults write io.github.dinfy07.jarvis model|executorModel NAME
  private static let shared = (try? JSONSerialization.jsonObject(with: Data(sharedConfigJSON.utf8))) as? [String: Any] ?? [:]
  static let liveModel = shared["liveModel"] as? String ?? "gemini-4-live"
  static let cheapExecutor = shared["cheapExecutor"] as? String ?? "gemini-3.5-flash-lite"
  static let smartExecutor = shared["smartExecutor"] as? String ?? "gemini-3.8-flash"
  static var executorModel: String {
    if let m = UserDefaults.standard.string(forKey: "executorModel"), !m.isEmpty { return m }
    return UserDefaults.standard.bool(forKey: "smartExecutor") ? smartExecutor : cheapExecutor
  }
}

// UI language: setting "lang" (kk/ru/en), otherwise the first matching system language.
enum Lang: String, CaseIterable {
  case kk, ru, en
  static var current: Lang {
    if let s = UserDefaults.standard.string(forKey: "lang"), let l = Lang(rawValue: s) { return l }
    for p in Locale.preferredLanguages {
      if p.hasPrefix("kk") { return .kk }
      if p.hasPrefix("ru") { return .ru }
      if p.hasPrefix("en") { return .en }
    }
    return .en
  }
  var title: String { ["kk": "Қазақша", "ru": "Русский", "en": "English"][rawValue]! }
}

func L(_ ru: String, _ kk: String, _ en: String) -> String {
  switch Lang.current { case .ru: return ru; case .kk: return kk; case .en: return en }
}

// The Gemini key lives only in the login Keychain of this Mac.
enum KeyStore {
  // Checks only (--key-stdin): a key passed on stdin for this run, never stored or shown.
  static var stdinKey: String?
  private static var base: [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: AppInfo.keychainService,
     kSecAttrAccount as String: AppInfo.keychainAccount]
  }

  static func read() -> String? {
    if let k = stdinKey { return k }
    var q = base
    q[kSecReturnData as String] = true
    q[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data,
          let s = String(data: d, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
    return s
  }

  @discardableResult
  static func save(_ key: String) -> Bool {
    let data = Data(key.utf8)
    let upd = SecItemUpdate(base as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if upd == errSecSuccess { return true }
    var add = base
    add[kSecValueData as String] = data
    add[kSecAttrLabel as String] = "Jarvis — Gemini API key"
    return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
  }

  @discardableResult
  static func delete() -> Bool {
    let s = SecItemDelete(base as CFDictionary)
    return s == errSecSuccess || s == errSecItemNotFound
  }
}
