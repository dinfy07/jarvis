// Open a WhatsApp or Telegram chat directly through Accessibility:
// поиск → имя → выбор контакта (с подбором похожего имени и памятью выбора) → курсор в поле сообщения.
import AppKit
import ApplicationServices

enum AX {
  static func attr(_ e: AXUIElement, _ a: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil
  }
  static func str(_ e: AXUIElement, _ a: String) -> String? { attr(e, a) as? String }
  static func role(_ e: AXUIElement) -> String { str(e, kAXRoleAttribute) ?? "" }
  static func children(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
  static func name(_ e: AXUIElement) -> String {
    for a in [kAXTitleAttribute, kAXDescriptionAttribute] { if let s = str(e, a), !s.isEmpty { return clean(s) } }
    return ""
  }
  static func frame(_ e: AXUIElement) -> CGRect? {
    var pos = CGPoint.zero, size = CGSize.zero
    guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute) else { return nil }
    AXValueGetValue(p as! AXValue, .cgPoint, &pos)
    AXValueGetValue(s as! AXValue, .cgSize, &size)
    return CGRect(origin: pos, size: size)
  }
  static func clean(_ s: String) -> String {
    s.replacingOccurrences(of: "\u{200E}", with: "").replacingOccurrences(of: "\u{200F}", with: "")
      .trimmingCharacters(in: .whitespacesAndNewlines)
  }
  // Обход дерева; f возвращает false, чтобы остановиться.
  static func walk(_ root: AXUIElement, maxNodes: Int = 6000, _ f: (AXUIElement, String) -> Bool) {
    var stack = [(root, 0)], seen = 0
    while let (e, d) = stack.popLast() {
      seen += 1
      if seen > maxNodes { return }
      if !f(e, role(e)) { return }
      if d < 45 { for c in children(e).reversed() { stack.append((c, d + 1)) } }
    }
  }
  static func press(_ e: AXUIElement) -> Bool { AXUIElementPerformAction(e, kAXPressAction as CFString) == .success }
  static func focus(_ e: AXUIElement) -> Bool { AXUIElementSetAttributeValue(e, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success }
  static func window(_ app: AXUIElement) -> AXUIElement? {
    if let w = attr(app, kAXFocusedWindowAttribute) { return (w as! AXUIElement) }
    return (attr(app, kAXWindowsAttribute) as? [AXUIElement])?.first
  }
  // Пункт меню по пути, например ["Файл", "Поиск"].
  static func menu(_ app: AXUIElement, _ path: [String]) -> Bool {
    guard let bar = attr(app, kAXMenuBarAttribute) else { return false }
    var cur = bar as! AXUIElement
    for (i, title) in path.enumerated() {
      var items = children(cur)
      if i > 0, let m = items.first, role(m) == kAXMenuRole as String { items = children(m) }
      guard let hit = items.first(where: { name($0).lowercased() == title.lowercased() }) else { return false }
      if i == path.count - 1 { return press(hit) }
      cur = hit
    }
    return false
  }
}

final class ChatOpener {
  var cache: ContactCache?
  private var lastAmbiguous: (query: String, names: [String])?
  private var aliases: [String: String] = (UserDefaults.standard.dictionary(forKey: "chatAliases") as? [String: String]) ?? [:]
  private let chrome = ["вы", "изменить", "ещё", "новый чат", "закрыть окно поиска", "подробнее", "в архиве", "архив", "чаты",
                        "все", "непрочитанное", "избранное ", "группы", "фильтр"]

  private func skip(_ n: String) -> Bool {
    let l = n.lowercased()
    return n.isEmpty || n.count > 60 || chrome.contains(l) || l.hasPrefix("от ") || l.hasPrefix("фильтр") || l.hasPrefix("начать ")
      || l.hasPrefix("поиск") || l.hasPrefix("search")
  }

  func setAlias(_ spoken: String, _ chat: String) {
    aliases[normName(spoken)] = chat
    aliases["#" + phoneticKey(spoken)] = chat
    UserDefaults.standard.set(aliases, forKey: "chatAliases")
    Log.write("chat: запомнил «\(spoken)» → «\(chat)»")
  }

