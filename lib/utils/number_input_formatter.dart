// lib/utils/number_input_formatter.dart
// ✅ 숫자 입력 중 자동 콤마(1,000) 넣어주는 Formatter
// - 공임/마진/수수료 같은 "원" 입력칸에 사용
// - digitsOnly 와 같이 쓰면 가장 안정적
//
// 사용 예:
// inputFormatters: [
//   FilteringTextInputFormatter.digitsOnly,
//   ThousandsSeparatorInputFormatter(),
// ]

import 'package:flutter/services.dart';

class ThousandsSeparatorInputFormatter extends TextInputFormatter {
  const ThousandsSeparatorInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue,
      TextEditingValue newValue,
      ) {
    final raw = newValue.text;

    // 빈 값은 그대로
    if (raw.isEmpty) {
      return newValue.copyWith(text: '', selection: const TextSelection.collapsed(offset: 0));
    }

    // 숫자만 남김(기존 콤마/공백 제거)
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');

    if (digits.isEmpty) {
      return const TextEditingValue(
        text: '',
        selection: TextSelection.collapsed(offset: 0),
      );
    }

    final formatted = _formatWithComma(digits);

    // ✅ 커서 위치 계산:
    // "사용자가 입력한 위치 기준"으로 콤마가 추가되면서 커서가 튀지 않게 맞춤
    final oldCursor = newValue.selection.baseOffset.clamp(0, raw.length);

    // 커서 왼쪽에 있던 "숫자 개수"를 기준으로 새 커서 위치를 잡는다
    final leftPart = raw.substring(0, oldCursor);
    final leftDigitsCount = leftPart.replaceAll(RegExp(r'[^0-9]'), '').length;

    final newCursor = _cursorOffsetForDigitsCount(formatted, leftDigitsCount);

    return TextEditingValue(
      text: formatted,
      selection: TextSelection.collapsed(offset: newCursor),
      composing: TextRange.empty,
    );
  }

  String _formatWithComma(String digits) {
    // 앞의 0은 그대로 허용(사용자가 0 입력하는 경우)
    // 숫자가 커져도 안전하게 처리
    final sb = StringBuffer();
    final len = digits.length;

    for (int i = 0; i < len; i++) {
      final idxFromEnd = len - i;
      sb.write(digits[i]);

      // 뒤에서 3자리마다 콤마 (단, 마지막 문자는 제외)
      if (idxFromEnd > 1 && idxFromEnd % 3 == 1) {
        sb.write(',');
      }
    }

    return sb.toString();
  }

  int _cursorOffsetForDigitsCount(String formatted, int digitsCountLeft) {
    if (digitsCountLeft <= 0) return 0;
    int count = 0;
    for (int i = 0; i < formatted.length; i++) {
      final ch = formatted[i];
      if (ch != ',') count++;
      if (count >= digitsCountLeft) return i + 1;
    }
    return formatted.length;
  }
}
