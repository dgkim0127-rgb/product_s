// lib/pages/user_manage_page.dart
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../core/firestore_compat.dart';

class UserManagePage extends StatefulWidget {
  const UserManagePage({super.key});

  @override
  State<UserManagePage> createState() => _UserManagePageState();
}

class _UserManagePageState extends State<UserManagePage> {
  bool _busy = false;
  String? _msg;

  static const String CREATE_USER_URL =
      'https://us-central1-products-1b774.cloudfunctions.net/api_createUser';
  static const String DELETE_USER_URL =
      'https://us-central1-products-1b774.cloudfunctions.net/api_deleteUser';


  String _myRoleValue = '';
  bool _roleLoaded = false;

  int _normalizeStaffPriceGrade(dynamic v, [int fallback = 1]) {
    final n = (v as num?)?.toInt() ?? int.tryParse(v?.toString() ?? '') ?? fallback;
    if (n < 1) return 1;
    if (n > 3) return 3;
    return n;
  }

  double _normalizeCommissionPercent(dynamic v, [double fallback = 10.0]) {
    if (v is num) {
      final d = v.toDouble();
      if (d.isNaN) return fallback;
      return d.clamp(0.0, 100.0);
    }
    final parsed = double.tryParse(v?.toString().trim() ?? '');
    if (parsed == null || parsed.isNaN) return fallback;
    return parsed.clamp(0.0, 100.0);
  }

  String _commissionLabel(double percent) {
    final p = _normalizeCommissionPercent(percent);
    final isInt = p == p.roundToDouble();
    return isInt ? '${p.toInt()}%' : '${p.toStringAsFixed(1)}%';
  }

  String _staffPriceGradeLabel(int grade) => '${_normalizeStaffPriceGrade(grade)}등급';

  String _commissionInputText(double percent) {
    final p = _normalizeCommissionPercent(percent);
    final isInt = p == p.roundToDouble();
    return isInt ? p.toInt().toString() : p.toStringAsFixed(1);
  }

  void _setMsg(String? v) {
    if (!mounted) return;
    setState(() => _msg = v);
  }

  @override
  void initState() {
    super.initState();
    _loadMyRoleOnce();
  }

