// lib/pages/login_page.dart
// 멀티윈도우 안정화 버전
// - 화면에는 @test.com 이 절대 안보임
// - 실제 로그인 시에는 자동으로 @test.com 붙여서 FirebaseAuth 로그인
// - 로그인 성공 후 직접 Navigator 로 GatePage 이동하지 않음
//   -> main.dart 의 _RootRouter 가 auth 상태를 보고 전환

import 'package:flutter/material.dart';
import 'package:firebase_auth/firebase_auth.dart';

import '../widgets/wave_text.dart';

class LoginPage extends StatefulWidget {
  const LoginPage({super.key});

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  static const String _domain = '@test.com';

  final _userC = TextEditingController();
  final _pwC = TextEditingController();

  bool _obscure = true;
  bool _loading = false;
  String? _error;

  @override
  void dispose() {
    _userC.dispose();
    _pwC.dispose();
    super.dispose();
  }

  String _buildEmail(String raw) {
    var u = raw.trim().toLowerCase();
    if (u.isEmpty) return '';

    if (u.contains('@')) {
      u = u.split('@').first.trim();
    }
    if (u.isEmpty) return '';

    return '$u$_domain';
  }

  String _errorTextFromCode(String code) {
    final c = code.toLowerCase();

    if (c == 'invalid-credential' ||
        c == 'wrong-password' ||
        c == 'user-not-found') {
      return '아이디 또는 비밀번호가 올바르지 않습니다.';
    }
    if (c == 'invalid-email') {
      return '아이디 형식이 올바르지 않습니다.';
    }
    if (c == 'user-disabled') {
      return '이 계정은 비활성화 상태입니다.';
    }
    if (c == 'too-many-requests') {
      return '시도 횟수가 많습니다. 잠시 후 다시 시도해 주세요.';
    }
    if (c.contains('network')) {
      return '네트워크 오류입니다. 인터넷 연결을 확인해 주세요.';
    }
    return '로그인에 실패했습니다. ($code)';
  }

  Future<void> _login() async {
    if (_loading) return;

    setState(() {
      _error = null;
      _loading = true;
    });

    final email = _buildEmail(_userC.text);
    final pw = _pwC.text;

    if (email.isEmpty || pw.isEmpty) {
      setState(() {
        _loading = false;
        _error = '아이디와 비밀번호를 입력해 주세요.';
      });
      return;
    }

    try {
      await FirebaseAuth.instance.signInWithEmailAndPassword(
        email: email,
        password: pw,
      );

      if (!mounted) return;

      // 여기서 직접 GatePage 로 이동하지 않음.
      // main.dart 의 _RootRouter 가 auth 상태 변경을 감지해서 전환한다.
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      setState(() => _error = _errorTextFromCode(e.code));
    } catch (_) {
      if (!mounted) return;
      setState(() => _error = '로그인에 실패했습니다.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 14),
                  const WaveText(
                    text: 'Product',
                    loop: false,
                    amplitude: 7,
                    speed: 1.2,
                    style: TextStyle(
                      fontSize: 42,
                      fontWeight: FontWeight.w300,
                      letterSpacing: 2.2,
                      color: Colors.black,
                    ),
                  ),
                  const SizedBox(height: 28),
                  _minimalInput(
                    controller: _userC,
                    label: '아이디',
                    hint: '아이디를 입력하세요',
                    textInputAction: TextInputAction.next,
                  ),
                  const SizedBox(height: 14),
                  _minimalInput(
                    controller: _pwC,
                    label: '비밀번호',
                    hint: '비밀번호를 입력하세요',
                    obscureText: _obscure,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _login(),
                    suffixIcon: IconButton(
                      onPressed: () => setState(() => _obscure = !_obscure),
                      icon: Icon(
                        _obscure ? Icons.visibility_off : Icons.visibility,
                      ),
                      tooltip: _obscure ? '비밀번호 보기' : '비밀번호 숨기기',
                    ),
                  ),
                  const SizedBox(height: 22),
                  SizedBox(
                    width: double.infinity,
                    height: 48,
                    child: FilledButton(
                      onPressed: _loading ? null : _login,
                      child: _loading
                          ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                          : const Text(
                        '로그인',
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(_error!, style: const TextStyle(color: Colors.red)),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _minimalInput({
    required TextEditingController controller,
    required String label,
    required String hint,
    bool obscureText = false,
    Widget? suffixIcon,
    TextInputAction? textInputAction,
    ValueChanged<String>? onSubmitted,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontWeight: FontWeight.w800,
            fontSize: 13,
            color: Colors.black,
          ),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          obscureText: obscureText,
          textInputAction: textInputAction,
          onSubmitted: onSubmitted,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 15,
            color: Colors.black,
          ),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: Colors.black.withOpacity(0.35)),
            suffixIcon: suffixIcon,
            isDense: true,
            contentPadding:
            const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            enabledBorder: UnderlineInputBorder(
              borderSide: BorderSide(color: Colors.black.withOpacity(0.18)),
            ),
            focusedBorder: UnderlineInputBorder(
              borderSide: BorderSide(
                color: Colors.black.withOpacity(0.55),
                width: 1.2,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
