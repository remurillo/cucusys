import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../models/monitoring_models.dart';
import '../../models/server_profile.dart';
import '../widgets/noc_chrome.dart';

Color severityColor(MonitorSeverity severity) {
  return switch (severity) {
    MonitorSeverity.ok => NocPalette.green,
    MonitorSeverity.warning => NocPalette.amber,
    MonitorSeverity.critical => NocPalette.red,
  };
}

/// Diálogo para crear o editar una regla de monitorización de procesos (min / max instancias).
class ProcessRuleEditorDialog extends StatefulWidget {
  const ProcessRuleEditorDialog({
    super.key,
    this.existing,
  });

  final ProcessMonitorRule? existing;

  @override
  State<ProcessRuleEditorDialog> createState() =>
      _ProcessRuleEditorDialogState();
}

class _ProcessRuleEditorDialogState extends State<ProcessRuleEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _patternCtrl;
  late final TextEditingController _minCtrl;
  late final TextEditingController _maxCtrl;
  late bool _matchFullCommand;
  late bool _hasMaxLimit;
  late bool _criticalWhenZero;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _patternCtrl = TextEditingController(text: e?.pattern ?? '');
    _minCtrl = TextEditingController(text: '${e?.minInstances ?? 1}');
    _hasMaxLimit = e?.maxInstances != null;
    _maxCtrl = TextEditingController(
      text: e?.maxInstances != null ? '${e!.maxInstances}' : '${e?.minInstances ?? 1}',
    );
    _matchFullCommand = e?.matchFullCommand ?? true;
    _criticalWhenZero = e?.criticalWhenZero ?? false;
    _enabled = e?.enabled ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _patternCtrl.dispose();
    _minCtrl.dispose();
    _maxCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final minVal = int.tryParse(_minCtrl.text.trim()) ?? 1;
    int? maxVal;
    if (_hasMaxLimit) {
      final parsedMax = int.tryParse(_maxCtrl.text.trim()) ?? minVal;
      maxVal = parsedMax < minVal ? minVal : parsedMax;
    }
    final pattern = _patternCtrl.text.trim();
    final name = _nameCtrl.text.trim().isEmpty ? pattern : _nameCtrl.text.trim();

    Navigator.of(context).pop(
      ProcessMonitorRule(
        id: widget.existing?.id ?? generateId('proc'),
        name: name,
        pattern: pattern,
        matchFullCommand: _matchFullCommand,
        minInstances: minVal < 0 ? 0 : minVal,
        maxInstances: maxVal,
        criticalWhenZero: _criticalWhenZero,
        enabled: _enabled,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(isEdit ? 'Editar proceso supervisado' : 'Añadir proceso a supervisar'),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _nameCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Nombre descriptivo',
                    hintText: 'Ej. Backup Daemon, PHP-FPM workers, Nginx master',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _patternCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Patrón o nombre de proceso *',
                    hintText: 'Ej. backupd, php-fpm: pool, /usr/sbin/nginx',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Introduce el patrón o nombre del proceso'
                      : null,
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<bool>(
                  initialValue: _matchFullCommand,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Modo de búsqueda SSH',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: true,
                      child: Text('Línea de comando completa (pgrep -f)'),
                    ),
                    DropdownMenuItem(
                      value: false,
                      child: Text('Nombre exacto de binario (pgrep -x)'),
                    ),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _matchFullCommand = v);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: _minCtrl,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Mínimo esperado *',
                          helperText: 'WARNING si < mínimo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) {
                          final n = int.tryParse((v ?? '').trim());
                          if (n == null || n < 0) return '≥ 0';
                          return null;
                        },
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextFormField(
                        controller: _maxCtrl,
                        enabled: _hasMaxLimit,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          labelText: 'Máximo permitido',
                          helperText: _hasMaxLimit
                              ? 'CRITICAL si > máximo (min=max exige exacto)'
                              : 'Sin límite máximo',
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        validator: (v) {
                          if (!_hasMaxLimit) return null;
                          final maxN = int.tryParse((v ?? '').trim());
                          final minN = int.tryParse(_minCtrl.text.trim()) ?? 0;
                          if (maxN == null || maxN < minN) {
                            return 'Debe ser ≥ $minN';
                          }
                          return null;
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Definir límite máximo de instancias'),
                  subtitle: const Text(
                    'Si mínimo == máximo exige ese número exacto; superar el máximo genera alerta CRITICAL.',
                  ),
                  value: _hasMaxLimit,
                  onChanged: (v) {
                    setState(() {
                      _hasMaxLimit = v;
                      if (v && _maxCtrl.text.trim().isEmpty) {
                        _maxCtrl.text = _minCtrl.text.trim().isEmpty
                            ? '1'
                            : _minCtrl.text.trim();
                      }
                    });
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('CRITICAL si cae a 0 instancias'),
                  subtitle: const Text(
                    'Por defecto caer por debajo del mínimo es WARNING; actívalo para escalar a CRITICAL si se detiene por completo.',
                  ),
                  value: _criticalWhenZero,
                  onChanged: (v) => setState(() => _criticalWhenZero = v),
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Regla habilitada'),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Diálogo para crear o editar un conjunto lógico de sistemas de archivos.
class FilesystemGroupEditorDialog extends StatefulWidget {
  const FilesystemGroupEditorDialog({
    super.key,
    this.existing,
  });

  final FilesystemGroup? existing;

  @override
  State<FilesystemGroupEditorDialog> createState() =>
      _FilesystemGroupEditorDialogState();
}

class _FilesystemGroupEditorDialogState
    extends State<FilesystemGroupEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _warnCtrl;
  late final TextEditingController _critCtrl;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _warnCtrl = TextEditingController(
      text: (e?.warningPercent ?? 82).toStringAsFixed(0),
    );
    _critCtrl = TextEditingController(
      text: (e?.criticalPercent ?? 92).toStringAsFixed(0),
    );
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _warnCtrl.dispose();
    _critCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final warn = (double.tryParse(_warnCtrl.text.trim()) ?? 82).clamp(1.0, 100.0);
    final crit = (double.tryParse(_critCtrl.text.trim()) ?? 92).clamp(warn, 100.0);
    Navigator.of(context).pop(
      FilesystemGroup(
        id: widget.existing?.id ?? generateId('fsg'),
        name: _nameCtrl.text.trim(),
        warningPercent: warn,
        criticalPercent: crit,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    return AlertDialog(
      title: Text(
        isEdit ? 'Editar conjunto lógico de FS' : 'Nuevo conjunto lógico de FS',
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'La ocupación global del conjunto se calcula en bytes exactos (∑ usados / ∑ capacidad total × 100).',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre del conjunto *',
                  hintText: 'Ej. Pool de Backup, Cabina Media, Pool Almacenamiento',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                validator: (v) => (v == null || v.trim().isEmpty)
                    ? 'Introduce un nombre para el conjunto'
                    : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _warnCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Umbral WARNING (%) *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) {
                        final n = double.tryParse((v ?? '').trim());
                        if (n == null || n < 1 || n > 100) return '1..100';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _critCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Umbral CRITICAL (%) *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) {
                        final n = double.tryParse((v ?? '').trim());
                        final w = double.tryParse(_warnCtrl.text.trim()) ?? 1;
                        if (n == null || n < w || n > 100) return '$w..100';
                        return null;
                      },
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Guardar'),
        ),
      ],
    );
  }
}

enum _FsAssignmentMode { independent, existingGroup, newGroup }

/// Resultado devuelto al guardar una regla de sistema de archivos (con conjunto nuevo opcional).
class FilesystemRuleEditorResult {
  const FilesystemRuleEditorResult({
    required this.rule,
    this.newGroup,
  });

  final FilesystemRule rule;
  final FilesystemGroup? newGroup;
}

/// Diálogo completo para configurar un FS como:
/// 1) Independiente (umbrales propios o excluido)
/// 2) Perteneciente a un conjunto existente
/// 3) Perteneciente a un conjunto nuevo que se crea en el acto.
class FilesystemRuleEditorDialog extends StatefulWidget {
  const FilesystemRuleEditorDialog({
    super.key,
    this.existing,
    this.initialMountPoint,
    required this.availableGroups,
    this.detectedMountPoints = const [],
    this.defaultWarningPercent = 82,
    this.defaultCriticalPercent = 92,
    this.defaultInodeWarningPercent = 85,
    this.defaultInodeCriticalPercent = 95,
  });

  final FilesystemRule? existing;
  final String? initialMountPoint;
  final List<FilesystemGroup> availableGroups;
  final List<String> detectedMountPoints;
  final double defaultWarningPercent;
  final double defaultCriticalPercent;
  final double defaultInodeWarningPercent;
  final double defaultInodeCriticalPercent;

  @override
  State<FilesystemRuleEditorDialog> createState() =>
      _FilesystemRuleEditorDialogState();
}

class _FilesystemRuleEditorDialogState
    extends State<FilesystemRuleEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _mountCtrl;
  late final TextEditingController _warnCtrl;
  late final TextEditingController _critCtrl;
  late final TextEditingController _inodeWarnCtrl;
  late final TextEditingController _inodeCritCtrl;
  late final TextEditingController _newGroupNameCtrl;
  late final TextEditingController _newGroupWarnCtrl;
  late final TextEditingController _newGroupCritCtrl;

  late _FsAssignmentMode _mode;
  String? _selectedGroupId;
  late bool _excluded;
  late bool _evaluateIndividually;
  late bool _expectedMounted;
  late bool _alertOnReadOnly;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _mountCtrl = TextEditingController(
      text: e?.mountPoint ?? widget.initialMountPoint ?? '/',
    );
    _warnCtrl = TextEditingController(
      text: e?.warningPercent != null
          ? e!.warningPercent!.toStringAsFixed(0)
          : '',
    );
    _critCtrl = TextEditingController(
      text: e?.criticalPercent != null
          ? e!.criticalPercent!.toStringAsFixed(0)
          : '',
    );
    _inodeWarnCtrl = TextEditingController(
      text: e?.inodeWarningPercent != null
          ? e!.inodeWarningPercent!.toStringAsFixed(0)
          : '',
    );
    _inodeCritCtrl = TextEditingController(
      text: e?.inodeCriticalPercent != null
          ? e!.inodeCriticalPercent!.toStringAsFixed(0)
          : '',
    );
    _newGroupNameCtrl = TextEditingController();
    _newGroupWarnCtrl = TextEditingController(
      text: widget.defaultWarningPercent.toStringAsFixed(0),
    );
    _newGroupCritCtrl = TextEditingController(
      text: widget.defaultCriticalPercent.toStringAsFixed(0),
    );

    _excluded = e?.excluded ?? false;
    _evaluateIndividually = e?.evaluateIndividually ?? false;
    _expectedMounted = e?.expectedMounted ?? false;
    _alertOnReadOnly = e?.alertOnReadOnly ?? true;

    final hasExistingGroup = e?.groupId != null &&
        widget.availableGroups.any((g) => g.id == e!.groupId);
    if (hasExistingGroup) {
      _mode = _FsAssignmentMode.existingGroup;
      _selectedGroupId = e!.groupId;
    } else {
      _mode = _FsAssignmentMode.independent;
      _selectedGroupId = widget.availableGroups.isNotEmpty
          ? widget.availableGroups.first.id
          : null;
    }
  }

  @override
  void dispose() {
    _mountCtrl.dispose();
    _warnCtrl.dispose();
    _critCtrl.dispose();
    _inodeWarnCtrl.dispose();
    _inodeCritCtrl.dispose();
    _newGroupNameCtrl.dispose();
    _newGroupWarnCtrl.dispose();
    _newGroupCritCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final mount = normalizeMountPoint(_mountCtrl.text);
    final warn = _warnCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_warnCtrl.text.trim())?.clamp(1.0, 100.0);
    final rawCrit = _critCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_critCtrl.text.trim())?.clamp(1.0, 100.0);
    final crit = (rawCrit != null && warn != null && rawCrit < warn)
        ? warn
        : rawCrit;
    final inodeWarn = _inodeWarnCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_inodeWarnCtrl.text.trim())?.clamp(1.0, 100.0);
    final rawInodeCrit = _inodeCritCtrl.text.trim().isEmpty
        ? null
        : double.tryParse(_inodeCritCtrl.text.trim())?.clamp(1.0, 100.0);
    final inodeCrit =
        (rawInodeCrit != null && inodeWarn != null && rawInodeCrit < inodeWarn)
            ? inodeWarn
            : rawInodeCrit;

    FilesystemGroup? createdGroup;
    String? groupId;

    if (!_excluded) {
      if (_mode == _FsAssignmentMode.existingGroup) {
        groupId = _selectedGroupId;
      } else if (_mode == _FsAssignmentMode.newGroup) {
        final gWarn = (double.tryParse(_newGroupWarnCtrl.text.trim()) ??
                widget.defaultWarningPercent)
            .clamp(1.0, 100.0);
        final gCrit = (double.tryParse(_newGroupCritCtrl.text.trim()) ??
                widget.defaultCriticalPercent)
            .clamp(gWarn, 100.0);
        createdGroup = FilesystemGroup(
          id: generateId('fsg'),
          name: _newGroupNameCtrl.text.trim(),
          warningPercent: gWarn,
          criticalPercent: gCrit,
        );
        groupId = createdGroup.id;
      }
    }

    Navigator.of(context).pop(
      FilesystemRuleEditorResult(
        rule: FilesystemRule(
          mountPoint: mount,
          warningPercent: warn,
          criticalPercent: crit,
          inodeWarningPercent: inodeWarn,
          inodeCriticalPercent: inodeCrit,
          expectedMounted: _excluded ? false : _expectedMounted,
          alertOnReadOnly: _alertOnReadOnly,
          excluded: _excluded,
          groupId: groupId,
          evaluateIndividually:
              groupId != null ? _evaluateIndividually : false,
        ),
        newGroup: createdGroup,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.existing != null;
    final hasGroups = widget.availableGroups.isNotEmpty;

    return AlertDialog(
      title: Text(
        isEdit ? 'Configurar sistema de archivos' : 'Añadir regla de sistema de archivos',
      ),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _mountCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Punto de montaje *',
                    hintText: 'Ej. /, /var/vmail, /mnt/pool01',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) => (v == null || v.trim().isEmpty)
                      ? 'Indica el punto de montaje'
                      : null,
                ),
                if (widget.detectedMountPoints.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: widget.detectedMountPoints.map((mp) {
                      return ActionChip(
                        label: Text(mp, style: const TextStyle(fontSize: 11.5)),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => setState(() => _mountCtrl.text = mp),
                      );
                    }).toList(),
                  ),
                ],
                const SizedBox(height: 10),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Excluir este FS de alertas'),
                  subtitle: const Text(
                    'Se seguirá mostrando en Almacenamiento, pero nunca generará avisos ni alertas críticas.',
                  ),
                  value: _excluded,
                  onChanged: (v) => setState(() => _excluded = v),
                ),
                if (!_excluded) ...[
                  const Divider(height: 20),
                  Text(
                    'Modo de agrupación',
                    style: Theme.of(context).textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<_FsAssignmentMode>(
                    segments: [
                      const ButtonSegment(
                        value: _FsAssignmentMode.independent,
                        label: Text('Independiente', style: TextStyle(fontSize: 12)),
                      ),
                      ButtonSegment(
                        value: _FsAssignmentMode.existingGroup,
                        enabled: hasGroups,
                        label: const Text('Conjunto existente', style: TextStyle(fontSize: 12)),
                      ),
                      const ButtonSegment(
                        value: _FsAssignmentMode.newGroup,
                        label: Text('Nuevo conjunto', style: TextStyle(fontSize: 12)),
                      ),
                    ],
                    selected: {_mode},
                    onSelectionChanged: (sel) {
                      setState(() => _mode = sel.first);
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_mode == _FsAssignmentMode.existingGroup && hasGroups) ...[
                    DropdownButtonFormField<String>(
                      initialValue: _selectedGroupId,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Conjunto lógico',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: widget.availableGroups
                          .map(
                            (g) => DropdownMenuItem(
                              value: g.id,
                              child: Text(
                                '${g.name} (W: ${g.warningPercent.toStringAsFixed(0)}% / C: ${g.criticalPercent.toStringAsFixed(0)}%)',
                              ),
                            ),
                          )
                          .toList(),
                      onChanged: (v) => setState(() => _selectedGroupId = v),
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Evaluar también alertas individuales'),
                      subtitle: const Text(
                        'Desactivado por defecto para evitar alertas duplicadas (se alerta a nivel de conjunto).',
                      ),
                      value: _evaluateIndividually,
                      onChanged: (v) =>
                          setState(() => _evaluateIndividually = v),
                    ),
                  ],
                  if (_mode == _FsAssignmentMode.newGroup) ...[
                    TextFormField(
                      controller: _newGroupNameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Nombre del nuevo conjunto lógico *',
                        hintText: 'Ej. Pool de Almacenamiento',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) {
                        if (_mode != _FsAssignmentMode.newGroup || _excluded) {
                          return null;
                        }
                        return (v == null || v.trim().isEmpty)
                            ? 'Indica el nombre del conjunto'
                            : null;
                      },
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _newGroupWarnCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Conjunto WARNING (%)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _newGroupCritCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Conjunto CRITICAL (%)',
                              border: OutlineInputBorder(),
                              isDense: true,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    SwitchListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Evaluar también alertas individuales'),
                      subtitle: const Text(
                        'Desactivado por defecto para evaluar solo el conjunto agregado.',
                      ),
                      value: _evaluateIndividually,
                      onChanged: (v) =>
                          setState(() => _evaluateIndividually = v),
                    ),
                  ],
                  if (_mode == _FsAssignmentMode.independent ||
                      _evaluateIndividually) ...[
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _warnCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'WARNING individual (%)',
                              hintText:
                                  'Heredar (${widget.defaultWarningPercent.toStringAsFixed(0)}%)',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) return null;
                              final n = double.tryParse(v.trim());
                              if (n == null || n < 1 || n > 100) {
                                return '1..100';
                              }
                              return null;
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextFormField(
                            controller: _critCtrl,
                            keyboardType: TextInputType.number,
                            decoration: InputDecoration(
                              labelText: 'CRITICAL individual (%)',
                              hintText:
                                  'Heredar (${widget.defaultCriticalPercent.toStringAsFixed(0)}%)',
                              border: const OutlineInputBorder(),
                              isDense: true,
                            ),
                            validator: (v) {
                              if (v == null || v.trim().isEmpty) return null;
                              final n = double.tryParse(v.trim());
                              if (n == null || n < 1 || n > 100) {
                                return '1..100';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                  const Divider(height: 20),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _inodeWarnCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Inodos WARNING (%)',
                            hintText:
                                'Heredar (${widget.defaultInodeWarningPercent.toStringAsFixed(0)}%)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _inodeCritCtrl,
                          keyboardType: TextInputType.number,
                          decoration: InputDecoration(
                            labelText: 'Inodos CRITICAL (%)',
                            hintText:
                                'Heredar (${widget.defaultInodeCriticalPercent.toStringAsFixed(0)}%)',
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Exigir montado (CRITICAL si falta)'),
                    subtitle: const Text(
                      'Alerta si este punto de montaje se desmonta o desaparece (ideal para discos externos / NFS / pools).',
                    ),
                    value: _expectedMounted,
                    onChanged: (v) => setState(() => _expectedMounted = v),
                  ),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Alertar si pasa a solo lectura (ro)'),
                    subtitle: const Text(
                      'Detecta en /proc/mounts si el kernel remonta el FS en solo lectura por errores de I/O.',
                    ),
                    value: _alertOnReadOnly,
                    onChanged: (v) => setState(() => _alertOnReadOnly = v),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Aplicar'),
        ),
      ],
    );
  }
}

