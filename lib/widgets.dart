import 'dart:math' as math;

import 'package:flutter/material.dart';

String formatInt(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write('.');
    b.write(s[i]);
  }
  return b.toString();
}

const _months = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const _weekdays = ['Pazartesi', 'Salı', 'Çarşamba', 'Perşembe', 'Cuma', 'Cumartesi', 'Pazar'];
const weekdayShort = ['Pt', 'Sa', 'Ça', 'Pe', 'Cu', 'Ct', 'Pz'];

String formatDate(DateTime d) => '${d.day} ${_months[d.month - 1]}, ${_weekdays[d.weekday - 1]}';
String formatShortDate(DateTime d) => '${d.day} ${_months[d.month - 1]}';

/// Hedefe ilerlemeyi gösteren halka.
class ProgressRing extends StatelessWidget {
  const ProgressRing({super.key, required this.progress, required this.child, this.size = 240});

  final double progress;
  final Widget child;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(end: progress.clamp(0, 1).toDouble()),
      duration: const Duration(milliseconds: 700),
      curve: Curves.easeOutCubic,
      builder: (context, value, child) => CustomPaint(
        size: Size.square(size),
        painter: _RingPainter(value, scheme.primary, scheme.surfaceContainerHighest),
        child: SizedBox.square(dimension: size, child: Center(child: child)),
      ),
      child: child,
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track);

  final double value;
  final Color color;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    const stroke = 18.0;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.width / 2 - stroke / 2);
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, 0, math.pi * 2, false, p..color = track);
    if (value > 0) {
      canvas.drawArc(rect, -math.pi / 2, math.pi * 2 * value, false, p..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color || old.track != track;
}

/// Günlük adımlar için sade sütun grafik.
class BarChart extends StatefulWidget {
  const BarChart({super.key, required this.days, required this.goal});

  final List<(DateTime, int)> days;
  final int goal;

  @override
  State<BarChart> createState() => _BarChartState();
}

class _BarChartState extends State<BarChart> {
  int? _selected;

  @override
  void didUpdateWidget(BarChart old) {
    super.didUpdateWidget(old);
    if (old.days.length != widget.days.length) _selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final days = widget.days;
    final maxV = days.fold<int>(widget.goal, (m, e) => math.max(m, e.$2)).toDouble();
    final sel = _selected ?? days.length - 1;
    final compact = days.length > 7;
    final gap = compact ? 3.0 : 10.0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(formatShortDate(days[sel].$1), style: text.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
        Text('${formatInt(days[sel].$2)} adım', style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 16),
        SizedBox(
          height: 140,
          child: LayoutBuilder(builder: (context, c) {
            final goalY = c.maxHeight * (1 - widget.goal / maxV);
            return Stack(children: [
              Positioned(
                top: goalY,
                left: 0,
                right: 0,
                child: Container(height: 1, color: scheme.outlineVariant),
              ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (var i = 0; i < days.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => setState(() => _selected = i),
                        child: Padding(
                          padding: EdgeInsets.symmetric(horizontal: gap / 2),
                          child: Align(
                            alignment: Alignment.bottomCenter,
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 400),
                              curve: Curves.easeOutCubic,
                              height: math.max(4, c.maxHeight * days[i].$2 / maxV),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(compact ? 3 : 8),
                                color: i == sel
                                    ? scheme.primary
                                    : days[i].$2 >= widget.goal
                                        ? scheme.primary.withValues(alpha: 0.45)
                                        : scheme.surfaceContainerHighest,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ]);
          }),
        ),
        if (!compact) ...[
          const SizedBox(height: 8),
          Row(children: [
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: Text(
                  weekdayShort[days[i].$1.weekday - 1],
                  textAlign: TextAlign.center,
                  style: text.labelSmall?.copyWith(
                    color: i == sel ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: i == sel ? FontWeight.w700 : null,
                  ),
                ),
              ),
          ]),
        ],
      ],
    );
  }
}

class StatTile extends StatelessWidget {
  const StatTile({super.key, required this.icon, required this.value, required this.label});

  final IconData icon;
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    return Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
          child: Column(
            children: [
              Icon(icon, size: 22, color: scheme.primary),
              const SizedBox(height: 8),
              Text(value, style: text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              Text(label, style: text.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}
