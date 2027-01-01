import 'package:flutter/material.dart';

import '../../core/modules/infra_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/infra_inspectors.dart'
    show
        MdRaidArrayInfo,
        ZfsPoolInfo,
        SmartDiskHealthInfo,
        StorageHealthData;

/// Módulo acoplable para supervisar la salud del almacenamiento físico:
/// RAID Linux (`/proc/mdstat`), pools ZFS (`zpool`) y discos SMART (`smartctl -H`).
class StorageHealthModule extends CucuSysModule {
  const StorageHealthModule();

  static const _inspector = StorageHealthInspector();

  @override
  String get id => 'storage_health';

  @override
  String get name => 'Salud RAID / ZFS / SMART';

  @override
  String get description =>
      'Supervisa arrays mdadm (/proc/mdstat), pools ZFS y estado SMART de discos físicos';

  @override
  String get category => 'Almacenamiento';

  @override
  IconData get icon => Icons.sd_storage_outlined;

  @override
  Color get accentColor => const Color(0xFF14B8A6);

  @override
  String get helpGuide =>
      'Autodetecta hardware y pools de almacenamiento en servidores Linux:\n'
      '• RAID software (mdadm): lee /proc/mdstat y alerta en CRITICAL si algún array está degradado (p. ej. [U_] o inactive) o en WARNING durante reconstrucción/resync.\n'
      '• ZFS: consulta zpool list para detectar pools DEGRADED (WARNING) o FAULTED/UNAVAIL/OFFLINE (CRITICAL).\n'
      '• SMART: cuando smartctl está instalado, comprueba smartctl -H en discos físicos (SATA/SAS/NVMe) y genera alerta CRITICAL si algún disco informa FAILED.\n'
      'Si el servidor es un VPS sin mdstat, ZFS ni SMART accesible, el módulo permanece oculto automáticamente.';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(String output) =>
      StorageHealthInspector.parseOutput(output);

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as StorageHealthData?;
    if (data == null) {
      return ModuleCardFrame(
        module: this,
        result: result,
        child: const Text('Sin datos de almacenamiento físico.'),
      );
    }

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        IconButton(
          tooltip: 'Reescanear RAID / ZFS / SMART',
          icon: const Icon(Icons.refresh, size: 18),
          onPressed: actions.refreshModule,
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data.mdArrays.isNotEmpty) ...[
            const Text(
              'Arrays RAID (mdadm)',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            for (final a in data.mdArrays)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.circle,
                  size: 10,
                  color: a.degraded
                      ? const Color(0xFFEF4444)
                      : (a.rebuilding
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF10B981)),
                ),
                title: Text('${a.device} (${a.level})'),
                subtitle: Text(
                  '${a.state}${a.memberMask.isNotEmpty ? ' · [${a.memberMask}]' : ''}${a.detail.isNotEmpty ? ' · ${a.detail}' : ''}',
                ),
              ),
            const SizedBox(height: 8),
          ],
          if (data.zfsPools.isNotEmpty) ...[
            const Text(
              'Pools ZFS',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            for (final z in data.zfsPools)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.circle,
                  size: 10,
                  color: z.isHealthy
                      ? const Color(0xFF10B981)
                      : (z.isDegraded
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFFEF4444)),
                ),
                title: Text('${z.name} · ${z.health}'),
                subtitle: Text(
                  'Usado ${z.alloc} / ${z.size} (Libre ${z.free} · ${z.cap})',
                ),
              ),
            const SizedBox(height: 8),
          ],
          if (data.smartDisks.isNotEmpty) ...[
            const Text(
              'Salud SMART de discos físicos',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
            ),
            const SizedBox(height: 6),
            for (final d in data.smartDisks)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Icon(
                  Icons.circle,
                  size: 10,
                  color: d.passed
                      ? const Color(0xFF10B981)
                      : (d.failed
                          ? const Color(0xFFEF4444)
                          : const Color(0xFFF59E0B)),
                ),
                title: Text(d.device),
                subtitle: Text('SMART: ${d.status}'),
              ),
          ],
        ],
      ),
    );
  }
}
