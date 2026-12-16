// First launch: a greeting banner in three languages, then the Gemini key window and the permissions step.
// The same window opens later from the menu to change or delete the key and to recheck permissions.
import AppKit
import AVFoundation
import ApplicationServices

// Banner under the menu bar: «Сәлем! Қош келдіңіз» / «Привет! Добро пожаловать» / «Hi! Welcome».
final class WelcomeBanner {
  private var panel: NSPanel?

  func show(then next: @escaping () -> Void) {
    let screen = NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.main ?? NSScreen.screens[0]
    let w: CGFloat = 470, h: CGFloat = 128
    let f = screen.visibleFrame
    let p = NSPanel(contentRect: NSRect(x: f.midX - w / 2, y: f.maxY - h - 14, width: w, height: h),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    p.isOpaque = false
    p.backgroundColor = .clear
    p.level = .statusBar
    p.hasShadow = true
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    let v = NSView(frame: NSRect(x: 0, y: 0, width: w, height: h))
    v.wantsLayer = true
    v.layer?.cornerRadius = 26
    v.layer?.backgroundColor = NSColor(calibratedRed: 0.06, green: 0.07, blue: 0.11, alpha: 0.94).cgColor
    v.layer?.borderColor = NSColor(calibratedRed: 0.35, green: 0.75, blue: 1, alpha: 0.45).cgColor
    v.layer?.borderWidth = 1
    let orb = NSView(frame: NSRect(x: 26, y: h / 2 - 24, width: 48, height: 48))
    orb.wantsLayer = true
    let g = CAGradientLayer()
    g.type = .radial
    g.frame = orb.bounds
    g.colors = [NSColor(calibratedRed: 0.75, green: 0.95, blue: 1, alpha: 1).cgColor,
                NSColor(calibratedRed: 0.2, green: 0.55, blue: 1, alpha: 1).cgColor,
                NSColor(calibratedRed: 0.35, green: 0.2, blue: 0.9, alpha: 0.0).cgColor]
    g.startPoint = CGPoint(x: 0.5, y: 0.5)
    g.endPoint = CGPoint(x: 1, y: 1)
    orb.layer?.addSublayer(g)
    v.addSubview(orb)
    let lines = ["Сәлем! Қош келдіңіз", "Привет! Добро пожаловать", "Hi! Welcome"]
    var labels: [NSTextField] = []
    for (i, s) in lines.enumerated() {
      let l = NSTextField(labelWithString: s)
      l.font = .systemFont(ofSize: i == 0 ? 21 : 17, weight: i == 0 ? .bold : .semibold)
      l.textColor = i == 0 ? .white : NSColor(white: 1, alpha: 0.82)
      l.frame = NSRect(x: 92, y: h - 44 - CGFloat(i) * 30, width: w - 110, height: 28)
      l.alphaValue = 0
      v.addSubview(l)
      labels.append(l)
    }
    p.contentView = v
    p.alphaValue = 0
    p.orderFrontRegardless()
    panel = p
    NSAnimationContext.runAnimationGroup { $0.duration = 0.35; p.animator().alphaValue = 1 }
    for (i, l) in labels.enumerated() {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.25 + Double(i) * 0.45) {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.4; l.animator().alphaValue = 1 }
      }
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { next() }
    DispatchQueue.main.asyncAfter(deadline: .now() + 6.5) { [weak self] in self?.hide() }
  }

  // For README pictures: all lines visible at once.
  func showStatic() {
    show {}
    panel?.alphaValue = 1
    for v in panel?.contentView?.subviews ?? [] { v.alphaValue = 1 }
  }

  // README picture of the banner (rendered from its layer, needs no screen-recording permission).
  func snapshot(_ path: String) {
    guard let v = panel?.contentView, let layer = v.layer else { return }
    let scale: CGFloat = 2
    let w = Int(v.bounds.width * scale), h = Int(v.bounds.height * scale)
    guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
    ctx.scaleBy(x: scale, y: scale)
    layer.render(in: ctx)
    guard let img = ctx.makeImage() else { return }
    let rep = NSBitmapImageRep(cgImage: img)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
  }

  func hide() {
    guard let p = panel else { return }
    NSAnimationContext.runAnimationGroup({ $0.duration = 0.4; p.animator().alphaValue = 0 }) { p.orderOut(nil) }
    panel = nil
  }
}

final class SetupWindow: NSObject, NSWindowDelegate {
  enum Step { case key, permissions }
  var onKeyChanged: (() -> Void)?
  var onFinished: (() -> Void)?