  // Вызывать вне главного потока.
  func open(app appName: String, name rawQuery: String) -> [String: Any] {
    let isWA = appName.lowercased().contains("whatsapp"), isTG = appName.lowercased().contains("telegram")
    guard isWA || isTG else { return ["error": "open_chat умеет WhatsApp и Telegram"] }
    let appKey = isWA ? "WhatsApp" : "Telegram"
    let bundle = isWA ? "net.whatsapp.WhatsApp" : "ru.keepcoder.Telegram"
    let raw = rawQuery.trimmingCharacters(in: .whitespaces)
    var query = raw
    var fromAlias = false
    // Владелец выбрал из предложенных — запоминаем: «айгуль» значит «Айгуль Работа».
    if let amb = lastAmbiguous, let chosen = amb.names.first(where: { normName($0) == normName(raw) }) {
      setAlias(amb.query, chosen)
      lastAmbiguous = nil
    }
    if let a = aliases[normName(raw)] ?? aliases["#" + phoneticKey(raw)] { query = a; fromAlias = true }

    guard let target = activate(bundle: bundle) else { return ["error": "\(appKey) не открылся"] }
    let ax = AXUIElementCreateApplication(target.processIdentifier)
    // Открыта карточка контакта или другое окно поверх — закрываем Escape.
    if let w = AX.window(ax), let f = AX.frame(w), f.width < 600 {
      DispatchQueue.main.sync { postKey(53) }; usleep(250_000)
    }
    guard let win = AX.window(ax) else { return ["error": "нет окна \(appKey)"] }
    // Нужный чат уже открыт — только ставим курсор в поле сообщения.
    if fromAlias || known(query: query, app: appKey, win: win), verifyOpened(ax, query), focusComposer(win) {
      Log.write("chat: «\(query)» уже открыт")
      lastChat = query
      return ["opened": query, "composerFocused": true, "next": "Чтобы написать текст, вызови insert_text. Не отправляй без команды «отправь»."]
    }
    let visible = rowNames(win)
    cache?.add(appKey, visible)
    let known = Array(Set(visible + (cache?.list(appKey) ?? [])))

    // Что искать в мессенджере: как сказано, или исправленное по известным именам (фонетика ru/kk).
    var term = query
    if !fromAlias && !known.contains(where: { normName($0).hasPrefix(normName(query)) }) {
      let k = phoneticKey(query)
      let byKey = known.filter { n in
        let words = n.split(separator: " ").map(String.init)
        return !k.isEmpty && (phoneticKey(n).hasPrefix(k) || words.contains { phoneticKey($0) == k })
      }
      let bySim = known.map { ($0, nameSimilarity(query, $0)) }.filter { $0.1 >= 0.6 }.sorted { $0.1 > $1.1 }.map { $0.0 }
      if let fix = byKey.first ?? bySim.first {
        let firstWord = fix.split(separator: " ").first.map(String.init) ?? fix
        term = byKey.count > 1 || bySim.count > 1 ? firstWord : fix
        Log.write("chat: «\(query)» → ищу «\(term)» (похожие: \(byKey.prefix(4)) \(bySim.prefix(2)))")
      }
    }

    var found = search(ax, win, term, isWA: isWA)
    if found.isEmpty && term != query { found = search(ax, win, query, isWA: isWA) }
    if found.isEmpty {   // мешало состояние окна (карточка, старый поиск) — сбросить и повторить один раз
      Log.write("chat: повтор поиска «\(term)»")
      cancelSearch(ax); usleep(200_000); cancelSearch(ax); usleep(300_000)
      found = search(ax, AX.window(ax) ?? win, term, isWA: isWA)
    }
    var names: [String] = []
    for f in found where !names.contains(f.1) { names.append(f.1) }
    if names.isEmpty {
      cancelSearch(ax)
      return ["error": "Чат «\(raw)» не найден. Спроси владельца, как записан контакт."]
    }
    Log.write("chat: найдено \(found.map { "\(AX.role($0.0)):\($0.1) \(AX.frame($0.0).map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "")" }.prefix(8)) окно \(AX.frame(AX.window(ax) ?? win) ?? .zero)")
    let exact = found.first { normName($0.1) == normName(query) }
    let pick = exact ?? (names.count == 1 ? found.first : nil)
    guard let (el, chatName) = pick else {
      lastAmbiguous = (raw, names)
      return ["ambiguous": Array(names.prefix(6)),
              "note": "Спроси владельца коротко, какой из этих чатов нужен, и вызови open_chat с точным именем из списка."]
    }
    guard AX.press(el) || UIEngine().mouseClick(el) else { return ["error": "не удалось открыть чат «\(chatName)»"] }
    var focused = false
    for _ in 0..<8 {   // ждём, пока откроется чат и появится поле сообщения
      usleep(120_000)
      if focusComposer(AX.window(ax) ?? win) { focused = true; break }
    }
    let ok = verifyOpened(ax, chatName)
    Log.write("chat: открыт «\(chatName)» в \(appKey), поле \(focused ? "в фокусе" : "не найдено"), заголовок \(ok ? "совпал" : "не проверен")")
    if !ok && !focused { return ["error": "Чат «\(chatName)» открыть не удалось"] }
    return ["opened": chatName, "composerFocused": focused,
            "next": "Чтобы написать текст, вызови insert_text. Не отправляй без команды «отправь»."]
  }

