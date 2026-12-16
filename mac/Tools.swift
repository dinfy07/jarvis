// Jarvis tools for Gemini Live: open apps and chats, insert text, send with a 3-second undo, hand other work to the executor.
import AppKit
import ApplicationServices
import Foundation

// Short English prompt: fewer tokens than Russian; Jarvis still speaks the user's language.
let basePrompt = """
You are Jarvis (Джарвис), a voice assistant on the user's Mac. The user speaks Kazakh, Russian or English; \
when you must speak, use the user's language.

Main rule: stay silent. Do not confirm, repeat, comment or greet; just call tools. Speak only when you cannot \
continue without the user: ask one short question ending with "?". If speech is not addressed to you \
(other people, noise, video), do nothing.

Tools:
- open_app: "open Telegram".
- open_chat(app, name): open a person's or group chat. Pass the name as heard even if unsure; the tool matches \
similar chat names. If it returns ambiguous, briefly ask which chat (name the options), then call it with the exact name. \
Afterwards the cursor is in the message field.
- insert_text: put text where the cursor is: dictation ("write ...", "type ...") and the message after open_chat. \
Proper capitals and punctuation, add nothing. If no app or person is named, just insert_text.
- Corrections ("no, change it to ..."): insert_text with replace=true and the full new text.
- open_url: websites and web search (https://www.google.com/search?q=...).
- "Write <name> that ..." = open_chat, then insert_text. Messenger not named: WhatsApp.
- send_message: only on "send" and only if you already inserted text into the open chat in this conversation. \
Don't ask twice. After "don't send", wait for "send".
- do_task(goal): everything else in apps or the browser (create a note, find a file, read a message, press a button). \
Describe it in one sentence; an executor does it; stay silent meanwhile. If it read something the user asked about, \
retell it briefly aloud.
- remember(fact): "remember that ...": a short fact about the user or their contacts.
- stop_listening: "stop", "turn off", "that's all, thanks".
Never invent recipients or text. One tool at a time, wait for its result.
"""

// Full prompt: rules + profile + memory + chat names (capped to keep tokens low).
func systemPrompt(contacts: [String]) -> String {
  Store.ensureProfile()
  var s = basePrompt
  let profile = Store.read(Store.profileURL).trimmingCharacters(in: .whitespacesAndNewlines)
  if !profile.isEmpty { s += "\n\nAbout the user:\n" + String(profile.prefix(2000)) }
  let memory = Store.read(Store.memoryURL).trimmingCharacters(in: .whitespacesAndNewlines)
  if !memory.isEmpty { s += "\n\nMemory (facts the user asked to remember):\n" + String(memory.suffix(2000)) }
  let names = contacts.filter { $0.count <= 40 }.prefix(150)
  if !names.isEmpty { s += "\n\nUser's chats (as named in messengers): " + names.joined(separator: "; ") }
  return s
}

