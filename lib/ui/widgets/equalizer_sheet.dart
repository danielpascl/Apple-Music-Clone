import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../services/equalizer_service.dart';
import '../apple_theme.dart';

/// Opens the equalizer sheet.
///
/// The band count and gain range come from the device, not from a fixed table:
/// Android hands out five bands on most phones but four or ten on some, with a
/// range anywhere from ±10 dB to ±15 dB. Everything here is built from
/// [EqualizerService.bands] so an unusual device still gets a usable sheet.
Future<void> showEqualizerOptions(BuildContext context) {
  return showCupertinoModalPopup<void>(
    context: context,
    builder: (_) => const _EqualizerSheet(),
  );
}

/// Sums up the equalizer for the settings row's detail slot.
String equalizerDetail(EqualizerService? eq) {
  if (eq == null || !eq.isSupported) return 'Unavailable';
  if (!eq.enabled) return 'Off';
  if (!eq.isReady) return 'On';
  return equalizerPresetLabel(eq.preset);
}

class _EqualizerSheet extends StatelessWidget {
  const _EqualizerSheet();

  static const _presets = <EqualizerPreset>[
    EqualizerPreset.flat,
    EqualizerPreset.bass,
    EqualizerPreset.vocal,
    EqualizerPreset.treble,
  ];

