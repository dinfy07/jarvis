// do_task executor: a text Gemini model performs the task in Mac apps through the Accessibility engine (look/ui).
// The voice model only starts the task with one call and gets a short result.
import AppKit
import Foundation

final class Executor {
  var model: String { AppInfo.executorModel }
  let engine: UIEngine
  let chats: ChatOpener
  var cancelled = false
  init(engine: UIEngine, chats: ChatOpener) { self.engine = engine; self.chats = chats }

  private let system = """
  You perform tasks on the user's Mac with tools, quickly and precisely.
  - look(app, query?, text?): what is in the app window now: "role: name" items and the focused field. text=true also returns texts (to read).
  - ui(app, steps): a batch of steps in one call: {"menu":"File > New Note"}, {"click":"button or row name"},
    {"focus":"field name or hint"}, {"type":"insert text into the focused field"}, {"replace":"replace the whole field text"},
    {"key":"Return" | "Down" | "Escape" | "Tab" | "cmd+n"}, {"wait":500}. Returns the window description afterwards.
  - open_app(name), open_url(url).
  - open_chat(app, name): open a WhatsApp or Telegram chat (faster than searching). Then look(app, text=true) to read it.
  Use as few calls as possible; batch steps. Take element names from the window description; never invent them.
  App menus and shortcuts are often faster than clicks.
  Say "done" only if the window description shows the result; otherwise check with look or say what blocks you.
  Never send messages or emails, delete, buy or change security settings. If the task needs sending, prepare the text and stop: the user sends.
  When finished, answer with one short sentence in the language of the task: what was done or what blocks you (no tool call).
  """

  private func decls() -> [[String: Any]] {
    let s: (String) -> [String: Any] = { ["type": "string", "description": $0] }
    let step: [String: Any] = ["type": "object", "properties": [
      "menu": s("Путь меню через >"), "click": s("Имя элемента"), "focus": s("Имя или подсказка поля"),
      "type": s("Текст для вставки"), "replace": s("Текст вместо содержимого поля"), "key": s("Клавиша"),
      "wait": ["type": "integer", "description": "мс"]]]
    return [
      ["name": "look", "description": "Описание окна приложения", "parameters": ["type": "object", "properties": [
        "app": s("Приложение"), "query": s("Фильтр по имени"), "text": ["type": "boolean"]], "required": ["app"]]],
      ["name": "ui", "description": "Выполнить пачку шагов в приложении", "parameters": ["type": "object", "properties": [
        "app": s("Приложение"), "steps": ["type": "array", "items": step]], "required": ["app", "steps"]]],
      ["name": "open_app", "description": "Открыть приложение", "parameters": ["type": "object", "properties": ["name": s("Название")], "required": ["name"]]],
      ["name": "open_chat", "description": "Открыть чат WhatsApp/Telegram", "parameters": ["type": "object", "properties": [
        "app": ["type": "string", "enum": ["WhatsApp", "Telegram"]], "name": s("Имя чата")], "required": ["app", "name"]]],
      ["name": "open_url", "description": "Открыть ссылку в браузере", "parameters": ["type": "object", "properties": ["url": s("Адрес")], "required": ["url"]]],
    ]
  }