  Future<void> _loadMyRoleOnce() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) {
      if (!mounted) return;
      setState(() {
        _myRoleValue = '';
        _roleLoaded = true;
      });
      return;
    }

    try {
      final snap =
      await FirebaseFirestore.instance.collection('users').doc(u.uid).get();
      final role = (snap.data()?['role'] ?? '').toString();

      if (!mounted) return;
      setState(() {
        _myRoleValue = role;
        _roleLoaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _myRoleValue = '';
        _roleLoaded = true;
      });
    }
  }


  String _friendlyApiErrorMessage(Object error) {
    var msg = error.toString().trim();
    if (msg.startsWith('Exception: ')) {
      msg = msg.substring('Exception: '.length).trim();
    }

    final lower = msg.toLowerCase();

    if (lower.contains('email already exists') ||
        lower.contains('이미 존재') ||
        lower.contains('already exists')) {
      return '이미 등록된 이메일입니다.';
    }
    if (lower.contains('http 401') ||
        lower.contains('http 403') ||
        lower.contains('permission') ||
        lower.contains('forbidden') ||
        lower.contains('unauthorized')) {
      return '권한이 없습니다.';
    }
    if (lower.contains('http 404')) {
      return 'API 주소를 찾을 수 없습니다.';
    }
    if (lower.contains('http 409')) {
      return '중복되거나 충돌하는 요청입니다.';
    }
    if (lower.contains('http 500') || lower.contains('internal server error')) {
      return '서버 오류가 발생했습니다. 잠시 후 다시 시도해 주세요.';
    }
    if (lower.contains('json')) {
      return '서버 응답을 처리하지 못했습니다.';
    }
    if (lower.contains('socket') || lower.contains('network')) {
      return '네트워크 오류입니다. 인터넷 연결을 확인해 주세요.';
    }
    return msg;
  }

  Map<String, dynamic>? _tryDecodeMap(String body) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) return decoded;
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }


  Future<Map<String, dynamic>> _postAdminApi(
      String url,
      Map<String, dynamic> body,
      ) async {
    final token = await FirebaseAuth.instance.currentUser?.getIdToken();

    final res = await http.post(
      Uri.parse(url),
      headers: <String, String>{
        'Accept': 'application/json',
        'Content-Type': 'application/json; charset=utf-8',
        if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      },
      body: jsonEncode(body),
    );

    final status = res.statusCode;
    final responseBody = res.body;
    final decodedMap = _tryDecodeMap(responseBody);

    if (status < 200 || status >= 300) {
      final errorText = (decodedMap?['error'] ?? '').toString().trim();
      final emailText = (decodedMap?['email'] ?? '').toString().trim();
      final lowerError = errorText.toLowerCase();

      if (status == 409 &&
          (lowerError.contains('email already exists') ||
              lowerError.contains('already exists'))) {
        final suffix = emailText.isEmpty ? '' : '\n$emailText';
        throw Exception('이미 등록된 이메일입니다.$suffix');
      }

      if (errorText.isNotEmpty) {
        throw Exception(_friendlyApiErrorMessage(errorText));
      }

      throw Exception(
        _friendlyApiErrorMessage('HTTP $status\n$url\n$responseBody'),
      );
    }

    if (decodedMap != null) {
      return decodedMap;
    }

    throw Exception(_friendlyApiErrorMessage('JSON 응답이 올바르지 않습니다.'));
  }

  Future<T?> _guard<T>(
      Future<T> Function() run, {
        String? title,
      }) async {
    try {
      return await run();
    } catch (e) {
      final msg = _friendlyApiErrorMessage(e);
      final header = title ?? '오류';

      // ignore: avoid_print
      print(e.toString());

      if (mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(
              header,
              style: const TextStyle(fontWeight: FontWeight.w900),
            ),
            content: SizedBox(
              width: 520,
              child: SingleChildScrollView(
                child: SelectableText(
                  msg,
                  style: const TextStyle(fontSize: 12, height: 1.35),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('닫기'),
              ),
            ],
          ),
        );
      }
      return null;
    }
  }

  Widget _buildDialogLoadingBody({
    Key? key,
    required BuildContext context,
    required IconData icon,
    required double progress,
    required String title,
    required String subtitle,
  }) {
    final cs = Theme.of(context).colorScheme;
    final p = progress.clamp(0.0, 1.0);

    return SizedBox(
      key: key,
      width: 340,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(height: 4),
          Icon(icon, size: 38, color: cs.primary),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: cs.onSurface,
              fontWeight: FontWeight.w900,
              fontSize: 15.5,
            ),
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: p,
              minHeight: 10,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '${(p * 100).round()}%',
            style: TextStyle(
              color: cs.primary,
              fontWeight: FontWeight.w900,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: cs.onSurface.withOpacity(0.68),
              fontSize: 12.5,
            ),
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Future<void> _showAddUserDialog({required bool canManage}) async {
    if (!canManage) {
      _setMsg('권한 없음: super_admin만 회원 관리가 가능합니다.');
      return;
    }

    final idC = TextEditingController();
    final pwC = TextEditingController();
    final commissionC = TextEditingController(text: '10');

    String roleValue = 'staff';
    int staffGradeValue = 1;
    bool obscure = true;
    String? localErr;

    bool submitting = false;
    double progress = 0.0;
    String progressLabel = '회원 생성 준비 중...';
    String progressSubLabel = '회원 정보를 등록하고 있습니다.';

    Future<void> setProgress(
        StateSetter setSB,
        double value,
        String label, {
          String? subLabel,
          int delayMs = 220,
        }) async {
      if (!mounted) return;
      setSB(() {
        progress = value;
        progressLabel = label;
        if (subLabel != null) {
          progressSubLabel = subLabel;
        }
      });
      await Future.delayed(Duration(milliseconds: delayMs));
    }

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (context, setSB) {
          final cs = Theme.of(context).colorScheme;

          return AlertDialog(
            title: const Text('회원 추가'),
            content: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) {
                return SizeTransition(
                  sizeFactor: animation,
                  axisAlignment: -1,
                  child: FadeTransition(
                    opacity: animation,
                    child: child,
                  ),
                );
              },
              child: submitting
                  ? _buildDialogLoadingBody(
                key: const ValueKey('add_loading'),
                context: context,
                icon: Icons.person_add_alt_1_rounded,
                progress: progress,
                title: progressLabel,
                subtitle: progressSubLabel,
              )
                  : SingleChildScrollView(
                key: const ValueKey('add_form'),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: idC,
                      style: TextStyle(color: cs.onSurface),
                      decoration: const InputDecoration(
                        labelText: '아이디 (예: abcd)',
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: pwC,
                      obscureText: obscure,
                      style: TextStyle(color: cs.onSurface),
                      decoration: InputDecoration(
                        labelText: '비밀번호 (6자 이상)',
                        suffixIcon: IconButton(
                          icon: Icon(
                            obscure
                                ? Icons.visibility_off
                                : Icons.visibility,
                          ),
                          onPressed: () =>
                              setSB(() => obscure = !obscure),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      value: roleValue,
                      decoration: const InputDecoration(labelText: '권한'),
                      items: const [
                        DropdownMenuItem(
                          value: 'staff',
                          child: Text('staff'),
                        ),
                        DropdownMenuItem(
                          value: 'admin',
                          child: Text('admin'),
                        ),
                        DropdownMenuItem(
                          value: 'super_admin',
                          child: Text('super_admin'),
                        ),
                      ],
                      onChanged: (v) =>
                          setSB(() => roleValue = v ?? 'staff'),
                    ),
                    if (roleValue == 'staff') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<int>(
                        value: staffGradeValue,
                        decoration: const InputDecoration(labelText: '직원 등급'),
                        items: const [
                          DropdownMenuItem(value: 1, child: Text('1등급')),
                          DropdownMenuItem(value: 2, child: Text('2등급')),
                          DropdownMenuItem(value: 3, child: Text('3등급')),
                        ],
                        onChanged: (v) => setSB(() => staffGradeValue = v ?? 1),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: commissionC,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                        ],
                        style: TextStyle(color: cs.onSurface),
                        decoration: const InputDecoration(
                          labelText: '수수료 (%)',
                          helperText: '예: 10 또는 12.5',
                        ),
                      ),
                    ],
                    if (localErr != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        localErr!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            actions: submitting
                ? [
              TextButton(
                onPressed: null,
                child: const Text('처리 중...'),
              ),
            ]
                : [
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('닫기'),
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                  final id = idC.text.trim();
                  final pw = pwC.text.trim();
                  final staffGrade = _normalizeStaffPriceGrade(staffGradeValue);
                  final commissionPercent = _normalizeCommissionPercent(commissionC.text);

                  if (id.isEmpty || pw.length < 6) {
                    setSB(() => localErr = '아이디/비밀번호를 확인하세요.');
                    return;
                  }
                  if (roleValue == 'staff' && commissionPercent < 0) {
                    setSB(() => localErr = '수수료를 확인하세요.');
                    return;
                  }

                  setState(() {
                    _busy = true;
                    _msg = null;
                  });

                  setSB(() {
                    localErr = null;
                    submitting = true;
                    progress = 0.10;
                    progressLabel = '회원 생성 준비 중...';
                    progressSubLabel = '입력한 정보를 확인하고 있습니다.';
                  });

                  final res = await _guard<Map<String, dynamic>>(
                        () async {
                      await setProgress(
                        setSB,
                        0.28,
                        '계정 생성 요청 중...',
                        subLabel: '서버에 회원 생성 요청을 보내고 있습니다.',
                      );

                      final result =
                      await _postAdminApi(CREATE_USER_URL, {
                        'id': id,
                        'password': pw,
                        'role': roleValue,
                      });

                      await setProgress(
                        setSB,
                        0.62,
                        '응답 확인 중...',
                        subLabel: '생성된 계정 정보를 확인하고 있습니다.',
                      );

                      return result;
                    },
                    title: '회원 생성 API 실패',
                  );

                  if (res == null) {
                    setSB(() {
                      submitting = false;
                      localErr = '회원 생성에 실패했습니다.';
                    });
                    if (mounted) {
                      setState(() => _busy = false);
                    }
                    return;
                  }

                  try {
                    final uid = (res['uid'] ?? '').toString();
                    final email =
                    (res['email'] ?? '$id@test.com').toString();

                    await setProgress(
                      setSB,
                      0.82,
                      '회원 정보 저장 중...',
                      subLabel: 'Firestore에 회원 정보를 저장하고 있습니다.',
                    );

                    final userPayload = <String, dynamic>{
                      'id': id,
                      'email': email,
                      'role': roleValue,
                      'plainPassword': pw,
                      'updatedAt': FieldValue.serverTimestamp(),
                    };
                    if (roleValue == 'staff') {
                      userPayload.addAll({
                        'staffGrade': staffGrade,
                        'priceGrade': staffGrade,
                        'commissionPercent': commissionPercent,
                      });
                    }

                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(uid)
                        .set(userPayload, SetOptions(merge: true));

                    await setProgress(
                      setSB,
                      1.0,
                      '회원 추가 완료',
                      subLabel: '잠시 후 창이 닫힙니다.',
                      delayMs: 350,
                    );

                    _setMsg('추가 완료');
                    if (context.mounted) {
                      Navigator.pop(context);
                    }
                  } catch (e) {
                    setSB(() {
                      submitting = false;
                      localErr = '추가 후 저장 실패: $e';
                    });
                  } finally {
                    if (mounted) {
                      setState(() => _busy = false);
                    }
                  }
                },
                child: const Text('추가'),
              ),
            ],
          );
        },
      ),
    );

    idC.dispose();
    pwC.dispose();
    commissionC.dispose();
  }

  Future<void> _showEditUserDialog({
    required bool canManage,
    required String uid,
    required String email,
    required String id,
    required String role,
    required String plainPassword,
    required int staffGrade,
    required double commissionPercent,
  }) async {
    if (!canManage) {
      _setMsg('권한 없음');
      return;
    }

    final roleC = ValueNotifier<String>(role.isEmpty ? 'staff' : role);
    final pwC = TextEditingController(text: plainPassword);
    int staffGradeValue = _normalizeStaffPriceGrade(staffGrade);
    final commissionC = TextEditingController(
      text: _commissionInputText(commissionPercent),
    );
    bool obscure = true;
    String? localErr;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (context, setSB) {
          final cs = Theme.of(context).colorScheme;

          return AlertDialog(
            title: const Text('회원 편집'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      email,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  ValueListenableBuilder<String>(
                    valueListenable: roleC,
                    builder: (_, v, __) => DropdownButtonFormField<String>(
                      value: v,
                      decoration: const InputDecoration(labelText: '권한(role)'),
                      items: const [
                        DropdownMenuItem(value: 'staff', child: Text('staff')),
                        DropdownMenuItem(value: 'admin', child: Text('admin')),
                        DropdownMenuItem(
                          value: 'super_admin',
                          child: Text('super_admin'),
                        ),
                      ],
                      onChanged: (x) => setSB(() => roleC.value = x ?? 'staff'),
                    ),
                  ),
                  if (roleC.value == 'staff') ...[
                    const SizedBox(height: 10),
                    DropdownButtonFormField<int>(
                      value: staffGradeValue,
                      decoration: const InputDecoration(labelText: '직원 등급'),
                      items: const [
                        DropdownMenuItem(value: 1, child: Text('1등급')),
                        DropdownMenuItem(value: 2, child: Text('2등급')),
                        DropdownMenuItem(value: 3, child: Text('3등급')),
                      ],
                      onChanged: (v) => setSB(() => staffGradeValue = v ?? 1),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: commissionC,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                      decoration: const InputDecoration(
                        labelText: '수수료 (%)',
                        helperText: '예: 10 또는 12.5',
                      ),
                      style: TextStyle(color: cs.onSurface),
                    ),
                  ],
                  const SizedBox(height: 10),
                  TextField(
                    controller: pwC,
                    obscureText: obscure,
                    decoration: InputDecoration(
                      labelText: '비밀번호(표시용)',
                      helperText:
                      '※ 이 화면에서 바꾸는 값은 Firestore에 저장되는 표시용 pw 입니다.',
                      suffixIcon: IconButton(
                        icon: Icon(
                          obscure ? Icons.visibility_off : Icons.visibility,
                        ),
                        onPressed: () => setSB(() => obscure = !obscure),
                      ),
                    ),
                    style: TextStyle(color: cs.onSurface),
                  ),
                  if (localErr != null) ...[
                    const SizedBox(height: 10),
                    Text(localErr!, style: const TextStyle(color: Colors.red)),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: _busy
                    ? null
                    : () async {
                  final newRole = roleC.value.trim();
                  final newPw = pwC.text;
                  final newStaffGrade = _normalizeStaffPriceGrade(staffGradeValue);
                  final newCommissionPercent = _normalizeCommissionPercent(commissionC.text);

                  if (newRole.isEmpty) {
                    setSB(() => localErr = '권한을 선택하세요.');
                    return;
                  }

                  setState(() {
                    _busy = true;
                    _msg = null;
                  });

                  try {
                    final userPayload = <String, dynamic>{
                      'id': id,
                      'email': email,
                      'role': newRole,
                      'plainPassword': newPw,
                      'updatedAt': FieldValue.serverTimestamp(),
                    };
                    if (newRole == 'staff') {
                      userPayload.addAll({
                        'staffGrade': newStaffGrade,
                        'priceGrade': newStaffGrade,
                        'commissionPercent': newCommissionPercent,
                      });
                    } else {
                      userPayload.addAll({
                        'staffGrade': FieldValue.delete(),
                        'priceGrade': FieldValue.delete(),
                        'commissionPercent': FieldValue.delete(),
                      });
                    }

                    await FirebaseFirestore.instance
                        .collection('users')
                        .doc(uid)
                        .set(userPayload, SetOptions(merge: true));

                    _setMsg('편집 완료');
                    if (context.mounted) Navigator.pop(context);
                  } catch (e) {
                    setSB(() => localErr = '편집 실패: $e');
                  } finally {
                    if (mounted) setState(() => _busy = false);
                  }
                },
                child: const Text('저장'),
              ),
            ],
          );
        },
      ),
    );

    roleC.dispose();
    pwC.dispose();
    commissionC.dispose();
  }

  Future<void> _deleteUser({
    required bool canManage,
    required String uid,
    required String email,
  }) async {
    if (!canManage) {
      _setMsg('권한 없음');
      return;
    }

    bool deleting = false;
    double progress = 0.0;
    String progressLabel = '회원 삭제 준비 중...';
    String progressSubLabel = '삭제 요청을 준비하고 있습니다.';
    String? localErr;

    Future<void> setProgress(
        StateSetter setSB,
        double value,
        String label, {
          String? subLabel,
          int delayMs = 220,
        }) async {
      if (!mounted) return;
      setSB(() {
        progress = value;
        progressLabel = label;
        if (subLabel != null) {
          progressSubLabel = subLabel;
        }
      });
      await Future.delayed(Duration(milliseconds: delayMs));
    }

    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => StatefulBuilder(
        builder: (context, setSB) {
          return AlertDialog(
            title: const Text('회원 삭제'),
            content: AnimatedSwitcher(
              duration: const Duration(milliseconds: 280),
              switchInCurve: Curves.easeOut,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, animation) {
                return SizeTransition(
                  sizeFactor: animation,
                  axisAlignment: -1,
                  child: FadeTransition(
                    opacity: animation,
                    child: child,
                  ),
                );
              },
              child: deleting
                  ? _buildDialogLoadingBody(
                key: const ValueKey('delete_loading'),
                context: context,
                icon: Icons.delete_forever_rounded,
                progress: progress,
                title: progressLabel,
                subtitle: progressSubLabel,
              )
                  : Column(
                key: const ValueKey('delete_confirm'),
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$email\n\n정말 삭제할까요?'),
                  if (localErr != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      localErr!,
                      style: const TextStyle(color: Colors.red),
                    ),
                  ],
                ],
              ),
            ),
            actions: deleting
                ? [
              TextButton(
                onPressed: null,
                child: const Text('삭제 중...'),
              ),
            ]
                : [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('취소'),
              ),
              FilledButton(
                onPressed: () async {
                  setState(() {
                    _busy = true;
                    _msg = null;
                  });

                  setSB(() {
                    deleting = true;
                    progress = 0.10;
                    progressLabel = '회원 삭제 준비 중...';
                    progressSubLabel = '삭제 요청을 시작하고 있습니다.';
                    localErr = null;
                  });

                  final res = await _guard<Map<String, dynamic>>(
                        () async {
                      await setProgress(
                        setSB,
                        0.30,
                        '삭제 요청 전송 중...',
                        subLabel: '서버에 회원 삭제 요청을 보내고 있습니다.',
                      );

                      final result = await _postAdminApi(
                        DELETE_USER_URL,
                        {'uid': uid},
                      );

                      await setProgress(
                        setSB,
                        0.78,
                        '삭제 반영 중...',
                        subLabel: '계정 삭제 결과를 확인하고 있습니다.',
                      );

                      return result;
                    },
                    title: '회원 삭제 API 실패',
                  );

                  if (res == null) {
                    setSB(() {
                      deleting = false;
                      localErr = '회원 삭제에 실패했습니다.';
                    });
                    if (mounted) {
                      setState(() => _busy = false);
                    }
                    return;
                  }

                  await setProgress(
                    setSB,
                    1.0,
                    '회원 삭제 완료',
                    subLabel: '잠시 후 창이 닫힙니다.',
                    delayMs: 350,
                  );

                  if (context.mounted) {
                    Navigator.pop(context, true);
                  }
                },
                child: const Text('삭제'),
              ),
            ],
          );
        },
      ),
    );

    if (ok == true) {
      _setMsg('삭제 완료');
    }

    if (mounted) {
      setState(() => _busy = false);
    }
  }

  String _idOnly(String email, String fallbackId) {
    final e = email.trim();
    if (e.contains('@')) return e.split('@').first;
    return fallbackId.trim().isEmpty ? e : fallbackId.trim();
  }

  Widget _roleBadge(String role) {
    final cs = Theme.of(context).colorScheme;

    Color tone;
    if (role == 'super_admin') {
      tone = Colors.purple;
    } else if (role == 'admin') {
      tone = Colors.blue;
    } else {
      tone = cs.onSurface.withOpacity(0.55);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: tone.withOpacity(0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: tone.withOpacity(0.30)),
      ),
      child: Text(
        role.isEmpty ? 'staff' : role,
        style: TextStyle(
          fontWeight: FontWeight.w900,
          fontSize: 12.5,
          color: tone,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomSafe = MediaQuery.of(context).viewPadding.bottom;
    final divider = Theme.of(context).dividerColor;
    final cs = Theme.of(context).colorScheme;

    final canManage = _myRoleValue == 'super_admin';

    return Scaffold(
      appBar: AppBar(
        title: const Text('회원 관리'),
        actions: [
          if (_roleLoaded && canManage)
            IconButton(
              tooltip: '회원 추가',
              onPressed:
              _busy ? null : () => _showAddUserDialog(canManage: canManage),
              icon: const Icon(Icons.person_add_alt_1),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(14, 14, 14, bottomSafe + 14),
          child: Column(
            children: [
              if (!_roleLoaded) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.onSurface.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: divider),
                  ),
                  child: Text(
                    '권한 확인 중...',
                    style: TextStyle(
                      color: cs.onSurface.withOpacity(0.8),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              if (_msg != null) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _msg!.contains('완료')
                        ? Colors.green.withOpacity(0.12)
                        : Colors.red.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: divider),
                  ),
                  child: Text(_msg!, style: TextStyle(color: cs.onSurface)),
                ),
                const SizedBox(height: 10),
              ],
              Expanded(
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: safeQuerySnapshots(
                    FirebaseFirestore.instance.collection('users'),
                  ),
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final docs = snap.data!.docs;

                    if (docs.isEmpty) {
                      return Center(
                        child: Text(
                          '회원이 없습니다.',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: cs.onSurface.withOpacity(0.70),
                          ),
                        ),
                      );
                    }

                    return LayoutBuilder(
                      builder: (context, c) {
                        final maxW = c.maxWidth;
                        const targetCardW = 210.0;
                        final crossAxisCount =
                        (maxW / targetCardW).floor().clamp(2, 6);

                        return GridView.builder(
                          padding: const EdgeInsets.only(top: 2),
                          gridDelegate:
                          SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: crossAxisCount,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            childAspectRatio: 0.75,
                          ),
                          itemCount: docs.length,
                          itemBuilder: (context, i) {
                            final d = docs[i];
                            final data = d.data();
                            final uid = d.id;

                            final email = (data['email'] ?? '').toString();
                            final id = (data['id'] ?? '').toString();
                            final role = (data['role'] ?? 'staff').toString();
                            final pw =
                            (data['plainPassword'] ?? '(미저장)').toString();
                            final staffGrade = _normalizeStaffPriceGrade(
                              data['staffGrade'] ?? data['priceGrade'] ?? 1,
                            );
                            final commissionPercent = _normalizeCommissionPercent(
                              data['commissionPercent'],
                            );

                            final idOnly = _idOnly(email, id);

                            return _UserCard(
                              idOnly: idOnly,
                              role: role,
                              password: pw,
                              staffGrade: staffGrade,
                              commissionLabel: _commissionLabel(commissionPercent),
                              gradeLabel: _staffPriceGradeLabel(staffGrade),
                              canManage: canManage,
                              busy: _busy,
                              onEdit: () => _showEditUserDialog(
                                canManage: canManage,
                                uid: uid,
                                email: email,
                                id: id,
                                role: role,
                                plainPassword: pw == '(미저장)' ? '' : pw,
                                staffGrade: staffGrade,
                                commissionPercent: commissionPercent,
                              ),
                              onDelete: () => _deleteUser(
                                canManage: canManage,
                                uid: uid,
                                email:
                                email.isEmpty ? '$idOnly@test.com' : email,
                              ),
                              roleBadge: _roleBadge,
                            );
                          },
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _UserCard extends StatelessWidget {
  final String idOnly;
  final String role;
  final String password;
  final int staffGrade;
  final String commissionLabel;
  final String gradeLabel;
  final bool canManage;
  final bool busy;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Widget Function(String role) roleBadge;

  const _UserCard({
    required this.idOnly,
    required this.role,
    required this.password,
    required this.staffGrade,
    required this.commissionLabel,
    required this.gradeLabel,
    required this.canManage,
    required this.busy,
    required this.onEdit,
    required this.onDelete,
    required this.roleBadge,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final divider = Theme.of(context).dividerColor;

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        border: Border.all(color: divider.withOpacity(0.9)),
        borderRadius: BorderRadius.circular(12),
        color: cs.surface,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  idOnly,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 14.5,
                    color: cs.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              if (canManage)
                PopupMenuButton<String>(
                  tooltip: '메뉴',
                  enabled: !busy,
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  icon: Icon(
                    Icons.more_vert,
                    color: cs.onSurface.withOpacity(0.85),
                  ),
                  onSelected: (v) {
                    if (v == 'edit') onEdit();
                    if (v == 'delete') onDelete();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('편집')),
                    PopupMenuItem(value: 'delete', child: Text('삭제')),
                  ],
                )
              else
                Icon(
                  Icons.more_vert,
                  size: 18,
                  color: cs.onSurface.withOpacity(0.25),
                ),
            ],
          ),
          const SizedBox(height: 8),
          const Spacer(),
          Center(child: roleBadge(role)),
          if (role == 'staff') ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: cs.primary.withOpacity(0.06),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: divider.withOpacity(0.9)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '등급: $gradeLabel',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      color: cs.onSurface,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '수수료: $commissionLabel',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 12.5,
                      color: cs.onSurface.withOpacity(0.82),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const Spacer(),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.bottomRight,
            child: Text(
              '비밀번호: ${password.isEmpty ? '(미저장)' : password}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 12.5,
                color: cs.onSurface.withOpacity(0.80),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
