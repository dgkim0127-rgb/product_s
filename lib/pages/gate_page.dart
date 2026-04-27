// lib/pages/gate_page.dart
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import 'package:product_s/pages/admin_home.dart';
import 'package:product_s/pages/staff_home.dart';
import 'package:product_s/pages/login_page.dart';

class GatePage extends StatefulWidget {
  const GatePage({super.key});

  @override
  State<GatePage> createState() => _GatePageState();
}

class _GatePageState extends State<GatePage> {
  User? _lastUser;
  Future<String>? _roleFuture;

  Future<void> _ensureUserDoc(User u) async {
    final ref = FirebaseFirestore.instance.collection('users').doc(u.uid);
    final snap = await ref.get();

    if (!snap.exists) {
      await ref.set({
        'role': 'staff',
        'email': u.email ?? '',
        'createdAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      return;
    }

    final data = snap.data() ?? <String, dynamic>{};
    final role = (data['role'] ?? '').toString().trim();
    if (role.isEmpty) {
      await ref.set({
        'role': 'staff',
        'email': u.email ?? (data['email'] ?? '').toString(),
      }, SetOptions(merge: true));
    }
  }

  Future<String> _getRole(User u) async {
    final snap =
    await FirebaseFirestore.instance.collection('users').doc(u.uid).get();
    return (snap.data()?['role'] ?? '').toString().trim();
  }

  bool _isAdminRole(String role) {
    final r = role.trim().toLowerCase();
    return r == 'admin' || r == 'super_admin' || r == 'superadmin';
  }

  Future<String> _buildRoleFuture(User u) async {
    await _ensureUserDoc(u);
    return _getRole(u);
  }

  @override
  Widget build(BuildContext context) {
    final user = FirebaseAuth.instance.currentUser;

    // 로그인 여부 판단은 main.dart 의 _RootRouter 가 담당.
    // GatePage 는 로그인된 사용자에 대한 role 분기만 담당.
    if (user == null) {
      _lastUser = null;
      _roleFuture = null;
      return const LoginPage();
    }

    if (_lastUser?.uid != user.uid || _roleFuture == null) {
      _lastUser = user;
      _roleFuture = _buildRoleFuture(user);
    }

    return FutureBuilder<String>(
      future: _roleFuture,
      builder: (context, roleSnap) {
        if (roleSnap.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        if (roleSnap.hasError) {
          return Scaffold(
            body: Center(
              child: Text('권한 확인 실패: ${roleSnap.error}'),
            ),
          );
        }

        final role = (roleSnap.data ?? '').trim();
        if (_isAdminRole(role)) {
          return const AdminHome();
        }
        return const StaffHome();
      },
    );
  }
}
