import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;

import '../core/server_auth_models.dart';
import '../models/alert_models.dart';
import '../models/app_mode_models.dart';
import '../models/app_settings.dart';
import '../models/monitoring_models.dart';
import '../models/notification_models.dart';
import '../models/server_profile.dart';

class VaultData {
  const VaultData({
    required this.servers,
    required this.settings,
    this.mutedAlerts = const [],
    this.templates = const [],
    this.notificationChannels = const [],
    this.modeConfig = const AppModeConfig(),
    this.apiTokens = const [],
  });

  final List<ServerProfile> servers;
  final AppSettings settings;
  final List<MutedAlertRule> mutedAlerts;
  final List<MonitoringTemplate> templates;
  final List<NotificationChannelConfig> notificationChannels;
  final AppModeConfig modeConfig;
  final List<ServerApiToken> apiTokens;
}

class VaultUnlockException implements Exception {
  VaultUnlockException(this.message);
  final String message;

  @override
  String toString() => message;
}

class VaultStorageService {
  VaultStorageService({this.customDirectory});

  final String? customDirectory;
  final _cipher = AesGcm.with256bits();
  final _rng = Random.secure();

  static const int _pbkdf2Iterations = 120000;
  static const int _vaultVersion = 1;

  String get configDirectory {
    if (customDirectory != null) return customDirectory!;
    final xdg = Platform.environment['XDG_CONFIG_HOME'];
    final home = Platform.environment['HOME'] ?? '/tmp';
    final base = (xdg != null && xdg.isNotEmpty) ? xdg : p.join(home, '.config');
    return p.join(base, 'cucusys');
  }

  File get vaultFile => File(p.join(configDirectory, 'vault.enc'));

  Future<bool> vaultExists() => vaultFile.exists();

