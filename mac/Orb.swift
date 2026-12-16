// Сфера Джарвиса: геометрия, симуляция сигналов и отрисовка на Metal.
import AppKit
import MetalKit
import simd

struct Uniforms {
  var color: SIMD4<Float>   // rgb, свечение
  var brain: SIMD4<Float>   // rgb мозга
  var p1: SIMD4<Float>      // время, поворот, наклон, поворот мозга
  var p2: SIMD4<Float>      // уровень голоса, сила реакции, яркость оболочки, яркость мозга
  var p3: SIMD4<Float>      // режим, радиус px, ширина px, высота px
  var p4: SIMD4<Float>      // центр x, центр y, толщина линии, радиус свечения
}

enum Mode: Int, CaseIterable {
  case idle = 0, listen, think, speak, send
  var name: String { ["Ожидание", "Слушаю", "Думаю", "Говорю", "Отправляю"][rawValue] }
  var key: String { ["idle", "listen", "think", "speak", "send"][rawValue] }
}

struct Look {
  var col: SIMD3<Float>, glow: Float, spin: Float, brain: Float, shell: Float, rate: Float, amp: Float
  var mix: SIMD3<Float>   // доли сигналов: оболочка, мозг, аксоны
  var title: String, sub: String
}

func look(_ m: Mode) -> Look {
  switch m {
  // Покой: маленькая бледная белая сфера под чёлкой, почти без движения.
  case .idle:   return Look(col: SIMD3(225, 232, 245) / 255, glow: 0.10, spin: 0.05, brain: 0.10, shell: 0.22, rate: 0.6, amp: 0,
                            mix: SIMD3(0.6, 0.25, 0.15), title: "", sub: "")
  case .listen: return Look(col: SIMD3(80, 220, 255) / 255, glow: 0.85, spin: 0.22, brain: 0.55, shell: 0.78, rate: 8, amp: 1,
                            mix: SIMD3(0.25, 0.15, 0.6), title: L("Слушаю…", "Тыңдап тұрмын…", "Listening…"), sub: "")
  case .think:  return Look(col: SIMD3(160, 125, 255) / 255, glow: 0.75, spin: 0.55, brain: 1.0, shell: 0.45, rate: 45, amp: 0.12,
                            mix: SIMD3(0.1, 0.85, 0.05), title: L("Выполняю…", "Орындаудамын…", "Working…"), sub: "")
  case .speak:  return Look(col: SIMD3(110, 232, 205) / 255, glow: 1.0, spin: 0.30, brain: 0.80, shell: 0.90, rate: 18, amp: 1,
                            mix: SIMD3(0.45, 0.25, 0.3), title: L("Вопрос", "Сұрақ", "Question"), sub: "")
  case .send:   return Look(col: SIMD3(255, 182, 72) / 255, glow: 0.8, spin: 0.14, brain: 0.55, shell: 0.75, rate: 4, amp: 0.35,
                            mix: SIMD3(0.5, 0.3, 0.2), title: L("Отправка", "Жіберу", "Sending"), sub: L("Esc — отменить", "Esc — болдырмау", "Esc to cancel"))
  }
}

struct LCG {
  var s: UInt64
  mutating func next() -> Float {
    s = s &* 6364136223846793005 &+ 1442695040888963407
    return Float(s >> 40) / Float(1 << 24)
  }
}

final class Geometry {
  var base: [SIMD4<Float>] = []   // x, y, z, вид (0 оболочка, 1 мозг)
  var meta: [SIMD4<Float>] = []   // фаза, крупный узел
  var edges: [SIMD4<UInt32>] = [] // a, b, тип (0 оболочка, 1 мозг, 2 аксон)
  var adj: [[Int]] = []
  var byType: [[Int]] = [[], [], []]
  private var seen = Set<UInt64>()
  private var r = LCG(s: 20261216)

