String formatBytes(int bytes) {
  if (bytes < 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB', 'PB'];
  double value = bytes.toDouble();
  int unitIndex = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value /= 1024;
    unitIndex++;
  }
  final decimals = unitIndex == 0 ? 0 : (value < 10 ? 2 : 1);
  return '${value.toStringAsFixed(decimals)} ${units[unitIndex]}';
}

String formatMegabytes(int mb) {
  if (mb >= 1024) {
    return '${(mb / 1024).toStringAsFixed(1)} GB';
  }
  return '$mb MB';
}

String formatHandshakeAge(int epochSeconds) {
  if (epochSeconds <= 0) return 'Sin handshake';
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final diff = now - epochSeconds;
  if (diff < 0) return 'Ahora';
  if (diff < 60) return 'Hace ${diff}s';
  if (diff < 3600) return 'Hace ${diff ~/ 60}m ${diff % 60}s';
  if (diff < 86400) return 'Hace ${diff ~/ 3600}h ${(diff % 3600) ~/ 60}m';
  return 'Hace ${diff ~/ 86400}d';
}

String formatRelativeTime(DateTime time) {
  final diff = DateTime.now().difference(time);
  if (diff.inSeconds < 5) return 'Ahora mismo';
  if (diff.inSeconds < 60) return 'Hace ${diff.inSeconds}s';
  if (diff.inMinutes < 60) return 'Hace ${diff.inMinutes}m';
  return 'Hace ${diff.inHours}h';
}

/// Escapa de forma segura un argumento para shell POSIX usando comillas simples.
String shellQuote(String value) {
  return "'${value.replaceAll("'", "'\\''")}'";
}
