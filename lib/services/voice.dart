import 'dart:async';
import 'dart:math' as math;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';

import 'voice_files_stub.dart'
    if (dart.library.io) 'voice_files_io.dart'
    as files;

/// Voice messages can be recorded here: the Windows and Android apps.
bool get voiceSupported =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.android);

/// A voice message just recorded.
class VoiceNote {
  const VoiceNote({required this.bytes, required this.ms, required this.wave});

  final Uint8List bytes;
  final int ms;

  /// How loud it is along the way, 0 to 100 ([voiceBars] at most).
  final List<int> wave;

  static const mime = 'audio/mp4';
  static const name = 'Voice message.m4a';
}

/// The longest voice message.
const maxVoice = Duration(minutes: 5);

/// The most bars a voice message is drawn with.
const voiceBars = 48;

/// Why nothing was recorded.
enum VoiceProblem {
  /// The microphone isn't allowed for this app.
  denied,

  /// There is none, or something else has it.
  failed,
}

/// [levels] (0 to 1, as many as there are) as at most [bars] bars, each the
/// loudest of its part, the loudest of all at 100.
List<int> voiceWave(List<double> levels, {int bars = voiceBars}) {
  if (levels.isEmpty) return const [];
  final n = math.min(bars, levels.length);
  final top = levels.reduce(math.max);
  return [
    for (var i = 0; i < n; i++)
      () {
        final from = i * levels.length ~/ n;
        final to = math.max(from + 1, (i + 1) * levels.length ~/ n);
        final loud = levels.sublist(from, to).reduce(math.max);
        // Silence still shows as a small bar.
        return top <= 0 ? 6 : (loud / top * 100).round().clamp(6, 100);
      }(),
  ];
}

/// Decibels below full loudness (as microphones say it) as 0 to 1.
double loudness(double db) =>
    db.isFinite ? ((db + 50) / 50).clamp(0.0, 1.0).toDouble() : 0;

/// Records one voice message at a time.
abstract class VoiceRecorder {
  /// How loud it is now (0 to 1), about ten times a second.
  Stream<double> get levels;

  /// Starts; throws a [VoiceProblem] when it can't.
  Future<void> start();

  /// Ends it. Null: nothing was recorded.
  Future<VoiceNote?> stop();

  /// Ends it and throws it away.
  Future<void> cancel();
  Future<void> dispose();
}

/// Plays one voice message at a time.
abstract class VoicePlayer {
  Stream<Duration> get positions;
  Stream<void> get ended;
  Future<void> play(Uint8List bytes, {Duration from = Duration.zero});
  Future<void> pause();
  Future<void> resume();
  Future<void> seek(Duration to);

  /// How fast it plays (1: as it was said), while it's playing.
  Future<void> speed(double rate);
  Future<void> dispose();
}

/// Made when the first one is recorded or played, so nothing of it is in
/// memory until then.
final voiceRecorderProvider = Provider<VoiceRecorder Function()>(
  (_) => DeviceRecorder.new,
);
final voicePlayerProvider = Provider<VoicePlayer Function()>(
  (_) => DevicePlayer.new,
);

class DeviceRecorder implements VoiceRecorder {
  final _recorder = AudioRecorder();
  final _levels = StreamController<double>.broadcast();
  final _heard = <double>[];
  final _clock = Stopwatch();
  StreamSubscription<Amplitude>? _listening;
  String? _path;

  static const _step = Duration(milliseconds: 100);

  @override
  Stream<double> get levels => _levels.stream;

  @override
  Future<void> start() async {
    try {
      if (!await _recorder.hasPermission()) throw VoiceProblem.denied;
      final path = _path = await files.newVoiceFile();
      await _recorder.start(
        const RecordConfig(
          // Speech: small, and every device plays it. Windows takes the
          // nearest it has.
          bitRate: 48000,
          numChannels: 1,
          autoGain: true,
          noiseSuppress: true,
          audioInterruption: AudioInterruptionMode.pauseResume,
        ),
        path: path,
      );
    } on VoiceProblem {
      rethrow;
    } catch (_) {
      await cancel();
      throw VoiceProblem.failed;
    }
    _heard.clear();
    _clock
      ..reset()
      ..start();
    _listening = _recorder.onAmplitudeChanged(_step).listen((a) {
      final level = loudness(a.current);
      _heard.add(level);
      if (!_levels.isClosed) _levels.add(level);
    }, onError: (_) {});
  }

  @override
  Future<VoiceNote?> stop() async {
    _clock.stop();
    unawaited(_listening?.cancel());
    final path = await _recorder.stop() ?? _path;
    _path = null;
    if (path == null || path.isEmpty) return null;
    final bytes = await files.takeVoiceFile(path);
    return bytes.isEmpty
        ? null
        : VoiceNote(
            bytes: bytes,
            ms: _clock.elapsedMilliseconds,
            wave: voiceWave(_heard),
          );
  }

  @override
  Future<void> cancel() async {
    _clock.stop();
    unawaited(_listening?.cancel());
    try {
      await _recorder.cancel();
    } catch (_) {
      // It hadn't started.
    }
    final path = _path;
    _path = null;
    if (path != null) await files.dropVoiceFile(path);
  }

  @override
  Future<void> dispose() async {
    if (_path != null) await cancel();
    await _recorder.dispose();
    await _levels.close();
  }
}

class DevicePlayer implements VoicePlayer {
  final _player = AudioPlayer();

  @override
  Stream<Duration> get positions => _player.onPositionChanged;
  @override
  Stream<void> get ended => _player.onPlayerComplete;

  @override
  Future<void> play(Uint8List bytes, {Duration from = Duration.zero}) =>
      _player.play(
        BytesSource(bytes, mimeType: VoiceNote.mime),
        position: from == Duration.zero ? null : from,
      );
  @override
  Future<void> pause() => _player.pause();
  @override
  Future<void> resume() => _player.resume();
  @override
  Future<void> seek(Duration to) => _player.seek(to);
  @override
  Future<void> speed(double rate) => _player.setPlaybackRate(rate);
  @override
  Future<void> dispose() => _player.dispose();
}
