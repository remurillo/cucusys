import 'package:flutter/material.dart';

import '../../core/modules/security_network_inspectors.dart';
import '../../models/app_module.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

class WireGuardModule extends CucuSysModule {
  const WireGuardModule();

  static const _inspector = WireGuardInspector();

  @override
  String get id => 'wireguard';

  @override
  String get name => 'WireGuard VPN';

  @override
  String get description => 'Interfaces VPN, peers conectados, handshake y tráfico';

  @override
  String get category => 'VPN';

  @override
  IconData get icon => Icons.vpn_lock_outlined;

  @override
  Color get accentColor => const Color(0xFF2DD4BF);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      WireGuardInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final wg = result.data as WireGuardSnapshot?;
    if (wg == null) return const SizedBox.shrink();

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        for (final iface in wg.interfaces)
          Padding(
            padding: const EdgeInsets.only(left: 6),
            child: OutlinedButton(
              onPressed: () async {
                final r = await actions.controlService(
                  'wg-quick@$iface',
                  'restart',
                );
                actions.notify(
                  r.isSuccess
                      ? 'Interfaz $iface reiniciada'
                      : 'Error: ${r.stderr.trim()}',
                  isError: !r.isSuccess,
                );
                await actions.refreshModule();
              },
              child: Text('Reiniciar $iface'),
            ),
          ),
      ],
      child: wg.peers.isEmpty
          ? const Text('No hay peers configurados en este servidor.')
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columnSpacing: 18,
                headingRowHeight: 34,
                dataRowMinHeight: 34,
                dataRowMaxHeight: 42,
                columns: const [
                  DataColumn(label: Text('Estado')),
                  DataColumn(label: Text('Interfaz')),
                  DataColumn(label: Text('Clave pública')),
                  DataColumn(label: Text('IPs')),
                  DataColumn(label: Text('Endpoint')),
                  DataColumn(label: Text('Handshake')),
                  DataColumn(label: Text('Tráfico RX / TX')),
                ],
                rows: wg.peers.map((peer) {
                  return DataRow(
                    cells: [
                      DataCell(
                        Icon(
                          Icons.circle,
                          size: 10,
                          color: peer.isRecentlyActive
                              ? const Color(0xFF10B981)
                              : Colors.grey,
                        ),
                      ),
                      DataCell(Text(peer.interfaceName)),
                      DataCell(
                        Text(
                          peer.shortKey,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                      DataCell(Text(peer.allowedIps)),
                      DataCell(Text(peer.endpoint)),
                      DataCell(
                        Text(formatHandshakeAge(peer.latestHandshakeEpoch)),
                      ),
                      DataCell(
                        Text(
                          '↓ ${formatBytes(peer.rxBytes)} / ↑ ${formatBytes(peer.txBytes)}',
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
    );
  }
}
