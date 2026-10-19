import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/playback/equalizer_state.dart';

void main() {
  group('Equalizer State & Presets Tests', () {
    test('Default EqState is flat, disabled, autoPreamp true, loudnessDb 0.0', () {
      const state = EqState();
      expect(state.enabled, isFalse);
      expect(state.autoPreamp, isTrue);
      expect(state.preampDb, 0.0);
      expect(state.loudnessDb, 0.0);
      expect(state.presetId, 'flat');
      expect(state.bands.length, 10);
      expect(state.bands.every((b) => b == 0.0), isTrue);
      expect(state.effectivePreampDb, 0.0);
    });

    test('Loudness state copyWith and range check', () {
      var state = const EqState();
      expect(state.loudnessDb, 0.0);

      state = state.copyWith(loudnessDb: 6.5);
      expect(state.loudnessDb, 6.5);

      state = state.copyWith(loudnessDb: 12.0);
      expect(state.loudnessDb, 12.0);
    });

    test('Effective Preamp calculates -max(0, maxBandGain) on auto', () {
      // All zero
      var state = const EqState(
        autoPreamp: true,
        bands: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
      );
      expect(state.effectivePreampDb, 0.0);

      // Boosted band +6 dB -> Preamp must be -6 dB to prevent clipping
      state = state.copyWith(
        bands: [6.0, 5.0, 4.0, 2.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      );
      expect(state.effectivePreampDb, -6.0);

      // Only cut bands (all negative) -> max positive is 0, so Preamp is 0.0 dB
      state = state.copyWith(
        bands: [-6.0, -5.0, -4.0, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      );
      expect(state.effectivePreampDb, 0.0);
    });

    test('Manual Preamp clamps between -12.0 and 0.0 dB', () {
      var state = const EqState(autoPreamp: false, preampDb: -4.5);
      expect(state.effectivePreampDb, -4.5);

      state = const EqState(autoPreamp: false, preampDb: 5.0);
      expect(state.effectivePreampDb, 0.0);

      state = const EqState(autoPreamp: false, preampDb: -20.0);
      expect(state.effectivePreampDb, -12.0);
    });

    test('EqState toJson and fromJson roundtrip', () {
      final state = const EqState(
        enabled: true,
        bands: [4.5, 3.5, 2.5, 1.0, -0.5, -1.0, 0.5, 2.5, 3.5, 4.5],
        autoPreamp: false,
        preampDb: -3.5,
        loudnessDb: 4.0,
        presetId: 'rock',
      );

      final json = state.toJson();
      final restored = EqState.fromJson(json);

      expect(restored.enabled, isTrue);
      expect(restored.autoPreamp, isFalse);
      expect(restored.preampDb, -3.5);
      expect(restored.loudnessDb, 4.0);
      expect(restored.presetId, 'rock');
      expect(restored.bands, [4.5, 3.5, 2.5, 1.0, -0.5, -1.0, 0.5, 2.5, 3.5, 4.5]);
      expect(restored, equals(state));
    });

    test('Built-in presets list contains 13 required presets with 10 bands', () {
      expect(kBuiltInPresets.length, 13);
      for (final p in kBuiltInPresets) {
        expect(p.bands.length, 10, reason: 'Preset ${p.name} must have 10 bands');
        for (final gain in p.bands) {
          expect(gain, inInclusiveRange(-8.0, 8.0),
              reason: 'Band in preset ${p.name} must stay within +/- 8 dB');
        }
      }
    });

    test('EqPreset toJson and fromJson roundtrip', () {
      final preset = const EqPreset(
        id: 'custom_123',
        name: 'My Custom EQ',
        bands: [1.0, 2.0, 3.0, 4.0, 5.0, 4.0, 3.0, 2.0, 1.0, 0.0],
        isCustom: true,
      );

      final json = preset.toJson();
      final restored = EqPreset.fromJson(json);

      expect(restored.id, 'custom_123');
      expect(restored.name, 'My Custom EQ');
      expect(restored.bands, preset.bands);
      expect(restored.isCustom, isTrue);
    });
  });
}
