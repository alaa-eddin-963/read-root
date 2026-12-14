import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../../core/l10n/l10n.dart';
import '../../domain/reading_stats.dart';
import '../progress_format.dart';

/// Pages read per day: one series, one colour, with each day's goal drawn as
/// a dashed step line (goal snapshots differ when the goal was changed).
/// Time runs in the reading direction (right to left in RTL). Hovering or
/// tapping a bar shows its exact value; numbers are never printed on every
/// bar.
class PagesBarChart extends StatefulWidget {
  const PagesBarChart({
    super.key,
    required this.days,
    required this.axisLabel,
    this.height = 220,
  });

  final List<ReportDay> days;

  /// Label under bar i, or null to leave it blank (keeps month axes calm).
  final String? Function(int index) axisLabel;
  final double height;

  @override
  State<PagesBarChart> createState() => _PagesBarChartState();
}

class _PagesBarChartState extends State<PagesBarChart> {
  int? _selected;

  @override
  void didUpdateWidget(PagesBarChart old) {
    super.didUpdateWidget(old);
    if (old.days.length != widget.days.length) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final days = widget.days;
    final selected = _selected;
    final goalLabel = context.t('الهدف', 'Goal');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 22,
          child: selected == null
              ? Text(
                  context.t(
                    'المس عموداً لعرض قيمته',
                    'Tap or hover a bar for its value',
                  ),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                )
              : Text(
                  '${context.dayTitle(days[selected].day)}: '
                  '${context.pagesCount(days[selected].pages)}'
                  ' • $goalLabel ${days[selected].goalPages}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurface,
                  ),
                ),
        ),
        SizedBox(
          height: widget.height,
          child: LayoutBuilder(
            builder: (context, c) => MouseRegion(
              onHover: (e) => setState(
                () => _selected = _indexAt(e.localPosition.dx, c.maxWidth, rtl),
              ),
              onExit: (_) => setState(() => _selected = null),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) {
                  final i = _indexAt(d.localPosition.dx, c.maxWidth, rtl);
                  setState(() => _selected = i == _selected ? null : i);
                },
                child: Semantics(
                  label: context.t(
                    'مخطط الصفحات المقروءة يومياً',
                    'Chart of pages read per day',
                  ),
                  child: CustomPaint(
                    size: Size(c.maxWidth, widget.height),
                    painter: _BarsPainter(
                      days: days,
                      rtl: rtl,
                      selected: selected,
                      bar: ProgressColors.of(context).bar,
                      grid: theme.colorScheme.outlineVariant.withValues(
                        alpha: 0.6,
                      ),
                      goal: theme.colorScheme.onSurfaceVariant,
                      surface: theme.colorScheme.surfaceContainerLow,
                      labelStyle: theme.textTheme.labelSmall!.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                      axisLabel: widget.axisLabel,
                      goalLabel: goalLabel,
                      textDirection: Directionality.of(context),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  int? _indexAt(double x, double width, bool rtl) {
    final n = widget.days.length;
    if (n == 0) return null;
    final slot = width / n;
    var i = (x / slot).floor().clamp(0, n - 1);
    if (rtl) i = n - 1 - i;
    return i;
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required this.days,
    required this.rtl,
    required this.selected,
    required this.bar,
    required this.grid,
    required this.goal,
    required this.surface,
    required this.labelStyle,
    required this.axisLabel,
    required this.goalLabel,
    required this.textDirection,
  });

  final List<ReportDay> days;
  final bool rtl;
  final int? selected;
  final Color bar, grid, goal, surface;
  final TextStyle labelStyle;
  final String? Function(int) axisLabel;
  final String goalLabel;
  final TextDirection textDirection;

  static const _axisH = 22.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (days.isEmpty) return;
    final n = days.length;
    final plotH = size.height - _axisH;
    final maxGoal = days.map((d) => d.goalPages).fold(0, math.max);
    final maxV = math.max(
      1,
      math.max(maxGoal, days.map((d) => d.pages).fold(0, math.max)),
    );
    final top = maxV * 1.15;
    double y(num v) => plotH - plotH * v / top;
    final slot = size.width / n;
    double slotLeft(int i) => (rtl ? n - 1 - i : i) * slot;

    // Recessive baseline.
    canvas.drawLine(
      Offset(0, plotH),
      Offset(size.width, plotH),
      Paint()
        ..color = grid
        ..strokeWidth = 1,
    );

    // Bars: thin, 4px rounded data end, anchored on the baseline, gaps
    // between bars.
    final barW = math.min(28.0, math.max(3.0, slot - 2));
    for (var i = 0; i < n; i++) {
      final v = days[i].pages;
      final x = slotLeft(i) + (slot - barW) / 2;
      if (v > 0) {
        final r = RRect.fromRectAndCorners(
          Rect.fromLTRB(x, y(v), x + barW, plotH),
          topLeft: const Radius.circular(4),
          topRight: const Radius.circular(4),
        );
        canvas.drawRRect(
          r,
          Paint()
            ..color = selected == null || selected == i
                ? bar
                : bar.withValues(alpha: 0.45),
        );
      }
      final label = axisLabel(i);
      if (label != null) {
        _text(canvas, label, Offset(slotLeft(i) + slot / 2, plotH + 4));
      }
    }

    // Goal: dashed step line following each day's own goal snapshot.
    final dash = Paint()
      ..color = goal
      ..strokeWidth = 1.2;
    for (var i = 0; i < n; i++) {
      final gy = y(days[i].goalPages);
      final x0 = slotLeft(i), x1 = x0 + slot;
      for (double x = x0; x < x1; x += 9) {
        canvas.drawLine(Offset(x, gy), Offset(math.min(x + 5, x1), gy), dash);
      }
      if (i > 0 && days[i - 1].goalPages != days[i].goalPages) {
        final edge = rtl ? x1 : x0;
        canvas.drawLine(
          Offset(edge, y(days[i - 1].goalPages)),
          Offset(edge, gy),
          dash,
        );
      }
    }
    // Direct label at the newest day's end of the line, on a surface
    // backing so it stays legible wherever the bars are.
    final lastGoal = days.last.goalPages;
    final tp = TextPainter(
      text: TextSpan(text: '$goalLabel $lastGoal', style: labelStyle),
      textDirection: textDirection,
    )..layout();
    final lx = rtl ? 6.0 : size.width - tp.width - 6;
    final ly = math.max(0.0, y(lastGoal) - tp.height - 4);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(lx - 4, ly - 1, tp.width + 8, tp.height + 2),
        const Radius.circular(4),
      ),
      Paint()..color = surface.withValues(alpha: 0.9),
    );
    tp.paint(canvas, Offset(lx, ly));
  }

  void _text(Canvas canvas, String s, Offset topCenter) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: labelStyle),
      textDirection: textDirection,
    )..layout();
    tp.paint(canvas, topCenter - Offset(tp.width / 2, 0));
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.days != days ||
      old.selected != selected ||
      old.bar != bar ||
      old.rtl != rtl;
}
