import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'audio_controller.dart';
import 'equalizer_state.dart';

/// Low-level audio equalizer engine controlling libmpv's FFmpeg biquad equalizer chain.
///
/// Uses mpv's built-in `format=format=floatp` (backed by libswresample) followed by
/// a single labelled FFmpeg lavfi 10-band equalizer graph:
/// `format=format=floatp,@eq:lavfi=[equalizer@b0=f=31:t=o:w=1:g=<g0>,...,equalizer@b9=f=16000:t=o:w=1:g=<g9>]`
///
/// Why `format=format=floatp` is required:
/// `media_kit_libs_android_audio` (and `_video`) ships FFmpeg compiled with
/// `--disable-filters --enable-filter=overlay --enable-filter=equalizer`, omitting
/// libavfilter's `aresample` filter. FFmpeg's `equalizer` biquad filter only accepts
/// floating-point planar formats (`floatp`/`doublep`), so `s16`/`s32` inputs (FLAC, WAV)
/// fail filter graph configuration unless mpv converts them to `floatp` beforehand via
/// its built-in `format` filter (`libswresample`). For `floatp` codecs (MP3, AAC/M4A,
/// OGG Vorbis), `format=format=floatp` is a zero-copy no-op.
///
/// Preamp and loudness are applied through mpv's `volume` property (`100 * 10^(dB/20)`)
/// rather than `volume-gain` (which does not exist in libmpv 0.35.1), coordinated with
/// Android audio-focus ducking so ducking scales smoothly instead of clobbering preamp.
class EqualizerEngine {
  final Player player;
  NativePlayer get _native => player.platform as NativePlayer;

  bool _isSupported = true;
  bool get isSupported => _isSupported;
  final ValueNotifier<bool> isSupportedNotifier = ValueNotifier<bool>(true);
  final ValueNotifier<String?> unsupportedReasonNotifier =
      ValueNotifier<String?>(null);

  bool _isChainInstalled = false;
  bool _volumeMaxConfigured = false;
  String _currentAfGraph = '';
  double _currentAppliedVolume = -1.0;
  double _duckMultiplier = 1.0;

  EqState? _lastAppliedState;
  List<double> _currentBands = List<double>.filled(10, 0.0);
  bool _currentAutoPreamp = true;
  double _currentManualPreampDb = 0.0;
  double _currentLoudness = 0.0;
  double _currentEffectivePreamp = 0.0;

  Timer? _throttleTimer;
  int _lastEngineUpdateTime = 0;
  static const int _throttleMs = 150;

  bool _isApplying = false;
  bool _hasPendingLiveUpdate = false;

  StreamSubscription<Playlist>? _playlistSubscription;
  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<PlayerLog>? _logSubscription;
  StreamSubscription<String>? _errorSubscription;

  static const double maxVolumePercent = 400.0;

  EqualizerEngine({required this.player}) {
    _initEngineListeners();
  }

  /// Builds the mpv audio filter chain string for the 10-band equalizer.
  /// Pure function exposed for unit testing.
  static String buildGraphString(List<double> bands) {
    final eqFilters = List<String>.generate(10, (i) {
      final raw = bands.length > i ? bands[i] : 0.0;
      final gain = raw.clamp(-12.0, 12.0);
      final normalized = gain.abs() < 0.05 ? 0.0 : gain;
      final freq = kEqFrequencies[i];
      return 'equalizer@b$i=f=$freq:t=o:w=1:g=${normalized.toStringAsFixed(1)}';
    }).join(',');
    return 'format=format=floatp,@eq:lavfi=[$eqFilters]';
  }

  /// Converts a dB gain (preamp + loudness) into an mpv `volume` percentage:
  /// `percent = 100 * 10^(dB / 20)`.
  /// For preamp in [-12, 0] dB with loudness = 0 dB, returns [25.12, 100.0].
  static double dbToVolumePercent(
    double db, {
    double maxPercent = maxVolumePercent,
  }) {
    final pct = 100.0 * math.pow(10.0, db / 20.0);
    return pct.clamp(0.0, maxPercent).toDouble();
  }

  /// Computes auto or manual effective preamp in dB for the given bands.
  static double computeEffectivePreampDb({
    required List<double> bands,
    required bool autoPreamp,
    required double manualPreampDb,
  }) {
    if (autoPreamp) {
      double maxGain = 0.0;
      for (final g in bands) {
        if (g > maxGain) maxGain = g;
      }
      return -maxGain.clamp(0.0, 12.0);
    }
    return manualPreampDb.clamp(-12.0, 0.0);
  }

