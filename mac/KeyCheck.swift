// Checks a Gemini API key with real, nearly free requests and explains the error in plain words.
import Foundation

enum KeyStatus: Equatable {
  case ok, invalid, noAccess(String), quota, region, network, server(String)

  var message: String {
    switch self {
    case .ok:
      return L("Ключ работает ✓", "Кілт жұмыс істейді ✓", "The key works ✓")
    case .invalid:
      return L("Неверный ключ. Скопируйте его заново в Google AI Studio целиком (начинается с «AIza»).",
               "Кілт қате. Google AI Studio-дан қайта толық көшіріңіз («AIza» деп басталады).",
               "Invalid key. Copy it again from Google AI Studio in full (it starts with “AIza”).")
    case .noAccess(let detail):
      return L("Нет доступа: для этого ключа не включён Gemini API или модель недоступна. Создайте ключ в Google AI Studio заново.",
               "Рұқсат жоқ: бұл кілтке Gemini API қосылмаған немесе модель қолжетімсіз. Google AI Studio-да жаңа кілт жасаңыз.",
               "No access: Gemini API is not enabled for this key or the model is unavailable. Create a new key in Google AI Studio.")
        + (detail.isEmpty ? "" : "\n(\(detail.prefix(140)))")
    case .quota:
      return L("Закончилась квота или деньги на счёте Google. Подождите (бесплатный лимит обновляется) или пополните баланс в AI Studio.",
               "Квота немесе Google шотындағы ақша бітті. Күтіңіз (тегін лимит жаңарады) немесе AI Studio-да балансты толтырыңыз.",
               "Quota or Google billing balance is used up. Wait (the free limit resets) or add billing in AI Studio.")
    case .region:
      return L("Gemini API недоступен в вашей стране или регионе.",
               "Gemini API сіздің еліңізде немесе аймағыңызда қолжетімсіз.",
               "Gemini API is not available in your country or region.")
    case .network:
      return L("Нет сети или Google не отвечает. Проверьте интернет и попробуйте снова.",
               "Желі жоқ немесе Google жауап бермейді. Интернетті тексеріп, қайталаңыз.",
               "No network or Google is not responding. Check the internet and try again.")
    case .server(let detail):
      return L("Gemini временно не отвечает, попробуйте через минуту.",
               "Gemini уақытша жауап бермейді, бір минуттан соң қайталаңыз.",
               "Gemini is temporarily unavailable, try again in a minute.")
        + (detail.isEmpty ? "" : "\n(\(detail.prefix(140)))")
    }
  }

  var isOK: Bool { self == .ok }
}

enum KeyCheck {
  // Pure: what an HTTP answer or a transport error means for the user.
  static func classify(status: Int, body: Data?, error: Error?) -> KeyStatus {
    if let e = error as? URLError {
      switch e.code {
      case .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut,
           .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed, .cannotLoadFromNetwork:
        return .network
      default: return .network
      }
    }
    if error != nil { return .network }
    if (200..<300).contains(status) { return .ok }
    var message = "", reason = "", st = ""
    if let b = body, let o = (try? JSONSerialization.jsonObject(with: b)) as? [String: Any], let err = o["error"] as? [String: Any] {
      message = err["message"] as? String ?? ""
      st = err["status"] as? String ?? ""
      for d in err["details"] as? [[String: Any]] ?? [] { if let r = d["reason"] as? String { reason = r } }
    }
    let m = message.lowercased()
    if reason == "API_KEY_INVALID" || m.contains("api key not valid") || m.contains("api key expired") || m.contains("invalid api key") {
      return .invalid
    }
    if m.contains("location is not supported") || m.contains("not available in your country") || m.contains("region") && st == "FAILED_PRECONDITION" {
      return .region
    }
    if status == 429 || status == 402 || st == "RESOURCE_EXHAUSTED" || m.contains("quota") || m.contains("billing")
        || m.contains("credit") || m.contains("prepay") {
      return .quota
    }
    if status == 401 || status == 403 || status == 404 || st == "PERMISSION_DENIED" || reason == "SERVICE_DISABLED"
        || reason == "API_KEY_SERVICE_BLOCKED" {
      return .noAccess(message)
    }
    if status == 400 { return .invalid }
    return .server(message.isEmpty ? "HTTP \(status)" : message)
  }

