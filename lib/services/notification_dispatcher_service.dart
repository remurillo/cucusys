import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../models/alert_models.dart';
import '../models/notification_models.dart';

typedef NotificationSendOverride = Future<void> Function(
  NotificationChannelConfig channel,
  SystemAlert alert,
);

typedef NotificationRecoveryOverride = Future<void> Function(
  NotificationChannelConfig channel,
  SystemAlert resolvedAlert,
);

class NotificationDispatchReport {
  const NotificationDispatchReport({
    required this.sentCount,
    required this.skippedBySeverity,
    required this.skippedByCooldown,
    required this.errors,
    this.recoveredCount = 0,
  });

  final int sentCount;
  final int skippedBySeverity;
  final int skippedByCooldown;
  final List<String> errors;
  final int recoveredCount;
}

/// Despachador de notificaciones externas (Telegram, ntfy / UnifiedPush, Webhook JSON y SMTP)
/// con filtro por severidad, enfriamiento (*cooldown*) y avisos de recuperación (`[OK / RECUPERADO]`).
class NotificationDispatcherService {
  NotificationDispatcherService({
    this.sendOverride,
    this.sendRecoveryOverride,
  });

  final NotificationSendOverride? sendOverride;
  final NotificationRecoveryOverride? sendRecoveryOverride;

  /// Mapa de último envío exitoso: `channelId::serverId::alertKey -> DateTime`.
  final Map<String, DateTime> _lastSent = {};

  /// Alertas activas que ya fueron notificadas en cada canal (para avisar al recuperarse).
  final Map<String, SystemAlert> _notifiedAlerts = {};

  void clearCooldowns() {
    _lastSent.clear();
    _notifiedAlerts.clear();
  }

  /// Limpia el rastreo de una alerta concreta (p. ej. al silenciarla o pausar su servidor)
  /// para evitar avisos falsos de recuperación.
  void clearAlertTracking(String serverId, String alertKey) {
    final suffix = '::$serverId::$alertKey';
    _lastSent.removeWhere((k, _) => k.endsWith(suffix));
    _notifiedAlerts.removeWhere((k, _) => k.endsWith(suffix));
  }

  /// Limpia todo el rastreo de un servidor (p. ej. al pausarlo o eliminarlo).
  void clearServerTracking(String serverId) {
    final token = '::$serverId::';
    _lastSent.removeWhere((k, _) => k.contains(token));
    _notifiedAlerts.removeWhere((k, _) => k.contains(token));
  }

