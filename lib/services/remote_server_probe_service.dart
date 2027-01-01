import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/app_mode_models.dart';

class RemoteProbeResult {
  const RemoteProbeResult({
    required this.reachable,
    required this.authenticated,
    required this.message,
    this.serverVersion,
    this.role = RemoteServerRole.unknown,
    this.statusCode,
    this.latencyMs,
  });

  final bool reachable;
  final bool authenticated;
  final String message;
  final String? serverVersion;
  final RemoteServerRole role;
  final int? statusCode;
  final int? latencyMs;

  bool get isReady => reachable && authenticated;
}

/// Comprueba la conectividad y validez del token contra una instancia de `cucusys-server`.
class RemoteServerProbeService {
  const RemoteServerProbeService({this.probeOverride});

  final Future<RemoteProbeResult> Function({
    required String serverUrl,
    required String token,
    bool allowInsecureTls,
  })? probeOverride;

  Future<RemoteProbeResult> probeServer({
    required String serverUrl,
    required String token,
    bool allowInsecureTls = false,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    if (probeOverride != null) {
      return probeOverride!(
        serverUrl: serverUrl,
        token: token,
        allowInsecureTls: allowInsecureTls,
      );
    }

    final normalized = RemoteServerProfile.normalizeUrl(serverUrl);
    final baseUri = Uri.tryParse(normalized);
    if (baseUri == null ||
        !baseUri.hasScheme ||
        (baseUri.scheme != 'http' && baseUri.scheme != 'https') ||
        baseUri.host.isEmpty) {
      return const RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message:
            'URL no válida. Usa el formato https://noc.tudominio.es o http://127.0.0.1:8790.',
      );
    }

    final cleanToken = token.trim();
    if (cleanToken.isEmpty) {
      return const RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message: 'Introduce un token de acceso (monitor o admin).',
      );
    }

    final client = HttpClient()..connectionTimeout = timeout;
    if (allowInsecureTls) {
      client.badCertificateCallback = (_, _, _) => true;
    }

    final sw = Stopwatch()..start();
    try {
      // 1. Verificar autenticación y rol en /api/v1/auth/me (o fallback /api/v1/health)
      final authUri = Uri.parse('$normalized/api/v1/auth/me');
      final req = await client.getUrl(authUri).timeout(timeout);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $cleanToken');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      sw.stop();

      if (res.statusCode == 200) {
        String? version;
        RemoteServerRole role = RemoteServerRole.unknown;
        try {
          final decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic>) {
            version = decoded['version'] as String?;
            role = RemoteServerRole.fromWire(decoded['role'] as String?);
          }
        } catch (_) {}
        final verLabel =
            (version != null && version.isNotEmpty) ? ' v$version' : '';
        return RemoteProbeResult(
          reachable: true,
          authenticated: true,
          serverVersion: version,
          role: role,
          statusCode: 200,
          latencyMs: sw.elapsedMilliseconds,
          message:
              'Conectado a cucusys-server$verLabel (${role.label}) en ${sw.elapsedMilliseconds} ms.',
        );
      }

      if (res.statusCode == 401 || res.statusCode == 403) {
        return RemoteProbeResult(
          reachable: true,
          authenticated: false,
          statusCode: res.statusCode,
          latencyMs: sw.elapsedMilliseconds,
          message:
              'El servidor respondió (HTTP ${res.statusCode}), pero el token no es válido o ha sido revocado.',
        );
      }

      return RemoteProbeResult(
        reachable: true,
        authenticated: false,
        statusCode: res.statusCode,
        latencyMs: sw.elapsedMilliseconds,
        message:
            'El servidor respondió con HTTP ${res.statusCode}. Verifica que la URL apunte a una instancia de cucusys-server.',
      );
    } on TimeoutException {
      return RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message:
            'Tiempo de espera agotado al conectar con $normalized. Comprueba que cucusys-server esté activo y accesible.',
      );
    } on HandshakeException catch (e) {
      return RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message:
            'Error de certificado TLS: ${e.message}. Si usas un certificado autofirmado, activa la opción correspondiente.',
      );
    } on SocketException catch (e) {
      return RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message:
            'No se pudo conectar con $normalized (${e.message}). Asegúrate de haber instalado y arrancado cucusys-server en el servidor Linux.',
      );
    } catch (e) {
      return RemoteProbeResult(
        reachable: false,
        authenticated: false,
        message: 'Error al probar conexión: $e',
      );
    } finally {
      client.close(force: true);
    }
  }
}