  // Синхронно, вне главного потока. Возвращает итог для голосовой модели.
  func run(goal: String, key: String, progress: @escaping (String) -> Void) -> [String: Any] {
    cancelled = false
    let t0 = Date()
    let front = NSWorkspace.shared.frontmostApplication?.localizedName.map(AX.clean) ?? "?"
    // Сразу показываем окно нужного приложения (или того, что впереди): исполнителю не нужен лишний ход на look.
    let g = normName(goal)
    let named = NSWorkspace.shared.runningApplications.first {
      let n = normName($0.localizedName ?? "")
      return $0.activationPolicy == .regular && n.count > 2 && g.contains(n)
    }
    var pre = ""
    if let app = named ?? NSWorkspace.shared.frontmostApplication, let name = app.localizedName {
      let ax = AXUIElementCreateApplication(app.processIdentifier)
      if let w = AX.window(ax) { pre = "\nОкно «\(AX.clean(name))» сейчас:\n" + engine.describe(ax, w, limit: 2500) }
    }
    var contents: [[String: Any]] = [["role": "user", "parts": [["text": "Задача: \(goal)\nСейчас впереди приложение: \(front)\(pre)"]]]]
    var actions: [String] = []
    for turn in 0..<14 {
      if cancelled { return ["result": "отменено", "actions": actions] }
      if Date().timeIntervalSince(t0) > 90 { return ["error": "не успел за 90 секунд", "actions": actions] }
      let body: [String: Any] = [
        "systemInstruction": ["parts": [["text": system]]],
        "contents": contents,
        "tools": [["functionDeclarations": decls()]],
        "generationConfig": ["thinkingConfig": ["thinkingLevel": UserDefaults.standard.string(forKey: "executorThinking") ?? (model.contains("lite") ? "minimal" : "low")]],
      ]
      let tc = Date()
      let respOpt = post(body, key: key)
      Log.write("do_task: ход \(turn + 1) модели \(Int(Date().timeIntervalSince(tc) * 1000)) мс")
      guard let resp = respOpt else { return ["error": "исполнитель не ответил", "actions": actions] }
      if let err = resp["error"] as? [String: Any] { return ["error": "исполнитель: \(err["message"] ?? err)", "actions": actions] }
      guard let cand = (resp["candidates"] as? [[String: Any]])?.first, let content = cand["content"] as? [String: Any],
            let parts = content["parts"] as? [[String: Any]] else {
        return ["error": "пустой ответ исполнителя", "actions": actions]
      }
      contents.append(content)   // как есть, с подписями мыслей
      let calls = parts.compactMap { $0["functionCall"] as? [String: Any] }
      if calls.isEmpty {
        let text = parts.compactMap { $0["text"] as? String }.joined().trimmingCharacters(in: .whitespacesAndNewlines)
        Log.write("do_task: готово за \(turn) ходов, \(String(format: "%.1f", Date().timeIntervalSince(t0))) с: \(text)")
        return ["result": text.isEmpty ? "готово" : text, "actions": actions]
      }
      var replies: [[String: Any]] = []
      for c in calls {
        let name = c["name"] as? String ?? "", args = c["args"] as? [String: Any] ?? [:]
        let r = exec(name, args, progress: progress)
        actions.append("\(name) \(String(describing: args["app"] ?? args["name"] ?? args["url"] ?? ""))")
        Log.write("do_task: \(name) \(compact(args)) → \(compact(r).prefix(240))")
        var fr: [String: Any] = ["name": name, "response": r]
        if let id = c["id"] { fr["id"] = id }
        replies.append(["functionResponse": fr])
      }
      contents.append(["role": "user", "parts": replies])
    }
    return ["error": "слишком много шагов", "actions": actions]
  }

  private func exec(_ name: String, _ a: [String: Any], progress: (String) -> Void) -> [String: Any] {
    switch name {
    case "look":
      progress("Смотрю \(a["app"] as? String ?? "")")
      return engine.look(app: a["app"] as? String ?? "", query: a["query"] as? String, text: a["text"] as? Bool ?? false)
    case "ui":
      progress("Делаю в \(a["app"] as? String ?? "")")
      return engine.run(app: a["app"] as? String ?? "", steps: a["steps"] as? [[String: Any]] ?? [])
    case "open_app":
      progress("Открываю \(a["name"] as? String ?? "")")
      let r = openApp(a["name"] as? String ?? "")
      usleep(400_000)
      return r
    case "open_chat":
      progress("Открываю чат \(a["name"] as? String ?? "")")
      return chats.open(app: a["app"] as? String ?? "WhatsApp", name: a["name"] as? String ?? "")
    case "open_url":
      guard let s = a["url"] as? String, let u = URL(string: s), ["http", "https"].contains(u.scheme ?? "") else { return ["error": "нужна ссылка http(s)"] }
      NSWorkspace.shared.open(u)
      return ["result": "открыто"]
    default:
      return ["error": "нет инструмента \(name)"]
    }
  }

  private func post(_ body: [String: Any], key: String) -> [String: Any]? {
    var req = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(model):generateContent")!)
    req.httpMethod = "POST"
    req.timeoutInterval = 40
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    req.httpBody = try? JSONSerialization.data(withJSONObject: body)
    let sem = DispatchSemaphore(value: 0)
    var out: [String: Any]?
    URLSession.shared.dataTask(with: req) { d, _, _ in
      if let d = d { out = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] }
      sem.signal()
    }.resume()
    _ = sem.wait(timeout: .now() + 45)
    return out
  }
}

func compact(_ d: [String: Any]) -> String {
  (try? JSONSerialization.data(withJSONObject: d)).flatMap { String(data: $0, encoding: .utf8) } ?? "\(d)"
}
