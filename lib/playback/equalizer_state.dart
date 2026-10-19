import 'package:flutter/foundation.dart';

/// Standard 10 octave band center frequencies in Hz
const List<int> kEqFrequencies = [31, 62, 125, 250, 500, 1000, 2000, 4000, 8000, 16000];

/// Display labels for the 10 bands
const List<String> kEqFrequencyLabels = [
  '31',
  '62',
  '125',
  '250',
  '500',
  '1k',
  '2k',
  '4k',
  '8k',
  '16k',
];

/// Preset configuration with gains for all 10 bands
class EqPreset {
  final String id;
  final String name;
  final List<double> bands;
  final bool isCustom;

  const EqPreset({
    required this.id,
    required this.name,
    required this.bands,
    this.isCustom = false,
  });

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'bands': bands,
  };

  factory EqPreset.fromJson(Map<String, dynamic> json) => EqPreset(
    id: json['id'] as String? ?? 'custom',
    name: json['name'] as String? ?? 'Custom',
    bands: (json['bands'] as List<dynamic>?)
            ?.map((e) => (e as num).toDouble())
            .toList() ??
        const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    isCustom: true,
  );
}

/// Built-in factory presets (dB for the 10 bands, low -> high; within +/-8 dB)
const List<EqPreset> kBuiltInPresets = [
  EqPreset(
    id: 'flat',
    name: 'Flat',
    bands: [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  ),
  EqPreset(
    id: 'bass_boost',
    name: 'Bass Boost',
    bands: [6.0, 5.0, 4.0, 2.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  ),
  EqPreset(
    id: 'bass_reducer',
    name: 'Bass Reducer',
    bands: [-6.0, -5.0, -4.0, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  ),
  EqPreset(
    id: 'treble_boost',
    name: 'Treble Boost',
    bands: [0.0, 0.0, 0.0, 0.0, 0.0, 1.0, 2.0, 4.0, 5.0, 6.0],
  ),
  EqPreset(
    id: 'vocal',
    name: 'Vocal',
    bands: [-2.0, -3.0, -3.0, 1.0, 3.0, 4.0, 3.0, 1.0, 0.0, -1.0],
  ),
  EqPreset(
    id: 'rock',
    name: 'Rock',
    bands: [4.5, 3.5, 2.5, 1.0, -0.5, -1.0, 0.5, 2.5, 3.5, 4.5],
  ),
  EqPreset(
    id: 'pop',
    name: 'Pop',
    bands: [-1.0, 1.0, 3.0, 4.0, 3.0, 0.0, -1.0, -1.0, 1.0, 2.0],
  ),
  EqPreset(
    id: 'jazz',
    name: 'Jazz',
    bands: [3.0, 2.0, 1.0, 2.0, -2.0, -2.0, 0.0, 1.0, 2.0, 3.0],
  ),
  EqPreset(
    id: 'classical',
    name: 'Classical',
    bands: [4.0, 3.0, 3.0, 2.0, -1.0, -1.0, 0.0, 2.0, 3.0, 3.0],
  ),
  EqPreset(
    id: 'electronic',
    name: 'Electronic',
    bands: [5.0, 4.0, 1.0, 0.0, -2.0, 2.0, 1.0, 1.0, 4.0, 5.0],
  ),
  EqPreset(
    id: 'hip_hop',
    name: 'Hip-Hop',
    bands: [5.0, 4.0, 1.0, 3.0, -1.0, -1.0, 1.0, -1.0, 2.0, 3.0],
  ),
  EqPreset(
    id: 'acoustic',
    name: 'Acoustic',
    bands: [4.0, 3.0, 2.0, 1.0, 2.0, 1.0, 2.0, 3.0, 3.0, 2.0],
  ),
  EqPreset(
    id: 'lounge',
    name: 'Lounge',
    bands: [-3.0, -1.0, 1.0, 2.0, 4.0, 2.0, 0.0, -1.0, 2.0, 1.0],
  ),
];

/// Global Equalizer State
@immutable
class EqState {
  final bool enabled;
  final List<double> bands;
  final bool autoPreamp;
  final double preampDb;
  final double loudnessDb;
  final String presetId;

  const EqState({
    this.enabled = false,
    this.bands = const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
    this.autoPreamp = true,
    this.preampDb = 0.0,
    this.loudnessDb = 0.0,
    this.presetId = 'flat',
  });

  /// Computes effective preamp in dB:
  /// Auto: -max(0.0, maxBandGain) to guarantee no clipping without an FFmpeg limiter.
  /// Manual: clamped to [-12.0, 0.0].
  double get effectivePreampDb {
    if (autoPreamp) {
      double maxGain = 0.0;
      for (final g in bands) {
        if (g > maxGain) maxGain = g;
      }
      return -maxGain;
    }
    return preampDb.clamp(-12.0, 0.0);
  }

  EqState copyWith({
    bool? enabled,
    List<double>? bands,
    bool? autoPreamp,
    double? preampDb,
    double? loudnessDb,
    String? presetId,
  }) {
    return EqState(
      enabled: enabled ?? this.enabled,
      bands: bands != null ? List<double>.unmodifiable(bands) : this.bands,
      autoPreamp: autoPreamp ?? this.autoPreamp,
      preampDb: preampDb ?? this.preampDb,
      loudnessDb: loudnessDb ?? this.loudnessDb,
      presetId: presetId ?? this.presetId,
    );
  }

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'bands': bands,
    'autoPreamp': autoPreamp,
    'preampDb': preampDb,
    'loudnessDb': loudnessDb,
    'presetId': presetId,
  };

  factory EqState.fromJson(Map<String, dynamic> json) {
    final rawBands = json['bands'] as List<dynamic>?;
    final bandsList = (rawBands != null && rawBands.length == 10)
        ? rawBands.map((e) => (e as num).toDouble()).toList()
        : const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];

    return EqState(
      enabled: json['enabled'] as bool? ?? false,
      bands: bandsList,
      autoPreamp: json['autoPreamp'] as bool? ?? true,
      preampDb: (json['preampDb'] as num?)?.toDouble() ?? 0.0,
      loudnessDb: (json['loudnessDb'] as num?)?.toDouble() ?? 0.0,
      presetId: json['presetId'] as String? ?? 'flat',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EqState &&
          runtimeType == other.runtimeType &&
          enabled == other.enabled &&
          listEquals(bands, other.bands) &&
          autoPreamp == other.autoPreamp &&
          preampDb == other.preampDb &&
          loudnessDb == other.loudnessDb &&
          presetId == other.presetId;

  @override
  int get hashCode =>
      enabled.hashCode ^
      Object.hashAll(bands) ^
      autoPreamp.hashCode ^
      preampDb.hashCode ^
      loudnessDb.hashCode ^
      presetId.hashCode;
}
