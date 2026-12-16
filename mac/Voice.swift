// Jarvis voice: microphone and speaker (AVAudioEngine), Gemini Live session over WebSocket.
import AVFoundation
import Foundation

// Log: ~/Library/Logs/Jarvis/jarvis.log. Never contains the key or audio.
enum Log {
  private static let q = DispatchQueue(label: "jarvis.log")
  private static let url: URL = {
    let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(AppInfo.logFile)
    try? FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Keep the log small: start over after 2 MB.
    if let a = try? FileManager.default.attributesOfItem(atPath: u.path), (a[.size] as? Int ?? 0) > 2_000_000 { try? FileManager.default.removeItem(at: u) }
    return u
  }()
  static func flush() { q.sync {} }
  static func write(_ text: String) {
    let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
    q.async {
      guard let d = line.data(using: .utf8) else { return }
      if let h = try? FileHandle(forWritingTo: url) { h.seekToEndOfFile(); h.write(d); try? h.close() }
      else { try? d.write(to: url) }
    }
  }
}

// Микрофон 16 кГц моно Int16 → onMic; ответ модели 24 кГц моно Int16 → динамик.
final class AudioIO {
  private var engine = AVAudioEngine()
  private var player = AVAudioPlayerNode()
  private let outFmt = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
  private let micFmt = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
  private var converter: AVAudioConverter?
  private var queued = 0                 // буферов в очереди динамика (главный поток)
  private(set) var running = false
  private(set) var vp = false               // подавление эха включено
  private var convErrLogged = false
  private var statFrames = 0, statPeak: Float = 0, statAt = Date()
  // Смена микрофона/динамика (AirPods ушли к телефону или пришли к Mac) останавливает AVAudioEngine,
  // и сам он не запускается. Следим за уведомлением и за тишиной на входе и перезапускаем движок.
  private var cfgObserver: NSObjectProtocol?
  private var watchdog: Timer?
  private var restartWork: DispatchWorkItem?
  private var restartTries = 0
  private var silentRestarts = 0
  private let micLock = NSLock()
  private var lastMicAt = Date()           // последний кадр с микрофона (звуковой поток)
  private var micAge: TimeInterval { micLock.lock(); defer { micLock.unlock() }; return Date().timeIntervalSince(lastMicAt) }
  private func touchMic() { micLock.lock(); lastMicAt = Date(); micLock.unlock() }
  var onMic: ((Data, Float) -> Void)?     // звук и уровень, из звукового потока
  var onPlayLevel: ((Float) -> Void)?
  var onPlaybackIdle: (() -> Void)?

  // Apple echo cancellation fails on some Macs (−10875) and spoils input, so it is off by default:
  // пока Джарвис говорит, микрофон не отправляется. Включить: defaults write io.github.dinfy07.jarvis echoCancel -bool true
  func start() throws {
    if running { return }
    do { try startEngine(voiceProcessing: UserDefaults.standard.bool(forKey: "echoCancel")) }
    catch {
      Log.write("audio: с подавлением эха не запустилось (\(error.localizedDescription)), пробую без него")
      teardownEngine()
      try startEngine(voiceProcessing: false)
    }
    Log.write("audio: started, input \(engine.inputNode.outputFormat(forBus: 0)) [\(inputName())]")
    startWatchdog()
  }

  private func startEngine(voiceProcessing: Bool) throws {
    let input = engine.inputNode
    if voiceProcessing { try input.setVoiceProcessingEnabled(true) }   // подавление эха собственного голоса
    let inFmt = input.outputFormat(forBus: 0)
    guard inFmt.sampleRate > 0, let conv = AVAudioConverter(from: inFmt, to: micFmt) else {
      throw NSError(domain: "Jarvis", code: 1, userInfo: [NSLocalizedDescriptionKey: "Микрофон недоступен"])
    }
    conv.downmix = true                 // встроенный микрофон MacBook даёт 3 канала → сводим в моно
    converter = conv
    vp = voiceProcessing
    input.installTap(onBus: 0, bufferSize: 1600, format: inFmt) { [weak self] buf, _ in self?.convert(buf) }
    engine.attach(player)
    engine.connect(player, to: engine.mainMixerNode, format: outFmt)
    engine.prepare()
    try engine.start()
    player.play()
    running = true
    touchMic()
    cfgObserver = NotificationCenter.default.addObserver(
      forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
    ) { [weak self] _ in self?.scheduleRestart("сменилось звуковое устройство", delay: 0.3) }
  }

