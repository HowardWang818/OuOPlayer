import 'dart:math';
import 'dart:typed_data';

/// 1.29.0 MV 對齊: how far into the MV the song's first second is.
///
/// Both sounds go in as an onset envelope (how much louder each 10 ms got
/// than the one before, on a log scale): a mastered song and an MV's mix of
/// it differ in loudness and colour, but their beats and entries land at the
/// same moments. The best lag is found at 100 ms steps over the whole range,
/// then refined at 10 ms around it.

/// Samples per second of the PCM given to [envelopeOf] (mono, 16-bit).
const alignRate = 8000;

/// Envelope frames per second.
const _fps = 100;

/// The onset envelope of mono 16-bit PCM at [alignRate].
Float64List envelopeOf(Int16List pcm) {
  const hop = alignRate ~/ _fps;
  final n = pcm.length ~/ hop;
  final energy = Float64List(n);
  for (var i = 0; i < n; i++) {
    var s = 0.0;
    for (var j = i * hop, end = j + hop; j < end; j++) {
      final x = pcm[j] / 32768.0;
      s += x * x;
    }
    energy[i] = log(s / hop + 1e-9);
  }
  final out = Float64List(n);
  for (var i = 1; i < n; i++) {
    final d = energy[i] - energy[i - 1];
    out[i] = d > 0 ? d : 0;
  }
  return out;
}

/// The result of [alignOffset]: the MV is [offsetMs] ahead of the song (its
/// intro), and how sure ([score], 0..1: the correlation at the best lag).
class AlignResult {
  const AlignResult(this.offsetMs, this.score);
  final int offsetMs;
  final double score;

  /// Sure enough to use (else the MV starts with the song, adjusted by hand).
  bool get sure => score >= minScore;

  static const minScore = 0.35;
}

/// Where [song] (its envelope) sits inside [mv]'s: the MV frame that goes
/// with the song's first one, in ms. Lags from [minLagMs] (the MV starting
/// later than the song) to [maxLagMs] (a long intro) are tried.
AlignResult alignOffset(Float64List song, Float64List mv, {int minLagMs = -60000, int maxLagMs = 180000}) {
  if (song.isEmpty || mv.isEmpty) return const AlignResult(0, 0);
  // Coarse: 10 frames (100 ms) summed into one.
  const k = 10;
  final cs = _sumDown(song, k), cm = _sumDown(mv, k);
  var best = 0, bestScore = -1.0;
  for (var lag = minLagMs ~/ (1000 ~/ _fps * k); lag <= maxLagMs ~/ (1000 ~/ _fps * k); lag++) {
    final s = _corr(cs, cm, lag);
    if (s > bestScore) {
      bestScore = s;
      best = lag;
    }
  }
  // Fine: 10 ms steps within ±300 ms of the coarse lag.
  var fine = best * k, fineScore = -1.0;
  for (var lag = best * k - 30; lag <= best * k + 30; lag++) {
    final s = _corr(song, mv, lag);
    if (s > fineScore) {
      fineScore = s;
      fine = lag;
    }
  }
  return AlignResult(fine * (1000 ~/ _fps), fineScore.clamp(0.0, 1.0));
}

Float64List _sumDown(Float64List x, int k) {
  final out = Float64List(x.length ~/ k);
  for (var i = 0; i < out.length; i++) {
    var s = 0.0;
    for (var j = i * k; j < i * k + k; j++) {
      s += x[j];
    }
    out[i] = s;
  }
  return out;
}

/// Pearson correlation of [a] with [b] shifted by [lag] ([a][i] ↔ [b][i + lag])
/// over where both have frames; little overlap counts for less.
double _corr(Float64List a, Float64List b, int lag) {
  final from = max(0, -lag), to = min(a.length, b.length - lag);
  final n = to - from;
  if (n < 50) return -1;
  var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0;
  for (var i = from; i < to; i++) {
    final x = a[i], y = b[i + lag];
    sa += x;
    sb += y;
    saa += x * x;
    sbb += y * y;
    sab += x * y;
  }
  final cov = sab - sa * sb / n;
  final va = saa - sa * sa / n, vb = sbb - sb * sb / n;
  if (va <= 0 || vb <= 0) return -1;
  final r = cov / sqrt(va * vb);
  // At least half the song has to overlap for full weight.
  return r * min(1.0, n / (a.length / 2));
}