  /// Evalúa y envía las [alerts] a los [channels] activos respetando severidad y cooldown.
  Future<NotificationDispatchReport> dispatchAlerts({
    required List<NotificationChannelConfig> channels,
    required List<SystemAlert> alerts,
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();
    int sent = 0;
    int skippedSeverity = 0;
    int skippedCooldown = 0;
    final errors = <String>[];

    final enabledChannels = channels.where((c) => c.enabled).toList();
    if (enabledChannels.isEmpty || alerts.isEmpty) {
      return const NotificationDispatchReport(
        sentCount: 0,
        skippedBySeverity: 0,
        skippedByCooldown: 0,
        errors: [],
      );
    }

    for (final channel in enabledChannels) {
      for (final alert in alerts) {
        if (!channel.minSeverity.matches(isCritical: alert.isCritical)) {
          skippedSeverity++;
          continue;
        }

        final cdKey = '${channel.id}::${alert.server.id}::${alert.key}';
        final last = _lastSent[cdKey];
        final prevAlert = _notifiedAlerts[cdKey];
        final escalatedToCritical =
            alert.isCritical && prevAlert != null && !prevAlert.isCritical;
        if (!escalatedToCritical &&
            last != null &&
            channel.cooldownMinutes > 0 &&
            now.difference(last).inMinutes < channel.cooldownMinutes) {
          skippedCooldown++;
          continue;
        }

        try {
          await _deliver(channel, alert);
          _lastSent[cdKey] = now;
          _notifiedAlerts[cdKey] = alert;
          sent++;
        } catch (e) {
          errors.add('${channel.name}: $e');
        }
      }
    }

    return NotificationDispatchReport(
      sentCount: sent,
      skippedBySeverity: skippedSeverity,
      skippedByCooldown: skippedCooldown,
      errors: errors,
    );
  }

  /// Envía avisos `[OK / RECUPERADO]` únicamente por los canales que previamente
  /// notificaron cada incidencia resuelta y tienen `notifyOnRecovery == true`.
  Future<NotificationDispatchReport> dispatchRecoveries({
    required List<NotificationChannelConfig> channels,
    required List<SystemAlert> resolvedAlerts,
  }) async {
    int recovered = 0;
    final errors = <String>[];

    if (resolvedAlerts.isEmpty) {
      return const NotificationDispatchReport(
        sentCount: 0,
        skippedBySeverity: 0,
        skippedByCooldown: 0,
        errors: [],
        recoveredCount: 0,
      );
    }

    for (final channel in channels) {
      for (final alert in resolvedAlerts) {
        final cdKey = '${channel.id}::${alert.server.id}::${alert.key}';
        final wasNotified = _notifiedAlerts.remove(cdKey) != null;
        _lastSent.remove(cdKey);

        if (!wasNotified || !channel.enabled || !channel.notifyOnRecovery) {
          continue;
        }
        try {
          await _deliverRecovery(channel, alert);
          recovered++;
        } catch (e) {
          errors.add('${channel.name} (recuperación): $e');
        }
      }
    }

    return NotificationDispatchReport(
      sentCount: 0,
      skippedBySeverity: 0,
      skippedByCooldown: 0,
      errors: errors,
      recoveredCount: recovered,
    );
  }

  /// Envía una notificación de prueba inmediata a un canal concreto (ignora cooldown).
  Future<void> sendTestNotification(
    NotificationChannelConfig channel,
    SystemAlert sampleAlert,
  ) =>
      _deliver(channel, sampleAlert);

  Future<void> _deliver(
    NotificationChannelConfig channel,
    SystemAlert alert,
  ) async {
    if (sendOverride != null) {
      await sendOverride!(channel, alert);
      return;
    }

    switch (channel.type) {
      case NotificationChannelType.telegram:
        await _sendTelegram(channel, alert, isRecovery: false);
      case NotificationChannelType.ntfy:
        await _sendNtfy(channel, alert, isRecovery: false);
      case NotificationChannelType.webhook:
        await _sendWebhook(channel, alert, isRecovery: false);
      case NotificationChannelType.smtp:
        await _sendSmtp(channel, alert, isRecovery: false);
    }
  }

  Future<void> _deliverRecovery(
    NotificationChannelConfig channel,
    SystemAlert alert,
  ) async {
    if (sendRecoveryOverride != null) {
      await sendRecoveryOverride!(channel, alert);
      return;
    }

    switch (channel.type) {
      case NotificationChannelType.telegram:
        await _sendTelegram(channel, alert, isRecovery: true);
      case NotificationChannelType.ntfy:
        await _sendNtfy(channel, alert, isRecovery: true);
      case NotificationChannelType.webhook:
        await _sendWebhook(channel, alert, isRecovery: true);
      case NotificationChannelType.smtp:
        await _sendSmtp(channel, alert, isRecovery: true);
    }
  }

  static String formatAlertMessage(SystemAlert alert) {
    final tag = alert.isCritical ? '[CRITICAL]' : '[WARNING]';
    return '$tag CucuSys · ${alert.server.name} (${alert.server.host})\n'
        'Categoría: ${alert.category}\n'
        'Detalle: ${alert.title}';
  }

  static String formatRecoveryMessage(SystemAlert alert) {
    return '[OK / RECUPERADO] CucuSys · ${alert.server.name} (${alert.server.host})\n'
        'Categoría: ${alert.category}\n'
        'Resuelto: ${alert.title}';
  }

  static Map<String, dynamic> buildWebhookPayload(
    SystemAlert alert, {
    bool isRecovery = false,
  }) =>
      {
        'app': 'CucuSys',
        'event': isRecovery ? 'resolved' : 'alert',
        'severity':
            isRecovery ? 'OK' : (alert.isCritical ? 'CRITICAL' : 'WARNING'),
        if (isRecovery)
          'previousSeverity': alert.isCritical ? 'CRITICAL' : 'WARNING',
        'serverId': alert.server.id,
        'serverName': alert.server.name,
        'host': alert.server.host,
        'category': alert.category,
        'alertKey': alert.key,
        'title': alert.title,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };

  Future<void> _sendTelegram(
    NotificationChannelConfig channel,
    SystemAlert alert, {
    required bool isRecovery,
  }) async {
    final token = channel.telegramBotToken?.trim() ?? '';
    final chatId = channel.telegramChatId?.trim() ?? '';
    if (token.isEmpty || chatId.isEmpty) {
      throw Exception('Falta el token del Bot o el chat_id de Telegram.');
    }

    final uri = Uri.parse('https://api.telegram.org/bot$token/sendMessage');
    await _postJson(
      uri,
      body: {
        'chat_id': chatId,
        'text': isRecovery
            ? formatRecoveryMessage(alert)
            : formatAlertMessage(alert),
      },
    );
  }

  Future<void> _sendNtfy(
    NotificationChannelConfig channel,
    SystemAlert alert, {
    required bool isRecovery,
  }) async {
    final topic = channel.ntfyTopic?.trim() ?? '';
    if (topic.isEmpty) {
      throw Exception('Falta el topic de ntfy.');
    }
    final base = channel.ntfyServerUrl.trim().endsWith('/')
        ? channel.ntfyServerUrl.trim().substring(
              0,
              channel.ntfyServerUrl.trim().length - 1,
            )
        : channel.ntfyServerUrl.trim();
    final uri = Uri.parse('$base/$topic');

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.set(
        'Title',
        isRecovery
            ? 'OK / RECUPERADO · ${alert.server.name}'
            : '${alert.isCritical ? "CRITICAL" : "WARNING"} · ${alert.server.name}',
      );
      req.headers.set(
        'Priority',
        isRecovery ? 'default' : (alert.isCritical ? 'urgent' : 'high'),
      );
      req.headers.set(
        'Tags',
        isRecovery
            ? 'white_check_mark'
            : (alert.isCritical ? 'rotating_light' : 'warning'),
      );
      final token = channel.ntfyAuthToken?.trim();
      if (token != null && token.isNotEmpty) {
        req.headers.set(
          HttpHeaders.authorizationHeader,
          token.startsWith('Bearer ') || token.startsWith('Basic ')
              ? token
              : 'Bearer $token',
        );
      }
      req.write(
        isRecovery
            ? 'Resuelto (${alert.category}): ${alert.title} (${alert.server.host})'
            : '${alert.category}: ${alert.title} (${alert.server.host})',
      );
      final res = await req.close().timeout(const Duration(seconds: 10));
      final respBody = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('ntfy HTTP ${res.statusCode}: $respBody');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _sendWebhook(
    NotificationChannelConfig channel,
    SystemAlert alert, {
    required bool isRecovery,
  }) async {
    final rawUrl = channel.webhookUrl?.trim() ?? '';
    if (rawUrl.isEmpty) {
      throw Exception('Falta la URL del Webhook.');
    }
    final uri = Uri.parse(rawUrl);
    final headers = <String, String>{};
    final auth = channel.webhookAuthHeader?.trim();
    if (auth != null && auth.isNotEmpty) {
      headers[HttpHeaders.authorizationHeader] = auth;
    }
    await _postJson(
      uri,
      body: buildWebhookPayload(alert, isRecovery: isRecovery),
      headers: headers,
    );
  }

  Future<void> _postJson(
    Uri uri, {
    required Map<String, dynamic> body,
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(uri).timeout(const Duration(seconds: 10));
      req.headers.contentType = ContentType.json;
      for (final e in headers.entries) {
        req.headers.set(e.key, e.value);
      }
      req.write(jsonEncode(body));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final respBody = await res.transform(utf8.decoder).join();
      if (res.statusCode < 200 || res.statusCode >= 300) {
        throw Exception('HTTP ${res.statusCode}: $respBody');
      }
    } finally {
      client.close(force: true);
    }
  }

  /// Cliente SMTP ligero en Dart puro (soporta SMTPS en 465, STARTTLS en 587,
  /// AUTH PLAIN y AUTH LOGIN con transferencia limpia de suscripción TLS).
  Future<void> _sendSmtp(
    NotificationChannelConfig channel,
    SystemAlert alert, {
    required bool isRecovery,
  }) async {
    final host = channel.smtpHost?.trim() ?? '';
    final from = channel.smtpFrom?.trim() ?? '';
    final to = channel.smtpTo?.trim() ?? '';
    if (host.isEmpty || from.isEmpty || to.isEmpty) {
      throw Exception('Configuración SMTP incompleta (host, remitente o destinatario).');
    }

    const timeout = Duration(seconds: 15);
    Socket socket = channel.smtpUseTls && channel.smtpPort == 465
        ? await SecureSocket.connect(host, channel.smtpPort, timeout: timeout)
        : await Socket.connect(host, channel.smtpPort, timeout: timeout);

    final reader = _SmtpSocketReader(socket);

    Future<String> readReply() async {
      final buf = StringBuffer();
      while (true) {
        final line = await reader.nextLine(timeout);
        buf.writeln(line);
        if (line.length >= 4 && line[3] == ' ') break;
        if (line.length == 3) break;
      }
      return buf.toString().trim();
    }

    Future<String> sendCmd(
      String cmd, {
      List<int> okPrefixes = const [2, 3],
      String? logLabel,
    }) async {
      socket.write('$cmd\r\n');
      await socket.flush();
      final reply = await readReply();
      final code = int.tryParse(reply.length >= 3 ? reply.substring(0, 3) : '') ?? 0;
      if (!okPrefixes.contains(code ~/ 100)) {
        throw Exception('SMTP error tras "${logLabel ?? cmd}": $reply');
      }
      return reply;
    }

    final ehloDomain = () {
      final at = from.indexOf('@');
      if (at > 0 && at < from.length - 1) {
        final dom = from.substring(at + 1).replaceAll(RegExp(r'[^a-zA-Z0-9.-]'), '');
        if (dom.contains('.')) return dom;
      }
      return 'cucusys.local';
    }();

    try {
      final greeting = await readReply(); // Greeting 220
      if (!greeting.startsWith('220')) {
        throw Exception('Saludo SMTP inesperado: $greeting');
      }
      var ehloReply = await sendCmd('EHLO $ehloDomain');

      if (channel.smtpUseTls && channel.smtpPort != 465) {
        await sendCmd('STARTTLS', okPrefixes: const [2]);
        socket = await reader.upgradeToTls(
          socket,
          host: host,
          timeout: timeout,
        );
        ehloReply = await sendCmd('EHLO $ehloDomain');
      }

      final user = channel.smtpUsername?.trim() ?? '';
      final pass = channel.smtpPassword ?? '';
      if (user.isNotEmpty) {
        final upperEhlo = ehloReply.toUpperCase();
        final supportsPlain = RegExp(r'AUTH[ =].*PLAIN').hasMatch(upperEhlo);
        final supportsLogin = RegExp(r'AUTH[ =].*LOGIN').hasMatch(upperEhlo);
        if (supportsPlain || !supportsLogin) {
          final authB64 = base64Encode(utf8.encode('\u0000$user\u0000$pass'));
          await sendCmd(
            'AUTH PLAIN $authB64',
            okPrefixes: const [2],
            logLabel: 'AUTH PLAIN',
          );
        } else {
          await sendCmd('AUTH LOGIN', okPrefixes: const [3]);
          await sendCmd(
            base64Encode(utf8.encode(user)),
            okPrefixes: const [3],
            logLabel: 'AUTH LOGIN (usuario)',
          );
          await sendCmd(
            base64Encode(utf8.encode(pass)),
            okPrefixes: const [2],
            logLabel: 'AUTH LOGIN (contraseña)',
          );
        }
      }

      await sendCmd('MAIL FROM:<$from>', okPrefixes: const [2]);
      for (final rcpt in to.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty)) {
        await sendCmd('RCPT TO:<$rcpt>', okPrefixes: const [2]);
      }
      await sendCmd('DATA', okPrefixes: const [3]);

      final subject = isRecovery
          ? '[CucuSys OK] Recuperado · ${alert.server.name}: ${alert.category}'
          : '[CucuSys ${alert.isCritical ? "CRITICAL" : "WARNING"}] ${alert.server.name}: ${alert.category}';
      final rawBody = (isRecovery
              ? formatRecoveryMessage(alert)
              : formatAlertMessage(alert))
          .replaceAll('\r\n', '\n')
          .split('\n')
          .map((l) => l.startsWith('.') ? '.$l' : l)
          .join('\r\n');
      final nowUtc = DateTime.now().toUtc();
      final msgId = '<cucusys-${nowUtc.microsecondsSinceEpoch}@$ehloDomain>';
      socket.write(
        'From: CucuSys <$from>\r\n'
        'To: $to\r\n'
        'Subject: $subject\r\n'
        'Date: ${HttpDate.format(nowUtc)}\r\n'
        'Message-ID: $msgId\r\n'
        'MIME-Version: 1.0\r\n'
        'Content-Type: text/plain; charset=utf-8\r\n'
        '\r\n'
        '$rawBody\r\n'
        '.\r\n',
      );
      await socket.flush();
      final dataReply = await readReply();
      if (!dataReply.startsWith('250')) {
        throw Exception('SMTP DATA rechazado: $dataReply');
      }
      try {
        await sendCmd('QUIT', okPrefixes: const [2]);
      } catch (_) {}
    } finally {
      await reader.dispose();
      try {
        socket.destroy();
      } catch (_) {}
    }
  }
}

/// Lector de líneas sobre `Socket` que conserva la `StreamSubscription<Uint8List>`
/// para poder entregarla intacta a `SecureSocket.secure(..., subscription: sub)`
/// durante `STARTTLS` sin cerrar el socket TCP subyacente.
class _SmtpSocketReader {
  _SmtpSocketReader(Socket socket) {
    _attach(socket);
  }

