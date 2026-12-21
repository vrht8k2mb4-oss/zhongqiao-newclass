#include <flutter/runtime_effect.glsl>

// 参考 Kyant0/AndroidLiquidGlass (球面圆弧凸透镜 SDF 折射 + 角部棱镜色散) + Chris Banes Haze (极细晶体微噪点)
uniform vec2 u_size;
uniform float u_radius;     // 圆角半径（物理像素）
uniform float u_dark;       // 0.0 浅色 / 1.0 深色
uniform float u_refract;    // 边缘折射强度

uniform sampler2D u_texture_input;

out vec4 frag_color;

float sdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
  vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
  if (min(cornerCoord.x, cornerCoord.y) <= 0.0) {
    return max(cornerCoord.x, cornerCoord.y) - radius;
  }
  return length(cornerCoord) - radius;
}

vec2 gradSdRoundedRect(vec2 coord, vec2 halfSize, float radius) {
  vec2 cornerCoord = abs(coord) - (halfSize - vec2(radius));
  vec2 sgn = vec2(coord.x >= 0.0 ? 1.0 : -1.0, coord.y >= 0.0 ? 1.0 : -1.0);
  if (cornerCoord.x > 0.0 || cornerCoord.y > 0.0) {
    return sgn * normalize(max(cornerCoord, vec2(0.0)));
  }
  float blend = smoothstep(-1.0, 1.0, cornerCoord.x - cornerCoord.y);
  return sgn * normalize(vec2(blend, 1.0 - blend));
}

vec2 refractionGradient(vec2 coord, vec2 halfSize, float radius, float depth) {
  vec2 grad = gradSdRoundedRect(coord, halfSize, radius);
  if (depth > 0.0) {
    float centerLen = length(coord);
    if (centerLen > 0.0001) {
      grad += depth * (coord / centerLen);
    }
  }
  float gradLen = length(grad);
  if (gradLen <= 0.0001) return vec2(0.0);
  return grad / gradLen;
}

float circleMap(float x) {
  float cx = clamp(x, 0.0, 1.0);
  return 1.0 - sqrt(max(0.0, 1.0 - cx * cx));
}

float microGrain(vec2 p) {
  return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
}

void main() {
  vec2 fragCoord = FlutterFragCoord().xy;
  vec2 size = max(u_size, vec2(1.0));
  vec2 uv = fragCoord / size;

#ifdef IMPELLER_TARGET_OPENGLES
  uv.y = 1.0 - uv.y;
#endif

  vec2 halfSize = size * 0.5;
  vec2 centeredCoord = fragCoord - halfSize;
  float minHalf = min(halfSize.x, halfSize.y);
  float radius = min(max(u_radius, 2.0), minHalf);

  float sd = sdRoundedRect(centeredCoord, halfSize, radius);
  float refractionHeight = clamp(minHalf * 0.34, 22.0, 56.0);
  float refractionAmount = clamp(refractionHeight * 0.72 * u_refract, 0.0, 44.0);

  vec3 bg;
  float edgeT = 0.0;
  if (-sd >= refractionHeight || refractionAmount <= 0.01) {
    bg = texture(u_texture_input, clamp(uv, vec2(0.002), vec2(0.998))).rgb;
  } else {
    float clampedSd = min(sd, 0.0);
    edgeT = clamp(1.0 - (-clampedSd / refractionHeight), 0.0, 1.0);
    float d = circleMap(edgeT) * refractionAmount;
    float gradRadius = min(radius * 1.45, minHalf);
    vec2 grad = refractionGradient(centeredCoord, halfSize, gradRadius, 0.22);

    vec2 refractedUV = uv - (d * grad) / size;
    float cornerWeight = clamp(abs(centeredCoord.x * centeredCoord.y) / max(halfSize.x * halfSize.y, 1.0) * 1.65, 0.0, 1.0);
    float dispStrength = (0.14 + 0.28 * cornerWeight) * u_refract;
    vec2 dispUV = (d * grad * dispStrength) / size;

    vec2 uvR = clamp(refractedUV + dispUV, vec2(0.002), vec2(0.998));
    vec2 uvG = clamp(refractedUV,          vec2(0.002), vec2(0.998));
    vec2 uvB = clamp(refractedUV - dispUV, vec2(0.002), vec2(0.998));

    bg.r = texture(u_texture_input, uvR).r;
    bg.g = texture(u_texture_input, uvG).g;
    bg.b = texture(u_texture_input, uvB).b;
  }

  float luma = dot(bg, vec3(0.299, 0.587, 0.114));
  float satBoost = mix(1.48, 1.54, u_dark);
  bg = clamp(mix(vec3(luma), bg, satBoost), 0.0, 1.0);

  vec3 lightTint = vec3(0.965, 0.985, 1.0);
  vec3 darkTint  = vec3(0.08, 0.145, 0.255);
  vec3 tint = mix(lightTint, darkTint, u_dark);
  float baseAlpha = mix(0.22, 0.30, u_dark);
  vec3 color = mix(bg, tint, baseAlpha);

  float bevelShade = smoothstep(0.35, 0.88, edgeT) * (1.0 - smoothstep(0.90, 1.0, edgeT));
  color *= 1.0 - bevelShade * mix(0.045, 0.08, u_dark);

  float grain = microGrain(fragCoord) * mix(0.015, 0.020, u_dark);
  color = clamp(color + vec3(grain), 0.0, 1.0);

  frag_color = vec4(color, 1.0);
}
