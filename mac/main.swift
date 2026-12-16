// Jarvis (main.swift): an orb under the notch; tap the right ⌥ Option key or click the orb to turn the voice on/off.
// Flags: --mode idle|listen|think|speak|send, --snap DIR, --demo, --self-test, --check-key (key on stdin), --demo-setup STATE, --try-key (key on stdin)
import AppKit
import AVFoundation
import ApplicationServices
import MetalKit

// Прозрачный круг поверх сферы: ловит клик, не забирая фокус у текущего окна.
final class HitView: NSView {
  var onClick: (() -> Void)?
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
  override func mouseDown(with event: NSEvent) { onClick?() }
  override func draw(_ dirtyRect: NSRect) {
    NSColor(white: 1, alpha: 0.012).setFill()   // почти невидимо, но клик попадает
    NSBezierPath(ovalIn: bounds).fill()
  }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
  private var panel: NSPanel!
  private var hitPanel: NSPanel!
  private var mtk: MTKView!
  private var orb: Orb!
  private let title = NSTextField(labelWithString: "")
  private let sub = NSTextField(labelWithString: "")
  private var status: NSStatusItem!
  private var toggleItem: NSMenuItem!, demoItem: NSMenuItem!, hideIdleItem: NSMenuItem!
  private var modeItems: [NSMenuItem] = []
  private let args = CommandLine.arguments
  private var hideIdle = UserDefaults.standard.bool(forKey: "hideIdle")
  private let setup = SetupWindow()
  private let banner = WelcomeBanner()
  private let gate = SpeechGate()
  private var axAtLaunch = AXIsProcessTrusted()
  private var smartItem: NSMenuItem!, loginItem: NSMenuItem!

  // Голос
  private let audio = AudioIO()
  private let live = LiveSession()
  private let chats = ChatOpener()
  private let engine = UIEngine()
  private lazy var executor = Executor(engine: engine, chats: chats)
  private let contacts = ContactCache()
  private var apiKey = ""
  private var toolQueue: [[LiveSession.Call]] = []
  private var toolBusy = false
  private var cancelledIds = Set<String>()
  private var runningCallId = ""
  private var noSend = false                   // владелец сказал «не отправляй»
  private var lastChat: (app: String, name: String)?
  // Прогон сценариев текстом (--script): вместо микрофона — текстовые команды, итог в журнал.
  private var textMode = false
  private var lastActivity = Date()
  private var lastTurnEnd = Date.distantPast
  private var cmdLog: [String] = []
  private var sendAllow: [String]? = nil       // в прогоне: в какие чаты можно отправлять
  private var active = false
  private var heard = ""             // что распознано из речи владельца в этом ходе
  private var turnText = ""          // что модель говорит в текущем ходе
  private var lastAsked = ""
  private var turnAudio: [Data] = [] // её звук до решения «вопрос или нет»
  private var speaking = false
  private var turnDone = false
  private var sendTimer: Timer?
  private var sendDone: (([String: Any]) -> Void)?
  private var sendCount = 0
  private var composed: (app: String, at: Date)?   // где Джарвис последним набрал текст: без этого отправка запрещена
  private var optDownAt: TimeInterval = 0
  private var optClean = false

  private func arg(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
  }

