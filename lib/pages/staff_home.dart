// lib/pages/staff_home.dart
import 'dart:async';
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_settings.dart';
import '../core/firestore_compat.dart';
import '../utils/price_calc.dart' as price_calc;
import '../utils/price_parser.dart';
import 'settings_page.dart';
import 'staff_my_decisions_page.dart';
import 'staff_my_inventory_page.dart';


int _normalizeStaffGradeValue(dynamic v, [int fallback = 3]) {
  if (v is num) return v.toInt().clamp(1, 3);
  if (v is String) {
    final parsed = int.tryParse(v.trim());
    if (parsed != null) return parsed.clamp(1, 3);
  }
  return fallback.clamp(1, 3);
}

int? _optionalStaffGradeValue(dynamic v) {
  if (v == null) return null;
  if (v is num) return v.toInt().clamp(1, 3);
  if (v is String) {
    final parsed = int.tryParse(v.trim());
    if (parsed != null) return parsed.clamp(1, 3);
  }
  return null;
}

List<int> _parseStaffGradeList(dynamic raw) {
  if (raw is Iterable) {
    final values = <int>{};
    for (final item in raw) {
      final parsed = _optionalStaffGradeValue(item);
      if (parsed != null) values.add(parsed);
    }
    final list = values.toList()..sort();
    return list;
  }
  return const <int>[];
}

bool _isVisibleForStaffGrade(Map<String, dynamic> data, int staffGrade) {
  final allowed = _parseStaffGradeList(
    data['allowedStaffGrades'] ?? data['visibleStaffGrades'],
  );
  if (allowed.isNotEmpty) {
    return allowed.contains(_normalizeStaffGradeValue(staffGrade));
  }

  final minGrade = _optionalStaffGradeValue(data['minStaffGrade']);
  final maxGrade = _optionalStaffGradeValue(data['maxStaffGrade']);
  final current = _normalizeStaffGradeValue(staffGrade);

  if (minGrade != null && current < minGrade) return false;
  if (maxGrade != null && current > maxGrade) return false;
  return true;
}


int? _gradeAwareToInt(dynamic v) {
  if (v is num) return v.toInt();
  if (v is String) {
    final parsed = parseKoreanPrice(v);
    if (parsed != null) return parsed.round();
    final fallback = int.tryParse(v.replaceAll(',', '').trim());
    if (fallback != null) return fallback;
  }
  return null;
}

Iterable<String> _gradeKeyCandidates(int grade) sync* {
  final g = _normalizeStaffGradeValue(grade);
  yield '$g';
  yield 'g$g';
  yield 'grade$g';
  yield 'grade_$g';
  yield 'lv$g';
  yield 'level$g';
  yield '${g}등급';
}

int? _gradeValueFromDynamic(dynamic raw, int grade) {
  if (raw is Map) {
    final normalized = <String, dynamic>{};
    raw.forEach((key, value) {
      normalized[key.toString().trim().toLowerCase().replaceAll(' ', '')] = value;
    });

    for (final key in _gradeKeyCandidates(grade)) {
      final value = normalized[key.trim().toLowerCase().replaceAll(' ', '')];
      final parsed = _gradeAwareToInt(value);
      if (parsed != null) return parsed;
    }
  }
  return null;
}

int? _gradeValueFromFlatFields(
    Map<String, dynamic> data,
    List<String> prefixes,
    int grade,
    ) {
  final g = _normalizeStaffGradeValue(grade);
  final candidates = <String>{};
  for (final prefix in prefixes) {
    candidates.add('$prefix$g');
    candidates.add('${prefix}_$g');
    candidates.add('${prefix}Grade$g');
    candidates.add('${prefix}_grade_$g');
    candidates.add('${prefix}Lv$g');
    candidates.add('${prefix}_lv_$g');
    candidates.add('${prefix}Level$g');
    candidates.add('${prefix}_level_$g');
  }

  for (final key in candidates) {
    final parsed = _gradeAwareToInt(data[key]);
    if (parsed != null) return parsed;
  }
  return null;
}

Map<String, dynamic>? _pricingRowForStaffGrade(Map<String, dynamic> data, int staffGrade) {
  final raw = data['pricingByGrade'];
  if (raw is! List || raw.isEmpty) return null;

  final targetRank = _normalizeStaffGradeValue(staffGrade) - 1;
  Map<String, dynamic>? firstRow;
  Map<String, dynamic>? defaultRow;

  for (final item in raw) {
    if (item is! Map) continue;
    final row = Map<String, dynamic>.from(item as Map);
    firstRow ??= row;
    if (row['isDefault'] == true) defaultRow ??= row;
    final rank = (row['rank'] as num?)?.toInt();
    if (rank != null && rank == targetRank) return row;
  }

  if (targetRank >= 0 && targetRank < raw.length) {
    final direct = raw[targetRank];
    if (direct is Map) return Map<String, dynamic>.from(direct as Map);
  }

  return defaultRow ?? firstRow;
}

int? _gradeValueFromPricingRows(
    Map<String, dynamic> data,
    int staffGrade, {
      required String metal,
      required String field,
    }) {
  final row = _pricingRowForStaffGrade(data, staffGrade);
  if (row == null) return null;
  final values = (row[metal] as Map?)?.cast<String, dynamic>();
  if (values == null) return null;
  return _gradeAwareToInt(values[field]);
}

bool _hasPricingByGradeRows(Map<String, dynamic> data) {
  final raw = data['pricingByGrade'];
  return raw is List && raw.isNotEmpty;
}

bool _hasAnyGradeValueField(
    Map<String, dynamic> data, {
      required List<String> byGradeKeys,
      required List<String> flatPrefixes,
    }) {
  for (final key in byGradeKeys) {
    final raw = data[key];
    if (raw is Map && raw.isNotEmpty) return true;
  }

  for (final prefix in flatPrefixes) {
    for (int g = 1; g <= 3; g++) {
      final parsed = _gradeValueFromFlatFields(data, <String>[prefix], g);
      if (parsed != null) return true;
    }
  }
  return false;
}

int _readGradeAppliedInt(
    Map<String, dynamic> data, {
      required int staffGrade,
      required List<String> byGradeKeys,
      required List<String> flatPrefixes,
      required List<String> fallbackKeys,
      int fallback = 0,
    }) {
  for (final key in byGradeKeys) {
    final parsed = _gradeValueFromDynamic(data[key], staffGrade);
    if (parsed != null) return parsed;
  }

  final flatParsed = _gradeValueFromFlatFields(data, flatPrefixes, staffGrade);
  if (flatParsed != null) return flatParsed;

  for (final key in fallbackKeys) {
    final parsed = _gradeAwareToInt(data[key]);
    if (parsed != null) return parsed;
  }
  return fallback;
}

int? _readExplicitGradePrice(
    Map<String, dynamic> data,
    String baseKey,
    int staffGrade,
    ) {
  final parsed = _gradeValueFromDynamic(data['${baseKey}ByGrade'], staffGrade);
  if (parsed != null) return parsed;
  return _gradeValueFromFlatFields(data, <String>[baseKey], staffGrade);
}

int _readGoldLaborWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'gold',
    field: 'laborWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['laborWonGoldByGrade', 'goldLaborWonByGrade', 'laborGoldByGrade'],
    flatPrefixes: const ['laborWonGold', 'goldLaborWon', 'laborGold'],
    fallbackKeys: const ['laborWonGold', 'laborWon'],
  );
}

