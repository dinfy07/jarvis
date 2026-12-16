// Быстрый движок действий: управление любым приложением Mac напрямую через Accessibility.
// look — короткое описание окна; ui — пачка шагов (меню, нажать, поле, вставить, клавиша) за один вызов.
import AppKit
import ApplicationServices

private let pressRoles: Set<String> = ["AXButton", "AXCell", "AXRow", "AXMenuItem", "AXMenuButton", "AXLink", "AXCheckBox",
                                       "AXRadioButton", "AXPopUpButton", "AXTab", "AXDisclosureTriangle", "AXImage", "AXStaticText",
                                       "AXGroup"]
private let fieldRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]
private let shortRole: [String: String] = [
  "AXButton": "button", "AXCell": "cell", "AXRow": "row", "AXMenuItem": "menuitem", "AXMenuButton": "menubutton",
  "AXLink": "link", "AXCheckBox": "checkbox", "AXRadioButton": "radio", "AXPopUpButton": "popup", "AXTab": "tab",
  "AXTextField": "field", "AXTextArea": "textarea", "AXSearchField": "search", "AXComboBox": "combo",
  "AXStaticText": "text", "AXDisclosureTriangle": "disclosure", "AXImage": "image", "AXGroup": "group",
]
let messengerApps = ["whatsapp", "telegram", "messages", "сообщения", "viber", "slack", "discord", "instagram", "mail", "почта"]

func normName(_ s: String) -> String {
  AX.clean(s).lowercased().replacingOccurrences(of: "ё", with: "е").filter { $0.isLetter || $0.isNumber || $0 == " " }
    .trimmingCharacters(in: .whitespaces)
}

// Похожесть 0…1 (Левенштейн), запрос сравнивается с началом имени.
func nameSimilarity(_ a: String, _ b: String) -> Double {
  let x = Array(normName(a)), y = Array(normName(b).prefix(max(normName(a).count + 2, 1)))
  if x.isEmpty || y.isEmpty { return 0 }
  var prev = Array(0...y.count), cur = prev
  for i in 1...x.count {
    cur[0] = i
    for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
    prev = cur
  }
  return 1 - Double(prev[y.count]) / Double(max(x.count, y.count))
}

struct Found { let el: AXUIElement; let role: String; let name: String; let score: Double }