  // 1) model info for the voice model: free, checks key, API and model access;
  // 2) one-token answer from the executor model: checks quota and billing (costs a fraction of a cent).
  static func check(_ key: String, done: @escaping (KeyStatus) -> Void) {
    let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !k.isEmpty, !k.contains(" ") else { DispatchQueue.main.async { done(.invalid) }; return }
    let base = "https://generativelanguage.googleapis.com/v1beta/models/"
    var r1 = URLRequest(url: URL(string: base + liveModelName())!)
    r1.timeoutInterval = 15
    r1.setValue(k, forHTTPHeaderField: "x-goog-api-key")
    send(r1) { s1 in
      guard s1 == .ok else { done(s1); return }
      var r2 = URLRequest(url: URL(string: base + AppInfo.executorModel + ":generateContent")!)
      r2.httpMethod = "POST"
      r2.timeoutInterval = 20
      r2.setValue(k, forHTTPHeaderField: "x-goog-api-key")
      r2.setValue("application/json", forHTTPHeaderField: "Content-Type")
      r2.httpBody = try? JSONSerialization.data(withJSONObject: [
        "contents": [["parts": [["text": "Hi"]]]],
        "generationConfig": ["maxOutputTokens": 1, "thinkingConfig": ["thinkingLevel": "minimal"]],
      ])
      send(r2, done)
    }
  }

  static func liveModelName() -> String {
    let m = UserDefaults.standard.string(forKey: "model") ?? AppInfo.liveModel
    return m.hasPrefix("models/") ? String(m.dropFirst(7)) : m
  }

  private static func send(_ r: URLRequest, _ done: @escaping (KeyStatus) -> Void) {
    let cfg = URLSessionConfiguration.ephemeral
    cfg.waitsForConnectivity = false
    URLSession(configuration: cfg).dataTask(with: r) { d, resp, err in
      let s = classify(status: (resp as? HTTPURLResponse)?.statusCode ?? 0, body: d, error: err)
      if case .server = s, let d = d { Log.write("key check: \(String(data: d.prefix(300), encoding: .utf8) ?? "")") }
      DispatchQueue.main.async { done(s) }
    }.resume()
  }

  // --self-test: classification of typical Gemini answers, without network.
  static func selfTest() -> Bool {
    func body(_ code: Int, _ status: String, _ msg: String, _ reason: String = "") -> Data {
      var e: [String: Any] = ["code": code, "status": status, "message": msg]
      if !reason.isEmpty { e["details"] = [["@type": "type.googleapis.com/google.rpc.ErrorInfo", "reason": reason]] }
      return try! JSONSerialization.data(withJSONObject: ["error": e])
    }
    let cases: [(String, KeyStatus, KeyStatus)] = [
      ("ok", classify(status: 200, body: Data("{}".utf8), error: nil), .ok),
      ("invalid", classify(status: 400, body: body(400, "INVALID_ARGUMENT", "API key not valid. Please pass a valid API key.", "API_KEY_INVALID"), error: nil), .invalid),
      ("disabled", classify(status: 403, body: body(403, "PERMISSION_DENIED", "Generative Language API has not been used in project 1 before or it is disabled.", "SERVICE_DISABLED"), error: nil),
       .noAccess("Generative Language API has not been used in project 1 before or it is disabled.")),
      ("quota", classify(status: 429, body: body(429, "RESOURCE_EXHAUSTED", "You exceeded your current quota, please check your plan and billing details."), error: nil), .quota),
      ("region", classify(status: 400, body: body(400, "FAILED_PRECONDITION", "User location is not supported for the API use."), error: nil), .region),
      ("offline", classify(status: 0, body: nil, error: URLError(.notConnectedToInternet)), .network),
      ("timeout", classify(status: 0, body: nil, error: URLError(.timedOut)), .network),
      ("server", classify(status: 503, body: body(503, "UNAVAILABLE", "The model is overloaded."), error: nil), .server("The model is overloaded.")),
    ]
    var ok = true
    for (name, got, want) in cases {
      let pass = got == want
      ok = ok && pass
      print("\(pass ? "PASS" : "FAIL") \(name): \(got)")
    }
    return ok
  }
}
