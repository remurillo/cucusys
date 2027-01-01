import 'package:flutter/material.dart';

import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../state/cucusys_controller.dart';
import '../widgets/noc_chrome.dart';

/// Diálogo de alerta de seguridad SSH (TOFU) con confirmación explícita
/// cuando la clave de host del servidor ha cambiado inesperadamente.
class HostKeyMismatchDialog extends StatefulWidget {
  const HostKeyMismatchDialog({
    super.key,
    required this.controller,
    required this.server,
    required this.mismatch,
  });

  final CucuSysController controller;
  final ServerProfile server;
  final HostKeyMismatchException mismatch;

  @override
  State<HostKeyMismatchDialog> createState() => _HostKeyMismatchDialogState();
}

class _HostKeyMismatchDialogState extends State<HostKeyMismatchDialog> {
  bool _confirmed = false;
  bool _saving = false;

  Future<void> _accept() async {
    setState(() => _saving = true);
    try {
      await widget.controller.acceptNewHostKey(widget.server.id);
      if (mounted) Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final mm = widget.mismatch;
    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.gpp_bad_outlined, color: NocPalette.red, size: 22),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Alerta de seguridad: Huella SSH cambiada',
              style: TextStyle(color: NocPalette.red),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'La clave de host SSH de "${widget.server.name}" (${mm.host}:${mm.port}) no coincide con la huella almacenada en la bóveda de CucuSys.',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                'Esto puede indicar un ataque de intermediario (MITM) o un cambio legítimo (reinstalación del sistema o regeneración de claves /etc/ssh/ssh_host_*). CucuSys ha bloqueado la conexión por seguridad.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 14),
              _FingerprintBox(
                label: 'Huella esperada (guardada en bóveda)',
                value: mm.expectedFingerprint,
                color: NocPalette.green,
              ),
              const SizedBox(height: 8),
              _FingerprintBox(
                label: 'Nueva huella recibida (${mm.keyType})',
                value: mm.actualFingerprint,
                color: NocPalette.red,
              ),
              const SizedBox(height: 12),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _confirmed,
                onChanged: (v) => setState(() => _confirmed = v ?? false),
                title: const Text(
                  'Confirmo explícitamente que he verificado la nueva huella SSH y deseo actualizarla en la bóveda.',
                  style: TextStyle(fontSize: 12.5),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(false),
          child: const Text('Mantener bloqueado'),
        ),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: NocPalette.red),
          onPressed: (!_confirmed || _saving) ? null : _accept,
          icon: const Icon(Icons.verified_user_outlined, size: 17),
          label: const Text('Confiar en nueva huella y reconectar'),
        ),
      ],
    );
  }
}

class _FingerprintBox extends StatelessWidget {
  const _FingerprintBox({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          SelectableText(
            value,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
          ),
        ],
      ),
    );
  }
}
