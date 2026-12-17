import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'equalizer_engine.dart';

/// Debug-only Equalizer & libmpv filter diagnostics and audible self-test runner.
/// Writes detailed results to logcat under tag `EQDIAG` (and Flutter console).
class EqDiagnostics {
  EqDiagnostics._();

  static const MethodChannel _channel = MethodChannel('offbeat/media');
  static const String defaultSinePath = '/sdcard/Music/offbeat_eq_sine_1khz.wav';

  static Future<void> _log(String msg, StringBuffer out) async {
    out.writeln(msg);
    debugPrint('[EQDIAG] $msg');
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod<void>('logEqDiag', {'message': msg});
      } catch (_) {}
    }
  }

  static bool _isInterestingMpvLog(PlayerLog log) {
    final hay = '${log.prefix} ${log.level} ${log.text}'.toLowerCase();
    return hay.contains('af') ||
        hay.contains('lavfi') ||
        hay.contains('filter') ||
        hay.contains('equalizer') ||
        hay.contains('aresample') ||
        hay.contains('swresample') ||
        hay.contains('format') ||
        hay.contains('error') ||
        hay.contains('volume') ||
        hay.contains('ao/') ||
        hay.contains('audio');
  }

  static Future<String> _safeGet(NativePlayer native, String prop) async {
    try {
      final v = await native.getProperty(prop);
      return 'OK("$v")';
    } catch (e) {
      return 'ERR($e)';
    }
  }

  static Future<String> _safeSet(
    NativePlayer native,
    String prop,
    String val,
  ) async {
    try {
      await native.setProperty(prop, val);
      final readback = await _safeGet(native, prop);
      return 'SET_OK -> getProperty($prop)=$readback';
    } catch (e) {
      final readback = await _safeGet(native, prop);
      return 'SET_ERR($e) -> getProperty($prop)=$readback';
    }
  }

  static Future<String> _safeCmd(NativePlayer native, List<String> args) async {
    try {
      await native.command(args);
      return 'CMD_OK($args)';
    } catch (e) {
      return 'CMD_ERR($args): $e';
    }
  }

  /// Plays the generated 1 kHz sine WAV (-12 dBFS) with the 1 kHz band at +12 dB
  /// for 3 seconds (LOUD, ~0 dBFS), then -12 dB for 3 seconds (QUIET, ~-24 dBFS),
  /// logging `af` readback, `audio-out-params`, and position continuity.
  static Future<String> runSelfTest({
    String sinePath = defaultSinePath,
    void Function(String phase)? onPhase,
  }) async {
    assert(kDebugMode);
    final out = StringBuffer();
    await _log('=== EQ SELF-TEST START ===', out);

    if (!File(sinePath).existsSync()) {
      await _log('ERROR: Test sine file not found at $sinePath', out);
      await _log('Push offbeat_eq_sine_1khz.wav to /sdcard/Music/ first.', out);
      await _log('=== EQ SELF-TEST END ===', out);
      return out.toString();
    }

    final player = Player(
      configuration: const PlayerConfiguration(
        logLevel: MPVLogLevel.v,
        title: 'OffBeatEQSelfTest',
      ),
    );
    final native = player.platform as NativePlayer;

    final logSub = player.stream.log.listen((entry) {
      if (entry.level == 'error' ||
          entry.level == 'fatal' ||
          entry.text.contains('Disabling filter')) {
        _log('MPV[${entry.level}][${entry.prefix}] ${entry.text}', out);
      }
    });

    try {
      await Future<void>.delayed(const Duration(milliseconds: 400));
      await native.setProperty('volume', '100');

      final bandsPlus = List<double>.filled(10, 0.0)..[5] = 12.0;
      final bandsMinus = List<double>.filled(10, 0.0)..[5] = -12.0;
      final graphPlus = EqualizerEngine.buildGraphString(bandsPlus);
      final graphMinus = EqualizerEngine.buildGraphString(bandsMinus);

      onPhase?.call('Playing 1 kHz sine at +12 dB (LOUD)...');
      await _log('Phase 1 (+12 dB on 1 kHz, volume=100%):', out);
      await _log('  set af: ${await _safeSet(native, 'af', graphPlus)}', out);
      await player.open(Media(sinePath), play: true);
      await Future<void>.delayed(const Duration(milliseconds: 3000));
      final pos1 = player.state.position.inMilliseconds;
      await _log('  pos after 3s: ${pos1}ms', out);
      await _log(
        '  audio-out-params: ${await _safeGet(native, 'audio-out-params')}',
        out,
      );

      onPhase?.call('Switching 1 kHz band to -12 dB (QUIET)...');
      await _log('Phase 2 (-12 dB on 1 kHz, volume=100%):', out);
      await _log('  set af: ${await _safeSet(native, 'af', graphMinus)}', out);
      await Future<void>.delayed(const Duration(milliseconds: 3000));
      final pos2 = player.state.position.inMilliseconds;
      await _log('  pos after 6s: ${pos2}ms (delta=${pos2 - pos1}ms)', out);
      await _log(
        '  audio-out-params: ${await _safeGet(native, 'audio-out-params')}',
        out,
      );

      onPhase?.call('Clearing EQ (flat)...');
      await _log('Phase 3 (disabled / af=""):', out);
      await _log('  clear af: ${await _safeSet(native, 'af', '')}', out);
      await player.stop();
    } finally {
      await logSub.cancel();
      await player.dispose();
      await _log('=== EQ SELF-TEST END ===', out);
    }

    return out.toString();
  }

  /// Runs Step 3 diagnostics across local MP3, FLAC, M4A, OGG, and 1 kHz sine WAV
  /// using a dedicated verbose mpv Player (`MPVLogLevel.v`).
  static Future<String> runAll({
    List<String>? testFiles,
  }) async {
    assert(kDebugMode);
    final out = StringBuffer();
    final files = testFiles ??
        const [
          '/sdcard/Music/eq_test/offbeat_test.mp3',
          '/sdcard/Music/eq_test/offbeat_test.flac',
          '/sdcard/Music/eq_test/offbeat_test.m4a',
          '/sdcard/Music/eq_test/offbeat_test.ogg',
          defaultSinePath,
        ];

    await _log('=== EQ DIAGNOSTICS START ===', out);

    final player = Player(
      configuration: const PlayerConfiguration(
        logLevel: MPVLogLevel.v,
        title: 'OffBeatEQDiag',
      ),
    );
    final native = player.platform as NativePlayer;

    final logSub = player.stream.log.listen((entry) {
      if (_isInterestingMpvLog(entry)) {
        _log('MPV[${entry.level}][${entry.prefix}] ${entry.text}', out);
      }
    });
    final errSub = player.stream.error.listen((err) {
      _log('MPV_ERROR: $err', out);
    });

    try {
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await _log('mpv-version: ${await _safeGet(native, 'mpv-version')}', out);
      await _log('ffmpeg-version: ${await _safeGet(native, 'ffmpeg-version')}', out);

      for (final path in files) {
        if (!File(path).existsSync()) {
          await _log('SKIP missing file: $path', out);
          continue;
        }
        await _log('\n--- FILE: $path ---', out);
        await native.setProperty('af', '');
        await native.setProperty('volume', '100');
        await player.open(Media(path), play: true);
        await Future<void>.delayed(const Duration(milliseconds: 900));

        await _log('f0) baseline audio-params: ${await _safeGet(native, 'audio-params')}', out);
        await _log('f0) baseline audio-out-params: ${await _safeGet(native, 'audio-out-params')}', out);

        final graph = EqualizerEngine.buildGraphString(
          const [0.0, 0.0, 0.0, 0.0, 0.0, 6.0, 0.0, 0.0, 0.0, 0.0],
        );
        await _log('c) format+10band: ${await _safeSet(native, 'af', graph)}', out);
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await _log('c) audio-out-params: ${await _safeGet(native, 'audio-out-params')}', out);

        await _log('d) af-command probe: ${await _safeCmd(native, ['af-command', 'eq', 'gain', '-6'])}', out);
        await _log('e1) volume=60: ${await _safeSet(native, 'volume', '60')}', out);
        await _log('e2) volume-gain=-6: ${await _safeSet(native, 'volume-gain', '-6')}', out);
        await _log('clear) af="": ${await _safeSet(native, 'af', '')}', out);
        await native.setProperty('volume', '100');
        await player.stop();
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    } finally {
      await logSub.cancel();
      await errSub.cancel();
      await player.dispose();
      await _log('=== EQ DIAGNOSTICS END ===', out);
    }

    return out.toString();
  }
}