  late StreamSubscription<Uint8List> _sub;
  int _generation = 0;
  final List<int> _buffer = <int>[];
  final Queue<String> _lines = Queue<String>();
  Completer<void>? _waiter;
  Object? _error;
  bool _done = false;

  void _attach(Socket socket) {
    final gen = ++_generation;
    _sub = socket.listen(
      (chunk) {
        if (gen != _generation) return;
        _buffer.addAll(chunk);
        _drainLines();
      },
      onError: (Object e) {
        if (gen != _generation) return;
        _error = e;
        _notify();
      },
      onDone: () {
        if (gen != _generation) return;
        _done = true;
        _notify();
      },
      cancelOnError: false,
    );
  }

  void _drainLines() {
    while (true) {
      final nl = _buffer.indexOf(10); // '\n'
      if (nl < 0) break;
      final end = (nl > 0 && _buffer[nl - 1] == 13) ? nl - 1 : nl;
      final line = utf8.decode(_buffer.sublist(0, end), allowMalformed: true);
      _buffer.removeRange(0, nl + 1);
      _lines.add(line);
    }
    if (_lines.isNotEmpty) _notify();
  }

  void _notify() {
    final w = _waiter;
    if (w != null && !w.isCompleted) {
      _waiter = null;
      w.complete();
    }
  }

  Future<String> nextLine(Duration timeout) async {
    while (_lines.isEmpty) {
      if (_error != null) throw _error!;
      if (_done) throw Exception('Conexión SMTP cerrada inesperadamente');
      _waiter = Completer<void>();
      await _waiter!.future.timeout(timeout);
    }
    return _lines.removeFirst();
  }

  Future<SecureSocket> upgradeToTls(
    Socket rawSocket, {
    required String host,
    required Duration timeout,
  }) async {
    // NO llamar a _sub.cancel() antes de SecureSocket.secure():
    // cancelar la suscripción cierra el socket TCP y provoca
    // "HandshakeException: Connection terminated during handshake".
    // SecureSocket.secure() hace _detachRaw() internamente sobre el socket activo.
    _generation++;
    _buffer.clear();
    _lines.clear();
    _error = null;
    _done = false;
    final secure = await SecureSocket.secure(
      rawSocket,
      host: host,
    ).timeout(timeout);
    _attach(secure);
    return secure;
  }

  Future<void> dispose() async {
    _generation++;
    try {
      await _sub.cancel();
    } catch (_) {}
  }
}
