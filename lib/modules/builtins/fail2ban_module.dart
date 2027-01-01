import 'dart:convert';

import 'package:flutter/material.dart';

import '../../core/modules/security_audit_inspectors.dart';
import '../../core/modules/security_network_inspectors.dart';
import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../../ui/dialogs/fail2ban_jail_config_dialog.dart';
import '../../utils/formatters.dart';
import '../cucusys_module.dart';
import 'module_card_frame.dart';

export '../../core/modules/security_network_inspectors.dart'
    show Fail2BanJailStatus, UnbannedAttacker, Fail2BanData;

class Fail2BanModule extends CucuSysModule {
  const Fail2BanModule();

  static const _inspector = Fail2BanInspector();

  @override
  String get id => 'fail2ban';

  @override
  String get name => 'Fail2Ban (Protección y Ataques)';

  @override
  String get description =>
      'Detecta IPs atacando sin bloquear (incl. ataques lentos), muestra detalle de puerto/usuario y permite banear';

  @override
  String get category => 'Seguridad';

  @override
  IconData get icon => Icons.shield_outlined;

  @override
  Color get accentColor => const Color(0xFF6366F1);

  /// Script de diagnóstico seguro (solo lectura) para inspeccionar una IP en logs del servidor.
  static String buildIpDetailCommand(String ip) =>
      Fail2BanInspector.buildIpDetailCommand(ip);

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) =>
      _inspector.inspect(server, ssh);

  static ModuleInspectionResult parseOutput(
    String output, {
    DateTime? nowOverride,
  }) =>
      Fail2BanInspector.parseOutput(output, nowOverride: nowOverride);

  Future<void> _banIp(
    String jail,
    String ip,
    ModuleActionContext actions,
  ) async {
    final r = await actions.runCommand(
      Fail2BanInstallerScript.buildSafeBanCommand(jail, ip),
      withSudo: true,
    );
    actions.notify(
      r.isSuccess
          ? 'IP $ip bloqueada en jail $jail'
          : 'Error al bloquear $ip: ${r.stderr.trim()}',
      isError: !r.isSuccess,
    );
    await actions.refreshModule();
  }

  Future<void> _banAllAttackers(
    List<UnbannedAttacker> attackers,
    ModuleActionContext actions,
  ) async {
    if (attackers.isEmpty) return;
    final script = Fail2BanInstallerScript.buildSafeBanManyScript(
      attackers.map((a) => (a.jail, a.ip)).toList(),
    );
    final r = await actions.runCommand(script, withSudo: true);
    final okCount = const LineSplitter()
        .convert(r.stdout)
        .where((l) => l.startsWith('OK:'))
        .length;
    actions.notify(
      okCount > 0
          ? 'Bloqueadas $okCount/${attackers.length} IP(s) en Fail2Ban'
          : 'No se pudieron bloquear las IPs: ${r.stderr.trim()}',
      isError: okCount == 0,
    );
    await actions.refreshModule();
  }

  /// Bloquea todas las IPs detectadas del mismo /24 (y además intenta banip del CIDR si la jail lo soporta).
  Future<void> _banSubnetGroup(
    String jail,
    String slash24,
    List<UnbannedAttacker> matching,
    ModuleActionContext actions,
  ) async {
    final cidrRes = await actions.runCommand(
      'fail2ban-client set ${shellQuote(jail)} banip ${shellQuote(slash24)}',
      withSudo: true,
    );
    if (cidrRes.isSuccess) {
      actions.notify('Subred $slash24 bloqueada en jail $jail');
      await actions.refreshModule();
      return;
    }

    // Fallback seguro para sets nftables tipo ipv4_addr sin flags interval:
    // banea individualmente cada IP atacante del bloque /24.
    int okCount = 0;
    for (final a in matching) {
      final r = await actions.runCommand(
        Fail2BanInstallerScript.buildSafeBanCommand(a.jail, a.ip),
        withSudo: true,
      );
      if (r.isSuccess) okCount++;
    }
    actions.notify(
      okCount > 0
          ? 'La jail no admite CIDR directo; bloqueadas $okCount/${matching.length} IP(s) de $slash24.'
          : 'No se pudo bloquear $slash24: ${cidrRes.stderr.trim()}',
      isError: okCount == 0,
    );
    await actions.refreshModule();
  }

  Future<void> _unbanIp(
    String jail,
    String ip,
    ModuleActionContext actions,
  ) async {
    final cmd = Fail2BanInstallerScript.buildUnbanIpCommand(
      ip,
      jail: jail == 'all' ? null : jail,
    );
    final r = await actions.runCommand(cmd, withSudo: true);
    final scope = jail == 'all' ? 'todas las jails' : jail;
    actions.notify(
      r.isSuccess
          ? 'IP $ip desbloqueada ($scope)'
          : 'Error al desbloquear $ip: ${r.stderr.trim()}',
      isError: !r.isSuccess,
    );
    await actions.refreshModule();
  }

  Future<void> _unbanAll(
    ModuleActionContext actions, {
    String? jail,
  }) async {
    final cmd = Fail2BanInstallerScript.buildUnbanAllCommand(jail: jail);
    final r = await actions.runCommand(cmd, withSudo: true);
    final scope = (jail == null || jail.isEmpty || jail == 'all')
        ? 'todas las jails'
        : 'jail $jail';
    actions.notify(
      r.isSuccess
          ? 'Todas las IPs desbloqueadas ($scope)'
          : 'Error al desbloquear todas las IPs: ${r.stderr.trim()}',
      isError: !r.isSuccess,
    );
    await actions.refreshModule();
  }

  void _confirmUnbanAll(
    BuildContext context,
    int count,
    ModuleActionContext actions, {
    String? jail,
  }) {
    final scope = (jail == null || jail.isEmpty || jail == 'all')
        ? 'todas las jails activas'
        : 'la jail [$jail]';
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.lock_open, color: Color(0xFF10B981)),
            SizedBox(width: 10),
            Expanded(child: Text('Desbloquear todas las IPs')),
          ],
        ),
        content: Text(
          'Se desbloquearán $count IP(s) actualmente baneadas en $scope.\n\n'
          'Fail2Ban seguirá activo y volverá a bloquear automáticamente cualquier IP que vuelva a superar el límite.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton.icon(
            onPressed: () {
              Navigator.of(ctx).pop();
              _unbanAll(actions, jail: jail);
            },
            icon: const Icon(Icons.lock_open, size: 16),
            label: Text('Desbloquear todas ($count)'),
          ),
        ],
      ),
    );
  }

  void _openManualUnbanDialog(
    BuildContext context,
    Fail2BanData data,
    ModuleActionContext actions,
  ) {
    final ipCtrl = TextEditingController();
    String selectedJail = 'all';
    final jailOptions = <String>['all', ...data.jails.map((j) => j.name)];
    final bannedList = data.allBannedIps.toList()..sort();

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Desbloquear IP en Fail2Ban'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: ipCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Dirección IP a desbloquear',
                    hintText: 'Ej. 80.29.160.220',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedJail,
                  decoration: const InputDecoration(
                    labelText: 'Ámbito (jail)',
                    border: OutlineInputBorder(),
                  ),
                  items: jailOptions
                      .map(
                        (j) => DropdownMenuItem(
                          value: j,
                          child: Text(j == 'all' ? 'Todas las jails' : j),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => selectedJail = v);
                  },
                ),
                if (bannedList.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Bloqueadas recientemente (clic para rellenar):',
                    style: Theme.of(context).textTheme.labelSmall,
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: bannedList.take(12).map((ip) {
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(
                          ip,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 11,
                          ),
                        ),
                        onPressed: () => setState(() => ipCtrl.text = ip),
                      );
                    }).toList(),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () {
                final ip = ipCtrl.text.trim();
                if (ip.isEmpty) return;
                Navigator.of(ctx).pop();
                _unbanIp(selectedJail, ip, actions);
              },
              icon: const Icon(Icons.lock_open, size: 17),
              label: const Text('Desbloquear'),
            ),
          ],
        ),
      ),
    ).then((_) => ipCtrl.dispose());
  }

  void _inspectIpDetail(
    String ip,
    ServerProfile server,
    ModuleActionContext actions,
  ) {
    actions.showLogs(
      'Detalle de ataque · $ip (${server.name})',
      () async {
        final r = await actions.runCommand(
          buildIpDetailCommand(ip),
          withSudo: true,
        );
        return r.stdout.isNotEmpty ? r.stdout : r.stderr;
      },
    );
  }

  void _openManualBanDialog(
    BuildContext context,
    Fail2BanData data,
    ModuleActionContext actions,
  ) {
    if (data.jails.isEmpty) {
      actions.notify(
        'No hay jails activas disponibles para bloquear.',
        isError: true,
      );
      return;
    }
    final ipCtrl = TextEditingController();
    String selectedJail = data.jails.first.name;

    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('Bloquear IP manualmente en Fail2Ban'),
          content: SizedBox(
            width: 400,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ipCtrl,
                  autofocus: true,
                  decoration: const InputDecoration(
                    labelText: 'Dirección IP o CIDR a bloquear',
                    hintText: 'Ej. 198.51.100.42',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: selectedJail,
                  decoration: const InputDecoration(
                    labelText: 'Jail de destino',
                    border: OutlineInputBorder(),
                  ),
                  items: data.jails
                      .map(
                        (j) => DropdownMenuItem(
                          value: j.name,
                          child: Text(j.name),
                        ),
                      )
                      .toList(),
                  onChanged: (v) {
                    if (v != null) setState(() => selectedJail = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () {
                final ip = ipCtrl.text.trim();
                if (ip.isEmpty) return;
                Navigator.of(ctx).pop();
                _banIp(selectedJail, ip, actions);
              },
              icon: const Icon(Icons.block, size: 17),
              label: const Text('Bloquear'),
            ),
          ],
        ),
      ),
    ).then((_) => ipCtrl.dispose());
  }

  @override
  Widget buildCard(
    BuildContext context,
    ServerProfile server,
    ModuleInspectionResult result,
    ModuleActionContext actions,
  ) {
    final data = result.data as Fail2BanData?;
    if (data == null) return const SizedBox.shrink();

    // Agrupar subredes /24 con >= 2 IPs atacantes
    final bySlash24 = <String, List<UnbannedAttacker>>{};
    for (final a in data.unbannedAttackers) {
      final s24 = a.ipv4Slash24;
      if (s24 != null) {
        bySlash24.putIfAbsent(s24, () => []).add(a);
      }
    }

    return ModuleCardFrame(
      module: this,
      result: result,
      headerActions: [
        if (actions.readFail2BanJailConfig != null &&
            actions.updateFail2BanJailConfig != null) ...[
          OutlinedButton.icon(
            onPressed: () => showFail2BanJailConfigDialog(
              context,
              serverName: server.name,
              availableJails: data.jails.map((j) => j.name).toList(),
              onReadConfig: actions.readFail2BanJailConfig!,
              onSaveConfig: ({
                required String jail,
                required int maxretry,
                required String findtime,
                required String bantime,
                String? ignoreip,
              }) async {
                final r = await actions.updateFail2BanJailConfig!(
                  jail: jail,
                  maxretry: maxretry,
                  findtime: findtime,
                  bantime: bantime,
                  ignoreip: ignoreip,
                );
                return (
                  ok: r.isSuccess,
                  stdout: r.stdout,
                  stderr: r.stderr,
                );
              },
              onNotify: actions.notify,
            ),
            icon: const Icon(Icons.tune, size: 15),
            label: const Text('Configurar'),
          ),
          const SizedBox(width: 6),
        ],
        FilledButton.tonalIcon(
          onPressed: () => _openManualBanDialog(context, data, actions),
          icon: const Icon(Icons.block, size: 16),
          label: const Text('Bloquear IP'),
        ),
        const SizedBox(width: 6),
        OutlinedButton.icon(
          onPressed: () => _openManualUnbanDialog(context, data, actions),
          icon: const Icon(Icons.lock_open, size: 15),
          label: const Text('Desbloquear IP'),
        ),
        if (data.totalCurrentlyBanned > 0) ...[
          const SizedBox(width: 6),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF34D399),
            ),
            onPressed: () => _confirmUnbanAll(
              context,
              data.totalCurrentlyBanned,
              actions,
            ),
            icon: const Icon(Icons.lock_reset, size: 15),
            label: Text('Desbloquear todas (${data.totalCurrentlyBanned})'),
          ),
        ],
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService('fail2ban', 'reload');
            actions.notify(
              r.isSuccess
                  ? 'Fail2Ban recargado'
                  : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Reload'),
        ),
        const SizedBox(width: 6),
        OutlinedButton(
          onPressed: () async {
            final r = await actions.controlService('fail2ban', 'restart');
            actions.notify(
              r.isSuccess
                  ? 'Fail2Ban reiniciado'
                  : 'Error: ${r.stderr.trim()}',
              isError: !r.isSuccess,
            );
            await actions.refreshModule();
          },
          child: const Text('Reiniciar'),
        ),
        const SizedBox(width: 4),
        IconButton(
          tooltip: 'Ver log completo de Fail2Ban',
          icon: const Icon(Icons.article_outlined, size: 19),
          onPressed: () => actions.showLogs(
            'Logs Fail2Ban (${server.name})',
            () async {
              final r = await actions.runCommand(
                'tail -n 150 /var/log/fail2ban.log 2>/dev/null || journalctl -u fail2ban -n 150 --no-pager 2>&1',
                withSudo: true,
              );
              return r.stdout.isNotEmpty ? r.stdout : r.stderr;
            },
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (data.unbannedAttackers.isNotEmpty) ...[
            Builder(
              builder: (_) {
                final dangerous = data.unbannedAttackers
                    .where((a) => a.isActionableThreat)
                    .toList();
                final hasDanger = dangerous.isNotEmpty;
                final accent = hasDanger
                    ? const Color(0xFFEF4444)
                    : const Color(0xFFF59E0B);
                final titleColor = hasDanger
                    ? const Color(0xFFF87171)
                    : const Color(0xFFFBBF24);
                final btnFg = hasDanger
                    ? const Color(0xFFFCA5A5)
                    : const Color(0xFFFDE68A);
                return Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: accent.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            hasDanger
                                ? Icons.gpp_maybe_outlined
                                : Icons.info_outline,
                            size: 17,
                            color: accent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              hasDanger
                                  ? 'IPs con intentos recientes (24h) SIN bloquear (${dangerous.length} amenaza(s) · ${data.unbannedAttackers.length} total)'
                                  : 'Intentos leves detectados (24h, bajo umbral de Fail2Ban: ${data.unbannedAttackers.length})',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: titleColor,
                              ),
                            ),
                          ),
                          if (dangerous.length >= 2)
                            FilledButton.tonalIcon(
                              style: FilledButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                backgroundColor: accent.withValues(alpha: 0.22),
                                foregroundColor: btnFg,
                              ),
                              onPressed: () => _banAllAttackers(
                                dangerous,
                                actions,
                              ),
                              icon: const Icon(
                                Icons.gpp_bad_outlined,
                                size: 15,
                              ),
                              label: Text(
                                'Bloquear amenazas (${dangerous.length})',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      for (final attacker in data.unbannedAttackers.take(10))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              Text(
                                attacker.ip,
                            style: const TextStyle(
                              fontFamily: 'monospace',
                              fontWeight: FontWeight.bold,
                              fontSize: 12.5,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Tooltip(
                            message: attacker.jails.length > 1
                                ? 'Intentos repartidos entre ${attacker.jails.length} jails (Fail2Ban evalúa cada jail por separado). Al pulsar Bloquear se baneará en ${attacker.jail}.'
                                : 'Jail de Fail2Ban: ${attacker.jail}',
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                attacker.jailsLabel,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '${attacker.attempts} intento(s)${attacker.shortLastSeen.isNotEmpty ? " · últ. ${attacker.shortLastSeen}" : ""}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: attacker.attempts >= 3
                                  ? const Color(0xFFF87171)
                                  : const Color(0xFFFBBF24),
                            ),
                          ),
                          const Spacer(),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () =>
                                _inspectIpDetail(attacker.ip, server, actions),
                            icon: const Icon(Icons.manage_search, size: 14),
                            label: const Text(
                              'Detalle',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                          const SizedBox(width: 6),
                          FilledButton.tonalIcon(
                            style: FilledButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              backgroundColor:
                                  const Color(0xFFEF4444).withValues(alpha: 0.2),
                              foregroundColor: const Color(0xFFF87171),
                            ),
                            onPressed: () =>
                                _banIp(attacker.jail, attacker.ip, actions),
                            icon: const Icon(Icons.block, size: 14),
                            label: const Text(
                              'Bloquear',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                          if (attacker.ipv4Slash24 != null &&
                              (bySlash24[attacker.ipv4Slash24!]?.length ?? 0) >=
                                  2) ...[
                            const SizedBox(width: 4),
                            OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _banSubnetGroup(
                                attacker.jail,
                                attacker.ipv4Slash24!,
                                bySlash24[attacker.ipv4Slash24!]!,
                                actions,
                              ),
                              child: const Text(
                                '/24',
                                style: TextStyle(fontSize: 11),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            );
              },
            ),
          ] else ...[
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.verified_user,
                    size: 16,
                    color: Color(0xFF10B981),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'Sin IPs atacantes sin bloquear. Fail2Ban mantiene bloqueadas ${data.totalCurrentlyBanned} IP(s).',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          ],
          if (data.jails.isEmpty)
            const Text('No se detectaron jails activas en Fail2Ban.')
          else
            for (final jail in data.jails)
              Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.03),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.07),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.security,
                          size: 15,
                          color: Color(0xFF10B981),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          jail.name,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'Bloqueadas: ${jail.currentlyBanned} (hist. ${jail.totalBanned}) · Fallidos: ${jail.currentlyFailed}',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                        if (jail.currentlyBanned > 0) ...[
                          const SizedBox(width: 8),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                              foregroundColor: const Color(0xFF34D399),
                            ),
                            onPressed: () => _confirmUnbanAll(
                              context,
                              jail.currentlyBanned,
                              actions,
                              jail: jail.name,
                            ),
                            icon: const Icon(Icons.lock_open, size: 13),
                            label: const Text(
                              'Desbloquear jail',
                              style: TextStyle(fontSize: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (jail.bannedIps.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: jail.bannedIps.take(25).map((ip) {
                          return InputChip(
                            visualDensity: VisualDensity.compact,
                            avatar: const Icon(
                              Icons.shield,
                              size: 13,
                              color: Color(0xFF10B981),
                            ),
                            label: Text(
                              ip,
                              style: const TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                              ),
                            ),
                            onPressed: () =>
                                _inspectIpDetail(ip, server, actions),
                            deleteIcon: const Icon(Icons.lock_open, size: 14),
                            deleteButtonTooltipMessage: 'Desbanear $ip',
                            onDeleted: () => _unbanIp(jail.name, ip, actions),
                          );
                        }).toList(),
                      ),
                      if (jail.bannedIps.length > 25)
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: Text(
                            '+ ${jail.bannedIps.length - 25} IP(s) bloqueadas adicionales',
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ),
                    ],
                  ],
                ),
              ),
          if (data.recentAttackLines.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Últimos eventos de Fail2Ban',
              style: Theme.of(context).textTheme.labelSmall,
            ),
            const SizedBox(height: 6),
            Container(
              width: double.infinity,
              constraints: const BoxConstraints(maxHeight: 160),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0A0D14),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: data.recentAttackLines.length,
                itemBuilder: (_, idx) {
                  final line = data.recentAttackLines[idx];
                  final isBan = line.contains(' Ban ');
                  final isUnban = line.contains(' Unban ');
                  final color = isBan
                      ? const Color(0xFF38BDF8)
                      : (isUnban
                          ? const Color(0xFF34D399)
                          : const Color(0xFFFBBF24));
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 3),
                    child: SelectableText(
                      line,
                      style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 11,
                        color: color,
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }
}