  init(shell shellN: Int = 620, hemisphere: Int = 400) {
    let ga = Float.pi * (3 - 5.0.squareRoot().f)
    for i in 0..<shellN {
      let y = 1 - 2 * (Float(i) + 0.5) / Float(shellN)
      let rr = max(0, 1 - y * y).squareRoot()
      let t = ga * Float(i)
      base.append(SIMD4(cos(t) * rr, y, sin(t) * rr, 0))
      meta.append(SIMD4(r.next() * 6.283, r.next() < 0.1 ? 1 : 0, 0, 0))
    }
    let brainStart = base.count
    ellipsoid(SIMD3(-0.115, 0.03, 0), SIMD3(0.2, 0.25, 0.37), hemisphere, -1)   // левое полушарие
    ellipsoid(SIMD3(0.115, 0.03, 0), SIMD3(0.2, 0.25, 0.37), hemisphere, 1)     // правое
    ellipsoid(SIMD3(0, -0.19, -0.26), SIMD3(0.17, 0.085, 0.11), 90, 0)          // мозжечок
    for i in 0..<10 {                                                            // ствол
      base.append(SIMD4(0, -0.17 - Float(i) * 0.024, -0.12 + Float(i) * 0.007, 1))
      meta.append(SIMD4(r.next() * 6.283, i == 9 ? 1 : 0, 0, 0))
    }
    knn(0, shellN, 4, 0, 0)
    knn(brainStart, base.count, 3, 0.1, 1)
    for _ in 0..<40 {   // аксоны: от мозга к оболочке
      let b = brainStart + Int(r.next() * Float(base.count - brainStart)) % (base.count - brainStart)
      let p = simd_normalize(SIMD3(base[b].x, base[b].y, base[b].z))
      var best = 0, bd = Float.greatestFiniteMagnitude
      for s in 0..<shellN {
        let d = simd_distance_squared(SIMD3(base[s].x, base[s].y, base[s].z), p)
        if d < bd { bd = d; best = s }
      }
      link(b, best, 2)
    }
    adj = Array(repeating: [], count: base.count)
    for (i, e) in edges.enumerated() {
      adj[Int(e.x)].append(i); adj[Int(e.y)].append(i)
      byType[Int(e.z)].append(i)
    }
  }

  private func ellipsoid(_ c: SIMD3<Float>, _ ax: SIMD3<Float>, _ n: Int, _ side: Float) {
    for _ in 0..<n {
      let u = r.next() * 2 - 1, t = r.next() * 6.283, rr = max(0, 1 - u * u).squareRoot()
      var dx = rr * cos(t), dy = u
      let dz = rr * sin(t)
      var wr: Float = 1, shrink: Float = 1
      if side != 0 {
        if dx * side < 0 { dx *= 0.28 }   // плоская внутренняя стенка
        if dy < 0 { dy *= 0.72 }           // приплюснутое основание
        // борозды и извилины
        wr = 1 + 0.06 * sin(9 * atan2(dz, dy) + side * 2) * sin(11 * dx + 6 * dy) + 0.03 * sin(23 * dz + 17 * dy)
        if dz > 0 { shrink = 1 - 0.12 * dz }
      } else {
        wr = 1 + 0.05 * sin(34 * dy)       // складки мозжечка
      }
      base.append(SIMD4(c.x + dx * ax.x * wr, c.y + dy * ax.y * wr * shrink, c.z + dz * ax.z * wr, 1))
      meta.append(SIMD4(r.next() * 6.283, r.next() < 0.08 ? 1 : 0, 0, 0))
    }
  }

  private func link(_ a: Int, _ b: Int, _ type: UInt32) {
    if a == b { return }
    let k = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
    if seen.contains(k) { return }
    seen.insert(k)
    edges.append(SIMD4(UInt32(a), UInt32(b), type, 0))
  }

  private func knn(_ from: Int, _ to: Int, _ k: Int, _ maxD: Float, _ type: UInt32) {
    for i in from..<to {
      let p = SIMD3(base[i].x, base[i].y, base[i].z)
      var best: [(Float, Int)] = []
      for j in from..<to where j != i {
        let d = simd_distance_squared(p, SIMD3(base[j].x, base[j].y, base[j].z))
        if best.count < k { best.append((d, j)); best.sort { $0.0 < $1.0 } }
        else if d < best[k - 1].0 { best[k - 1] = (d, j); best.sort { $0.0 < $1.0 } }
      }
      for (d, j) in best where maxD <= 0 || d < maxD * maxD { link(i, j, type) }
    }
  }
}

extension Double { var f: Float { Float(self) } }