int _readGoldMarginWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'gold',
    field: 'marginWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['marginWonGoldByGrade', 'goldMarginWonByGrade', 'marginGoldByGrade'],
    flatPrefixes: const ['marginWonGold', 'goldMarginWon', 'marginGold'],
    fallbackKeys: const ['marginWonGold', 'marginWon'],
  );
}

int _readGoldFeeWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'gold',
    field: 'feeWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['feeWonGoldByGrade', 'goldFeeWonByGrade', 'feeGoldByGrade'],
    flatPrefixes: const ['feeWonGold', 'goldFeeWon', 'feeGold'],
    fallbackKeys: const ['feeWonGold', 'feeWon'],
  );
}

int _readSilverLaborWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'silver',
    field: 'laborWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['laborWonSilverByGrade', 'silverLaborWonByGrade', 'laborSilverByGrade'],
    flatPrefixes: const ['laborWonSilver', 'silverLaborWon', 'laborSilver'],
    fallbackKeys: const ['laborWonSilver'],
  );
}

int _readSilverMarginWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'silver',
    field: 'marginWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['marginWonSilverByGrade', 'silverMarginWonByGrade', 'marginSilverByGrade'],
    flatPrefixes: const ['marginWonSilver', 'silverMarginWon', 'marginSilver'],
    fallbackKeys: const ['marginWonSilver'],
  );
}

int _readSilverFeeWonForStaff(Map<String, dynamic> data, int staffGrade) {
  final pricingRowValue = _gradeValueFromPricingRows(
    data,
    staffGrade,
    metal: 'silver',
    field: 'feeWon',
  );
  if (pricingRowValue != null) return pricingRowValue;

  return _readGradeAppliedInt(
    data,
    staffGrade: staffGrade,
    byGradeKeys: const ['feeWonSilverByGrade', 'silverFeeWonByGrade', 'feeSilverByGrade'],
    flatPrefixes: const ['feeWonSilver', 'silverFeeWon', 'feeSilver'],
    fallbackKeys: const ['feeWonSilver', 'feeWon'],
  );
}

bool _hasGoldGradeOverrides(Map<String, dynamic> data) {
  if (_hasPricingByGradeRows(data)) return true;
  return _hasAnyGradeValueField(
    data,
    byGradeKeys: const [
      'laborWonGoldByGrade',
      'goldLaborWonByGrade',
      'laborGoldByGrade',
      'marginWonGoldByGrade',
      'goldMarginWonByGrade',
      'marginGoldByGrade',
      'expectedPrice24kWonByGrade',
      'expectedPrice18kWonByGrade',
      'expectedPrice14kWonByGrade',
      'expectedPrice10kWonByGrade',
    ],
    flatPrefixes: const [
      'laborWonGold',
      'goldLaborWon',
      'laborGold',
      'marginWonGold',
      'goldMarginWon',
      'marginGold',
      'expectedPrice24kWon',
      'expectedPrice18kWon',
      'expectedPrice14kWon',
      'expectedPrice10kWon',
    ],
  );
}

bool _hasSilverGradeOverrides(Map<String, dynamic> data) {
  if (_hasPricingByGradeRows(data)) return true;
  return _hasAnyGradeValueField(
    data,
    byGradeKeys: const [
      'laborWonSilverByGrade',
      'silverLaborWonByGrade',
      'laborSilverByGrade',
      'marginWonSilverByGrade',
      'silverMarginWonByGrade',
      'marginSilverByGrade',
      'expectedPriceSilverWonByGrade',
    ],
    flatPrefixes: const [
      'laborWonSilver',
      'silverLaborWon',
      'laborSilver',
      'marginWonSilver',
      'silverMarginWon',
      'marginSilver',
      'expectedPriceSilverWon',
    ],
  );
}


enum _StaffFilterTab { newItems, bookmarks, popular, all }
enum _PopularityScope { week, month, all }

class StaffHome extends StatefulWidget {
  const StaffHome({super.key});

  @override
  State<StaffHome> createState() => _StaffHomeState();
}

class _StaffHomeState extends State<StaffHome> {
  final TextEditingController _searchC = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  String _query = '';
  _StaffFilterTab _tab = _StaffFilterTab.all;
  _PopularityScope _popularityScope = _PopularityScope.week;

  final Set<String> _optimisticFavoriteIds = <String>{};
  final Set<String> _pendingFavoriteIds = <String>{};
  final Set<String> _favoriteIds = <String>{};

  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _userSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _rateSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _favoriteSub;
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _productSub;

  Map<String, dynamic> _userData = <String, dynamic>{};
  Map<String, dynamic> _rateData = <String, dynamic>{};
  List<QueryDocumentSnapshot<Map<String, dynamic>>> _productDocs =
  const <QueryDocumentSnapshot<Map<String, dynamic>>>[];

  bool _productsReady = false;

  @override
  void initState() {
    super.initState();
    _searchC.addListener(() {
      final t = _searchC.text.trim();
      if (_query != t && mounted) {
        setState(() => _query = t);
      }
    });
    _searchFocus.addListener(() {
      if (mounted) setState(() {});
    });
    _bindStreams();
  }

  void _bindStreams() {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;

    _userSub?.cancel();
    _rateSub?.cancel();
    _favoriteSub?.cancel();
    _productSub?.cancel();

    final userRef = FirebaseFirestore.instance.collection('users').doc(u.uid);
    final favoritesRef = FirebaseFirestore.instance
        .collection('staff_favorites')
        .doc(u.uid)
        .collection('items');
    final productsQuery = FirebaseFirestore.instance
        .collection('products_public')
        .orderBy('updatedAt', descending: true);

    _userSub = safeDocSnapshots(
      userRef,
      interval: const Duration(seconds: 15),
    ).listen((snap) {
      if (!mounted) return;
      setState(() {
        _userData = snap.data() ?? <String, dynamic>{};
      });
    });

    _rateSub = safeDocSnapshots(
      FirebaseFirestore.instance.collection('rates').doc('current'),
      interval: const Duration(seconds: 15),
    ).listen((snap) {
      if (!mounted) return;
      setState(() {
        _rateData = snap.data() ?? <String, dynamic>{};
      });
    });

    _favoriteSub = safeQuerySnapshots(
      favoritesRef,
      interval: const Duration(seconds: 15),
    ).listen((snap) {
      final next = snap.docs.map((e) => e.id).toSet();
      if (!mounted) return;
      setState(() {
        _favoriteIds
          ..clear()
          ..addAll(next);
      });
    });

    _productSub = safeQuerySnapshots(
      productsQuery,
      interval: const Duration(seconds: 15),
    ).listen((snap) {
      if (!mounted) return;
      setState(() {
        _productDocs = snap.docs;
        _productsReady = true;
      });
    });
  }

