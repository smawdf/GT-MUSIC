#version 460 core
#include <flutter/runtime_effect.glsl>

// Apple Music 式的「弥散流体」背景（Issue #3）。
//
// 取代原来那张 200x200 BHP 网格：那一版每帧要重算 40,401 个顶点的 UV（约
// 320KB Float32），再 drawVertices 画 8 万个三角形，最后叠一层
// BlendMode.overlay 的抖动噪点。这里只画**一个全屏矩形（2 个三角形）**，
// 其余全交给片元着色器 —— 帧成本从「主线程 1~3ms + 8 万三角形」降到
// 「1 个矩形 + 一次纹理采样 ×2」。
//
// 形变配方（刻意避开任何会产生折痕的操作）：
//   * 两组低频「光滑三角波」（`smoothTri`：三角波再套 smoothstep，C1 连续）
//     做域扭曲，幅度只 ±0.11 UV。三角波的斜率处处有界、没有间断点，所以
//     扭曲场本身不会自交 —— 这正是旧网格「切线一长、Hermite 曲面就在 patch
//     里打结」的反面；
//   * 两层采样各自绕不同的偏心点缓慢反向旋转（0.25 / -0.17 rad/s，与
//     kMeshFlowSpeed 同一量级），再按一条同样光滑的权重混合：云是「两层
//     半透明的色浆在慢慢错位」，不是「一张图在原地打转」；
//   * 采样前做镜像折叠（`mirrorUV`）：UV 转出 [0,1] 也不会采到边缘拉伸的
//     一条硬线；
//   * 片元内自带 ±0.5/255 的抖动 + 柔和径向暗角，替代原来的 overlay 噪点层
//     与画布上的暗角矩形。
//
// uniform 顺序（Dart 侧 setFloat 的下标）：
//   0,1 = uSize（逻辑像素）
//   2   = uTime（秒，只在「播放且未静止」时前进）
//   3   = uBrightness（1.25 上下，按封面平均亮度自适应压暗）
// sampler 0 = uTexture（32x32 的色浆）

uniform vec2 uSize;
uniform float uTime;
uniform float uBrightness;
uniform sampler2D uTexture;

out vec4 fragColor;

// 光滑三角波：`fract` 出 0..1 的三角波，再 smoothstep 一遍。
// 两端导数为 0，周期内没有尖点 —— 拿它当扭曲场不会在接缝处折一道印子。
float smoothTri(float x) {
    float t = abs(fract(x) * 2.0 - 1.0);
    return t * t * (3.0 - 2.0 * t);
}

// 镜像折叠：UV 越界时折回来，而不是让采样器把边缘像素拉成一条硬边。
vec2 mirrorUV(vec2 uv) {
    vec2 m = mod(uv, 2.0);
    return mix(m, 2.0 - m, step(1.0, m));
}

vec2 rotate(vec2 p, float a) {
    float c = cos(a);
    float s = sin(a);
    return vec2(c * p.x - s * p.y, s * p.x + c * p.y);
}

void main() {
    vec2 size = max(uSize, vec2(1.0));
    vec2 uv = FlutterFragCoord().xy / size;
    float t = uTime;

    // ① 两级域扭曲：全部是低频、小幅度的光滑三角波。
    vec2 warp = vec2(
        smoothTri(uv.y * 1.35 + t * 0.11 + 0.37) - 0.5,
        smoothTri(uv.x * 1.10 - t * 0.09 + 0.71) - 0.5
    );
    vec2 detail = vec2(
        smoothTri(uv.y * 2.60 - t * 0.07 + 0.13) - 0.5,
        smoothTri(uv.x * 2.20 + t * 0.05 + 0.53) - 0.5
    );
    vec2 p = uv + warp * 0.22 + detail * 0.06;

    // ② 两层反向缓慢旋转（偏心旋转才像流体；绕正中转像唱片）。
    vec2 a = rotate(p - vec2(0.42, 0.44), t * 0.25) + vec2(0.42, 0.44);
    vec2 b = rotate(p - vec2(0.58, 0.56), -t * 0.17) + vec2(0.58, 0.56);

    vec3 cA = texture(uTexture, mirrorUV(a)).rgb;
    vec3 cB = texture(uTexture, mirrorUV(b)).rgb;

    // ③ 混合权重也走光滑三角波：云的浓淡随时间连续起伏，没有突变。
    float mixW = clamp(0.40 + 0.26 * (smoothTri(uv.x * 1.7 + t * 0.06) - 0.5) * 2.0, 0.0, 1.0);
    vec3 color = mix(cA, cB, mixW);

    // ④ 亮度（按封面平均亮度自适应）+ 极轻的径向暗角。
    color *= uBrightness;
    float d = length((uv - 0.5) * vec2(1.0, 1.04));
    color *= mix(1.0, 0.66, smoothstep(0.30, 0.86, d));

    // ⑤ 防色带抖动：±0.5/255 的白噪，肉眼看不到颗粒，但能打断 8bit 的色阶。
    float noise = fract(sin(dot(gl_FragCoord.xy, vec2(12.9898, 78.233)) + t) * 43758.5453);
    color += (noise - 0.5) / 255.0;

    fragColor = vec4(clamp(color, 0.0, 1.0), 1.0);
}