  private var window: NSWindow!
  private var step = Step.key
  private var keyField: NSSecureTextField!
  private var status: NSTextField!
  private var checkButton: NSButton!
  private var spinner: NSProgressIndicator!
  private var micLine: NSTextField!, axLine: NSTextField!
  private var micButton: NSButton!, axButton: NSButton!
  private var poll: Timer?
  private var firstRun = false

  func open(_ s: Step, firstRun: Bool = false) {
    self.firstRun = firstRun
    if window == nil {
      window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 430), styleMask: [.titled, .closable],
                        backing: .buffered, defer: false)
      window.isReleasedWhenClosed = false
      window.delegate = self
      window.center()
      window.level = .floating
    }
    show(s)
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
    if s == .key { window.makeFirstResponder(keyField) }
  }

  var isOpen: Bool { window?.isVisible ?? false }

  private func show(_ s: Step) {
    step = s
    poll?.invalidate()
    let root = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 430))
    window.contentView = root
    switch s {
    case .key:
      window.title = L("Джарвис — ключ Gemini", "Джарвис — Gemini кілті", "Jarvis — Gemini key")
      buildKey(root)
    case .permissions:
      window.title = L("Джарвис — разрешения", "Джарвис — рұқсаттар", "Jarvis — permissions")
      buildPermissions(root)
    }
    fitHeight()
  }

  private func fitHeight() {
    guard let stack = window.contentView?.subviews.first else { return }
    window.contentView?.layoutSubtreeIfNeeded()
    let h = max(260, stack.fittingSize.height)
    var f = window.frame
    let newH = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 560, height: h)).height
    f.origin.y += f.height - newH
    f.size.height = newH
    window.setFrame(f, display: true)
  }

  // MARK: Key

  private func buildKey(_ root: NSView) {
    let has = KeyStore.read() != nil
    let stack = column(root)
    stack.addArrangedSubview(heading(has ? L("Ключ Gemini сохранён", "Gemini кілті сақталған", "Gemini key is saved")
                                         : L("Подключите Gemini", "Gemini-ді қосыңыз", "Connect Gemini")))
    stack.addArrangedSubview(text(L(
      "Джарвису нужен ваш личный ключ Gemini API. Его можно получить бесплатно: откройте Google AI Studio, войдите в Google-аккаунт, нажмите «Create API key» и вставьте ключ сюда (⌘V).",
      "Джарвиске жеке Gemini API кілті керек. Оны тегін алуға болады: Google AI Studio-ны ашып, Google аккаунтқа кіріңіз, «Create API key» батырмасын басып, кілтті осында қойыңыз (⌘V).",
      "Jarvis needs your own Gemini API key. It is free: open Google AI Studio, sign in with Google, click “Create API key” and paste the key here (⌘V).")))
    let link = NSButton(title: L("Получить ключ в Google AI Studio ↗", "Google AI Studio-да кілт алу ↗", "Get a key in Google AI Studio ↗"),
                        target: self, action: #selector(openKeyPage))
    link.isBordered = false
    link.attributedTitle = NSAttributedString(string: link.title, attributes: [
      .foregroundColor: NSColor.linkColor, .underlineStyle: NSUnderlineStyle.single.rawValue, .font: NSFont.systemFont(ofSize: 13, weight: .medium)])
    stack.addArrangedSubview(link)
    keyField = NSSecureTextField(string: "")
    keyField.placeholderString = has ? L("Новый ключ (чтобы заменить)", "Жаңа кілт (ауыстыру үшін)", "New key (to replace)") : "AIza…"
    keyField.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
    keyField.target = self
    keyField.action = #selector(fieldReturn)
    keyField.widthAnchor.constraint(equalToConstant: 500).isActive = true
    stack.addArrangedSubview(keyField)
    status = text("")
    status.textColor = .secondaryLabelColor
    stack.addArrangedSubview(status)
    stack.addArrangedSubview(small(L(
      "Ключ хранится только в Связке ключей этого Mac и уходит только в Google. Проверка делает один крошечный запрос (доли цента).",
      "Кілт тек осы Mac-тың Кілттер жинағында сақталады және тек Google-ға жіберіледі. Тексеру бір кішкентай сұраныс жасайды (центтің үлесі).",
      "The key is stored only in this Mac’s Keychain and is sent only to Google. The check makes one tiny request (a fraction of a cent).")))
    let row = NSStackView()
    row.orientation = .horizontal
    row.spacing = 10
    spinner = NSProgressIndicator()
    spinner.style = .spinning
    spinner.controlSize = .small
    spinner.isDisplayedWhenStopped = false
    checkButton = NSButton(title: L("Проверить и сохранить", "Тексеріп, сақтау", "Check and save"), target: self, action: #selector(checkKey))
    checkButton.keyEquivalent = "\r"
    checkButton.bezelStyle = .rounded
    let later = NSButton(title: has ? L("Закрыть", "Жабу", "Close") : L("Позже", "Кейін", "Later"), target: self, action: #selector(closeWindow))
    later.bezelStyle = .rounded
    row.addArrangedSubview(checkButton)
    row.addArrangedSubview(later)
    if has {
      let del = NSButton(title: L("Удалить ключ", "Кілтті жою", "Delete key"), target: self, action: #selector(deleteKey))
      del.bezelStyle = .rounded
      del.contentTintColor = .systemRed
      row.addArrangedSubview(del)
    }
    row.addArrangedSubview(spinner)
    stack.addArrangedSubview(row)
  }

  @objc private func openKeyPage() { NSWorkspace.shared.open(AppInfo.keyPage) }

  // Return in the field checks the key; losing focus with an empty field says nothing.
  @objc private func fieldReturn() {
    if !keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { checkKey() }
  }

  @objc private func checkKey() {
    let k = keyField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    if k.isEmpty {
      say(L("Вставьте ключ в поле выше.", "Кілтті жоғарыдағы өріске қойыңыз.", "Paste the key into the field above."), .systemOrange)
      return
    }
    checkButton.isEnabled = false
    spinner.startAnimation(nil)
    say(L("Проверяю ключ…", "Кілтті тексерудемін…", "Checking the key…"), .secondaryLabelColor)
    KeyCheck.check(k) { [weak self] r in
      guard let self = self else { return }
      self.spinner.stopAnimation(nil)
      self.checkButton.isEnabled = true
      Log.write("key check: \(r.isOK ? "ok" : "\(r)")")
      guard r.isOK else { self.say(r.message, .systemRed); return }
      guard KeyStore.save(k) else {
        self.say(L("Не удалось сохранить ключ в Связку ключей.", "Кілтті Кілттер жинағына сақтау мүмкін болмады.", "Could not save the key to Keychain."), .systemRed)
        return
      }
      self.keyField.stringValue = ""
      self.say(r.message, .systemGreen)
      self.onKeyChanged?()
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
        if Permissions.allGranted && !self.firstRun { self.closeWindow() } else { self.show(.permissions) }
      }
    }
  }

  @objc private func deleteKey() {
    let a = NSAlert()
    a.messageText = L("Удалить ключ Gemini?", "Gemini кілтін жою керек пе?", "Delete the Gemini key?")
    a.informativeText = L("Джарвис перестанет работать, пока вы не добавите ключ снова.",
                          "Кілтті қайта қоспайынша Джарвис жұмыс істемейді.",
                          "Jarvis will stop working until you add a key again.")
    a.addButton(withTitle: L("Удалить", "Жою", "Delete"))
    a.addButton(withTitle: L("Отмена", "Болдырмау", "Cancel"))
    a.alertStyle = .warning
    a.beginSheetModal(for: window) { [weak self] r in
      guard let self = self, r == .alertFirstButtonReturn else { return }
      KeyStore.delete()
      Log.write("key: deleted by user")
      self.onKeyChanged?()
      self.show(.key)
      self.say(L("Ключ удалён.", "Кілт жойылды.", "The key was deleted."), .secondaryLabelColor)
    }
  }

  // Checks: the key arrives on stdin (never on screen or in the log) and goes through the same button as a typed one.
  func tryKey(_ k: String) {
    keyField.stringValue = k
    checkKey()
  }

  // For README pictures and checks: show a message as after a failed check.
  func demoStatus(_ s: KeyStatus) { say(s.message, s.isOK ? .systemGreen : .systemRed) }

  private func say(_ s: String, _ c: NSColor) {
    status.stringValue = s
    status.textColor = c
    fitHeight()
  }

  // MARK: Permissions

  private func buildPermissions(_ root: NSView) {
    let stack = column(root)
    stack.addArrangedSubview(heading(L("Два разрешения — и готово", "Екі рұқсат — және дайын", "Two permissions and you’re done")))
    stack.addArrangedSubview(text(L(
      "macOS спросит разрешения один раз. Джарвис слушает только когда сфера активна, а управляет приложениями через Универсальный доступ.",
      "macOS рұқсатты бір рет сұрайды. Джарвис тек шар белсенді кезде тыңдайды, ал қолданбаларды Арнайы мүмкіндіктер арқылы басқарады.",
      "macOS asks once. Jarvis listens only while the orb is active and controls apps through Accessibility.")))
    micLine = text("")
    micButton = NSButton(title: L("Разрешить микрофон", "Микрофонға рұқсат беру", "Allow microphone"), target: self, action: #selector(askMic))
    stack.addArrangedSubview(permRow(micLine, micButton))
    axLine = text("")
    axButton = NSButton(title: L("Открыть настройки", "Баптауларды ашу", "Open Settings"), target: self, action: #selector(askAX))
    stack.addArrangedSubview(permRow(axLine, axButton))
    stack.addArrangedSubview(small(L(
      "В «Универсальном доступе» включите переключатель напротив Jarvis. Если его нет в списке — нажмите «+» и выберите Jarvis в «Программах».",
      "«Арнайы мүмкіндіктер» бөлімінде Jarvis жанындағы қосқышты қосыңыз. Тізімде болмаса — «+» басып, «Бағдарламалар» ішінен Jarvis-ті таңдаңыз.",
      "In Accessibility, turn on the switch next to Jarvis. If it isn’t listed, click “+” and pick Jarvis in Applications.")))
    let hot = text(L(
      "Горячая клавиша: коротко нажмите правый ⌥ Option — Джарвис слушает. Ещё раз — выключить. Esc отменяет отправку сообщения.\nПопробуйте: «открой Заметки».",
      "Жылдам перне: оң жақтағы ⌥ Option-ды қысқа басыңыз — Джарвис тыңдайды. Тағы бір рет — өшіру. Esc хабарлама жіберуді тоқтатады.\nБайқап көріңіз: «Заметкаларды аш».",
      "Hotkey: tap the right ⌥ Option key — Jarvis listens. Tap again to stop. Esc cancels sending a message.\nTry: “open Notes”."))
    hot.font = .systemFont(ofSize: 13, weight: .medium)
    stack.addArrangedSubview(hot)
    let done = NSButton(title: L("Готово", "Дайын", "Done"), target: self, action: #selector(closeWindow))
    done.keyEquivalent = "\r"
    done.bezelStyle = .rounded
    stack.addArrangedSubview(done)
    refreshPerms()
    poll = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refreshPerms() }
  }

  private func permRow(_ label: NSTextField, _ button: NSButton) -> NSView {
    let r = NSStackView()
    r.orientation = .horizontal
    r.spacing = 12
    button.bezelStyle = .rounded
    label.widthAnchor.constraint(equalToConstant: 330).isActive = true
    r.addArrangedSubview(label)
    r.addArrangedSubview(button)
    return r
  }

  private func refreshPerms() {
    let mic = Permissions.mic
    micLine.stringValue = (mic ? "✅ " : "🎙 ") + L("Микрофон", "Микрофон", "Microphone")
    micButton.isHidden = mic
    let ax = AXIsProcessTrusted()
    axLine.stringValue = (ax ? "✅ " : "⌨️ ") + L("Универсальный доступ (клавиша ⌥ и действия)", "Арнайы мүмкіндіктер (⌥ пернесі және әрекеттер)", "Accessibility (⌥ key and actions)")
    axButton.isHidden = ax
  }

  @objc private func askMic() {
    switch AVCaptureDevice.authorizationStatus(for: .audio) {
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .audio) { _ in DispatchQueue.main.async { self.refreshPerms() } }
    default:
      NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
    }
  }

  @objc private func askAX() {
    let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(opts)
    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
  }

  // MARK: Common

  @objc private func closeWindow() { window.close() }

  func windowWillClose(_ notification: Notification) {
    poll?.invalidate()
    poll = nil
    onFinished?()
  }

  private func column(_ root: NSView) -> NSStackView {
    let s = NSStackView()
    s.orientation = .vertical
    s.alignment = .leading
    s.spacing = 14
    s.edgeInsets = NSEdgeInsets(top: 26, left: 30, bottom: 26, right: 30)
    s.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(s)
    NSLayoutConstraint.activate([
      s.leadingAnchor.constraint(equalTo: root.leadingAnchor), s.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      s.topAnchor.constraint(equalTo: root.topAnchor),
    ])
    return s
  }

  private func heading(_ s: String) -> NSTextField {
    let l = NSTextField(labelWithString: s)
    l.font = .systemFont(ofSize: 20, weight: .bold)
    return l
  }

  private func text(_ s: String) -> NSTextField {
    let l = NSTextField(wrappingLabelWithString: s)
    l.font = .systemFont(ofSize: 13)
    l.preferredMaxLayoutWidth = 500
    l.widthAnchor.constraint(lessThanOrEqualToConstant: 500).isActive = true
    return l
  }

  private func small(_ s: String) -> NSTextField {
    let l = text(s)
    l.font = .systemFont(ofSize: 11)
    l.textColor = .secondaryLabelColor
    return l
  }
}

enum Permissions {
  static var mic: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
  static var allGranted: Bool { mic && AXIsProcessTrusted() }
}
