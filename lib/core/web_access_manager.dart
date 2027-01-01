import 'dart:io';

import 'ip_access_control.dart';

typedef HelperCommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

class WebDomainConfigResult {
  const WebDomainConfigResult({
    required this.ok,
    required this.domain,
    required this.httpsEnabled,
    required this.url,
    required this.output,
    this.error,
  });

  final bool ok;
  final String domain;
  final bool httpsEnabled;
  final String url;
  final String output;
  final String? error;

  Map<String, dynamic> toJson() => {
        'ok': ok,
        'domain': domain,
        'httpsEnabled': httpsEnabled,
        'url': url,
        'output': output,
        if (error != null) 'error': error,
      };
}

class WebDomainStatus {
  const WebDomainStatus({
    this.domain,
    this.httpsEnabled = false,
    this.helperAvailable = false,
  });

  final String? domain;
  final bool httpsEnabled;
  final bool helperAvailable;

  String? get url {
    if (domain == null || domain!.isEmpty) return null;
    return httpsEnabled ? 'https://$domain' : 'http://$domain';
  }
}

/// Gestor seguro de configuración de dominio, proxy inverso Nginx, certificado
/// Let's Encrypt y filtro por IP desde `cucusys-server` mediante helper restringido.
class WebAccessManager {
  WebAccessManager({
    this.helperPath = defaultHelperPath,
    this.nginxVhostPath = defaultNginxVhostPath,
    this.envFilePath = defaultEnvFilePath,
    HelperCommandRunner? commandRunner,
    bool? helperAvailableOverride,
  })  : _runProcess = commandRunner ?? Process.run,
        _helperAvailableOverride = helperAvailableOverride;

  static const String defaultHelperPath =
      '/usr/lib/cucusys-server/cucusys-web-domain-helper';
  static const String defaultNginxVhostPath =
      '/etc/nginx/sites-available/cucusys-server.conf';
  static const String defaultEnvFilePath = '/etc/cucusys-server.env';

  final String helperPath;
  final String nginxVhostPath;
  final String envFilePath;
  final HelperCommandRunner _runProcess;
  final bool? _helperAvailableOverride;

  static final RegExp _domainRegex = RegExp(
    r'^[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(?:\.[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)+$',
  );

  static final RegExp _emailRegex = RegExp(
    r'^[a-zA-Z0-9._%+-]+@[a-zA-Z0-9.-]+\.[a-zA-Z]{2,}$',
  );

  static bool isValidDomain(String raw) {
    final clean = normalizeDomain(raw);
    if (clean.isEmpty || clean.length > 253) return false;
    return _domainRegex.hasMatch(clean);
  }

  static String normalizeDomain(String raw) {
    var v = raw.trim().toLowerCase();
    v = v.replaceFirst(RegExp(r'^https?://'), '');
    final slash = v.indexOf('/');
    if (slash >= 0) v = v.substring(0, slash);
    final colon = v.indexOf(':');
    if (colon >= 0) v = v.substring(0, colon);
    while (v.endsWith('.')) {
      v = v.substring(0, v.length - 1);
    }
    return v;
  }

  static bool isValidEmail(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return true;
    if (clean.length > 254) return false;
    return _emailRegex.hasMatch(clean);
  }

  bool get isHelperAvailable =>
      _helperAvailableOverride ?? File(helperPath).existsSync();

  /// Lee el estado actual del vhost Nginx si existe (solo lectura).
  Future<WebDomainStatus> readStatus() async {
    final helperOk = isHelperAvailable;
    final vhostFile = File(nginxVhostPath);
    if (!await vhostFile.exists()) {
      return WebDomainStatus(helperAvailable: helperOk);
    }
    try {
      final content = await vhostFile.readAsString();
      final domainMatch =
          RegExp(r'server_name\s+([^;\s]+)\s*;').firstMatch(content);
      final domain = domainMatch?.group(1)?.trim();
      final hasSsl = content.contains('ssl_certificate') ||
          content.contains('listen 443');
      return WebDomainStatus(
        domain: (domain != null && domain != '_' && isValidDomain(domain))
            ? domain
            : null,
        httpsEnabled: hasSsl,
        helperAvailable: helperOk,
      );
    } catch (_) {
      return WebDomainStatus(helperAvailable: helperOk);
    }
  }