final class UIEngine {
  // Приложение по названию: запущенное или открыть; вывести вперёд.
  func activate(_ appName: String) -> NSRunningApplication? {
    let resolved = resolveApp(appName)
    let alt = resolved.map { normName(FileManager.default.displayName(atPath: $0).replacingOccurrences(of: ".app", with: "")) } ?? ""
    let altBundle = resolved.flatMap { Bundle(path: $0)?.bundleIdentifier }
    let want = normName(appName)
    func find() -> NSRunningApplication? {
      if let b = altBundle, let a = NSRunningApplication.runningApplications(withBundleIdentifier: b).first { return a }
      if !alt.isEmpty, let a = NSWorkspace.shared.runningApplications.first(where: { normName($0.localizedName ?? "") == alt }) { return a }
      return NSWorkspace.shared.runningApplications.first {
        $0.activationPolicy == .regular && (normName($0.localizedName ?? "") == want || ($0.bundleIdentifier ?? "").lowercased().contains(want.replacingOccurrences(of: " ", with: "")))
      } ?? NSWorkspace.shared.runningApplications.first {
        $0.activationPolicy == .regular && normName($0.localizedName ?? "").contains(want)
      }
    }
    var app = find()
    if app == nil {
      _ = runProcess("/usr/bin/open", ["-a", resolveApp(appName) ?? appName], timeout: 10)
      for _ in 0..<40 { usleep(150_000); app = find(); if app != nil { break } }
    }
    guard let a = app else { return nil }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != a.processIdentifier {
      a.activate()
      for _ in 0..<30 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == a.processIdentifier { break }
        usleep(40_000)
      }
      usleep(120_000)
    }
    return a
  }

  func window(_ app: NSRunningApplication) -> (AXUIElement, AXUIElement)? {
    let ax = AXUIElementCreateApplication(app.processIdentifier)
    for _ in 0..<20 {   // окно может появиться не сразу после запуска
      if let w = AX.window(ax) { return (ax, w) }
      usleep(150_000)
    }
    return nil
  }

  // Короткое описание окна: интерактивные элементы, поле в фокусе; text=true — ещё и тексты.
  func describe(_ ax: AXUIElement, _ win: AXUIElement, query: String? = nil, text: Bool = false, limit: Int = 3500) -> String {
    let focused = AX.attr(ax, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
    var lines: [String] = [], seen = Set<String>(), size = 0
    var texts: [String] = [], textSize = 0
    let q = query.map(normName) ?? ""
    let title = AX.str(win, kAXTitleAttribute).map(AX.clean) ?? ""
    lines.append("окно: \(title)")
    AX.walk(win, maxNodes: 8000) { e, r in
      guard let short = shortRole[r] else { return true }
      if r == "AXGroup" || r == "AXImage" { return true }
      if r == "AXStaticText" {
        let v = (AX.attr(e, kAXValueAttribute) as? String).map(AX.clean) ?? ""
        let d = AX.name(e)
        let n = v.isEmpty ? d : (d.isEmpty || d == v ? v : "\(d): \(v)")
        if text {
          if !n.isEmpty, size < limit, !seen.contains(n) { seen.insert(n); size += n.count + 7; lines.append("text: \(n.prefix(300))") }
          return true
        }
        if !n.isEmpty && n.count < 200 && textSize < 1200 && !texts.contains(n) { texts.append(n); textSize += n.count + 3 }
        return true
      }
      var n = AX.name(e)
      if fieldRoles.contains(r) {
        let ph = AX.str(e, kAXPlaceholderValueAttribute).map(AX.clean) ?? ""
        let v = (AX.attr(e, kAXValueAttribute) as? String).map(AX.clean) ?? ""
        n = [n, ph.isEmpty ? "" : "подсказка «\(ph)»", v.isEmpty ? "" : "текст «\(v.prefix(80))»"].filter { !$0.isEmpty }.joined(separator: ", ")
        if n.isEmpty { n = "(без подписи)" }
      }
      if n.isEmpty { return true }
      if !q.isEmpty && !normName(n).contains(q) { return true }
      var line = "\(short): \(n.prefix(90))"
      if let f = focused, CFEqual(f, e) { line += " [фокус]" }
      if seen.contains(line) { return true }
      seen.insert(line)
      size += line.count + 1
      if size > limit { lines.append("…(ещё элементы; уточни query)"); return false }
      lines.append(line)
      return true
    }
    if !texts.isEmpty && query == nil { lines.append("тексты: " + texts.map { String($0.prefix(120)) }.joined(separator: " | ")) }
    if let f = focused, !lines.contains(where: { $0.hasSuffix("[фокус]") }) {
      lines.append("в фокусе: \(shortRole[AX.role(f)] ?? AX.role(f)) \(AX.name(f).prefix(60))")
    }
    return lines.joined(separator: "\n")
  }

  // Лучший элемент по имени среди нужных ролей.
  func find(_ win: AXUIElement, _ name: String, roles: Set<String>, ax: AXUIElement? = nil) -> Found? {
    let q = normName(name)
    if q.isEmpty { return nil }
    var best: Found?
    AX.walk(win, maxNodes: 8000) { e, r in
      guard roles.contains(r) else { return true }
      var n = AX.name(e)
      if fieldRoles.contains(r) {
        n = [n, AX.str(e, kAXPlaceholderValueAttribute) ?? ""].joined(separator: " ")
      }
      let nn = normName(n)
      if nn.isEmpty { return true }
      var s = 0.0
      if nn == q { s = 4 }
      else if nn.hasPrefix(q) { s = 3 }
      else if nn.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { s = 2.5 }
      else if nn.contains(q) { s = 2 }
      else { let sim = nameSimilarity(q, nn); if sim >= 0.7 { s = sim } }
      if r == "AXStaticText" || r == "AXGroup" || r == "AXImage" { s -= 0.5 }   // лучше настоящая кнопка
      if s > (best?.score ?? 0.6) { best = Found(el: e, role: r, name: AX.clean(n), score: s) }
      return s < 4 || r == "AXStaticText"
    }
    return best
  }

  func click(_ f: Found) -> Bool {
    if AX.press(f.el) { return true }
    return mouseClick(f.el)
  }

  func mouseClick(_ e: AXUIElement) -> Bool {
    var pos = CGPoint.zero, size = CGSize.zero
    guard let p = AX.attr(e, kAXPositionAttribute), let s = AX.attr(e, kAXSizeAttribute) else { return false }
    AXValueGetValue(p as! AXValue, .cgPoint, &pos)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    let pt = CGPoint(x: pos.x + size.width / 2, y: pos.y + size.height / 2)
    let src = CGEventSource(stateID: .combinedSessionState)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseDown, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(30_000)
    CGEvent(mouseEventSource: src, mouseType: .leftMouseUp, mouseCursorPosition: pt, mouseButton: .left)?.post(tap: .cghidEventTap)
    return true
  }

  func focusField(_ win: AXUIElement, _ name: String) -> Found? {
    guard let f = find(win, name, roles: fieldRoles) else { return nil }
    if !AX.focus(f.el) { _ = mouseClick(f.el) }
    return f
  }

  // Пачка шагов. Отправку в мессенджерах шаги делать не могут: только send_message.
  func run(app appName: String, steps: [[String: Any]]) -> [String: Any] {
    let t0 = Date()
    guard let app = activate(appName) else { return ["error": "Приложение «\(appName)» не найдено"] }
    guard var (ax, win) = window(app) else { return ["error": "У «\(appName)» нет окна"] }
    let isMessenger = messengerApps.contains { normName(app.localizedName ?? appName).contains($0) }
    var log: [String] = []
    for (i, st) in steps.enumerated() {
      func fail(_ why: String) -> [String: Any] {
        log.append("\(i + 1). ✗ \(why)")
        return ["done": log, "error": "шаг \(i + 1): \(why)", "screen": describe(ax, win), "ms": Int(Date().timeIntervalSince(t0) * 1000)]
      }
      if let m = st["menu"] as? String {
        let path = m.components(separatedBy: ">").map { $0.trimmingCharacters(in: .whitespaces) }
        guard AX.menu(ax, path) else { return fail("нет пункта меню «\(m)»") }
        log.append("\(i + 1). меню \(m)")
        usleep(250_000)
      } else if let n = st["click"] as? String {
        if isMessenger && ["отправ", "send"].contains(where: { normName(n).contains($0) }) { return fail("отправлять можно только через send_message") }
        guard let f = find(win, n, roles: pressRoles.union(fieldRoles)) else { return fail("не нашёл «\(n)»") }
        guard click(f) else { return fail("не нажимается «\(f.name)»") }
        log.append("\(i + 1). нажал «\(f.name.prefix(50))»")
        usleep(200_000)
      } else if let n = st["focus"] as? String {
        guard let f = focusField(win, n) else { return fail("нет поля «\(n)»") }
        log.append("\(i + 1). поле «\(f.name.prefix(40))»")
        usleep(120_000)
      } else if let t = st["replace"] as? String {
        pasteReplacing(t)
        log.append("\(i + 1). заменил текст")
        usleep(150_000)
      } else if let t = st["type"] as? String {
        pasteInsert(t)
        log.append("\(i + 1). вставил текст")
        usleep(150_000)
      } else if let k = st["key"] as? String {
        let (code, flags) = parseKey(k)
        guard let c = code else { return fail("неизвестная клавиша «\(k)»") }
        if isMessenger && (c == 36 || c == 76) && flags.isEmpty { return fail("Enter в мессенджере — только через send_message") }
        DispatchQueue.main.sync { postKey(c, flags: flags) }
        log.append("\(i + 1). клавиша \(k)")
        usleep(150_000)
      } else if let ms = (st["wait"] as? Int) ?? (st["wait"] as? Double).map({ Int($0) }) {
        usleep(UInt32(min(5000, max(0, ms))) * 1000)
        log.append("\(i + 1). ждал \(ms) мс")
      } else {
        return fail("непонятный шаг \(st)")
      }
      if let w = AX.window(ax) { win = w }   // окно могло смениться
    }
    _ = ax
    return ["done": log, "screen": describe(ax, win), "ms": Int(Date().timeIntervalSince(t0) * 1000)]
  }

  func look(app appName: String, query: String?, text: Bool) -> [String: Any] {
    guard let app = activate(appName) else { return ["error": "Приложение «\(appName)» не найдено"] }
    guard let (ax, win) = window(app) else { return ["error": "У «\(appName)» нет окна"] }
    return ["screen": describe(ax, win, query: query, text: text, limit: text ? 5000 : 3500)]
  }
}

