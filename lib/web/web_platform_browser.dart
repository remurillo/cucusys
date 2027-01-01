import 'dart:js_interop';

import 'package:web/web.dart' as web;

String detectBrowserOrigin() {
  final origin = web.window.location.origin;
  if (origin.startsWith('http://') || origin.startsWith('https://')) {
    return origin;
  }
  return 'http://127.0.0.1:8790';
}

String? readStoredValue(String key, {required bool persistent}) {
  try {
    final storage =
        persistent ? web.window.localStorage : web.window.sessionStorage;
    return storage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeStoredValue(String key, String value, {required bool persistent}) {
  try {
    final storage =
        persistent ? web.window.localStorage : web.window.sessionStorage;
    storage.setItem(key, value);
  } catch (_) {}
}

void removeStoredValue(String key) {
  try {
    web.window.sessionStorage.removeItem(key);
    web.window.localStorage.removeItem(key);
  } catch (_) {}
}

void openExternalUrl(String url) {
  try {
    web.window.open(url, '_blank', 'noopener,noreferrer');
  } catch (_) {}
}

class PlatformWebSocketHandle {
  const PlatformWebSocketHandle(this.close);
  final void Function() close;
}

PlatformWebSocketHandle? connectPlatformWebSocket(
  String url, {
  required void Function(String message) onMessage,
  required void Function() onOpen,
  required void Function() onClose,
}) {
  final ws = web.WebSocket(url);
  ws.onOpen.listen((_) => onOpen());
  ws.onMessage.listen((event) {
    final data = event.data;
    if (data != null && data.isA<JSString>()) {
      onMessage((data as JSString).toDart);
    }
  });
  ws.onClose.listen((_) => onClose());
  ws.onError.listen((_) => onClose());
  return PlatformWebSocketHandle(() {
    try {
      ws.close();
    } catch (_) {}
  });
}
