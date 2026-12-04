import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../ai/clinical_tools.dart' show describeWhen;
import '../../clinical/vital_types.dart';
import '../../providers/patient_provider.dart';
import '../theme.dart';

/// Latest numbers at a glance, then one trend chart per vital with the usual
/// range shaded, so a drift is visible before it becomes an alert.
class VitalsScreen extends StatefulWidget {
  const VitalsScreen({super.key});

  @override
  State<VitalsScreen> createState() => _VitalsScreenState();
}

enum _Range { day, threeDays, week, all }

class _VitalsScreenState extends State<VitalsScreen> {
  _Range _range = _Range.threeDays;

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<PatientProvider>();
    final readings = _parse(provider.vitalHistory);
    final alerts = provider.currentMetrics?.alerts ?? const <String>[];

    if (readings.isEmpty) {
      return const _Empty();
    }

    final cutoff = switch (_range) {
      _Range.day => DateTime.now().subtract(const Duration(hours: 24)),
      _Range.threeDays => DateTime.now().subtract(const Duration(days: 3)),
      _Range.week => DateTime.now().subtract(const Duration(days: 7)),
      _Range.all => DateTime(2000),
    };
    final inRange = readings.where((r) => r.at.isAfter(cutoff)).toList();
    final byType = <String, List<_Reading>>{};
    for (final r in readings) {
      (byType[r.type.key] ??= []).add(r);
    }

    return ListView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: [
        for (final alert in alerts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Material(
              color: ClinicalColors.critical.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
              child: ListTile(
                leading: const Icon(
                  Icons.warning_amber_rounded,
                  color: ClinicalColors.critical,
                ),
                title: Text(alert, style: const TextStyle(fontSize: 14)),
              ),
            ),
          ),
        _LatestGrid(byType: byType),
        const SizedBox(height: 16),
        SegmentedButton<_Range>(
          segments: const [
            ButtonSegment(value: _Range.day, label: Text('24 h')),
            ButtonSegment(value: _Range.threeDays, label: Text('3 days')),
            ButtonSegment(value: _Range.week, label: Text('7 days')),
            ButtonSegment(value: _Range.all, label: Text('All')),
          ],
          selected: {_range},
          showSelectedIcon: false,
          onSelectionChanged: (s) => setState(() => _range = s.first),
        ),
        const SizedBox(height: 12),
        if (_hasAny(inRange, ['systolic', 'diastolic']))
          _TrendCard(
            title: 'Blood pressure',
            unit: 'mmHg',
            series: [
              _Series(VitalType.systolic, _of(inRange, 'systolic')),
              _Series(VitalType.diastolic, _of(inRange, 'diastolic')),
            ],
          ),
        for (final type in VitalType.all.where(
          (t) => t.key != 'systolic' && t.key != 'diastolic',
        ))
          if (_hasAny(inRange, [type.key]))
            _TrendCard(
              title: type.label,
              unit: type.unit,
              series: [_Series(type, _of(inRange, type.key))],
            ),
        if (inRange.isEmpty)
          const Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('No readings in this time range.')),
          ),
      ],
    );
  }

  static bool _hasAny(List<_Reading> r, List<String> keys) =>
      r.any((x) => keys.contains(x.type.key));

  static List<_Reading> _of(List<_Reading> r, String key) =>
      r.where((x) => x.type.key == key).toList()
        ..sort((a, b) => a.at.compareTo(b.at));

  static List<_Reading> _parse(List<Map<String, dynamic>> rows) {
    final out = <_Reading>[];
    for (final row in rows) {
      final type = VitalType.byKey(row['vital_type']?.toString() ?? '');
      final value = row['value'];
      final at = row['recorded_at'];
      if (type == null || value is! num) continue;
      final time = at is num
          ? DateTime.fromMillisecondsSinceEpoch(at.toInt())
          : DateTime.tryParse(at.toString());
      if (time == null) continue;
      out.add(_Reading(type, value.toDouble(), time));
    }
    out.sort((a, b) => b.at.compareTo(a.at));
    return out;
  }
}

class _Reading {
  _Reading(this.type, this.value, this.at);
  final VitalType type;
  final double value;
  final DateTime at;
}

class _Series {
  _Series(this.type, this.points);
  final VitalType type;
  final List<_Reading> points;
}

class _LatestGrid extends StatelessWidget {
  const _LatestGrid({required this.byType});
  final Map<String, List<_Reading>> byType;

