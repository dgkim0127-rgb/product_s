double? parseKoreanPrice(String raw) {
  if (raw.trim().isEmpty) return null;

  // 공백 제거
  String text = raw.replaceAll(' ', '');

  bool hasMan = false;

  // '만원' / '만' 처리
  if (text.contains('만원')) {
    hasMan = true;
    text = text.replaceAll('만원', '');
  } else if (text.contains('만')) {
    hasMan = true;
    text = text.replaceAll('만', '');
  }

  // 숫자 + 소수점만 남김 (원, ₩, 콤마, 백슬래시 등 제거)
  text = text.replaceAll(RegExp(r'[^0-9.]'), '');

  if (text.isEmpty) return null;

  final value = double.tryParse(text);
  if (value == null) return null;

  return hasMan ? value * 10000 : value;
}

String formatWon(double v) {
  final s = v.toStringAsFixed(0);
  return s.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
}