  private func teardownEngine() {
    if let o = cfgObserver { NotificationCenter.default.removeObserver(o); cfgObserver = nil }
    engine.inputNode.removeTap(onBus: 0)
    player.stop()
    engine.stop()
    if engine.attachedNodes.contains(player) { engine.detach(player) }
    engine = AVAudioEngine()          // чистый движок: берёт текущее устройство по умолчанию
    player = AVAudioPlayerNode()
  }

  // Несколько уведомлений приходят пачкой (вход и выход меняются по отдельности), поэтому ждём delay.
  private func scheduleRestart(_ why: String, delay: TimeInterval) {
    guard running else { return }
    restartWork?.cancel()
    let w = DispatchWorkItem { [weak self] in self?.restart(why) }
    restartWork = w
    DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
  }

  private func restart(_ why: String) {
    restartWork = nil
    guard running else { return }
    let hadQueue = queued > 0
    teardownEngine()
    queued = 0
    playEndsAt = .distantPast
    running = false
    do {
      try startEngine(voiceProcessing: vp)
      restartTries = 0
      Log.write("audio: \(why) → перезапуск, input \(engine.inputNode.outputFormat(forBus: 0)) [\(inputName())]")
    } catch {
      // Сразу после переключения Bluetooth вход бывает ещё «пустым» (0 Гц) — пробуем ещё.
      running = true
      restartTries += 1
      Log.write("audio: \(why) → перезапуск не удался (\(error.localizedDescription)), попытка \(restartTries)")
      scheduleRestart(why, delay: restartTries < 10 ? 0.5 : 5)
    }
    if hadQueue { onPlaybackIdle?() }
  }

  // Страховка: голос включён, а кадров с микрофона нет — перезапускаем движок.
  private func startWatchdog() {
    watchdog?.invalidate()
    silentRestarts = 0
    watchdog = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
      guard let self = self, self.running, self.restartWork == nil else { return }
      if self.micAge < 1 { self.silentRestarts = 0; return }
      let limit: TimeInterval = self.silentRestarts < 3 ? 2.5 : 15
      if self.micAge > limit {
        self.silentRestarts += 1
        self.restart("микрофон молчит \(Int(limit)) с")
      }
    }
  }

  // Микрофон macOS по умолчанию (для журнала): движок всегда берёт его.
  private func inputName() -> String {
    var dev = AudioDeviceID(0)
    var sz = UInt32(MemoryLayout<AudioDeviceID>.size)
    var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                          mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &sz, &dev) == noErr else { return "?" }
    addr.mSelector = kAudioObjectPropertyName
    var name: Unmanaged<CFString>?
    var nsz = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &nsz, &name) == noErr, let n = name?.takeRetainedValue() else { return "id \(dev)" }
    return n as String
  }

  func stop() {
    watchdog?.invalidate(); watchdog = nil
    restartWork?.cancel(); restartWork = nil
    restartTries = 0
    if !running { return }
    teardownEngine()
    queued = 0
    running = false
  }

  private func convert(_ buf: AVAudioPCMBuffer) {
    guard let conv = converter else { return }
    let cap = AVAudioFrameCount(Double(buf.frameLength) * micFmt.sampleRate / buf.format.sampleRate + 64)
    guard let out = AVAudioPCMBuffer(pcmFormat: micFmt, frameCapacity: cap) else { return }
    var fed = false
    var err: NSError?
    conv.convert(to: out, error: &err) { _, status in
      if fed { status.pointee = .noDataNow; return nil }
      fed = true
      status.pointee = .haveData
      return buf
    }
    if let e = err, !convErrLogged { convErrLogged = true; Log.write("audio: converter error \(e.localizedDescription)") }
    let n = Int(out.frameLength)
    guard n > 0, let p = out.int16ChannelData?[0] else { return }
    touchMic()
    var sum: Float = 0
    for i in 0..<n { let v = Float(p[i]) / 32768; sum += v * v }
    let rms = (sum / Float(n)).squareRoot()
    statFrames += n
    statPeak = max(statPeak, rms)
    if Date().timeIntervalSince(statAt) > 10 {   // раз в 10 с: идёт ли звук с микрофона
      Log.write("audio: mic \(statFrames) frames/10s, peak rms \(String(format: "%.3f", statPeak))")
      statFrames = 0; statPeak = 0; statAt = Date()
    }
    onMic?(Data(bytes: p, count: n * 2), rms)
  }

  // Вызывать на главном потоке.
  func play(_ pcm: Data) {
    guard running else { return }
    let n = pcm.count / 2
    guard n > 0, let b = AVAudioPCMBuffer(pcmFormat: outFmt, frameCapacity: AVAudioFrameCount(n)) else { return }
    b.frameLength = AVAudioFrameCount(n)
    let d = b.floatChannelData![0]
    var sum: Float = 0
    pcm.withUnsafeBytes { raw in
      let s = raw.bindMemory(to: Int16.self)
      for i in 0..<n { let v = Float(Int16(littleEndian: s[i])) / 32768; d[i] = v; sum += v * v }
    }
    let level = (sum / Float(n)).squareRoot()
    queued += 1
    playEndsAt = max(playEndsAt, Date()).addingTimeInterval(Double(n) / outFmt.sampleRate)
    player.scheduleBuffer(b) { [weak self] in
      DispatchQueue.main.async {
        guard let self = self else { return }
        self.onPlayLevel?(level)
        self.queued = max(0, self.queued - 1)
        if self.queued == 0 { self.onPlaybackIdle?() }
      }
    }
  }

  private var playEndsAt = Date.distantPast
  // Если динамик перестал сообщать о проигранных буферах (сменилось устройство и т. п.), не ждём вечно.
  var playing: Bool {
    if queued > 0 && Date() > playEndsAt.addingTimeInterval(1.5) {
      Log.write("audio: воспроизведение зависло (\(queued) в очереди, плеер \(player.isPlaying ? "играет" : "стоит")) — сбрасываю")
      queued = 0
      if !player.isPlaying { player.play() }
    }
    return queued > 0
  }

  func flushPlayback() {
    guard running else { return }
    player.stop()
    queued = 0
    player.play()
  }
}