  @override
  void dispose() {
    _userSub?.cancel();
    _rateSub?.cancel();
    _favoriteSub?.cancel();
    _productSub?.cancel();
    _searchC.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  int _roundTo1000(int won) => price_calc.roundTo1000(won);
  int _applyTaxAndRound(int preTaxWon) => _roundTo1000((preTaxWon * 1.1).round());

  double _goldRatio(String material) {
    switch (material.trim().toLowerCase()) {
      case '24k': return 1.0;
      case '18k': return 0.825;
      case '14k': return 0.6435;
      case '10k': return 0.45837;
      default: return 0.0;
    }
  }

  String _formatKRW(int won) {
    final rounded = _roundTo1000(won);
    return '${rounded.toString().replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (Match m) => '${m[1]},')}원';
  }

  int _i(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : fallback;

  int _savedPriceOf(Map<String, dynamic> data, String key) {
    final v = data[key];
    return v is num ? price_calc.roundTo1000(v.toInt()) : 0;
  }

  double _normalizeCommissionPercent(dynamic v) {
    final n = (v as num?)?.toDouble() ?? 10.0;
    if (n.isNaN) return 10.0;
    return n.clamp(0.0, 100.0);
  }

  int _calcPayoutFromFee(int feeWon, double commissionPercent) {
    if (feeWon <= 0) return 0;
    final p = _normalizeCommissionPercent(commissionPercent);
    final payout = ((feeWon * p) / 100).round().clamp(0, feeWon);
    return _roundTo1000(payout);
  }

  Future<void> _confirmLogout() async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        title: const Text('로그아웃', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: const Text('로그아웃 할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('로그아웃', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (ok == true) {
      await FirebaseAuth.instance.signOut();
    }
  }

  void _clearSearch() {
    setState(() {
      _query = '';
      _searchC.clear();
    });
    FocusScope.of(context).unfocus();
  }

  Future<void> _openMyDecisions() async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StaffMyDecisionsPage()),
    );
  }

  Future<void> _openMyInventory() async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const StaffMyInventoryPage()),
    );
  }

  bool _matchesQuery(Map<String, dynamic> data, String q) {
    if (q.isEmpty) return true;
    final code = ((data['codeLower'] ?? data['code'] ?? '')).toString().toLowerCase();
    final setCode = ((data['setCodeLower'] ?? data['setCode'] ?? '')).toString().toLowerCase();
    final detail = ((data['detail'] ?? '')).toString().toLowerCase();
    return code.contains(q) || setCode.contains(q) || detail.contains(q);
  }

  int _decisionCount(Map<String, dynamic> data) => _i(data['decisionCount'], 0);

  bool _isNewProduct(Map<String, dynamic> data) => data['isNew'] == true;

  int _sortStamp(Map<String, dynamic> data) {
    final updated = data['updatedAt'];
    final created = data['createdAt'];
    final newAt = data['newAt'];

    if (updated is Timestamp) return updated.millisecondsSinceEpoch;
    if (newAt is Timestamp) return newAt.millisecondsSinceEpoch;
    if (created is Timestamp) return created.millisecondsSinceEpoch;
    return 0;
  }

  Future<void> _toggleFavorite({required String uid, required String productId, required bool currentlyFavorite}) async {
    if (_pendingFavoriteIds.contains(productId)) return;

    final ref = FirebaseFirestore.instance.collection('staff_favorites').doc(uid).collection('items').doc(productId);

    setState(() {
      _pendingFavoriteIds.add(productId);
      if (currentlyFavorite) _optimisticFavoriteIds.remove(productId);
      else _optimisticFavoriteIds.add(productId);
    });

    try {
      if (currentlyFavorite) await ref.delete();
      else await ref.set({'productId': productId, 'createdAt': FieldValue.serverTimestamp()}, SetOptions(merge: true));
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (currentlyFavorite) _optimisticFavoriteIds.add(productId);
        else _optimisticFavoriteIds.remove(productId);
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('북마크 저장 실패: $e')));
    } finally {
      if (mounted) setState(() => _pendingFavoriteIds.remove(productId));
    }
  }

  InputDecoration _officeDeco(String hint, {Widget? prefixIcon, Widget? suffixIcon}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      hintText: hint, prefixIcon: prefixIcon, suffixIcon: suffixIcon,
      isDense: true, filled: true, fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.primary, width: 1.5)),
    );
  }

  Widget _topSearchField() {
    final hasText = _searchC.text.trim().isNotEmpty;
    return SizedBox(
      width: 240, height: 40,
      child: TextField(
        controller: _searchC, focusNode: _searchFocus, textInputAction: TextInputAction.search,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        decoration: _officeDeco('품번 검색', prefixIcon: const Icon(Icons.search, size: 18), suffixIcon: hasText ? IconButton(onPressed: _clearSearch, icon: const Icon(Icons.close, size: 16)) : null),
      ),
    );
  }

  Widget _buildTopBar(int goldWon, int silverWon, int bookmarkCount, bool isMobile) {
    final cs = Theme.of(context).colorScheme;

    Widget ratesInfo = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withOpacity(0.5), borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.outlineVariant)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.monitor_weight_outlined, size: 16, color: cs.onSurfaceVariant), const SizedBox(width: 8),
          Text('금 ', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          _AnimatedWonText(
            value: goldWon,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          Container(width: 1, height: 12, color: cs.outlineVariant, margin: const EdgeInsets.symmetric(horizontal: 12)),
          Text('은 ', style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant)),
          _AnimatedWonText(
            value: silverWon,
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
        ],
      ),
    );

    Widget tabButton(String text, _StaffFilterTab value, {Color? textColor}) {
      final selected = _tab == value;
      return Material(
        color: selected ? cs.primary.withOpacity(0.10) : cs.surface,
        borderRadius: BorderRadius.circular(4),
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: () => setState(() => _tab = value),
          child: Container(
            height: 38, padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.outlineVariant)),
            alignment: Alignment.center,
            child: Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: textColor ?? (selected ? cs.primary : cs.onSurface))),
          ),
        ),
      );
    }

    Widget filterRow = Row(
      children: [
        tabButton('전체', _StaffFilterTab.all), const SizedBox(width: 8),
        tabButton('신상', _StaffFilterTab.newItems, textColor: Colors.orange), const SizedBox(width: 8),
        tabButton('인기상품', _StaffFilterTab.popular), const SizedBox(width: 8),
        tabButton('북마크 $bookmarkCount', _StaffFilterTab.bookmarks),
      ],
    );

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: cs.surface, border: Border(bottom: BorderSide(color: cs.outlineVariant))),
      child: isMobile
          ? Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ratesInfo,
          const SizedBox(height: 10),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: filterRow),
        ],
      )
          : Row(
        children: [
          ratesInfo,
          const Spacer(),
          filterRow,
        ],
      ),
    );
  }

  Widget _popularityScopeChips() {
    final cs = Theme.of(context).colorScheme;

    Widget chip(_PopularityScope value, String label) {
      final selected = _popularityScope == value;
      return InkWell(
        onTap: () => setState(() => _popularityScope = value),
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(color: selected ? cs.primary : cs.surface, border: Border.all(color: selected ? cs.primary : cs.outlineVariant), borderRadius: BorderRadius.circular(4)),
          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: selected ? cs.onPrimary : cs.onSurface)),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          const Icon(Icons.local_fire_department, size: 16, color: Colors.orange), const SizedBox(width: 6),
          const Text('인기 기간 설정:', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)), const SizedBox(width: 12),
          chip(_PopularityScope.week, '주간'), const SizedBox(width: 6),
          chip(_PopularityScope.month, '월간'), const SizedBox(width: 6),
          chip(_PopularityScope.all, '누적'),
        ],
      ),
    );
  }

  Widget _productCard({required QueryDocumentSnapshot<Map<String, dynamic>> doc, required double base, required double infoHeight, required double commissionPercent, required bool isFavorite, required String uid, required int staffGrade}) {
    final data = doc.data();
    final cs = Theme.of(context).colorScheme;

    final code = (data['code'] ?? '').toString();
    final setCode = (data['setCode'] ?? '').toString();
    final imageUrl = (data['imageUrl'] ?? '').toString();
    final brand = (data['brand'] ?? '').toString().trim();
    final collection = (data['collection'] ?? '').toString().trim();
    final brandCollection = [brand, collection].where((e) => e.isNotEmpty).join(' · ');

    final feeGold = _readGoldFeeWonForStaff(data, staffGrade);
    final feeSilver = _readSilverFeeWonForStaff(data, staffGrade);

    final payoutGold = _calcPayoutFromFee(feeGold, commissionPercent);
    final payoutSilver = _calcPayoutFromFee(feeSilver, commissionPercent);
    final count = _decisionCount(data);
    final isNew = _isNewProduct(data);

    final titleFont = base >= 14 ? 14.0 : 13.0;
    final codeRightFont = base >= 14 ? 11.0 : 10.0;
    final labelFont = base >= 14 ? 11.0 : 10.0;
    final valueFont = base >= 14 ? 13.0 : 12.0;

    Widget statusBadge(String text, {Color? color}) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: (color ?? cs.primary).withOpacity(0.1),
          border: Border.all(color: (color ?? cs.primary).withOpacity(0.2)),
          borderRadius: BorderRadius.circular(2),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 11,
            color: color ?? cs.primary,
          ),
        ),
      );
    }

    Widget payoutRow(String label, int value) {
      return Row(
        children: [
          Text(
            label,
            style: TextStyle(fontSize: labelFont, color: cs.onSurfaceVariant),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: _AnimatedWonText(
                value: value,
                style: TextStyle(
                  fontSize: valueFont,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ),
        ],
      );
    }

    return InkWell(
      key: ValueKey(doc.id),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => StaffProductDetailPage(
            productId: doc.id,
            titleOverride: code.isEmpty ? '제품' : code,
            commissionPercent: commissionPercent,
            staffGrade: staffGrade,
          ),
        ),
      ),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Container(
                    color: cs.surfaceContainerHighest.withOpacity(0.3),
                    child: imageUrl.isEmpty
                        ? Icon(
                      Icons.image_not_supported_outlined,
                      color: cs.onSurfaceVariant.withOpacity(0.5),
                    )
                        : Image.network(imageUrl, fit: BoxFit.contain, gaplessPlayback: true, filterQuality: FilterQuality.low),
                  ),
                  Positioned(
                    top: 6,
                    left: 6,
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      children: [
                        if (isNew) statusBadge('신상', color: Colors.orange),
                        if (count > 0) statusBadge('$count건 결정', color: Colors.blue),
                      ],
                    ),
                  ),
                  Positioned(
                    top: 4,
                    right: 4,
                    child: Material(
                      color: Colors.black.withOpacity(0.4),
                      borderRadius: BorderRadius.circular(4),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: () => _toggleFavorite(
                          uid: uid,
                          productId: doc.id,
                          currentlyFavorite: isFavorite,
                        ),
                        child: SizedBox(
                          width: 32,
                          height: 32,
                          child: Icon(
                            isFavorite ? Icons.bookmark : Icons.bookmark_border,
                            size: 18,
                            color: isFavorite ? Colors.yellow[700] : Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Container(
              height: infoHeight,
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: cs.outlineVariant)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          code.isEmpty ? '(품번 없음)' : code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: titleFont,
                            height: 1.1,
                          ),
                        ),
                      ),
                      if (setCode.trim().isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text(
                          setCode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: codeRightFont,
                            color: cs.primary,
                            height: 1.1,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          payoutRow('금 수수료', payoutGold),
                          const SizedBox(height: 2),
                          payoutRow('은 수수료', payoutSilver),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _sortAll(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final list = [...docs];
    list.sort((a, b) => _sortStamp(b.data()).compareTo(_sortStamp(a.data())));
    return list;
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _sortPopular(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final list = [...docs];
    list.sort((a, b) {
      final byCount = _popularityCount(b.data()).compareTo(_popularityCount(a.data()));
      if (byCount != 0) return byCount;
      return _sortStamp(b.data()).compareTo(_sortStamp(a.data()));
    });
    return list;
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _sortNew(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final list = docs.where((e) => _isNewProduct(e.data())).toList();
    list.sort((a, b) => _sortStamp(b.data()).compareTo(_sortStamp(a.data())));
    return list;
  }

  int _popularityCount(Map<String, dynamic> data) {
    switch (_popularityScope) {
      case _PopularityScope.week: return _i(data['decisionCountWeek'], _i(data['decisionCount'], 0));
      case _PopularityScope.month: return _i(data['decisionCountMonth'], _i(data['decisionCount'], 0));
      case _PopularityScope.all: return _i(data['decisionCount'], 0);
    }
  }

  String _popularityScopeLabel() {
    switch (_popularityScope) {
      case _PopularityScope.week: return '주간';
      case _PopularityScope.month: return '월간';
      case _PopularityScope.all: return '누적';
    }
  }


  @override
  Widget build(BuildContext context) {
    final settings = AppSettingsScope.of(context).settings;
    final u = FirebaseAuth.instance.currentUser;
    final isMobile = MediaQuery.of(context).size.width < 600;
    final q = _query.trim().toLowerCase();

    if (u == null) {
      return const Scaffold(body: Center(child: Text('로그인이 필요합니다.')));
    }

    final commissionPercent =
    _normalizeCommissionPercent(_userData['commissionPercent']);
    final staffGrade = _normalizeStaffGradeValue(
      _userData['staffGrade'] ?? _userData['grade'],
      3,
    );
    final goldWon = (_rateData['goldWon'] as num?)?.toInt() ?? 0;
    final silverWon = (_rateData['silverWon'] as num?)?.toInt() ?? 0;

    final favoriteIds = <String>{..._favoriteIds, ..._optimisticFavoriteIds};
    final allDocs = _productDocs;

    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerLowest,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        toolbarHeight: 60,
        titleSpacing: 16,
        backgroundColor: Theme.of(context).colorScheme.surface,
        scrolledUnderElevation: 0,
        title: _topSearchField(),
        actions: isMobile
            ? [
          IconButton(
            tooltip: '내 재고',
            icon: const Icon(Icons.inventory_2_outlined, size: 20),
            onPressed: _openMyInventory,
          ),
          IconButton(
            tooltip: '내 결정이력',
            icon: const Icon(Icons.assignment_outlined, size: 20),
            onPressed: _openMyDecisions,
          ),
          IconButton(
            tooltip: '설정',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
          IconButton(
            tooltip: '로그아웃',
            icon: const Icon(Icons.logout, size: 20),
            onPressed: _confirmLogout,
          ),
          const SizedBox(width: 8),
        ]
            : [
          OutlinedButton.icon(
            onPressed: _openMyInventory,
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 40),
            ),
            icon: const Icon(Icons.inventory_2_outlined, size: 16),
            label: const Text(
              '내 재고',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: _openMyDecisions,
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              side: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              minimumSize: const Size(0, 40),
            ),
            icon: const Icon(Icons.assignment_outlined, size: 16),
            label: const Text(
              '내 결정이력',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            tooltip: '설정',
            icon: const Icon(Icons.settings_outlined, size: 20),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const SettingsPage()),
            ),
          ),
          IconButton(
            tooltip: '로그아웃',
            icon: const Icon(Icons.logout, size: 20),
            onPressed: _confirmLogout,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: !_productsReady
          ? const Center(child: CircularProgressIndicator())
          : Builder(
        builder: (context) {
          final visibleDocs = allDocs
              .where((d) => _isVisibleForStaffGrade(d.data(), staffGrade))
              .toList();
          final searched = visibleDocs
              .where((d) => _matchesQuery(d.data(), q))
              .toList();
          final newDocs = _sortNew(visibleDocs);
          final popularDocs = _sortPopular(visibleDocs)
              .where((e) => _popularityCount(e.data()) > 0)
              .toList();
          final allSorted = _sortAll(visibleDocs);
          final bookmarkDocs =
          allSorted.where((e) => favoriteIds.contains(e.id)).toList();

          late final List<QueryDocumentSnapshot<Map<String, dynamic>>> currentDocs;
          late final String title;

          if (q.isNotEmpty) {
            currentDocs = searched;
            title = '검색 결과';
          } else {
            switch (_tab) {
              case _StaffFilterTab.newItems:
                currentDocs = newDocs;
                title = '신상';
                break;
              case _StaffFilterTab.bookmarks:
                currentDocs = bookmarkDocs;
                title = '북마크';
                break;
              case _StaffFilterTab.popular:
                currentDocs = popularDocs;
                title = '${_popularityScopeLabel()} 인기상품';
                break;
              case _StaffFilterTab.all:
                currentDocs = allSorted;
                title = '전체 제품';
                break;
            }
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopBar(goldWon, silverWon, favoriteIds.length, isMobile),
              if (_tab == _StaffFilterTab.popular) _popularityScopeChips(),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 16,
                  ),
                ),
              ),
              Expanded(
                child: currentDocs.isEmpty
                    ? const Center(
                  child: Text(
                    '표시할 제품이 없습니다.',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                )
                    : LayoutBuilder(
                  builder: (context, constraints) {
                    final w = constraints.maxWidth;
                    final cross = w >= 1700
                        ? 7
                        : w >= 1400
                        ? 6
                        : w >= 1080
                        ? 5
                        : w >= 760
                        ? 4
                        : w >= 460
                        ? 3
                        : 2;

                    const spacing = 12.0;
                    final cardW =
                        (w - 32 - (spacing * (cross - 1))) / cross;
                    final imgH = cardW * 0.9;
                    final compact = cardW < 190;
                    final infoH = cardW < 150
                        ? 126.0
                        : cardW < 175
                        ? 118.0
                        : cardW < 205
                        ? 110.0
                        : 100.0;
                    final mainExtent = imgH + infoH;

                    return GridView.builder(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      gridDelegate:
                      SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: cross,
                        crossAxisSpacing: spacing,
                        mainAxisSpacing: spacing,
                        mainAxisExtent: mainExtent,
                      ),
                      itemCount: currentDocs.length,
                      itemBuilder: (context, i) {
                        return _productCard(
                          doc: currentDocs[i],
                          base: compact ? 13.0 : 14.0,
                          infoHeight: infoH,
                          commissionPercent: commissionPercent,
                          isFavorite:
                          favoriteIds.contains(currentDocs[i].id),
                          uid: u.uid,
                          staffGrade: staffGrade,
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class StaffProductDetailPage extends StatelessWidget {
  final String productId;
  final String titleOverride;
  final double commissionPercent;
  final int staffGrade;

  const StaffProductDetailPage({super.key, required this.productId, required this.titleOverride, required this.commissionPercent, required this.staffGrade});

  @override
  Widget build(BuildContext context) {
    final uid = FirebaseAuth.instance.currentUser?.uid;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: safeDocSnapshots(FirebaseFirestore.instance.collection('rates').doc('current')),
      builder: (context, rateSnap) {
        final rate = rateSnap.data?.data() ?? <String, dynamic>{};
        final goldWon = (rate['goldWon'] as num?)?.toInt() ?? 0;
        final silverWon = (rate['silverWon'] as num?)?.toInt() ?? 0;

        return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
          stream: safeDocSnapshots(FirebaseFirestore.instance.collection('products_public').doc(productId)),
          builder: (context, productSnap) {
            final product = productSnap.data?.data() ?? <String, dynamic>{};
            final isNew = product['isNew'] == true;
            final decisionCount = (product['decisionCount'] as num?)?.toInt() ?? 0;
            final canView = _isVisibleForStaffGrade(product, staffGrade);

            final favStream = uid == null ? null : safeQuerySnapshots(FirebaseFirestore.instance.collection('staff_favorites').doc(uid).collection('items').where(FieldPath.documentId, isEqualTo: productId));

            return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: favStream,
              builder: (context, favSnap) {
                final isBookmarked = favSnap.data?.docs.isNotEmpty ?? false;
                final cs = Theme.of(context).colorScheme;

                return Scaffold(
                  backgroundColor: cs.surfaceContainerLowest,
                  appBar: AppBar(
                    title: Text(titleOverride, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    centerTitle: false, backgroundColor: cs.surface, scrolledUnderElevation: 0,
                    bottom: PreferredSize(preferredSize: const Size.fromHeight(1), child: Container(color: cs.outlineVariant, height: 1)),
                    actions: [
                      if (decisionCount > 0) Container(margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.blue.withOpacity(0.1), borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.blue.withOpacity(0.2))), child: Text('$decisionCount건 결정', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.blue))),
                      if (isNew) Container(margin: const EdgeInsets.only(right: 8), padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4), decoration: BoxDecoration(color: Colors.orange.withOpacity(0.1), borderRadius: BorderRadius.circular(4), border: Border.all(color: Colors.orange.withOpacity(0.2))), child: const Text('신상', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.orange))),
                      Icon(isBookmarked ? Icons.bookmark : Icons.bookmark_border, color: isBookmarked ? Colors.yellow[700] : cs.onSurfaceVariant, size: 22),
                      const SizedBox(width: 16),
                    ],
                  ),
                  body: !canView
                      ? Center(
                    child: Container(
                      constraints: const BoxConstraints(maxWidth: 420),
                      padding: const EdgeInsets.all(20),
                      margin: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.lock_outline, size: 28, color: cs.primary),
                          const SizedBox(height: 12),
                          Text(
                            '이 제품은 현재 계정에서 볼 수 없습니다.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                          ),
                        ],
                      ),
                    ),
                  )
                      : Padding(
                    padding: const EdgeInsets.all(16),
                    child: StaffProductDetailBody(productId: productId, goldWon: goldWon, silverWon: silverWon, commissionPercent: commissionPercent, staffGrade: staffGrade),
                  ),
                );
              },
            );
          },
        );
      },
    );
  }
}

class StaffProductDetailBody extends StatefulWidget {
  final String productId;
  final int goldWon;
  final int silverWon;
  final double commissionPercent;
  final int staffGrade;

  const StaffProductDetailBody({super.key, required this.productId, required this.goldWon, required this.silverWon, required this.commissionPercent, required this.staffGrade});

  @override
  State<StaffProductDetailBody> createState() => _StaffProductDetailBodyState();
}

class _StaffProductDetailBodyState extends State<StaffProductDetailBody> {
  String _mat = '24k';
  final TextEditingController _gC = TextEditingController();
  final FocusNode _gFocus = FocusNode();
  double _g = 0.0;

  @override
  void initState() {
    super.initState();
    _gC.addListener(() {
      final t = _gC.text.trim().replaceAll(',', '');
      if (mounted) setState(() => _g = double.tryParse(t) ?? 0.0);
    });
    _gFocus.addListener(() {
      if (!_gFocus.hasFocus) {
        final v = double.tryParse(_gC.text.trim().replaceAll(',', '')) ?? 0.0;
        final r = (v * 1000).round() / 1000.0;
        final text = r <= 0 ? '' : r.toStringAsFixed(3);
        if (_gC.text != text) {
          _gC.text = text;
          _gC.selection = TextSelection.fromPosition(TextPosition(offset: _gC.text.length));
        }
        if (mounted) setState(() => _g = r);
      }
    });
  }

  @override
  void dispose() { _gC.dispose(); _gFocus.dispose(); super.dispose(); }

  int _roundTo1000(int won) => price_calc.roundTo1000(won);
  int _applyTaxAndRound(int preTaxWon) => _roundTo1000((preTaxWon * 1.1).round());

  double _goldRatio(String material) {
    switch (material.trim().toLowerCase()) {
      case '24k': return 1.0;
      case '18k': return 0.825;
      case '14k': return 0.6435;
      case '10k': return 0.45837;
      default: return 0.0;
    }
  }
  String _formatKRW(int won) => '${formatWon(_roundTo1000(won).toDouble())}원';
  double _don(double g) => g <= 0 ? 0.0 : g / 3.75;
  int _i(dynamic v, [int fallback = 0]) => v is num ? v.toInt() : fallback;

  int _savedPriceOf(Map<String, dynamic> data, String key) {
    final v = data[key];
    return v is num ? price_calc.roundTo1000(v.toInt()) : 0;
  }

  int _calcPayoutFromFee(int feeWon, double commissionPercent) {
    if (feeWon <= 0) return 0;
    return _roundTo1000(((feeWon * commissionPercent) / 100).round().clamp(0, feeWon));
  }

  double _weight(Map<String, dynamic> w, String key) {
    final v = w[key];
    if (v is num) return v.toDouble();
    return 0.0;
  }

  price_calc.MaterialType? _materialTypeFromKey(String material) {
    switch (material.trim().toLowerCase()) {
      case '18k': return price_calc.MaterialType.k18;
      case '14k': return price_calc.MaterialType.k14;
      case '10k': return price_calc.MaterialType.k10;
      case 'silver': case '은': return price_calc.MaterialType.silver;
      default: return null;
    }
  }

  int _calcFinalPriceWonGold({required int goldRateWon, required String material, required double weightG, required int laborWon, required int marginWon}) {
    final ratio = _goldRatio(material);
    if (weightG <= 0 || goldRateWon <= 0 || ratio <= 0) return 0;
    final materialWon = (((goldRateWon * ratio) / 3.75) * weightG).round();
    final preTax = materialWon + laborWon + marginWon;
    return price_calc.roundTo1000((preTax * 1.1).round());
  }

  int _calcFinalPriceWonSilver({required int silverRateWon, required double weightG, required int laborWonSilver, required int marginWonSilver}) {
    if (weightG <= 0 || silverRateWon <= 0) return 0;
    final materialWon = (((silverRateWon * 1.2) / 3.75) * weightG).round();
    final preTax = materialWon + laborWonSilver + marginWonSilver;
    return price_calc.roundTo1000((preTax * 1.1).round());
  }

  Future<void> _openDecisionSheet({required Map<String, dynamic> productData}) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (_) => _DecisionDialog(productId: widget.productId, productData: productData, goldWonNow: widget.goldWon, silverWonNow: widget.silverWon, commissionPercent: widget.commissionPercent, staffGrade: widget.staffGrade),
    );

    if (!mounted) return;
    if (result == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('결정 완료!')));
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: safeDocSnapshots(FirebaseFirestore.instance.collection('products_public').doc(widget.productId)),
      builder: (context, snap) {
        if (!snap.hasData) return const Center(child: CircularProgressIndicator());
        if (!snap.data!.exists) return const Center(child: Text('문서가 없습니다.'));

        final data = snap.data!.data() ?? <String, dynamic>{};
        final cs = Theme.of(context).colorScheme;

        final imageUrl = (data['imageUrl'] ?? '').toString();
        final detailRaw = (data['detail'] ?? '').toString().trim();
        final detail = detailRaw.isEmpty ? '상세 설명 없음' : detailRaw;
        final brand = (data['brand'] ?? '').toString().trim();
        final collection = (data['collection'] ?? '').toString().trim();
        final hasBrandCollection = brand.isNotEmpty || collection.isNotEmpty;

        final wmap = (data['weightByMaterial'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
        final w24 = _weight(wmap, '24k'); final w18 = _weight(wmap, '18k'); final w14 = _weight(wmap, '14k'); final w10 = _weight(wmap, '10k'); final ws = _weight(wmap, 'silver');

        final laborGold = _readGoldLaborWonForStaff(data, widget.staffGrade);
        final marginGold = _readGoldMarginWonForStaff(data, widget.staffGrade);
        final laborSilver = _readSilverLaborWonForStaff(data, widget.staffGrade);
        final marginSilver = _readSilverMarginWonForStaff(data, widget.staffGrade);
        final feeGold = _readGoldFeeWonForStaff(data, widget.staffGrade);
        final feeSilver = _readSilverFeeWonForStaff(data, widget.staffGrade);

        final payoutGold = _calcPayoutFromFee(feeGold, widget.commissionPercent);
        final payoutSilver = _calcPayoutFromFee(feeSilver, widget.commissionPercent);

        final explicit24 = _readExplicitGradePrice(data, 'expectedPrice24kWon', widget.staffGrade);
        final explicit18 = _readExplicitGradePrice(data, 'expectedPrice18kWon', widget.staffGrade);
        final explicit14 = _readExplicitGradePrice(data, 'expectedPrice14kWon', widget.staffGrade);
        final explicit10 = _readExplicitGradePrice(data, 'expectedPrice10kWon', widget.staffGrade);
        final explicitSilver = _readExplicitGradePrice(data, 'expectedPriceSilverWon', widget.staffGrade);
        final useGradeGold = _hasGoldGradeOverrides(data);
        final useGradeSilver = _hasSilverGradeOverrides(data);

        final p24 = explicit24 != null
            ? _roundTo1000(explicit24)
            : useGradeGold
            ? _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '24k', weightG: w24, laborWon: laborGold, marginWon: marginGold)
            : _savedPriceOf(data, 'expectedPrice24kWon') > 0
            ? _roundTo1000(_savedPriceOf(data, 'expectedPrice24kWon'))
            : _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '24k', weightG: w24, laborWon: laborGold, marginWon: marginGold);
        final p18 = explicit18 != null
            ? _roundTo1000(explicit18)
            : useGradeGold
            ? _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '18k', weightG: w18, laborWon: laborGold, marginWon: marginGold)
            : _savedPriceOf(data, 'expectedPrice18kWon') > 0
            ? _roundTo1000(_savedPriceOf(data, 'expectedPrice18kWon'))
            : _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '18k', weightG: w18, laborWon: laborGold, marginWon: marginGold);
        final p14 = explicit14 != null
            ? _roundTo1000(explicit14)
            : useGradeGold
            ? _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '14k', weightG: w14, laborWon: laborGold, marginWon: marginGold)
            : _savedPriceOf(data, 'expectedPrice14kWon') > 0
            ? _roundTo1000(_savedPriceOf(data, 'expectedPrice14kWon'))
            : _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '14k', weightG: w14, laborWon: laborGold, marginWon: marginGold);
        final p10 = explicit10 != null
            ? _roundTo1000(explicit10)
            : useGradeGold
            ? _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '10k', weightG: w10, laborWon: laborGold, marginWon: marginGold)
            : _savedPriceOf(data, 'expectedPrice10kWon') > 0
            ? _roundTo1000(_savedPriceOf(data, 'expectedPrice10kWon'))
            : _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: '10k', weightG: w10, laborWon: laborGold, marginWon: marginGold);
        final ps = explicitSilver != null
            ? _roundTo1000(explicitSilver)
            : useGradeSilver
            ? _calcFinalPriceWonSilver(silverRateWon: widget.silverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver)
            : _savedPriceOf(data, 'expectedPriceSilverWon') > 0
            ? _roundTo1000(_savedPriceOf(data, 'expectedPriceSilverWon'))
            : _calcFinalPriceWonSilver(silverRateWon: widget.silverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver);

        String g3(double v) => (v <= 0 ? 0.0 : v).toStringAsFixed(3);

        Widget priceLine(String mat, double g, int won) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Row(
              children: [
                SizedBox(width: 40, child: Text(mat, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                Text('${g3(g)}g', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 14)),
                const SizedBox(width: 12),
                Text('(${g3(_don(g))}돈)', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13)),
                const Spacer(),
                _AnimatedWonText(
                  value: won,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
              ],
            ),
          );
        }

        Widget miniCalcRow() {
          final isSilver = _mat == '은';
          final calc = isSilver
              ? _calcFinalPriceWonSilver(silverRateWon: widget.silverWon, weightG: _g, laborWonSilver: laborSilver, marginWonSilver: marginSilver)
              : _calcFinalPriceWonGold(goldRateWon: widget.goldWon, material: _mat, weightG: _g, laborWon: laborGold, marginWon: marginGold);

          return Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: cs.primaryContainer.withOpacity(0.3), borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.primary.withOpacity(0.2))),
            child: Row(
              children: [
                const Icon(Icons.calculate_outlined, size: 18), const SizedBox(width: 8),
                const Text('단가 계산기', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)), const SizedBox(width: 16),
                SizedBox(
                  width: 80, height: 32,
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _mat, isDense: true, isExpanded: true,
                      items: const [
                        DropdownMenuItem(value: '24k', child: Text('24K')),
                        DropdownMenuItem(value: '18k', child: Text('18K')),
                        DropdownMenuItem(value: '14k', child: Text('14K')),
                        DropdownMenuItem(value: '10k', child: Text('10K')),
                        DropdownMenuItem(value: '은', child: Text('은')),
                      ],
                      onChanged: (v) => setState(() => _mat = v ?? '14k'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 90, height: 32,
                  child: TextField(
                    controller: _gC, focusNode: _gFocus, keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*$'))],
                    decoration: const InputDecoration(isDense: true, hintText: '0.000g', contentPadding: EdgeInsets.symmetric(vertical: 8, horizontal: 8), border: OutlineInputBorder()),
                  ),
                ),
                const SizedBox(width: 8),
                Text('(${g3(_don(_g))}돈)', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                const Spacer(),
                _AnimatedWonText(
                  value: calc,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: cs.primary),
                ),
              ],
            ),
          );
        }

        return LayoutBuilder(
          builder: (context, c) {
            final isMobile = c.maxWidth < 600;

            Widget infoBox() {
              return Container(
                decoration: BoxDecoration(color: cs.surface, border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(4)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(color: cs.surfaceContainerHighest.withOpacity(0.3), border: Border(bottom: BorderSide(color: cs.outlineVariant))),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('수수료(지급액)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          Row(
                            children: [
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('금: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.orange)),
                                  _AnimatedWonText(
                                    value: payoutGold,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.orange),
                                  ),
                                ],
                              ),
                              Container(width: 1, height: 12, color: cs.outlineVariant, margin: const EdgeInsets.symmetric(horizontal: 12)),
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('은: ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.blueGrey)),
                                  _AnimatedWonText(
                                    value: payoutSilver,
                                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Colors.blueGrey),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text('소재별 단가표', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(height: 8),
                            priceLine('24K', w24, p24), Divider(height: 1, color: cs.outlineVariant),
                            priceLine('18K', w18, p18), Divider(height: 1, color: cs.outlineVariant),
                            priceLine('14K', w14, p14), Divider(height: 1, color: cs.outlineVariant),
                            priceLine('10K', w10, p10), Divider(height: 1, color: cs.outlineVariant),
                            priceLine('은', ws, ps),
                            const SizedBox(height: 20),
                            miniCalcRow(),
                            const SizedBox(height: 24),
                            const Text('상세 메모', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                            const SizedBox(height: 8),
                            Container(
                              padding: const EdgeInsets.all(14),
                              width: double.infinity,
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerHighest.withOpacity(0.24),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(color: cs.outlineVariant),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (hasBrandCollection) ...[
                                    Text(
                                      '${brand.isEmpty ? '-' : brand} / ${collection.isEmpty ? '-' : collection}',
                                      style: const TextStyle(
                                        fontSize: 15,
                                        fontWeight: FontWeight.w800,
                                        height: 1.5,
                                      ),
                                    ),
                                    const SizedBox(height: 8),
                                  ],
                                  SelectableText(
                                    detail,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w600,
                                      height: 1.6,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.outlineVariant))),
                      child: ElevatedButton(
                        onPressed: () => _openDecisionSheet(productData: data),
                        style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)), minimumSize: const Size(0, 48), elevation: 0),
                        child: const Text('이 제품으로 결정 (주문)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                      ),
                    ),
                  ],
                ),
              );
            }

            if (isMobile) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(height: 280, decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(4)), child: _SmartImage(imageUrl, fit: BoxFit.contain)),
                  const SizedBox(height: 12),
                  Expanded(child: infoBox()),
                ],
              );
            }

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Container(decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(4)), child: _SmartImage(imageUrl, fit: BoxFit.contain))),
                const SizedBox(width: 16),
                Expanded(child: infoBox()),
              ],
            );
          },
        );
      },
    );
  }
}


