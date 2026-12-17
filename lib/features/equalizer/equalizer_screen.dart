import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/constants.dart';
import '../../core/motion.dart';
import '../../playback/eq_diagnostics.dart';
import '../../playback/equalizer_engine.dart';
import '../../playback/equalizer_provider.dart';
import '../../playback/equalizer_state.dart';

class EqualizerScreen extends ConsumerStatefulWidget {
  const EqualizerScreen({super.key});

  /// Factory route adhering to the app's Motion transition:
  /// SlideTransition + FadeTransition (350 ms in, 250 ms out).
  /// In low-end mode: pure FadeTransition only for 60 fps efficiency.
  static Route<void> route() {
    return PageRouteBuilder<void>(
      opaque: true,
      transitionDuration: Motion.slow,
      reverseTransitionDuration: Motion.normal,
      pageBuilder: (context, animation, secondaryAnimation) =>
          const EqualizerScreen(),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        if (Motion.of(context).disableAnimations) {
          return child;
        }
        final isLowEnd = Motion.isLowEnd;
        if (isLowEnd) {
          final fade = Tween<double>(begin: 0.85, end: 1.0).animate(
            CurvedAnimation(
              parent: animation,
              curve: animation.status == AnimationStatus.reverse
                  ? Motion.exit
                  : Motion.enter,
            ),
          );
          return FadeTransition(opacity: fade, child: child);
        }

        final curvedAnim = CurvedAnimation(
          parent: animation,
          curve: Motion.enter,
          reverseCurve: Motion.exit,
        );

        final slide = Tween<Offset>(
          begin: const Offset(0.0, 1.0),
          end: Offset.zero,
        ).animate(curvedAnim);

        final fade = Tween<double>(begin: 0.85, end: 1.0).animate(curvedAnim);

        return SlideTransition(
          position: slide,
          child: FadeTransition(opacity: fade, child: child),
        );
      },
    );
  }

  @override
  ConsumerState<EqualizerScreen> createState() => _EqualizerScreenState();
}

class _EqualizerScreenState extends ConsumerState<EqualizerScreen> {
  late final ValueNotifier<List<double>> _liveBandsNotifier;
  late final ValueNotifier<double> _liveLoudnessNotifier;
  final ValueNotifier<bool> _isDraggingSlider = ValueNotifier<bool>(false);

  @override
  void initState() {
    super.initState();
    final initialEq = ref.read(equalizerProvider);
    _liveBandsNotifier = ValueNotifier<List<double>>(
      List<double>.from(initialEq.bands),
    );
    _liveLoudnessNotifier = ValueNotifier<double>(initialEq.loudnessDb);
  }

  @override
  void dispose() {
    _liveBandsNotifier.dispose();
    _liveLoudnessNotifier.dispose();
    _isDraggingSlider.dispose();
    super.dispose();
  }