  Future<bool> requiresMasterPassword() async {
    if (!await vaultFile.exists()) return false;
    try {
      final map = jsonDecode(await vaultFile.readAsString()) as Map<String, dynamic>;
      return (map['protected'] as bool?) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<VaultData> loadVault({String? masterPassword}) async {
    if (!await vaultFile.exists()) {
      return VaultData(
        servers: const [],
        settings: const AppSettings(),
        templates: MonitoringTemplate.builtInPresets(),
      );
    }

    final raw = await vaultFile.readAsString();
    final envelope = jsonDecode(raw) as Map<String, dynamic>;
    final protected = (envelope['protected'] as bool?) ?? false;
    final salt = base64Decode(envelope['salt'] as String);
    final nonce = base64Decode(envelope['nonce'] as String);
    final cipherText = base64Decode(envelope['ciphertext'] as String);
    final macBytes = base64Decode(envelope['mac'] as String);
    final iterations =
        (envelope['iterations'] as num?)?.toInt() ?? _pbkdf2Iterations;

    final passphrase = protected
        ? (masterPassword ?? '')
        : await _defaultLocalPassphrase();

    if (protected && passphrase.isEmpty) {
      throw VaultUnlockException('Se requiere la contraseña maestra.');
    }

    final secretKey = await _deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: iterations,
    );

    try {
      final clearBytes = await _cipher.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: secretKey,
      );
      final payload =
          jsonDecode(utf8.decode(clearBytes)) as Map<String, dynamic>;
      final servers = (payload['servers'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ServerProfile.fromJson)
          .toList();
      final settingsMap = payload['settings'] as Map<String, dynamic>?;
      final settings = settingsMap != null
          ? AppSettings.fromJson(settingsMap)
          : const AppSettings();
      final mutedAlerts = (payload['mutedAlerts'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(MutedAlertRule.fromJson)
          .toList();
      final templates = payload.containsKey('templates')
          ? (payload['templates'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(MonitoringTemplate.fromJson)
              .toList()
          : MonitoringTemplate.builtInPresets();
      final notificationChannels =
          (payload['notificationChannels'] as List<dynamic>? ?? const [])
              .whereType<Map<String, dynamic>>()
              .map(NotificationChannelConfig.fromJson)
              .toList();
      final modeConfigMap = payload['modeConfig'] as Map<String, dynamic>?;
      final modeConfig = modeConfigMap != null
          ? AppModeConfig.fromJson(modeConfigMap)
          : const AppModeConfig(
              configured: true,
              mode: AppOperationMode.local,
              rememberChoice: true,
            );
      final apiTokens = (payload['apiTokens'] as List<dynamic>? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map(ServerApiToken.fromJson)
          .toList();
      return VaultData(
        servers: servers,
        settings: settings,
        mutedAlerts: mutedAlerts,
        templates: templates,
        notificationChannels: notificationChannels,
        modeConfig: modeConfig,
        apiTokens: apiTokens,
      );
    } on SecretBoxAuthenticationError {
      throw VaultUnlockException('Contraseña maestra incorrecta o bóveda dañada.');
    } catch (e) {
      throw VaultUnlockException('No se pudo abrir la bóveda: $e');
    }
  }

  Future<void> saveVault(
    VaultData data, {
    String? masterPassword,
  }) async {
    final dir = Directory(configDirectory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
      await _chmodSafe(dir.path, '700');
    }

    final protected = masterPassword != null && masterPassword.isNotEmpty;
    final passphrase =
        protected ? masterPassword : await _defaultLocalPassphrase();

    final salt = _randomBytes(16);
    final nonce = _randomBytes(12);
    final secretKey = await _deriveKey(
      passphrase: passphrase,
      salt: salt,
      iterations: _pbkdf2Iterations,
    );

    final payloadJson = jsonEncode({
      'servers': data.servers.map((s) => s.toJson(includeSecrets: true)).toList(),
      'settings': data.settings.toJson(),
      'mutedAlerts': data.mutedAlerts.map((m) => m.toJson()).toList(),
      'templates': data.templates.map((t) => t.toJson()).toList(),
      'notificationChannels': data.notificationChannels
          .map((c) => c.toJson(includeSecrets: true))
          .toList(),
      'modeConfig': data.modeConfig.toJson(includeSecrets: true),
      if (data.apiTokens.isNotEmpty)
        'apiTokens': data.apiTokens.map((t) => t.toJson()).toList(),
    });

    final secretBox = await _cipher.encrypt(
      utf8.encode(payloadJson),
      secretKey: secretKey,
      nonce: nonce,
    );

    final envelope = {
      'version': _vaultVersion,
      'protected': protected,
      'kdf': 'pbkdf2-hmac-sha256',
      'iterations': _pbkdf2Iterations,
      'salt': base64Encode(salt),
      'nonce': base64Encode(secretBox.nonce),
      'ciphertext': base64Encode(secretBox.cipherText),
      'mac': base64Encode(secretBox.mac.bytes),
    };

    final tmpFile = File('${vaultFile.path}.tmp');
    await tmpFile.writeAsString(const JsonEncoder.withIndent('  ').convert(envelope));
    await _chmodSafe(tmpFile.path, '600');
    await tmpFile.rename(vaultFile.path);
  }

  /// Exporta los servidores (y opcionalmente plantillas) en JSON sin contraseñas ni passphrases.
  String exportProfilesJson(
    List<ServerProfile> servers, {
    List<MonitoringTemplate> templates = const [],
  }) {
    final doc = <String, dynamic>{
      'app': 'CucuSys',
      'formatVersion': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'note': 'Los secretos (contraseñas y passphrases) se omiten por seguridad.',
      'servers': servers.map((s) => s.toJson(includeSecrets: false)).toList(),
      if (templates.isNotEmpty)
        'templates': templates.map((t) => t.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(doc);
  }

  /// Exporta únicamente las plantillas de monitorización en JSON (sin secretos).
  String exportTemplatesJson(List<MonitoringTemplate> templates) {
    final doc = <String, dynamic>{
      'app': 'CucuSys',
      'type': 'monitoring_templates',
      'formatVersion': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'templates': templates.map((t) => t.toJson()).toList(),
    };
    return const JsonEncoder.withIndent('  ').convert(doc);
  }

  /// Importa plantillas de monitorización desde un JSON exportado por CucuSys o una lista.
  List<MonitoringTemplate> parseImportedTemplatesJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final List<dynamic> list;
    if (decoded is Map<String, dynamic> && decoded['templates'] is List) {
      list = decoded['templates'] as List<dynamic>;
    } else if (decoded is List) {
      list = decoded;
    } else {
      throw const FormatException(
        'Formato JSON no reconocido. Se esperaba un objeto con clave "templates" o una lista.',
      );
    }

    return list
        .whereType<Map<String, dynamic>>()
        .map(MonitoringTemplate.fromJson)
        .where((t) => t.name.trim().isNotEmpty)
        .toList();
  }

  /// Importa servidores desde un JSON exportado por CucuSys o lista de objetos.
  List<ServerProfile> parseImportedProfilesJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final List<dynamic> list;
    if (decoded is Map<String, dynamic> && decoded['servers'] is List) {
      list = decoded['servers'] as List<dynamic>;
    } else if (decoded is List) {
      list = decoded;
    } else {
      throw const FormatException(
        'Formato JSON no reconocido. Se esperaba un objeto con clave "servers" o una lista.',
      );
    }

    return list
        .whereType<Map<String, dynamic>>()
        .map(ServerProfile.fromJson)
        .where((s) => s.host.trim().isNotEmpty)
        .map((s) => s.copyWith(id: generateId('srv')))
        .toList();
  }

  /// Lee posibles entradas de ~/.ssh/config para importación rápida.
  Future<List<ServerProfile>> parseLocalSshConfig() async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return const [];
    final file = File(p.join(home, '.ssh', 'config'));
    if (!await file.exists()) return const [];

    final lines = await file.readAsLines();
    final results = <ServerProfile>[];

    String? currentAlias;
    String? hostName;
    String? user;
    int port = 22;
    String? identityFile;

    void flush() {
      final alias = currentAlias;
      if (alias == null) return;
      if (alias.contains('*') || alias.contains('?')) return;
      final h = hostName;
      final resolvedHost = (h != null && h.isNotEmpty) ? h : alias;
      results.add(
        ServerProfile(
          id: generateId('srv'),
          name: alias,
          host: resolvedHost,
          port: port,
          username: user ?? 'root',
          group: 'Importados SSH',
          authMethod: identityFile != null
              ? AuthMethod.privateKey
              : AuthMethod.sshAgent,
          privateKeyPath: identityFile?.replaceFirst('~', home),
        ),
      );
    }

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final key = parts[0].toLowerCase();
      final value = parts.sublist(1).join(' ').trim();

      if (key == 'host') {
        flush();
        currentAlias = parts[1];
        hostName = null;
        user = null;
        port = 22;
        identityFile = null;
      } else if (key == 'hostname') {
        hostName = value;
      } else if (key == 'user') {
        user = value;
      } else if (key == 'port') {
        port = int.tryParse(value) ?? 22;
      } else if (key == 'identityfile') {
        identityFile = value;
      }
    }
    flush();

    return results;
  }

  /// Lista posibles claves privadas en ~/.ssh/.
  Future<List<String>> discoverLocalSshKeys() async {
    final home = Platform.environment['HOME'];
    if (home == null || home.isEmpty) return const [];
    final sshDir = Directory(p.join(home, '.ssh'));
    if (!await sshDir.exists()) return const [];

    const ignored = {
      'config',
      'known_hosts',
      'known_hosts.old',
      'authorized_keys',
      'authorized_keys2',
    };

    final keys = <String>[];
    await for (final entity in sshDir.list()) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (ignored.contains(name) || name.endsWith('.pub')) continue;
      try {
        final firstLine = await entity
            .openRead(0, 128)
            .transform(utf8.decoder)
            .join();
        if (firstLine.contains('PRIVATE KEY')) {
          keys.add(entity.path);
        }
      } catch (_) {
        // Ignorar archivos ilegibles o binarios.
      }
    }
    keys.sort();
    return keys;
  }

  Future<SecretKey> _deriveKey({
    required String passphrase,
    required List<int> salt,
    required int iterations,
  }) {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKeyFromPassword(
      password: passphrase,
      nonce: salt,
    );
  }

  Future<String> _defaultLocalPassphrase() async {
    String machineId = 'cucusys-linux-local';
    for (final path in ['/etc/machine-id', '/var/lib/dbus/machine-id']) {
      final f = File(path);
      if (await f.exists()) {
        final content = (await f.readAsString()).trim();
        if (content.isNotEmpty) {
          machineId = content;
          break;
        }
      }
    }
    final user = Platform.environment['USER'] ?? 'user';
    return 'cucusys::$machineId::$user';
  }

  List<int> _randomBytes(int length) =>
      List<int>.generate(length, (_) => _rng.nextInt(256));

  Future<void> _chmodSafe(String path, String mode) async {
    if (!Platform.isLinux && !Platform.isMacOS) return;
    try {
      await Process.run('chmod', [mode, path]);
    } catch (_) {}
  }
}
