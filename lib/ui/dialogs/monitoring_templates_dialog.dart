import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../../models/monitoring_models.dart';
import '../../models/server_profile.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';
import 'monitoring_editor_widgets.dart';

/// Gestor completo de Plantillas de Monitorización reutilizables.
/// Guardadas en la bóveda cifrada y exportables/importables en JSON sin secretos.
class MonitoringTemplatesDialog extends StatefulWidget {
  const MonitoringTemplatesDialog({
    super.key,
    required this.controller,
    this.initialTemplateId,
  });

  final CucuSysController controller;
  final String? initialTemplateId;

  @override
  State<MonitoringTemplatesDialog> createState() =>
      _MonitoringTemplatesDialogState();
}

class _MonitoringTemplatesDialogState extends State<MonitoringTemplatesDialog> {
  String? _selectedId;
  late TextEditingController _nameCtrl;
  late TextEditingController _descCtrl;
  late TextEditingController _pinnedCtrl;
  MonitoringConfig _draftConfig = const MonitoringConfig();
  List<String> _draftModules = const [];
  bool _dirty = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController();
    _descCtrl = TextEditingController();
    _pinnedCtrl = TextEditingController();

    final templates = widget.controller.templates;
    final initial = widget.initialTemplateId != null
        ? widget.controller.templateById(widget.initialTemplateId)
        : (templates.isNotEmpty ? templates.first : null);
    if (initial != null) {
      _loadTemplate(initial);
    }
  }

  void _loadTemplate(MonitoringTemplate tpl) {
    _selectedId = tpl.id;
    _nameCtrl.text = tpl.name;
    _descCtrl.text = tpl.description;
    _pinnedCtrl.text = tpl.pinnedServices.join(', ');
    _draftConfig = tpl.monitoring;
    _draftModules = [...tpl.recommendedModules];
    _dirty = false;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _pinnedCtrl.dispose();
    super.dispose();
  }

  Future<void> _createBlankTemplate() async {
    final tpl = MonitoringTemplate(
      id: generateId('tpl'),
      name: 'Nueva plantilla',
      description: 'Plantilla personalizada de monitorización Linux',
    );
    await widget.controller.saveTemplate(tpl);
    if (!mounted) return;
    setState(() => _loadTemplate(tpl));
  }

  Future<void> _addFromPreset(MonitoringTemplate preset) async {
    final existing = widget.controller.templateById(preset.id);
    final tpl = existing == null
        ? preset
        : preset.copyWith(
            id: generateId('tpl'),
            name: '${preset.name} (copia)',
          );
    await widget.controller.saveTemplate(tpl);
    if (!mounted) return;
    setState(() => _loadTemplate(tpl));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Plantilla "${tpl.name}" añadida.')),
    );
  }

  Future<void> _duplicateSelected() async {
    final current = _buildDraft();
    if (current == null) return;
    final copy = current.copyWith(
      id: generateId('tpl'),
      name: '${current.name} (copia)',
    );
    await widget.controller.saveTemplate(copy);
    if (!mounted) return;
    setState(() => _loadTemplate(copy));
  }

  MonitoringTemplate? _buildDraft() {
    if (_selectedId == null) return null;
    final name = _nameCtrl.text.trim().isEmpty
        ? 'Plantilla sin nombre'
        : _nameCtrl.text.trim();
    final pinned = _pinnedCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    return MonitoringTemplate(
      id: _selectedId!,
      name: name,
      description: _descCtrl.text.trim(),
      monitoring: _draftConfig,
      recommendedModules: _draftModules,
      pinnedServices: pinned,
    );
  }

  Future<void> _saveCurrent() async {
    final draft = _buildDraft();
    if (draft == null) return;
    await widget.controller.saveTemplate(draft);
    if (!mounted) return;
    setState(() => _dirty = false);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Plantilla "${draft.name}" guardada.')),
    );
  }

  Future<void> _deleteSelected() async {
    final id = _selectedId;
    if (id == null) return;
    final tpl = widget.controller.templateById(id);
    final assignedCount = widget.controller.servers
        .where((s) => s.monitoringTemplateId == id)
        .length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar plantilla'),
        content: Text(
          '¿Seguro que quieres eliminar "${tpl?.name ?? id}"?'
          '${assignedCount > 0 ? '\n\n$assignedCount servidor(es) usan esta plantilla y pasarán a usar valores globales (manteniendo sus sobrescrituras locales).' : ''}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await widget.controller.deleteTemplate(id);
    if (!mounted) return;
    setState(() {
      final remaining = widget.controller.templates;
      if (remaining.isNotEmpty) {
        _loadTemplate(remaining.first);
      } else {
        _selectedId = null;
        _dirty = false;
      }
    });
  }

  Future<void> _exportJson() async {
    final jsonText = widget.controller.exportTemplatesJson();
    await Clipboard.setData(ClipboardData(text: jsonText));
    final home = Platform.environment['HOME'] ?? '/tmp';
    final outFile = File(p.join(home, 'cucusys_templates_export.json'));
    await outFile.writeAsString(jsonText);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Plantillas exportadas (sin secretos) a ${outFile.path} y copiadas al portapapeles.',
        ),
      ),
    );
  }

  Future<void> _importJsonDialog() async {
    final ctrl = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Importar plantillas JSON'),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: ctrl,
            maxLines: 8,
            decoration: const InputDecoration(
              labelText: 'Pega el JSON de plantillas de CucuSys',
              border: OutlineInputBorder(),
              alignLabelWithHint: true,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            icon: const Icon(Icons.file_download_outlined, size: 17),
            label: const Text('Importar'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    if (raw == null || raw.isEmpty) return;
    try {
      final count = await widget.controller.importTemplatesJson(raw);
      if (!mounted) return;
      final list = widget.controller.templates;
      if (_selectedId == null && list.isNotEmpty) {
        setState(() => _loadTemplate(list.first));
      } else {
        setState(() {});
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Se importaron $count plantilla(s).')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al importar plantillas: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final templates = widget.controller.templates;
        final settings = widget.controller.settings;
        final allModules = widget.controller.moduleRegistry.allModules;

        return AlertDialog(
          title: Row(
            children: [
              const Icon(Icons.layers_outlined, size: 20, color: NocPalette.cyan),
              const SizedBox(width: 8),
              const Expanded(
                child: Text('Plantillas de Monitorización'),
              ),
              PopupMenuButton<MonitoringTemplate>(
                tooltip: 'Añadir plantilla predefinida',
                onSelected: _addFromPreset,
                itemBuilder: (_) => MonitoringTemplate.builtInPresets()
                    .map(
                      (p) => PopupMenuItem(
                        value: p,
                        child: Text(p.name),
                      ),
                    )
                    .toList(),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.2),
                    ),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome_outlined, size: 15),
                      SizedBox(width: 5),
                      Text('Predefinidas', style: TextStyle(fontSize: 12)),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: _exportJson,
                icon: const Icon(Icons.file_upload_outlined, size: 16),
                label: const Text('Exportar'),
              ),
              const SizedBox(width: 6),
              OutlinedButton.icon(
                onPressed: _importJsonDialog,
                icon: const Icon(Icons.file_download_outlined, size: 16),
                label: const Text('Importar'),
              ),
            ],
          ),
          content: SizedBox(
            width: 960,
            height: 600,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Columna izquierda: lista de plantillas
                SizedBox(
                  width: 265,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      FilledButton.tonalIcon(
                        onPressed: _createBlankTemplate,
                        icon: const Icon(Icons.add, size: 17),
                        label: const Text('Nueva plantilla'),
                      ),
                      const SizedBox(height: 10),
                      Expanded(
                        child: templates.isEmpty
                            ? Center(
                                child: Text(
                                  'Sin plantillas.\nCrea una nueva o añade una predefinida.',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              )
                            : ListView.separated(
                                itemCount: templates.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final tpl = templates[index];
                                  final selected = tpl.id == _selectedId;
                                  final assigned = widget.controller.servers
                                      .where((s) =>
                                          s.monitoringTemplateId == tpl.id)
                                      .length;
                                  return InkWell(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () =>
                                        setState(() => _loadTemplate(tpl)),
                                    child: Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: selected
                                            ? NocPalette.blue
                                                .withValues(alpha: 0.18)
                                            : Colors.white
                                                .withValues(alpha: 0.04),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: selected
                                              ? NocPalette.blue
                                                  .withValues(alpha: 0.65)
                                              : Colors.white
                                                  .withValues(alpha: 0.09),
                                        ),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            tpl.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                              fontSize: 13,
                                            ),
                                          ),
                                          const SizedBox(height: 3),
                                          Text(
                                            '$assigned servidor(es) · ${tpl.monitoring.processes.length} proc · ${tpl.monitoring.filesystemGroups.length} conj. FS',
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(fontSize: 11),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ),
                    ],
                  ),
                ),
                const VerticalDivider(width: 24),
                // Columna derecha: editor de la plantilla seleccionada
                Expanded(
                  child: _selectedId == null
                      ? const Center(
                          child: Text(
                            'Selecciona o crea una plantilla para editar sus reglas.',
                          ),
                        )
                      : SingleChildScrollView(
                          padding: const EdgeInsets.only(right: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _nameCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'Nombre de la plantilla *',
                                        border: OutlineInputBorder(),
                                        isDense: true,
                                      ),
                                      onChanged: (_) =>
                                          setState(() => _dirty = true),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    tooltip: 'Duplicar plantilla',
                                    icon: const Icon(Icons.copy_outlined,
                                        size: 19),
                                    onPressed: _duplicateSelected,
                                  ),
                                  IconButton(
                                    tooltip: 'Eliminar plantilla',
                                    icon: Icon(
                                      Icons.delete_outline,
                                      size: 19,
                                      color:
                                          Theme.of(context).colorScheme.error,
                                    ),
                                    onPressed: _deleteSelected,
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _descCtrl,
                                maxLines: 2,
                                decoration: const InputDecoration(
                                  labelText: 'Descripción',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                onChanged: (_) => setState(() => _dirty = true),
                              ),
                              const SizedBox(height: 16),
                              MonitoringConfigEditor(
                                value: _draftConfig,
                                onChanged: (next) {
                                  setState(() {
                                    _draftConfig = next;
                                    _dirty = true;
                                  });
                                },
                                inheritedLabel: 'Global',
                                inheritedCpuWarning:
                                    settings.defaultCpuWarningPercent,
                                inheritedCpuCritical:
                                    settings.defaultCpuCriticalPercent,
                                inheritedCpuMode:
                                    settings.defaultCpuEvaluationMode,
                                inheritedCpuWindowMinutes:
                                    settings.defaultCpuWindowMinutes,
                                inheritedSwapWarning:
                                    settings.defaultSwapWarningPercent,
                                inheritedSwapCritical:
                                    settings.defaultSwapCriticalPercent,
                                inheritedSwapMinAbsoluteMb:
                                    settings.defaultSwapMinAbsoluteMb,
                                inheritedDiskWarning:
                                    settings.defaultDiskWarningPercent,
                                inheritedDiskCritical:
                                    settings.defaultDiskCriticalPercent,
                                inheritedInodeWarning:
                                    settings.defaultInodeWarningPercent,
                                inheritedInodeCritical:
                                    settings.defaultInodeCriticalPercent,
                                inheritedAntiFlappingCycles:
                                    settings.defaultAntiFlappingCycles,
                                inheritedAutoDetectWebsites:
                                    settings.defaultAutoDetectWebsites,
                              ),
                              const Divider(height: 24),
                              Text(
                                'Módulos recomendados y servicios fijados',
                                style: Theme.of(context)
                                    .textTheme
                                    .titleSmall
                                    ?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Si un servidor no define módulos propios, usará los módulos recomendados de la plantilla (vacío = autodetección total). Los servicios fijados se suman a los del servidor.',
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: allModules.map((mod) {
                                  final selected =
                                      _draftModules.contains(mod.id);
                                  return FilterChip(
                                    label: Text(
                                      mod.name,
                                      style: const TextStyle(fontSize: 11.5),
                                    ),
                                    avatar: Icon(
                                      mod.icon,
                                      size: 14,
                                      color: mod.accentColor,
                                    ),
                                    selected: selected,
                                    onSelected: (v) {
                                      setState(() {
                                        if (v) {
                                          _draftModules = [
                                            ..._draftModules,
                                            mod.id,
                                          ];
                                        } else {
                                          _draftModules = _draftModules
                                              .where((x) => x != mod.id)
                                              .toList();
                                        }
                                        _dirty = true;
                                      });
                                    },
                                  );
                                }).toList(),
                              ),
                              const SizedBox(height: 12),
                              TextField(
                                controller: _pinnedCtrl,
                                decoration: const InputDecoration(
                                  labelText:
                                      'Servicios systemd fijados (separados por comas)',
                                  hintText: 'mariadb, nginx, postfix, redis-server',
                                  border: OutlineInputBorder(),
                                  isDense: true,
                                ),
                                onChanged: (_) => setState(() => _dirty = true),
                              ),
                              const SizedBox(height: 16),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
            if (_selectedId != null)
              FilledButton.icon(
                onPressed: _saveCurrent,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(_dirty ? 'Guardar cambios*' : 'Guardar plantilla'),
              ),
          ],
        );
      },
    );
  }
}