  var lastChat = ""
  private func known(query: String, app: String, win: AXUIElement) -> Bool {
    let q = normName(query)
    return (cache?.list(app) ?? []).contains { normName($0) == q }
  }

  private func activate(bundle: String) -> NSRunningApplication? {
    var app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    if app == nil {
      _ = runProcess("/usr/bin/open", ["-b", bundle], timeout: 10)
      for _ in 0..<40 { usleep(150_000); app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first; if app != nil { break } }
    }
    guard let a = app else { return nil }
    if NSWorkspace.shared.frontmostApplication?.processIdentifier != a.processIdentifier {
      a.activate()
      for _ in 0..<25 {
        if NSWorkspace.shared.frontmostApplication?.processIdentifier == a.processIdentifier { break }
        usleep(40_000)
      }
      usleep(120_000)
    }
    return a
  }

  // Имена в списке чатов: кнопки и ячейки, без служебных.
  func rowNames(_ win: AXUIElement) -> [String] {
    var out: [String] = []
    let wf = AX.frame(win)
    AX.walk(win) { e, r in
      if r == kAXButtonRole as String || r == "AXCell" || r == kAXRowRole as String {
        // только строки списка чатов: широкие, в левой колонке
        guard let f = AX.frame(e), f.width >= 150, f.height >= 30 else { return true }
        if let wf = wf, wf.width > 600, f.midX > wf.minX + wf.width * 0.45 { return true }
        let first = AX.name(e).components(separatedBy: ",").first ?? ""
        let n = first.components(separatedBy: "\n").first?.trimmingCharacters(in: .whitespaces) ?? ""
        if ["настроить папки", "архив", "в архиве"].contains(n.lowercased()) { return true }
        if !skip(n), !out.contains(n) { out.append(n) }
      }
      return true
    }
    return out
  }

