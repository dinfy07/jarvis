// Шейдеры сферы Джарвиса. Компилируются из строки при запуске, отдельный Metal toolchain не нужен.
let shaderSource = """
#include <metal_stdlib>
using namespace metal;

struct U { float4 color; float4 brain; float4 p1; float4 p2; float4 p3; float4 p4; };
// p1: время, поворот, наклон, поворот мозга
// p2: уровень голоса, сила реакции, яркость оболочки, яркость мозга
// p3: режим, радиус (px), ширина, высота
// p4: центр x, центр y, толщина линии, радиус свечения

// 3D simplex noise (Ashima Arts / Stefan Gustavson, MIT)
float3 mod289(float3 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
float4 mod289(float4 x) { return x - floor(x * (1.0 / 289.0)) * 289.0; }
float4 permute(float4 x) { return mod289(((x * 34.0) + 1.0) * x); }
float4 taylorInvSqrt(float4 r) { return 1.79284291400159 - 0.85373472095314 * r; }
float snoise(float3 v) {
  const float2 C = float2(1.0 / 6.0, 1.0 / 3.0);
  const float4 D = float4(0.0, 0.5, 1.0, 2.0);
  float3 i = floor(v + dot(v, C.yyy));
  float3 x0 = v - i + dot(i, C.xxx);
  float3 g = step(x0.yzx, x0.xyz);
  float3 l = 1.0 - g;
  float3 i1 = min(g.xyz, l.zxy);
  float3 i2 = max(g.xyz, l.zxy);
  float3 x1 = x0 - i1 + C.xxx;
  float3 x2 = x0 - i2 + C.yyy;
  float3 x3 = x0 - D.yyy;
  i = mod289(i);
  float4 p = permute(permute(permute(i.z + float4(0.0, i1.z, i2.z, 1.0))
                             + i.y + float4(0.0, i1.y, i2.y, 1.0))
                     + i.x + float4(0.0, i1.x, i2.x, 1.0));
  float n_ = 0.142857142857;
  float3 ns = n_ * D.wyz - D.xzx;
  float4 j = p - 49.0 * floor(p * ns.z * ns.z);
  float4 x_ = floor(j * ns.z);
  float4 y_ = floor(j - 7.0 * x_);
  float4 x = x_ * ns.x + ns.yyyy;
  float4 y = y_ * ns.x + ns.yyyy;
  float4 h = 1.0 - abs(x) - abs(y);
  float4 b0 = float4(x.xy, y.xy);
  float4 b1 = float4(x.zw, y.zw);
  float4 s0 = floor(b0) * 2.0 + 1.0;
  float4 s1 = floor(b1) * 2.0 + 1.0;
  float4 sh = -step(h, float4(0.0));
  float4 a0 = b0.xzyw + s0.xzyw * sh.xxyy;
  float4 a1 = b1.xzyw + s1.xzyw * sh.zzww;
  float3 p0 = float3(a0.xy, h.x);
  float3 p1 = float3(a0.zw, h.y);
  float3 p2 = float3(a1.xy, h.z);
  float3 p3 = float3(a1.zw, h.w);
  float4 norm = taylorInvSqrt(float4(dot(p0, p0), dot(p1, p1), dot(p2, p2), dot(p3, p3)));
  p0 *= norm.x; p1 *= norm.y; p2 *= norm.z; p3 *= norm.w;
  float4 m = max(0.6 - float4(dot(x0, x0), dot(x1, x1), dot(x2, x2), dot(x3, x3)), 0.0);
  m = m * m;
  return 42.0 * dot(m * m, float4(dot(p0, x0), dot(p1, x1), dot(p2, x2), dot(p3, x3)));
}

float3 rotY(float3 p, float a) { float c = cos(a), s = sin(a); return float3(p.x * c + p.z * s, p.y, -p.x * s + p.z * c); }
float3 rotX(float3 p, float a) { float c = cos(a), s = sin(a); return float3(p.x, p.y * c - p.z * s, p.y * s + p.z * c); }

// Режимы: 0 ожидание, 1 слушаю, 2 думаю, 3 говорю, 4 отправляю
kernel void project(device const float4* base [[buffer(0)]],
                    device const float4* meta [[buffer(1)]],
                    constant U& u [[buffer(2)]],
                    device float4* outp [[buffer(3)]],
                    constant uint& count [[buffer(4)]],
                    uint id [[thread_position_in_grid]]) {
  if (id >= count) return;
  float4 b = base[id];
  float ph = meta[id].x;
  float t = u.p1.x, lvl = u.p2.x, amp = u.p2.y, mode = u.p3.x;
  float3 p = b.xyz;
  float wave = 0.0;
  if (b.w < 0.5) {
    float3 n0 = normalize(p);
    // Дыхание: медленные выпуклости и впадины плывут по поверхности
    float breathe = snoise(n0 * 1.5 + float3(t * 0.21, t * 0.17, -t * 0.13));
    float fine = snoise(n0 * 4.0 + float3(-t * 0.40, t * 0.33, t * 0.27));
    float r = 1.0 + 0.06 * breathe + 0.02 * fine + 0.02 * sin(t * 1.7 + ph * 0.25);
    float3 v = rotX(rotY(p, u.p1.y), u.p1.z);
    float3 n = normalize(v);
    float a = acos(clamp(-n.z, -1.0, 1.0));   // 0 — точка, обращённая к зрителю
    if ((mode > 0.5 && mode < 1.5) || mode > 3.5) {
      r += amp * lvl * 0.17 * (0.5 + 0.5 * snoise(n0 * 3.2 + float3(t * 2.6)));
    } else if (mode > 2.5 && mode < 3.5) {
      float w1 = max(0.0, sin(t * 7.5 - a * 7.0));
      float w2 = sin(t * 12.0 - a * 14.0 + 1.3);
      r += amp * lvl * (0.11 * w1 * w1 + 0.03 * w2);
      wave = amp * lvl * w1 * w1;
    } else if (mode > 1.5 && mode < 2.5) {
      r += 0.025 * snoise(n0 * 6.0 + float3(t * 1.4));
    }
    p = v * r;
  } else {
    float s = 1.22 * (1.0 + 0.03 * u.p2.w * sin(t * 2.2));
    float3 q = p * s;
    if (mode > 1.5 && mode < 2.5) {
      q += 0.008 * float3(snoise(q * 9.0 + t), snoise(q * 9.0 + t + 17.0), snoise(q * 9.0 + t + 31.0));
    }
    p = rotX(rotY(q, u.p1.w), u.p1.z);
  }
  float per = 3.0 / (3.0 + p.z);
  float R = u.p3.y;
  float2 sp = float2(u.p4.x + p.x * R * per, u.p4.y - p.y * R * per);
  float depth = clamp((1.0 - p.z) * 0.5, 0.0, 1.0);
  outp[id] = float4(sp, depth, b.w + clamp(wave, 0.0, 0.95));
}

struct VOut { float4 pos [[position]]; float4 color; float2 uv; float a; float b; };
constant float2 quadV[6] = { float2(-1, -1), float2(1, -1), float2(-1, 1), float2(-1, 1), float2(1, -1), float2(1, 1) };
float2 toNDC(float2 px, constant U& u) { return float2(px.x / u.p3.z * 2.0 - 1.0, 1.0 - px.y / u.p3.w * 2.0); }

vertex VOut glowVS(uint vid [[vertex_id]], constant U& u [[buffer(3)]]) {
  float2 q = quadV[vid];
  VOut o;
  o.pos = float4(toNDC(u.p4.xy + q * u.p4.w, u), 0, 1);
  o.uv = q; o.color = u.color; o.a = 0; o.b = 0;
  return o;
}
fragment float4 glowFS(VOut i [[stage_in]]) {
  float d = length(i.uv);
  return float4(i.color.rgb, i.color.a * 0.30 * pow(max(0.0, 1.0 - d), 2.2));
}

vertex VOut edgeVS(uint vid [[vertex_id]], uint iid [[instance_id]],
                   device const uint4* edges [[buffer(0)]], device const float4* proj [[buffer(1)]],
                   device const float* act [[buffer(2)]], constant U& u [[buffer(3)]]) {
  uint4 e = edges[iid];
  float4 A = proj[e.x], B = proj[e.y];
  float2 q = quadV[vid];
  float2 d = B.xy - A.xy;
  float len = max(length(d), 0.001);
  float2 dir = d / len;
  float2 nr = float2(-dir.y, dir.x);
  float depth = (A.z + B.z) * 0.5;
  float lw = u.p4.z * (e.z == 1 ? 0.8 : 1.0) * (0.55 + 0.6 * depth);
  float hw = lw * 0.5 + 1.0;
  float2 px = (q.x < 0 ? A.xy : B.xy) + nr * q.y * hw;
  float ac = max(act[e.x], act[e.y]);
  float wave = (fract(A.w) + fract(B.w)) * 0.5;
  float alpha;
  float3 c;
  if (e.z == 0) { alpha = u.p2.z * (0.06 + 0.5 * depth * depth) + ac * 0.35 + wave * 0.55; c = u.color.rgb; }
  else if (e.z == 1) { alpha = u.p2.w * (0.08 + 0.42 * depth) + ac * 0.5; c = u.brain.rgb; }
  else { alpha = (0.04 + 0.1 * u.p2.w) * (0.4 + depth) + ac * 0.3; c = u.color.rgb; }
  VOut o;
  o.pos = float4(toNDC(px, u), 0, 1);
  o.color = float4(mix(c, float3(1.0), min(0.6, ac * 0.5 + wave * 0.4)), min(1.0, alpha));
  o.uv = float2(q.y * hw, lw * 0.5);
  o.a = 0; o.b = 0;
  return o;
}
fragment float4 edgeFS(VOut i [[stage_in]]) {
  float cov = clamp(i.uv.y + 0.5 - abs(i.uv.x), 0.0, 1.0);
  return float4(i.color.rgb, i.color.a * cov);
}

vertex VOut nodeVS(uint vid [[vertex_id]], uint iid [[instance_id]],
                   device const float4* proj [[buffer(1)]], device const float* act [[buffer(2)]],
                   constant U& u [[buffer(3)]], device const float4* meta [[buffer(4)]]) {
  float4 P = proj[iid];
  float4 m = meta[iid];
  float2 q = quadV[vid];
  float kind = floor(P.w), wave = fract(P.w);
  float d = P.z, ac = act[iid], t = u.p1.x;
  float baseA = kind > 0.5 ? u.p2.w : u.p2.z;
  float pulse = 0.6 + 0.4 * sin(m.x + t * (kind > 0.5 ? 3.0 : 2.0));
  float a = min(1.0, baseA * (0.2 + 0.8 * d) * pulse + ac + wave * 0.6);
  float r = u.p4.z * (m.y > 0.5 ? 1.9 : 1.1) * (0.6 + 0.6 * d) * (1.0 + ac * 1.2 + wave * 0.8);
  float halo = (m.y > 0.5 || ac > 0.3 || wave > 0.3) ? 1.0 : 0.0;
  float ext = r * (halo > 0.5 ? 3.4 : 1.0) + 1.0;
  VOut o;
  o.pos = float4(toNDC(P.xy + q * ext, u), 0, 1);
  float3 c = kind > 0.5 ? u.brain.rgb : u.color.rgb;
  o.color = float4(mix(c, float3(1.0), min(0.7, ac * 0.6 + wave * 0.4)), a);
  o.uv = q * ext; o.a = r; o.b = halo;
  return o;
}
fragment float4 nodeFS(VOut i [[stage_in]]) {
  float dist = length(i.uv);
  float core = clamp(i.a + 0.5 - dist, 0.0, 1.0);
  float h = i.b * 0.22 * exp(-pow(dist / (i.a * 1.6), 2.0));
  return float4(i.color.rgb, i.color.a * (core + h));
}

vertex VOut sigVS(uint vid [[vertex_id]], uint iid [[instance_id]],
                  device const uint4* edges [[buffer(0)]], device const float4* proj [[buffer(1)]],
                  constant U& u [[buffer(3)]], device const float4* sig [[buffer(5)]]) {
  float4 s = sig[iid];
  uint4 e = edges[uint(s.x)];
  uint fromI = s.z > 0 ? e.x : e.y;
  uint toI = s.z > 0 ? e.y : e.x;
  float4 A = proj[fromI], B = proj[toI];
  float2 c = mix(A.xy, B.xy, s.y);
  float d = mix(A.z, B.z, s.y);
  float r = u.p4.z * 1.5;
  float ext = r * 4.0;
  float2 q = quadV[vid];
  VOut o;
  o.pos = float4(toNDC(c + q * ext, u), 0, 1);
  o.uv = q * ext; o.a = r; o.b = 0.5 + 0.5 * d;
  o.color = float4(u.color.rgb, 1);
  return o;
}
fragment float4 sigFS(VOut i [[stage_in]]) {
  float dist = length(i.uv);
  float core = clamp(i.a + 0.5 - dist, 0.0, 1.0);
  float halo = 0.45 * exp(-pow(dist / (i.a * 1.8), 2.0));
  return float4(mix(i.color.rgb, float3(1.0), core), i.b * min(1.0, core + halo));
}
"""
