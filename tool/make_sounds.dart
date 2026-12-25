// Makes S&A Hub's notification sounds from scratch (sine waves and
// envelopes; nothing recorded or borrowed, so there is no licence to keep):
//
//   dart run tool/make_sounds.dart
//
// The same files go to assets/sounds (Windows, the web, Preview) and to
// Android's res/raw as sahub_*.wav (its notification channels). A sound
// people already have on their phone can't be changed there: to change one,
// give it a new name (lib/services/alert_sound.dart).
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const rate = 22050;

/// One struck note: partials (times the pitch, loudness, seconds to fade
/// to a third).
void strike(
  Float64List out,
  double at,
  double pitch,
  double loud,
  List<(double, double, double)> partials,
) {
  final from = (at * rate).round();
  for (var i = from; i < out.length; i++) {
    final t = (i - from) / rate;
    // A few milliseconds in, so it doesn't click.
    final attack = min(1.0, t / .004);
    for (final (times, level, fade) in partials) {
      out[i] +=
          loud *
          level *
          attack *
          exp(-t / fade) *
          sin(2 * pi * pitch * times * t);
    }
  }
}

Float64List seconds(double s) => Float64List((s * rate).round());

Map<String, Float64List> sounds() {
  // Two soft notes going up.
  const soft = [(1.0, 1.0, .16), (2.0, .22, .09), (3.0, .06, .05)];
  final chime = seconds(.75);
  strike(chime, 0, 659.26, .8, soft);
  strike(chime, .13, 987.77, 1, soft);

  // Three quick wooden notes.
  const wood = [(1.0, 1.0, .09), (3.93, .25, .025), (9.2, .06, .01)];
  final marimba = seconds(.55);
  strike(marimba, 0, 523.25, .9, wood);
  strike(marimba, .085, 659.26, .9, wood);
  strike(marimba, .17, 783.99, 1, wood);

  // One small bell.
  const metal = [
    (1.0, 1.0, .24),
    (2.0, .4, .16),
    (3.01, .22, .1),
    (4.17, .12, .06),
  ];
  final bell = seconds(1);
  strike(bell, 0, 880, 1, metal);

  // A short drop of water: the pitch slides up as it fades.
  final pop = seconds(.2);
  var phase = 0.0;
  for (var i = 0; i < pop.length; i++) {
    final t = i / rate;
    phase += 2 * pi * (380 + 620 * (1 - exp(-t / .035))) / rate;
    pop[i] = min(1.0, t / .003) * exp(-t / .045) * sin(phase);
  }
  return {'chime': chime, 'marimba': marimba, 'bell': bell, 'pop': pop};
}

/// 16-bit mono WAV at half of full loudness, faded out at the end.
Uint8List wav(Float64List samples) {
  final peak = samples.fold<double>(0, (m, s) => max(m, s.abs()));
  final tail = (.03 * rate).round();
  final data = ByteData(44 + samples.length * 2);
  void text(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      data.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  text(0, 'RIFF');
  data.setUint32(4, 36 + samples.length * 2, Endian.little);
  text(8, 'WAVEfmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, rate, Endian.little);
  data.setUint32(28, rate * 2, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  text(36, 'data');
  data.setUint32(40, samples.length * 2, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    final end = min(1.0, (samples.length - 1 - i) / tail);
    data.setInt16(
      44 + i * 2,
      (samples[i] / peak * .5 * end * 32767).round(),
      Endian.little,
    );
  }
  return data.buffer.asUint8List();
}

void main() {
  for (final MapEntry(:key, :value) in sounds().entries) {
    final bytes = wav(value);
    for (final path in [
      'assets/sounds/$key.wav',
      'android/app/src/main/res/raw/sahub_$key.wav',
    ]) {
      File(path)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
    }
    stdout.writeln('$key: ${bytes.length} bytes');
  }
}