  void _initEngineListeners() {
    try {
      // Ensure equalizer stays applied across track changes (idempotent).
      _playlistSubscription = player.stream.playlist.listen((_) {
        if (_lastAppliedState != null && _lastAppliedState!.enabled) {
          apply(_lastAppliedState!);
        }
      });

      _playingSubscription = player.stream.playing.listen((isPlaying) {
        if (isPlaying &&
            _lastAppliedState != null &&
            _lastAppliedState!.enabled &&
            !_isChainInstalled) {
          apply(_lastAppliedState!);
        }
      });

      // Monitor libmpv logs/errors for genuine lavfi/equalizer filter failures.
      _logSubscription = player.stream.log.listen((entry) {
        _inspectMpvMessage('${entry.prefix}: ${entry.text}');
      });
      _errorSubscription = player.stream.error.listen(_inspectMpvMessage);
    } catch (e) {
      debugPrint('[EQ] Error setting up player stream listeners: $e');
    }
  }

  void _inspectMpvMessage(String text) {
    if (!_isSupported || !_isChainInstalled) return;
    final lower = text.toLowerCase();
    if (lower.contains('disabling filter eq because it has failed') ||
        (lower.contains('lavfi') &&
            lower.contains('failed to configure the filter graph'))) {
      _markUnsupported(
        'Audio filter graph was rejected by the playback engine ($text).',
      );
    }
  }

  void _markUnsupported(String reason) {
    if (!_isSupported) return;
    _isSupported = false;
    _isChainInstalled = false;
    unsupportedReasonNotifier.value = reason;
    isSupportedNotifier.value = false;
    debugPrint('[EQ] Marked unsupported: $reason');
  }

  Future<void> _ensureVolumeMaxConfigured() async {
    if (_volumeMaxConfigured) return;
    try {
      await _native.setProperty(
        'volume-max',
        maxVolumePercent.toStringAsFixed(0),
      );
      _volumeMaxConfigured = true;
    } catch (e) {
      debugPrint('[EQ] Could not configure volume-max: $e');
    }
  }

  double _computeTargetVolumePercent() {
    final enabled = _lastAppliedState?.enabled ?? false;
    final basePercent = enabled
        ? dbToVolumePercent(_currentEffectivePreamp + _currentLoudness)
        : 100.0;
    return (basePercent * _duckMultiplier).clamp(0.0, maxVolumePercent);
  }

  Future<void> _applyVolumeIfChanged({bool force = false}) async {
    await _ensureVolumeMaxConfigured();
    final target = _computeTargetVolumePercent();
    if (!force && (_currentAppliedVolume - target).abs() < 0.05) {
      return;
    }
    await _native.setProperty('volume', target.toStringAsFixed(2));
    _currentAppliedVolume = target;
  }

  /// Coordinates Android audio-focus ducking with the EQ preamp/loudness level.
  Future<void> setDucking(bool isDucked) async {
    _duckMultiplier = isDucked ? 0.4 : 1.0;
    try {
      await _applyVolumeIfChanged(force: true);
    } catch (e) {
      debugPrint('[EQ] Error applying ducking ($isDucked): $e');
    }
  }

  /// Reads back the active `af` property from libmpv (useful for verification).
  Future<String> readBackAf() async {
    try {
      return await _native.getProperty('af');
    } catch (e) {
      debugPrint('[EQ] Error reading back af: $e');
      return '';
    }
  }

  /// Reads back the active `volume` property from libmpv.
  Future<String> readBackVolume() async {
    try {
      return await _native.getProperty('volume');
    } catch (e) {
      debugPrint('[EQ] Error reading back volume: $e');
      return '';
    }
  }

  /// Idempotent application of equalizer state.
  /// Called once at startup (before first playback) and on every state change.
  Future<void> apply(EqState s) async {
    _lastAppliedState = s;
    _currentBands = List<double>.from(s.bands);
    _currentAutoPreamp = s.autoPreamp;
    _currentManualPreampDb = s.preampDb;
    _currentLoudness = s.loudnessDb;
    _currentEffectivePreamp = s.effectivePreampDb;

    if (!_isSupported) {
      debugPrint('[EQ] Skipped apply: equalizer marked unsupported');
      return;
    }

    try {
      if (!s.enabled) {
        _throttleTimer?.cancel();
        _hasPendingLiveUpdate = false;
        await _native.setProperty('af', '');
        _isChainInstalled = false;
        _currentAfGraph = '';
        await _applyVolumeIfChanged(force: true);
        final readback = await readBackAf();
        debugPrint(
          '[EQ] enabled=false: af cleared (readback="$readback", volume=${_currentAppliedVolume.toStringAsFixed(1)}%)',
        );
        return;
      }

      final graph = buildGraphString(s.bands);
      String readback = _currentAfGraph;
      if (!_isChainInstalled || graph != _currentAfGraph) {
        await _native.setProperty('af', graph);
        readback = await readBackAf();
        if (readback.isEmpty ||
            !readback.contains('lavfi') ||
            !readback.contains('equalizer')) {
          _markUnsupported(
            'Audio engine rejected the equalizer filter chain (af readback was empty).',
          );
          return;
        }
        _isChainInstalled = true;
        _currentAfGraph = graph;
      }

      await _applyVolumeIfChanged();
      debugPrint(
        '[EQ] enabled=true: af_readback="$readback" '
        'preamp=${s.effectivePreampDb.toStringAsFixed(1)}dB '
        'loudness=${s.loudnessDb.toStringAsFixed(1)}dB '
        'volume=${_currentAppliedVolume.toStringAsFixed(1)}%',
      );
    } catch (e) {
      debugPrint('[EQ] Error in apply(): $e');
    }
  }

