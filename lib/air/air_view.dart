import 'package:material_ui/material_ui.dart';

import '../deck/answer_deck.dart';
import '../navigation/drive_view.dart' show formatClock;
import '../theme/app_theme.dart';
import '../theme/holdfast_colors.dart';
import 'air_quality.dart';
import 'air_service.dart';

/// The index's own colours, which people know from the news. Night vision
/// keeps to red and lets the words and the bars' heights carry it.
Color airColor(BuildContext context, AirLevel level) {
  final colors = HoldfastColors.of(context);
  if (colors.onField == HoldfastColors.night.onField) {
    return Color.lerp(const Color(0xFF7A1200), const Color(0xFFFF2200), level.index / (AirLevel.values.length - 1))!;
  }
  return switch (level) {
    AirLevel.good => const Color(0xFF3FA66A),
    AirLevel.moderate => const Color(0xFFE8C22E),
    AirLevel.sensitive => const Color(0xFFF08A24),
    AirLevel.unhealthy => const Color(0xFFD93A32),
    AirLevel.veryUnhealthy => const Color(0xFF8B4BA8),
    AirLevel.hazardous => const Color(0xFF7A1F33),
  };
}

/// The line about the air on the Home panel. Tapping it opens the rest.
class AirNote extends StatelessWidget {
  const AirNote({super.key, required this.forecast, required this.at});

  final AirForecast forecast;

  /// The hour the dial is on.
  final DateTime at;

  @override
  Widget build(BuildContext context) {
    final hour = forecast.at(at);
    if (hour == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: DeckNote(
        icon: Icons.masks_rounded,
        text: 'Air quality ${hour.index}, ${hour.level.label}',
        action: 'More',
        onAction: () => showAirSheet(context, forecast, at),
      ),
    );
  }
}

Future<void> showAirSheet(BuildContext context, AirForecast forecast, DateTime at) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (context) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.85),
    child: SingleChildScrollView(
      child: AirSheet(forecast: forecast, at: at),
    ),
  ),
);

/// The air hour by hour, what is in it and what to do about it.
class AirSheet extends StatefulWidget {
  const AirSheet({super.key, required this.forecast, required this.at});

  final AirForecast forecast;
  final DateTime at;

  @override
  State<AirSheet> createState() => _AirSheetState();
}

class _AirSheetState extends State<AirSheet> {
  late AirHour _hour = widget.forecast.at(widget.at) ?? widget.forecast.hours.first;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.colorScheme.onSurfaceVariant;
    final now = DateTime.now();
    final hours = [
      for (final h in widget.forecast.hours)
        if (h.at.add(const Duration(hours: 1)).isAfter(now)) h,
    ];
    final current = widget.forecast.at(now);
    final level = _hour.level;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            identical(_hour, current) ? 'Air quality now' : 'Air quality at ${formatClock(context, _hour.at)}',
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Text(
                '${_hour.index}',
                style: TextStyle(
                  fontFamily: AppTheme.displayFamily,
                  fontSize: 64,
                  height: 1,
                  fontWeight: FontWeight.w700,
                  color: theme.colorScheme.onSurface,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 14,
                          height: 14,
                          decoration: BoxDecoration(color: airColor(context, level), shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            level.label[0].toUpperCase() + level.label.substring(1),
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(level.advice, style: theme.textTheme.bodyMedium),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 96,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (final h in hours)
                  Expanded(
                    child: Semantics(
                      button: true,
                      selected: identical(h, _hour),
                      label: '${formatClock(context, h.at)}, ${h.index}, ${h.level.label}',
                      child: InkWell(
                        onTap: () => setState(() => _hour = h),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            heightFactor: airBar(h.index),
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 1.5),
                              decoration: BoxDecoration(
                                color: airColor(context, h.level),
                                borderRadius: BorderRadius.circular(4),
                                border: identical(h, _hour)
                                    ? Border.all(color: theme.colorScheme.onSurface, width: 2)
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              for (final h in [hours.first, hours[hours.length ~/ 2], hours.last])
                Flexible(
                  child: Text(formatClock(context, h.at), style: theme.textTheme.bodySmall?.copyWith(color: quiet)),
                ),
            ],
          ),
          const SizedBox(height: 14),
          for (final MapEntry(key: p, value: amount) in _hour.amounts.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text.rich(
                      TextSpan(
                        text: p.label,
                        children: [
                          TextSpan(
                            text: '  ${p.from}',
                            style: TextStyle(color: quiet),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      '${amount.toStringAsFixed(amount < 10 ? 1 : 0)} µg/m³',
                      textAlign: TextAlign.end,
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Text(
            'An estimate for the wider area, from ${formatClock(context, widget.forecast.fetchedAt)}. It can\'t see a '
            'fire or a spill near you: trust reports, and your own eyes and nose, first.',
            style: theme.textTheme.bodySmall?.copyWith(color: quiet),
          ),
          const SizedBox(height: 6),
          Text(
            '${AirService.attribution}. US Air Quality Index.',
            style: theme.textTheme.bodySmall?.copyWith(color: quiet),
          ),
        ],
      ),
    );
  }
}