  /// Configura el dominio/subdominio en Nginx y solicita el certificado TLS Let's Encrypt.
  Future<WebDomainConfigResult> configureDomain({
    required String rawDomain,
    required int backendPort,
    String email = '',
    bool enableSsl = true,
  }) async {
    final domain = normalizeDomain(rawDomain);
    if (!isValidDomain(domain)) {
      throw FormatException(
        'Dominio o subdominio inválido: "$rawDomain". Usa un nombre válido como cucusys.ejemplo.es.',
      );
    }
    final cleanEmail = email.trim();
    if (!isValidEmail(cleanEmail)) {
      throw FormatException('Correo electrónico inválido: "$cleanEmail".');
    }
    if (backendPort < 1 || backendPort > 65535) {
      throw FormatException('Puerto backend inválido: $backendPort');
    }
    if (!isHelperAvailable) {
      return WebDomainConfigResult(
        ok: false,
        domain: domain,
        httpsEnabled: false,
        url: 'http://$domain',
        output: '',
        error:
            'El helper de configuración de dominio ($helperPath) no está instalado en este equipo. '
            'Instala cucusys-server mediante el paquete .deb o install.sh --server.',
      );
    }

    final helperArgs = <String>[
      'configure-domain',
      '--domain',
      domain,
      '--port',
      '$backendPort',
      if (cleanEmail.isNotEmpty) ...['--email', cleanEmail],
      if (!enableSsl) '--no-ssl',
    ];

    final res = await _runHelper(helperArgs);
    final out = '${res.stdout ?? ''}\n${res.stderr ?? ''}'.trim();
    final sslOk = out.contains('SSL_STATUS:enabled');
    final nginxOk = res.exitCode == 0 || out.contains('NGINX_STATUS:ok');
    final finalUrl = sslOk ? 'https://$domain' : 'http://$domain';

    return WebDomainConfigResult(
      ok: nginxOk,
      domain: domain,
      httpsEnabled: sslOk,
      url: finalUrl,
      output: out,
      error: res.exitCode == 0
          ? null
          : (nginxOk
              ? 'Nginx configurado, pero Certbot no pudo emitir el certificado TLS todavía (revisa el DNS y puertos 80/443).'
              : 'Error ejecutando el helper de dominio (código ${res.exitCode}).'),
    );
  }

  /// Persiste `CUCUSYS_ALLOW_IPS` y `CUCUSYS_TRUSTED_PROXIES` en `/etc/cucusys-server.env`.
  Future<({bool persisted, String? warning})> persistIpFilter({
    required String allowIps,
    required String trustedProxies,
  }) async {
    // Validar formato estricto antes de tocar nada
    IpAccessControl.fromStrings(
      allowedCidrs: allowIps.trim().isEmpty ? const [] : [allowIps.trim()],
      trustedProxies: trustedProxies.trim().isEmpty ||
              trustedProxies.trim().toLowerCase() == 'none'
          ? const []
          : [trustedProxies.trim()],
    );

    if (!isHelperAvailable) {
      return (
        persisted: false,
        warning:
            'Filtro aplicado en memoria, pero el helper ($helperPath) no está disponible para persistirlo en $envFilePath.',
      );
    }

    final res = await _runHelper([
      'set-ip-filter',
      '--allow-ips',
      allowIps.trim(),
      '--trusted-proxies',
      trustedProxies.trim(),
    ]);
    if (res.exitCode == 0) {
      return (persisted: true, warning: null);
    }
    return (
      persisted: false,
      warning:
          'Filtro aplicado en memoria, pero no se pudo guardar en $envFilePath: ${res.stderr}'.trim(),
    );
  }

  Future<ProcessResult> _runHelper(List<String> helperArgs) async {
    if (_helperAvailableOverride != null) {
      return _runProcess(helperPath, helperArgs);
    }
    // Si ya somos root, ejecutar directo; si somos usuario cucusys, usar sudo no interactivo
    final whoami = Platform.environment['USER'] ?? '';
    if (whoami == 'root') {
      return _runProcess(helperPath, helperArgs);
    }
    return _runProcess('sudo', ['-n', helperPath, ...helperArgs]);
  }
}