final class Orb: NSObject, MTKViewDelegate {
  let device: MTLDevice
  let queue: MTLCommandQueue
  let g: Geometry
  private var projectPSO: MTLComputePipelineState!
  private var glowPSO: MTLRenderPipelineState!, edgePSO: MTLRenderPipelineState!
  private var nodePSO: MTLRenderPipelineState!, sigPSO: MTLRenderPipelineState!
  private var baseBuf: MTLBuffer!, metaBuf: MTLBuffer!, edgeBuf: MTLBuffer!, projBuf: MTLBuffer!
  private var actBuf: MTLBuffer!, sigBuf: MTLBuffer!
  private var act: [Float]
  private struct Sig { var e: Int; var dir: Int; var t: Float; var v: Float; var hop: Int }
  private var sigs: [Sig] = []
  private let maxSigs = 1500
  private var rng = LCG(s: 99)
  private let sem = DispatchSemaphore(value: 1)

  var onMode: ((Mode) -> Void)?
  private(set) var mode: Mode = .idle
  var demo = false
  var level: Float?          // настоящий уровень звука 0…1; nil — имитация для демо
  private var demoT: Float = 0, demoI = 0
  private let demoSeq: [(Mode, Float)] = [(.idle, 2.5), (.listen, 4.2), (.think, 3.6), (.send, 3.0), (.speak, 4.2)]

  private var col = SIMD3<Float>(90, 200, 255) / 255
  private var glow: Float = 0.35, spin: Float = 0.1, brain: Float = 0.4, shell: Float = 0.4, rate: Float = 2, amp: Float = 0
  private var T: Float = 0, yaw: Float = 0, lvl: Float = 0, spawnAcc: Float = 0
  private var last = CACurrentMediaTime()
  var radiusPt: Float = 46, targetRadiusPt: Float = 46
  var centerTopPt: Float = 60, targetCenterTopPt: Float = 60
  var snapPath: String?

  init?(view: MTKView) {
    guard let dev = view.device, let q = dev.makeCommandQueue() else { return nil }
    device = dev; queue = q
    let geo = Geometry()
    g = geo
    act = Array(repeating: 0, count: geo.base.count)
    super.init()
    do {
      let lib = try dev.makeLibrary(source: shaderSource, options: nil)
      projectPSO = try dev.makeComputePipelineState(function: lib.makeFunction(name: "project")!)
      glowPSO = try pso(lib, "glowVS", "glowFS", view.colorPixelFormat)
      edgePSO = try pso(lib, "edgeVS", "edgeFS", view.colorPixelFormat)
      nodePSO = try pso(lib, "nodeVS", "nodeFS", view.colorPixelFormat)
      sigPSO = try pso(lib, "sigVS", "sigFS", view.colorPixelFormat)
    } catch {
      FileHandle.standardError.write("Metal: \(error)\n".data(using: .utf8)!)
      return nil
    }
    baseBuf = dev.makeBuffer(bytes: g.base, length: g.base.count * 16, options: .storageModeShared)
    metaBuf = dev.makeBuffer(bytes: g.meta, length: g.meta.count * 16, options: .storageModeShared)
    edgeBuf = dev.makeBuffer(bytes: g.edges, length: g.edges.count * 16, options: .storageModeShared)
    projBuf = dev.makeBuffer(length: g.base.count * 16, options: .storageModePrivate)
    actBuf = dev.makeBuffer(length: g.base.count * 4, options: .storageModeShared)
    sigBuf = dev.makeBuffer(length: maxSigs * 16, options: .storageModeShared)
  }

  private func pso(_ lib: MTLLibrary, _ vs: String, _ fs: String, _ fmt: MTLPixelFormat) throws -> MTLRenderPipelineState {
    let d = MTLRenderPipelineDescriptor()
    d.vertexFunction = lib.makeFunction(name: vs)
    d.fragmentFunction = lib.makeFunction(name: fs)
    let c = d.colorAttachments[0]!
    c.pixelFormat = fmt
    c.isBlendingEnabled = true
    c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
    c.sourceRGBBlendFactor = .sourceAlpha; c.destinationRGBBlendFactor = .one   // свет складывается
    c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
    return try device.makeRenderPipelineState(descriptor: d)
  }

