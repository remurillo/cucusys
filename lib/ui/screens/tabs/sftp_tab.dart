import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../../../models/server_profile.dart';
import '../../../models/sftp_entry.dart';
import '../../../state/cucusys_controller.dart';
import '../../../utils/formatters.dart';
import '../../widgets/metric_widgets.dart';

class SftpTab extends StatefulWidget {
  const SftpTab({
    super.key,
    required this.controller,
    required this.server,
  });

  final CucuSysController controller;
  final ServerProfile server;

  @override
  State<SftpTab> createState() => _SftpTabState();
}

class _SftpTabState extends State<SftpTab> {
  late final TextEditingController _pathCtrl;
  List<SftpEntry> _entries = const [];
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pathCtrl = TextEditingController(text: widget.server.defaultRemotePath);
    _loadPath(_pathCtrl.text);
  }

  @override
  void didUpdateWidget(covariant SftpTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.server.id != widget.server.id) {
      _pathCtrl.text = widget.server.defaultRemotePath;
      _loadPath(_pathCtrl.text);
    }
  }

  @override
  void dispose() {
    _pathCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadPath(String path) async {
    final target = path.trim().isEmpty ? '/' : path.trim();
    setState(() {
      _loading = true;
      _error = null;
      _pathCtrl.text = target;
    });
    try {
      final list = await widget.controller.listDirectory(widget.server.id, target);
      if (!mounted) return;
      setState(() {
        _entries = list;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _goUp() {
    final current = _pathCtrl.text.trim();
    if (current == '/' || current.isEmpty) return;
    final parent = p.posix.dirname(current);
    _loadPath(parent.isEmpty ? '/' : parent);
  }

  void _previewFile(SftpEntry entry) {
    showDialog<void>(
      context: context,
      builder: (_) => LogViewerDialog(
        title: entry.fullPath,
        loader: () =>
            widget.controller.readRemoteFile(widget.server.id, entry.fullPath),
      ),
    );
  }

  Future<void> _downloadFile(SftpEntry entry) async {
    final home = Platform.environment['HOME'] ?? '/tmp';
    final downloadsDir = p.join(home, 'Downloads', 'CucuSys', widget.server.host);
    try {
      final file = await widget.controller.downloadRemoteFile(
        widget.server.id,
        entry.fullPath,
        downloadsDir,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Descargado en: ${file.path}')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error al descargar: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              IconButton.outlined(
                tooltip: 'Subir un nivel',
                icon: const Icon(Icons.arrow_upward, size: 18),
                onPressed: _goUp,
              ),
              const SizedBox(width: 6),
              IconButton.outlined(
                tooltip: 'Ir a ruta por defecto',
                icon: const Icon(Icons.home_outlined, size: 18),
                onPressed: () => _loadPath(widget.server.defaultRemotePath),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _pathCtrl,
                  onSubmitted: _loadPath,
                  decoration: const InputDecoration(
                    labelText: 'Ruta remota SFTP',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FilledButton.tonal(
                onPressed: _loading ? null : () => _loadPath(_pathCtrl.text),
                child: const Text('Ir'),
              ),
              if (widget.controller.isLocalMode) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => widget.controller.openSystemSftp(
                    widget.server.id,
                    remotePath: _pathCtrl.text.trim(),
                  ),
                  icon: const Icon(Icons.open_in_new, size: 16),
                  label: const Text('Abrir en gestor Linux'),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _entries.isEmpty
                    ? const Center(child: Text('Directorio vacío.'))
                    : ListView.separated(
                        itemCount: _entries.length,
                        separatorBuilder: (_, _) => const Divider(height: 1),
                        itemBuilder: (context, index) {
                          final entry = _entries[index];
                          return ListTile(
                            dense: true,
                            leading: Icon(
                              entry.isDirectory
                                  ? Icons.folder
                                  : (entry.isSymlink
                                      ? Icons.link
                                      : Icons.description_outlined),
                              color: entry.isDirectory
                                  ? const Color(0xFFF59E0B)
                                  : null,
                            ),
                            title: Text(
                              entry.name,
                              style: const TextStyle(fontFamily: 'monospace'),
                            ),
                            subtitle: Text(
                              '${entry.permissions}  ·  ${entry.isDirectory ? 'Directorio' : formatBytes(entry.sizeBytes)}',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                            onTap: entry.isDirectory
                                ? () => _loadPath(entry.fullPath)
                                : () => _previewFile(entry),
                            trailing: entry.isDirectory
                                ? const Icon(Icons.chevron_right)
                                : Wrap(
                                    spacing: 4,
                                    children: [
                                      IconButton(
                                        tooltip: 'Ver contenido',
                                        icon: const Icon(
                                          Icons.visibility_outlined,
                                          size: 18,
                                        ),
                                        onPressed: () => _previewFile(entry),
                                      ),
                                      if (widget.controller.isLocalMode)
                                        IconButton(
                                          tooltip: 'Descargar',
                                          icon: const Icon(
                                            Icons.download_outlined,
                                            size: 18,
                                          ),
                                          onPressed: () => _downloadFile(entry),
                                        ),
                                    ],
                                  ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