// Клавиша из строки: Return, Down, Escape, Tab, Space, Backspace, cmd+f, shift+Tab …
func parseKey(_ s: String) -> (CGKeyCode?, CGEventFlags) {
  var flags: CGEventFlags = []
  var parts = s.lowercased().split(separator: "+").map(String.init)
  let key = parts.popLast() ?? ""
  for p in parts {
    switch p {
    case "cmd", "command", "⌘": flags.insert(.maskCommand)
    case "ctrl", "control": flags.insert(.maskControl)
    case "alt", "opt", "option": flags.insert(.maskAlternate)
    case "shift": flags.insert(.maskShift)
    default: break
    }
  }
  let named: [String: CGKeyCode] = [
    "return": 36, "enter": 36, "tab": 48, "space": 49, "backspace": 51, "delete": 51, "escape": 53, "esc": 53,
    "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
    "forwarddelete": 117,
  ]
  if let c = named[key] { return (c, flags) }
  let letters: [Character: CGKeyCode] = [
    "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14,
    "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27,
    "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41,
    "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47, "`": 50,
  ]
  if key.count == 1, let c = letters[key.first!] { return (c, flags) }
  return (nil, flags)
}

// Вставить текст в текущее поле (без замены); буфер обмена потом восстанавливается.
func pasteInsert(_ text: String) {
  DispatchQueue.main.sync {
    let pb = NSPasteboard.general
    let old = pb.string(forType: .string)
    pb.clearContents()
    pb.setString(text, forType: .string)
    postKey(9, flags: .maskCommand)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
      if pb.string(forType: .string) == text { pb.clearContents(); if let o = old { pb.setString(o, forType: .string) } }
    }
  }
}