class _AnimatedWonText extends StatelessWidget {
  final int value;
  final TextStyle style;
  final Duration duration;

  const _AnimatedWonText({
    required this.value,
    required this.style,
    this.duration = const Duration(milliseconds: 320),
  });

  String _formatWon(int won) {
    final s = won.toString();
    final buffer = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      buffer.write(s[i]);
      final remain = s.length - i - 1;
      if (remain > 0 && remain % 3 == 0) {
        buffer.write(',');
      }
    }
    return '${buffer.toString()}원';
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      key: ValueKey<int>(value),
      tween: Tween<double>(begin: 0, end: value.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, animatedValue, child) {
        return Text(
          _formatWon(animatedValue.round()),
          style: style,
        );
      },
    );
  }
}

class _DecisionDialog extends StatefulWidget {
  final String productId;
  final Map<String, dynamic> productData;
  final int goldWonNow;
  final int silverWonNow;
  final double commissionPercent;
  final int staffGrade;

  const _DecisionDialog({required this.productId, required this.productData, required this.goldWonNow, required this.silverWonNow, required this.commissionPercent, required this.staffGrade});

  @override
  State<_DecisionDialog> createState() => _DecisionDialogState();
}

class _DecisionDialogState extends State<_DecisionDialog> {
  static const List<String> _colorItems = ['BG', 'G', 'G/P', 'G/W', 'N/S', 'P', 'P/G', 'P/W', 'W', 'W/B', 'W/P', 'W/G'];
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();

