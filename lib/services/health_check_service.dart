import 'dart:async';
import 'dart:io';

import '../models/monitoring_models.dart';
import '../models/server_profile.dart';

/// Ejecuta comprobaciones activas HTTP/HTTPS (código esperado, latencia y caducidad TLS)
/// y comprobaciones de puertos TCP.
class HealthCheckService {
  HealthCheckService({this.httpClientFactory});

  final HttpClient Function()? httpClientFactory;

  static const int _maxConcurrentChecks = 6;
  static const int _maxDrainBytes = 64 * 1024;

  Future<List<HealthCheckResult>> runAll(
    ServerProfile server,
    List<HealthCheckRule> rules, {
    Set<String> templateRuleIds = const {},
  }) async {
    final active =
        rules.where((r) => r.enabled && r.target.trim().isNotEmpty).toList();
    if (active.isEmpty) return const [];
    final results = <HealthCheckResult>[];
    for (var i = 0; i < active.length; i += _maxConcurrentChecks) {
      final batch = active.sublist(
        i,
        (i + _maxConcurrentChecks) > active.length
            ? active.length
            : i + _maxConcurrentChecks,
      );
      final batchResults = await Future.wait(
        batch.map(
          (r) => runSingle(
            server,
            r,
            fromTemplate: templateRuleIds.contains(r.id),
          ),
        ),
      );
      results.addAll(batchResults);
    }
    return results;
  }

  /// Drena hasta [maxBytes] del cuerpo HTTP y cancela la suscripción para evitar
  /// descargar streams infinitos o archivos grandes durante un healthcheck.
  Future<void> _drainBounded(
    HttpClientResponse res, {
    required Duration timeout,
  }) async {
    final completer = Completer<void>();
    var received = 0;
    late final StreamSubscription<List<int>> sub;
    sub = res.listen(
      (chunk) {
        received += chunk.length;
        if (received >= _maxDrainBytes && !completer.isCompleted) {
          unawaited(sub.cancel());
          completer.complete();
        }
      },
      onDone: () {
        if (!completer.isCompleted) completer.complete();
      },
      onError: (Object err, StackTrace st) {
        if (!completer.isCompleted) completer.completeError(err, st);
      },
      cancelOnError: true,
    );
    try {
      await completer.future.timeout(timeout);
    } on TimeoutException {
      unawaited(sub.cancel());
      rethrow;
    }
  }

  static int computeTlsDaysRemaining(DateTime expiry, DateTime now) {
    final diff = expiry.difference(now);
    if (diff.isNegative) {
      // Ya caducado: siempre devolver <= -1 (evita que -5h se trunque a 0)
      return diff.inDays < 0 ? diff.inDays : -1;
    }
    // Aún vigente pero <24h -> devolver 1d para no etiquetarlo falsamente como caducado
    return diff.inDays == 0 ? 1 : diff.inDays;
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
    final deadline = DateTime.now().add(timeout);
    client.connectionTimeout = timeout;

    Duration remaining() {
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw TimeoutException('Timeout tras ${rule.timeoutSeconds}s', timeout);
      }
      return left;
    }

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
      X509Certificate? earliestCert;

      void trackCert(X509Certificate? cert) {
        if (cert == null) return;
        if (earliestCert == null ||
            cert.endValidity.isBefore(earliestCert!.endValidity)) {
          earliestCert = cert;
        }
      }

      while (true) {
        final req = await client.getUrl(currentUri).timeout(remaining());
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, 'CucuSys-HealthCheck/2.0');
        final res = await req.close().timeout(remaining());
        trackCert(res.certificate);

        final isRedirect = const {301, 302, 303, 307, 308}.contains(res.statusCode);
        final location = res.headers.value(HttpHeaders.locationHeader);

        if (rule.followRedirects && isRedirect && location != null && location.trim().isNotEmpty) {
          await _drainBounded(res, timeout: remaining());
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

        // Consumir hasta 64 KB para comprobar que la respuesta completa correctamente
        await _drainBounded(res, timeout: remaining());
        finalRes = res;
        break;
      }
      sw.stop();

      final cert = earliestCert ?? finalRes.certificate;
      int? tlsDays;
      DateTime? tlsExpiry;
      if (cert != null) {
        tlsExpiry = cert.endValidity;
        tlsDays = computeTlsDaysRemaining(tlsExpiry, now);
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
        tlsDays = computeTlsDaysRemaining(tlsExpiry, now);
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
