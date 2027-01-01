import 'dart:async';
import 'dart:io';

import '../models/monitoring_models.dart';
import '../models/server_profile.dart';

/// Ejecuta comprobaciones activas HTTP/HTTPS (código esperado, latencia y caducidad TLS)
/// y comprobaciones de puertos TCP.
class HealthCheckService {
  HealthCheckService({this.httpClientFactory});

  final HttpClient Function()? httpClientFactory;

  Future<List<HealthCheckResult>> runAll(
    ServerProfile server,
    List<HealthCheckRule> rules, {
    Set<String> templateRuleIds = const {},
  }) async {
    final active =
        rules.where((r) => r.enabled && r.target.trim().isNotEmpty).toList();
    if (active.isEmpty) return const [];
    return Future.wait(
      active.map(
        (r) => runSingle(
          server,
          r,
          fromTemplate: templateRuleIds.contains(r.id),
        ),
      ),
    );
  }

  Future<HealthCheckResult> runSingle(
    ServerProfile server,
    HealthCheckRule rule, {
    bool fromTemplate = false,
    DateTime? nowOverride,
  }) async {
    final resolved = rule.resolveTarget(server.host);
    if (rule.type == HealthCheckType.tcp) {
      return _runTcp(
        server,
        rule,
        resolved,
        fromTemplate: fromTemplate,
        nowOverride: nowOverride,
      );
    }
    return _runHttp(
      rule,
      resolved,
      fromTemplate: fromTemplate,
      nowOverride: nowOverride,
    );
  }

  Future<HealthCheckResult> _runHttp(
    HealthCheckRule rule,
    String resolvedTarget, {
    required bool fromTemplate,
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();
    final sw = Stopwatch()..start();
    final normalizedUrl = resolvedTarget.contains('://')
        ? resolvedTarget
        : 'https://$resolvedTarget';
    final uri = Uri.tryParse(normalizedUrl);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: resolvedTarget,
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: 0,
        errorMessage: 'URL no válida: $resolvedTarget',
        fromTemplate: fromTemplate,
      );
    }

    final client = httpClientFactory?.call() ?? HttpClient();
    final timeout = Duration(seconds: rule.timeoutSeconds);
    client.connectionTimeout = timeout;

    X509Certificate? badCert;
    client.badCertificateCallback = (cert, host, port) {
      badCert = cert;
      return false;
    };

    try {
      const maxRedirects = 5;
      Uri currentUri = uri;
      int redirects = 0;
      late HttpClientResponse finalRes;

      while (true) {
        final req = await client.getUrl(currentUri).timeout(timeout);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'CucuSys-HealthCheck/2.0');
        final res = await req.close().timeout(timeout);

        final isRedirect = const {301, 302, 303, 307, 308}.contains(res.statusCode);
        final location = res.headers.value(HttpHeaders.locationHeader);

        if (rule.followRedirects && isRedirect && location != null && location.trim().isNotEmpty) {
          await res.drain<void>().timeout(timeout);
          redirects++;
          if (redirects > maxRedirects) {
            sw.stop();
            return HealthCheckResult(
              rule: rule,
              resolvedTarget: normalizedUrl,
              finalUrl: currentUri.toString(),
              redirectCount: redirects,
              checkedAt: now,
              status: MonitorSeverity.critical,
              latencyMs: sw.elapsedMilliseconds,
              statusCode: res.statusCode,
              errorMessage: 'Demasiadas redirecciones (>$maxRedirects)',
              fromTemplate: fromTemplate,
            );
          }
          currentUri = currentUri.resolve(location.trim());
          continue;
        }

        // Consumir/drenar cuerpo para comprobar que la respuesta completa correctamente
        await res.drain<void>().timeout(timeout);
        finalRes = res;
        break;
      }
      sw.stop();

      final cert = finalRes.certificate;
      int? tlsDays;
      DateTime? tlsExpiry;
      if (cert != null) {
        tlsExpiry = cert.endValidity;
        tlsDays = tlsExpiry.difference(now).inDays;
      }

      final status = evaluateHttpOutcome(
        rule: rule,
        statusCode: finalRes.statusCode,
        tlsDaysRemaining: tlsDays,
      );