func toolDeclarations() -> [[String: Any]] {
  func obj(_ props: [String: Any], _ req: [String]) -> [String: Any] {
    ["type": "object", "properties": props, "required": req]
  }
  let str: (String) -> [String: Any] = { ["type": "string", "description": $0] }
  return [
    ["name": "open_app", "behavior": "BLOCKING",
     "description": "Открыть приложение Mac или переключиться на него.",
     "parameters": obj(["name": str("Название приложения, например Telegram, WhatsApp, Safari, Notes")], ["name"])],
    ["name": "open_chat", "behavior": "BLOCKING",
     "description": "Открыть чат в WhatsApp или Telegram и поставить курсор в поле сообщения. Возвращает opened, ambiguous (спроси владельца) или error.",
     "parameters": obj(["app": ["type": "string", "enum": ["WhatsApp", "Telegram"]],
                        "name": str("Имя контакта или группы, как услышал")], ["app", "name"])],
    ["name": "insert_text", "behavior": "BLOCKING",
     "description": "Вставить текст в поле, где сейчас курсор. replace=true — заменить весь текст поля (для исправлений).",
     "parameters": obj(["text": str("Готовый текст"), "replace": ["type": "boolean"]], ["text"])],
    ["name": "open_url", "behavior": "BLOCKING",
     "description": "Открыть сайт или поиск в браузере.",
     "parameters": obj(["url": str("Адрес https://…")], ["url"])],
    ["name": "send_message", "behavior": "BLOCKING",
     "description": "Отправить сообщение, которое ты вставил в открытый чат. Владелец видит строку «Отправка» 3 секунды и может отменить.",
     "parameters": obj(["app": str("WhatsApp или Telegram"), "recipient": str("Кому"), "text": str("Коротко текст")], ["app", "recipient"])],
    ["name": "do_task", "behavior": "BLOCKING",
     "description": "Выполнить задачу в приложениях Mac или браузере (кроме отправки сообщений). Возвращает result или error.",
     "parameters": obj(["goal": str("Задача одним предложением, с названием приложения")], ["goal"])],
    ["name": "remember", "behavior": "BLOCKING",
     "description": "Запомнить короткий факт о владельце или его контактах.",
     "parameters": obj(["fact": str("Факт одним предложением")], ["fact"])],
    ["name": "stop_listening", "behavior": "BLOCKING",
     "description": "Turn Jarvis off.",
     "parameters": obj([:], [])],
  ]
}

func runProcess(_ path: String, _ args: [String], timeout: Double) -> (Int32, String) {
  let p = Process()
  p.executableURL = URL(fileURLWithPath: path)
  p.arguments = args
  let pipe = Pipe()
  p.standardOutput = pipe
  p.standardError = pipe
  do { try p.run() } catch { return (-1, "не запустился: \(error.localizedDescription)") }
  let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
  DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
  let data = pipe.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  timer.cancel()
  return (p.terminationStatus, String(data: data, encoding: .utf8) ?? "")
}

// Приложение по названию на любом языке: «Калькулятор», «заметки», «ватсап», «телега».
private let appAliases: [String: String] = [
  "ватсап": "WhatsApp", "вотсап": "WhatsApp", "уатсап": "WhatsApp", "whatsapp": "WhatsApp",
  "телеграм": "Telegram", "телега": "Telegram", "телеграмм": "Telegram",
  "яндекс": "Yandex", "яндекс браузер": "Yandex", "хром": "Google Chrome", "сафари": "Safari",
  "ворд": "Microsoft Word", "эксель": "Microsoft Excel", "поверпоинт": "Microsoft PowerPoint", "пауэрпоинт": "Microsoft PowerPoint",
  "терминал": "Terminal", "настройки": "System Settings", "системные настройки": "System Settings",
]
// Русские названия приложения из его ресурсов (InfoPlist.loctable или ru.lproj/InfoPlist.strings).
private var ruNameCache: [String: [String]] = [:]
private let ruNameLock = NSLock()
func ruNames(_ path: String) -> [String] {
  ruNameLock.lock(); defer { ruNameLock.unlock() }
  if let c = ruNameCache[path] { return c }
  var out: [String] = []
  let res = path + "/Contents/Resources/"
  var dict: [String: Any]?
  if let d = NSDictionary(contentsOfFile: res + "InfoPlist.loctable") as? [String: Any] { dict = d["ru"] as? [String: Any] }
  if dict == nil { dict = NSDictionary(contentsOfFile: res + "ru.lproj/InfoPlist.strings") as? [String: Any] }
  for k in ["CFBundleDisplayName", "CFBundleName"] { if let v = dict?[k] as? String { out.append(normName(v)) } }
  ruNameCache[path] = out
  return out
}

