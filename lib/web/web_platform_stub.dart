/// Stub de plataforma para entorno VM / tests (sin navegador).
String detectBrowserOrigin() => 'http://127.0.0.1:8790';

String? readStoredValue(String key, {required bool persistent}) => null;

void writeStoredValue(String key, String value, {required bool persistent}) {}

void removeStoredValue(String key) {}

void openExternalUrl(String url) {}

/// Conector WebSocket abstracto (en VM devuelve un handle no-op; en Web usa `web.WebSocket`).
class PlatformWebSocketHandle {
  const PlatformWebSocketHandle({
    required this.close,
    required this.send,
  });
  final void Function() close;
  final void Function(String data) send;
}

PlatformWebSocketHandle? connectPlatformWebSocket(
  String url, {
  required void Function(String message) onMessage,
  required void Function() onOpen,
  required void Function() onClose,
}) {
  return null;
}

/// Registra listeners de ciclo de vida del navegador (`visibilitychange`, `online`).
/// En VM devuelve un callback no-op.
void Function() registerBrowserWakeListener(void Function() onWake) => () {};
