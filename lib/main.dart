// lib/main.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';

import 'firebase_options.dart';
import 'pages/login_page.dart';
import 'pages/gate_page.dart';
import 'pages/inventory_register_page.dart';
import 'pages/staff_my_decisions_page.dart';
import 'pages/staff_my_inventory_page.dart';

import 'app_settings.dart';
import 'core/firestore_compat.dart';

bool get _isWindowsDesktop => !kIsWeb && Platform.isWindows;

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );
  await initFirestoreCompat();
  await configureFirestoreWindowsSafe();

  final standaloneRoute = _readStandaloneWindowRoute(args);
  if (_isWindowsDesktop && standaloneRoute != null && standaloneRoute.isNotEmpty) {
    runApp(_StandaloneWindowApp(route: standaloneRoute));
    return;
  }

  // 기존 desktop_multi_window 진입도 남겨둠 (호환 유지)
  if (_isWindowsDesktop && args.length >= 3 && args.first == 'multi_window') {
    try {
      final payload = args[2].trim().isEmpty
          ? <String, dynamic>{}
          : jsonDecode(args[2]) as Map<String, dynamic>;
      final route = (payload['route'] ?? '').toString();

      if (route == 'inventory_register') {
        runApp(
          _buildWindowMaterialApp(
            title: '재고 등록',
            home: const _StandaloneAuthGate(
              child: InventoryRegisterPage(),
            ),
          ),
        );
        return;
      }

      if (route == 'staff_my_inventory') {
        runApp(
          _buildWindowMaterialApp(
            title: '내 재고',
            home: const _StandaloneAuthGate(
              child: StaffMyInventoryPage(),
            ),
          ),
        );
        return;
      }

      if (route == 'staff_my_decisions') {
        runApp(
          _buildWindowMaterialApp(
            title: '내 결정이력',
            home: const _StandaloneAuthGate(
              child: StaffMyDecisionsPage(),
            ),
          ),
        );
        return;
      }
    } catch (_) {
      // ignore and continue to normal app boot
    }
  }

  runApp(const ProductApp());
}

String? _readStandaloneWindowRoute(List<String> args) {
  for (final arg in args) {
    if (arg.startsWith('--window=')) {
      final route = arg.substring('--window='.length).trim();
      if (route.isNotEmpty) return route;
    }
  }
  return null;
}

class ProductApp extends StatefulWidget {
  const ProductApp({super.key});

  @override
  State<ProductApp> createState() => _ProductAppState();
}

class _ProductAppState extends State<ProductApp> {
  final AppSettingsController _controller = AppSettingsController();

  @override
  Widget build(BuildContext context) {
    return AppSettingsScope(
      controller: _controller,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final settings = _controller.settings;

          return MaterialApp(
            debugShowCheckedModeBanner: false,
            title: 'Product',
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: const [
              Locale('ko', 'KR'),
              Locale('en', 'US'),
            ],
            locale: const Locale('ko', 'KR'),
            themeMode: settings.themeMode,
            theme: ThemeData(
              useMaterial3: true,
              brightness: Brightness.light,
              scaffoldBackgroundColor: Colors.white,
              colorSchemeSeed: Colors.deepPurple,
            ),
            darkTheme: ThemeData(
              useMaterial3: true,
              brightness: Brightness.dark,
              scaffoldBackgroundColor: Colors.black,
              colorSchemeSeed: Colors.deepPurple,
            ),
            builder: (context, child) {
              final media = MediaQuery.of(context);
              return MediaQuery(
                data: media.copyWith(
                  textScaler: TextScaler.linear(settings.textScale),
                ),
                child: child ?? const SizedBox.shrink(),
              );
            },
            home: const _RootRouter(),
          );
        },
      ),
    );
  }
}

Widget _buildWindowMaterialApp({
  required String title,
  required Widget home,
}) {
  return MaterialApp(
    debugShowCheckedModeBanner: false,
    title: title,
    localizationsDelegates: const [
      GlobalMaterialLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
    ],
    supportedLocales: const [
      Locale('ko', 'KR'),
      Locale('en', 'US'),
    ],
    locale: const Locale('ko', 'KR'),
    theme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      scaffoldBackgroundColor: Colors.white,
      colorSchemeSeed: Colors.deepPurple,
    ),
    darkTheme: ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: Colors.black,
      colorSchemeSeed: Colors.deepPurple,
    ),
    home: home,
  );
}