func resolveApp(_ raw: String) -> String? {
  let want = normName(raw)
  if let a = appAliases[want] { return a }
  let fm = FileManager.default
  let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities", NSHomeDirectory() + "/Applications",
              "/System/Library/CoreServices"]
  var best: (String, Int)?
  for d in dirs {
    for f in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where f.hasSuffix(".app") {
      let path = d + "/" + f
      let file = normName(String(f.dropLast(4)))
      let names = [file, normName(fm.displayName(atPath: path).replacingOccurrences(of: ".app", with: ""))] + ruNames(path)
      let score = names.contains(want) ? 3 : names.contains(where: { $0.hasPrefix(want) }) ? 2
        : names.contains(where: { $0.contains(want) }) && want.count > 3 ? 1 : 0
      if score > (best?.1 ?? 0) { best = (path, score) }
    }
  }
  return best?.0
}

func openApp(_ name: String) -> [String: Any] {
  let target = resolveApp(name) ?? name
  let (code, out) = runProcess("/usr/bin/open", ["-a", target], timeout: 10)
  return code == 0 ? ["result": "открыто: \(name)"] : ["error": out.isEmpty ? "не удалось открыть \(name)" : "Приложение «\(name)» не найдено"]
}

// Нажатие клавиши в активное приложение (нужно разрешение «Универсальный доступ»).
func postKey(_ code: CGKeyCode, flags: CGEventFlags = []) {
  let src = CGEventSource(stateID: .combinedSessionState)
  let down = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)
  let up = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)
  down?.flags = flags
  up?.flags = flags
  down?.post(tap: .cghidEventTap)
  up?.post(tap: .cghidEventTap)
}

// Вставка через буфер обмена; прежний текст буфера возвращается через секунду. Главный поток.
func insertText(_ text: String, done: @escaping ([String: Any]) -> Void) {
  guard AXIsProcessTrusted() else { done(["error": "Нет разрешения «Универсальный доступ» для Джарвиса"]); return }
  let pb = NSPasteboard.general
  let old = pb.string(forType: .string)
  pb.clearContents()
  pb.setString(text, forType: .string)
  let front = NSWorkspace.shared.frontmostApplication?.localizedName ?? "?"
  DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
    postKey(9, flags: .maskCommand)   // Cmd+V
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
      if pb.string(forType: .string) == text { pb.clearContents(); if let o = old { pb.setString(o, forType: .string) } }
    }
    done(["result": "вставлено в \(front)"])
  }
}

// Переключиться на приложение и нажать Enter, только если оно действительно впереди. Главный поток.
func pressReturn(in appName: String, done: @escaping ([String: Any]) -> Void) {
  guard AXIsProcessTrusted() else { done(["error": "Нет разрешения «Универсальный доступ» для Джарвиса"]); return }
  let want = normName(appName)
  let bundles = ["whatsapp": "net.whatsapp.WhatsApp", "telegram": "ru.keepcoder.Telegram"]
  let regular = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
  let match = bundles.first { want.contains($0.key) }.flatMap { b in regular.first { $0.bundleIdentifier == b.value } }
    ?? regular.first { normName($0.localizedName ?? "") == want }
    ?? regular.first { normName($0.localizedName ?? "").contains(want) }
  guard let target = match else { done(["error": "\(appName) не запущен"]); return }
  target.activate()
  func attempt(_ n: Int) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
      guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.processIdentifier else {
        if n < 6 { target.activate(); attempt(n + 1); return }
        done(["error": "\(appName) не вышел на передний план, не отправлено. Текст остался в поле — не вставляй его снова."]); return
      }
      // Курсор должен стоять в поле сообщения с текстом.
      let ax = AXUIElementCreateApplication(target.processIdentifier)
      let f = AX.attr(ax, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
      let role = f.map(AX.role) ?? ""
      let value = f.flatMap { AX.attr($0, kAXValueAttribute) as? String } ?? ""
      guard ["AXTextArea", "AXTextField"].contains(role), !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        done(["error": "Поле сообщения пустое или не в фокусе, не отправлено."]); return
      }
      postKey(36)   // Return
      done(["result": "sent"])
    }
  }
  attempt(0)
}
