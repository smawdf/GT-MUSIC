/// 纯本地程序化液体音效合成器（零外部素材、零网络依赖）。
///
/// 物理声学建模：
/// - `pour`（开始流出）：Minnaert 水泡腔体上扫共振 + 轻柔带通倾倒水流噪，短促自然；
/// - `splash`（落到底部）：错落微水泡弹性音 + 低刺激带通水花包络；
/// - `flow`（液面上涨）：低音量连续柔和流水床（随波浪起伏的 LFO 调制 + 细腻微泡）；
/// - `settle`（切换完成）：柔和圆润的双音水滴收尾，绝无刺耳高频或咔哒声；
/// - `reducedTick`（减少动态效果模式）：跳过长流水，仅留极短柔和水滴反馈。
///
/// 音色统一而分明：
/// - 浅色 → 深色（`toDark`）：偏低沉、温润、柔暗（220–430 Hz 基频，低通 1.2–1.6 kHz）；
/// - 深色 → 浅色（`toLight`）：偏清亮、通透、轻盈（392–860 Hz 基频，低通 2.4–3.2 kHz）。
library;

import 'dart:math' as math;
import 'dart:typed_data';

import 'liquid_reveal_path.dart';

/// 液体切换音效阶段。
enum LiquidSoundStage {
  /// 1. 液体开始从按钮流出：短促滴落 / 倾倒声。
  pour,

  /// 2. 液柱落到底部：轻微水花声。
  splash,

  /// 3. 液面上涨过程：低音量、连续流水声。
  flow,

  /// 4. 切换正常完成：简短柔和收尾声。
  settle,

  /// 减少动态效果模式下的轻量切换反馈。
  reducedTick,
}

/// 纯 Dart 本地 PCM/WAV 合成器（22050 Hz / 16-bit mono）。
class LiquidSoundSynth {
  const LiquidSoundSynth._();

  /// 采样率：22050 Hz 足以覆盖 11 kHz 柔和水声频段，合成耗时 <10ms 且内存极小。
  static const int sampleRate = 22050;

  static final Map<(LiquidSoundStage, LiquidRevealDirection), Int16List>
  _pcmCache = <(LiquidSoundStage, LiquidRevealDirection), Int16List>{};

  /// 获取（并缓存）指定阶段与方向的 16-bit 单声道 PCM 样本。
  static Int16List pcmFor(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
  ) {
    final key = (stage, direction);
    return _pcmCache.putIfAbsent(key, () => synthesizePcm(stage, direction));
  }

  /// 生成并编码标准 44 字节头 WAV 字节流（供跨平台播放器 / 离线试听 / 测试复用）。
  static Uint8List wavFor(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
  ) => encodeWav(pcmFor(stage, direction), sampleRate: sampleRate);

  /// 现场合成 16-bit PCM 样本（确定性随机种子，便于测试与复现）。
  static Int16List synthesizePcm(
    LiquidSoundStage stage,
    LiquidRevealDirection direction,
  ) {
    final bool bright = direction == LiquidRevealDirection.toLight;
    final Float64List raw = switch (stage) {
      LiquidSoundStage.pour => _synthPour(bright: bright),
      LiquidSoundStage.splash => _synthSplash(bright: bright),
      LiquidSoundStage.flow => _synthFlow(bright: bright),
      LiquidSoundStage.settle => _synthSettle(bright: bright),
      LiquidSoundStage.reducedTick => _synthReducedTick(bright: bright),
    };
    return _floatToInt16(raw);
  }