  func setMode(_ m: Mode, demo fromDemo: Bool = false) {
    if !fromDemo { demo = false }
    mode = m
    onMode?(m)
  }

  func startDemo() { demo = true; demoT = 0; demoI = 0; setMode(demoSeq[0].0, demo: true) }

  private func spawn(_ mix: SIMD3<Float>) {
    let x = rng.next()
    let type = x < mix.x ? 0 : x < mix.x + mix.y ? 1 : 2
    let list = g.byType[type]
    if list.isEmpty { return }
    let e = list[Int(rng.next() * Float(list.count)) % list.count]
    sigs.append(Sig(e: e, dir: rng.next() < 0.5 ? 1 : -1, t: 0, v: 1.6 + rng.next() * 2.0, hop: 0))
  }

  private func step(_ dtIn: Float) {
    let dt = min(0.05, max(0, dtIn))
    T += dt
    if demo {
      demoT += dt
      if demoT > demoSeq[demoI].1 { demoT = 0; demoI = (demoI + 1) % demoSeq.count; setMode(demoSeq[demoI].0, demo: true) }
    }
    let L = look(mode), k = 1 - exp(-dt * 3.2)
    col += (L.col - col) * k
    glow += (L.glow - glow) * k; spin += (L.spin - spin) * k; brain += (L.brain - brain) * k
    shell += (L.shell - shell) * k; rate += (L.rate - rate) * k; amp += (L.amp - amp) * k
    let kz = 1 - exp(-dt * 5)
    radiusPt += (targetRadiusPt - radiusPt) * kz
    centerTopPt += (targetCenterTopPt - centerTopPt) * kz

    // Уровень голоса: пока имитация речи (в приложении — микрофон и ответ модели)
    let syll = max(0, sin(T * 9.5) * 0.6 + sin(T * 4.1 + 1) * 0.5 + sin(T * 15.7) * 0.25)
    let phrase: Float = sin(T * 1.3) > -0.55 ? 1 : 0.15
    var target: Float = 0
    if let ext = level, !demo {
      target = mode == .listen || mode == .speak ? min(1, ext) : mode == .send ? min(1, ext) * 0.4 : 0
    } else {
    switch mode {
    case .speak: target = min(1, syll * phrase * 0.9 + 0.1)
    case .listen: target = min(1, syll * phrase)
    case .send: target = min(1, syll * phrase) * 0.4
    default: target = 0
    }
    }
    lvl += (target - lvl) * (1 - exp(-dt * 14))
    yaw += dt * spin

    let decay = exp(-dt * 3)
    for i in act.indices { act[i] *= decay }
    spawnAcc += dt * rate
    while spawnAcc > 1 { spawnAcc -= 1; spawn(L.mix) }
    var i = sigs.count - 1
    while i >= 0 {
      sigs[i].t += dt * sigs[i].v
      if sigs[i].t >= 1 {
        let s = sigs[i], e = g.edges[s.e]
        let to = Int(s.dir > 0 ? e.y : e.x)
        act[to] = 1
        let nb = g.adj[to]
        if s.hop < 6, !nb.isEmpty, rng.next() < (mode == .think ? 0.78 : 0.5) {
          let ne = nb[Int(rng.next() * Float(nb.count)) % nb.count]
          sigs[i] = Sig(e: ne, dir: Int(g.edges[ne].x) == to ? 1 : -1, t: 0, v: s.v, hop: s.hop + 1)
        } else {
          sigs[i] = sigs[sigs.count - 1]
          sigs.removeLast()
        }
      }
      i -= 1
    }
    if sigs.count > maxSigs { sigs.removeFirst(sigs.count - maxSigs) }
  }

  func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