  String _material = '18K';
  String _color = 'P';
  final TextEditingController _sizeC = TextEditingController();
  final TextEditingController _featureC = TextEditingController();
  bool _saving = false;

  @override
  void dispose() { _sizeC.dispose(); _featureC.dispose(); super.dispose(); }

  String _dayKeyNow() {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2,'0')}-${now.day.toString().padLeft(2,'0')}';
  }

  String _staffIdFromEmail(String email) {
    final at = email.indexOf('@');
    return at > 0 ? email.substring(0, at) : email;
  }

  int _i(dynamic v, [int fb = 0]) => v is num ? v.toInt() : fb;
  int _calcPayoutFromFee(int feeWon, double commissionPercent) {
    if (feeWon <= 0) return 0;
    return price_calc.roundTo1000(((feeWon * commissionPercent) / 100).round().clamp(0, feeWon));
  }

  Future<void> _saveDecision() async {
    if (_saving) return;
    if (!(_formKey.currentState?.validate() ?? false)) return;

    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return;

    setState(() => _saving = true);

    try {
      final email = u.email ?? '';
      final staffId = _staffIdFromEmail(email);
      final code = (widget.productData['code'] ?? '').toString();
      final setCode = (widget.productData['setCode'] ?? '').toString();

      final feeGold = _readGoldFeeWonForStaff(widget.productData, widget.staffGrade);
      final feeSilver = _readSilverFeeWonForStaff(widget.productData, widget.staffGrade);
      final marginGold = _readGoldMarginWonForStaff(widget.productData, widget.staffGrade);
      final marginSilver = _readSilverMarginWonForStaff(widget.productData, widget.staffGrade);

      final mat = _material.trim().toUpperCase();
      final isSilver = mat == '은' || mat == 'SILVER';
      final marginWonAtDecision = isSilver ? marginSilver : marginGold;
      final feeWonAtDecision = isSilver ? feeSilver : feeGold;
      final payoutWonAtDecision = _calcPayoutFromFee(feeWonAtDecision, widget.commissionPercent);

      final dayKey = _dayKeyNow();

      final db = FirebaseFirestore.instance;
      final batch = db.batch();

      batch.set(db.collection('staff_decisions').doc(), {
        'staffUid': u.uid, 'staffEmail': email, 'staffId': staffId,
        'productId': widget.productId, 'productCode': code, 'productSetCode': setCode,
        'material': mat, 'color': _color.toUpperCase(), 'size': _sizeC.text.trim(), 'feature': _featureC.text.trim(),
        'marginWonAtDecision': marginWonAtDecision, 'feeWonAtDecision': feeWonAtDecision, 'commissionPercentAtDecision': widget.commissionPercent, 'staffGradeAtDecision': widget.staffGrade,
        'payoutWonAtDecision': payoutWonAtDecision, 'goldWonAtDecision': widget.goldWonNow, 'silverWonAtDecision': widget.silverWonNow,
        'dayKey': dayKey, 'decidedAt': FieldValue.serverTimestamp(),
      });

      batch.set(db.collection('staff_stats').doc(u.uid), {
        'staffUid': u.uid, 'staffId': staffId, 'updatedAt': FieldValue.serverTimestamp(),
        'totalCount': FieldValue.increment(1), 'totalFeeWon': FieldValue.increment(feeWonAtDecision), 'totalPayoutWon': FieldValue.increment(payoutWonAtDecision),
        'firstDayKey': dayKey,
      }, SetOptions(merge: true));

      batch.set(db.collection('staff_stats').doc(u.uid).collection('days').doc(dayKey), {
        'dayKey': dayKey, 'updatedAt': FieldValue.serverTimestamp(),
        'count': FieldValue.increment(1), 'feeWon': FieldValue.increment(feeWonAtDecision), 'payoutWon': FieldValue.increment(payoutWonAtDecision),
      }, SetOptions(merge: true));

      batch.update(db.collection('products_public').doc(widget.productId), {'decisionCount': FieldValue.increment(1), 'lastDecisionAt': FieldValue.serverTimestamp()});

      await batch.commit();

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장 실패: $e')));
    }
  }

  InputDecoration _deco(String label, {String? hint}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label, hintText: hint, isDense: true, filled: true, fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.primary, width: 1.5)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('결정 (주문) 등록', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          if (_saving) const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
        ],
      ),
      content: SizedBox(
        width: 400,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(child: DropdownButtonFormField<String>(value: _material, decoration: _deco('재질'), items: const [DropdownMenuItem(value: '18K', child: Text('18K')), DropdownMenuItem(value: '14K', child: Text('14K')), DropdownMenuItem(value: '10K', child: Text('10K')), DropdownMenuItem(value: '은', child: Text('은'))], onChanged: _saving ? null : (v) => setState(() => _material = (v ?? '18K').toString()), validator: (v) => (v == null || v.isEmpty) ? '필수' : null)),
                  const SizedBox(width: 12),
                  Expanded(child: DropdownButtonFormField<String>(value: _color, decoration: _deco('색상'), items: _colorItems.map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(), onChanged: _saving ? null : (v) => setState(() => _color = v ?? 'P'), validator: (v) => (v == null || v.isEmpty) ? '필수' : null)),
                ],
              ),
              const SizedBox(height: 12),
              TextFormField(controller: _sizeC, enabled: !_saving, decoration: _deco('사이즈', hint: '예) 12호 / 45CM'), validator: (v) => (v == null || v.trim().isEmpty) ? '사이즈를 입력하세요.' : null),
              const SizedBox(height: 12),
              TextFormField(controller: _featureC, enabled: !_saving, maxLines: 2, decoration: _deco('특징/메모', hint: '예) 큐빅/세팅/각인 등'), validator: (v) => (v == null || v.trim().isEmpty) ? '특징을 입력하세요.' : null),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant))),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
          onPressed: _saving ? null : _saveDecision,
          child: const Text('결정 완료', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class _SmartImage extends StatefulWidget {
  final String rawUrl;
  final BoxFit fit;
  const _SmartImage(this.rawUrl, {this.fit = BoxFit.contain});

  @override
  State<_SmartImage> createState() => _SmartImageState();
}

class _SmartImageState extends State<_SmartImage> {
  late Future<String?> _future;

  @override
  void initState() {
    super.initState();
    _future = _resolveUrl(widget.rawUrl);
  }

  @override
  void didUpdateWidget(covariant _SmartImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.rawUrl != widget.rawUrl) {
      _future = _resolveUrl(widget.rawUrl);
    }
  }

  Future<String?> _resolveUrl(String rawUrl) async {
    final u = rawUrl.trim();
    if (u.isEmpty) return null;
    if (u.startsWith('https://') || u.startsWith('http://')) return u;
    if (u.startsWith('gs://')) {
      try {
        return await FirebaseStorage.instance.refFromURL(u).getDownloadURL();
      } catch (_) {
        return null;
      }
    }
    return u;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        if (snap.data == null || snap.data!.isEmpty) {
          return const Center(
            child: Text(
              'No Image',
              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
            ),
          );
        }
        return Image.network(
          snap.data!,
          fit: widget.fit,
          gaplessPlayback: true,
          filterQuality: FilterQuality.low,
          errorBuilder: (_, __, ___) => const Center(
            child: Text(
              'No Image',
              style: TextStyle(fontWeight: FontWeight.bold, color: Colors.grey),
            ),
          ),
        );
      },
    );
  }
}