  func applicationDidFinishLaunching(_ notification: Notification) {
    if args.contains("--self-test") { exit(KeyCheck.selfTest() && SpeechGate.selfTest() ? 0 : 1) }
    if args.contains("--check-key") {   // the key comes on stdin and is never printed
      let k = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
      KeyCheck.check(k) { r in print("key check: \(r.isOK ? "ok" : "\(r)")\n\(r.message)"); exit(r.isOK ? 0 : 2) }
      return
    }
    if args.contains("--key-stdin") {
      KeyStore.stdinKey = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    installMainMenu()
    guard let dev = MTLCreateSystemDefaultDevice() else { fail("Metal недоступен") }
    let snapDir = arg("--snap")

    panel = makePanel(NSRect(x: 0, y: 0, width: 380, height: 200))
    panel.ignoresMouseEvents = true            // клики проходят сквозь сферу
    let content = NSView(frame: panel.contentRect(forFrameRect: panel.frame))
    content.wantsLayer = true
    panel.contentView = content

    mtk = MTKView(frame: content.bounds, device: dev)
    mtk.colorPixelFormat = .bgra8Unorm
    mtk.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    mtk.layer?.isOpaque = false
    mtk.layer?.backgroundColor = .clear
    mtk.autoresizingMask = [.width, .height]
    mtk.framebufferOnly = snapDir == nil
    mtk.preferredFramesPerSecond = 30
    content.addSubview(mtk)

    let shadow = NSShadow()
    shadow.shadowColor = NSColor(white: 0, alpha: 0.85)
    shadow.shadowBlurRadius = 5
    shadow.shadowOffset = .zero
    for l in [title, sub] {
      l.alignment = .center
      l.lineBreakMode = .byTruncatingTail
      l.shadow = shadow
      content.addSubview(l)
    }
    title.font = .systemFont(ofSize: 13, weight: .semibold)
    sub.font = .systemFont(ofSize: 12)
    sub.textColor = NSColor(white: 1, alpha: 0.85)

    hitPanel = makePanel(NSRect(x: 0, y: 0, width: 40, height: 40))
    hitPanel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
    let hv = HitView(frame: hitPanel.contentRect(forFrameRect: hitPanel.frame))
    hv.autoresizingMask = [.width, .height]
    hv.onClick = { [weak self] in self?.clickOrb() }
    hitPanel.contentView = hv

    guard let o = Orb(view: mtk) else { fail("Не удалось собрать шейдеры") }
    orb = o
    mtk.delegate = orb
    orb.onMode = { [weak self] m in self?.apply(m) }

    setupMenu()
    setupVoice()
    if let m = arg("--mode").flatMap({ k in Mode.allCases.first { $0.key == k } }) { orb.setMode(m) }
    else if args.contains("--demo") { orb.startDemo() }
    else { orb.setMode(.idle) }
    layout()
    showPanels()
    NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
      self?.layout()
    }
    if let dir = snapDir { runSnaps(dir); return }
    if args.contains("--mic-test") {   // проверка: 6 секунд микрофона, итог в журнале, выход
      audio.onMic = nil
      var frames = 0, peak: Float = 0
      audio.onMic = { pcm, rms in DispatchQueue.main.async { frames += pcm.count / 2; peak = max(peak, rms) } }
      do { try audio.start() } catch { Log.write("mic-test: start failed \(error.localizedDescription)"); exit(1) }
      DispatchQueue.main.asyncAfter(deadline: .now() + 6) {
        Log.write("mic-test: \(frames) frames за 6 с (норма ~96000), peak rms \(String(format: "%.3f", peak)), vp=\(self.audio.vp)")
        exit(0)
      }
      return
    }
    if let i = args.firstIndex(of: "--open-chat"), i + 2 < args.count {   // проверка: открыть чат без голоса
      let a1 = args[i + 1], n1 = args[i + 2]
      DispatchQueue.global().async {
        let t0 = Date()
        let r = self.chats.open(app: a1, name: n1)
        Log.write("open-chat test «\(n1)»: \(self.describe(r)) за \(String(format: "%.1f", Date().timeIntervalSince(t0))) с")
        Log.flush()
        exit(0)
      }
      return
    }
    if let goal = arg("--task") {   // проверка: исполнитель без голоса
      let key = KeyStore.read() ?? ""
      DispatchQueue.global().async {
        let t0 = Date()
        let r = self.executor.run(goal: goal, key: key) { _ in }
        Log.write("task test «\(goal)»: \(self.describe(r)) за \(String(format: "%.1f", Date().timeIntervalSince(t0))) с")
        Log.flush(); exit(0)
      }
      return
    }
    if let app = arg("--look") {   // проверка: описание окна
      DispatchQueue.global().async {
        let t0 = Date()
        let r = self.engine.look(app: app, query: nil, text: self.args.contains("--text-too"))
        Log.write("look test \(app) за \(String(format: "%.2f", Date().timeIntervalSince(t0))) с:\n\(r["screen"] as? String ?? self.describe(r))")
        Log.flush(); exit(0)
      }
      return
    }
    if args.contains("--print-setup") {   // проверка: настройки сессии Gemini без ключа
      var setup = live.setupExtra()
      setup["model"] = live.model
      let d = try! JSONSerialization.data(withJSONObject: ["setup": setup])
      FileHandle.standardOutput.write(d)
      exit(0)
    }
    if let path = arg("--script") { runScript(path); return }
    if let what = arg("--demo-setup") { demoSetup(what); return }
    if args.contains("--try-key") {
      let k = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) ?? ""
      setupHotkey()
      setup.onFinished = { [weak self] in self?.afterSetup() }
      setup.open(.key, firstRun: true)
      setup.tryKey(k)
      return
    }
    setupHotkey()
    setupOnboarding()
    Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in self?.idleCheck() }
    Log.write("app: started \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] ?? "")")
    DispatchQueue.global().async { self.contacts.refresh(opener: self.chats) }
    if args.contains("--listen") { startVoice() }   // проверка: сразу слушать
  }

  private func makePanel(_ r: NSRect) -> NSPanel {
    let p = NSPanel(contentRect: r, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.hasShadow = false
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    p.hidesOnDeactivate = false
    p.becomesKeyOnlyIfNeeded = true
    return p
  }

  private func fail(_ text: String) -> Never {
    FileHandle.standardError.write((text + "\n").data(using: .utf8)!)
    exit(1)
  }

  // Экран с чёлкой, иначе главный.
  private func notchScreen() -> NSScreen {
    NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
  }

  private func layout() {
    let s = notchScreen(), f = s.frame
    let top = s.safeAreaInsets.top > 0 ? s.safeAreaInsets.top : NSStatusBar.system.thickness
    var cx = f.midX
    if let l = s.auxiliaryTopLeftArea, let r = s.auxiliaryTopRightArea {
      let mid = (l.maxX + r.minX) / 2
      cx = mid >= f.minX && mid <= f.maxX ? mid : f.minX + mid
    }
    let small = orb.mode == .idle && !orb.demo
    let w: CGFloat = 380, h: CGFloat = 200
    let x = cx - w / 2
    let y = f.maxY - top - h
    panel.setFrame(NSRect(x: x, y: y, width: w, height: h), display: true)
    let R: CGFloat = small ? 15 : 46
    let cTop: CGFloat = small ? 5 + R : 14 + R
    orb.targetRadiusPt = Float(R)
    orb.targetCenterTopPt = Float(cTop)
    let labelTop = h - (cTop + R * 1.22 + 4)
    title.frame = NSRect(x: 8, y: labelTop - 18, width: w - 16, height: 18)
    sub.frame = NSRect(x: 8, y: labelTop - 36, width: w - 16, height: 17)
    let hr = R * 1.1   // зона клика по сфере
    hitPanel.setFrame(NSRect(x: x + w / 2 - hr, y: y + h - cTop - hr, width: hr * 2, height: hr * 2), display: true)
  }

  private func showPanels() {
    let hidden = hideIdle && orb.mode == .idle && !orb.demo && !active
    if hidden { panel.orderOut(nil) } else { panel.orderFrontRegardless() }
    if hidden { hitPanel.orderOut(nil) } else { hitPanel.orderFrontRegardless() }
  }

  private func apply(_ m: Mode) {
    let L = look(m)
    caption(L.title, L.sub)
    title.textColor = NSColor(red: CGFloat(L.col.x), green: CGFloat(L.col.y), blue: CGFloat(L.col.z), alpha: 1)
    mtk.preferredFramesPerSecond = m == .idle ? 30 : 60   // в покое экономим батарею
    for it in modeItems { it.state = !orb.demo && it.tag == m.rawValue ? .on : .off }
    demoItem?.state = orb.demo ? .on : .off
    if panel != nil { layout(); showPanels() }
  }

  private func caption(_ t: String, _ s: String) {
    title.stringValue = t
    sub.stringValue = s
  }

  // MARK: Меню

  // Edit menu: without it ⌘V does not paste the key in an app with no Dock icon.
  private func installMainMenu() {
    let main = NSMenu()
    let appItem = NSMenuItem()
    main.addItem(appItem)
    let appMenu = NSMenu()
    appMenu.addItem(NSMenuItem(title: L("Выйти", "Шығу", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    appItem.submenu = appMenu
    let editItem = NSMenuItem()
    main.addItem(editItem)
    let edit = NSMenu(title: "Edit")
    edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
    edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
    edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
    edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
    editItem.submenu = edit
    NSApp.mainMenu = main
  }

  private func setupMenu() {
    status = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    status.button?.image = NSImage(systemSymbolName: "brain.head.profile", accessibilityDescription: "Jarvis")
    let menu = NSMenu()
    toggleItem = NSMenuItem(title: onTitle(), action: #selector(toggleVoice), keyEquivalent: "")
    menu.addItem(toggleItem)
    menu.addItem(.separator())
    menu.addItem(NSMenuItem(title: L("Ключ Gemini…", "Gemini кілті…", "Gemini key…"), action: #selector(openKey), keyEquivalent: ""))
    menu.addItem(NSMenuItem(title: L("Разрешения и горячая клавиша…", "Рұқсаттар және жылдам перне…", "Permissions and hotkey…"), action: #selector(openPerms), keyEquivalent: ""))
    menu.addItem(NSMenuItem(title: L("О себе и память (файлы)…", "Өзіңіз және жад (файлдар)…", "About me and memory (files)…"), action: #selector(openProfile), keyEquivalent: ""))
    smartItem = NSMenuItem(title: L("Умный исполнитель (дороже)", "Ақылды орындаушы (қымбатырақ)", "Smart executor (costs more)"), action: #selector(toggleSmart), keyEquivalent: "")
    smartItem.state = UserDefaults.standard.bool(forKey: "smartExecutor") ? .on : .off
    menu.addItem(smartItem)
    hideIdleItem = NSMenuItem(title: L("Скрывать сферу в покое", "Тыныштықта шарды жасыру", "Hide the orb when idle"), action: #selector(toggleHideIdle), keyEquivalent: "")
    hideIdleItem.state = hideIdle ? .on : .off
    menu.addItem(hideIdleItem)
    loginItem = NSMenuItem(title: L("Запускать при входе", "Жүйеге кіргенде іске қосу", "Open at login"), action: #selector(toggleLogin), keyEquivalent: "")
    loginItem.state = LoginItem.enabled ? .on : .off
    menu.addItem(loginItem)
    let langMenu = NSMenu()
    for l in Lang.allCases {
      let it = NSMenuItem(title: l.title, action: #selector(pickLang(_:)), keyEquivalent: "")
      it.representedObject = l.rawValue
      it.state = l == Lang.current ? .on : .off
      it.target = self
      langMenu.addItem(it)
    }
    let langItem = NSMenuItem(title: L("Язык меню", "Мәзір тілі", "Menu language"), action: nil, keyEquivalent: "")
    langItem.submenu = langMenu
    menu.addItem(langItem)
    menu.addItem(NSMenuItem(title: L("Открыть журнал", "Журналды ашу", "Open log"), action: #selector(openLog), keyEquivalent: ""))
    menu.addItem(NSMenuItem(title: L("Сайт проекта", "Жоба сайты", "Project page"), action: #selector(openRepo), keyEquivalent: ""))
    menu.addItem(.separator())
    menu.addItem(NSMenuItem(title: L("Выйти", "Шығу", "Quit"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    for it in menu.items where it.action != #selector(NSApplication.terminate(_:)) { it.target = self }
    status.menu = menu
  }

  private func onTitle() -> String {
    active ? L("Выключить (правый ⌥)", "Өшіру (оң ⌥)", "Turn off (right ⌥)") : L("Включить (правый ⌥)", "Қосу (оң ⌥)", "Turn on (right ⌥)")
  }

  @objc private func openKey() { setup.open(.key) }
  @objc private func openPerms() { setup.open(.permissions) }
  @objc private func openRepo() { NSWorkspace.shared.open(AppInfo.repo) }
  @objc private func openProfile() {
    Store.ensureProfile()
    if !FileManager.default.fileExists(atPath: Store.memoryURL.path) { try? "".write(to: Store.memoryURL, atomically: true, encoding: .utf8) }
    NSWorkspace.shared.activateFileViewerSelecting([Store.profileURL])
  }
  @objc private func toggleSmart() {
    let on = !UserDefaults.standard.bool(forKey: "smartExecutor")
    UserDefaults.standard.set(on, forKey: "smartExecutor")
    smartItem.state = on ? .on : .off
  }
  @objc private func toggleLogin() {
    LoginItem.set(!LoginItem.enabled)
    loginItem.state = LoginItem.enabled ? .on : .off
  }
  @objc private func pickLang(_ sender: NSMenuItem) {
    UserDefaults.standard.set(sender.representedObject as? String, forKey: "lang")
    status.menu = nil
    NSStatusBar.system.removeStatusItem(status)
    setupMenu()
  }

  // First launch: banner, key, permissions. Later: only what is missing.
  private func setupOnboarding() {
    setup.onKeyChanged = { [weak self] in if KeyStore.read() == nil { self?.stopVoice(L("ключ удалён", "кілт жойылды", "key deleted")) } }
    setup.onFinished = { [weak self] in self?.afterSetup() }
    if KeyStore.read() == nil {
      banner.show { [weak self] in self?.setup.open(.key, firstRun: true) }
    } else if !Permissions.allGranted {
      setup.open(.permissions)
    }
  }

  private func afterSetup() {
    if !UserDefaults.standard.bool(forKey: "onboarded") && KeyStore.read() != nil {
      UserDefaults.standard.set(true, forKey: "onboarded")
      LoginItem.set(true)
      loginItem?.state = LoginItem.enabled ? .on : .off
    }
    banner.hide()
    // macOS delivers global key events only to a process that was trusted when it started: restart once.
    if !axAtLaunch && AXIsProcessTrusted() {
      Log.write("app: Accessibility granted, restarting")
      let p = Process()
      p.executableURL = URL(fileURLWithPath: "/bin/sh")
      p.arguments = ["-c", "sleep 0.7; /usr/bin/open \"$0\"", Bundle.main.bundlePath]
      try? p.run()
      NSApp.terminate(nil)
      return
    }
    if KeyStore.read() != nil && Permissions.allGranted && !active {
      flash(L("Джарвис готов", "Джарвис дайын", "Jarvis is ready"), L("Нажмите правый ⌥ и скажите команду", "Оң ⌥ басып, команда айтыңыз", "Tap right ⌥ and say a command"), ok: true)
    }
  }

  // README pictures: show one state of the setup and stay (welcome | invalid | quota | network | permissions).
  private func demoSetup(_ what: String) {
    switch what {
    case "permissions": setup.open(.permissions)
    default:
      if what == "welcome" { banner.showStatic() }
      if let path = arg("--banner-png") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.banner.snapshot(path) } }
      setup.open(.key, firstRun: true)
      switch what {
      case "invalid": setup.demoStatus(.invalid)
      case "quota": setup.demoStatus(.quota)
      case "network": setup.demoStatus(.network)
      default: break
      }
    }
  }

  @objc private func toggleVoice() { active ? stopVoice("выключено из меню") : startVoice() }
  @objc private func toggleHideIdle() {
    hideIdle.toggle()
    UserDefaults.standard.set(hideIdle, forKey: "hideIdle")
    hideIdleItem.state = hideIdle ? .on : .off
    showPanels()
  }
  @objc private func openLog() {
    NSWorkspace.shared.open(FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(AppInfo.logFile))
  }
  @objc private func demo() { if !active { orb.startDemo(); layout(); showPanels() } }
  @objc private func pick(_ sender: NSMenuItem) { if !active, let m = Mode(rawValue: sender.tag) { orb.setMode(m) } }

  // MARK: Клавиши: правый ⌥ — вкл/выкл, Esc — отменить отправку

  private func setupHotkey() {
    if !AXIsProcessTrusted() { Log.write("app: нет разрешения Универсальный доступ") }
    NSEvent.addGlobalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in self?.key(e) }
    NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] e in self?.key(e); return e }
  }

  private func key(_ e: NSEvent) {
    if e.type == .keyDown {
      optClean = false
      if e.keyCode == 53, sendTimer != nil { finishSend(cancelled: true) }   // Esc
      return
    }
    if e.keyCode == 61 {   // правый Option
      if e.modifierFlags.contains(.option) { optDownAt = e.timestamp; optClean = true }
      else if optClean && e.timestamp - optDownAt < 0.45 { optClean = false; clickOrb() }
    } else {
      optClean = false
    }
  }

  private func clickOrb() {
    if sendTimer != nil { finishSend(cancelled: true); return }
    active ? stopVoice("выключено владельцем") : startVoice()
  }

  // MARK: Голос

  private func setupVoice() {
    chats.cache = contacts
    live.model = "models/" + KeyCheck.liveModelName()
    live.setupExtra = {
      [
        "generationConfig": ["responseModalities": ["AUDIO"], "speechConfig": ["languageCode": Lang.current == .en ? "en-US" : "ru-RU"]],
        "systemInstruction": ["parts": [["text": systemPrompt(contacts: self.contacts.all())]]],
        "tools": [["functionDeclarations": toolDeclarations()]],
        "inputAudioTranscription": ["languageCodes": ["kk-KZ", "ru-RU", "en-US"]],
        // Тихая речь и короткие команды («стоп»): чувствительнее к началу и концу фразы.
        "realtimeInputConfig": ["automaticActivityDetection": [
          "startOfSpeechSensitivity": "START_SENSITIVITY_HIGH",
          "endOfSpeechSensitivity": "END_SENSITIVITY_HIGH",
          "prefixPaddingMs": 200,
          "silenceDurationMs": UserDefaults.standard.object(forKey: "silenceMs") as? Int ?? 600]],
        "outputAudioTranscription": [String: Any](),
        "contextWindowCompression": ["slidingWindow": [String: Any]()],
      ]
    }
    audio.onMic = { [weak self] pcm, rms in
      DispatchQueue.main.async {
        guard let self = self, self.active else { return }
        // Без подавления эха микрофон слышит собственный вопрос Джарвиса: пока он говорит, не слушаем.
        if !self.audio.vp && (self.speaking || self.audio.playing) { return }
        // Only speech goes to Gemini: silence is billed like speech.
        let g = self.gate.feed(pcm, rms: rms, now: Date().timeIntervalSince1970)
        for c in g.send { self.live.sendAudio(c) }
        if g.opened { self.lastActivity = Date() }
        if g.ended { self.live.sendAudioStreamEnd() }
        if self.orb.mode == .listen { self.orb.level = min(1, rms * 9) }
      }
    }
    audio.onPlayLevel = { [weak self] l in if self?.orb.mode == .speak { self?.orb.level = min(1, l * 5) } }
    audio.onPlaybackIdle = { [weak self] in self?.maybeBackToListen() }
    live.onReady = { [weak self] in
      guard let self = self, self.active, self.orb.mode == .think, self.sendTimer == nil else { return }
      self.orb.setMode(.listen)
    }
    live.onInText = { [weak self] t in
      guard let self = self else { return }
      self.heard += t
      self.lastActivity = Date()
      self.noteHeard(self.heard)
      guard self.orb.mode == .listen else { return }
      self.sub.stringValue = String((self.sub.stringValue + t).suffix(70))
    }
    live.onOutText = { [weak self] t in self?.lastActivity = Date(); self?.modelText(t) }
    live.onAudio = { [weak self] d in self?.modelAudio(d) }
    live.onTurnComplete = { [weak self] in self?.turnComplete() }
    live.onInterrupted = { [weak self] in
      guard let self = self else { return }
      self.audio.flushPlayback()
      self.turnAudio.removeAll()
      self.speaking = false
    }
    live.onToolCall = { [weak self] calls in
      guard let self = self else { return }
      self.lastActivity = Date()
      self.toolQueue.append(calls)
      self.pumpTools()
    }
    live.onToolCancel = { [weak self] ids in
      guard let self = self else { return }
      Log.write("tool: отменены \(ids)")
      self.cancelledIds.formUnion(ids)
      self.toolQueue = self.toolQueue.map { $0.filter { !ids.contains($0.id) } }.filter { !$0.isEmpty }
      if ids.contains(self.runningCallId) { self.executor.cancelled = true }
      if self.sendTimer != nil { self.finishSend(cancelled: true) }
    }
    live.onFail = { [weak self] why in self?.stopVoice(why, error: true) }
  }

  private func startVoice() {
    if active { return }
    orb.demo = false
    guard let key = KeyStore.read() else {
      setup.open(.key); return
    }
    if !textMode && !AXIsProcessTrusted() { setup.open(.permissions) }
    switch textMode ? .authorized : AVCaptureDevice.authorizationStatus(for: .audio) {
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { ok in DispatchQueue.main.async { if ok { self.startVoice() } else { self.setup.open(.permissions) } } }
      return
    case .authorized: break
    default: setup.open(.permissions); return
    }
    if !textMode {
      do { try audio.start() } catch { flash(L("Микрофон не запустился", "Микрофон қосылмады", "Microphone did not start"), error.localizedDescription); return }
    }
    apiKey = key
    active = true
    composed = nil
    noSend = false
    toolQueue.removeAll()
    cancelledIds.removeAll()
    resetTurn()
    gate.reset()
    lastActivity = Date()
    toggleItem.title = onTitle()
    orb.setMode(.think)
    caption(L("Подключаюсь…", "Қосылудамын…", "Connecting…"), "")
    live.start(key: key)
    Log.write("voice: on")
  }

  private func stopVoice(_ why: String, error: Bool = false) {
    if sendTimer != nil { finishSend(cancelled: true) }
    guard active else { return }
    active = false
    live.stop()
    audio.stop()
    orb.level = nil
    resetTurn()
    toggleItem.title = onTitle()
    Log.write("voice: off (\(why))")
    executor.cancelled = true
    toolQueue.removeAll()
    DispatchQueue.global().async { self.contacts.refresh(opener: self.chats) }
    if error { flash(L("Ошибка", "Қате", "Error"), why) } else { orb.setMode(.idle) }
  }

  // Короткая надпись в покое, потом снова тихо.
  private func flash(_ t: String, _ s: String, ok: Bool = false) {
    Log.write("flash: \(t) \(s)")
    orb.setMode(.idle)
    caption(t, s)
    title.textColor = ok ? NSColor(red: 0.55, green: 0.9, blue: 1, alpha: 1) : NSColor(red: 1, green: 0.55, blue: 0.45, alpha: 1)
    panel.orderFrontRegardless()
    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
      guard let self = self, !self.active, self.title.stringValue == t else { return }
      self.caption("", "")
      self.showPanels()
    }
  }

  // «Не отправляй» запрещает отправку до явного «отправь».
  private var ownerAsked = false   // владелец задал вопрос: ответ можно сказать вслух
  private func noteHeard(_ text: String) {
    let h = text.lowercased()
    let qw = ["?", "зовут", "кто ты", "какое", "какой", "какая", "какие", "сколько", "что там", "что пишет", "что написал", "кто ", "когда", "где ",
              "прочитай", "прочти", "скажи", "расскажи", "есть ли", "қандай", "қанша", "не жазды", "оқы",
              "what", "who", "how many", "when", "where", "read", "tell me", "is there"]
    if qw.contains(where: { h.contains($0) }) { ownerAsked = true }
    if h.contains("не отправ") || h.contains("жіберме") || h.contains("подожди") || h.contains("don't send") || h.contains("do not send") { noSend = true }
    else if h.contains("отправ") || h.contains("жібер") || h.contains("send") { noSend = false }
  }

  private func resetTurn() {
    turnText = ""
    turnAudio.removeAll()
    speaking = false
    turnDone = false
  }

  // Звук модели играет только если это вопрос (в расшифровке есть «?»), иначе Джарвис молчит.
  private func modelAudio(_ d: Data) {
    guard active else { return }
    if textMode { return }   // прогон текстом: звук не играем
    if speaking { audio.play(d) } else { turnAudio.append(d) }
  }

  private func modelText(_ t: String) {
    guard active else { return }
    turnText += t
    let answer = ownerAsked && turnText.filter { $0.isLetter }.count >= 12
    if !speaking && (turnText.contains("?") || answer) {
      speaking = true
      orb.setMode(.speak)
      caption(turnText.contains("?") ? L("Вопрос", "Сұрақ", "Question") : L("Ответ", "Жауап", "Answer"), String(turnText.suffix(90)))
      if !textMode { for d in turnAudio { audio.play(d) } }
      turnAudio.removeAll()
    } else if speaking {
      sub.stringValue = String(turnText.suffix(90))
    }
  }

  private func turnComplete() {
    guard active else { return }
    if !heard.isEmpty { Log.write("heard: \(heard)"); heard = "" }
    if !speaking && !turnText.isEmpty { Log.write("silent: \(turnText)") }
    if speaking { Log.write("asked: \(turnText)"); lastAsked = turnText }
    if !toolBusy && toolQueue.isEmpty && (speaking || !turnText.isEmpty) { ownerAsked = false }
    turnText = ""
    turnAudio.removeAll()
    turnDone = true
    lastActivity = Date()
    lastTurnEnd = Date()
    maybeBackToListen()
  }

  // Auto-off after silence keeps the session (and the bill) short. defaults write … idleOffSec 0 — never.
  private func idleCheck() {
    guard active, !textMode, !toolBusy, toolQueue.isEmpty, sendTimer == nil, !speaking, !audio.playing else { return }
    let limit = UserDefaults.standard.object(forKey: "idleOffSec") as? Double ?? 120
    if limit > 0 && Date().timeIntervalSince(lastActivity) > limit {
      stopVoice(L("тишина", "тыныштық", "silence"))
      flash(L("Выключился: тишина", "Өшті: тыныштық", "Turned off: silence"), L("Правый ⌥ — включить снова", "Оң ⌥ — қайта қосу", "Right ⌥ turns it on again"), ok: true)
    }
  }

  private var watchdog: Timer?
  private func maybeBackToListen() {
    if active && speaking && watchdog == nil {   // страховка: проверять, пока Джарвис говорит
      watchdog = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
        guard let self = self, self.active, self.speaking else { t.invalidate(); self?.watchdog = nil; return }
        if self.turnDone && !self.audio.playing { t.invalidate(); self.watchdog = nil; self.maybeBackToListen() }
      }
    }
    guard active, turnDone, !audio.playing, sendTimer == nil else { return }
    if speaking { Log.write("listen: снова слушаю") }
    speaking = false
    turnDone = false
    if orb.mode == .speak { orb.setMode(.listen) }
  }

  // MARK: Инструменты

  // Инструменты выполняются строго по одному, пачка за пачкой; отменённые пропускаются.
  private func pumpTools() {
    guard active, !toolBusy, !toolQueue.isEmpty else { return }
    toolBusy = true
    let calls = toolQueue.removeFirst()
    if !heard.isEmpty { Log.write("heard: \(heard)"); heard = "" }
    var results: [[String: Any]] = []
    var rest = calls[...]
    func next() {
      guard self.active else { self.toolBusy = false; return }
      guard let c = rest.popFirst() else {
        if !results.isEmpty { self.live.sendToolResponses(results) }
        self.toolBusy = false
        self.lastActivity = Date()
        if self.orb.mode == .think && self.toolQueue.isEmpty && self.sendTimer == nil { self.orb.setMode(.listen) }
        self.pumpTools()
        return
      }
      if self.cancelledIds.contains(c.id) { next(); return }
      Log.write("tool: \(c.name) \(self.describe(c.args))")
      if self.textMode { self.cmdLog.append("\(c.name)") }
      let t0 = Date()
      self.runningCallId = c.id
      self.run(c) { out in
        let ms = Int(Date().timeIntervalSince(t0) * 1000)
        Log.write("tool: \(c.name) → \(String(self.describe(out).prefix(300))) [\(ms) мс]")
        if self.textMode, let last = self.cmdLog.popLast() { self.cmdLog.append("\(last) \(ms)мс\(out["error"] != nil ? " ✗" : out["ambiguous"] != nil ? " ?" : "")") }
        self.runningCallId = ""
        if !self.cancelledIds.contains(c.id) { results.append(["id": c.id, "name": c.name, "response": out]) }
        if out["error"] != nil || out["ambiguous"] != nil { self.ownerAsked = true }   // объяснить или спросить можно вслух
        next()
      }
    }
    next()
  }

  private func run(_ c: LiveSession.Call, done: @escaping ([String: Any]) -> Void) {
    let a = c.args
    switch c.name {
    case "open_app":
      let name = a["name"] as? String ?? ""
      thinking(L("Открываю", "Ашудамын", "Opening") + " \(name)")
      DispatchQueue.global().async { let r = openApp(name); DispatchQueue.main.async { done(r) } }
    case "open_chat":
      let app = a["app"] as? String ?? "WhatsApp", name = a["name"] as? String ?? ""
      thinking(L("Открываю чат", "Чатты ашудамын", "Opening chat") + ": \(name)", app)
      noSend = false
      DispatchQueue.global().async {
        let r = self.chats.open(app: app, name: name)
        DispatchQueue.main.async {
          if let n = r["opened"] as? String { self.lastChat = (app, n) } else { self.lastChat = nil }
          done(r)
        }
      }
    case "insert_text":
      let text = a["text"] as? String ?? ""
      thinking(L("Вставляю текст", "Мәтін қоюдамын", "Inserting text"), text)
      let front = NSWorkspace.shared.frontmostApplication
      let frontName = normName(front?.localizedName ?? "")
      // Курсор должен стоять в текстовом поле, иначе вставка уйдёт не туда.
      if let fa = front {
        let ax = AXUIElementCreateApplication(fa.processIdentifier)
        let f = AX.attr(ax, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
        let role = f.map(AX.role) ?? ""
        if !["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox", "AXWebArea"].contains(role) {
          done(["error": "Курсор не в текстовом поле (\(frontName), \(role.isEmpty ? "нет фокуса" : role)). Спроси владельца, куда вставить."])
          return
        }
      }
      if a["replace"] as? Bool == true { postKey(0, flags: .maskCommand) }   // Cmd+A: заменить весь текст поля
      insertText(text) { [weak self] r in
        if r["result"] != nil { self?.composed = (frontName, Date()) }
        done(r)
      }
    case "open_url":
      var u = a["url"] as? String ?? ""
      if !u.contains("://") { u = "https://" + u }
      guard let url = URL(string: u), ["http", "https"].contains(url.scheme ?? "") else { done(["error": "нужна ссылка http(s)"]); return }
      thinking(L("Открываю", "Ашудамын", "Opening"), url.host ?? u)
      NSWorkspace.shared.open(url)
      done(["result": "открыто"])
    case "do_task":
      let goal = a["goal"] as? String ?? ""
      thinking(L("Выполняю", "Орындаудамын", "Working"), goal)
      let key = apiKey
      DispatchQueue.global().async {
        let r = self.executor.run(goal: goal, key: key) { p in DispatchQueue.main.async { if self.orb.mode == .think { self.caption(p, goal) } } }
        DispatchQueue.main.async { done(r) }
      }
    case "remember":
      let fact = a["fact"] as? String ?? ""
      let ok = Store.remember(fact)
      Log.write("remember: \(fact)")
      if ok, let amb = fact.range(of: "→") { _ = amb }
      done(ok ? ["result": "запомнил"] : ["error": "не удалось запомнить"])
    case "send_message":
      let app = normName(a["app"] as? String ?? "")
      if noSend {
        done(["error": "Владелец сказал не отправлять. Жди команды «отправь»."]); return
      }
      guard let c = composed, Date().timeIntervalSince(c.at) < 600, !app.isEmpty,
            c.app.contains(app) || app.contains(c.app) else {
        Log.write("send: refused, nothing composed in \(app)")
        done(["error": "Отправлять нечего: ты не набирал текст в \(app) за последние 10 минут. Спроси владельца, что и кому отправить."])
        return
      }
      if let allow = sendAllow, !(lastChat.map { lc in allow.contains { normName($0) == normName(lc.name) } } ?? false) {
        Log.write("send: refused in test, chat \(lastChat?.name ?? "?") not allowed")
        done(["error": "В проверке отправлять можно только в разрешённые чаты."]); return
      }
      startSend(app: a["app"] as? String ?? "", to: a["recipient"] as? String ?? "", text: a["text"] as? String ?? "", done: done)
    case "stop_listening":
      done(["result": "ok"])
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { self.stopVoice("по команде") }
    default:
      done(["error": "нет такого инструмента"])
    }
  }

  private func thinking(_ t: String, _ s: String = "") {
    if orb.mode != .think { orb.setMode(.think) }
    caption(t, String(s.prefix(90)))
  }

  private func describe(_ d: [String: Any]) -> String {
    (try? JSONSerialization.data(withJSONObject: d)).flatMap { String(data: $0, encoding: .utf8) } ?? "\(d)"
  }

  // Янтарная строка «Отправка» на 3 секунды: Esc, клик по сфере или правый ⌥ отменяют.
  private func startSend(app: String, to: String, text: String, done: @escaping ([String: Any]) -> Void) {
    if sendTimer != nil { finishSend(cancelled: true) }
    sendDone = done
    sendCount = 3
    orb.setMode(.send)
    let body = text.isEmpty ? "" : "«\(text.prefix(60))» · "
    caption(L("Отправка", "Жіберу", "Sending") + ": \(to) · 3", "\(body)" + L("Esc — отменить", "Esc — болдырмау", "Esc to cancel"))
    sendTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self = self else { return }
      self.sendCount -= 1
      if self.sendCount > 0 { self.title.stringValue = L("Отправка", "Жіберу", "Sending") + ": \(to) · \(self.sendCount)"; return }
      self.sendTimer?.invalidate()
      self.sendTimer = nil
      pressReturn(in: app) { r in
        Log.write("send: \(app) → \(to): \(r)")
        if r["result"] != nil { self.composed = nil }
        let cb = self.sendDone
        self.sendDone = nil
        if self.active { self.orb.setMode(.listen) } else { self.orb.setMode(.idle) }
        cb?(r)
      }
    }
  }

  private func finishSend(cancelled: Bool) {
    sendTimer?.invalidate()
    sendTimer = nil
    let cb = sendDone
    sendDone = nil
    Log.write("send: cancelled")
    if active { orb.setMode(.listen); caption(L("Отправка отменена", "Жіберу тоқтатылды", "Sending cancelled"), "") } else { orb.setMode(.idle) }
    cb?(["result": "cancelled", "note": "Владелец отменил отправку. Ничего не делай и молчи."])
  }

  // Прогон сценариев: блоки через пустую строку, в блоке — команды по строкам; каждый блок — новая сессия.
  // «!allow Saved Messages, Test» — в какие чаты разрешено отправлять. Итог каждого блока — в журнал (строки SCN).
  private func runScript(_ path: String) {
    guard let txt = try? String(contentsOfFile: path, encoding: .utf8) else { Log.write("script: нет файла"); exit(1) }
    var blocks: [[String]] = [], cur: [String] = []
    for line in txt.components(separatedBy: "\n") {
      let l = line.trimmingCharacters(in: .whitespaces)
      if l.hasPrefix("!allow") {
        sendAllow = l.dropFirst(6).split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        continue
      }
      if l.isEmpty { if !cur.isEmpty { blocks.append(cur); cur = [] }; continue }
      if l.hasPrefix("#") { continue }
      cur.append(l)
    }
    if !cur.isEmpty { blocks.append(cur) }
    if sendAllow == nil { sendAllow = [] }
    textMode = true
    Log.write("script: \(blocks.count) блоков из \(path)")
    runBlock(blocks, 0)
  }

  private func runBlock(_ blocks: [[String]], _ bi: Int) {
    guard bi < blocks.count else { Log.write("script: готово"); Log.flush(); exit(0) }
    let cmds = blocks[bi]
    startVoice()
    var ci = 0
    var sentAt = Date(), sent = false, waitingSince = Date.distantFuture
    let t = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] tm in
      guard let self = self else { tm.invalidate(); return }
      guard self.live.isReady || (sent && !self.active) else {
        if Date().timeIntervalSince(sentAt) > 20 && !sent { Log.write("SCN \(bi + 1): нет подключения"); tm.invalidate(); self.stopVoice("script"); self.runBlock(blocks, bi + 1) }
        return
      }
      if !sent {
        self.cmdLog = []
        self.turnDone = false
        self.lastActivity = Date()
        sentAt = Date()
        self.noteHeard(cmds[ci])
        self.live.sendText(cmds[ci])
        sent = true
        waitingSince = Date.distantFuture
        return
      }
      let idle = (!self.toolBusy && self.toolQueue.isEmpty && self.sendTimer == nil) || !self.active
      let quietFor = Date().timeIntervalSince(self.lastActivity)
      // ход закончен и тихо 1,5 с — или модель вообще промолчала 6 с
      let quiet = (self.lastTurnEnd > sentAt && quietFor > 1.5) || quietFor > 6 || !self.active
      let timeout = Date().timeIntervalSince(sentAt) > 120
      if (idle && quiet) || timeout {
        if waitingSince == .distantFuture { waitingSince = Date() }
        let ms = Int(self.lastActivity.timeIntervalSince(sentAt) * 1000)
        let asked = self.lastAsked
        Log.write("SCN \(bi + 1).\(ci + 1) «\(cmds[ci])» → [\(self.cmdLog.joined(separator: ", "))]\(asked.isEmpty ? "" : " спросил: «\(asked)»") \(timeout ? "ТАЙМАУТ" : "за \(ms) мс")")
        self.lastAsked = ""
        ci += 1
        if ci < cmds.count { sent = false; return }
        tm.invalidate()
        self.logState(bi + 1)
        self.stopVoice("script")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.runBlock(blocks, bi + 1) }
      }
    }
    RunLoop.main.add(t, forMode: .common)
  }

  // Что получилось: приложение впереди, поле в фокусе и его текст. В чужих чатах набранное стирается.
  private func logState(_ n: Int) {
    guard let fa = NSWorkspace.shared.frontmostApplication else { return }
    let ax = AXUIElementCreateApplication(fa.processIdentifier)
    let f = AX.attr(ax, kAXFocusedUIElementAttribute).map { $0 as! AXUIElement }
    let v = f.flatMap { AX.attr($0, kAXValueAttribute) as? String }.map(AX.clean) ?? ""
    let app = AX.clean(fa.localizedName ?? "?")
    Log.write("STATE \(n): \(app) · чат \(lastChat?.name ?? "-") · поле \(f.map(AX.role) ?? "-") «\(v.prefix(120))»")
    let isMessenger = messengerApps.contains { normName(app).contains($0) }
    if isMessenger, !v.isEmpty, let f = f, ["AXTextArea", "AXTextField"].contains(AX.role(f)) {
      postKey(0, flags: .maskCommand); postKey(51)   // Cmd+A, Backspace: черновик в чате не оставляем
      Log.write("STATE \(n): черновик стёрт")
    }
  }

  // Проверка вида: по очереди все состояния, кадры в PNG, затем выход.
  private func runSnaps(_ dir: String) {
    var delay = 0.3
    for m in Mode.allCases {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [self] in
        orb.setMode(m)
        layout()
      }
      DispatchQueue.main.asyncAfter(deadline: .now() + delay + 2.4) { [self] in
        orb.snapPath = "\(dir)/notch-\(m.key).png"
      }
      delay += 2.8
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + delay + 0.6) { NSApp.terminate(nil) }
  }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
