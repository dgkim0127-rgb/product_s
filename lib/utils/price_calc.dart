import 'dart:math';

enum MaterialType { k18, k14, k10, silver }

double _coef(MaterialType t) {
  switch (t) {
    case MaterialType.k18:
      return 0.825;
    case MaterialType.k14:
      return 0.6435;
    case MaterialType.k10:
      return 0.4587;
    case MaterialType.silver:
      return 1.2;
  }
}

/// ✅ 1,000원 단위 반올림
int roundTo1000(int won) {
  if (won <= 0) return 0;
  return ((won / 1000).round()) * 1000;
}

/// 재질가(원) = g중량 * coef / 3.75 * (한돈 시세)
/// ※ 재질가는 원 단위 유지 (정밀 계산용)
int calcMaterialWon({
  required MaterialType type,
  required double weightG,
  required int goldRateWonPerDon,   // 순금 한돈 시세
  required int silverRateWonPerDon, // 순은 한돈 시세
}) {
  if (weightG <= 0) return 0;

  final rate = (type == MaterialType.silver)
      ? silverRateWonPerDon.toDouble()
      : goldRateWonPerDon.toDouble();

  final value = weightG * _coef(type) / 3.75 * rate;
  return value.round();
}

/// 기본 제품가(원) = 재질가 + 공임 + 마진
int calcBaseProductWon({
  required int materialWon,
  required int laborWon,
  required int marginWon,
}) {
  return max(0, materialWon + laborWon + marginWon);
}

/// ✅ 최종 판매가(원)
/// 기본 제품가 * 1.1 (10% 추가) → 1,000원 단위 반올림
int calcFinalPriceWon({
  required int baseProductWon,
}) {
  final raw = (baseProductWon * 1.1).round();
  return roundTo1000(raw);
}

/// 수수료(원) = 마진의 10% + 추가수수료
/// ※ 필요 시 1,000원 단위 반올림
int calcCommissionWon({
  required int marginWon,
  required int commissionExtraWon,
}) {
  final base = (marginWon * 0.10).round();
  return roundTo1000(max(0, base + commissionExtraWon));
}