  /// 把 16-bit 单声道 PCM 封装为标准 RIFF/WAVE 字节。
  static Uint8List encodeWav(
    Int16List pcm, {
    int sampleRate = sampleRate,
  }) {
    final int dataBytes = pcm.length * 2;
    final ByteData header = ByteData(44 + dataBytes);

    void writeAscii(int offset, String text) {
      for (int i = 0; i < text.length; i++) {
        header.setUint8(offset + i, text.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    header.setUint32(4, 36 + dataBytes, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    header.setUint32(16, 16, Endian.little); // PCM chunk size
    header.setUint16(20, 1, Endian.little); // Linear PCM
    header.setUint16(22, 1, Endian.little); // Mono
    header.setUint32(24, sampleRate, Endian.little);
    header.setUint32(28, sampleRate * 2, Endian.little); // Byte rate
    header.setUint16(32, 2, Endian.little); // Block align
    header.setUint16(34, 16, Endian.little); // Bits per sample
    writeAscii(36, 'data');
    header.setUint32(40, dataBytes, Endian.little);

    for (int i = 0; i < pcm.length; i++) {
      header.setInt16(44 + i * 2, pcm[i], Endian.little);
    }
    return header.buffer.asUint8List();
  }

  /// 估算信号过零率（Hz 近似亮暗指标，用于测试验证浅/深音色分化）。
  static double estimateZeroCrossingHz(Int16List pcm) {
    if (pcm.length < 2) return 0.0;
    int crossings = 0;
    for (int i = 1; i < pcm.length; i++) {
      if ((pcm[i - 1] >= 0 && pcm[i] < 0) ||
          (pcm[i - 1] < 0 && pcm[i] >= 0)) {
        crossings++;
      }
    }
    final double seconds = pcm.length / sampleRate;
    return seconds <= 0 ? 0.0 : (crossings * 0.5) / seconds;
  }

  /// 计算 PCM 峰值归一化幅度 `[0, 1]`，确认无削波破音。
  static double peakAmplitude(Int16List pcm) {
    int peak = 0;
    for (int i = 0; i < pcm.length; i++) {
      final int v = pcm[i].abs();
      if (v > peak) peak = v;
    }
    return peak / 32767.0;
  }

  // ── 五段物理声学合成器 ────────────────────────────────────────────────────

  /// 1) 开始流出：~175ms 短促滴落与倾倒起流声。
  static Float64List _synthPour({required bool bright}) {
    const double dur = 0.175;
    final int n = (sampleRate * dur).round();
    final Float64List out = Float64List(n);
    final math.Random rng = math.Random(bright ? 101 : 202);

    // 主水滴 Minnaert 上扫共振（深色低沉 245->410Hz，浅色清亮 470->810Hz）
    _addBubbleChirp(
      out,
      startSec: 0.004,
      durSec: 0.095,
      fStart: bright ? 470.0 : 245.0,
      fEnd: bright ? 810.0 : 410.0,
      gain: bright ? 0.36 : 0.42,
    );
    // 次级伴随小滴（+46ms）
    _addBubbleChirp(
      out,
      startSec: 0.048,
      durSec: 0.072,
      fStart: bright ? 610.0 : 315.0,
      fEnd: bright ? 960.0 : 475.0,
      gain: bright ? 0.18 : 0.22,
    );

    // 极轻倾倒水流底噪（带通 + 低通柔化）
    final _Biquad bp = _Biquad.bandpass(
      sampleRate: sampleRate,
      freq: bright ? 1320.0 : 620.0,
      q: 1.45,
    );
    final _Biquad lp = _Biquad.lowpass(
      sampleRate: sampleRate,
      freq: bright ? 2600.0 : 1250.0,
      q: 0.72,
    );
    for (int i = 0; i < n; i++) {
      final double t = i / sampleRate;
      final double env = _softEnvelope(t, dur, attack: 0.014, release: 0.075);
      final double white = rng.nextDouble() * 2.0 - 1.0;
      final double filtered = lp.process(bp.process(white));
      out[i] += filtered * env * (bright ? 0.18 : 0.21);
    }

    _applySafetyRampAndLimit(out, maxPeak: 0.62);
    return out;
  }

  /// 2) 落到底部：~235ms 轻微水花与溅起微泡声。
  static Float64List _synthSplash({required bool bright}) {
    const double dur = 0.235;
    final int n = (sampleRate * dur).round();
    final Float64List out = Float64List(n);
    final math.Random rng = math.Random(bright ? 303 : 404);

    // 三颗错落水花微泡
    _addBubbleChirp(
      out,
      startSec: 0.002,
      durSec: 0.088,
      fStart: bright ? 500.0 : 215.0,
      fEnd: bright ? 860.0 : 365.0,
      gain: bright ? 0.28 : 0.34,
    );
    _addBubbleChirp(
      out,
      startSec: 0.036,
      durSec: 0.075,
      fStart: bright ? 680.0 : 295.0,
      fEnd: bright ? 1040.0 : 455.0,
      gain: bright ? 0.22 : 0.25,
    );
    _addBubbleChirp(
      out,
      startSec: 0.078,
      durSec: 0.068,
      fStart: bright ? 820.0 : 350.0,
      fEnd: bright ? 1180.0 : 510.0,
      gain: bright ? 0.14 : 0.16,
    );

    // 柔和水花飞溅包络（低刺激 pink-ish 噪声 + 柔和带通，严控刺耳高频）
    final _Biquad bp = _Biquad.bandpass(
      sampleRate: sampleRate,
      freq: bright ? 1480.0 : 720.0,
      q: 0.92,
    );
    final _Biquad lp = _Biquad.lowpass(
      sampleRate: sampleRate,
      freq: bright ? 3000.0 : 1480.0,
      q: 0.70,
    );
    double pink = 0.0;
    for (int i = 0; i < n; i++) {
      final double t = i / sampleRate;
      final double attack = (t / 0.010).clamp(0.0, 1.0);
      final double decay = math.exp(-t * 13.5);
      final double white = rng.nextDouble() * 2.0 - 1.0;
      pink = 0.72 * pink + 0.28 * white;
      final double spray = lp.process(bp.process(pink));
      out[i] += spray * attack * decay * (bright ? 0.52 : 0.56);
    }

    _applySafetyRampAndLimit(out, maxPeak: 0.64);
    return out;
  }

  /// 3) 液面上涨：~1150ms 低音量、连续起伏流水声。
  static Float64List _synthFlow({required bool bright}) {
    const double dur = 1.15;
    final int n = (sampleRate * dur).round();
    final Float64List out = Float64List(n);
    final math.Random rng = math.Random(bright ? 505 : 606);

    // 双频带柔和流水：主流动频带 + 轻缓波浪起伏 LFO
    final _Biquad bpLow = _Biquad.bandpass(
      sampleRate: sampleRate,
      freq: bright ? 640.0 : 310.0,
      q: 1.15,
    );
    final _Biquad bpMid = _Biquad.bandpass(
      sampleRate: sampleRate,
      freq: bright ? 1320.0 : 610.0,
      q: 1.35,
    );
    final _Biquad lp = _Biquad.lowpass(
      sampleRate: sampleRate,
      freq: bright ? 2250.0 : 1080.0,
      q: 0.70,
    );

    double pink = 0.0;
    for (int i = 0; i < n; i++) {
      final double t = i / sampleRate;
      final double u = t / dur;
      final double env = _softEnvelope(t, dur, attack: 0.055, release: 0.090);
      final double waveLfo =
          0.74 +
          0.16 * math.sin(2.0 * math.pi * 2.35 * t) +
          0.10 * math.sin(2.0 * math.pi * 3.80 * t + 1.2);
      final double white = rng.nextDouble() * 2.0 - 1.0;
      pink = 0.76 * pink + 0.24 * white;
      // 随液面逐渐上涨，中频流动感略微明朗一点点，与视觉液位自然呼应。
      final double blendMid = (0.30 + 0.35 * u);
      final double body =
          bpLow.process(pink) * (1.0 - blendMid * 0.4) +
          bpMid.process(pink) * blendMid;
      out[i] += lp.process(body) * env * waveLfo * (bright ? 0.40 : 0.44);
    }

    // 轻缀数颗极低音量气泡音，使流水听感更立体自然而不吵闹
    final List<double> bubbleTimes = <double>[
      0.11,
      0.27,
      0.44,
      0.63,
      0.81,
      0.96,
    ];
    for (int k = 0; k < bubbleTimes.length; k++) {
      final double start = bubbleTimes[k];
      final double pitchStep = 1.0 + 0.06 * k;
      _addBubbleChirp(
        out,
        startSec: start,
        durSec: 0.058,
        fStart: (bright ? 540.0 : 240.0) * pitchStep,
        fEnd: (bright ? 780.0 : 345.0) * pitchStep,
        gain: 0.065,
      );
    }

    // 流水声保持低音量，避免盖过主音乐或显喧闹。
    _applySafetyRampAndLimit(out, maxPeak: 0.36);
    return out;
  }

  /// 4) 切换完成：~205ms 简短、柔和、圆润的收尾声。
  static Float64List _synthSettle({required bool bright}) {
    const double dur = 0.205;
    final int n = (sampleRate * dur).round();
    final Float64List out = Float64List(n);

    // 浅→深：A3 (220Hz) + E4 (330Hz) 温润收尾；深→浅：G4 (392Hz) + D5 (587.3Hz) 清亮收尾
    final double f1 = bright ? 392.0 : 220.0;
    final double f2 = bright ? 587.33 : 329.63;
    final double f3 = bright ? 784.0 : 440.0;

    for (int i = 0; i < n; i++) {
      final double t = i / sampleRate;
      final double att = math.sin(math.min(1.0, t / 0.020) * math.pi * 0.5);
      final double attSq = att * att;
      final double dec1 = math.exp(-t * 14.5);
      final double dec2 = math.exp(-t * 19.0);
      final double tailFade =
          t > dur - 0.035 ? ((dur - t) / 0.035).clamp(0.0, 1.0) : 1.0;

      final double s1 = math.sin(2.0 * math.pi * f1 * t) * dec1 * 0.56;
      final double s2 = math.sin(2.0 * math.pi * f2 * t) * dec2 * 0.28;
      final double s3 =
          math.sin(2.0 * math.pi * f3 * t) *
          math.exp(-t * 26.0) *
          (bright ? 0.12 : 0.05);
      out[i] = (s1 + s2 + s3) * attSq * tailFade * 0.55;
    }

    _applySafetyRampAndLimit(out, maxPeak: 0.48);
    return out;
  }

  /// 5) 减少动态效果模式：~105ms 轻柔单滴切换反馈（跳过长流水）。
  static Float64List _synthReducedTick({required bool bright}) {
    const double dur = 0.105;
    final int n = (sampleRate * dur).round();
    final Float64List out = Float64List(n);

    _addBubbleChirp(
      out,
      startSec: 0.004,
      durSec: 0.082,
      fStart: bright ? 490.0 : 240.0,
      fEnd: bright ? 730.0 : 360.0,
      gain: 0.34,
    );

    final double fWarm = bright ? 440.0 : 220.0;
    for (int i = 0; i < n; i++) {
      final double t = i / sampleRate;
      final double env = _softEnvelope(t, dur, attack: 0.012, release: 0.055);
      out[i] += math.sin(2.0 * math.pi * fWarm * t) * env * 0.16;
    }

    _applySafetyRampAndLimit(out, maxPeak: 0.44);
    return out;
  }

  /// Minnaert 气泡共振上扫：瞬时相位积分 `∫ f(t) dt`，绝对无相位跳变。
  static void _addBubbleChirp(
    Float64List out, {
    required double startSec,
    required double durSec,
    required double fStart,
    required double fEnd,
    required double gain,
  }) {
    final int startIdx = (startSec * sampleRate).round();
    final int count = (durSec * sampleRate).round();
    double phase = 0.0;
    for (int j = 0; j < count; j++) {
      final int idx = startIdx + j;
      if (idx < 0 || idx >= out.length) continue;
      final double u = j / math.max(1, count);
      // 气泡上浮时的自然指数频率爬升
      final double freq = fStart + (fEnd - fStart) * (1.0 - math.exp(-u * 3.4));
      phase += 2.0 * math.pi * freq / sampleRate;
      final double att = math.sin(math.min(1.0, u / 0.14) * math.pi * 0.5);
      final double dec = math.exp(-u * 4.2) * (1.0 - u * 0.35).clamp(0.0, 1.0);
      out[idx] += math.sin(phase) * att * dec * gain;
    }
  }

  static double _softEnvelope(
    double t,
    double dur, {
    required double attack,
    required double release,
  }) {
    final double a = attack <= 0 ? 1.0 : (t / attack).clamp(0.0, 1.0);
    final double r =
        release <= 0 ? 1.0 : ((dur - t) / release).clamp(0.0, 1.0);
    final double sa = math.sin(a * math.pi * 0.5);
    final double sr = math.sin(r * math.pi * 0.5);
    return sa * sr;
  }

  /// 统一柔化首尾 5ms 防咔哒声，并按 `maxPeak` 做温和限幅。
  static void _applySafetyRampAndLimit(
    Float64List buf, {
    required double maxPeak,
  }) {
    final int ramp = math.min((sampleRate * 0.006).round(), buf.length ~/ 4);
    for (int i = 0; i < ramp; i++) {
      final double k = i / math.max(1, ramp);
      buf[i] *= k;
      buf[buf.length - 1 - i] *= k;
    }
    double peak = 0.0;
    for (int i = 0; i < buf.length; i++) {
      final double a = buf[i].abs();
      if (a > peak) peak = a;
    }
    if (peak > maxPeak && peak > 1e-6) {
      final double scale = maxPeak / peak;
      for (int i = 0; i < buf.length; i++) {
        buf[i] *= scale;
      }
    }
  }

  static Int16List _floatToInt16(Float64List buf) {
    final Int16List out = Int16List(buf.length);
    for (int i = 0; i < buf.length; i++) {
      final double clamped = buf[i].clamp(-0.98, 0.98);
      out[i] = (clamped * 32767.0).round();
    }
    return out;
  }
}

/// 经典 RBJ 二阶 IIR 滤波器（用于低通与带通水声塑形）。
class _Biquad {
  _Biquad(this._b0, this._b1, this._b2, this._a1, this._a2);

  factory _Biquad.bandpass({
    required int sampleRate,
    required double freq,
    required double q,
  }) {
    final double w0 = 2.0 * math.pi * freq / sampleRate;
    final double alpha = math.sin(w0) / (2.0 * q);
    final double a0 = 1.0 + alpha;
    return _Biquad(
      alpha / a0,
      0.0,
      -alpha / a0,
      (-2.0 * math.cos(w0)) / a0,
      (1.0 - alpha) / a0,
    );
  }

  factory _Biquad.lowpass({
    required int sampleRate,
    required double freq,
    required double q,
  }) {
    final double w0 = 2.0 * math.pi * freq / sampleRate;
    final double cosW = math.cos(w0);
    final double alpha = math.sin(w0) / (2.0 * q);
    final double a0 = 1.0 + alpha;
    return _Biquad(
      ((1.0 - cosW) * 0.5) / a0,
      (1.0 - cosW) / a0,
      ((1.0 - cosW) * 0.5) / a0,
      (-2.0 * cosW) / a0,
      (1.0 - alpha) / a0,
    );
  }

  final double _b0;
  final double _b1;
  final double _b2;
  final double _a1;
  final double _a2;

  double _x1 = 0.0;
  double _x2 = 0.0;
  double _y1 = 0.0;
  double _y2 = 0.0;

  double process(double x) {
    final double y =
        _b0 * x + _b1 * _x1 + _b2 * _x2 - _a1 * _y1 - _a2 * _y2;
    _x2 = _x1;
    _x1 = x;
    _y2 = _y1;
    _y1 = y;
    return y;
  }
}
