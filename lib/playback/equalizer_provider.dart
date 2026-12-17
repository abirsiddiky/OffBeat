import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../core/theme_provider.dart';
import 'equalizer_engine.dart';
import 'equalizer_state.dart';

const String kEqStatePrefKey = 'eq_state_v1';
const String kEqCustomPresetsPrefKey = 'eq_custom_presets_v1';

/// Manages custom user presets saved in SharedPreferences (max 10).
class CustomPresetsNotifier extends Notifier<List<EqPreset>> {
  @override
  List<EqPreset> build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(kEqCustomPresetsPrefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final list = jsonDecode(raw) as List<dynamic>;
        return list
            .map((e) => EqPreset.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        debugPrint('[EQ] Error loading custom presets: $e');
      }
    }
    return [];
  }

  Future<bool> savePreset(String name, List<double> bands) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return false;
    if (state.length >= 10) return false;

    final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
    final newPreset = EqPreset(
      id: id,
      name: trimmed.length > 20 ? trimmed.substring(0, 20) : trimmed,
      bands: List<double>.from(bands),
      isCustom: true,
    );

    final updated = [...state, newPreset];
    state = updated;
    await _persist();
    return true;
  }

  Future<void> deletePreset(String id) async {
    state = state.where((p) => p.id != id).toList();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      final jsonList = state.map((p) => p.toJson()).toList();
      await prefs.setString(kEqCustomPresetsPrefKey, jsonEncode(jsonList));
    } catch (e) {
      debugPrint('[EQ] Error persisting custom presets: $e');
    }
  }
}

final customPresetsProvider =
    NotifierProvider<CustomPresetsNotifier, List<EqPreset>>(() {
  return CustomPresetsNotifier();
});

/// Riverpod Notifier for the global equalizer state.
/// Loads and saves state to SharedPreferences under `eq_state_v1`.
/// Persistence is debounced by 400 ms.
class EqualizerNotifier extends Notifier<EqState> {
  Timer? _saveTimer;

  @override
  EqState build() {
    final prefs = ref.watch(sharedPreferencesProvider);
    final raw = prefs.getString(kEqStatePrefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final json = jsonDecode(raw) as Map<String, dynamic>;
        return EqState.fromJson(json);
      } catch (e) {
        debugPrint('[EQ] Error loading saved eq_state: $e');
      }
    }
    return const EqState();
  }

  Future<void> _saveNow() async {
    _saveTimer?.cancel();
    try {
      final prefs = ref.read(sharedPreferencesProvider);
      await prefs.setString(kEqStatePrefKey, jsonEncode(state.toJson()));
      debugPrint('[EQ] Persisted eq_state_v1 to SharedPreferences');
    } catch (e) {
      debugPrint('[EQ] Error saving eq_state: $e');
    }
  }

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 250), () {
      _saveNow();
    });
  }

  void setEnabled(bool enabled) {
    if (state.enabled == enabled) return;
    state = state.copyWith(enabled: enabled);
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setBands(List<double> bands, {String? presetId}) {
    state = state.copyWith(
      bands: bands,
      presetId: presetId ?? 'custom',
    );
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setBand(int index, double gain) {
    if (index < 0 || index >= 10) return;
    final newBands = List<double>.from(state.bands);
    newBands[index] = gain;
    state = state.copyWith(
      bands: newBands,
      presetId: 'custom',
    );
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setAutoPreamp(bool auto) {
    if (state.autoPreamp == auto) return;
    state = state.copyWith(autoPreamp: auto);
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setPreampDb(double db) {
    state = state.copyWith(preampDb: db.clamp(-12.0, 0.0));
    _scheduleSave();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setLoudnessDb(double db) {
    final clamped = db.clamp(0.0, 12.0);
    if (state.loudnessDb == clamped) return;
    state = state.copyWith(loudnessDb: clamped);
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void setPreset(EqPreset preset) {
    state = state.copyWith(
      bands: preset.bands,
      presetId: preset.id,
    );
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }

  void resetToFlat() {
    state = state.copyWith(
      bands: const [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
      presetId: 'flat',
      autoPreamp: true,
      preampDb: 0.0,
      loudnessDb: 0.0,
    );
    _saveNow();
    ref.read(equalizerEngineProvider).apply(state);
  }
}

final equalizerProvider = NotifierProvider<EqualizerNotifier, EqState>(() {
  return EqualizerNotifier();
});

/// Riverpod provider exposing hardware capability status
final equalizerSupportedProvider = Provider<bool>((ref) {
  final engine = ref.watch(equalizerEngineProvider);
  return engine.isSupported;
});