  /// Live loudness update: adjusts mpv `volume` directly with zero `af` rebuild.
  Future<void> updateLoudnessLive(
    double loudnessDb,
    double effectivePreamp,
  ) async {
    if (!_isSupported || !(_lastAppliedState?.enabled ?? false)) return;

    _currentLoudness = loudnessDb.clamp(0.0, 12.0);
    _currentEffectivePreamp = effectivePreamp;

    try {
      await _applyVolumeIfChanged();
    } catch (e) {
      debugPrint('[EQ] Error in updateLoudnessLive: $e');
    }
  }

  /// Live band update throttled to at most once per 60 ms.
  /// Smoothly updates the active filter graph and auto-preamp while dragging a slider.
  Future<void> updateBandLive(
    int bandIndex,
    double gain,
    double effectivePreamp,
  ) async {
    if (!_isSupported || !(_lastAppliedState?.enabled ?? false)) return;

    if (bandIndex >= 0 && bandIndex < _currentBands.length) {
      _currentBands[bandIndex] = gain.clamp(-12.0, 12.0);
    }
    _currentEffectivePreamp = computeEffectivePreampDb(
      bands: _currentBands,
      autoPreamp: _currentAutoPreamp,
      manualPreampDb: _currentManualPreampDb,
    );

    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastEngineUpdateTime;

    if (elapsed < _throttleMs || _isApplying) {
      _hasPendingLiveUpdate = true;
      _throttleTimer?.cancel();
      final waitMs = math.max(15, _throttleMs - elapsed);
      _throttleTimer = Timer(Duration(milliseconds: waitMs), () {
        _applyLiveGraph();
      });
      return;
    }

    _throttleTimer?.cancel();
    _lastEngineUpdateTime = now;
    await _applyLiveGraph();
  }

  Future<void> _applyLiveGraph() async {
    if (!_isSupported || !(_lastAppliedState?.enabled ?? false)) return;
    if (_isApplying) {
      _hasPendingLiveUpdate = true;
      return;
    }

    _isApplying = true;
    _hasPendingLiveUpdate = false;
    try {
      final graph = buildGraphString(_currentBands);
      if (!_isChainInstalled || graph != _currentAfGraph) {
        await _native.setProperty('af', graph);
        _isChainInstalled = true;
        _currentAfGraph = graph;
      }
      await _applyVolumeIfChanged();
      _lastEngineUpdateTime = DateTime.now().millisecondsSinceEpoch;
    } catch (e) {
      debugPrint('[EQ] Error in _applyLiveGraph: $e');
    } finally {
      _isApplying = false;
      if (_hasPendingLiveUpdate) {
        _hasPendingLiveUpdate = false;
        _throttleTimer?.cancel();
        _throttleTimer = Timer(const Duration(milliseconds: _throttleMs), () {
          _applyLiveGraph();
        });
      }
    }
  }

  void dispose() {
    _throttleTimer?.cancel();
    _playlistSubscription?.cancel();
    _playingSubscription?.cancel();
    _logSubscription?.cancel();
    _errorSubscription?.cancel();
    isSupportedNotifier.dispose();
    unsupportedReasonNotifier.dispose();
  }
}

/// Riverpod provider exposing EqualizerEngine
final equalizerEngineProvider = Provider<EqualizerEngine>((ref) {
  final audioHandler = ref.watch(audioHandlerProvider);
  final engine = EqualizerEngine(player: audioHandler.player);
  audioHandler.onDuckingChanged = engine.setDucking;
  ref.onDispose(() {
    if (audioHandler.onDuckingChanged == engine.setDucking) {
      audioHandler.onDuckingChanged = null;
    }
    engine.dispose();
  });
  return engine;
});
