import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../state/cucusys_controller.dart';

class NocPalette {
  static const Color canvas = Color(0xFF080A0F);
  static const Color panel = Color(0xFF11151E);
  static const Color panelElevated = Color(0xFF161B26);
  static const Color border = Color(0x18FFFFFF);
  static const Color green = Color(0xFF10B981);
  static const Color amber = Color(0xFFF59E0B);
  static const Color red = Color(0xFFEF4444);
  static const Color blue = Color(0xFF3B82F6);
  static const Color cyan = Color(0xFF38BDF8);
}

class NocBackdrop extends StatelessWidget {
  const NocBackdrop({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (!isDark) {
      return Container(
        color: Theme.of(context).colorScheme.surface,
        child: child,
      );
    }

    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(painter: _NocAmbientPainter()),
        ),
        child,
      ],
    );
  }
}

class _NocAmbientPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = NocPalette.canvas,
    );

    // Resplandores ambientales sutiles inspirados en el diseño de referencia
    void glow(Offset center, double radius, Color color) {
      final paint = Paint()
        ..shader = RadialGradient(
          colors: [color, Colors.transparent],
        ).createShader(Rect.fromCircle(center: center, radius: radius));
      canvas.drawCircle(center, radius, paint);
    }

    glow(
      Offset(size.width * 0.25, size.height * 0.78),
      size.width * 0.38,
      const Color(0x285B3256),
    );
    glow(
      Offset(size.width * 0.72, size.height * 0.72),
      size.width * 0.36,
      const Color(0x26925C2A),
    );
    glow(
      Offset(size.width * 0.54, size.height * 0.26),
      size.width * 0.30,
      const Color(0x1A1D4ED8),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class NocGlassCard extends StatelessWidget {
  const NocGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.borderRadius = 14,
    this.borderColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: isDark
          ? NocPalette.panel.withValues(alpha: 0.84)
          : Theme.of(context).colorScheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(borderRadius),
        side: BorderSide(
          color: borderColor ??
              (isDark ? NocPalette.border : Theme.of(context).dividerColor),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}

class HealthScoreCard extends StatelessWidget {
  const HealthScoreCard({
    super.key,
    required this.summary,
    this.onOpenAlerts,
  });

  final InfrastructureHealthSummary summary;
  final VoidCallback? onOpenAlerts;

  @override
  Widget build(BuildContext context) {
    final scoreColor = summary.score >= 85
        ? NocPalette.green
        : (summary.score >= 55 ? NocPalette.amber : NocPalette.red);

    return NocGlassCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'SALUD INFRAESTRUCTURA',
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  letterSpacing: 1.0,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(
                width: 66,
                height: 66,
                child: CustomPaint(
                  painter: _ScoreRingPainter(
                    percent: summary.score / 100,
                    color: scoreColor,
                  ),
                  child: Center(
                    child: Text(
                      '${summary.score}',
                      style: TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                        color: scoreColor,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      summary.label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: scoreColor,
                      ),
                    ),
                    Text(
                      summary.factors.isEmpty
                          ? 'Sin factores de riesgo'
                          : '${summary.factors.length} factor(es) detectados',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 6),
                    for (final f in summary.factors.take(3))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 2),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                f.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                            Text(
                              '-${f.penalty}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: f.isCritical
                                    ? NocPalette.red
                                    : NocPalette.amber,
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Barra degradada Crítico -> Excelente
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: Container(
              height: 4,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [NocPalette.red, NocPalette.amber, NocPalette.green],
                ),
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Crítico',
                style: TextStyle(
                  fontSize: 10,
                  color: NocPalette.red.withValues(alpha: 0.9),
                ),
              ),
              if (summary.mutedAlertsCount > 0 && onOpenAlerts != null)
                InkWell(
                  onTap: onOpenAlerts,
                  child: Text(
                    '${summary.mutedAlertsCount} reconocida(s) · Ver',
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: NocPalette.cyan,
                    ),
                  ),
                ),
              Text(
                'Excelente',
                style: TextStyle(
                  fontSize: 10,
                  color: NocPalette.green.withValues(alpha: 0.9),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ScoreRingPainter extends CustomPainter {
  const _ScoreRingPainter({required this.percent, required this.color});

  final double percent;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = (size.shortestSide - 8) / 2;
    final bgPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.09)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6;
    canvas.drawCircle(center, radius, bgPaint);

    final fgPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * percent.clamp(0.02, 1.0),
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _ScoreRingPainter oldDelegate) =>
      oldDelegate.percent != percent || oldDelegate.color != color;
}

class MiniSparkline extends StatelessWidget {
  const MiniSparkline({super.key, required this.values});

  final List<double> values;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 54,
      height: 24,
      child: CustomPaint(painter: _SparklinePainter(values)),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  const _SparklinePainter(this.values);

  final List<double> values;

  @override
  void paint(Canvas canvas, Size size) {
    final data = values.isEmpty ? [12.0, 18.0, 14.0, 20.0, 16.0] : values;
    final maxVal = data.reduce(math.max).clamp(10.0, 100.0);
    final path = Path();

    for (int i = 0; i < data.length; i++) {
      final x = data.length == 1
          ? size.width / 2
          : (i / (data.length - 1)) * size.width;
      final y = size.height - (data[i] / maxVal) * (size.height - 4) - 2;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(
      path,
      Paint()
        ..color = NocPalette.cyan
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
  }

  @override
  bool shouldRepaint(covariant _SparklinePainter oldDelegate) => true;
}

class TimelineFooterBar extends StatefulWidget {
  const TimelineFooterBar({
    super.key,
    required this.controller,
  });

  final CucuSysController controller;

  @override
  State<TimelineFooterBar> createState() => _TimelineFooterBarState();
}

class _TimelineFooterBarState extends State<TimelineFooterBar> {
  int _windowMinutes = 30;

  @override
  Widget build(BuildContext context) {
    final points = widget.controller.timeline;
    final health = widget.controller.healthSummary;

    return NocGlassCard(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      borderRadius: 12,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'TIMELINE',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      letterSpacing: 1.0,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
              const SizedBox(width: 10),
              _TinyPill(
                label:
                    '${health.onlineCount}/${widget.controller.servers.length - health.pausedCount} online',
                color: NocPalette.cyan,
              ),
              if (health.pausedCount > 0) ...[
                const SizedBox(width: 6),
                _TinyPill(
                  label: '${health.pausedCount} pausado(s)',
                  color: const Color(0xFF94A3B8),
                ),
              ],
              const SizedBox(width: 6),
              _TinyPill(
                label: 'CPU media ${health.avgCpuPercent.toStringAsFixed(0)}%',
                color: NocPalette.blue,
              ),
              const SizedBox(width: 6),
              _TinyPill(
                label: '${health.totalAlerts} alertas',
                color: health.totalAlerts > 0
                    ? NocPalette.amber
                    : NocPalette.green,
              ),
              const Spacer(),
              for (final mins in [15, 30, 60])
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: () => setState(() => _windowMinutes = mins),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: _windowMinutes == mins
                            ? Colors.white.withValues(alpha: 0.14)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${mins}min',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: _windowMinutes == mins
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 28,
            child: points.isEmpty
                ? Row(
                    children: List.generate(
                      12,
                      (i) => Expanded(
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  )
                : Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: points.take(24).map((pt) {
                      final h = (pt.avgCpuPercent / 100).clamp(0.18, 1.0);
                      final color = pt.alertCount > 0
                          ? NocPalette.amber
                          : NocPalette.blue;
                      return Expanded(
                        child: Tooltip(
                          message:
                              '${pt.timestamp.hour.toString().padLeft(2, "0")}:${pt.timestamp.minute.toString().padLeft(2, "0")} · CPU ${pt.avgCpuPercent.toStringAsFixed(1)}% · ${pt.onlineCount}/${pt.totalCount} online · ${pt.alertCount} alertas',
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              if (pt.alertCount > 0)
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.only(bottom: 2),
                                  decoration: const BoxDecoration(
                                    color: NocPalette.red,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              Container(
                                height: 20 * h,
                                margin: const EdgeInsets.symmetric(horizontal: 2),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.85),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }
}

class _TinyPill extends StatelessWidget {
  const _TinyPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
