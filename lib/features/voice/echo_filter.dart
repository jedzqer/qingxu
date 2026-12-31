import 'dart:math' as math;
import 'dart:typed_data';

/// Local playback reference for 24 kHz mono PCM16. Only samples accepted by
/// the device are eligible. No microphone history is retained.
class EchoFilter {
  static const _capacity = 12000; // 500 ms including the device queue.
  static const _frame = 480;
  final _reference = Int16List(_capacity);
  int _length = 0;
  int? _expected;
  int _sinceWrite = 0;

  void clear() {
    _reference.fillRange(0, _length, 0);
    _length = 0;
    _expected = null;
    _sinceWrite = 0;
  }

  void played(Uint8List pcm) {
    final data = ByteData.sublistView(pcm);
    final count = pcm.length ~/ 2;
    final drop = math.max(0, _length + count - _capacity);
    if (drop > 0) {
      final keep = math.max(0, _length - drop);
      if (keep > 0) _reference.setRange(0, keep, _reference, drop);
      _length = keep;
      if (_expected != null) _expected = _expected! - drop;
    }
    for (var i = math.max(0, count - _capacity); i < count; i++) {
      _reference[_length++] = data.getInt16(i * 2, Endian.little);
    }
    _sinceWrite = 0;
  }

  Uint8List filter(Uint8List input) {
    if (_length == 0) return input;
    final result = Uint8List.fromList(input);
    final samples = Int16List.view(result.buffer);
    for (var start = 0; start < samples.length; start += _frame) {
      final size = math.min(_frame, samples.length - start);
      _filterFrame(Int16List.sublistView(samples, start, start + size));
      if (_expected != null) _expected = _expected! + size;
      _sinceWrite += size;
      if (_sinceWrite >= _capacity) {
        clear();
        break;
      }
    }
    return result;
  }

  void _filterFrame(Int16List mic) {
    final n = mic.length;
    if (n < 120 || _length < n) return;
    var power = 0.0;
    for (final s in mic) {
      power += s * s;
    }
    if (power < n * 16 * 16) return;
    var best = 0.0;
    var offset = -1;
    var gain = 0.0;
    // Normalized cross-correlation handles speaker volume and polarity.
    // A tracked delay also allows a weaker match during simultaneous speech.
    void check(int at) {
      var cross = 0.0;
      var energy = 0.0;
      for (var i = 0; i < n; i++) {
        final r = _reference[at + i];
        cross += mic[i] * r;
        energy += r * r;
      }
      if (energy < n * 16 * 16) return;
      final score = cross * cross / (power * energy);
      if (score > best) {
        best = score;
        offset = at;
        gain = cross / energy;
      }
    }

    final expected = _expected;
    final last = _length - n;
    if (expected != null && expected >= 0 && expected <= last) check(expected);
    if (best < .98) {
      // Screen lags on 1/8 of the samples before doing the full projection.
      var sparsePower = 0.0;
      for (var i = 0; i < n; i += 8) {
        sparsePower += mic[i] * mic[i];
      }
      var candidate = -1;
      var peak = .25;
      for (var at = last; at >= 0; at--) {
        var cross = 0.0;
        var energy = 0.0;
        for (var i = 0; i < n; i += 8) {
          final r = _reference[at + i];
          cross += mic[i] * r;
          energy += r * r;
        }
        if (cross * cross > peak * energy * sparsePower) {
          peak = cross * cross / (energy * sparsePower);
          candidate = at;
        }
      }
      if (candidate >= 0) check(candidate);
    }
    if (offset < 0 || best < (offset == expected ? .12 : .36)) return;
    _expected = offset;
    for (var i = 0; i < n; i++) {
      final residual = mic[i] - gain * _reference[offset + i];
      mic[i] = residual.round().clamp(-32768, 32767);
    }
  }
}
