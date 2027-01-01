import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'server_auth_models.dart';

/// Almacén persistente de historial/timeline en formato JSONL (`history.jsonl`)
/// con retención configurable en días para `cucusys-server` 24/7.
class HistoryStore {
  HistoryStore({
    required this.dataDirectory,
    this.retention = const Duration(days: 14),
    this.maxEntries = 20000,
  });

  final String dataDirectory;
  final Duration retention;
  final int maxEntries;

  File get historyFile => File(p.join(dataDirectory, 'history.jsonl'));

  final List<TimelineHistoryEntry> _entries = [];

  List<TimelineHistoryEntry> get allEntries => List.unmodifiable(_entries);

  Future<void> load() async {
    _entries.clear();
    if (!await historyFile.exists()) return;
    final cutoff = DateTime.now().subtract(retention);
    try {
      final lines = await historyFile.readAsLines();
      for (final line in lines) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        try {
          final map = jsonDecode(trimmed) as Map<String, dynamic>;
          final entry = TimelineHistoryEntry.fromJson(map);
          if (!entry.timestamp.isBefore(cutoff)) {
            _entries.add(entry);
          }
        } catch (_) {}
      }
      if (_entries.length > maxEntries) {
        _entries.removeRange(0, _entries.length - maxEntries);
      }
    } catch (_) {}
  }

  Future<void> append(TimelineHistoryEntry entry) async {
    _entries.add(entry);
    final dir = Directory(dataDirectory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    await historyFile.writeAsString(
      '${jsonEncode(entry.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );

    if (_entries.length > maxEntries + 200) {
      await compact();
    }
  }

  List<TimelineHistoryEntry> query({Duration? window, int? limit}) {
    Iterable<TimelineHistoryEntry> result = _entries;
    if (window != null) {
      final cutoff = DateTime.now().subtract(window);
      result = result.where((e) => !e.timestamp.isBefore(cutoff));
    }
    final list = result.toList();
    if (limit != null && limit > 0 && list.length > limit) {
      return list.sublist(list.length - limit);
    }
    return list;
  }

  Future<void> compact() async {
    final cutoff = DateTime.now().subtract(retention);
    _entries.removeWhere((e) => e.timestamp.isBefore(cutoff));
    if (_entries.length > maxEntries) {
      _entries.removeRange(0, _entries.length - maxEntries);
    }
    final dir = Directory(dataDirectory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final tmp = File('${historyFile.path}.tmp');
    final buf = StringBuffer();
    for (final e in _entries) {
      buf.writeln(jsonEncode(e.toJson()));
    }
    await tmp.writeAsString(buf.toString());
    await tmp.rename(historyFile.path);
  }
}