  void _syncLiveWithState(EqState eqState) {
    if (_isDraggingSlider.value) return;
    if (!listEquals(_liveBandsNotifier.value, eqState.bands)) {
      _liveBandsNotifier.value = List<double>.from(eqState.bands);
    }
    if ((_liveLoudnessNotifier.value - eqState.loudnessDb).abs() > 0.01) {
      _liveLoudnessNotifier.value = eqState.loudnessDb;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryTextColor = isDark ? AppColors.white : AppColors.navy;
    final surfaceColor =
        isDark ? AppColors.darkRaisedSurface : AppColors.lightRaisedSurface;
    final accentColor = isDark ? AppColors.white : AppColors.navy;

    final eqState = ref.watch(equalizerProvider);
    final customPresets = ref.watch(customPresetsProvider);
    final engine = ref.watch(equalizerEngineProvider);

    // Keep live bands and loudness in sync with state when updated externally
    _syncLiveWithState(eqState);

    return ValueListenableBuilder<bool>(
      valueListenable: engine.isSupportedNotifier,
      builder: (context, isSupported, _) {
        return Scaffold(
          backgroundColor: isDark
              ? AppColors.darkBackground
              : AppColors.lightBackground,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            leading: IconButton(
              icon: Icon(
                Icons.chevron_left_rounded,
                size: 30,
                color: primaryTextColor,
              ),
              onPressed: () => Navigator.of(context).pop(),
            ),
            title: Text(
              'Equalizer',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w600,
                color: primaryTextColor,
              ),
            ),
            actions: [
              if (kDebugMode)
                IconButton(
                  tooltip: 'EQ self-test',
                  icon: Icon(
                    Icons.hearing_rounded,
                    size: 22,
                    color: primaryTextColor,
                  ),
                  onPressed: () async {
                    if (!context.mounted) return;
                    final messenger = ScaffoldMessenger.of(context);
                    final report = await EqDiagnostics.runSelfTest(
                      onPhase: (phase) {
                        if (!context.mounted) return;
                        messenger.hideCurrentSnackBar();
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(phase),
                            duration: const Duration(seconds: 3),
                          ),
                        );
                      },
                    );
                    if (!context.mounted) return;
                    messenger.hideCurrentSnackBar();
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('EQ Self-Test (1 kHz +12 / -12 dB)'),
                        content: SizedBox(
                          width: double.maxFinite,
                          child: SingleChildScrollView(
                            child: SelectableText(
                              report,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              if (kDebugMode)
                IconButton(
                  tooltip: 'EQ diagnostics',
                  icon: Icon(
                    Icons.science_outlined,
                    size: 22,
                    color: primaryTextColor,
                  ),
                  onPressed: () async {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Running EQ diagnostics (check EQDIAG logcat)...',
                        ),
                      ),
                    );
                    final report = await EqDiagnostics.runAll();
                    if (!context.mounted) return;
                    showDialog<void>(
                      context: context,
                      builder: (ctx) => AlertDialog(
                        title: const Text('EQ Diagnostics'),
                        content: SizedBox(
                          width: double.maxFinite,
                          child: SingleChildScrollView(
                            child: SelectableText(
                              report,
                              style: const TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Close'),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              Padding(
                padding: const EdgeInsets.only(right: 16.0),
                child: Switch(
                  value: isSupported && eqState.enabled,
                  activeThumbColor: accentColor,
                  activeTrackColor: accentColor.withValues(alpha: 0.35),
                  inactiveThumbColor: AppColors.slate,
                  inactiveTrackColor: AppColors.slate.withValues(alpha: 0.20),
                  onChanged: isSupported
                      ? (val) {
                          HapticFeedback.selectionClick();
                          ref.read(equalizerProvider.notifier).setEnabled(val);
                        }
                      : null,
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: ValueListenableBuilder<bool>(
              valueListenable: _isDraggingSlider,
              builder: (context, isDragging, _) {
                return SingleChildScrollView(
                  physics: isDragging
                      ? const NeverScrollableScrollPhysics()
                      : const BouncingScrollPhysics(),
                  padding: const EdgeInsets.only(bottom: 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                  // Unsupported Warning Banner
                  if (!isSupported)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppSpacing.screenInset,
                        vertical: 8,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.red.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: AppColors.red.withValues(alpha: 0.3),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.info_outline_rounded,
                              color: AppColors.red,
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: ValueListenableBuilder<String?>(
                                valueListenable:
                                    engine.unsupportedReasonNotifier,
                                builder: (context, reason, _) {
                                  final msg = (reason != null &&
                                          reason.isNotEmpty)
                                      ? "Equalizer isn't supported by the audio engine on this device.\n$reason"
                                      : "Equalizer isn't supported by the audio engine on this device.";
                                  return Text(
                                    msg,
                                    style: const TextStyle(
                                      color: AppColors.red,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                  // Dimmed & Disabled Overlay when EQ is OFF
                  Opacity(
                    opacity: eqState.enabled ? 1.0 : 0.40,
                    child: IgnorePointer(
                      ignoring: !eqState.enabled || !isSupported,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Small helper hint when off
                          if (!eqState.enabled)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, bottom: 8),
                              child: Center(
                                child: Text(
                                  'Turn on to adjust',
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                    color: AppColors.slate,
                                  ),
                                ),
                              ),
                            ),

                          // 1. Response Curve Card
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.screenInset,
                            ),
                            child: Container(
                              height: 140,
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: RepaintBoundary(
                                child: ListenableBuilder(
                                  listenable: _liveBandsNotifier,
                                  builder: (context, _) {
                                    return CustomPaint(
                                      size: Size.infinite,
                                      painter: _EqCurvePainter(
                                        bands: _liveBandsNotifier.value,
                                        isDark: isDark,
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),

                          const SizedBox(height: 16),

                          // 2. Preset Chips (horizontal scroll view with horizontal padding 20 on scroll view)
                          SizedBox(
                            height: 44,
                            child: _buildPresetChips(
                              context,
                              ref,
                              eqState,
                              customPresets,
                              isDark,
                              accentColor,
                              primaryTextColor,
                            ),
                          ),

                          const SizedBox(height: 16),

                          // 3. 10 Vertical Sliders in a Row
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.screenInset,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 14,
                              ),
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(24),
                              ),
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final colWidth =
                                      (constraints.maxWidth / 10).clamp(
                                    26.0,
                                    38.0,
                                  );
                                  return Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: List.generate(10, (i) {
                                      return SizedBox(
                                        width: colWidth,
                                        child: _EqBandSliderColumn(
                                          bandIndex: i,
                                          liveBandsNotifier: _liveBandsNotifier,
                                          engine: engine,
                                          eqState: eqState,
                                          isDark: isDark,
                                          accentColor: accentColor,
                                          onDragStateChanged: (dragging) {
                                            _isDraggingSlider.value = dragging;
                                          },
                                          onCommit: (gain) {
                                            ref
                                                .read(equalizerProvider.notifier)
                                                .setBand(i, gain);
                                          },
                                        ),
                                      );
                                    }),
                                  );
                                },
                              ),
                            ),
                          ),

                          const SizedBox(height: 16),

                          // 4. Preamp Row Card
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.screenInset,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: _buildPreampSection(
                                context,
                                ref,
                                eqState,
                                isDark,
                                accentColor,
                                primaryTextColor,
                              ),
                            ),
                          ),

                          const SizedBox(height: 12),

                          // 5. Loudness Row Card
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.screenInset,
                            ),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: surfaceColor,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: _buildLoudnessSection(
                                context,
                                ref,
                                eqState,
                                engine,
                                isDark,
                                accentColor,
                                primaryTextColor,
                              ),
                            ),
                          ),

                          const SizedBox(height: 20),

                          // 6. Bottom Action Buttons: Reset & Save preset
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppSpacing.screenInset,
                            ),
                            child: Row(
                              children: [
                                // Reset button (outlined, sets Flat)
                                Expanded(
                                  child: OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: primaryTextColor,
                                      side: BorderSide(
                                        color: AppColors.slate.withValues(
                                          alpha: 0.35,
                                        ),
                                        width: 1.2,
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 14,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),
                                    onPressed: () {
                                      HapticFeedback.lightImpact();
                                      ref
                                          .read(equalizerProvider.notifier)
                                          .resetToFlat();
                                    },
                                    child: const Text(
                                      'Reset',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                // Save preset button (primary, dialog name <= 20)
                                Expanded(
                                  child: ElevatedButton(
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: accentColor,
                                      foregroundColor: isDark
                                          ? AppColors.navy
                                          : AppColors.white,
                                      elevation: 0,
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 14,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(20),
                                      ),
                                    ),
                                    onPressed: () {
                                      _showSavePresetDialog(
                                        context,
                                        ref,
                                        customPresets,
                                        _liveBandsNotifier.value,
                                      );
                                    },
                                    child: const Text(
                                      'Save preset',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 14,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  },
);
  }

  Widget _buildPresetChips(
    BuildContext context,
    WidgetRef ref,
    EqState eqState,
    List<EqPreset> customPresets,
    bool isDark,
    Color accentColor,
    Color primaryTextColor,
  ) {
    // Combine built-ins + custom presets
    final allPresets = <EqPreset>[...kBuiltInPresets, ...customPresets];

    // If current presetId is 'custom' and doesn't match any preset id, prepend "Custom" chip
    final isManualCustom = eqState.presetId == 'custom';

    return ListView.separated(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenInset),
      itemCount: allPresets.length + (isManualCustom ? 1 : 0),
      separatorBuilder: (_, _) => const SizedBox(width: 8),
      itemBuilder: (context, index) {
        if (isManualCustom && index == 0) {
          // Virtual "Custom" pill
          return _buildChipPill(
            title: 'Custom',
            isSelected: true,
            isDark: isDark,
            accentColor: accentColor,
            onTap: () {},
          );
        }

        final presetIndex = isManualCustom ? index - 1 : index;
        final preset = allPresets[presetIndex];
        final isSelected = eqState.presetId == preset.id;

        return _buildChipPill(
          title: preset.name,
          isSelected: isSelected,
          isDark: isDark,
          accentColor: accentColor,
          onTap: () {
            HapticFeedback.selectionClick();
            ref.read(equalizerProvider.notifier).setPreset(preset);
          },
          onLongPress: preset.isCustom
              ? () {
                  _confirmDeletePreset(context, ref, preset);
                }
              : null,
        );
      },
    );
  }

  Widget _buildChipPill({
    required String title,
    required bool isSelected,
    required bool isDark,
    required Color accentColor,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    final bgColor = isSelected ? accentColor : Colors.transparent;
    final fgColor = isSelected
        ? (isDark ? AppColors.navy : AppColors.white)
        : AppColors.slate;

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: ShapeDecoration(
          color: bgColor,
          shape: StadiumBorder(
            side: isSelected
                ? BorderSide.none
                : BorderSide(
                    color: AppColors.slate.withValues(alpha: 0.25),
                    width: 1.0,
                  ),
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          title,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
            color: fgColor,
          ),
        ),
      ),
    );
  }

  Widget _buildPreampSection(
    BuildContext context,
    WidgetRef ref,
    EqState eqState,
    bool isDark,
    Color accentColor,
    Color primaryTextColor,
  ) {
    final effectiveDb = eqState.effectivePreampDb;

    return Column(
      children: [
        Row(
          children: [
            Text(
              'Preamp',
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: primaryTextColor,
              ),
            ),
            const Spacer(),
            Text(
              'Auto',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w500,
                color: AppColors.slate,
              ),
            ),
            const SizedBox(width: 6),
            Switch(
              value: eqState.autoPreamp,
              activeThumbColor: accentColor,
              activeTrackColor: accentColor.withValues(alpha: 0.35),
              inactiveThumbColor: AppColors.slate,
              inactiveTrackColor: AppColors.slate.withValues(alpha: 0.20),
              onChanged: (val) {
                HapticFeedback.selectionClick();
                ref.read(equalizerProvider.notifier).setAutoPreamp(val);
              },
            ),
          ],
        ),
        Row(
          children: [
            Expanded(
              child: SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  trackHeight: 3.0,
                  activeTrackColor: eqState.autoPreamp
                      ? AppColors.slate.withValues(alpha: 0.3)
                      : accentColor,
                  inactiveTrackColor: AppColors.slate.withValues(alpha: 0.2),
                  thumbColor: eqState.autoPreamp ? AppColors.slate : accentColor,
                  thumbShape: const RoundSliderThumbShape(
                    enabledThumbRadius: 6.0,
                    disabledThumbRadius: 5.0,
                  ),
                  overlayShape: const RoundSliderOverlayShape(
                    overlayRadius: 14.0,
                  ),
                ),
                child: Slider(
                  value: effectiveDb.clamp(-12.0, 0.0),
                  min: -12.0,
                  max: 0.0,
                  divisions: 24,
                  onChanged: eqState.autoPreamp
                      ? null
                      : (val) {
                          ref
                              .read(equalizerProvider.notifier)
                              .setPreampDb(val);
                        },
                ),
              ),
            ),
            SizedBox(
              width: 58,
              child: Text(
                '${effectiveDb.toStringAsFixed(1)} dB',
                textAlign: TextAlign.end,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: primaryTextColor,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildLoudnessSection(
    BuildContext context,
    WidgetRef ref,
    EqState eqState,
    EqualizerEngine engine,
    bool isDark,
    Color accentColor,
    Color primaryTextColor,
  ) {
    return ValueListenableBuilder<double>(
      valueListenable: _liveLoudnessNotifier,
      builder: (context, liveLoudness, _) {
        final isActive = liveLoudness > 0.0;

        return Column(
          children: [
            Row(
              children: [
                Icon(
                  Icons.speed_rounded,
                  size: 18,
                  color: isActive ? accentColor : AppColors.slate,
                ),
                const SizedBox(width: 8),
                Text(
                  'Loudness',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: primaryTextColor,
                  ),
                ),
                const SizedBox(width: 8),
                AnimatedContainer(
                  duration: Motion.fast,
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: isActive
                        ? accentColor.withValues(alpha: 0.15)
                        : AppColors.slate.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    isActive ? 'Active' : 'Off',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: isActive ? accentColor : AppColors.slate,
                    ),
                  ),
                ),
                const Spacer(),
                if (isActive)
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _liveLoudnessNotifier.value = 0.0;
                      ref.read(equalizerProvider.notifier).setLoudnessDb(0.0);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                      child: Text(
                        'Reset',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w500,
                          color: AppColors.slate,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            Row(
              children: [
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3.0,
                      activeTrackColor: isActive
                          ? accentColor
                          : AppColors.slate.withValues(alpha: 0.3),
                      inactiveTrackColor: AppColors.slate.withValues(alpha: 0.2),
                      thumbColor: isActive ? accentColor : AppColors.slate,
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6.0,
                        disabledThumbRadius: 5.0,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 14.0,
                      ),
                    ),
                    child: Slider(
                      value: liveLoudness.clamp(0.0, 12.0),
                      min: 0.0,
                      max: 12.0,
                      divisions: 24,
                      onChangeStart: (_) {
                        _isDraggingSlider.value = true;
                      },
                      onChanged: (val) {
                        _liveLoudnessNotifier.value = val;
                        engine.updateLoudnessLive(val, eqState.effectivePreampDb);
                      },
                      onChangeEnd: (val) {
                        _isDraggingSlider.value = false;
                        ref.read(equalizerProvider.notifier).setLoudnessDb(val);
                      },
                    ),
                  ),
                ),
                SizedBox(
                  width: 58,
                  child: Text(
                    '${isActive ? "+" : ""}${liveLoudness.toStringAsFixed(1)} dB',
                    textAlign: TextAlign.end,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: primaryTextColor,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  void _showSavePresetDialog(
    BuildContext context,
    WidgetRef ref,
    List<EqPreset> customPresets,
    List<double> currentBands,
  ) {
    if (customPresets.length >= 10) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Maximum 10 custom presets reached. Delete one to save a new preset.',
          ),
        ),
      );
      return;
    }

    final controller = TextEditingController();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg =
        isDark ? AppColors.darkRaisedSurface : AppColors.lightRaisedSurface;
    final titleColor = isDark ? AppColors.white : AppColors.navy;

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: dialogBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Save preset',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: titleColor,
            ),
          ),
          content: TextField(
            controller: controller,
            maxLength: 20,
            autofocus: true,
            style: TextStyle(color: titleColor),
            decoration: InputDecoration(
              hintText: 'Preset name (max 20 chars)',
              hintStyle: TextStyle(
                color: AppColors.slate.withValues(alpha: 0.6),
              ),
              counterStyle: const TextStyle(color: AppColors.slate),
              focusedBorder: UnderlineInputBorder(
                borderSide: BorderSide(color: titleColor),
              ),
            ),
          ),
          actionsPadding: const EdgeInsets.only(right: 16, bottom: 12),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: AppColors.slate,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () async {
                final name = controller.text.trim();
                if (name.isEmpty) return;
                Navigator.pop(ctx);
                final saved = await ref
                    .read(customPresetsProvider.notifier)
                    .savePreset(name, currentBands);
                if (saved && context.mounted) {
                  // Switch preset to this new custom preset
                  final updatedList = ref.read(customPresetsProvider);
                  if (updatedList.isNotEmpty) {
                    ref
                        .read(equalizerProvider.notifier)
                        .setPreset(updatedList.last);
                  }
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Preset "$name" saved')),
                  );
                }
              },
              child: Text(
                'Save',
                style: TextStyle(
                  color: titleColor,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  void _confirmDeletePreset(
    BuildContext context,
    WidgetRef ref,
    EqPreset preset,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dialogBg =
        isDark ? AppColors.darkRaisedSurface : AppColors.lightRaisedSurface;
    final titleColor = isDark ? AppColors.white : AppColors.navy;

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: dialogBg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
          ),
          title: Text(
            'Delete preset?',
            style: TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: titleColor,
            ),
          ),
          content: Text(
            'Delete "${preset.name}"? This cannot be undone.',
            style: TextStyle(
              fontSize: 14,
              color: titleColor.withValues(alpha: 0.8),
            ),
          ),
          actionsPadding: const EdgeInsets.only(right: 16, bottom: 12),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: AppColors.slate,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            TextButton(
              onPressed: () {
                HapticFeedback.mediumImpact();
                Navigator.pop(ctx);
                ref
                    .read(customPresetsProvider.notifier)
                    .deletePreset(preset.id);
                // If this preset was active, switch presetId to custom
                final currentEq = ref.read(equalizerProvider);
                if (currentEq.presetId == preset.id) {
                  ref
                      .read(equalizerProvider.notifier)
                      .setBands(currentEq.bands, presetId: 'custom');
                }
              },
              child: const Text(
                'Delete',
                style: TextStyle(
                  color: AppColors.red,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Custom response curve painter with Catmull-Rom cubic spline interpolation,
/// faint grid lines (+12, +6, 0, -6, -12 dB), log-frequency spacing, and soft gradient fill.
class _EqCurvePainter extends CustomPainter {
  final List<double> bands;
  final bool isDark;

  const _EqCurvePainter({
    required this.bands,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    const padX = 16.0;
    const padY = 16.0;
    final usableW = w - 2 * padX;
    final usableH = h - 2 * padY;
    final centerY = h / 2.0;

    final gridPaint = Paint()
      ..color = AppColors.slate.withValues(alpha: 0.15)
      ..strokeWidth = 0.8
      ..style = PaintingStyle.stroke;

    final centerGridPaint = Paint()
      ..color = AppColors.slate.withValues(alpha: 0.35)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;

    // Grid lines: +12, +6, 0, -6, -12 dB
    canvas.drawLine(Offset(padX, padY), Offset(w - padX, padY), gridPaint);
    final yPlus6 = centerY - 0.5 * (centerY - padY);
    canvas.drawLine(Offset(padX, yPlus6), Offset(w - padX, yPlus6), gridPaint);
    canvas.drawLine(
      Offset(padX, centerY),
      Offset(w - padX, centerY),
      centerGridPaint,
    );
    final yMinus6 = centerY + 0.5 * (centerY - padY);
    canvas.drawLine(
      Offset(padX, yMinus6),
      Offset(w - padX, yMinus6),
      gridPaint,
    );
    canvas.drawLine(
      Offset(padX, h - padY),
      Offset(w - padX, h - padY),
      gridPaint,
    );

    // Compute the 10 points
    final points = <Offset>[];
    for (int i = 0; i < 10; i++) {
      final x = padX + (i / 9.0) * usableW;
      final gain = bands.length > i ? bands[i].clamp(-12.0, 12.0) : 0.0;
      final y = centerY - (gain / 12.0) * (centerY - padY);
      points.add(Offset(x, y));
    }

    // Build Catmull-Rom spline curve
    final curvePath = Path();
    curvePath.moveTo(points[0].dx, points[0].dy);

    for (int i = 0; i < points.length - 1; i++) {
      final p0 = i > 0 ? points[i - 1] : points[i];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = i < points.length - 2 ? points[i + 2] : p2;

      final cp1x = p1.dx + (p2.dx - p0.dx) / 6.0;
      final cp1y = (p1.dy + (p2.dy - p0.dy) / 6.0).clamp(padY, h - padY);
      final cp2x = p2.dx - (p3.dx - p1.dx) / 6.0;
      final cp2y = (p2.dy - (p3.dy - p1.dy) / 6.0).clamp(padY, h - padY);

      curvePath.cubicTo(cp1x, cp1y, cp2x, cp2y, p2.dx, p2.dy);
    }

    // Soft gradient fill under curve
    final fillPath = Path.from(curvePath);
    fillPath.lineTo(points.last.dx, h - padY);
    fillPath.lineTo(points.first.dx, h - padY);
    fillPath.close();

    final accentColor = isDark ? AppColors.white : AppColors.navy;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          accentColor.withValues(alpha: 0.22),
          accentColor.withValues(alpha: 0.02),
        ],
      ).createShader(Rect.fromLTWH(0, padY, w, usableH))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // Stroke path
    final strokePaint = Paint()
      ..color = accentColor
      ..strokeWidth = 2.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(curvePath, strokePaint);

    // Node dots at each band position
    final dotFillPaint = Paint()..color = accentColor;
    final dotInnerPaint = Paint()
      ..color =
          isDark ? AppColors.darkRaisedSurface : AppColors.lightRaisedSurface;

    for (final pt in points) {
      canvas.drawCircle(pt, 3.5, dotFillPaint);
      canvas.drawCircle(pt, 1.8, dotInnerPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter oldDelegate) {
    return !listEquals(bands, oldDelegate.bands) || isDark != oldDelegate.isDark;
  }
}

/// A single vertical band slider column with:
/// - Top dB text (10 sp)
/// - Custom interactive vertical slider (~200 dp high, 3 dp track, small thumb, snap to 0, haptic crossing)
/// - Bottom frequency label (11 sp)
/// Double-tap anywhere on the column resets band to 0 dB.
class _EqBandSliderColumn extends StatefulWidget {
  final int bandIndex;
  final ValueNotifier<List<double>> liveBandsNotifier;
  final EqualizerEngine engine;
  final EqState eqState;
  final bool isDark;
  final Color accentColor;
  final ValueChanged<bool> onDragStateChanged;
  final ValueChanged<double> onCommit;

  const _EqBandSliderColumn({
    required this.bandIndex,
    required this.liveBandsNotifier,
    required this.engine,
    required this.eqState,
    required this.isDark,
    required this.accentColor,
    required this.onDragStateChanged,
    required this.onCommit,
  });

  @override
  State<_EqBandSliderColumn> createState() => _EqBandSliderColumnState();
}

class _EqBandSliderColumnState extends State<_EqBandSliderColumn> {
  double _lastSteppedVal = 0.0;

  @override
  void initState() {
    super.initState();
    _lastSteppedVal = widget.liveBandsNotifier.value.length > widget.bandIndex
        ? widget.liveBandsNotifier.value[widget.bandIndex]
        : 0.0;
  }

  @override
  void didUpdateWidget(covariant _EqBandSliderColumn oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liveBandsNotifier.value.length > widget.bandIndex) {
      _lastSteppedVal = widget.liveBandsNotifier.value[widget.bandIndex];
    }
  }

  void _handleVerticalDrag(double localY, double totalHeight) {
    const pad = 10.0;
    final usableH = totalHeight - 2 * pad;
    final fraction = 1.0 - ((localY - pad) / usableH).clamp(0.0, 1.0);
    final rawDb = -12.0 + fraction * 24.0;

    // Step 0.5 dB
    double steppedDb = (rawDb * 2.0).round() / 2.0;

    // Snap to 0 dB
    if (steppedDb.abs() <= 0.25) {
      steppedDb = 0.0;
    }

    // Haptic feedback when crossing 0 dB
    if ((_lastSteppedVal < 0 && steppedDb >= 0) ||
        (_lastSteppedVal > 0 && steppedDb <= 0)) {
      HapticFeedback.selectionClick();
    }

    _lastSteppedVal = steppedDb;

    // Update live notifier
    final currentList = List<double>.from(widget.liveBandsNotifier.value);
    currentList[widget.bandIndex] = steppedDb;
    widget.liveBandsNotifier.value = currentList;

    // Send throttled live update to audio engine
    widget.engine.updateBandLive(
      widget.bandIndex,
      steppedDb,
      widget.eqState.effectivePreampDb,
    );
  }

  void _resetToZero() {
    HapticFeedback.lightImpact();
    _lastSteppedVal = 0.0;
    final currentList = List<double>.from(widget.liveBandsNotifier.value);
    currentList[widget.bandIndex] = 0.0;
    widget.liveBandsNotifier.value = currentList;

    widget.engine.updateBandLive(
      widget.bandIndex,
      0.0,
      widget.eqState.effectivePreampDb,
    );
    widget.onCommit(0.0);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.liveBandsNotifier,
      builder: (context, _) {
        final gain = widget.liveBandsNotifier.value.length > widget.bandIndex
            ? widget.liveBandsNotifier.value[widget.bandIndex]
            : 0.0;

        final gainText = gain > 0
            ? '+${gain.toStringAsFixed(gain % 1 == 0 ? 0 : 1)}'
            : gain.toStringAsFixed(gain % 1 == 0 ? 0 : 1);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onDoubleTap: _resetToZero,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 1. dB value text on top (10 sp)
              SizedBox(
                height: 16,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    gainText,
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: gain != 0.0
                          ? widget.accentColor
                          : AppColors.slate.withValues(alpha: 0.8),
                    ),
                  ),
                ),
              ),

              const SizedBox(height: 4),

              // 2. Vertical slider track and thumb (~200 dp)
              SizedBox(
                height: 200,
                width: double.infinity,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final h = constraints.maxHeight;
                    return Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (event) {
                        widget.onDragStateChanged(true);
                        _handleVerticalDrag(event.localPosition.dy, h);
                      },
                      onPointerMove: (event) {
                        _handleVerticalDrag(event.localPosition.dy, h);
                      },
                      onPointerUp: (event) {
                        widget.onDragStateChanged(false);
                        widget.onCommit(_lastSteppedVal);
                      },
                      onPointerCancel: (event) {
                        widget.onDragStateChanged(false);
                        widget.onCommit(_lastSteppedVal);
                      },
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onDoubleTap: _resetToZero,
                        child: CustomPaint(
                          size: Size(double.infinity, h),
                          painter: _BandSliderPainter(
                            gain: gain,
                            isDark: widget.isDark,
                            accentColor: widget.accentColor,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),

              const SizedBox(height: 6),

              // 3. Frequency label at the bottom (11 sp)
              SizedBox(
                height: 16,
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    kEqFrequencyLabels[widget.bandIndex],
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.slate,
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _BandSliderPainter extends CustomPainter {
  final double gain; // -12 .. +12
  final bool isDark;
  final Color accentColor;

  const _BandSliderPainter({
    required this.gain,
    required this.isDark,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const pad = 10.0;
    final usableH = size.height - 2 * pad;
    final centerX = size.width / 2.0;
    final centerY = size.height / 2.0;

    // Thumb position Y
    final fraction = (gain + 12.0) / 24.0;
    final thumbY = pad + (1.0 - fraction) * usableH;

    // Inactive track (slate 30%, 3 dp)
    final inactivePaint = Paint()
      ..color = AppColors.slate.withValues(alpha: 0.30)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;

    canvas.drawLine(
      Offset(centerX, pad),
      Offset(centerX, size.height - pad),
      inactivePaint,
    );

    // Active track: from 0 dB line (centerY) to thumb position
    if ((thumbY - centerY).abs() > 1.5) {
      final activePaint = Paint()
        ..color = accentColor
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(
        Offset(centerX, centerY),
        Offset(centerX, thumbY),
        activePaint,
      );
    }

    // 0 dB center tick mark
    final centerTickPaint = Paint()
      ..color = AppColors.slate.withValues(alpha: 0.50)
      ..strokeWidth = 1.5;

    canvas.drawLine(
      Offset(centerX - 4.5, centerY),
      Offset(centerX + 4.5, centerY),
      centerTickPaint,
    );

    // Thumb shadow
    final thumbShadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.25)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5);

    canvas.drawCircle(Offset(centerX, thumbY + 1.0), 6.5, thumbShadowPaint);

    // Thumb outer circle
    final thumbPaint = Paint()..color = accentColor;
    canvas.drawCircle(Offset(centerX, thumbY), 6.5, thumbPaint);

    // Thumb inner dot
    final innerDotPaint = Paint()
      ..color =
          isDark ? AppColors.darkRaisedSurface : AppColors.lightRaisedSurface;
    canvas.drawCircle(Offset(centerX, thumbY), 2.2, innerDotPaint);
  }

  @override
  bool shouldRepaint(covariant _BandSliderPainter oldDelegate) {
    return oldDelegate.gain != gain ||
        oldDelegate.isDark != isDark ||
        oldDelegate.accentColor != accentColor;
  }
}