  @override
  Widget build(BuildContext context) {
    final tiles = <Widget>[];
    final sys = byType['systolic'];
    final dia = byType['diastolic'];
    if (sys != null && dia != null) {
      final abnormal =
          VitalType.systolic.isOutsideNormal(sys.first.value) ||
          VitalType.diastolic.isOutsideNormal(dia.first.value);
      tiles.add(
        _Tile(
          label: 'BP',
          value:
              '${sys.first.value.toStringAsFixed(0)}/${dia.first.value.toStringAsFixed(0)}',
          unit: 'mmHg',
          when: sys.first.at,
          trend: sys.length > 1 ? sys[0].value - sys[1].value : null,
          abnormal: abnormal,
        ),
      );
    }
    for (final type in VitalType.all) {
      if (type.key == 'systolic' || type.key == 'diastolic') continue;
      final list = byType[type.key];
      if (list == null || list.isEmpty) continue;
      final latest = list.first;
      tiles.add(
        _Tile(
          label: type.shortLabel,
          value: type.format(latest.value).replaceAll(' ${type.unit}', ''),
          unit: type.unit,
          when: latest.at,
          trend: list.length > 1 ? list[0].value - list[1].value : null,
          abnormal: type.isOutsideNormal(latest.value),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, c) {
        final columns = c.maxWidth > 560 ? 4 : 3;
        final width = (c.maxWidth - (columns - 1) * 8) / columns;
        return Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final t in tiles) SizedBox(width: width, child: t)],
        );
      },
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.label,
    required this.value,
    required this.unit,
    required this.when,
    required this.abnormal,
    this.trend,
  });

  final String label;
  final String value;
  final String unit;
  final DateTime when;
  final bool abnormal;
  final double? trend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = abnormal ? ClinicalColors.watch : theme.colorScheme.onSurface;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(label, style: theme.textTheme.labelMedium),
                const Spacer(),
                if (trend != null && trend!.abs() > 0.01)
                  Icon(
                    trend! > 0
                        ? Icons.trending_up_rounded
                        : Icons.trending_down_rounded,
                    size: 16,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
              ],
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: value,
                      style: theme.textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: color,
                      ),
                    ),
                    TextSpan(text: ' $unit', style: theme.textTheme.labelSmall),
                  ],
                ),
              ),
            ),
            Text(
              describeWhen(when),
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TrendCard extends StatelessWidget {
  const _TrendCard({
    required this.title,
    required this.unit,
    required this.series,
  });
  final String title;
  final String unit;
  final List<_Series> series;

  static const _colors = [ClinicalColors.vital, Color(0xFF7E57C2)];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final all = series.expand((s) => s.points).toList();
    if (all.isEmpty) return const SizedBox.shrink();
    final t0 = all.map((p) => p.at).reduce((a, b) => a.isBefore(b) ? a : b);
    double x(DateTime t) => t.difference(t0).inMinutes / 60.0;
    final values = all.map((p) => p.value);
    final first = series.first.type;
    var minY = math.min(
      values.reduce(math.min),
      first.normalLow ?? double.infinity,
    );
    var maxY = math.max(
      values.reduce(math.max),
      first.normalHigh ?? double.negativeInfinity,
    );
    final pad = math.max(1.0, (maxY - minY) * 0.15);
    minY = (minY - pad).floorToDouble();
    maxY = (maxY + pad).ceilToDouble();
    final maxX = math.max(1.0, all.map((p) => x(p.at)).reduce(math.max));

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 16, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(unit, style: theme.textTheme.labelSmall),
                  const Spacer(),
                  Text(
                    '${all.length} readings',
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 150,
                child: LineChart(
                  LineChartData(
                    minX: 0,
                    maxX: maxX,
                    minY: minY,
                    maxY: maxY,
                    gridData: FlGridData(
                      drawVerticalLine: false,
                      getDrawingHorizontalLine: (_) => FlLine(
                        color: theme.colorScheme.outlineVariant.withValues(
                          alpha: 0.4,
                        ),
                        strokeWidth: 1,
                      ),
                    ),
                    borderData: FlBorderData(show: false),
                    rangeAnnotations: RangeAnnotations(
                      horizontalRangeAnnotations: [
                        for (final s in series)
                          if (s.type.normalLow != null ||
                              s.type.normalHigh != null)
                            HorizontalRangeAnnotation(
                              y1: math.max(minY, s.type.normalLow ?? minY),
                              y2: math.min(maxY, s.type.normalHigh ?? maxY),
                              color: ClinicalColors.normal.withValues(
                                alpha: 0.07,
                              ),
                            ),
                      ],
                    ),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(),
                      rightTitles: const AxisTitles(),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 36,
                          getTitlesWidget: (v, meta) => Text(
                            v.toStringAsFixed(v.abs() < 20 ? 1 : 0),
                            style: theme.textTheme.labelSmall,
                          ),
                        ),
                      ),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 22,
                          interval: math.max(1, maxX / 3),
                          getTitlesWidget: (v, meta) {
                            final t = t0.add(
                              Duration(minutes: (v * 60).round()),
                            );
                            return Text(
                              '${t.day}/${t.month} ${t.hour.toString().padLeft(2, '0')}h',
                              style: theme.textTheme.labelSmall,
                            );
                          },
                        ),
                      ),
                    ),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipItems: (spots) => [
                          for (final s in spots)
                            LineTooltipItem(
                              '${series[s.barIndex].type.shortLabel} ${s.y.toStringAsFixed(s.y.abs() < 20 ? 1 : 0)}',
                              const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                        ],
                      ),
                    ),
                    lineBarsData: [
                      for (var i = 0; i < series.length; i++)
                        LineChartBarData(
                          spots: [
                            for (final p in series[i].points)
                              FlSpot(x(p.at), p.value),
                          ],
                          isCurved: false,
                          barWidth: 2.5,
                          color: _colors[i % _colors.length],
                          dotData: FlDotData(
                            getDotPainter: (spot, _, _, _) =>
                                FlDotCirclePainter(
                                  radius: 3.5,
                                  color: series[i].type.isOutsideNormal(spot.y)
                                      ? ClinicalColors.watch
                                      : _colors[i % _colors.length],
                                  strokeWidth: 0,
                                ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Text(
          'No vitals yet.\nTell the assistant e.g. "BP 120/80, HR 72, sats 98%".',
          textAlign: TextAlign.center,
        ),
      ),
    );
  }
}