class _StandaloneWindowApp extends StatelessWidget {
  final String route;

  const _StandaloneWindowApp({
    required this.route,
  });

  @override
  Widget build(BuildContext context) {
    late final String title;
    late final Widget page;

    switch (route) {
      case 'staff_my_inventory':
        title = '내 재고';
        page = const StaffMyInventoryPage();
        break;
      case 'staff_my_decisions':
        title = '내 결정이력';
        page = const StaffMyDecisionsPage();
        break;
      case 'inventory_register':
        title = '재고 등록';
        page = const InventoryRegisterPage();
        break;
      default:
        title = '새 창';
        page = _UnknownStandaloneWindowPage(route: route);
        break;
    }

    return _buildWindowMaterialApp(
      title: title,
      home: _StandaloneAuthGate(child: page),
    );
  }
}

class _UnknownStandaloneWindowPage extends StatelessWidget {
  final String route;

  const _UnknownStandaloneWindowPage({
    required this.route,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          '새 창',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
      ),
      body: Center(
        child: Text(
          route.isEmpty ? '알 수 없는 창 요청입니다.' : '알 수 없는 창 요청입니다: $route',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
    );
  }
}

class _StandaloneAuthGate extends StatefulWidget {
  final Widget child;

  const _StandaloneAuthGate({
    required this.child,
  });

  @override
  State<_StandaloneAuthGate> createState() => _StandaloneAuthGateState();
}

class _StandaloneAuthGateState extends State<_StandaloneAuthGate> {
  Timer? _poll;
  User? _user;
  bool _timedOut = false;

  @override
  void initState() {
    super.initState();

    _user = FirebaseAuth.instance.currentUser;
    if (_user != null) return;

    int ticks = 0;
    _poll = Timer.periodic(const Duration(milliseconds: 300), (timer) {
      final cur = FirebaseAuth.instance.currentUser;
      if (cur != null) {
        if (mounted) {
          setState(() {
            _user = cur;
          });
        }
        timer.cancel();
        return;
      }

      ticks++;
      if (ticks >= 20) {
        if (mounted) {
          setState(() {
            _timedOut = true;
          });
        }
        timer.cancel();
      }
    });
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_user != null) {
      return widget.child;
    }

    if (_timedOut) {
      return Scaffold(
        appBar: AppBar(
          title: const Text(
            '새 창',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
        ),
        body: const Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(
              '로그인된 메인 창에서 다시 열어주세요.',
              textAlign: TextAlign.center,
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
          ),
        ),
      );
    }

    return const Scaffold(
      body: Center(
        child: CircularProgressIndicator(),
      ),
    );
  }
}

class _RootRouter extends StatefulWidget {
  const _RootRouter();

  @override
  State<_RootRouter> createState() => _RootRouterState();
}

class _RootRouterState extends State<_RootRouter> {
  Timer? _poll;
  User? _polledUser;

  @override
  void initState() {
    super.initState();

    if (_isWindowsDesktop) {
      _polledUser = FirebaseAuth.instance.currentUser;
      _poll = Timer.periodic(const Duration(seconds: 1), (_) {
        final cur = FirebaseAuth.instance.currentUser;
        if ((_polledUser?.uid ?? '') != (cur?.uid ?? '')) {
          setState(() => _polledUser = cur);
        }
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isWindowsDesktop) {
      final user = _polledUser;
      if (user == null) return const LoginPage();
      return const GatePage();
    }

    return StreamBuilder<User?>(
      stream: FirebaseAuth.instance.authStateChanges(),
      builder: (context, snap) {
        if (snap.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(
              child: CircularProgressIndicator(),
            ),
          );
        }

        final user = snap.data;
        if (user == null) return const LoginPage();
        return const GatePage();
      },
    );
  }
}