  // Ввести запрос в поиск и вернуть элементы, чьё имя начинается с запроса.
  private func search(_ ax: AXUIElement, _ win: AXUIElement, _ query: String, isWA: Bool) -> [(AXUIElement, String)] {
    var field: AXUIElement?
    func focusedField() -> AXUIElement? {
      guard let f = AX.attr(ax, kAXFocusedUIElementAttribute).map({ $0 as! AXUIElement }) else { return nil }
      return ["AXTextField", "AXSearchField", "AXTextArea"].contains(AX.role(f)) ? f : nil
    }
    if isWA {
      if AX.menu(ax, ["Файл", "Поиск"]) || AX.menu(ax, ["File", "Search"]) { usleep(220_000); field = focusedField() }
      if field == nil { DispatchQueue.main.sync { postKey(3, flags: .maskCommand) }; usleep(250_000); field = focusedField() }   // Cmd+F
    }
    if field == nil {   // Telegram и запасной путь: поле поиска по подписи
      AX.walk(win) { e, r in
        guard r == kAXTextFieldRole as String || r == "AXSearchField" else { return true }
        let label = [AX.name(e), AX.str(e, kAXPlaceholderValueAttribute) ?? ""].joined(separator: " ").lowercased()
        if label.contains("поиск") || label.contains("search") || r == "AXSearchField" { field = e; return false }
        return true
      }
      if let f = field { if !AX.focus(f) { _ = UIEngine().mouseClick(f) }; usleep(180_000) }
    }
    if field == nil, isWA, let f = AX.attr(ax, kAXFocusedUIElementAttribute).map({ $0 as! AXUIElement }) {
      Log.write("chat: поиск WhatsApp — в фокусе \(AX.role(f)) «\(AX.name(f).prefix(40))»")
      field = f   // Catalyst может отдавать поле поиска с другой ролью: после «Поиск» фокус уже в нём
    }
    guard field != nil else { Log.write("chat: поле поиска не найдено"); return [] }
    pasteReplacing(query)
    let q = normName(query)
    var out: [(AXUIElement, String)] = []
    let wf = AX.frame(AX.window(ax) ?? win)
    func inList(_ e: AXUIElement) -> Bool {   // результаты — в левой колонке, не в шапке открытого чата
      guard let f = AX.frame(e) else { return true }
      if f.width < 150 || f.height < 30 { return false }   // строка списка широкая; аватар и кнопки шапки — маленькие
      guard let wf = wf, wf.width > 600 else { return true }
      return f.midX < wf.minX + wf.width * 0.45
    }
    for _ in 0..<12 {   // результаты появляются не сразу: до ~1,8 с
      usleep(150_000)
      out = []
      AX.walk(AX.window(ax) ?? win) { e, r in
        guard r == kAXButtonRole as String || r == "AXCell" || r == kAXRowRole as String else { return true }
        let n = AX.name(e).components(separatedBy: ",").first ?? ""
        if skip(n) { return true }
        let nn = normName(n)
        if (nn.hasPrefix(q) || nn.split(separator: " ").contains(where: { $0.hasPrefix(q) })) && inList(e) { out.append((e, n)) }
        return true
      }
      if !out.isEmpty { usleep(150_000); break }
    }
    return out
  }

  private func cancelSearch(_ ax: AXUIElement) { DispatchQueue.main.sync { postKey(53) } }   // Escape

  // Открыт ли нужный чат: в окне есть заголовок/кнопка с этим именем вне списка (звонок, профиль).
  private func verifyOpened(_ ax: AXUIElement, _ chat: String) -> Bool {
    guard let w = AX.window(ax) else { return false }
    let title = AX.clean(AX.str(w, kAXTitleAttribute) ?? "")
    if normName(title).contains(normName(chat)) && !normName(chat).isEmpty { return true }
    var hit = false
    AX.walk(w) { e, _ in
      let n = AX.name(e).lowercased()
      if n.hasSuffix("с контактом \(chat.lowercased())") { hit = true; return false }
      return true
    }
    return hit
  }

  func focusComposer(_ win: AXUIElement) -> Bool {
    var hit: AXUIElement?
    AX.walk(win) { e, r in
      guard r == kAXTextFieldRole as String || r == kAXTextAreaRole as String else { return true }
      let label = [AX.name(e), AX.str(e, kAXPlaceholderValueAttribute) ?? ""].joined(separator: " ").lowercased()
      if label.contains("текстовое поле") || label.contains("сообщение") || label.contains("message") || label.contains("написать") {
        hit = e; return false
      }
      return true
    }
    guard let f = hit else { return false }
    return AX.focus(f) || UIEngine().mouseClick(f)
  }
}

// Заменить содержимое текущего поля: Cmd+A, затем вставка через буфер; буфер потом восстанавливается.
func pasteReplacing(_ text: String) {
  DispatchQueue.main.sync {
    let pb = NSPasteboard.general
    let old = pb.string(forType: .string)
    pb.clearContents()
    pb.setString(text, forType: .string)
    postKey(0, flags: .maskCommand)   // Cmd+A
    postKey(9, flags: .maskCommand)   // Cmd+V
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
      if pb.string(forType: .string) == text { pb.clearContents(); if let o = old { pb.setString(o, forType: .string) } }
    }
  }
}
