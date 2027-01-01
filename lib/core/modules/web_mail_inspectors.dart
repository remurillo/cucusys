import 'dart:convert';

import '../../models/server_profile.dart';
import '../../services/ssh_executor.dart';
import '../module_types.dart';

// ─────────────────────────────── NGINX ───────────────────────────────

class NginxData {
  const NginxData({
    required this.active,
    required this.version,
    required this.configValid,
    required this.configMessage,
    required this.enabledSites,
    required this.availableSites,
    required this.hasSitesDirs,
  });

  final bool active;
  final String version;
  final bool configValid;
  final String configMessage;
  final List<String> enabledSites;
  final List<String> availableSites;
  final bool hasSitesDirs;

  Map<String, dynamic> toJson() => {
        'active': active,
        'version': version,
        'configValid': configValid,
        'configMessage': configMessage,
        'enabledSites': enabledSites,
        'availableSites': availableSites,
        'hasSitesDirs': hasSitesDirs,
      };

  factory NginxData.fromJson(Map<String, dynamic> json) => NginxData(
        active: (json['active'] as bool?) ?? false,
        version: (json['version'] as String?) ?? '',
        configValid: (json['configValid'] as bool?) ?? true,
        configMessage: (json['configMessage'] as String?) ?? '',
        enabledSites: (json['enabledSites'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        availableSites: (json['availableSites'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        hasSitesDirs: (json['hasSitesDirs'] as bool?) ?? false,
      );
}

class NginxInspector extends CoreModuleInspector {
  const NginxInspector();

  @override
  String get id => 'nginx';
  @override
  String get name => 'Nginx';
  @override
  String get category => 'Web';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v nginx >/dev/null 2>&1; then
  echo "NOT_FOUND"
  exit 0
fi
ACTIVE_STATE=$(systemctl is-active nginx 2>/dev/null || echo inactive)
ENABLED_STATE=$(systemctl is-enabled nginx 2>/dev/null || echo disabled)
if [ "$ACTIVE_STATE" != "active" ] && [ "$ENABLED_STATE" != "enabled" ] && [ "$ENABLED_STATE" != "enabled-runtime" ]; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:1"
echo "VERSION:$(nginx -v 2>&1 | head -n 1)"
echo "ACTIVE:$ACTIVE_STATE"
CFG=$(nginx -t 2>&1); RC=$?
echo "CFG_RC:$RC"
echo "CFG_MSG:$(echo "$CFG" | tr '\n' ' ')"
if [ -d /etc/nginx/sites-available ] && [ -d /etc/nginx/sites-enabled ]; then
  echo "SITES_DIRS:1"
  {
    ls -1 /etc/nginx/sites-enabled 2>/dev/null || true
    if [ -d /etc/nginx/conf.d ]; then
      ls -1 /etc/nginx/conf.d/*.conf 2>/dev/null | xargs -r -n1 basename 2>/dev/null || true
    fi
  } | sort -u | sed 's/^/ENABLED:/'
  ls -1 /etc/nginx/sites-available 2>/dev/null | sed 's/^/AVAILABLE:/'
elif [ -d /etc/nginx/conf.d ]; then
  echo "SITES_DIRS:0"
  ls -1 /etc/nginx/conf.d/*.conf 2>/dev/null | xargs -r -n1 basename 2>/dev/null | sed 's/^/ENABLED:/'
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('FOUND:1')) {
      return ModuleInspectionResult.notDetected('nginx');
    }

    bool active = false;
    String version = '';
    bool configValid = true;
    String configMessage = '';
    bool hasSitesDirs = false;
    final enabled = <String>[];
    final available = <String>[];

    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('VERSION:')) {
        version = line.substring(8).trim();
      } else if (line.startsWith('ACTIVE:')) {
        active = line.substring(7).trim() == 'active';
      } else if (line.startsWith('CFG_RC:')) {
        configValid = line.substring(7).trim() == '0';
      } else if (line.startsWith('CFG_MSG:')) {
        configMessage = line.substring(8).trim();
      } else if (line.startsWith('SITES_DIRS:')) {
        hasSitesDirs = line.substring(11).trim() == '1';
      } else if (line.startsWith('ENABLED:')) {
        final s = line.substring(8).trim();
        if (s.isNotEmpty) enabled.add(s);
      } else if (line.startsWith('AVAILABLE:')) {
        final s = line.substring(10).trim();
        if (s.isNotEmpty) available.add(s);
      }
    }

    final alerts = <ModuleAlert>[];
    if (!active) {
      alerts.add(
        const ModuleAlert(
          key: 'service_down',
          message: 'Nginx está detenido',
          isCritical: true,
        ),
      );
    }
    if (!configValid) {
      alerts.add(
        const ModuleAlert(
          key: 'config_error',
          message: 'Error de sintaxis en nginx -t',
          isCritical: true,
        ),
      );
    }

    final health = !active || !configValid
        ? ModuleHealth.critical
        : ModuleHealth.healthy;

    return ModuleInspectionResult(
      moduleId: 'nginx',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: active
          ? '${enabled.length} sitio(s) · Config ${configValid ? "OK" : "ERROR"}'
          : 'Detenido',
      alerts: alerts,
      data: NginxData(
        active: active,
        version: version,
        configValid: configValid,
        configMessage: configMessage,
        enabledSites: enabled,
        availableSites: available,
        hasSitesDirs: hasSitesDirs,
      ),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is NginxData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? NginxData.fromJson(raw) : null;
}

// ─────────────────────────────── APACHE ───────────────────────────────

class ApacheData {
  const ApacheData({
    required this.serviceName,
    required this.active,
    required this.version,
    required this.configValid,
    required this.configMessage,
    required this.enabledSites,
    required this.availableSites,
    required this.hasA2Tools,
  });

  final String serviceName;
  final bool active;
  final String version;
  final bool configValid;
  final String configMessage;
  final List<String> enabledSites;
  final List<String> availableSites;
  final bool hasA2Tools;

  Map<String, dynamic> toJson() => {
        'serviceName': serviceName,
        'active': active,
        'version': version,
        'configValid': configValid,
        'configMessage': configMessage,
        'enabledSites': enabledSites,
        'availableSites': availableSites,
        'hasA2Tools': hasA2Tools,
      };

  factory ApacheData.fromJson(Map<String, dynamic> json) => ApacheData(
        serviceName: (json['serviceName'] as String?) ?? 'apache2',
        active: (json['active'] as bool?) ?? false,
        version: (json['version'] as String?) ?? '',
        configValid: (json['configValid'] as bool?) ?? true,
        configMessage: (json['configMessage'] as String?) ?? '',
        enabledSites: (json['enabledSites'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        availableSites: (json['availableSites'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        hasA2Tools: (json['hasA2Tools'] as bool?) ?? false,
      );
}

class ApacheInspector extends CoreModuleInspector {
  const ApacheInspector();

  @override
  String get id => 'apache';
  @override
  String get name => 'Apache HTTP';
  @override
  String get category => 'Web';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v apache2ctl >/dev/null 2>&1 && ! command -v httpd >/dev/null 2>&1; then
  echo "NOT_FOUND"
  exit 0
fi
SVC="apache2"
systemctl list-unit-files httpd.service 2>/dev/null | grep -q httpd && SVC="httpd"
ACTIVE_STATE=$(systemctl is-active "$SVC" 2>/dev/null || echo inactive)
ENABLED_STATE=$(systemctl is-enabled "$SVC" 2>/dev/null || echo disabled)
if [ "$ACTIVE_STATE" != "active" ] && [ "$ENABLED_STATE" != "enabled" ] && [ "$ENABLED_STATE" != "enabled-runtime" ]; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:$SVC"
if command -v apache2ctl >/dev/null 2>&1; then
  echo "VERSION:$(apache2ctl -v 2>&1 | head -n 1)"
  CFG=$(apache2ctl -t 2>&1); RC=$?
else
  echo "VERSION:$(httpd -v 2>&1 | head -n 1)"
  CFG=$(httpd -t 2>&1); RC=$?
fi
echo "ACTIVE:$ACTIVE_STATE"
echo "CFG_RC:$RC"
echo "CFG_MSG:$(echo "$CFG" | tr '\n' ' ')"
if command -v a2ensite >/dev/null 2>&1 && [ -d /etc/apache2/sites-available ]; then
  echo "A2TOOLS:1"
  ls -1 /etc/apache2/sites-enabled 2>/dev/null | sed 's/^/ENABLED:/'
  ls -1 /etc/apache2/sites-available 2>/dev/null | sed 's/^/AVAILABLE:/'
elif [ -d /etc/httpd/conf.d ]; then
  echo "A2TOOLS:0"
  ls -1 /etc/httpd/conf.d/*.conf 2>/dev/null | xargs -r -n1 basename 2>/dev/null | grep -vE '^(welcome|autoindex|userdir|ssl)\.conf$' | sed 's/^/ENABLED:/'
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    String? serviceName;
    bool active = false;
    String version = '';
    bool configValid = true;
    String configMessage = '';
    bool hasA2Tools = false;
    final enabled = <String>[];
    final available = <String>[];

    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('FOUND:')) {
        serviceName = line.substring(6).trim();
      } else if (line.startsWith('VERSION:')) {
        version = line.substring(8).trim();
      } else if (line.startsWith('ACTIVE:')) {
        active = line.substring(7).trim() == 'active';
      } else if (line.startsWith('CFG_RC:')) {
        configValid = line.substring(7).trim() == '0';
      } else if (line.startsWith('CFG_MSG:')) {
        configMessage = line.substring(8).trim();
      } else if (line.startsWith('A2TOOLS:')) {
        hasA2Tools = line.substring(8).trim() == '1';
      } else if (line.startsWith('ENABLED:')) {
        final s = line.substring(8).trim();
        if (s.isNotEmpty) enabled.add(s);
      } else if (line.startsWith('AVAILABLE:')) {
        final s = line.substring(10).trim();
        if (s.isNotEmpty) available.add(s);
      }
    }

    if (serviceName == null || serviceName.isEmpty) {
      return ModuleInspectionResult.notDetected('apache');
    }

    final alerts = <ModuleAlert>[];
    if (!active) {
      alerts.add(
        ModuleAlert(
          key: 'service_down',
          message: 'Apache ($serviceName) está detenido',
          isCritical: true,
        ),
      );
    }
    if (!configValid) {
      alerts.add(
        const ModuleAlert(
          key: 'config_error',
          message: 'Error de sintaxis en Apache',
          isCritical: true,
        ),
      );
    }

    return ModuleInspectionResult(
      moduleId: 'apache',
      detected: true,
      collectedAt: DateTime.now(),
      health: !active || !configValid
          ? ModuleHealth.critical
          : ModuleHealth.healthy,
      summary: active
          ? '${enabled.length} vhost(s) · Config ${configValid ? "OK" : "ERROR"}'
          : 'Detenido',
      alerts: alerts,
      data: ApacheData(
        serviceName: serviceName,
        active: active,
        version: version,
        configValid: configValid,
        configMessage: configMessage,
        enabledSites: enabled,
        availableSites: available,
        hasA2Tools: hasA2Tools,
      ),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is ApacheData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? ApacheData.fromJson(raw) : null;
}

// ─────────────────────────────── LET'S ENCRYPT ───────────────────────────────

class LetsEncryptCert {
  const LetsEncryptCert({
    required this.name,
    required this.domains,
    required this.expiryRaw,
    required this.daysRemaining,
    required this.isValid,
  });

  final String name;
  final List<String> domains;
  final String expiryRaw;
  final int daysRemaining;
  final bool isValid;

  Map<String, dynamic> toJson() => {
        'name': name,
        'domains': domains,
        'expiryRaw': expiryRaw,
        'daysRemaining': daysRemaining,
        'isValid': isValid,
      };

  factory LetsEncryptCert.fromJson(Map<String, dynamic> json) =>
      LetsEncryptCert(
        name: (json['name'] as String?) ?? '',
        domains: (json['domains'] as List<dynamic>? ?? const [])
            .map((e) => e.toString())
            .toList(),
        expiryRaw: (json['expiryRaw'] as String?) ?? '',
        daysRemaining: (json['daysRemaining'] as num?)?.toInt() ?? 0,
        isValid: (json['isValid'] as bool?) ?? false,
      );
}

class LetsEncryptData {
  const LetsEncryptData({
    required this.certbotAvailable,
    required this.timerActive,
    required this.certificates,
  });

  final bool certbotAvailable;
  final bool timerActive;
  final List<LetsEncryptCert> certificates;

  Map<String, dynamic> toJson() => {
        'certbotAvailable': certbotAvailable,
        'timerActive': timerActive,
        'certificates': certificates.map((c) => c.toJson()).toList(),
      };

  factory LetsEncryptData.fromJson(Map<String, dynamic> json) =>
      LetsEncryptData(
        certbotAvailable: (json['certbotAvailable'] as bool?) ?? false,
        timerActive: (json['timerActive'] as bool?) ?? false,
        certificates: (json['certificates'] as List<dynamic>? ?? const [])
            .whereType<Map<String, dynamic>>()
            .map(LetsEncryptCert.fromJson)
            .toList(),
      );
}

class LetsEncryptInspector extends CoreModuleInspector {
  const LetsEncryptInspector();

  @override
  String get id => 'letsencrypt';
  @override
  String get name => "Let's Encrypt (SSL/TLS)";
  @override
  String get category => 'Seguridad / SSL';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
export PATH="$PATH:/snap/bin:/usr/local/bin"
if ! command -v certbot >/dev/null 2>&1 && [ ! -d /etc/letsencrypt/live ]; then
  echo "NOT_FOUND"
  exit 0
fi
echo "FOUND:1"
TIMER="inactive"
if systemctl is-active --quiet certbot.timer 2>/dev/null || \
   systemctl is-active --quiet snap.certbot.renew.timer 2>/dev/null || \
   systemctl is-active --quiet certbot-renew.timer 2>/dev/null || \
   [ -f /etc/cron.d/certbot ]; then
  TIMER="active"
fi
if command -v certbot >/dev/null 2>&1; then
  echo "CERTBOT:1"
  echo "TIMER:$TIMER"
  echo "===CERTS==="
  certbot certificates 2>/dev/null || true
else
  echo "CERTBOT:0"
  echo "TIMER:$TIMER"
fi
if [ -d /etc/letsencrypt/live ] && command -v openssl >/dev/null 2>&1; then
  echo "===OPENSSL_CERTS==="
  NOW_S=$(date +%s)
  for d in /etc/letsencrypt/live/*/; do
    [ -r "${d}fullchain.pem" ] || continue
    NAME=$(basename "$d")
    END_STR=$(openssl x509 -in "${d}fullchain.pem" -noout -enddate 2>/dev/null | sed 's/^notAfter=//')
    [ -z "$END_STR" ] && continue
    END_S=$(date -d "$END_STR" +%s 2>/dev/null || echo 0)
    DAYS=$(( (END_S - NOW_S) / 86400 ))
    VALID=1
    [ "$END_S" -le "$NOW_S" ] && VALID=0
    DOMS=$(openssl x509 -in "${d}fullchain.pem" -noout -ext subjectAltName 2>/dev/null | grep -oE 'DNS:[^, ]+' | sed 's/^DNS://' | tr '\n' ' ' | sed 's/[[:space:]]*$//')
    [ -z "$DOMS" ] && DOMS="$NAME"
    echo "OSSL|$NAME|$END_STR|$DAYS|$VALID|$DOMS"
  done
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    if (!output.contains('FOUND:1')) {
      return ModuleInspectionResult.notDetected('letsencrypt');
    }

    bool certbotAvailable = false;
    bool timerActive = false;
    final certs = <LetsEncryptCert>[];

    String? currentName;
    List<String> currentDomains = const [];
    String currentExpiry = '';
    int currentDays = 0;
    bool currentValid = true;

    void flush() {
      if (currentName == null) return;
      certs.add(
        LetsEncryptCert(
          name: currentName!,
          domains: currentDomains,
          expiryRaw: currentExpiry,
          daysRemaining: currentDays,
          isValid: currentValid,
        ),
      );
      currentName = null;
      currentDomains = const [];
      currentExpiry = '';
      currentDays = 0;
      currentValid = true;
    }

    for (final raw in const LineSplitter().convert(output)) {
      final line = raw.trim();
      if (line.startsWith('CERTBOT:')) {
        certbotAvailable = line.substring(8).trim() == '1';
      } else if (line.startsWith('TIMER:')) {
        timerActive = line.substring(6).trim() == 'active';
      } else if (line.startsWith('Certificate Name:')) {
        flush();
        currentName = line.substring('Certificate Name:'.length).trim();
      } else if (line.startsWith('Domains:')) {
        currentDomains = line
            .substring('Domains:'.length)
            .trim()
            .split(RegExp(r'\s+'))
            .where((e) => e.isNotEmpty)
            .toList();
      } else if (line.startsWith('Expiry Date:')) {
        final rest = line.substring('Expiry Date:'.length).trim();
        currentExpiry = rest.split('(').first.trim();
        final validMatch = RegExp(r'VALID:\s*(\d+)\s*days?').firstMatch(rest);
        if (validMatch != null) {
          currentDays = int.tryParse(validMatch.group(1)!) ?? 0;
          currentValid = true;
        } else if (rest.toUpperCase().contains('INVALID') ||
            rest.toUpperCase().contains('EXPIRED')) {
          currentDays = 0;
          currentValid = false;
        }
      } else if (line.startsWith('OSSL|')) {
        flush();
        final parts = line.split('|');
        if (parts.length >= 6) {
          final name = parts[1].trim();
          if (name.isNotEmpty && !certs.any((c) => c.name == name)) {
            final expiryRaw = parts[2].trim();
            final days = int.tryParse(parts[3].trim()) ?? 0;
            final valid = parts[4].trim() == '1';
            final doms = parts[5]
                .trim()
                .split(RegExp(r'\s+'))
                .where((e) => e.isNotEmpty)
                .toList();
            certs.add(
              LetsEncryptCert(
                name: name,
                domains: doms.isNotEmpty ? doms : [name],
                expiryRaw: expiryRaw,
                daysRemaining: valid ? days : (days <= 0 ? days : 0),
                isValid: valid,
              ),
            );
          }
        }
      }
    }
    flush();

    final alerts = <ModuleAlert>[];
    ModuleHealth health = ModuleHealth.healthy;

    for (final c in certs) {
      if (!c.isValid || c.daysRemaining <= 7) {
        health = ModuleHealth.critical;
        alerts.add(
          ModuleAlert(
            key: 'cert:${c.name}',
            message: !c.isValid
                ? 'Certificado SSL "${c.name}" CADUCADO'
                : 'Certificado SSL "${c.name}" caduca en ${c.daysRemaining}d',
            isCritical: true,
          ),
        );
      } else if (c.daysRemaining <= 20) {
        if (health != ModuleHealth.critical) health = ModuleHealth.warning;
        alerts.add(
          ModuleAlert(
            key: 'cert:${c.name}',
            message:
                'Certificado SSL "${c.name}" próximo a caducar (${c.daysRemaining}d)',
            isCritical: false,
          ),
        );
      }
    }

    final minDays = certs.isEmpty
        ? null
        : certs.map((c) => c.daysRemaining).reduce((a, b) => a < b ? a : b);

    return ModuleInspectionResult(
      moduleId: 'letsencrypt',
      detected: true,
      collectedAt: DateTime.now(),
      health: certs.isEmpty ? ModuleHealth.unknown : health,
      summary: certs.isEmpty
          ? 'Certbot instalado (0 certs)'
          : '${certs.length} cert(s) · mín. ${minDays}d',
      alerts: alerts,
      data: LetsEncryptData(
        certbotAvailable: certbotAvailable,
        timerActive: timerActive,
        certificates: certs,
      ),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is LetsEncryptData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? LetsEncryptData.fromJson(raw) : null;
}

// ─────────────────────────────── MAIL ───────────────────────────────

class MailServerData {
  const MailServerData({
    required this.stackName,
    required this.services,
    required this.queueCount,
    required this.vmailUsage,
  });

  final String stackName;
  final Map<String, String> services;
  final int queueCount;
  final String? vmailUsage;

  Map<String, dynamic> toJson() => {
        'stackName': stackName,
        'services': services,
        'queueCount': queueCount,
        if (vmailUsage != null) 'vmailUsage': vmailUsage,
      };

  factory MailServerData.fromJson(Map<String, dynamic> json) => MailServerData(
        stackName: (json['stackName'] as String?) ?? 'Postfix / Mail',
        services: (json['services'] as Map<String, dynamic>? ?? const {})
            .map((k, v) => MapEntry(k, v.toString())),
        queueCount: (json['queueCount'] as num?)?.toInt() ?? 0,
        vmailUsage: json['vmailUsage'] as String?,
      );
}

class MailInspector extends CoreModuleInspector {
  const MailInspector();

  @override
  String get id => 'mail';
  @override
  String get name => 'Servidor de Correo';
  @override
  String get category => 'Correo';

  @override
  Future<ModuleInspectionResult> inspect(
    ServerProfile server,
    SshExecutor ssh,
  ) async {
    const script = r'''
if ! command -v postqueue >/dev/null 2>&1 && [ ! -d /var/vmail ] && ! systemctl list-unit-files postfix.service 2>/dev/null | grep -q postfix; then
  echo "NOT_FOUND"
  exit 0
fi
STACK="Postfix / Mail"
echo "FOUND:$STACK"
for s in postfix dovecot amavis rspamd opendkim clamav-daemon; do
  if systemctl list-unit-files "${s}.service" 2>/dev/null | grep -q "$s"; then
    ACT=$(systemctl is-active "$s" 2>/dev/null || echo inactive)
    ENA=$(systemctl is-enabled "$s" 2>/dev/null || echo disabled)
    if [ "$ACT" = "active" ] || [ "$ENA" = "enabled" ] || [ "$ENA" = "enabled-runtime" ]; then
      echo "SVC:$s:$ACT"
    fi
  fi
done
QCOUNT=$(mailq 2>/dev/null | grep -c '^[A-Za-z0-9]\{8,\}' || true)
echo "QUEUE:$QCOUNT"
if [ -d /var/vmail ]; then
  echo "VMAIL:$(du -sh /var/vmail 2>/dev/null | awk '{print $1}')"
fi
''';
    final res = await ssh.runCommand(server, script, withSudo: true);
    return parseOutput(res.stdout);
  }

  static ModuleInspectionResult parseOutput(String output) {
    String? stack;
    final services = <String, String>{};
    int queue = 0;
    String? vmail;

    for (final line in const LineSplitter().convert(output)) {
      if (line.startsWith('FOUND:')) {
        stack = line.substring(6).trim();
      } else if (line.startsWith('SVC:')) {
        final parts = line.substring(4).split(':');
        if (parts.length >= 2) services[parts[0]] = parts[1].trim();
      } else if (line.startsWith('QUEUE:')) {
        queue = int.tryParse(line.substring(6).trim()) ?? 0;
      } else if (line.startsWith('VMAIL:')) {
        vmail = line.substring(6).trim();
      }
    }

    if (stack == null) {
      return ModuleInspectionResult.notDetected('mail');
    }

    final downServices = services.entries
        .where((e) => e.value != 'active')
        .map((e) => e.key)
        .toList();

    final alerts = <ModuleAlert>[];
    for (final svc in downServices) {
      alerts.add(
        ModuleAlert(
          key: 'service:$svc',
          message: 'Servicio de correo inactivo: $svc',
          isCritical: true,
        ),
      );
    }
    if (queue >= 50) {
      alerts.add(
        ModuleAlert(
          key: 'queue_high',
          message: 'Cola de correo elevada ($queue mensajes)',
          isCritical: false,
        ),
      );
    }

    final health = downServices.isNotEmpty
        ? ModuleHealth.critical
        : (queue >= 20 ? ModuleHealth.warning : ModuleHealth.healthy);

    return ModuleInspectionResult(
      moduleId: 'mail',
      detected: true,
      collectedAt: DateTime.now(),
      health: health,
      summary: '$stack · Cola: $queue${vmail != null ? " · $vmail" : ""}',
      alerts: alerts,
      data: MailServerData(
        stackName: stack,
        services: services,
        queueCount: queue,
        vmailUsage: vmail,
      ),
    );
  }

  @override
  Object? encodeData(Object? data) =>
      data is MailServerData ? data.toJson() : null;

  @override
  Object? decodeData(Object? raw) =>
      raw is Map<String, dynamic> ? MailServerData.fromJson(raw) : null;
}
