import 'package:flutter/material.dart';

import '../cucusys_module.dart';

Color moduleHealthColor(ModuleHealth health) {
  switch (health) {
    case ModuleHealth.healthy:
      return const Color(0xFF10B981);
    case ModuleHealth.warning:
      return const Color(0xFFF59E0B);
    case ModuleHealth.critical:
      return const Color(0xFFEF4444);
    case ModuleHealth.unknown:
      return const Color(0xFF6B7280);
  }
}

class ModuleExpandScope extends InheritedWidget {
  const ModuleExpandScope({
    super.key,
    required this.onExpand,
    required super.child,
  });

  final VoidCallback? onExpand;

  static VoidCallback? maybeOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<ModuleExpandScope>()
        ?.onExpand;
  }

  @override
  bool updateShouldNotify(covariant ModuleExpandScope oldWidget) =>
      oldWidget.onExpand != onExpand;
}

/// Permite que `ModuleCardFrame` muestre y reconozca alertas activas del módulo
/// directamente sin volver atrás al Centro de Alertas.
class ModuleAlertsScope extends InheritedWidget {
  const ModuleAlertsScope({
    super.key,
    required this.isMuted,
    required this.onAcknowledge,
    this.onNotify,
    required super.child,
  });

  final bool Function(String fullAlertKey) isMuted;
  final Future<void> Function(
    String fullAlertKey,
    String alertTitle, {
    Duration? snoozeDuration,
  })? onAcknowledge;
  final void Function(String message)? onNotify;

  static ModuleAlertsScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<ModuleAlertsScope>();
  }

  @override
  bool updateShouldNotify(covariant ModuleAlertsScope oldWidget) => true;
}

class ModuleCardFrame extends StatelessWidget {
  const ModuleCardFrame({
    super.key,
    required this.module,
    required this.result,
    required this.child,
    this.headerActions = const [],
  });

  final CucuSysModule module;
  final ModuleInspectionResult result;
  final Widget child;
  final List<Widget> headerActions;

  @override
  Widget build(BuildContext context) {
    final healthColor = moduleHealthColor(result.health);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark
        ? const Color(0xFF11151E).withValues(alpha: 0.88)
        : Theme.of(context).colorScheme.surface;
    final borderColor = result.health == ModuleHealth.critical
        ? const Color(0xFFEF4444).withValues(alpha: 0.45)
        : (isDark
            ? Colors.white.withValues(alpha: 0.08)
            : Theme.of(context).dividerColor);

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: module.accentColor.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: module.accentColor.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Icon(module.icon, color: module.accentColor, size: 19),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            module.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: healthColor.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: healthColor.withValues(alpha: 0.45),
                              ),
                            ),
                            child: Text(
                              result.summary.isEmpty
                                  ? module.category
                                  : result.summary,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: healthColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        module.description,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                ...headerActions,
                if (ModuleExpandScope.maybeOf(context) != null)
                  IconButton(
                    tooltip: 'Abrir ${module.name} a pantalla completa',
                    icon: const Icon(Icons.open_in_full, size: 17),
                    onPressed: ModuleExpandScope.maybeOf(context),
                  ),
              ],
            ),
            if (result.error != null) ...[
              const SizedBox(height: 10),
              Text(
                result.error!,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.error,
                  fontSize: 12.5,
                ),
              ),
            ] else ...[
              ..._buildInlineAlerts(context),
              const SizedBox(height: 12),
              child,
            ],
          ],
        ),
      ),
    );
  }

  List<Widget> _buildInlineAlerts(BuildContext context) {
    if (result.alerts.isEmpty) return const [];
    final scope = ModuleAlertsScope.maybeOf(context);
    final activeAlerts = result.alerts
        .where(
          (a) =>
              !(scope?.isMuted('module:${result.moduleId}:${a.key}') ?? false),
        )
        .toList();
    if (activeAlerts.isEmpty) return const [];

    return [
      const SizedBox(height: 10),
      for (final alert in activeAlerts)
        Builder(
          builder: (ctx) {
            final color = alert.isCritical
                ? const Color(0xFFEF4444)
                : const Color(0xFFF59E0B);
            final fullKey = 'module:${result.moduleId}:${alert.key}';
            final title = '${module.name}: ${alert.message}';
            return Container(
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: color.withValues(alpha: 0.42)),
              ),
              child: Row(
                children: [
                  Icon(
                    alert.isCritical
                        ? Icons.error_outline
                        : Icons.warning_amber_rounded,
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      alert.message,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: alert.isCritical
                            ? const Color(0xFFFCA5A5)
                            : const Color(0xFFFDE68A),
                      ),
                    ),
                  ),
                  if (scope?.onAcknowledge != null) ...[
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                      ),
                      onPressed: () async {
                        await scope!.onAcknowledge!(fullKey, title);
                        scope.onNotify?.call(
                          'Alerta reconocida: ${alert.message}',
                        );
                      },
                      icon: const Icon(Icons.check, size: 13.5),
                      label: const Text(
                        'Reconocer',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                    const SizedBox(width: 5),
                    TextButton(
                      style: TextButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 4,
                        ),
                      ),
                      onPressed: () async {
                        await scope!.onAcknowledge!(
                          fullKey,
                          title,
                          snoozeDuration: const Duration(hours: 24),
                        );
                        scope.onNotify?.call('Alerta pospuesta 24h.');
                      },
                      child: const Text(
                        '24h',
                        style: TextStyle(fontSize: 11.5),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
    ];
  }
}