  func draw(in view: MTKView) {
    let now = CACurrentMediaTime()
    step(Float(now - last))
    last = now
    guard sem.wait(timeout: .now() + 0.1) == .success else { return }
    guard let rpd = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
          let cb = queue.makeCommandBuffer() else { sem.signal(); return }
    let s = sem
    cb.addCompletedHandler { _ in s.signal() }

    _ = act.withUnsafeBytes { memcpy(actBuf.contents(), $0.baseAddress!, $0.count) }
    let sp = sigBuf.contents().bindMemory(to: SIMD4<Float>.self, capacity: maxSigs)
    for (k, sg) in sigs.enumerated() { sp[k] = SIMD4(Float(sg.e), sg.t, Float(sg.dir), 1) }

    let scale = Float(view.window?.backingScaleFactor ?? 2)
    let size = view.drawableSize
    let breath = 1 + 0.025 * sin(T * 1.6)
    let R = radiusPt * scale * breath * (1 + 0.05 * lvl * amp)
    let lw = max(1.0, R / 150)
    var u = Uniforms(
      color: SIMD4(col.x, col.y, col.z, glow),
      brain: SIMD4(min(col.x + 0.24, 1), min(col.y + 0.16, 1), 1, 0),
      p1: SIMD4(T, yaw, 0.32 + 0.06 * sin(T * 0.4), yaw * 0.55 + 0.5),
      p2: SIMD4(lvl, amp, shell, brain),
      p3: SIMD4(Float(mode.rawValue), R, Float(size.width), Float(size.height)),
      p4: SIMD4(Float(size.width) / 2, centerTopPt * scale, lw, R * (1.9 + 0.5 * lvl * amp)))
    var count = UInt32(g.base.count)

    if let ce = cb.makeComputeCommandEncoder() {
      ce.setComputePipelineState(projectPSO)
      ce.setBuffer(baseBuf, offset: 0, index: 0)
      ce.setBuffer(metaBuf, offset: 0, index: 1)
      ce.setBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 2)
      ce.setBuffer(projBuf, offset: 0, index: 3)
      ce.setBytes(&count, length: 4, index: 4)
      ce.dispatchThreads(MTLSize(width: g.base.count, height: 1, depth: 1),
                         threadsPerThreadgroup: MTLSize(width: min(64, projectPSO.maxTotalThreadsPerThreadgroup), height: 1, depth: 1))
      ce.endEncoding()
    }

    rpd.colorAttachments[0].loadAction = .clear
    rpd.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    if let re = cb.makeRenderCommandEncoder(descriptor: rpd) {
      re.setVertexBuffer(edgeBuf, offset: 0, index: 0)
      re.setVertexBuffer(projBuf, offset: 0, index: 1)
      re.setVertexBuffer(actBuf, offset: 0, index: 2)
      re.setVertexBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 3)
      re.setVertexBuffer(metaBuf, offset: 0, index: 4)
      re.setVertexBuffer(sigBuf, offset: 0, index: 5)
      re.setRenderPipelineState(glowPSO)
      re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
      re.setRenderPipelineState(edgePSO)
      re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: g.edges.count)
      re.setRenderPipelineState(nodePSO)
      re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: g.base.count)
      if !sigs.isEmpty {
        re.setRenderPipelineState(sigPSO)
        re.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6, instanceCount: sigs.count)
      }
      re.endEncoding()
    }

    if let path = snapPath, !view.framebufferOnly {
      snapPath = nil
      let w = Int(size.width), h = Int(size.height), tex = drawable.texture
      if let out = device.makeBuffer(length: w * h * 4, options: .storageModeShared), let blit = cb.makeBlitCommandEncoder() {
        blit.copy(from: tex, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                  sourceSize: MTLSize(width: w, height: h, depth: 1), to: out, destinationOffset: 0,
                  destinationBytesPerRow: w * 4, destinationBytesPerImage: w * h * 4)
        blit.endEncoding()
        cb.addCompletedHandler { _ in writePNG(out, w, h, path) }
      }
    }
    cb.present(drawable)
    cb.commit()
  }
}

// Снимок кадра поверх тёмного фона, для проверки без записи экрана.
func writePNG(_ buf: MTLBuffer, _ w: Int, _ h: Int, _ path: String) {
  let cs = CGColorSpaceCreateDeviceRGB()
  let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
  guard let src = CGContext(data: buf.contents(), width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: info.rawValue),
        let img = src.makeImage(),
        let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
  ctx.setFillColor(CGColor(red: 0.07, green: 0.09, blue: 0.13, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
  ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
  guard let flat = ctx.makeImage(), let png = NSBitmapImageRep(cgImage: flat).representation(using: .png, properties: [:]) else { return }
  try? png.write(to: URL(fileURLWithPath: path))
}
