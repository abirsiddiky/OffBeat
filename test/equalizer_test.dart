import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:offbeat/playback/equalizer_engine.dart';
import 'package:offbeat/playback/equalizer_state.dart';

void main() {
  group('EqualizerEngine.buildGraphString', () {
    test('builds format=format=floatp + 10-band labelled lavfi graph', () {
      const bands = [6.0, 5.0, 4.0, 2.0, 1.0, 0.0, -1.5, -3.0, 4.5, 12.0];
      final graph = EqualizerEngine.buildGraphString(bands);

      expect(graph, startsWith('format=format=floatp,@eq:lavfi=['));
      expect(graph, endsWith(']'));
      expect(graph, contains('equalizer@b0=f=31:t=o:w=1:g=6.0'));
      expect(graph, contains('equalizer@b5=f=1000:t=o:w=1:g=0.0'));
      expect(graph, contains('equalizer@b6=f=2000:t=o:w=1:g=-1.5'));
      expect(graph, contains('equalizer@b9=f=16000:t=o:w=1:g=12.0'));
      expect(graph.contains('volume='), isFalse);
    });

    test('clamps out-of-range gains to [-12, 12] and normalizes near-zero', () {
      const bands = [-25.0, 20.0, 0.03, -0.04, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
      final graph = EqualizerEngine.buildGraphString(bands);

      expect(graph, contains('equalizer@b0=f=31:t=o:w=1:g=-12.0'));
      expect(graph, contains('equalizer@b1=f=62:t=o:w=1:g=12.0'));
      expect(graph, contains('equalizer@b2=f=125:t=o:w=1:g=0.0'));
      expect(graph, contains('equalizer@b3=f=250:t=o:w=1:g=0.0'));
    });

    test('pads missing bands with 0.0 dB', () {
      final graph = EqualizerEngine.buildGraphString(const [3.0]);
      expect(graph, contains('equalizer@b0=f=31:t=o:w=1:g=3.0'));
      expect(graph, contains('equalizer@b9=f=16000:t=o:w=1:g=0.0'));
    });
  });

  group('EqualizerEngine volume & preamp math', () {
    test('dbToVolumePercent converts dB accurately', () {
      expect(EqualizerEngine.dbToVolumePercent(0.0), closeTo(100.0, 0.01));
      expect(EqualizerEngine.dbToVolumePercent(-6.0), closeTo(50.12, 0.05));
      expect(EqualizerEngine.dbToVolumePercent(-12.0), closeTo(25.12, 0.05));
      expect(EqualizerEngine.dbToVolumePercent(6.0), closeTo(199.53, 0.05));
      expect(
        EqualizerEngine.dbToVolumePercent(24.0, maxPercent: 400.0),
        equals(400.0),
      );
    });

    test('computeEffectivePreampDb auto mode returns -max(0, maxBandGain)', () {
      expect(
        EqualizerEngine.computeEffectivePreampDb(
          bands: const [6.0, 5.0, 4.0, 2.0, 1.0, 0.0, 0.0, 0.0, 0.0, 0.0],
          autoPreamp: true,
          manualPreampDb: -2.0,
        ),
        equals(-6.0),
      );
      expect(
        EqualizerEngine.computeEffectivePreampDb(
          bands: const [-6.0, -5.0, -4.0, -2.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
          autoPreamp: true,
          manualPreampDb: -2.0,
        ),
        equals(0.0),
      );
    });

    test('computeEffectivePreampDb manual mode clamps to [-12, 0]', () {
      expect(
        EqualizerEngine.computeEffectivePreampDb(
          bands: const [8.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
          autoPreamp: false,
          manualPreampDb: -4.5,
        ),
        equals(-4.5),
      );
      expect(
        EqualizerEngine.computeEffectivePreampDb(
          bands: const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
          autoPreamp: false,
          manualPreampDb: 5.0,
        ),
        equals(0.0),
      );
      expect(
        EqualizerEngine.computeEffectivePreampDb(
          bands: const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
          autoPreamp: false,
          manualPreampDb: -20.0,
        ),
        equals(-12.0),
      );
    });
  });

  group('EqState & EqPreset serialization', () {
    test('EqState round-trips through JSON cleanly', () {
      const original = EqState(
        enabled: true,
        bands: [6.0, 4.5, 2.0, 0.0, -1.0, 3.5, 1.0, 0.0, 2.5, 4.0],
        autoPreamp: false,
        preampDb: -3.5,
        loudnessDb: 2.0,
        presetId: 'custom',
      );
      final encoded = jsonEncode(original.toJson());
      final decoded = EqState.fromJson(
        jsonDecode(encoded) as Map<String, dynamic>,
      );

      expect(decoded, equals(original));
      expect(decoded.hashCode, equals(original.hashCode));
      expect(decoded.effectivePreampDb, equals(-3.5));
    });

    test('EqState.fromJson falls back safely on malformed or short bands', () {
      final decoded = EqState.fromJson(const {
        'enabled': true,
        'bands': [1.0, 2.0],
      });
      expect(decoded.enabled, isTrue);
      expect(decoded.bands, equals(List<double>.filled(10, 0.0)));
      expect(decoded.autoPreamp, isTrue);
      expect(decoded.presetId, equals('flat'));
    });

    test('EqPreset round-trips through JSON as custom preset', () {
      const preset = EqPreset(
        id: 'custom_123',
        name: 'Warm Studio',
        bands: [3.0, 2.0, 1.0, 0.0, 0.0, 1.0, 2.0, 2.5, 1.5, 0.5],
        isCustom: true,
      );
      final decoded = EqPreset.fromJson(preset.toJson());
      expect(decoded.id, equals('custom_123'));
      expect(decoded.name, equals('Warm Studio'));
      expect(decoded.bands, equals(preset.bands));
      expect(decoded.isCustom, isTrue);
    });
  });
}
