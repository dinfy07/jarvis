// Speech gate: only speech (plus a short lead-in and tail) is streamed to Gemini, because silence is billed too.
// Login item: start Jarvis when the user logs in.
import Foundation
import ServiceManagement

final class SpeechGate {
  private var floor: Float = 0.004          // background noise level, adapts slowly
  private var open = false
  private var lastLoud: TimeInterval = 0
  private var preroll: [Data] = []
  private let minLevel: Float = 0.006       // room noise ≈0.001–0.005, speech ≈0.02–0.25 (MacBook mic)
  private let tail: TimeInterval = 1.2       // keep streaming this long after speech, the server needs the pause
  private let prerollChunks = 16             // ≈0.5 s before the first loud chunk

  struct Out { var send: [Data] = []; var opened = false; var ended = false }

  func reset() { open = false; preroll.removeAll(); lastLoud = 0 }

  func feed(_ pcm: Data, rms: Float, now: TimeInterval) -> Out {
    var o = Out()
    if UserDefaults.standard.bool(forKey: "streamSilence") { o.send = [pcm]; return o }   // old behaviour, costs more
    let loud = rms > max(minLevel, floor * 2.5)
    if !loud && !open { floor = min(0.03, floor * 0.98 + rms * 0.02) }
    if loud {
      lastLoud = now
      if !open {
        open = true
        o.opened = true
        o.send = preroll
        preroll.removeAll()
      }
      o.send.append(pcm)
    } else if open {
      o.send.append(pcm)
      if now - lastLoud > tail { open = false; o.ended = true }
    } else {
      preroll.append(pcm)
      if preroll.count > prerollChunks { preroll.removeFirst(preroll.count - prerollChunks) }
    }
    return o
  }

  static func selfTest() -> Bool {
    let g = SpeechGate()
    let chunk = Data(count: 1066)
    var t: TimeInterval = 0, sent = 0, opened = 0, ended = 0
    func step(_ rms: Float, _ n: Int) { for _ in 0..<n { let o = g.feed(chunk, rms: rms, now: t); sent += o.send.count; opened += o.opened ? 1 : 0; ended += o.ended ? 1 : 0; t += 0.033 } }
    step(0.002, 300)                // 10 s of room noise: nothing is sent
    let silentSent = sent
    step(0.05, 60)                  // 2 s of speech
    step(0.002, 90)                 // 3 s of silence: tail, then end
    let ok = silentSent == 0 && opened == 1 && ended == 1 && sent > 60 && sent < 60 + 16 + 45
    print("\(ok ? "PASS" : "FAIL") speech gate: silent \(silentSent), sent \(sent), opened \(opened), ended \(ended)")
    return ok
  }
}

enum LoginItem {
  static var enabled: Bool { SMAppService.mainApp.status == .enabled }
  static func set(_ on: Bool) {
    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
    catch { Log.write("login item: \(error.localizedDescription)") }
  }
}
