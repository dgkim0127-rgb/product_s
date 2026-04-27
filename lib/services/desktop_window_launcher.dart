// lib/services/desktop_window_launcher.dart
import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

bool get _isWindowsDesktop => !kIsWeb && Platform.isWindows;

class DesktopWindowLauncher {
  DesktopWindowLauncher._();

  static Future<bool> openStaffMyInventory(BuildContext context) async {
    return _openWindow(
      context,
      route: 'staff_my_inventory',
    );
  }

  static Future<bool> openStaffMyDecisions(BuildContext context) async {
    return _openWindow(
      context,
      route: 'staff_my_decisions',
    );
  }

  static Future<bool> openInventoryRegister(BuildContext context) async {
    return _openWindow(
      context,
      route: 'inventory_register',
    );
  }

  static Future<bool> _openWindow(
      BuildContext context, {
        required String route,
      }) async {
    if (!_isWindowsDesktop) return false;

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('로그인 후 새 창을 열 수 있습니다.'),
        ),
      );
      return false;
    }

    try {
      final exePath = Platform.resolvedExecutable;

      await Process.start(
        exePath,
        <String>['--window=$route'],
        mode: ProcessStartMode.detached,
      );

      return true;
    } catch (e) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('새 창 열기 실패: $e'),
        ),
      );
      return false;
    }
  }
}
