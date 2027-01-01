import 'package:flutter/material.dart';

import '../../core/modules/security_audit_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class ExposedPortsModule extends CucuSysModule {
  const ExposedPortsModule();

  static const _inspector = ExposedPortsInspector();

  @override
  String get id => 'exposed_ports';

  @override
  String get name => 'Puertos Expuestos';

  @override
  String get description =>
      'Analiza ss/netstat para distinguir puertos públicos frente a locales y alertar sobre servicios críticos expuestos (DB, Redis, Docker API…)';

  @override
  String get category => 'Seguridad';

  @override
  IconData get icon => Icons.radar;

  @override
  Color get accentColor => const Color(0xFF0EA5E9);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as ExposedPortsData?;
    if (data == null) return const SizedBox.shrink();

    final scheme = Theme.of(context).colorScheme;

    return ModuleCardFrame(
      module: this,
      result: result,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _PortPill(
                label: 'Públicos: ${data.publicPorts.length}',
                color: data.criticalCount > 0
                    ? const Color(0xFFEF4444)
                    : (data.warningCount > 0
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF38BDF8)),
              ),
              _PortPill(
                label: 'Solo locales: ${data.localPorts.length}',
                color: const Color(0xFF10B981),
              ),
              if (data.criticalCount > 0)
                _PortPill(
                  label: '${data.criticalCount} crítico(s)',
                  color: const Color(0xFFEF4444),
                ),
              if (data.warningCount > 0)
                _PortPill(
                  label: '${data.warningCount} sensible(s)',
                  color: const Color(0xFFF59E0B),
                ),
            ],
          ),
          const SizedBox(height: 12),
          if (data.publicPorts.isEmpty)
            Text(
              'No se detectaron puertos escuchando en interfaces públicas.',
              style: Theme.of(context).textTheme.bodySmall,
            )
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 18,
                headingRowHeight: 32,
                dataRowMinHeight: 34,
                dataRowMaxHeight: 44,
                columns: const [
                  DataColumn(label: Text('Riesgo')),
                  DataColumn(label: Text('Puerto')),
                  DataColumn(label: Text('Dirección')),
                  DataColumn(label: Text('Proceso')),
                  DataColumn(label: Text('Detalle')),
                ],
                rows: data.publicPorts.map((p) {
                  final color = p.risk == 'critical'
                      ? const Color(0xFFEF4444)
                      : (p.risk == 'warning'
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF10B981));
                  final riskLabel = p.risk == 'critical'
                      ? 'CRÍTICO'
                      : (p.risk == 'warning' ? 'AVISO' : 'OK');
                  return DataRow(
                    cells: [
                      DataCell(
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: color.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            riskLabel,
                            style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.bold,
                              color: color,
                            ),
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          '${p.protocol.toUpperCase()}/${p.port}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          p.bindAddress,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                      DataCell(
                        Text(
                          p.processName.isNotEmpty ? p.processName : '—',
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                      DataCell(
                        Text(
                          p.riskReason ?? 'Servicio público estándar',
                          style: TextStyle(
                            fontSize: 12,
                            color: p.riskReason != null
                                ? color
                                : scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          if (data.localPorts.isNotEmpty) ...[
            const SizedBox(height: 8),
            ExpansionTile(
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              title: Text(
                'Puertos solo locales / loopback (${data.localPorts.length})',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final lp in data.localPorts)
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          '${lp.protocol}/${lp.port}${lp.processName.isNotEmpty ? ' (${lp.processName})' : ''}',
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _PortPill extends StatelessWidget {
  const _PortPill({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.38)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
