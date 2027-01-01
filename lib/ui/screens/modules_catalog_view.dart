import 'package:flutter/material.dart';

import '../../modules/cucusys_module.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

class ModulesCatalogView extends StatelessWidget {
  const ModulesCatalogView({
    super.key,
    required this.controller,
  });

  final CucuSysController controller;

  @override
  Widget build(BuildContext context) {
    final modules = controller.moduleRegistry.allModules;
    final servers = controller.servers;

    return Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Catálogo de Módulos Acoplables',
                    style: Theme.of(context)
                        .textTheme
                        .titleLarge
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    'Arquitectura extensible: cada módulo se autodetecta o se asigna por servidor',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: servers.isEmpty
                    ? null
                    : () => controller.refreshAllServers(includeModules: true),
                icon: const Icon(Icons.radar, size: 18),
                label: const Text('Escanear módulos en todos'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final cols = constraints.maxWidth >= 1050
                    ? 3
                    : (constraints.maxWidth >= 680 ? 2 : 1);
                return GridView.builder(
                  itemCount: modules.length,
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    mainAxisExtent: 224,
                    crossAxisSpacing: 14,
                    mainAxisSpacing: 14,
                  ),
                  itemBuilder: (context, index) {
                    final mod = modules[index];
                    final detectedOn = <(String, String, ModuleInspectionResult)>[];
                    for (final s in servers) {
                      final r = controller.runtimeFor(s.id).moduleResults[mod.id];
                      if (r != null && r.detected) {
                        detectedOn.add((s.id, s.name, r));
                      }
                    }

                    final alertsCount = controller.activeAlerts
                        .where((a) => a.moduleId == mod.id)
                        .length;

                    return InkWell(
                      borderRadius: BorderRadius.circular(14),
                      onTap: () => controller.openModuleFullscreen(mod.id),
                      child: NocGlassCard(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(9),
                                  decoration: BoxDecoration(
                                    color:
                                        mod.accentColor.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color:
                                          mod.accentColor.withValues(alpha: 0.4),
                                    ),
                                  ),
                                  child: Icon(
                                    mod.icon,
                                    color: mod.accentColor,
                                    size: 20,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        mod.name,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      Text(
                                        '${mod.category} · id: ${mod.id}',
                                        style: Theme.of(context)
                                            .textTheme
                                            .labelSmall,
                                      ),
                                    ],
                                  ),
                                ),
                                if (alertsCount > 0)
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color:
                                          NocPalette.red.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      '$alertsCount alerta(s)',
                                      style: const TextStyle(
                                        fontSize: 10.5,
                                        color: NocPalette.red,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                IconButton(
                                  tooltip: 'Abrir a pantalla completa',
                                  icon: const Icon(Icons.open_in_full, size: 16),
                                  onPressed: () =>
                                      controller.openModuleFullscreen(mod.id),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Text(
                              mod.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            const Spacer(),
                            if (detectedOn.isEmpty)
                              Text(
                                servers.isEmpty
                                    ? 'Añade servidores para escanear este módulo'
                                    : 'No detectado aún · Clic para abrir',
                                style: Theme.of(context).textTheme.labelSmall,
                              )
                            else
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: detectedOn.take(4).map((entry) {
                                  final hColor =
                                      entry.$3.health == ModuleHealth.critical
                                          ? NocPalette.red
                                          : (entry.$3.health ==
                                                  ModuleHealth.warning
                                              ? NocPalette.amber
                                              : NocPalette.green);
                                  return ActionChip(
                                    visualDensity: VisualDensity.compact,
                                    avatar: Icon(
                                      Icons.circle,
                                      size: 9,
                                      color: hColor,
                                    ),
                                    label: Text(
                                      entry.$2,
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                    onPressed: () =>
                                        controller.openModuleFullscreen(
                                      mod.id,
                                      serverId: entry.$1,
                                    ),
                                  );
                                }).toList(),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
