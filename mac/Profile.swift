// Profile, memory and chat names. Stored in ~/Library/Application Support/Jarvis/ and sent to Gemini
// in the system prompt each time Jarvis turns on. Never put passwords, keys or card numbers there.
import AppKit
import ApplicationServices
import Foundation

enum Store {
  static let dir: URL = {
    let d = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(AppInfo.supportDir)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
  }()
  static var profileURL: URL { dir.appendingPathComponent("profile.md") }
  static var memoryURL: URL { dir.appendingPathComponent("memory.md") }
  static var contactsURL: URL { dir.appendingPathComponent("contacts.json") }

  static func ensureProfile() {
    guard !FileManager.default.fileExists(atPath: profileURL.path) else { return }
    let seed = L("""
    # О вас — для Джарвиса
    Джарвис читает этот файл при каждом включении и передаёт в Gemini. Не пишите сюда пароли, ключи и номера карт.

    - Имя:
    - Языки: казахский, русский
    - Мессенджеры: WhatsApp и Telegram. Если мессенджер не назван — WhatsApp.
    """, """
    # Сіз туралы — Джарвис үшін
    Джарвис бұл файлды әр қосылған сайын оқып, Gemini-ге жібереді. Мұнда құпиясөз, кілт, карта нөмірін жазбаңыз.

    - Аты-жөні:
    - Тілдер: қазақша, орысша
    - Мессенджерлер: WhatsApp және Telegram. Мессенджер аталмаса — WhatsApp.
    """, """
    # About you, for Jarvis
    Jarvis reads this file every time it turns on and sends it to Gemini. Never put passwords, keys or card numbers here.

    - Name:
    - Languages:
    - Messengers: WhatsApp and Telegram. If no messenger is named, WhatsApp.
    """)
    try? seed.write(to: profileURL, atomically: true, encoding: .utf8)
  }

  static func read(_ u: URL) -> String { (try? String(contentsOf: u, encoding: .utf8)) ?? "" }

  static func remember(_ fact: String) -> Bool {
    let clean = fact.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
    guard !clean.isEmpty, clean.count < 300 else { return false }
    let line = "- \(ISO8601DateFormatter().string(from: Date()).prefix(10)): \(clean)\n"
    if let h = try? FileHandle(forWritingTo: memoryURL) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
    else { try? line.write(to: memoryURL, atomically: true, encoding: .utf8) }
    return true
  }
}

// Фонетический ключ для русского и казахского: казахские буквы → русские, латиница → кириллица, без гласных и повторов.
// «айгүл» и «айгуль» → «гл».
func phoneticKey(_ s: String) -> String {
  let kk: [Character: String] = ["қ": "к", "ғ": "г", "ө": "о", "ү": "у", "ұ": "у", "ә": "а", "і": "и", "һ": "х", "ң": "н", "ё": "е"]
  let lat: [Character: String] = ["a": "а", "b": "б", "c": "к", "d": "д", "e": "е", "f": "ф", "g": "г", "h": "х", "i": "и", "j": "ж",
                                  "k": "к", "l": "л", "m": "м", "n": "н", "o": "о", "p": "п", "q": "к", "r": "р", "s": "с", "t": "т",
                                  "u": "у", "v": "в", "w": "в", "x": "кс", "y": "й", "z": "з"]
  var t = ""
  for ch in s.lowercased() {
    if let r = kk[ch] { t += r } else if let r = lat[ch] { t += r } else if ch.isLetter { t.append(ch) } else if ch == " " { t += " " }
  }
  t = t.replacingOccurrences(of: "дж", with: "ж").replacingOccurrences(of: "sh", with: "ш")
  let vowels = Set("аеиоуыэюяйьъ")
  var out = "", last: Character = " "
  for ch in t where !vowels.contains(ch) {
    if ch == last { continue }
    out.append(ch); last = ch
  }
  return out.trimmingCharacters(in: .whitespaces)
}

// Кэш имён чатов: собирается из видимых списков WhatsApp и Telegram (без открытия чатов).
final class ContactCache {
  private(set) var names: [String: [String]] = [:]   // приложение → имена
  private let q = DispatchQueue(label: "jarvis.contacts")

  init() {
    if let d = try? Data(contentsOf: Store.contactsURL), let o = try? JSONSerialization.jsonObject(with: d) as? [String: [String]] { names = o }
  }

  func add(_ app: String, _ list: [String]) {
    q.sync {
      var cur = names[app] ?? []
      for n in list where !cur.contains(n) { cur.append(n) }
      names[app] = Array(cur.suffix(400))
      if let d = try? JSONSerialization.data(withJSONObject: names) { try? d.write(to: Store.contactsURL) }
    }
  }

  func all() -> [String] { q.sync { Array(Set(names.values.flatMap { $0 })).sorted() } }
  func list(_ app: String) -> [String] { q.sync { names[app] ?? [] } }

  // Обновить из окон приложений, если они запущены. Фоном, окна не трогаются.
  func refresh(opener: ChatOpener) {
    for (app, bundle) in [("WhatsApp", "net.whatsapp.WhatsApp"), ("Telegram", "ru.keepcoder.Telegram")] {
      guard let a = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else { continue }
      let ax = AXUIElementCreateApplication(a.processIdentifier)
      guard let w = AX.window(ax) else { continue }
      let n = opener.rowNames(w)
      if !n.isEmpty { add(app, n) }
    }
  }
}