// Одна сессия Gemini Live. Переподключается с handle при goAway и обрыве.
final class LiveSession: NSObject, URLSessionWebSocketDelegate {
  struct Call { let id: String; let name: String; let args: [String: Any] }

  var model = "models/" + AppInfo.liveModel
  var setupExtra: () -> [String: Any] = { [:] }   // systemInstruction, tools и прочее
  var onReady: (() -> Void)?
  var onAudio: ((Data) -> Void)?
  var onOutText: ((String) -> Void)?
  var onInText: ((String) -> Void)?
  var onTurnComplete: (() -> Void)?
  var onInterrupted: (() -> Void)?
  var onToolCall: (([Call]) -> Void)?
  var onToolCancel: (([String]) -> Void)?
  var onFail: ((String) -> Void)?

  private var key = ""
  private var urlSession: URLSession!
  private var task: URLSessionWebSocketTask?
  private var handle: String?
  private var ready = false
  private var wanted = false
  private var retries = 0
  private var buffered: [Data] = []        // звук до готовности сессии (до ~8 с)

  override init() {
    super.init()
    urlSession = URLSession(configuration: .default, delegate: self, delegateQueue: .main)
  }

  func start(key: String) {
    self.key = key
    wanted = true
    retries = 0
    handle = nil
    open()
  }

  func stop() {
    wanted = false
    ready = false
    buffered.removeAll()
    task?.cancel(with: .normalClosure, reason: nil)
    task = nil
  }

  private func open() {
    ready = false
    var c = URLComponents(string: "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent")!
    c.queryItems = [URLQueryItem(name: "key", value: key)]
    let t = urlSession.webSocketTask(with: c.url!)
    t.maximumMessageSize = 16 << 20
    task = t
    t.resume()
    var setup: [String: Any] = ["model": model]
    for (k, v) in setupExtra() { setup[k] = v }
    setup["sessionResumption"] = handle.map { ["handle": $0] } ?? [String: Any]()
    send(["setup": setup], on: t)
    receive(t)
    Log.write("live: connect \(model) resume=\(handle != nil)")
  }

  private func reconnect(_ why: String) {
    guard wanted else { return }
    retries += 1
    if retries > 4 { wanted = false; onFail?("Связь с Gemini потеряна: \(why)"); return }
    Log.write("live: reconnect (\(why)), try \(retries)")
    let old = task
    task = nil
    old?.cancel(with: .goingAway, reason: nil)
    DispatchQueue.main.asyncAfter(deadline: .now() + (retries > 1 ? 1.0 : 0.05)) { [weak self] in
      guard let self = self, self.wanted else { return }
      self.open()
    }
  }

