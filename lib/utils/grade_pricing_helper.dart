import 'package:cloud_firestore/cloud_firestore.dart';

int normalizeStaffGrade(dynamic v, [int fallback = 3]) {
  if (v is num) return v.toInt().clamp(1, 3);
  if (v is String) {
    final parsed = int.tryParse(v.trim());
    if (parsed != null) return parsed.clamp(1, 3);
  }
  return fallback.clamp(1, 3);
}

int? optionalStaffGrade(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt().clamp(1, 3);
  if (v is String) {
    final parsed = int.tryParse(v.trim());
    if (parsed != null) return parsed.clamp(1, 3);
  }
  return null;
}

int intFromDynamic(dynamic v, [int fallback = 0]) {
  if (v is num) return v.toInt();
  if (v is String) {
    final cleaned = v.replaceAll(',', '').replaceAll('원', '').trim();
    final parsed = int.tryParse(cleaned);
    if (parsed != null) return parsed;
  }
  return fallback;
}

double doubleFromDynamic(dynamic v, [double fallback = 0]) {
  if (v is num) return v.toDouble();
  if (v is String) {
    final cleaned = v
        .replaceAll(',', '')
        .replaceAll('g', '')
        .replaceAll('G', '')
        .replaceAll('그램', '')
        .trim();
    final parsed = double.tryParse(cleaned);
    if (parsed != null) return parsed;
  }
  return fallback;
}

Iterable<String> gradeKeyCandidates(int grade) sync* {
  final g = normalizeStaffGrade(grade);
  yield '$g';
  yield 'g$g';
  yield 'grade$g';
  yield 'grade_$g';
  yield 'lv$g';
  yield 'level$g';
  yield '${g}등급';
}

int? gradeValueFromDynamic(dynamic raw, int grade) {
  if (raw is! Map) return null;
  final normalized = <String, dynamic>{};
  raw.forEach((key, value) {
    normalized[key.toString().trim().toLowerCase().replaceAll(' ', '')] = value;
  });
  for (final key in gradeKeyCandidates(grade)) {
    final value = normalized[key.trim().toLowerCase().replaceAll(' ', '')];
    if (value == null) continue;
    return intFromDynamic(value);
  }
  return null;
}

Map<String, dynamic>? pricingRowForGrade(Map<String, dynamic> data, int grade) {
  final raw = data['pricingByGrade'];
  if (raw is! List || raw.isEmpty) return null;

  final targetRank = normalizeStaffGrade(grade) - 1;
  Map<String, dynamic>? defaultRow;
  Map<String, dynamic>? firstRow;

  for (final item in raw) {
    if (item is! Map) continue;
    final row = Map<String, dynamic>.from(item as Map);
    firstRow ??= row;
    if (row['isDefault'] == true) defaultRow ??= row;
    final rank = (row['rank'] as num?)?.toInt();
    if (rank != null && rank == targetRank) return row;
  }

  if (targetRank >= 0 && targetRank < raw.length) {
    final row = raw[targetRank];
    if (row is Map) return Map<String, dynamic>.from(row as Map);
  }

  return defaultRow ?? firstRow;
}

