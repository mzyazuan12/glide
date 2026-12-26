// How a Glide you build yourself draws its flat arrow. What Swift hands over is described
// in native/app/FigureStage.swift.
#include <metal_stdlib>
using namespace metal;

struct Vertex { packed_float3 p; packed_short4 n; uchar4 m; uchar4 e; uchar4 j; uchar4 w; packed_half2 t; };
struct Frame { float4x4 clip; float4 eye; float4 key; float4 more; };   // eye.w pixels per unit; more: time, dark ground, fade, -
struct Coat { float4 color[14]; float4 amount[6]; };
struct Draw { float4 a, b; };                                           // what differs between two draws of one figure

struct Drawn {
  float4 at [[position]];
  float3 world, normal, rest, restNormal;
  float4 marks, extra;
  float2 uv;
  float shade;
};

// ── Points ───────────────────────────────────────────────────────────────

vertex Drawn figure_vertex(uint id [[vertex_id]], const device Vertex *all [[buffer(0)]], constant Frame &frame [[buffer(1)]], constant float4 *rows [[buffer(4)]]) {
  const device Vertex &v = all[id];
  float4 w = float4(v.w) / 255;
  float4 r0 = 0, r1 = 0, r2 = 0;
  for (int i = 0; i < 4; i++) { int j = v.j[i] * 3; r0 += rows[j] * w[i]; r1 += rows[j + 1] * w[i]; r2 += rows[j + 2] * w[i]; }
  float3 p = float3(v.p), n = float3(short3(v.n[0], v.n[1], v.n[2])) / 32767;
  Drawn out;
  out.rest = p;
  out.restNormal = n;
  out.normal = normalize(float3(dot(r0.xyz, n), dot(r1.xyz, n), dot(r2.xyz, n)));
  out.world = float3(dot(r0, float4(p, 1)), dot(r1, float4(p, 1)), dot(r2, float4(p, 1)));
  out.marks = float4(v.m) / 255;
  out.extra = float4(v.e) / 255;
  out.shade = float(v.n[3]) / 32767;
  out.uv = float2(v.t);
  out.at = frame.clip * float4(out.world, 1);
  return out;
}

// ── The arrow ────────────────────────────────────────────────────────────
// color: 0 the arrow, 3 its edge. amount[1].z: how dim. draw.b.x: it is the edge

static float3 toScreen(float3 c) { c = saturate(c); return select(1.055 * pow(c, 1 / 2.4) - 0.055, c * 12.92, c <= 0.0031308); }
fragment float4 figure_glass(Drawn in [[stage_in]], constant Coat &coat [[buffer(2)]], constant Draw &draw [[buffer(3)]]) {
  float3 c = draw.b.x > 0.5 ? coat.color[3].rgb : coat.color[0].rgb;
  return float4(toScreen(c * (1 - coat.amount[1].z)), 1);
}

// ── The ground ───────────────────────────────────────────────────────────

struct Flat { float4 at [[position]]; float2 p; };
struct Pools { float4 clear; float4 pool[8]; }; // pool: x, z, radius, dark; clear.x: how many, clear.yz: stretched
vertex Flat ground_vertex(uint id [[vertex_id]], constant Frame &frame [[buffer(1)]], constant Draw &draw [[buffer(3)]]) {
  float2 q = float2(id & 1 ? 1 : -1, id & 2 ? 1 : -1) * draw.a.w;
  float3 p = draw.b.w > 0.5 ? float3(q + draw.a.xy, draw.a.z) : float3(q.x + draw.a.x, draw.a.y, q.y + draw.a.z);
  Flat out; out.p = draw.b.w > 0.5 ? p.xy : p.xz; out.at = frame.clip * float4(p, 1); return out;
}
fragment float4 ground_shadow(Flat in [[stage_in]], constant Pools &pools [[buffer(2)]], constant Frame &frame [[buffer(1)]]) {
  float clear = 1;
  for (int i = 0; i < int(pools.clear.x); i++) {
    float2 q = (in.p - pools.pool[i].xy) / pools.pool[i].z;
    q *= pools.clear.yz;
    float d = dot(q, q);
    clear *= 1 - pools.pool[i].w * exp(-d * 1.9) * smoothstep(3.2, 1.6, d);
  }
  return float4(0.02, 0.02, 0.05, 1) * (1 - clear) * frame.more.z;
}

// ── Rings and dots ───────────────────────────────────────────────────────

struct Bit { float4 place, color, more; }; // place: x, y, z, size; more: turned, kind, stretched, age (0 to 1)
struct Flown { float4 at [[position]]; float2 p; float4 color; float kind, age; };
vertex Flown bit_vertex(uint id [[vertex_id]], uint copy [[instance_id]], constant Bit *all [[buffer(0)]], constant Frame &frame [[buffer(1)]]) {
  Bit b = all[copy];
  float2 q = float2(id & 1 ? 1 : -1, id & 2 ? 1 : -1);
  float2 s = float2(q.x * (1 + b.more.z), q.y), c = float2(cos(b.more.x), sin(b.more.x));
  float2 e = float2(s.x * c.x - s.y * c.y, s.x * c.y + s.y * c.x) * b.place.w;
  Flown out;
  out.at = frame.clip * float4(b.place.xyz + float3(e, 0), 1);
  out.p = q; out.color = b.color; out.kind = b.more.y; out.age = b.more.w;
  return out;
}
fragment float4 bit_fragment(Flown in [[stage_in]]) {
  float r = length(in.p), px = fwidth(r) + 1e-4;
  float cover = int(in.kind + 0.5) == 3 ? smoothstep(px, -px, abs(r - 0.88) - 0.05) : smoothstep(px, -px, r - 0.8);
  cover *= in.color.a;
  return float4(toScreen(in.color.rgb) * cover, cover);
}
