import 'package:flutter/material.dart';

import '../../models/monitoring_models.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';
import 'monitoring_editor_widgets.dart';
import 'monitoring_templates_dialog.dart';

/// Resultado de editar la monitorización de un servidor.
class ServerMonitoringResult {
  const ServerMonitoringResult({
    this.templateId,
    this.monitoringConfig,
    this.monitoringPaused,
  });

  final String? templateId;
  final MonitoringConfig? monitoringConfig;
  final bool? monitoringPaused;
}

/// Diálogo de configuración de monitorización específica para un servidor
/// (herencia en 3 niveles: Global -> Plantilla -> Sobrescrituras del servidor).
class ServerMonitoringDialog extends StatefulWidget {
  const ServerMonitoringDialog({
    super.key,
    required this.controller,
    required this.server,
    this.initialTemplateId,
    this.initialConfig,
    this.initialPaused,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final String? initialTemplateId;
  final MonitoringConfig? initialConfig;
  final bool? initialPaused;

  @override
  State<ServerMonitoringDialog> createState() => _ServerMonitoringDialogState();
}

class _ServerMonitoringDialogState extends State<ServerMonitoringDialog> {
  String? _selectedTemplateId;
  late MonitoringConfig _draftConfig;
  late bool _monitoringPaused;

  @override
  void initState() {
    super.initState();
    _selectedTemplateId =
        widget.initialTemplateId ?? widget.server.monitoringTemplateId;
    _draftConfig = widget.initialConfig ??
        widget.server.monitoringConfig ??
        const MonitoringConfig();
    _monitoringPaused = widget.initialPaused ?? widget.server.monitoringPaused;
  }

  Future<void> _openTemplatesManager() async {
    await showDialog<void>(
      context: context,
      builder: (_) => MonitoringTemplatesDialog(
        controller: widget.controller,
        initialTemplateId: _selectedTemplateId,
      ),
    );
    if (!mounted) return;
    setState(() {
      if (_selectedTemplateId != null &&
          widget.controller.templateById(_selectedTemplateId) == null) {
        _selectedTemplateId = null;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final settings = widget.controller.settings;
    final templates = widget.controller.templates;
    final selectedTemplate = widget.controller.templateById(_selectedTemplateId);
    final tplMon = selectedTemplate?.monitoring;

    // Valores heredados (Global + Plantilla) para mostrar como referencia en placeholders
    final inheritedLabel = selectedTemplate?.name ?? 'Global';
    final inheritedCpuWarn =
        tplMon?.cpu?.warningPercent ?? settings.defaultCpuWarningPercent;
    final inheritedCpuCrit =
        tplMon?.cpu?.criticalPercent ?? settings.defaultCpuCriticalPercent;
    final inheritedCpuMode =
        tplMon?.cpu?.evaluationMode ?? settings.defaultCpuEvaluationMode;
    final inheritedCpuWin =
        tplMon?.cpu?.windowMinutes ?? settings.defaultCpuWindowMinutes;
    final inheritedSwapWarn =
        tplMon?.swap?.warningPercent ?? settings.defaultSwapWarningPercent;
    final inheritedSwapCrit =
        tplMon?.swap?.criticalPercent ?? settings.defaultSwapCriticalPercent;
    final inheritedSwapMinMb =
        tplMon?.swap?.minAbsoluteMb ?? settings.defaultSwapMinAbsoluteMb;
    final inheritedDiskWarn =
        tplMon?.diskDefaultWarningPercent ?? settings.defaultDiskWarningPercent;
    final inheritedDiskCrit = tplMon?.diskDefaultCriticalPercent ??
        settings.defaultDiskCriticalPercent;
    final inheritedInodeWarn = tplMon?.inodeDefaultWarningPercent ??
        settings.defaultInodeWarningPercent;
    final inheritedInodeCrit = tplMon?.inodeDefaultCriticalPercent ??
        settings.defaultInodeCriticalPercent;
    final inheritedAntiFlapping =
        tplMon?.antiFlappingCycles ?? settings.defaultAntiFlappingCycles;
    final inheritedAutoDetectWeb =
        tplMon?.autoDetectWebsites ?? settings.defaultAutoDetectWebsites;

    final detectedMounts = widget.controller
            .runtimeFor(widget.server.id)
            .metrics
            ?.disks
            .map((d) => d.mountPoint)
            .toList() ??
        const <String>[];

    // Procesos heredados que aún no están sobrescritos en el servidor
    final overriddenProcIds = _draftConfig.processes.map((p) => p.id).toSet();
    final inheritedProcesses = (tplMon?.processes ?? const <ProcessMonitorRule>[])
        .where((p) => !overriddenProcIds.contains(p.id))
        .toList();

    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.tune, size: 20, color: NocPalette.cyan),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Monitorización de ${widget.server.name}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 720,
        height: 580,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(right: 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Material(
                color: _monitoringPaused
                    ? NocPalette.amber.withValues(alpha: 0.1)
                    : Colors.white.withValues(alpha: 0.04),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(
                    color: _monitoringPaused
                        ? NocPalette.amber.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: SwitchListTile(
                  dense: true,
                  secondary: Icon(
                    _monitoringPaused
                        ? Icons.pause_circle_outline
                        : Icons.monitor_heart_outlined,
                    color: _monitoringPaused
                        ? NocPalette.amber
                        : NocPalette.green,
                  ),
                  title: Text(
                    _monitoringPaused
                        ? 'Monitorización pausada'
                        : 'Monitorización activa',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  subtitle: Text(
                    _monitoringPaused
                        ? 'Pausada: no se ejecutan comprobaciones SSH, healthchecks ni alertas.'
                        : 'Activa: se ejecutan comprobaciones periódicas, healthchecks y alertas.',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  value: !_monitoringPaused,
                  onChanged: (active) =>
                      setState(() => _monitoringPaused = !active),
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: NocPalette.cyan.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: NocPalette.cyan.withValues(alpha: 0.3),
                  ),
                ),
                child: const Text(
                  'Herencia en 3 niveles: 1) Valores globales de CucuSys → 2) Plantilla asignada (opcional) → 3) Sobrescrituras específicas de este servidor (máxima prioridad).',
                  style: TextStyle(fontSize: 12),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: selectedTemplate?.id ?? '',
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Plantilla de monitorización asignada',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: [
                        const DropdownMenuItem(
                          value: '',
                          child: Text('Sin plantilla (heredar solo globales)'),
                        ),
                        for (final tpl in templates)
                          DropdownMenuItem(
                            value: tpl.id,
                            child: Text(tpl.name),
                          ),
                      ],
                      onChanged: (v) {
                        setState(() {
                          _selectedTemplateId =
                              (v == null || v.isEmpty) ? null : v;
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _openTemplatesManager,
                    icon: const Icon(Icons.layers_outlined, size: 16),
                    label: const Text('Plantillas'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              MonitoringConfigEditor(
                value: _draftConfig,
                onChanged: (next) => setState(() => _draftConfig = next),
                inheritedLabel: inheritedLabel,
                inheritedCpuWarning: inheritedCpuWarn,
                inheritedCpuCritical: inheritedCpuCrit,
                inheritedCpuMode: inheritedCpuMode,
                inheritedCpuWindowMinutes: inheritedCpuWin,
                inheritedSwapWarning: inheritedSwapWarn,
                inheritedSwapCritical: inheritedSwapCrit,
                inheritedSwapMinAbsoluteMb: inheritedSwapMinMb,
                inheritedDiskWarning: inheritedDiskWarn,
                inheritedDiskCritical: inheritedDiskCrit,
                inheritedInodeWarning: inheritedInodeWarn,
                inheritedInodeCritical: inheritedInodeCrit,
                inheritedAntiFlappingCycles: inheritedAntiFlapping,
                inheritedAutoDetectWebsites: inheritedAutoDetectWeb,
                inheritedProcesses: inheritedProcesses,
                inheritedFilesystemGroups:
                    tplMon?.filesystemGroups ?? const [],
                inheritedFilesystemRules: tplMon?.filesystemRules ?? const [],
                inheritedMaintenanceWindows:
                    tplMon?.maintenanceWindows ?? const [],
                inheritedHealthChecks: tplMon?.healthChecks ?? const [],
                detectedMountPoints: detectedMounts,
              ),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          onPressed: _draftConfig.isEmpty
              ? null
              : () => setState(() => _draftConfig = const MonitoringConfig()),
          icon: const Icon(Icons.restart_alt, size: 17),
          label: const Text('Limpiar sobrescrituras'),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancelar'),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              onPressed: () {
                Navigator.of(context).pop(
                  ServerMonitoringResult(
                    templateId: _selectedTemplateId,
                    monitoringConfig:
                        _draftConfig.isEmpty ? null : _draftConfig,
                    monitoringPaused: _monitoringPaused,
                  ),
                );
              },
              icon: const Icon(Icons.save_outlined, size: 17),
              label: const Text('Guardar'),
            ),
          ],
        ),
      ],
    );
  }
}