List<Map<String, dynamic>> normalizedPricingRowsFromData(Map<String, dynamic> data) {
  final selectedIndex = selectedPricingGradeIndexFromData(data);
  final rows = List.generate(3, (index) {
    return <String, dynamic>{
      'label': '${index + 1}등급',
      'rank': index,
      'isDefault': index == selectedIndex,
      'gold': <String, dynamic>{
        'laborWon': intFromDynamic(data['laborWonGold'], intFromDynamic(data['laborWon'])),
        'marginWon': intFromDynamic(data['marginWonGold'], intFromDynamic(data['marginWon'])),
        'feeWon': intFromDynamic(data['feeWonGold'], intFromDynamic(data['feeWon'])),
      },
      'silver': <String, dynamic>{
        'laborWon': intFromDynamic(data['laborWonSilver']),
        'marginWon': intFromDynamic(data['marginWonSilver']),
        'feeWon': intFromDynamic(data['feeWonSilver'], intFromDynamic(data['feeWon'])),
      },
    };
  });

  final raw = data['pricingByGrade'];
  if (raw is List && raw.isNotEmpty) {
    for (int i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is! Map) continue;
      final row = Map<String, dynamic>.from(item as Map);
      final rank = ((row['rank'] as num?)?.toInt() ?? i).clamp(0, 2);
      final gold = (row['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final silver = (row['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      rows[rank] = <String, dynamic>{
        'label': (row['label'] ?? '${rank + 1}등급').toString(),
        'rank': rank,
        'isDefault': rank == selectedIndex,
        'gold': <String, dynamic>{
          'laborWon': intFromDynamic(gold['laborWon'], intFromDynamic(data['laborWonGold'], intFromDynamic(data['laborWon']))),
          'marginWon': intFromDynamic(gold['marginWon'], intFromDynamic(data['marginWonGold'], intFromDynamic(data['marginWon']))),
          'feeWon': intFromDynamic(gold['feeWon'], intFromDynamic(data['feeWonGold'], intFromDynamic(data['feeWon']))),
        },
        'silver': <String, dynamic>{
          'laborWon': intFromDynamic(silver['laborWon'], intFromDynamic(data['laborWonSilver'])),
          'marginWon': intFromDynamic(silver['marginWon'], intFromDynamic(data['marginWonSilver'])),
          'feeWon': intFromDynamic(silver['feeWon'], intFromDynamic(data['feeWonSilver'], intFromDynamic(data['feeWon']))),
        },
      };
    }
  }

  return rows;
}

int selectedPricingGradeIndexFromData(Map<String, dynamic> data) {
  final saved = data['selectedPricingGradeIndex'];
  if (saved is num) return saved.toInt().clamp(0, 2);
  final raw = data['pricingByGrade'];
  if (raw is List) {
    for (final item in raw) {
      if (item is! Map) continue;
      final row = Map<String, dynamic>.from(item as Map);
      if (row['isDefault'] == true) {
        final rank = (row['rank'] as num?)?.toInt();
        if (rank != null) return rank.clamp(0, 2);
      }
    }
  }
  return 0;
}

Map<String, dynamic> selectedPricingRowFromData(Map<String, dynamic> data) {
  final rows = normalizedPricingRowsFromData(data);
  return rows[selectedPricingGradeIndexFromData(data)];
}

double goldRatio(String material) {
  switch (material.trim().toLowerCase()) {
    case '24k':
      return 1.0;
    case '18k':
      return 0.825;
    case '14k':
      return 0.6435;
    case '10k':
      return 0.45837;
    default:
      return 0.0;
  }
}

int roundTo1000(int value) => ((value / 1000).round()) * 1000;

int applyTaxAndRound(int preTaxWon) => roundTo1000((preTaxWon * 1.1).round());

int calcFinalPriceWonGold({
  required int goldRateWon,
  required String material,
  required double weightG,
  required int laborWon,
  required int marginWon,
}) {
  final ratio = goldRatio(material);
  if (goldRateWon <= 0 || weightG <= 0 || ratio <= 0) return 0;
  final materialWon = (((goldRateWon * ratio) / 3.75) * weightG).round();
  return applyTaxAndRound(materialWon + laborWon + marginWon);
}

int calcFinalPriceWonSilver({
  required int silverRateWon,
  required double weightG,
  required int laborWon,
  required int marginWon,
}) {
  if (silverRateWon <= 0 || weightG <= 0) return 0;
  final materialWon = (((silverRateWon * 1.2) / 3.75) * weightG).round();
  return applyTaxAndRound(materialWon + laborWon + marginWon);
}

bool isGradeBackfillNeeded(Map<String, dynamic> data) {
  final requiredMapKeys = <String>[
    'laborWonGoldByGrade',
    'marginWonGoldByGrade',
    'feeWonGoldByGrade',
    'laborWonSilverByGrade',
    'marginWonSilverByGrade',
    'feeWonSilverByGrade',
    'expectedPrice24kWonByGrade',
    'expectedPrice18kWonByGrade',
    'expectedPrice14kWonByGrade',
    'expectedPrice10kWonByGrade',
    'expectedPriceSilverWonByGrade',
  ];

  for (final key in requiredMapKeys) {
    final raw = data[key];
    if (raw is! Map || raw.isEmpty) return true;
    for (int grade = 1; grade <= 3; grade++) {
      if (gradeValueFromDynamic(raw, grade) == null) return true;
    }
  }

  if (data['pricingByGrade'] is! List) return true;
  final selectedIndex = data['selectedPricingGradeIndex'];
  if (selectedIndex is! num) return true;
  final selectedLabel = (data['selectedPricingGradeLabel'] ?? '').toString().trim();
  if (selectedLabel.isEmpty) return true;
  return false;
}

Map<String, dynamic> buildGradeBackfillPayload(
    Map<String, dynamic> data, {
      required int goldWon,
      required int silverWon,
      required int maxSilverWon,
    }) {
  final rows = normalizedPricingRowsFromData(data);
  final selectedIndex = selectedPricingGradeIndexFromData(data);
  final selectedRow = rows[selectedIndex];
  final selectedLabel = (selectedRow['label'] ?? '${selectedIndex + 1}등급').toString();

  final weights = (data['weightByMaterial'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
  final w24 = doubleFromDynamic(weights['24k']);
  final w18 = doubleFromDynamic(weights['18k']);
  final w14 = doubleFromDynamic(weights['14k']);
  final w10 = doubleFromDynamic(weights['10k']);
  final ws = doubleFromDynamic(weights['silver']);

  final useHighestSilver = data['highestPriceFixed'] == true ||
      (data['silverPriceMode'] ?? '').toString().trim() == 'highest';
  final manualSilverPriceWon = intFromDynamic(data['silverManualPriceWon']);

  final laborWonGoldByGrade = <String, dynamic>{};
  final marginWonGoldByGrade = <String, dynamic>{};
  final feeWonGoldByGrade = <String, dynamic>{};
  final laborWonSilverByGrade = <String, dynamic>{};
  final marginWonSilverByGrade = <String, dynamic>{};
  final feeWonSilverByGrade = <String, dynamic>{};
  final expectedPrice24kWonByGrade = <String, dynamic>{};
  final expectedPrice18kWonByGrade = <String, dynamic>{};
  final expectedPrice14kWonByGrade = <String, dynamic>{};
  final expectedPrice10kWonByGrade = <String, dynamic>{};
  final expectedPriceSilverWonByGrade = <String, dynamic>{};

  for (int index = 0; index < rows.length; index++) {
    final row = rows[index];
    final gold = (row['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final silver = (row['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    final gradeKey = 'grade${index + 1}';

    final laborGold = intFromDynamic(gold['laborWon']);
    final marginGold = intFromDynamic(gold['marginWon']);
    final feeGold = intFromDynamic(gold['feeWon']);
    final laborSilver = intFromDynamic(silver['laborWon']);
    final marginSilver = intFromDynamic(silver['marginWon']);
    final feeSilver = intFromDynamic(silver['feeWon']);

    laborWonGoldByGrade[gradeKey] = laborGold;
    marginWonGoldByGrade[gradeKey] = marginGold;
    feeWonGoldByGrade[gradeKey] = feeGold;
    laborWonSilverByGrade[gradeKey] = laborSilver;
    marginWonSilverByGrade[gradeKey] = marginSilver;
    feeWonSilverByGrade[gradeKey] = feeSilver;

    expectedPrice24kWonByGrade[gradeKey] = calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '24k',
      weightG: w24,
      laborWon: laborGold,
      marginWon: marginGold,
    );
    expectedPrice18kWonByGrade[gradeKey] = calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '18k',
      weightG: w18,
      laborWon: laborGold,
      marginWon: marginGold,
    );
    expectedPrice14kWonByGrade[gradeKey] = calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '14k',
      weightG: w14,
      laborWon: laborGold,
      marginWon: marginGold,
    );
    expectedPrice10kWonByGrade[gradeKey] = calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '10k',
      weightG: w10,
      laborWon: laborGold,
      marginWon: marginGold,
    );
    expectedPriceSilverWonByGrade[gradeKey] = calcFinalPriceWonSilver(
      silverRateWon: useHighestSilver ? maxSilverWon : silverWon,
      weightG: ws,
      laborWon: laborSilver,
      marginWon: marginSilver,
    );
  }

  final selectedGold = (selectedRow['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
  final selectedSilver = (selectedRow['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
  final selectedGradeKey = 'grade${selectedIndex + 1}';
  final selectedSilverCalculated = intFromDynamic(expectedPriceSilverWonByGrade[selectedGradeKey]);

  return <String, dynamic>{
    'laborWonGoldByGrade': laborWonGoldByGrade,
    'marginWonGoldByGrade': marginWonGoldByGrade,
    'feeWonGoldByGrade': feeWonGoldByGrade,
    'laborWonSilverByGrade': laborWonSilverByGrade,
    'marginWonSilverByGrade': marginWonSilverByGrade,
    'feeWonSilverByGrade': feeWonSilverByGrade,
    'expectedPrice24kWonByGrade': expectedPrice24kWonByGrade,
    'expectedPrice18kWonByGrade': expectedPrice18kWonByGrade,
    'expectedPrice14kWonByGrade': expectedPrice14kWonByGrade,
    'expectedPrice10kWonByGrade': expectedPrice10kWonByGrade,
    'expectedPriceSilverWonByGrade': expectedPriceSilverWonByGrade,
    'pricingByGrade': rows,
    'selectedPricingGradeIndex': selectedIndex,
    'selectedPricingGradeLabel': selectedLabel,
    'laborWonGold': intFromDynamic(selectedGold['laborWon'], intFromDynamic(data['laborWonGold'], intFromDynamic(data['laborWon']))),
    'marginWonGold': intFromDynamic(selectedGold['marginWon'], intFromDynamic(data['marginWonGold'], intFromDynamic(data['marginWon']))),
    'feeWonGold': intFromDynamic(selectedGold['feeWon'], intFromDynamic(data['feeWonGold'], intFromDynamic(data['feeWon']))),
    'laborWonSilver': intFromDynamic(selectedSilver['laborWon'], intFromDynamic(data['laborWonSilver'])),
    'marginWonSilver': intFromDynamic(selectedSilver['marginWon'], intFromDynamic(data['marginWonSilver'])),
    'feeWonSilver': intFromDynamic(selectedSilver['feeWon'], intFromDynamic(data['feeWonSilver'], intFromDynamic(data['feeWon']))),
    'expectedPrice24kWon': intFromDynamic(expectedPrice24kWonByGrade[selectedGradeKey]),
    'expectedPrice18kWon': intFromDynamic(expectedPrice18kWonByGrade[selectedGradeKey]),
    'expectedPrice14kWon': intFromDynamic(expectedPrice14kWonByGrade[selectedGradeKey]),
    'expectedPrice10kWon': intFromDynamic(expectedPrice10kWonByGrade[selectedGradeKey]),
    'expectedPriceSilverWon': useHighestSilver
        ? selectedSilverCalculated
        : (manualSilverPriceWon > 0 ? manualSilverPriceWon : selectedSilverCalculated),
    'highestPriceWon': calcFinalPriceWonSilver(
      silverRateWon: maxSilverWon,
      weightG: ws,
      laborWon: intFromDynamic(selectedSilver['laborWon'], intFromDynamic(data['laborWonSilver'])),
      marginWon: intFromDynamic(selectedSilver['marginWon'], intFromDynamic(data['marginWonSilver'])),
    ),
    'maxSilverWon': maxSilverWon,
  };
}

String formatWonKr(int value) {
  final rounded = roundTo1000(value);
  final text = rounded.toString().replaceAllMapped(
    RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'),
        (m) => '${m[1]},',
  );
  return '${text}원';
}

String formatTimestampShort(dynamic raw) {
  DateTime? dt;
  if (raw is Timestamp) dt = raw.toDate();
  if (raw is DateTime) dt = raw;
  if (dt == null) return '-';
  String two(int n) => n.toString().padLeft(2, '0');
  return '${dt.year}-${two(dt.month)}-${two(dt.day)}';
}
