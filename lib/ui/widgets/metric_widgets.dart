import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

Color thresholdColor(
  double percent, {
  double warning = 75,
  double critical = 90,
}) {
  if (percent >= critical) return const Color(0xFFEF4444);
  if (percent >= warning) return const Color(0xFFF59E0B);
  return const Color(0xFF10B981);
}

class StatusDot extends StatelessWidget {
  const StatusDot({
    super.key,
    required this.isOnline,
    this.isRefreshing = false,
    this.hasCritical = false,
    this.hasWarning = false,
    this.isPaused = false,
    this.size = 10,
  });

  final bool? isOnline;
  final bool isRefreshing;
  final bool hasCritical;
  final bool hasWarning;
  final bool isPaused;
  final double size;

  @override
  Widget build(BuildContext context) {
    if (isPaused) {
      return Tooltip(
        message: 'Monitorización pausada',
        child: Icon(
          Icons.pause_circle_filled,
          size: size + 4,
          color: const Color(0xFF94A3B8),
        ),
      );
    }

    if (isRefreshing) {
      return SizedBox(
        width: size + 2,
        height: size + 2,
        child: const CircularProgressIndicator(strokeWidth: 2),
      );
    }

    Color color;
    if (isOnline == null) {
      color = Colors.grey;
    } else if (!isOnline!) {
      color = const Color(0xFFEF4444);
    } else if (hasCritical) {
      color = const Color(0xFFEF4444);
    } else if (hasWarning) {
      color = const Color(0xFFF59E0B);
    } else {
      color = const Color(0xFF10B981);
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: color,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.45),
            blurRadius: 6,
            spreadRadius: 1,
          ),
        ],
      ),
    );
  }
}

class MetricBar extends StatelessWidget {
  const MetricBar({
    super.key,
    required this.label,
    required this.percent,
    required this.trailing,
    this.warningThreshold = 75,
    this.criticalThreshold = 90,
    this.overrideColor,
  });

  final String label;
  final double percent;
  final String trailing;
  final double warningThreshold;
  final double criticalThreshold;
  final Color? overrideColor;

  @override
  Widget build(BuildContext context) {
    final color = overrideColor ??
        thresholdColor(
          percent,
          warning: warningThreshold,
          critical: criticalThreshold,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              trailing,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: (percent / 100).clamp(0, 1),
            minHeight: 7,
            backgroundColor:
                Theme.of(context).colorScheme.surfaceContainerHighest,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class LogViewerDialog extends StatefulWidget {
  const LogViewerDialog({
    super.key,
    required this.title,
    required this.loader,
  });

  final String title;
  final Future<String> Function() loader;

  @override
  State<LogViewerDialog> createState() => _LogViewerDialogState();
}

class _LogViewerDialogState extends State<LogViewerDialog> {
  String _content = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final text = await widget.loader();
      if (!mounted) return;
      setState(() {
        _content = text.isEmpty ? '(Sin salida de logs)' : text;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Row(
        children: [
          const Icon(Icons.article_outlined, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          IconButton(
            tooltip: 'Copiar',
            icon: const Icon(Icons.copy_outlined, size: 18),
            onPressed: _content.isEmpty
                ? null
                : () {
                    Clipboard.setData(ClipboardData(text: _content));
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Logs copiados al portapapeles')),
                    );
                  },
          ),
          IconButton(
            tooltip: 'Recargar',
            icon: const Icon(Icons.refresh, size: 18),
            onPressed: _loading ? null : _load,
          ),
        ],
      ),
      content: SizedBox(
        width: 860,
        height: 520,
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  )
                : Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFF0D1117),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: SingleChildScrollView(
                      reverse: true,
                      child: SelectableText(
                        _content,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 12,
                          color: Color(0xFFE6EDF3),
                          height: 1.4,
                        ),
                      ),
                    ),
                  ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cerrar'),
        ),
      ],
    );
  }
}