  @override
  Widget build(BuildContext context) {
    final eq = context.watch<EqualizerService>();

    return Container(
      decoration: BoxDecoration(
        color: AppleColors.groupedElevatedOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      padding: const EdgeInsets.only(bottom: 12),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const _Grabber(),
              Padding(
                padding: const EdgeInsets.fromLTRB(22, 4, 22, 14),
                child: Row(
                  children: [
                    Text('Equalizer', style: AppleText.title3(context)),
                    const Spacer(),
                    CupertinoButton(
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(44, 32),
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Done',
                        style: AppleText.callout(context).copyWith(
                          color: AppleColors.brandOf(context),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (!eq.isSupported || eq.error != null)
                _Notice(
                  text: eq.error == null
                      ? 'The equalizer is unavailable because it can stop '
                            'playback on some Android devices.'
                      : 'The equalizer could not be opened on this device.',
                )
              else if (!eq.isReady)
                const _Notice(
                  text: 'Play a song to load the equalizer for this device.',
                )
              else
                ..._controls(context, eq),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _controls(BuildContext context, EqualizerService eq) {
    final preset = eq.preset;
    final custom = preset == EqualizerPreset.custom;
    return <Widget>[
      _Section(
        title: 'Enable',
        footnote: eq.enabled
            ? 'Gains apply to everything the app plays.'
            : 'Your curve is kept while this is off.',
        children: [
          _Choice(
            label: 'Off',
            selected: !eq.enabled,
            onTap: () => eq.setEnabled(false),
          ),
          _Choice(
            label: 'On',
            selected: eq.enabled,
            onTap: () => eq.setEnabled(true),
          ),
        ],
      ),
      _Section(
        title: 'Preset',
        trailing: eq.gains.every((g) => g == 0)
            ? null
            : _TextAction(label: 'Reset', onTap: eq.reset),
        children: [
          for (final entry in _presets)
            _Choice(
              label: equalizerPresetLabel(entry),
              selected: preset == entry,
              onTap: () => eq.applyPreset(entry),
            ),
          if (custom)
            _Choice(
              label: equalizerPresetLabel(EqualizerPreset.custom),
              selected: true,
              onTap: () {},
            ),
        ],
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 14, 22, 4),
        child: _BandRow(eq: eq),
      ),
    ];
  }
}

/// The faders, one column per band the device reported.
class _BandRow extends StatelessWidget {
  const _BandRow({required this.eq});

  final EqualizerService eq;

  @override
  Widget build(BuildContext context) {
    final bands = eq.bands;
    // A wide device with ten bands would squeeze the labels, so let the row
    // scroll instead of shrinking past the point of readability.
    final inner = Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        for (var i = 0; i < bands.length; i++)
          Expanded(
            child: _BandColumn(
              label: equalizerBandLabel(bands[i].centerFrequency),
              gain: eq.gains[i],
              minDecibels: eq.minDecibels,
              maxDecibels: eq.maxDecibels,
              enabled: eq.enabled,
              onChanged: (db) => eq.setGain(i, db),
            ),
          ),
      ],
    );

    if (bands.length <= 5) return inner;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: SizedBox(width: bands.length * 64, child: inner),
    );
  }
}

class _BandColumn extends StatelessWidget {
  const _BandColumn({
    required this.label,
    required this.gain,
    required this.minDecibels,
    required this.maxDecibels,
    required this.enabled,
    required this.onChanged,
  });

  final String label;
  final double gain;
  final double minDecibels;
  final double maxDecibels;
  final bool enabled;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final dim = !enabled;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          equalizerGainLabel(gain),
          style: AppleText.caption2(context).copyWith(
            color: dim
                ? AppleColors.tertiaryLabelOf(context)
                : AppleColors.secondaryLabelOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
        const SizedBox(height: 6),
        _Fader(
          minDecibels: minDecibels,
          maxDecibels: maxDecibels,
          value: gain,
          enabled: enabled,
          onChanged: onChanged,
        ),
        const SizedBox(height: 6),
        Text(
          label,
          maxLines: 1,
          style: AppleText.caption2(context).copyWith(
            color: AppleColors.tertiaryLabelOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

/// A vertical fader from [minDecibels] at the bottom to [maxDecibels] at the
/// top, with a tick at 0 dB so a flat curve reads as flat at a glance.
class _Fader extends StatelessWidget {
  const _Fader({
    required this.value,
    required this.minDecibels,
    required this.maxDecibels,
    required this.enabled,
    required this.onChanged,
  });

  static const _height = 150.0;
  static const _width = 40.0;
  static const _thumbRadius = 11.0;

  final double value;
  final double minDecibels;
  final double maxDecibels;
  final bool enabled;
  final ValueChanged<double> onChanged;

  double get _span =>
      (maxDecibels - minDecibels).abs() < 0.001 ? 1 : maxDecibels - minDecibels;

  double get _fraction =>
      ((value - minDecibels) / _span).clamp(0.0, 1.0).toDouble();

  double _fractionAt(double dy) {
    final travel = _height - _thumbRadius * 2;
    if (travel <= 0) return 0.5;
    // The top of the track is the loudest, so the fraction counts up from the
    // bottom: `1 - dy`.
    return (1 - (dy - _thumbRadius) / travel).clamp(0.0, 1.0);
  }

  void _emit(double fraction) => onChanged(
    (minDecibels + fraction * _span).clamp(minDecibels, maxDecibels),
  );

  @override
  Widget build(BuildContext context) {
    final brand = AppleColors.brandOf(context);
    final active = enabled ? brand : AppleColors.tertiaryLabelOf(context);

    return SizedBox(
      width: _width,
      height: _height,
      child: LayoutBuilder(
        builder: (context, constraints) => Semantics(
          slider: enabled,
          value: equalizerGainLabel(value),
          onIncrease: enabled
              ? () => _emit((_fraction + 0.05).clamp(0.0, 1.0))
              : null,
          onDecrease: enabled
              ? () => _emit((_fraction - 0.05).clamp(0.0, 1.0))
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // A vertical fader has no horizontal competition inside the sheet,
            // and the sheet's scroll view is vertical — so the fader claims the
            // gesture outright rather than fighting it.
            onVerticalDragStart: !enabled
                ? null
                : (d) => _emit(_fractionAt(d.localPosition.dy)),
            onVerticalDragUpdate: !enabled
                ? null
                : (d) => _emit(_fractionAt(d.localPosition.dy)),
            onTapDown: !enabled
                ? null
                : (d) => _emit(_fractionAt(d.localPosition.dy)),
            child: CustomPaint(
              size: Size(constraints.maxWidth, constraints.maxHeight),
              painter: _FaderPainter(
                fraction: _fraction,
                activeColor: active,
                trackColor: AppleColors.fillOf(context),
                tickColor: AppleColors.separatorOf(context),
                zeroFraction: ((0 - minDecibels) / _span).clamp(0.0, 1.0),
                thumbRadius: _thumbRadius,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FaderPainter extends CustomPainter {
  _FaderPainter({
    required this.fraction,
    required this.activeColor,
    required this.trackColor,
    required this.tickColor,
    required this.zeroFraction,
    required this.thumbRadius,
  });

  final double fraction;
  final Color activeColor;
  final Color trackColor;
  final Color tickColor;
  final double zeroFraction;
  final double thumbRadius;

  static const _trackWidth = 3.0;
  static const _tickWidth = 16.0;

  @override
  void paint(Canvas canvas, Size size) {
    final centreX = size.width / 2;
    final top = thumbRadius;
    final bottom = size.height - thumbRadius;
    if (bottom <= top) return;

    final travel = bottom - top;
    final thumbY = bottom - travel * fraction;
    final zeroY = bottom - travel * zeroFraction;

    canvas.drawRRect(
      RRect.fromLTRBR(
        centreX - _trackWidth / 2,
        top,
        centreX + _trackWidth / 2,
        bottom,
        const Radius.circular(_trackWidth / 2),
      ),
      Paint()..color = trackColor,
    );

    canvas.drawLine(
      Offset(centreX - _tickWidth / 2, zeroY),
      Offset(centreX + _tickWidth / 2, zeroY),
      Paint()
        ..color = tickColor
        ..strokeWidth = 1,
    );

    // The filled stretch runs from the neutral line to the thumb, so a boost
    // reads as a bar above 0 dB and a cut as one below it.
    if ((thumbY - zeroY).abs() > 0.5) {
      canvas.drawRRect(
        RRect.fromLTRBR(
          centreX - _trackWidth / 2,
          thumbY < zeroY ? thumbY : zeroY,
          centreX + _trackWidth / 2,
          thumbY < zeroY ? zeroY : thumbY,
          const Radius.circular(_trackWidth / 2),
        ),
        Paint()..color = activeColor,
      );
    }

    canvas.drawCircle(
      Offset(centreX, thumbY),
      thumbRadius,
      Paint()..color = activeColor,
    );
  }

  @override
  bool shouldRepaint(_FaderPainter old) =>
      old.fraction != fraction ||
      old.activeColor != activeColor ||
      old.trackColor != trackColor ||
      old.tickColor != tickColor ||
      old.zeroFraction != zeroFraction ||
      old.thumbRadius != thumbRadius;
}

class _Notice extends StatelessWidget {
  const _Notice({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 4, 22, 28),
      child: Text(
        text,
        style: AppleText.footnote(
          context,
        ).copyWith(color: AppleColors.secondaryLabelOf(context)),
      ),
    );
  }
}

class _Grabber extends StatelessWidget {
  const _Grabber();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Container(
        margin: const EdgeInsets.only(top: 8, bottom: 10),
        width: 36,
        height: 5,
        decoration: BoxDecoration(
          color: AppleColors.quaternaryLabelOf(context),
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({
    required this.title,
    required this.children,
    this.footnote,
    this.trailing,
  });

  final String title;
  final List<Widget> children;
  final String? footnote;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(22, 12, 22, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                title.toUpperCase(),
                style: AppleText.caption2(context).copyWith(
                  color: AppleColors.secondaryLabelOf(context),
                  letterSpacing: 0.6,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 9),
          Wrap(spacing: 8, runSpacing: 8, children: children),
          if (footnote != null) ...[
            const SizedBox(height: 9),
            Text(
              footnote!,
              style: AppleText.caption2(
                context,
              ).copyWith(color: AppleColors.tertiaryLabelOf(context)),
            ),
          ],
        ],
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = AppleColors.brandOf(context);
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? brand.withValues(alpha: 0.16)
              : AppleColors.fillOf(context),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected
                ? brand.withValues(alpha: 0.55)
                : const Color(0x00000000),
          ),
        ),
        child: Text(
          label,
          style: AppleText.subhead(context).copyWith(
            color: selected ? brand : AppleColors.labelOf(context),
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _TextAction extends StatelessWidget {
  const _TextAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      child: Text(
        label,
        style: AppleText.caption2(context).copyWith(
          color: AppleColors.brandOf(context),
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
