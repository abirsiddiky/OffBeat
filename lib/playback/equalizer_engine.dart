import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'audio_controller.dart';
import 'equalizer_state.dart';

/// Low-level audio equalizer engine controlling libmpv's FFmpeg equalizer filter chain.
///
/// Uses mpv's lavfi audio filter chain:
/// `lavfi=[equalizer=f=31:width_type=o:w=1:g=<g0>,...,equalizer=f=16000:width_type=o:w=1:g=<g9>]`
class EqualizerEngine {
  final Player player;
  NativePlayer get _native => player.platform as NativePlayer;

  final bool _isSupported = true;
  bool get isSupported => _isSupported;
  final ValueNotifier<bool> isSupportedNotifier = ValueNotifier<bool>(true);

  bool _isChainInstalled = false;
  String _currentAfGraph = '';
  EqState? _lastAppliedState;
  List<double> _currentBands = List<double>.filled(10, 0.0);
  double _currentLoudness = 0.0;
  double _currentEffectivePreamp = 0.0;

  Timer? _throttleTimer;
  int _lastEngineUpdateTime = 0;
  static const int _throttleMs = 50;

  StreamSubscription? _playlistSubscription;
  StreamSubscription? _playingSubscription;

  EqualizerEngine({required this.player}) {
    _initEngineListeners();
  }

  void _initEngineListeners() {
    try {
      // Re-apply equalizer whenever a new track starts playing or playlist changes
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
    } catch (e) {
      debugPrint('[EQ] Error setting up player stream listeners: $e');
    }
  }

  /// Builds the complete mpv audio filter chain string,
  /// including the 10 equalizer bands and the master volume gain in dB.
  String _buildGraphString(List<double> bands, double totalGainDb) {
    final buffer = StringBuffer();
    bool first = true;
    for (int i = 0; i < 10; i++) {
      final gain = (bands.length > i ? bands[i] : 0.0).clamp(-12.0, 12.0);
      if (gain.abs() < 0.05) continue;
      if (!first) buffer.write(',');
      first = false;
      final freq = kEqFrequencies[i];
      buffer.write('equalizer=f=$freq:t=o:w=1:g=${gain.toStringAsFixed(1)}');
    }

    // Master volume gain in dB: effective preamp + loudness
    if (totalGainDb.abs() >= 0.05) {
      if (!first) buffer.write(',');
      first = false;
      buffer.write('volume=${totalGainDb.toStringAsFixed(1)}dB');
    }

    return buffer.toString();
  }

  /// Idempotent application of equalizer state.
  /// Called once at startup (before first playback) and on every state change.
  Future<void> apply(EqState s) async {
    _lastAppliedState = s;
    _currentBands = List<double>.from(s.bands);
    _currentLoudness = s.loudnessDb;
    _currentEffectivePreamp = s.effectivePreampDb;

    if (!_isSupported) {
      debugPrint('[EQ] Skipped apply: equalizer marked unsupported');
      return;
    }

    try {
      if (!s.enabled) {
        _throttleTimer?.cancel();
        await _native.setProperty('af', '');
        _isChainInstalled = false;
        _currentAfGraph = '';
        debugPrint('[EQ] enabled=false: af filter chain cleared');
        return;
      }

      final totalGainDb = s.effectivePreampDb + s.loudnessDb;
      final graph = _buildGraphString(s.bands, totalGainDb);

      if (!_isChainInstalled || graph != _currentAfGraph) {
        await _native.setProperty('af', graph);
        _isChainInstalled = true;
        _currentAfGraph = graph;
      }
      debugPrint(
        '[EQ] enabled=true: af="$graph", preamp=${s.effectivePreampDb.toStringAsFixed(1)} dB, loudness=${s.loudnessDb.toStringAsFixed(1)} dB',
      );
    } catch (e) {
      debugPrint('[EQ] Error in apply(): $e');
    }
  }

  /// Live loudness update throttled to at most once per 50 ms.
  /// Smoothly updates the active filter graph while the user drags the loudness slider.
  Future<void> updateLoudnessLive(double loudnessDb, double effectivePreamp) async {
    if (!_isSupported) return;

    _currentLoudness = loudnessDb;
    _currentEffectivePreamp = effectivePreamp;

    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastEngineUpdateTime;

    if (elapsed < _throttleMs) {
      _throttleTimer?.cancel();
      _throttleTimer = Timer(Duration(milliseconds: _throttleMs - elapsed), () {
        _applyLiveGraph();
      });
      return;
    }

    _throttleTimer?.cancel();
    _lastEngineUpdateTime = now;
    await _applyLiveGraph();
  }

  /// Live band update throttled to at most once per 50 ms.
  /// Smoothly updates the active filter graph while the user drags a slider.
  Future<void> updateBandLive(int bandIndex, double gain, double effectivePreamp) async {
    if (!_isSupported) return;

    if (bandIndex >= 0 && bandIndex < _currentBands.length) {
      _currentBands[bandIndex] = gain;
    }
    _currentEffectivePreamp = effectivePreamp;

    final now = DateTime.now().millisecondsSinceEpoch;
    final elapsed = now - _lastEngineUpdateTime;

    if (elapsed < _throttleMs) {
      _throttleTimer?.cancel();
      _throttleTimer = Timer(Duration(milliseconds: _throttleMs - elapsed), () {
        _applyLiveGraph();
      });
      return;
    }

    _throttleTimer?.cancel();
    _lastEngineUpdateTime = now;
    await _applyLiveGraph();
  }

  Future<void> _applyLiveGraph() async {
    try {
      final totalGainDb = _currentEffectivePreamp + _currentLoudness;
      final graph = _buildGraphString(_currentBands, totalGainDb);
      if (!_isChainInstalled || graph != _currentAfGraph) {
        await _native.setProperty('af', graph);
        _isChainInstalled = true;
        _currentAfGraph = graph;
        debugPrint('[EQ] Live graph applied: af="$graph"');
      }
    } catch (e) {
      debugPrint('[EQ] Error in _applyLiveGraph: $e');
    }
  }

  void dispose() {
    _throttleTimer?.cancel();
    _playlistSubscription?.cancel();
    _playingSubscription?.cancel();
  }
}

/// Riverpod provider exposing EqualizerEngine
final equalizerEngineProvider = Provider<EqualizerEngine>((ref) {
  final audioHandler = ref.watch(audioHandlerProvider);
  final engine = EqualizerEngine(player: audioHandler.player);
  ref.onDispose(() => engine.dispose());
  return engine;
});
