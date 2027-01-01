import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'state/cucusys_controller.dart';
import 'ui/screens/home_shell.dart';
import 'ui/screens/mode_selector_screen.dart';
import 'ui/screens/vault_unlock_screen.dart';
import 'ui/widgets/noc_chrome.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const CucuSysApp());
}

class CucuSysApp extends StatefulWidget {
  const CucuSysApp({super.key, this.controller});

  final CucuSysController? controller;

  @override
  State<CucuSysApp> createState() => _CucuSysAppState();
}

class _CucuSysAppState extends State<CucuSysApp> {
  late final CucuSysController _controller;
  late final bool _ownsController;
  static const _windowChannel = MethodChannel('cucusys/window');
  bool? _lastAppliedDark;

  void _syncTitleBar(bool dark) {
    if (kIsWeb || !Platform.isLinux || _lastAppliedDark == dark) return;
    _lastAppliedDark = dark;
    _windowChannel
        .invokeMethod<void>('setTitleBar', {
          'bg': dark ? '#080A0F' : '#F8FAFC',
          'fg': dark ? '#E2E8F0' : '#0F172A',
          'dark': dark,
        })
        .catchError((_) {});
  }

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? CucuSysController();
    if (_controller.isInitializing) {
      _controller.initialize();
    }
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) {
        final darkMode = _controller.settings.darkMode;
        _syncTitleBar(darkMode);
        return MaterialApp(
          title: 'CucuSys',
          debugShowCheckedModeBanner: false,
          themeMode: darkMode ? ThemeMode.dark : ThemeMode.light,
          theme: ThemeData(
            useMaterial3: true,
            colorScheme: ColorScheme.fromSeed(
              seedColor: const Color(0xFF2563EB),
              brightness: Brightness.light,
            ),
          ),
          darkTheme: ThemeData(
            useMaterial3: true,
            scaffoldBackgroundColor: NocPalette.canvas,
            colorScheme: ColorScheme.fromSeed(
              seedColor: NocPalette.blue,
              brightness: Brightness.dark,
              surface: NocPalette.panel,
            ),
            cardTheme: CardThemeData(
              color: NocPalette.panel.withValues(alpha: 0.85),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: const BorderSide(color: NocPalette.border),
              ),
            ),
          ),
          home: _buildHome(),
        );
      },
    );
  }

  Widget _buildHome() {
    if (_controller.isInitializing) {
      return const Scaffold(
        body: NocBackdrop(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 14),
                Text('Iniciando CucuSys…'),
              ],
            ),
          ),
        ),
      );
    }
    if (_controller.isLocked) {
      return VaultUnlockScreen(controller: _controller);
    }
    if (_controller.needsModeSelection) {
      return ModeSelectorScreen(controller: _controller);
    }
    return HomeShell(controller: _controller);
  }
}
