import 'dart:async';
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
  final ws = web.WebSocket(url);
  bool disposed = false;
  bool closeNotified = false;
  final subs = <StreamSubscription<dynamic>>[];

  void cleanupSubs() {
    for (final s in subs) {
      unawaited(s.cancel());
    }
    subs.clear();
  }

  void notifyClosed() {
    if (disposed || closeNotified) return;
    closeNotified = true;
    cleanupSubs();
    onClose();
  }

  subs.add(
    ws.onOpen.listen((_) {
      if (!disposed) onOpen();
    }),
  );
  subs.add(
    ws.onMessage.listen((event) {
      if (disposed) return;
      final data = event.data;
      if (data != null && data.isA<JSString>()) {
        onMessage((data as JSString).toDart);
      }
    }),
  );
  subs.add(ws.onClose.listen((_) => notifyClosed()));
  subs.add(ws.onError.listen((_) => notifyClosed()));

  return PlatformWebSocketHandle(
    close: () {
      disposed = true;
      closeNotified = true;
      cleanupSubs();
      try {
        ws.close();
      } catch (_) {}
    },
    send: (data) {
      if (disposed) return;
      try {
        if (ws.readyState == web.WebSocket.OPEN) {
          ws.send(data.toJS);
        }
      } catch (_) {}
    },
  );
}

void Function() registerBrowserWakeListener(void Function() onWake) {
  final subs = <StreamSubscription<dynamic>>[];
  JSFunction? onlineCb;
  try {
    subs.add(
      web.document.onVisibilityChange.listen((_) {
        if (web.document.visibilityState == 'visible') {
          onWake();
        }
      }),
    );
    onlineCb = ((web.Event _) => onWake()).toJS;
    web.window.addEventListener('online', onlineCb);
  } catch (_) {}
  return () {
    for (final s in subs) {
      unawaited(s.cancel());
    }
    subs.clear();
    if (onlineCb != null) {
      try {
        web.window.removeEventListener('online', onlineCb);
      } catch (_) {}
    }
  };
}
