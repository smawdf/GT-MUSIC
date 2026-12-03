#version 460 core
#include <flutter/runtime_effect.glsl>

// Apple Music 风格的「多层弥散流体」背景（1 个全屏矩形，片元着色器驱动）。
//
// 相比旧版「6 趟糊平小图 + 2 层双减速旋转」的核心升级：
//   1. 修正双重减速：Dart 侧默认按 kMeshFlowSpeed = 0.25 推进 uTime，
//      这里先换算回真实秒数 t = uTime * 4.0，再按 15~30 秒级周期编排流动，
//      既保住 kMeshFlowSpeed 常量契约，又让流动肉眼清晰可见；
//   2. 纵横比校正：在各向同性坐标系里做漩涡与旋转，竖屏下色团不再被硬拉长；
//   3. 双漩涡局部扭曲（Twist / Swirl）：两个游走的偏心中心按高斯衰减施加
//      局部旋转，C∞ 光滑无折痕，让色块像水彩/极光一样缓慢拉丝聚散；
//   4. 4 层独立封面副本 + 片元内 4-tap 菱形软采样：CPU 侧只轻模糊保住色团
//      反差，GPU 侧让 4 层以不同缩放、偏心轨道、反向角速度交错游动，再通过
//      有界 Screen 叠加高光呼吸层，既通透有层次又压得住白色歌词；
//   5. 仅 1 个全屏矩形 + 小纹理缓存命中的采样，30fps 下 GPU 开销极低。
//
// uniform 顺序（Dart 侧 setFloat 的下标）：
//   0,1 = uSize（逻辑像素）
//   2   = uTime（已乘 flowSpeed；默认 flowSpeed=0.25，故 t = uTime * 4.0 为秒）
//   3   = uBrightness（1.25 上下，按封面平均亮度自适应压暗）
// sampler 0 = uTexture（32x32 轻模糊保留反差的封面色浆）

uniform vec2 uSize;
uniform float uTime;
uniform float uBrightness;
uniform sampler2D uTexture;

out vec4 fragColor;

// 镜像折叠：UV 越界时折回来，避免边缘像素拉伸成硬线。
vec2 mirrorUV(vec2 uv) {
    vec2 m = mod(uv, 2.0);
    return mix(m, 2.0 - m, step(1.0, m));
}