/// Diálogo para crear o editar una ventana de mantenimiento recurrente.
class MaintenanceWindowEditorDialog extends StatefulWidget {
  const MaintenanceWindowEditorDialog({super.key, this.existing});

  final MaintenanceWindow? existing;

  @override
  State<MaintenanceWindowEditorDialog> createState() =>
      _MaintenanceWindowEditorDialogState();
}

class _MaintenanceWindowEditorDialogState
    extends State<MaintenanceWindowEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _endCtrl;
  late Set<int> _weekdays;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    String fmt(int h, int m) =>
        '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _startCtrl = TextEditingController(
      text: fmt(e?.startHour ?? 2, e?.startMinute ?? 0),
    );
    _endCtrl = TextEditingController(
      text: fmt(e?.endHour ?? 4, e?.endMinute ?? 0),
    );
    _weekdays = Set<int>.from(e?.weekdays ?? const <int>[]);
    _enabled = e?.enabled ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _startCtrl.dispose();
    _endCtrl.dispose();
    super.dispose();
  }

  (int, int)? _parseTime(String raw) {
    final m = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(raw.trim());
    if (m == null) return null;
    final h = int.tryParse(m.group(1)!);
    final min = int.tryParse(m.group(2)!);
    if (h == null || min == null || h < 0 || h > 23 || min < 0 || min > 59) {
      return null;
    }
    return (h, min);
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final start = _parseTime(_startCtrl.text)!;
    final end = _parseTime(_endCtrl.text)!;
    final days = _weekdays.toList()..sort();
    Navigator.of(context).pop(
      MaintenanceWindow(
        id: widget.existing?.id ?? generateId('mw'),
        name: _nameCtrl.text.trim().isEmpty
            ? 'Mantenimiento'
            : _nameCtrl.text.trim(),
        weekdays: days,
        startHour: start.$1,
        startMinute: start.$2,
        endHour: end.$1,
        endMinute: end.$2,
        enabled: _enabled,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const dayLabels = [
      (1, 'Lun'),
      (2, 'Mar'),
      (3, 'Mié'),
      (4, 'Jue'),
      (5, 'Vie'),
      (6, 'Sáb'),
      (7, 'Dom'),
    ];

    return AlertDialog(
      title: Text(
        widget.existing != null
            ? 'Editar ventana de mantenimiento'
            : 'Nueva ventana de mantenimiento',
      ),
      content: SizedBox(
        width: 460,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextFormField(
                controller: _nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Nombre *',
                  hintText: 'Ej. Backups nocturnos rsync',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Requerido' : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _startCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Inicio (HH:MM) *',
                        hintText: '23:00',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) =>
                          _parseTime(v ?? '') == null ? 'Formato HH:MM' : null,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextFormField(
                      controller: _endCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Fin (HH:MM) *',
                        hintText: '04:00',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      validator: (v) =>
                          _parseTime(v ?? '') == null ? 'Formato HH:MM' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                'Días de la semana (sin selección = todos los días)',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: dayLabels.map((d) {
                  final sel = _weekdays.contains(d.$1);
                  return FilterChip(
                    label: Text(d.$2, style: const TextStyle(fontSize: 12)),
                    selected: sel,
                    onSelected: (v) {
                      setState(() {
                        if (v) {
                          _weekdays.add(d.$1);
                        } else {
                          _weekdays.remove(d.$1);
                        }
                      });
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 6),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Ventana habilitada'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Diálogo para crear o editar un healthcheck activo HTTP/HTTPS o TCP.
class HealthCheckRuleEditorDialog extends StatefulWidget {
  const HealthCheckRuleEditorDialog({super.key, this.existing});

  final HealthCheckRule? existing;

  @override
  State<HealthCheckRuleEditorDialog> createState() =>
      _HealthCheckRuleEditorDialogState();
}

class _HealthCheckRuleEditorDialogState
    extends State<HealthCheckRuleEditorDialog> {
  final _formKey = GlobalKey<FormState>();
  late HealthCheckType _type;
  late final TextEditingController _nameCtrl;
  late final TextEditingController _targetCtrl;
  late final TextEditingController _codesCtrl;
  late final TextEditingController _timeoutCtrl;
  late final TextEditingController _tlsWarnCtrl;
  late final TextEditingController _tlsCritCtrl;
  late bool _followRedirects;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _type = e?.type ?? HealthCheckType.http;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _targetCtrl = TextEditingController(text: e?.target ?? '');
    _codesCtrl = TextEditingController(
      text: (e?.expectedStatusCodes ?? const [200]).join(', '),
    );
    _timeoutCtrl = TextEditingController(text: '${e?.timeoutSeconds ?? 8}');
    _tlsWarnCtrl = TextEditingController(text: '${e?.tlsWarningDays ?? 20}');
    _tlsCritCtrl = TextEditingController(text: '${e?.tlsCriticalDays ?? 7}');
    _followRedirects = e?.followRedirects ?? true;
    _enabled = e?.enabled ?? true;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _targetCtrl.dispose();
    _codesCtrl.dispose();
    _timeoutCtrl.dispose();
    _tlsWarnCtrl.dispose();
    _tlsCritCtrl.dispose();
    super.dispose();
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final target = _targetCtrl.text.trim();
    final name =
        _nameCtrl.text.trim().isEmpty ? target : _nameCtrl.text.trim();
    final codes = _codesCtrl.text
        .split(RegExp(r'[\s,;]+'))
        .map((e) => int.tryParse(e.trim()))
        .whereType<int>()
        .where((c) => c >= 100 && c <= 599)
        .toList();
    final timeout =
        (int.tryParse(_timeoutCtrl.text.trim()) ?? 8).clamp(1, 60);
    final tlsWarn =
        (int.tryParse(_tlsWarnCtrl.text.trim()) ?? 20).clamp(0, 365);
    final tlsCrit =
        (int.tryParse(_tlsCritCtrl.text.trim()) ?? 7).clamp(0, tlsWarn);

    final existingId =
        (widget.existing != null && !widget.existing!.autoDetected)
            ? widget.existing!.id
            : generateId('hc');
    Navigator.of(context).pop(
      HealthCheckRule(
        id: existingId,
        name: name,
        type: _type,
        target: target,
        expectedStatusCodes: codes.isEmpty ? const [200] : codes,
        followRedirects: _followRedirects,
        timeoutSeconds: timeout,
        tlsWarningDays: tlsWarn,
        tlsCriticalDays: tlsCrit,
        enabled: _enabled,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.existing != null
            ? 'Editar healthcheck'
            : 'Nuevo healthcheck HTTP/HTTPS o TCP',
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextFormField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nombre',
                          hintText: 'Ej. Web Principal, SMTP 587, PostgreSQL',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<HealthCheckType>(
                        initialValue: _type,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Tipo',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: HealthCheckType.values
                            .map(
                              (t) => DropdownMenuItem(
                                value: t,
                                child: Text(t.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setState(() => _type = v);
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _targetCtrl,
                  decoration: InputDecoration(
                    labelText: _type == HealthCheckType.http
                        ? 'URL HTTP/HTTPS *'
                        : 'Puerto o host:puerto TCP *',
                    hintText: _type == HealthCheckType.http
                        ? 'https://miweb.es/health o https://{{host}}'
                        : '587, 993, 5432 o {{host}}:3306',
                    border: const OutlineInputBorder(),
                    isDense: true,
                  ),
                  validator: (v) =>
                      (v == null || v.trim().isEmpty) ? 'Requerido' : null,
                ),
                const SizedBox(height: 12),
                if (_type == HealthCheckType.http) ...[
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _codesCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Códigos HTTP esperados',
                            hintText: '200 (o 200, 301, 302)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _timeoutCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'Timeout (s)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _tlsWarnCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'TLS WARNING (≤ días)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: TextFormField(
                          controller: _tlsCritCtrl,
                          keyboardType: TextInputType.number,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                          ],
                          decoration: const InputDecoration(
                            labelText: 'TLS CRITICAL (≤ días)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Seguir redirecciones (301/302) y comprobar página final',
                    ),
                    subtitle: const Text(
                      'Verifica que la web final responda 200 OK (detecta fallos 502/503 tras una redirección HTTP → HTTPS).',
                    ),
                    value: _followRedirects,
                    onChanged: (v) => setState(() => _followRedirects = v),
                  ),
                ] else ...[
                  TextFormField(
                    controller: _timeoutCtrl,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: const InputDecoration(
                      labelText: 'Timeout de conexión TCP (s)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                ],
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Healthcheck habilitado'),
                  value: _enabled,
                  onChanged: (v) => setState(() => _enabled = v),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.check, size: 17),
          label: const Text('Guardar'),
        ),
      ],
    );
  }
}

/// Editor reutilizable de un [MonitoringConfig] (umbrales CPU, SWAP, Disco, Inodos,
/// Procesos, FS, Anti-flapping, Ventanas de mantenimiento y Healthchecks).
/// Se utiliza tanto en el Gestor de Plantillas como en la configuración específica por servidor.
class MonitoringConfigEditor extends StatefulWidget {
  const MonitoringConfigEditor({
    super.key,
    required this.value,
    required this.onChanged,
    required this.inheritedCpuWarning,
    required this.inheritedCpuCritical,
    required this.inheritedCpuMode,
    required this.inheritedCpuWindowMinutes,
    required this.inheritedSwapWarning,
    required this.inheritedSwapCritical,
    required this.inheritedSwapMinAbsoluteMb,
    required this.inheritedDiskWarning,
    required this.inheritedDiskCritical,
    this.inheritedInodeWarning = 85,
    this.inheritedInodeCritical = 95,
    this.inheritedAntiFlappingCycles = 1,
    this.inheritedAutoDetectWebsites = true,
    this.inheritedLabel = 'Global',
    this.inheritedProcesses = const [],
    this.inheritedFilesystemGroups = const [],
    this.inheritedFilesystemRules = const [],
    this.inheritedMaintenanceWindows = const [],
    this.inheritedHealthChecks = const [],
    this.detectedMountPoints = const [],
  });

  final MonitoringConfig value;
  final ValueChanged<MonitoringConfig> onChanged;
  final double inheritedCpuWarning;
  final double inheritedCpuCritical;
  final CpuEvaluationMode inheritedCpuMode;
  final int inheritedCpuWindowMinutes;
  final double inheritedSwapWarning;
  final double inheritedSwapCritical;
  final int inheritedSwapMinAbsoluteMb;
  final double inheritedDiskWarning;
  final double inheritedDiskCritical;
  final double inheritedInodeWarning;
  final double inheritedInodeCritical;
  final int inheritedAntiFlappingCycles;
  final bool inheritedAutoDetectWebsites;
  final String inheritedLabel;
  final List<ProcessMonitorRule> inheritedProcesses;
  final List<FilesystemGroup> inheritedFilesystemGroups;
  final List<FilesystemRule> inheritedFilesystemRules;
  final List<MaintenanceWindow> inheritedMaintenanceWindows;
  final List<HealthCheckRule> inheritedHealthChecks;
  final List<String> detectedMountPoints;

  @override
  State<MonitoringConfigEditor> createState() => _MonitoringConfigEditorState();
}

class _MonitoringConfigEditorState extends State<MonitoringConfigEditor> {
  late TextEditingController _cpuWarnCtrl;
  late TextEditingController _cpuCritCtrl;
  late TextEditingController _cpuWinCtrl;
  late TextEditingController _swapWarnCtrl;
  late TextEditingController _swapCritCtrl;
  late TextEditingController _swapMinMbCtrl;
  late TextEditingController _diskWarnCtrl;
  late TextEditingController _diskCritCtrl;
  late TextEditingController _inodeWarnCtrl;
  late TextEditingController _inodeCritCtrl;
  late TextEditingController _flappingCtrl;

  @override
  void initState() {
    super.initState();
    _initControllers(widget.value);
  }

  void _initControllers(MonitoringConfig cfg) {
    _cpuWarnCtrl = TextEditingController(
      text: cfg.cpu?.warningPercent?.toStringAsFixed(0) ?? '',
    );
    _cpuCritCtrl = TextEditingController(
      text: cfg.cpu?.criticalPercent?.toStringAsFixed(0) ?? '',
    );
    _cpuWinCtrl = TextEditingController(
      text: cfg.cpu?.windowMinutes != null ? '${cfg.cpu!.windowMinutes}' : '',
    );
    _swapWarnCtrl = TextEditingController(
      text: cfg.swap?.warningPercent?.toStringAsFixed(0) ?? '',
    );
    _swapCritCtrl = TextEditingController(
      text: cfg.swap?.criticalPercent?.toStringAsFixed(0) ?? '',
    );
    _swapMinMbCtrl = TextEditingController(
      text: cfg.swap?.minAbsoluteMb != null ? '${cfg.swap!.minAbsoluteMb}' : '',
    );
    _diskWarnCtrl = TextEditingController(
      text: cfg.diskDefaultWarningPercent?.toStringAsFixed(0) ?? '',
    );
    _diskCritCtrl = TextEditingController(
      text: cfg.diskDefaultCriticalPercent?.toStringAsFixed(0) ?? '',
    );
    _inodeWarnCtrl = TextEditingController(
      text: cfg.inodeDefaultWarningPercent?.toStringAsFixed(0) ?? '',
    );
    _inodeCritCtrl = TextEditingController(
      text: cfg.inodeDefaultCriticalPercent?.toStringAsFixed(0) ?? '',
    );
    _flappingCtrl = TextEditingController(
      text: cfg.antiFlappingCycles != null ? '${cfg.antiFlappingCycles}' : '',
    );
  }

  @override
  void didUpdateWidget(covariant MonitoringConfigEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Solo resincronizar si cambió externamente (p. ej. cambio de plantilla seleccionada)
    if (oldWidget.value != widget.value) {
      void sync(TextEditingController c, String next) {
        if (c.text != next) {
          c.text = next;
        }
      }

      sync(_cpuWarnCtrl, widget.value.cpu?.warningPercent?.toStringAsFixed(0) ?? '');
      sync(_cpuCritCtrl, widget.value.cpu?.criticalPercent?.toStringAsFixed(0) ?? '');
      sync(
        _cpuWinCtrl,
        widget.value.cpu?.windowMinutes != null
            ? '${widget.value.cpu!.windowMinutes}'
            : '',
      );
      sync(_swapWarnCtrl, widget.value.swap?.warningPercent?.toStringAsFixed(0) ?? '');
      sync(_swapCritCtrl, widget.value.swap?.criticalPercent?.toStringAsFixed(0) ?? '');
      sync(
        _swapMinMbCtrl,
        widget.value.swap?.minAbsoluteMb != null
            ? '${widget.value.swap!.minAbsoluteMb}'
            : '',
      );
      sync(
        _diskWarnCtrl,
        widget.value.diskDefaultWarningPercent?.toStringAsFixed(0) ?? '',
      );
      sync(
        _diskCritCtrl,
        widget.value.diskDefaultCriticalPercent?.toStringAsFixed(0) ?? '',
      );
      sync(
        _inodeWarnCtrl,
        widget.value.inodeDefaultWarningPercent?.toStringAsFixed(0) ?? '',
      );
      sync(
        _inodeCritCtrl,
        widget.value.inodeDefaultCriticalPercent?.toStringAsFixed(0) ?? '',
      );
      sync(
        _flappingCtrl,
        widget.value.antiFlappingCycles != null
            ? '${widget.value.antiFlappingCycles}'
            : '',
      );
    }
  }

  @override
  void dispose() {
    _cpuWarnCtrl.dispose();
    _cpuCritCtrl.dispose();
    _cpuWinCtrl.dispose();
    _swapWarnCtrl.dispose();
    _swapCritCtrl.dispose();
    _swapMinMbCtrl.dispose();
    _diskWarnCtrl.dispose();
    _diskCritCtrl.dispose();
    _inodeWarnCtrl.dispose();
    _inodeCritCtrl.dispose();
    _flappingCtrl.dispose();
    super.dispose();
  }

  void _emitCpu({
    double? warn,
    bool clearWarn = false,
    double? crit,
    bool clearCrit = false,
    CpuEvaluationMode? mode,
    bool clearMode = false,
    int? windowMinutes,
    bool clearWindow = false,
  }) {
    final prev = widget.value.cpu ?? const CpuThresholdConfig();
    final next = prev.copyWith(
      warningPercent: warn,
      clearWarningPercent: clearWarn,
      criticalPercent: crit,
      clearCriticalPercent: clearCrit,
      evaluationMode: mode,
      clearEvaluationMode: clearMode,
      windowMinutes: windowMinutes,
      clearWindowMinutes: clearWindow,
    );
    widget.onChanged(
      widget.value.copyWith(
        cpu: next.isEmpty ? null : next,
        clearCpu: next.isEmpty,
      ),
    );
  }

  void _emitSwap({
    double? warn,
    bool clearWarn = false,
    double? crit,
    bool clearCrit = false,
    int? minMb,
    bool clearMinMb = false,
  }) {
    final prev = widget.value.swap ?? const SwapThresholdConfig();
    final next = prev.copyWith(
      warningPercent: warn,
      clearWarningPercent: clearWarn,
      criticalPercent: crit,
      clearCriticalPercent: clearCrit,
      minAbsoluteMb: minMb,
      clearMinAbsoluteMb: clearMinMb,
    );
    widget.onChanged(
      widget.value.copyWith(
        swap: next.isEmpty ? null : next,
        clearSwap: next.isEmpty,
      ),
    );
  }

  List<FilesystemGroup> get _allAvailableGroups {
    final map = <String, FilesystemGroup>{
      for (final g in widget.inheritedFilesystemGroups) g.id: g,
      for (final g in widget.value.filesystemGroups) g.id: g,
    };
    return map.values.toList();
  }

  Future<void> _addOrEditProcess([ProcessMonitorRule? existing]) async {
    final result = await showDialog<ProcessMonitorRule>(
      context: context,
      builder: (_) => ProcessRuleEditorDialog(existing: existing),
    );
    if (result == null) return;
    final list = [...widget.value.processes];
    final idx = list.indexWhere((p) => p.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }
    widget.onChanged(widget.value.copyWith(processes: list));
  }

  Future<void> _addOrEditFsGroup([FilesystemGroup? existing]) async {
    final result = await showDialog<FilesystemGroup>(
      context: context,
      builder: (_) => FilesystemGroupEditorDialog(existing: existing),
    );
    if (result == null) return;
    final list = [...widget.value.filesystemGroups];
    final idx = list.indexWhere((g) => g.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }
    widget.onChanged(widget.value.copyWith(filesystemGroups: list));
  }

  Future<void> _addOrEditFsRule([FilesystemRule? existing]) async {
    final res = await showDialog<FilesystemRuleEditorResult>(
      context: context,
      builder: (_) => FilesystemRuleEditorDialog(
        existing: existing,
        availableGroups: _allAvailableGroups,
        detectedMountPoints: widget.detectedMountPoints,
        defaultWarningPercent:
            widget.value.diskDefaultWarningPercent ?? widget.inheritedDiskWarning,
        defaultCriticalPercent: widget.value.diskDefaultCriticalPercent ??
            widget.inheritedDiskCritical,
        defaultInodeWarningPercent: widget.value.inodeDefaultWarningPercent ??
            widget.inheritedInodeWarning,
        defaultInodeCriticalPercent: widget.value.inodeDefaultCriticalPercent ??
            widget.inheritedInodeCritical,
      ),
    );
    if (res == null) return;
    final groups = [...widget.value.filesystemGroups];
    if (res.newGroup != null) {
      groups.add(res.newGroup!);
    }
    final rules = widget.value.filesystemRules
        .where((r) => r.normalizedMount != res.rule.normalizedMount)
        .toList()
      ..add(res.rule);
    widget.onChanged(
      widget.value.copyWith(
        filesystemGroups: groups,
        filesystemRules: rules,
      ),
    );
  }

  Future<void> _addOrEditMaintenanceWindow([MaintenanceWindow? existing]) async {
    final result = await showDialog<MaintenanceWindow>(
      context: context,
      builder: (_) => MaintenanceWindowEditorDialog(existing: existing),
    );
    if (result == null) return;
    final list = [...widget.value.maintenanceWindows];
    final idx = list.indexWhere((w) => w.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }
    widget.onChanged(widget.value.copyWith(maintenanceWindows: list));
  }

  Future<void> _addOrEditHealthCheck([HealthCheckRule? existing]) async {
    final result = await showDialog<HealthCheckRule>(
      context: context,
      builder: (_) => HealthCheckRuleEditorDialog(existing: existing),
    );
    if (result == null) return;
    final list = [...widget.value.healthChecks];
    final idx = list.indexWhere((h) => h.id == result.id);
    if (idx >= 0) {
      list[idx] = result;
    } else {
      list.add(result);
    }
    widget.onChanged(widget.value.copyWith(healthChecks: list));
  }

  @override
  Widget build(BuildContext context) {
    final cfg = widget.value;
    final inherited = widget.inheritedLabel;
    final allGroupsMap = {for (final g in _allAvailableGroups) g.id: g};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. CPU
        _SectionHeader(
          icon: Icons.memory,
          title: 'Umbrales de CPU y ventana temporal',
          subtitle: 'Deja un campo vacío para heredar el valor de "$inherited".',
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _cpuWarnCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'CPU WARNING (%)',
                  hintText:
                      '$inherited: ${widget.inheritedCpuWarning.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitCpu(clearWarn: true);
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) _emitCpu(warn: v.clamp(1.0, 100.0));
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _cpuCritCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'CPU CRITICAL (%)',
                  hintText:
                      '$inherited: ${widget.inheritedCpuCritical.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitCpu(clearCrit: true);
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) _emitCpu(crit: v.clamp(1.0, 100.0));
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: DropdownButtonFormField<String>(
                initialValue: cfg.cpu?.evaluationMode?.wireValue ?? 'inherit',
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Evaluación de CPU',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem(
                    value: 'inherit',
                    child: Text(
                      'Heredar ($inherited: ${widget.inheritedCpuMode == CpuEvaluationMode.windowAverage ? 'Media temporal' : 'Tiempo real'})',
                    ),
                  ),
                  const DropdownMenuItem(
                    value: 'window_average',
                    child: Text('Media temporal (ventana deslizante / load5)'),
                  ),
                  const DropdownMenuItem(
                    value: 'realtime',
                    child: Text('Tiempo real (última muestra)'),
                  ),
                ],
                onChanged: (v) {
                  if (v == null || v == 'inherit') {
                    _emitCpu(clearMode: true);
                  } else {
                    _emitCpu(mode: CpuEvaluationMode.fromWire(v));
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _cpuWinCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Ventana (min)',
                  hintText: '$inherited: ${widget.inheritedCpuWindowMinutes}m',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitCpu(clearWindow: true);
                  } else {
                    final v = int.tryParse(raw.trim());
                    if (v != null) _emitCpu(windowMinutes: v.clamp(1, 60));
                  }
                },
              ),
            ),
          ],
        ),

        const Divider(height: 24),

        // 2. SWAP
        const _SectionHeader(
          icon: Icons.swap_horiz,
          title: 'Umbrales de SWAP (% y mínimo absoluto)',
          subtitle:
              'Si defines un mínimo absoluto en MB (p. ej. 2048 MB), solo alertará cuando se superen ambos.',
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _swapWarnCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'SWAP WARNING (%)',
                  hintText:
                      '$inherited: ${widget.inheritedSwapWarning.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitSwap(clearWarn: true);
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) _emitSwap(warn: v.clamp(1.0, 100.0));
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _swapCritCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'SWAP CRITICAL (%)',
                  hintText:
                      '$inherited: ${widget.inheritedSwapCritical.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitSwap(clearCrit: true);
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) _emitSwap(crit: v.clamp(1.0, 100.0));
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _swapMinMbCtrl,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  labelText: 'Mín. absoluto (MB)',
                  hintText: '$inherited: ${widget.inheritedSwapMinAbsoluteMb} MB',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    _emitSwap(clearMinMb: true);
                  } else {
                    final v = int.tryParse(raw.trim());
                    if (v != null) _emitSwap(minMb: v.clamp(0, 1048576));
                  }
                },
              ),
            ),
          ],
        ),

        const Divider(height: 24),

        // 3. PROCESOS PERSONALIZADOS
        Row(
          children: [
            const Expanded(
              child: _SectionHeader(
                icon: Icons.account_tree_outlined,
                title: 'Procesos personalizados (min / max instancias)',
                subtitle:
                    'OK: min ≤ actual ≤ max · WARNING: < min · CRITICAL: > max (o 0 si se marca).',
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () => _addOrEditProcess(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Proceso'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (widget.inheritedProcesses.isNotEmpty) ...[
          for (final p in widget.inheritedProcesses)
            _RuleTile(
              leadingIcon: Icons.layers_outlined,
              leadingColor: NocPalette.cyan,
              title: '${p.name}  [${p.expectedRangeLabel}]',
              subtitle:
                  'Heredado de $inherited · ${p.matchModeLabel}: ${p.pattern}',
              trailing: TextButton(
                onPressed: () => _addOrEditProcess(p),
                child: const Text('Sobrescribir', style: TextStyle(fontSize: 11.5)),
              ),
            ),
        ],
        if (cfg.processes.isEmpty && widget.inheritedProcesses.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'Sin procesos personalizados configurados.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          for (final p in cfg.processes)
            _RuleTile(
              leadingIcon: Icons.memory_outlined,
              leadingColor: p.enabled ? NocPalette.green : Colors.grey,
              title: '${p.name}  [${p.expectedRangeLabel}]${p.enabled ? '' : ' (desactivado)'}',
              subtitle:
                  '${p.matchModeLabel}: ${p.pattern}${p.criticalWhenZero ? ' · 0=CRITICAL' : ''}',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar',
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: () => _addOrEditProcess(p),
                  ),
                  IconButton(
                    tooltip: 'Eliminar',
                    icon: const Icon(Icons.delete_outline, size: 17),
                    onPressed: () {
                      widget.onChanged(
                        cfg.copyWith(
                          processes: cfg.processes
                              .where((x) => x.id != p.id)
                              .toList(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

        const Divider(height: 24),

        // 4. SISTEMAS DE ARCHIVOS Y CONJUNTOS LÓGICOS
        const _SectionHeader(
          icon: Icons.storage_outlined,
          title: 'Sistemas de archivos (FS) y Conjuntos lógicos',
          subtitle:
              'Define umbrales por defecto para discos, agrupa volúmenes (p. ej. Pool de Almacenamiento) o configura reglas por punto de montaje.',
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _diskWarnCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Disco por defecto WARNING (%)',
                  hintText:
                      '$inherited: ${widget.inheritedDiskWarning.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    widget.onChanged(cfg.copyWith(clearDiskDefaultWarning: true));
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) {
                      widget.onChanged(
                        cfg.copyWith(diskDefaultWarningPercent: v.clamp(1.0, 100.0)),
                      );
                    }
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _diskCritCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Disco por defecto CRITICAL (%)',
                  hintText:
                      '$inherited: ${widget.inheritedDiskCritical.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    widget.onChanged(cfg.copyWith(clearDiskDefaultCritical: true));
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) {
                      widget.onChanged(
                        cfg.copyWith(diskDefaultCriticalPercent: v.clamp(1.0, 100.0)),
                      );
                    }
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _inodeWarnCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Inodos por defecto WARNING (%)',
                  hintText:
                      '$inherited: ${widget.inheritedInodeWarning.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    widget.onChanged(
                      cfg.copyWith(clearInodeDefaultWarning: true),
                    );
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) {
                      widget.onChanged(
                        cfg.copyWith(
                          inodeDefaultWarningPercent: v.clamp(1.0, 100.0),
                        ),
                      );
                    }
                  }
                },
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _inodeCritCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Inodos por defecto CRITICAL (%)',
                  hintText:
                      '$inherited: ${widget.inheritedInodeCritical.toStringAsFixed(0)}%',
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                onChanged: (raw) {
                  if (raw.trim().isEmpty) {
                    widget.onChanged(
                      cfg.copyWith(clearInodeDefaultCritical: true),
                    );
                  } else {
                    final v = double.tryParse(raw.trim());
                    if (v != null) {
                      widget.onChanged(
                        cfg.copyWith(
                          inodeDefaultCriticalPercent: v.clamp(1.0, 100.0),
                        ),
                      );
                    }
                  }
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              'Conjuntos lógicos (${cfg.filesystemGroups.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const Spacer(),
            OutlinedButton.icon(
              onPressed: () => _addOrEditFsGroup(),
              icon: const Icon(Icons.create_new_folder_outlined, size: 16),
              label: const Text('Nuevo conjunto'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final g in widget.inheritedFilesystemGroups)
          if (!cfg.filesystemGroups.any((x) => x.id == g.id))
            _RuleTile(
              leadingIcon: Icons.folder_copy_outlined,
              leadingColor: NocPalette.cyan,
              title: g.name,
              subtitle:
                  'Heredado de $inherited · W: ${g.warningPercent.toStringAsFixed(0)}% / C: ${g.criticalPercent.toStringAsFixed(0)}%',
              trailing: TextButton(
                onPressed: () => _addOrEditFsGroup(g),
                child: const Text('Sobrescribir', style: TextStyle(fontSize: 11.5)),
              ),
            ),
        for (final g in cfg.filesystemGroups)
          _RuleTile(
            leadingIcon: Icons.folder_copy_outlined,
            leadingColor: NocPalette.blue,
            title: g.name,
            subtitle:
                'W: ${g.warningPercent.toStringAsFixed(0)}% / C: ${g.criticalPercent.toStringAsFixed(0)}%',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Editar conjunto',
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  onPressed: () => _addOrEditFsGroup(g),
                ),
                IconButton(
                  tooltip: 'Eliminar conjunto',
                  icon: const Icon(Icons.delete_outline, size: 17),
                  onPressed: () {
                    final nextGroups = cfg.filesystemGroups
                        .where((x) => x.id != g.id)
                        .toList();
                    final nextRules = cfg.filesystemRules
                        .map(
                          (r) => r.groupId == g.id
                              ? r.copyWith(clearGroupId: true)
                              : r,
                        )
                        .toList();
                    widget.onChanged(
                      cfg.copyWith(
                        filesystemGroups: nextGroups,
                        filesystemRules: nextRules,
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              'Reglas por punto de montaje (${cfg.filesystemRules.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const Spacer(),
            FilledButton.tonalIcon(
              onPressed: () => _addOrEditFsRule(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Regla FS'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final r in widget.inheritedFilesystemRules)
          if (!cfg.filesystemRules
              .any((x) => x.normalizedMount == r.normalizedMount))
            _RuleTile(
              leadingIcon: Icons.disc_full_outlined,
              leadingColor: NocPalette.cyan,
              title: r.normalizedMount,
              subtitle:
                  'Heredado de $inherited · ${_describeFsRule(r, allGroupsMap)}',
              trailing: TextButton(
                onPressed: () => _addOrEditFsRule(r),
                child: const Text('Sobrescribir', style: TextStyle(fontSize: 11.5)),
              ),
            ),
        if (cfg.filesystemRules.isEmpty &&
            widget.inheritedFilesystemRules.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              'Todos los puntos de montaje usan los umbrales por defecto.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          for (final r in cfg.filesystemRules)
            _RuleTile(
              leadingIcon: r.excluded
                  ? Icons.visibility_off_outlined
                  : (r.groupId != null
                      ? Icons.folder_special_outlined
                      : Icons.storage),
              leadingColor: r.excluded
                  ? Colors.grey
                  : (r.groupId != null ? NocPalette.cyan : NocPalette.green),
              title: r.normalizedMount,
              subtitle: _describeFsRule(r, allGroupsMap),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar regla FS',
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: () => _addOrEditFsRule(r),
                  ),
                  IconButton(
                    tooltip: 'Eliminar regla FS',
                    icon: const Icon(Icons.delete_outline, size: 17),
                    onPressed: () {
                      widget.onChanged(
                        cfg.copyWith(
                          filesystemRules: cfg.filesystemRules
                              .where(
                                (x) => x.normalizedMount != r.normalizedMount,
                              )
                              .toList(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

        const Divider(height: 24),

        // 5. ANTI-FLAPPING Y VENTANAS DE MANTENIMIENTO
        const _SectionHeader(
          icon: Icons.event_busy_outlined,
          title: 'Anti-flapping y Ventanas de mantenimiento',
          subtitle:
              'Exige N ciclos consecutivos antes de disparar alertas y programa franjas recurrentes de mantenimiento silenciado.',
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _flappingCtrl,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Anti-flapping: ciclos consecutivos requeridos',
            hintText:
                '$inherited: ${widget.inheritedAntiFlappingCycles} ciclo(s) (1 = inmediato, 2–3 recomendado contra picos)',
            border: const OutlineInputBorder(),
            isDense: true,
          ),
          onChanged: (raw) {
            if (raw.trim().isEmpty) {
              widget.onChanged(cfg.copyWith(clearAntiFlappingCycles: true));
            } else {
              final v = int.tryParse(raw.trim());
              if (v != null) {
                widget.onChanged(
                  cfg.copyWith(antiFlappingCycles: v.clamp(1, 20)),
                );
              }
            }
          },
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Text(
              'Ventanas de mantenimiento (${cfg.maintenanceWindows.length})',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            const Spacer(),
            FilledButton.tonalIcon(
              onPressed: () => _addOrEditMaintenanceWindow(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Ventana'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        for (final w in widget.inheritedMaintenanceWindows)
          if (!cfg.maintenanceWindows.any((x) => x.id == w.id))
            _RuleTile(
              leadingIcon: Icons.schedule_outlined,
              leadingColor: NocPalette.cyan,
              title: w.name,
              subtitle: 'Heredado de $inherited · ${w.scheduleLabel}',
              trailing: TextButton(
                onPressed: () => _addOrEditMaintenanceWindow(w),
                child:
                    const Text('Sobrescribir', style: TextStyle(fontSize: 11.5)),
              ),
            ),
        if (cfg.maintenanceWindows.isEmpty &&
            widget.inheritedMaintenanceWindows.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              'Sin ventanas de mantenimiento programadas.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          for (final w in cfg.maintenanceWindows)
            _RuleTile(
              leadingIcon: Icons.schedule,
              leadingColor: w.enabled ? NocPalette.cyan : Colors.grey,
              title: '${w.name}${w.enabled ? '' : ' (desactivada)'}',
              subtitle: w.scheduleLabel,
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar ventana',
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: () => _addOrEditMaintenanceWindow(w),
                  ),
                  IconButton(
                    tooltip: 'Eliminar ventana',
                    icon: const Icon(Icons.delete_outline, size: 17),
                    onPressed: () {
                      widget.onChanged(
                        cfg.copyWith(
                          maintenanceWindows: cfg.maintenanceWindows
                              .where((x) => x.id != w.id)
                              .toList(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),

        const Divider(height: 24),

        // 6. WEBS DEL VPS Y HEALTHCHECKS HTTP/HTTPS Y TCP
        Row(
          children: [
            const Expanded(
              child: _SectionHeader(
                icon: Icons.language_outlined,
                title: 'Webs del VPS y Healthchecks (HTTP/HTTPS y TCP)',
                subtitle:
                    'Autodetecta webs en Nginx/Apache/Caddy/Let\'s Encrypt o añade URLs manuales y puertos TCP para verificar disponibilidad real.',
              ),
            ),
            FilledButton.tonalIcon(
              onPressed: () => _addOrEditHealthCheck(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('URL / Check'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          initialValue: cfg.autoDetectWebsites == null
              ? 'inherit'
              : (cfg.autoDetectWebsites! ? 'on' : 'off'),
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Autodetección de webs (Nginx / Apache / Let\'s Encrypt)',
            border: OutlineInputBorder(),
            isDense: true,
          ),
          items: [
            DropdownMenuItem(
              value: 'inherit',
              child: Text(
                'Heredar ($inherited: ${widget.inheritedAutoDetectWebsites ? 'Activada' : 'Solo manuales'})',
              ),
            ),
            const DropdownMenuItem(
              value: 'on',
              child: Text('Activada — descubrir webs automáticamente y comprobar 200 OK'),
            ),
            const DropdownMenuItem(
              value: 'off',
              child: Text('Desactivada — comprobar solo las URLs manuales'),
            ),
          ],
          onChanged: (v) {
            if (v == null || v == 'inherit') {
              widget.onChanged(cfg.copyWith(clearAutoDetectWebsites: true));
            } else {
              widget.onChanged(cfg.copyWith(autoDetectWebsites: v == 'on'));
            }
          },
        ),
        const SizedBox(height: 8),
        for (final h in widget.inheritedHealthChecks)
          if (!cfg.healthChecks.any((x) => x.id == h.id))
            _RuleTile(
              leadingIcon: h.type == HealthCheckType.http
                  ? Icons.http
                  : Icons.lan_outlined,
              leadingColor: NocPalette.cyan,
              title: '${h.name} (${h.type.label})',
              subtitle: 'Heredado de $inherited · ${h.target}',
              trailing: TextButton(
                onPressed: () => _addOrEditHealthCheck(h),
                child:
                    const Text('Sobrescribir', style: TextStyle(fontSize: 11.5)),
              ),
            ),
        if (cfg.healthChecks.isEmpty && widget.inheritedHealthChecks.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              'Sin healthchecks configurados.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          )
        else
          for (final h in cfg.healthChecks)
            _RuleTile(
              leadingIcon: h.type == HealthCheckType.http
                  ? Icons.http
                  : Icons.lan_outlined,
              leadingColor: h.enabled ? NocPalette.green : Colors.grey,
              title: '${h.name} (${h.type.label})${h.enabled ? '' : ' (desactivado)'}',
              subtitle: h.type == HealthCheckType.http
                  ? '${h.target} · HTTP ${h.expectedStatusCodes.join('/')} · TLS W:${h.tlsWarningDays}d C:${h.tlsCriticalDays}d'
                  : 'TCP ${h.target} · timeout ${h.timeoutSeconds}s',
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    tooltip: 'Editar healthcheck',
                    icon: const Icon(Icons.edit_outlined, size: 17),
                    onPressed: () => _addOrEditHealthCheck(h),
                  ),
                  IconButton(
                    tooltip: 'Eliminar healthcheck',
                    icon: const Icon(Icons.delete_outline, size: 17),
                    onPressed: () {
                      widget.onChanged(
                        cfg.copyWith(
                          healthChecks: cfg.healthChecks
                              .where((x) => x.id != h.id)
                              .toList(),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
      ],
    );
  }

  String _describeFsRule(
    FilesystemRule r,
    Map<String, FilesystemGroup> groupsMap,
  ) {
    if (r.excluded) return 'Excluido de alertas';
    final parts = <String>[];
    if (r.groupId != null) {
      final g = groupsMap[r.groupId!];
      parts.add('Conjunto: ${g?.name ?? r.groupId}');
      if (r.evaluateIndividually) {
        parts.add('+ alerta individual');
      } else {
        parts.add('solo alerta del conjunto');
      }
    } else {
      parts.add('Independiente');
    }
    if (r.warningPercent != null || r.criticalPercent != null) {
      parts.add(
        'W: ${r.warningPercent?.toStringAsFixed(0) ?? 'def'}% / C: ${r.criticalPercent?.toStringAsFixed(0) ?? 'def'}%',
      );
    }
    if (r.inodeWarningPercent != null || r.inodeCriticalPercent != null) {
      parts.add(
        'Inodos ${r.inodeWarningPercent?.toStringAsFixed(0) ?? 'def'}/${r.inodeCriticalPercent?.toStringAsFixed(0) ?? 'def'}%',
      );
    }
    if (r.expectedMounted) {
      parts.add('Exigir montado');
    }
    return parts.join(' · ');
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 17, color: NocPalette.cyan),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                title,
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          subtitle,
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _RuleTile extends StatelessWidget {
  const _RuleTile({
    required this.leadingIcon,
    required this.leadingColor,
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final IconData leadingIcon;
  final Color leadingColor;
  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.04),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Row(
        children: [
          Icon(leadingIcon, size: 17, color: leadingColor),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 12.5,
                  ),
                ),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontSize: 11.5,
                      ),
                ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}