  func sendAudio(_ pcm: Data) {
    guard wanted else { return }
    if !ready || task == nil {
      buffered.append(pcm)
      if buffered.count > 80 { buffered.removeFirst(buffered.count - 80) }
      return
    }
    sendRealtime(pcm)
  }

  private func sendRealtime(_ pcm: Data) {
    send(["realtimeInput": ["audio": ["data": pcm.base64EncodedString(), "mimeType": "audio/pcm;rate=16000"]]])
  }

  func sendText(_ text: String) { send(["realtimeInput": ["text": text]]) }
  // Local speech ended: the server can answer without waiting for more (silent audio is not streamed, it costs tokens).
  func sendAudioStreamEnd() { if ready { send(["realtimeInput": ["audioStreamEnd": true]]) } }
  var isReady: Bool { ready }

  func sendToolResponses(_ list: [[String: Any]]) {
    send(["toolResponse": ["functionResponses": list]])
  }

  private func send(_ obj: [String: Any], on t: URLSessionWebSocketTask? = nil) {
    guard let t = t ?? task, let d = try? JSONSerialization.data(withJSONObject: obj),
          let s = String(data: d, encoding: .utf8) else { return }
    t.send(.string(s)) { err in if let err = err { Log.write("live: send error \(err.localizedDescription)") } }
  }

  private func receive(_ t: URLSessionWebSocketTask) {
    t.receive { [weak self] result in
      guard let self = self, self.task === t else { return }
      switch result {
      case .failure(let err):
        let reason = t.closeReason.flatMap { String(data: $0, encoding: .utf8) } ?? ""
        Log.write("live: closed code=\(t.closeCode.rawValue) \(reason) \(err.localizedDescription)")
        if !self.ready && !reason.isEmpty && self.retries == 0 && self.handle == nil {
          self.wanted = false
          self.onFail?("Gemini отклонил подключение: \(reason)")
        } else {
          self.reconnect(reason.isEmpty ? err.localizedDescription : reason)
        }
      case .success(let msg):
        var data: Data?
        switch msg {
        case .data(let d): data = d
        case .string(let s): data = s.data(using: .utf8)
        @unknown default: break
        }
        if let d = data, let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] { self.handle(obj) }
        self.receive(t)
      }
    }
  }

  private func handle(_ m: [String: Any]) {
    if m["setupComplete"] != nil {
      ready = true
      retries = 0
      Log.write("live: ready")
      let pending = buffered
      buffered.removeAll()
      for p in pending { sendRealtime(p) }
      onReady?()
    }
    if let sc = m["serverContent"] as? [String: Any] {
      if let turn = sc["modelTurn"] as? [String: Any], let parts = turn["parts"] as? [[String: Any]] {
        for p in parts {
          if let inl = p["inlineData"] as? [String: Any], let b = inl["data"] as? String, let d = Data(base64Encoded: b) { onAudio?(d) }
        }
      }
      if let t = (sc["outputTranscription"] as? [String: Any])?["text"] as? String, !t.isEmpty { onOutText?(t) }
      if let t = (sc["inputTranscription"] as? [String: Any])?["text"] as? String, !t.isEmpty { onInText?(t) }
      if sc["interrupted"] as? Bool == true { onInterrupted?() }
      if sc["turnComplete"] as? Bool == true { onTurnComplete?() }
    }
    if let tc = m["toolCall"] as? [String: Any], let fcs = tc["functionCalls"] as? [[String: Any]] {
      let calls = fcs.compactMap { f -> Call? in
        guard let name = f["name"] as? String else { return nil }
        return Call(id: f["id"] as? String ?? "", name: name, args: f["args"] as? [String: Any] ?? [:])
      }
      onToolCall?(calls)
    }
    if let c = m["toolCallCancellation"] as? [String: Any], let ids = c["ids"] as? [String] { onToolCancel?(ids) }
    if let u = m["sessionResumptionUpdate"] as? [String: Any], u["resumable"] as? Bool == true,
       let h = u["newHandle"] as? String, !h.isEmpty { handle = h }
    if let g = m["goAway"] as? [String: Any] {
      Log.write("live: goAway \(g["timeLeft"] ?? "")")
      reconnect("goAway")
    }
  }
}