vec2 rotate(vec2 p, float a) {
    float c = cos(a);
    float s = sin(a);
    return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

// 局部高斯衰减漩涡扭曲：距离中心越近扭转越强，边缘自然归零，绝不打结。
vec2 swirl(vec2 p, vec2 center, float radius, float strength) {
    vec2 d = p - center;
    float r2 = dot(d, d);
    float falloff = exp(-r2 / max(radius * radius, 0.0001));
    return center + rotate(d, strength * falloff);
}

// 4-tap 菱形软采样：把保留了色块对比的 32x32 色浆在片元内融化成奶油状云团。
vec3 sampleCloud(vec2 uv, float spread) {
    vec3 c = texture(uTexture, mirrorUV(uv + vec2(spread, 0.0))).rgb;
    c += texture(uTexture, mirrorUV(uv + vec2(-spread, 0.0))).rgb;
    c += texture(uTexture, mirrorUV(uv + vec2(0.0, spread))).rgb;
    c += texture(uTexture, mirrorUV(uv + vec2(0.0, -spread))).rgb;
    return c * 0.25;
}

float luma(vec3 c) {
    return dot(c, vec3(0.299, 0.587, 0.114));
}

void main() {
    vec2 size = max(uSize, vec2(1.0));
    vec2 uv = FlutterFragCoord().xy / size;

    // uTime 由 Dart 侧按 flowSpeed(默认 0.25) 累加；乘 4.0 还原为近似真实秒数。
    float t = uTime * 4.0;

    // 各向同性中心坐标：短边归一化到 [-0.5, 0.5]，避免竖屏把色团拉成细长条。
    float minSide = min(size.x, size.y);
    vec2 p = (FlutterFragCoord().xy - size * 0.5) / max(minSide, 1.0);

    // ① 两个缓慢游走的偏心漩涡，制造有机流体拉伸（Apple Music Twist 质感）。
    vec2 c1 = vec2(0.28 * sin(t * 0.23), 0.36 * cos(t * 0.19));
    vec2 c2 = vec2(-0.30 * cos(t * 0.17 + 1.2), -0.34 * sin(t * 0.25 + 0.7));
    float s1 = 1.25 * sin(t * 0.21) + 0.45;
    float s2 = -1.15 * cos(t * 0.18 + 0.4) - 0.40;

    vec2 pSwirlA = swirl(swirl(p, c1, 0.62, s1), c2, 0.56, s2);
    vec2 pSwirlB = swirl(swirl(p, c2, 0.60, -s2 * 0.9), c1, 0.54, -s1 * 0.85);

    // ② 四层独立变换的封面副本（不同缩放、偏心轨道、反向角速度）。
    // Layer 0：放大基底氛围层，慢速顺时针铺底。
    vec2 uv0 = rotate(p * 0.66, t * 0.12) + 0.5
        + vec2(0.06 * sin(t * 0.13), 0.06 * cos(t * 0.11));

    // Layer 1：主流动色团，偏心绕行 + 逆时针自转。
    vec2 uv1 = rotate(pSwirlA * 0.84, -t * 0.24) + 0.5
        + vec2(0.14 * cos(t * 0.18), 0.16 * sin(t * 0.15));

    // Layer 2：次色撞色丝带，反向轨道 + 较快顺时针游走。
    vec2 uv2 = rotate(pSwirlB * 1.02, t * 0.31) + 0.5
        + vec2(-0.16 * sin(t * 0.22 + 1.1), 0.15 * cos(t * 0.19 + 0.6));

    // Layer 3：高光呼吸云团，局部漂移叠加通透光感。
    vec2 uv3 = rotate(pSwirlA * 0.78 + vec2(0.08 * sin(t * 0.16), -0.10 * cos(t * 0.14)), -t * 0.19) + 0.5;

    vec3 col0 = sampleCloud(uv0, 0.13);
    vec3 col1 = sampleCloud(uv1, 0.095);
    vec3 col2 = sampleCloud(uv2, 0.085);
    vec3 col3 = sampleCloud(uv3, 0.105);

    // ③ 空间不均匀的动态权重融合：上下左右色团随时间自然互换与交叠。
    float w1 = clamp(0.46 + 0.30 * sin(p.x * 2.2 + p.y * 1.7 + t * 0.27), 0.12, 0.82);
    float w2 = clamp(0.38 + 0.30 * cos(p.x * 1.9 - p.y * 2.3 - t * 0.23 + 1.4), 0.08, 0.74);

    vec3 color = mix(col0, col1, w1);
    color = mix(color, col2, w2 * 0.72);

    // Layer 3 仅把较亮的色团以有界 Screen 融进来：亮色透出光感、绝不过曝发白。
    float glowBreath = 0.26 + 0.14 * sin(t * 0.29 + p.y * 2.1 - p.x * 1.4);
    float glowMask = smoothstep(0.16, 0.68, luma(col3)) * glowBreath;
    color = color + col3 * (1.0 - color) * glowMask;

    // ④ 轻度提鲜 + 柔和暗部纵深：让亮色光团浮出来、暗底沉下去，白字更清晰。
    float lum = luma(color);
    color = mix(vec3(lum), color, 1.16);
    color = mix(color * color * 1.32, color, 0.66);

    // ⑤ 自适应整体亮度（高白封面由 Dart 侧自动压低）+ 克制的边缘暗角。
    color *= uBrightness;
    float d = length((uv - 0.5) * vec2(1.0, 1.04));
    color *= mix(1.0, 0.74, smoothstep(0.32, 0.92, d));

    // ⑥ 防色带抖动：±0.5/255 白噪打断 8bit 色阶。
    float noise = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233)) + t) * 43758.5453);
    color += (noise - 0.5) / 255.0;

    fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