      return HealthCheckResult(
        rule: rule,
        resolvedTarget: normalizedUrl,
        finalUrl: redirects > 0 ? currentUri.toString() : null,
        redirectCount: redirects,
        checkedAt: now,
        status: status,
        latencyMs: sw.elapsedMilliseconds,
        statusCode: finalRes.statusCode,
        tlsDaysRemaining: tlsDays,
        tlsExpiryDate: tlsExpiry,
        fromTemplate: fromTemplate,
      );
    } on HandshakeException catch (e) {
      sw.stop();
      int? tlsDays;
      DateTime? tlsExpiry;
      String msg = 'Error TLS: ${e.message}';
      if (badCert != null) {
        tlsExpiry = badCert!.endValidity;
        tlsDays = tlsExpiry.difference(now).inDays;
        if (tlsDays <= 0) {
          msg = 'Certificado TLS caducado (${badCert!.subject})';
        } else {
          msg = 'Certificado TLS no confiable (${badCert!.subject})';
        }
      }
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: normalizedUrl,
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: sw.elapsedMilliseconds,
        tlsDaysRemaining: tlsDays,
        tlsExpiryDate: tlsExpiry,
        errorMessage: msg,
        fromTemplate: fromTemplate,
      );
    } on TimeoutException {
      sw.stop();
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: normalizedUrl,
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: sw.elapsedMilliseconds,
        errorMessage: 'Timeout tras ${rule.timeoutSeconds}s',
        fromTemplate: fromTemplate,
      );
    } catch (e) {
      sw.stop();
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: normalizedUrl,
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: sw.elapsedMilliseconds,
        errorMessage: e.toString().replaceFirst('Exception: ', '').trim(),
        fromTemplate: fromTemplate,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HealthCheckResult> _runTcp(
    ServerProfile server,
    HealthCheckRule rule,
    String resolvedTarget, {
    required bool fromTemplate,
    DateTime? nowOverride,
  }) async {
    final now = nowOverride ?? DateTime.now();
    final parsed = parseTcpTarget(resolvedTarget, defaultHost: server.host);
    if (parsed == null) {
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: resolvedTarget,
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: 0,
        errorMessage: 'Destino TCP no válido (usa puerto o host:puerto)',
        fromTemplate: fromTemplate,
      );
    }

    final (host, port) = parsed;
    final sw = Stopwatch()..start();
    final timeout = Duration(seconds: rule.timeoutSeconds);
    Socket? socket;
    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      sw.stop();
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: '$host:$port',
        checkedAt: now,
        status: MonitorSeverity.ok,
        latencyMs: sw.elapsedMilliseconds,
        fromTemplate: fromTemplate,
      );
    } on TimeoutException {
      sw.stop();
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: '$host:$port',
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: sw.elapsedMilliseconds,
        errorMessage: 'Puerto TCP $port sin respuesta (${rule.timeoutSeconds}s)',
        fromTemplate: fromTemplate,
      );
    } catch (e) {
      sw.stop();
      return HealthCheckResult(
        rule: rule,
        resolvedTarget: '$host:$port',
        checkedAt: now,
        status: MonitorSeverity.critical,
        latencyMs: sw.elapsedMilliseconds,
        errorMessage:
            'TCP $host:$port rechazado (${e.toString().replaceFirst('SocketException: ', '').trim()})',
        fromTemplate: fromTemplate,
      );
    } finally {
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }

  /// Evalúa la severidad de una respuesta HTTP/HTTPS según código esperado y días de TLS.
  static MonitorSeverity evaluateHttpOutcome({
    required HealthCheckRule rule,
    required int statusCode,
    int? tlsDaysRemaining,
  }) {
    if (!rule.expectedStatusCodes.contains(statusCode)) {
      return MonitorSeverity.critical;
    }
    if (tlsDaysRemaining != null) {
      if (rule.tlsCriticalDays > 0 &&
          tlsDaysRemaining <= rule.tlsCriticalDays) {
        return MonitorSeverity.critical;
      }
      if (tlsDaysRemaining <= 0) {
        return MonitorSeverity.critical;
      }
      if (rule.tlsWarningDays > 0 && tlsDaysRemaining <= rule.tlsWarningDays) {
        return MonitorSeverity.warning;
      }
    }
    return MonitorSeverity.ok;
  }

  /// Parsea `puerto` (ej. `5432`) o `host:puerto` (ej. `10.0.0.10:25`, `[::1]:443`).
  static (String host, int port)? parseTcpTarget(
    String raw, {
    required String defaultHost,
  }) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;

    final onlyPort = int.tryParse(trimmed);
    if (onlyPort != null && onlyPort >= 1 && onlyPort <= 65535) {
      if (defaultHost.trim().isEmpty) return null;
      return (defaultHost.trim(), onlyPort);
    }

    if (trimmed.startsWith('[')) {
      final close = trimmed.indexOf(']:');
      if (close > 1) {
        final host = trimmed.substring(1, close);
        final port = int.tryParse(trimmed.substring(close + 2));
        if (port != null && port >= 1 && port <= 65535) {
          return (host, port);
        }
      }
      return null;
    }

    final idx = trimmed.lastIndexOf(':');
    if (idx > 0 && idx < trimmed.length - 1) {
      final host = trimmed.substring(0, idx).trim();
      final port = int.tryParse(trimmed.substring(idx + 1).trim());
      if (host.isNotEmpty && port != null && port >= 1 && port <= 65535) {
        return (host, port);
      }
    }
    return null;
  }
}
