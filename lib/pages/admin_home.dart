// lib/pages/admin_home.dart
import 'dart:math' as math;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/firestore_compat.dart';
import '../utils/number_input_formatter.dart';
import '../utils/price_calc.dart' as price_calc;
import '../utils/price_parser.dart';
import 'package:product_s/pages/staff_manage_page.dart';
import 'inventory_admin_page.dart';
import 'product_create_page.dart' as create_page;
import 'product_edit_page.dart' as edit_page;
import 'settings_page.dart';
import 'user_manage_page.dart';
import 'grade_pricing_inspector_page.dart';

enum _AdminFilterTab { all, bookmarks, newItems, decidedOnly, inStockOnly }

class AdminHome extends StatefulWidget {
  const AdminHome({super.key});

  @override
  State<AdminHome> createState() => _AdminHomeState();
}

class _AdminHomeState extends State<AdminHome> {
  final _goldC = TextEditingController(text: '');
  final _silverC = TextEditingController(text: '');
  final _searchC = TextEditingController();

  bool _editingGold = false;
  bool _editingSilver = false;
  bool _designatedSilverEnabled = false;

  int _goldWon = 0;
  int _silverWon = 0;

  String _q = '';
  String _selectedBrand = '전체';
  List<String> _cachedBrandOptions = const ['전체'];
  String _sortType = 'time';
  bool _sortAsc = false;
  int _displayPriceGrade = 0;

  bool _isSuperAdminUser = false;
  bool _roleLoaded = false;
  bool _isRecalculatingPrices = false;
  bool _isBulkRegisteringInventory = false;

  final Set<String> _deletingIds = <String>{};
  final Set<String> _favoritePending = <String>{};
  final Set<String> _favoriteOptimistic = <String>{};
  final Set<String> _newPending = <String>{};
  final Set<String> _selectedProductIds = <String>{};

  _AdminFilterTab _tab = _AdminFilterTab.all;

  DocumentReference<Map<String, dynamic>> get _rateRef =>
      FirebaseFirestore.instance.collection('rates').doc('current');

  CollectionReference<Map<String, dynamic>>? get _favoriteItemsRef {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) return null;
    return FirebaseFirestore.instance
        .collection('admin_favorites')
        .doc(u.uid)
        .collection('items');
  }


  static const List<String> _inventoryCategoryOptions = <String>[
    '목걸이',
    '반지',
    '팔찌',
    '귀걸이',
    '기타',
  ];

  static const List<String> _inventoryColorOptions = <String>[
    'P', 'P/W', 'P/G', 'W', 'W/P', 'W/G', 'G', 'G/P', 'G/W', 'BG'
  ];

  static const List<String> _inventoryLocationOptions = <String>[
    '관리자 보유',
    '매장 보유',
    '기타 보유',
  ];

  static const List<String> _allMaterialLabels = <String>[
    '24K', '18K', '14K', '10K', 'Silver'
  ];

  String _materialKeyFromLabel(String label) {
    switch (label.toUpperCase()) {
      case '24K':
        return '24k';
      case '18K':
        return '18k';
      case '14K':
        return '14k';
      case '10K':
        return '10k';
      case 'SILVER':
        return 'silver';
      default:
        return label.toLowerCase();
    }
  }

  String _materialLabelFromKey(String key) {
    switch (key.toLowerCase()) {
      case '24k':
        return '24K';
      case '18k':
        return '18K';
      case '14k':
        return '14K';
      case '10k':
        return '10K';
      case 'silver':
        return 'Silver';
      default:
        return key.toUpperCase();
    }
  }

  List<String> _materialOptionsForProduct(Map<String, dynamic> data) {
    final weights = Map<String, dynamic>.from(
      (data['weightByMaterial'] as Map?) ?? const {},
    );
    final options = <String>[];
    for (final label in _allMaterialLabels) {
      final key = _materialKeyFromLabel(label);
      final weight = (weights[key] as num?)?.toDouble() ?? 0;
      if (weight > 0) options.add(label);
    }
    return options.isEmpty ? List<String>.from(_allMaterialLabels) : options;
  }

  String _defaultMaterialForProduct(Map<String, dynamic> data) {
    final options = _materialOptionsForProduct(data);
    if (options.contains('14K')) return '14K';
    if (options.contains('18K')) return '18K';
    if (options.contains('Silver')) return 'Silver';
    return options.first;
  }

  double _weightForMaterial(Map<String, dynamic> data, String materialLabel) {
    final weights = Map<String, dynamic>.from(
      (data['weightByMaterial'] as Map?) ?? const {},
    );
    final key = _materialKeyFromLabel(materialLabel);
    return (weights[key] as num?)?.toDouble() ?? 0;
  }

  String _weightTextForMaterial(Map<String, dynamic> data, String materialLabel) {
    final weight = _weightForMaterial(data, materialLabel);
    if (weight <= 0) return '';
    return weight.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _guessInventoryCategory(Map<String, dynamic> data) {
    final raw = (data['category'] ?? data['classification'] ?? data['type'] ?? '')
        .toString()
        .trim();
    if (_inventoryCategoryOptions.contains(raw)) return raw;
    return _inventoryCategoryOptions.first;
  }

  String _guessInventoryColor(Map<String, dynamic> data) {
    final raw = (data['color'] ?? '').toString().trim().toUpperCase();
    if (_inventoryColorOptions.contains(raw)) return raw;
    return _inventoryColorOptions.first;
  }

  double _parseWeightValue(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^0-9\.]'), '');
    return double.tryParse(cleaned) ?? 0;
  }


  Future<Map<String, dynamic>?> _loadLatestInventoryPreset({
    required String productId,
    required String code,
  }) async {
    final db = FirebaseFirestore.instance;

    DateTime sortValue(Map<String, dynamic> item) {
      final ts = item['registeredAt'] ?? item['updatedAt'] ?? item['createdAt'];
      if (ts is Timestamp) return ts.toDate();
      if (ts is DateTime) return ts;
      return DateTime.fromMillisecondsSinceEpoch(0);
    }

    try {
      final byProduct = await db
          .collection('inventory_items')
          .where('productId', isEqualTo: productId)
          .limit(20)
          .get();
      if (byProduct.docs.isNotEmpty) {
        final docs = byProduct.docs.map((e) => e.data()).toList()
          ..sort((a, b) => sortValue(b).compareTo(sortValue(a)));
        return docs.first;
      }
    } catch (_) {}

    if (code.trim().isEmpty) return null;

    try {
      final byCode = await db
          .collection('inventory_items')
          .where('code', isEqualTo: code.trim())
          .limit(20)
          .get();
      if (byCode.docs.isNotEmpty) {
        final docs = byCode.docs.map((e) => e.data()).toList()
          ..sort((a, b) => sortValue(b).compareTo(sortValue(a)));
        return docs.first;
      }
    } catch (_) {}

    return null;
  }

  String _presetString(Map<String, dynamic>? preset, List<String> keys) {
    if (preset == null) return '';
    for (final key in keys) {
      final value = preset[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  double _presetWeight(Map<String, dynamic>? preset) {
    if (preset == null) return 0;
    final candidates = <dynamic>[preset['weight'], preset['weightG']];
    for (final value in candidates) {
      if (value is num) return value.toDouble();
      final text = value?.toString().trim() ?? '';
      if (text.isEmpty) continue;
      final parsed = double.tryParse(text.replaceAll(RegExp(r'[^0-9\.]'), ''));
      if (parsed != null) return parsed;
    }
    return 0;
  }

  String _inventoryCodeKey(String code) {
    return code
        .trim()
        .replaceAll(RegExp(r'\s+'), '')
        .toUpperCase();
  }

  bool _inventoryItemCountsAsStock(Map<String, dynamic> item) {
    if (item['isDeleted'] == true) return false;
    if (item['deleted'] == true) return false;
    if (item['archived'] == true) return false;
    final deletedAt = item['deletedAt'];
    if (deletedAt != null) return false;
    return true;
  }

  int _inventoryCountOf({
    required String productId,
    required Map<String, dynamic> data,
    required Map<String, int> inventoryCountByProductId,
    required Map<String, int> inventoryCountByCodeLegacy,
    required bool inventorySnapshotReady,
  }) {
    if (inventorySnapshotReady) {
      final normalizedProductId = productId.trim();

      // 현재 구조에서는 재고 등록 시 inventory_items에 productId를 저장합니다.
      // 그래서 스냅샷이 준비된 뒤에는 productId 기준으로만 재고를 판단해야
      // 같은 품번의 옛 문서/legacy 문서 때문에 숫자가 남는 오표시를 막을 수 있습니다.
      if (normalizedProductId.isNotEmpty) {
        return inventoryCountByProductId[normalizedProductId] ?? 0;
      }

      // productId 자체가 비어 있는 아주 오래된 상품 문서만 legacy code 기준 fallback
      final codeKey = _inventoryCodeKey((data['code'] ?? '').toString());
      if (codeKey.isNotEmpty) {
        return inventoryCountByCodeLegacy[codeKey] ?? 0;
      }
      return 0;
    }

    return (data['inventoryCount'] as num?)?.toInt() ??
        (data['stockCount'] as num?)?.toInt() ??
        0;
  }

  int _decisionCountOf(Map<String, dynamic> data) {
    return (data['decisionCount'] as num?)?.toInt() ?? 0;
  }


  String _displayPriceGradeLabel(int value) {
    switch (value) {
      case 1:
        return '1등급';
      case 2:
        return '2등급';
      case 3:
        return '3등급';
      default:
        return '기본';
    }
  }

  int _gradePriceOverride(
      Map<String, dynamic> data, {
        required String byGradeField,
        required int fallback,
      }) {
    if (_displayPriceGrade <= 0) return fallback;
    final rawMap = data[byGradeField];
    if (rawMap is Map) {
      final map = rawMap.cast<dynamic, dynamic>();
      final value = map['grade$_displayPriceGrade'];
      if (value is num) return _roundTo1000(value.toInt());
      final parsed = int.tryParse((value ?? '').toString().replaceAll(RegExp(r'[^0-9-]'), ''));
      if (parsed != null) return _roundTo1000(parsed);
    }
    return fallback;
  }

  int _displayGoldPriceForCard({
    required Map<String, dynamic> data,
    required int goldWon,
    required String materialKey,
    required String expectedKey,
    required String byGradeField,
  }) {
    final base = _savedOrFallbackGoldPrice(
      d: data,
      goldWon: goldWon,
      materialKey: materialKey,
      expectedKey: expectedKey,
    );
    return _gradePriceOverride(
      data,
      byGradeField: byGradeField,
      fallback: base,
    );
  }

  int _displaySilverPriceForCard({
    required Map<String, dynamic> data,
    required int silverWon,
    required bool designatedSilverEnabled,
    required int designatedSilverWon,
  }) {
    final base = _displaySilverPrice(
      d: data,
      silverWon: silverWon,
      designatedSilverEnabled: designatedSilverEnabled,
      designatedSilverWon: designatedSilverWon,
    );
    return _gradePriceOverride(
      data,
      byGradeField: 'expectedPriceSilverWonByGrade',
      fallback: base,
    );
  }

  String _formatKRW(int won) => '${formatWon(won.toDouble())}원';
  int _parseWon(String raw) => (parseKoreanPrice(raw) ?? 0).round();
  int _silverNetWonFromInput(int rawWon) => rawWon <= 0 ? 0 : ((rawWon * 0.9).floor());
  int _roundTo1000(int won) => price_calc.roundTo1000(won);

  double _goldRatio(String materialKey) {
    switch (materialKey.trim().toLowerCase()) {
      case '24k': return 1.0;
      case '18k': return 0.825;
      case '14k': return 0.6435;
      case '10k': return 0.45837;
      default: return 0.0;
    }
  }

  String _formatWeight(double g) {
    if (g <= 0) return '0g';
    final fixed = g.toStringAsFixed(3);
    final trimmed = fixed.replaceFirst(RegExp(r'\.?0+$'), '');
    return '${trimmed}g';
  }

  Color _onText(BuildContext context) => Theme.of(context).colorScheme.onSurface;

  DateTime? _asDateTime(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return null;
  }

  String _fmtDateTime(DateTime? dt) {
    if (dt == null) return '-';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  String _editHistoryTooltip(Map<String, dynamic> d) {
    final lines = <String>[];
    final history = (d['editHistory'] as List?) ?? const [];
    if (history.isNotEmpty) {
      final recent = history.reversed.take(3);
      for (final item in recent) {
        if (item is! Map) continue;
        final map = Map<String, dynamic>.from(item as Map);
        final when = _fmtDateTime(_asDateTime(map['editedAt']));
        final who = (map['editedBy'] ?? '-').toString();
        lines.add('수정일: $when');
        lines.add('수정자: $who');
        final changes = (map['changes'] as List?)?.map((e) => e.toString()).toList() ?? const <String>[];
        if (changes.isEmpty) {
          lines.add('변경 내용 없음');
        } else {
          for (final c in changes.take(8)) {
            lines.add('• $c');
          }
          if (changes.length > 8) lines.add('• 외 ${changes.length - 8}건');
        }
        lines.add('');
      }
    } else {
      lines.add('수정이력 없음');
      lines.add('최근 수정일: ${_fmtDateTime(_asDateTime(d['lastEditedAt']) ?? _asDateTime(d['updatedAt']))}');
      lines.add('수정자: ${(d['lastEditedBy'] ?? '-').toString()}');
    }
    return lines.join('\n').trim();
  }

  Widget _buildCodeLabel(Map<String, dynamic> d, String code) {
    return Tooltip(
      waitDuration: const Duration(milliseconds: 300),
      message: _editHistoryTooltip(d),
      child: Text(
        code,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );
  }

  List<String> _extractBrandOptions(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) {
    final set = <String>{'전체'};
    for (final d in docs) {
      final brand = (d.data()['brand'] ?? '').toString().trim();
      if (brand.isNotEmpty) set.add(brand);
    }
    final list = set.toList();
    list.sort((a, b) {
      if (a == '전체') return -1;
      if (b == '전체') return 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });
    return list;
  }


  bool _sameStringList(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (int i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _syncBrandOptions(List<String> next) {
    if (_sameStringList(_cachedBrandOptions, next)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      setState(() {
        _cachedBrandOptions = List<String>.from(next);
      });
    });
  }

  Widget _tabButton(
      String label,
      bool selected,
      VoidCallback onTap, {
        Color? textColor,
      }) {
    final cs = Theme.of(context).colorScheme;
    final fg = selected
        ? (textColor ?? cs.primary)
        : (textColor ?? cs.onSurface);
    final bg = selected ? cs.primary.withOpacity(0.08) : cs.surface;

    return Material(
      color: bg,
      borderRadius: BorderRadius.circular(7),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(7),
        child: Container(
          height: 36,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
              color: fg,
              height: 1,
            ),
          ),
        ),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    _searchC.addListener(() {
      final next = _searchC.text.trim();
      if (_q == next) return;
      if (mounted) setState(() => _q = next);
    });
    _loadUserRole();
  }

  @override
  void dispose() {
    _goldC.dispose();
    _silverC.dispose();
    _searchC.dispose();
    super.dispose();
  }

  Future<void> _loadUserRole() async {
    final u = FirebaseAuth.instance.currentUser;
    if (u == null) {
      if (!mounted) return;
      setState(() { _isSuperAdminUser = false; _roleLoaded = true; });
      return;
    }

    try {
      final doc = await FirebaseFirestore.instance.collection('users').doc(u.uid).get();
      final role = (doc.data()?['role'] ?? '').toString();
      if (!mounted) return;
      setState(() { _isSuperAdminUser = role == 'super_admin'; _roleLoaded = true; });
    } catch (_) {
      if (!mounted) return;
      setState(() { _isSuperAdminUser = false; _roleLoaded = true; });
    }
  }

  Future<void> _refreshAll() async {
    FocusScope.of(context).unfocus();

    int latestGoldWon = _goldWon;
    int latestSilverWon = _silverWon;
    int latestDesignatedSilverWon = _silverWon;
    bool latestDesignatedSilverEnabled = _designatedSilverEnabled;

    try {
      final rateSnap = await _rateRef.get();
      final rateData = rateSnap.data() ?? {};
      latestGoldWon = (rateData['goldWon'] as num?)?.toInt() ?? _goldWon;
      latestSilverWon = (rateData['silverWon'] as num?)?.toInt() ?? _silverWon;
      latestDesignatedSilverWon =
          (rateData['designatedSilverWon'] as num?)?.toInt() ?? latestSilverWon;
      latestDesignatedSilverEnabled =
          rateData['designatedSilverEnabled'] == true;
    } catch (_) {}

    await _loadUserRole();
    if (!mounted) return;

    setState(() {
      _tab = _AdminFilterTab.all;
      _selectedBrand = '전체';
      _sortType = 'time';
      _sortAsc = false;

      _editingGold = false;
      _editingSilver = false;

      _goldWon = latestGoldWon;
      _silverWon = latestSilverWon;
      _designatedSilverEnabled = latestDesignatedSilverEnabled;

      _searchC.clear();
      _q = '';
      _selectedProductIds.clear();

      _goldC.text = _formatKRW(latestGoldWon);
      _silverC.text = _formatKRW(
        latestDesignatedSilverEnabled
            ? latestDesignatedSilverWon
            : latestSilverWon,
      );
    });

    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('새로고침되었습니다. 검색/필터 상태가 초기화되었습니다.'),
        duration: Duration(milliseconds: 1100),
      ),
    );
  }

  Future<void> _confirmLogout() async {
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: const Text('로그아웃', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: const Text('정말 로그아웃 하시겠습니까?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)), elevation: 0),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('로그아웃', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (ok == true) await FirebaseAuth.instance.signOut();
  }

  Future<void> _saveRates() async {
    if (_isRecalculatingPrices) return;
    final gold = _editingGold ? _parseWon(_goldC.text) : _goldWon;
    final silverInput = _parseWon(_silverC.text);

    setState(() => _isRecalculatingPrices = true);
    try {
      final currentSnap = await _rateRef.get();
      final currentData = currentSnap.data() ?? {};
      final currentMaxSilverWon =
          (currentData['maxSilverWon'] as num?)?.toInt() ?? 0;
      final currentSilverWon =
          (currentData['silverWon'] as num?)?.toInt() ?? _silverWon;
      final currentDesignatedSilverWon =
          (currentData['designatedSilverWon'] as num?)?.toInt() ?? 0;

      final silverMarketWon = _designatedSilverEnabled
          ? currentSilverWon
          : (_editingSilver
          ? _silverNetWonFromInput(silverInput)
          : currentSilverWon);

      final designatedSilverWon = _designatedSilverEnabled
          ? (_editingSilver ? silverInput : currentDesignatedSilverWon)
          : currentDesignatedSilverWon;

      final nextMaxSilverWon = math.max(currentMaxSilverWon, silverMarketWon);

      await _rateRef.set({
        'goldWon': gold,
        'silverWon': silverMarketWon,
        'designatedSilverWon': designatedSilverWon,
        'designatedSilverEnabled': _designatedSilverEnabled,
        'maxSilverWon': nextMaxSilverWon,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      await _recalculateAllProductPrices(
        goldWon: gold,
        silverWon: silverMarketWon,
        maxSilverWon: nextMaxSilverWon,
        designatedSilverEnabled: _designatedSilverEnabled,
        designatedSilverWon: designatedSilverWon,
      );

      if (!mounted) return;
      setState(() {
        _editingGold = false;
        _editingSilver = false;
        _goldWon = gold;
        _silverWon = silverMarketWon;
        _goldC.text = _formatKRW(gold);
        _silverC.text = _formatKRW(
          _designatedSilverEnabled ? designatedSilverWon : silverMarketWon,
        );
      });
    } finally {
      if (mounted) {
        setState(() => _isRecalculatingPrices = false);
      }
    }
  }



  Future<void> _recalculateAllProductPrices({
    required int goldWon,
    required int silverWon,
    required int maxSilverWon,
    required bool designatedSilverEnabled,
    required int designatedSilverWon,
  }) async {
    final db = FirebaseFirestore.instance;
    final productSnap = await db.collection('products').get();

    int calcGold(Map<String, dynamic> data, String materialKey) {
      final ratio = _goldRatio(materialKey);
      final weight = (data['weightByMaterial']?[materialKey] as num?)?.toDouble() ?? 0;
      final laborGold = (data['laborWonGold'] as num?)?.toInt() ?? (data['laborWon'] as num?)?.toInt() ?? 0;
      final marginGold = (data['marginWonGold'] as num?)?.toInt() ?? (data['marginWon'] as num?)?.toInt() ?? 0;
      if (goldWon <= 0 || weight <= 0 || ratio <= 0) return 0;
      final preTax = (((goldWon * ratio) / 3.75) * weight) + laborGold + marginGold;
      return _roundTo1000((preTax * 1.1).round());
    }

    int calcSilver(Map<String, dynamic> data) {
      final weight = (data['weightByMaterial']?['silver'] as num?)?.toDouble() ?? 0;
      final laborSilver = (data['laborWonSilver'] as num?)?.toInt() ?? 0;
      final marginSilver = (data['marginWonSilver'] as num?)?.toInt() ?? 0;
      final manualSilver = (data['silverManualPriceWon'] as num?)?.toInt() ?? 0;
      final highestFixed = data['highestPriceFixed'] == true;
      final silverMode = (data['silverPriceMode'] ?? '').toString();
      final appliedSilver = designatedSilverEnabled ? designatedSilverWon : silverWon;
      final highestPrice = weight <= 0 || maxSilverWon <= 0 ? 0 : _roundTo1000((((((maxSilverWon * 1.2) / 3.75) * weight) + laborSilver + marginSilver) * 1.1).round());
      if (highestFixed || silverMode == 'highest') return highestPrice;
      if (manualSilver > 0 && silverMode == 'manual_or_current') return _roundTo1000(manualSilver);
      if (weight <= 0 || appliedSilver <= 0) return 0;
      final preTax = (((appliedSilver * 1.2) / 3.75) * weight) + laborSilver + marginSilver;
      return _roundTo1000((preTax * 1.1).round());
    }

    WriteBatch batch = db.batch();
    int opCount = 0;
    Future<void> flush() async {
      if (opCount == 0) return;
      await batch.commit();
      batch = db.batch();
      opCount = 0;
    }

    for (final doc in productSnap.docs) {
      final data = doc.data();
      final ws = (data['weightByMaterial']?['silver'] as num?)?.toDouble() ?? 0;
      final laborSilver = (data['laborWonSilver'] as num?)?.toInt() ?? 0;
      final marginSilver = (data['marginWonSilver'] as num?)?.toInt() ?? 0;
      final payload = <String, dynamic>{
        'expectedPrice24kWon': calcGold(data, '24k'),
        'expectedPrice18kWon': calcGold(data, '18k'),
        'expectedPrice14kWon': calcGold(data, '14k'),
        'expectedPrice10kWon': calcGold(data, '10k'),
        'expectedPriceSilverWon': calcSilver(data),
        'highestPriceWon': ws <= 0 || maxSilverWon <= 0 ? 0 : _roundTo1000((((((maxSilverWon * 1.2) / 3.75) * ws) + laborSilver + marginSilver) * 1.1).round()),
        'maxSilverWon': maxSilverWon,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      batch.set(db.collection('products').doc(doc.id), payload, SetOptions(merge: true));
      batch.set(db.collection('products_public').doc(doc.id), payload, SetOptions(merge: true));
      opCount += 2;
      if (opCount >= 400) await flush();
    }
    await flush();
  }

  Future<void> _resetRates() async {
    await _rateRef.set({
      'goldWon': 0,
      'silverWon': 0,
      'designatedSilverWon': 0,
      'designatedSilverEnabled': false,
      'maxSilverWon': 0,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));

    await _recalculateAllProductPrices(
      goldWon: 0,
      silverWon: 0,
      maxSilverWon: 0,
      designatedSilverEnabled: false,
      designatedSilverWon: 0,
    );

    if (!mounted) return;
    setState(() {
      _editingGold = false;
      _editingSilver = false;
      _designatedSilverEnabled = false;
      _goldWon = 0;
      _silverWon = 0;
      _goldC.text = _formatKRW(0);
      _silverC.text = _formatKRW(0);
    });
  }

  Future<void> _openInventoryPage() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const InventoryAdminPage()));
  }

  Future<void> _handleInventoryAction(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> allDocs,
      ) async {
    if (_selectedProductIds.isEmpty) {
      await _openInventoryPage();
      return;
    }

    final selectedDocs = allDocs
        .where((doc) => _selectedProductIds.contains(doc.id))
        .toList(growable: false);

    if (selectedDocs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('선택된 제품을 찾을 수 없습니다.')),
      );
      return;
    }

    final entryDrafts = <String, List<_SelectedInventoryEntryDraft>>{};

    for (final doc in selectedDocs) {
      final data = doc.data();
      final code = (data['code'] ?? '').toString().trim();
      final preset = await _loadLatestInventoryPreset(productId: doc.id, code: code);
      final defaultMaterial = _defaultMaterialForProduct(data);

      final presetCategory = _presetString(preset, ['category', 'classification']);
      final presetMaterial = _presetString(preset, ['material']);
      final presetColor = _presetString(preset, ['color']);
      final presetLocation = _presetString(preset, ['stockOwnerLabel', 'stockTypeLabel', 'location', 'holder']);
      final presetSize = _presetString(preset, ['size']);
      final presetWeightValue = _presetWeight(preset);
      final presetWeight = presetWeightValue > 0
          ? presetWeightValue.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '')
          : '';

      entryDrafts[doc.id] = [
        _SelectedInventoryEntryDraft(
          category: _inventoryCategoryOptions.contains(presetCategory)
              ? presetCategory
              : _guessInventoryCategory(data),
          material: _allMaterialLabels.contains(presetMaterial)
              ? presetMaterial
              : defaultMaterial,
          color: _inventoryColorOptions.contains(presetColor)
              ? presetColor
              : _guessInventoryColor(data),
          location: _inventoryLocationOptions.contains(presetLocation)
              ? presetLocation
              : _inventoryLocationOptions.first,
          sizeText: presetSize.isNotEmpty ? presetSize : (data['size'] ?? '').toString().trim(),
          weightText: presetWeight.isNotEmpty
              ? presetWeight
              : _weightTextForMaterial(
            data,
            _allMaterialLabels.contains(presetMaterial)
                ? presetMaterial
                : defaultMaterial,
          ),
        ),
      ];
    }

    bool? confirmed;
    try {
      confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final cs = Theme.of(ctx).colorScheme;
          return StatefulBuilder(
            builder: (ctx, setLocal) {
              Widget rowCard(QueryDocumentSnapshot<Map<String, dynamic>> doc) {
                final data = doc.data();
                final code = (data['code'] ?? '').toString().trim();
                final brand = (data['brand'] ?? '').toString().trim();
                final collection = (data['collection'] ?? '').toString().trim();
                final materials = _materialOptionsForProduct(data);
                final entries = entryDrafts[doc.id]!;
                final qty = entries.length;

                Widget buildFieldLabel(String label) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      label,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  );
                }

                Widget buildDropdownField({
                  required String label,
                  required String value,
                  required List<String> options,
                  required ValueChanged<String?> onChanged,
                  double? width,
                }) {
                  final child = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildFieldLabel(label),
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: cs.surface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: cs.outlineVariant),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: value,
                            isExpanded: true,
                            icon: const Icon(Icons.arrow_drop_down),
                            style: TextStyle(
                              color: cs.onSurface,
                              fontWeight: FontWeight.w700,
                              fontSize: 13,
                            ),
                            items: options
                                .map((e) => DropdownMenuItem<String>(
                              value: e,
                              child: Text(e, overflow: TextOverflow.ellipsis),
                            ))
                                .toList(),
                            onChanged: onChanged,
                          ),
                        ),
                      ),
                    ],
                  );
                  return width == null ? child : SizedBox(width: width, child: child);
                }

                Widget buildTextField({
                  required String label,
                  required TextEditingController controller,
                  double? width,
                  TextInputType? keyboardType,
                  List<TextInputFormatter>? inputFormatters,
                }) {
                  final child = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      buildFieldLabel(label),
                      SizedBox(
                        height: 40,
                        child: TextField(
                          controller: controller,
                          keyboardType: keyboardType,
                          inputFormatters: inputFormatters,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                          decoration: InputDecoration(
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: cs.outlineVariant),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: cs.outlineVariant),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: cs.primary),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                  return width == null ? child : SizedBox(width: width, child: child);
                }

                Widget buildEntrySection(_SelectedInventoryEntryDraft entry, int index) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (index > 0) ...[
                        Divider(height: 24, color: cs.outlineVariant),
                        Text(
                          '추가 항목 ${index + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                            color: cs.primary,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          buildDropdownField(
                            label: '분류',
                            value: entry.category,
                            options: _inventoryCategoryOptions,
                            width: 120,
                            onChanged: (v) => setLocal(() => entry.category = v ?? entry.category),
                          ),
                          buildDropdownField(
                            label: '재질',
                            value: entry.material,
                            options: materials,
                            width: 110,
                            onChanged: (v) {
                              if (v == null) return;
                              setLocal(() {
                                entry.material = v;
                                entry.weightController.text = _weightTextForMaterial(data, v);
                              });
                            },
                          ),
                          buildDropdownField(
                            label: '색상',
                            value: entry.color,
                            options: _inventoryColorOptions,
                            width: 110,
                            onChanged: (v) => setLocal(() => entry.color = v ?? entry.color),
                          ),
                          buildTextField(
                            label: '사이즈',
                            controller: entry.sizeController,
                            width: 100,
                          ),
                          buildTextField(
                            label: '중량(g)',
                            controller: entry.weightController,
                            width: 100,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9\.]'))],
                          ),
                          buildDropdownField(
                            label: '보유 위치',
                            value: entry.location,
                            options: _inventoryLocationOptions,
                            width: 140,
                            onChanged: (v) => setLocal(() => entry.location = v ?? entry.location),
                          ),
                        ],
                      ),
                    ],
                  );
                }

                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  code.isEmpty ? doc.id : code,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  [brand, collection].where((e) => e.isNotEmpty).join(' · ').isEmpty
                                      ? '-'
                                      : [brand, collection].where((e) => e.isNotEmpty).join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: cs.onSurfaceVariant,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: qty > 1
                                ? () => setLocal(() {
                              final removed = entries.removeLast();
                              removed.dispose();
                            })
                                : null,
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                          SizedBox(
                            width: 28,
                            child: Text(
                              '$qty',
                              textAlign: TextAlign.center,
                              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            onPressed: qty < 999
                                ? () => setLocal(() {
                              final last = entries.last;
                              entries.add(
                                _SelectedInventoryEntryDraft(
                                  category: last.category,
                                  material: last.material,
                                  color: last.color,
                                  location: last.location,
                                  sizeText: '',
                                  weightText: _weightTextForMaterial(data, last.material),
                                ),
                              );
                            })
                                : null,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      ...[
                        for (int index = 0; index < entries.length; index++)
                          buildEntrySection(entries[index], index),
                      ],
                    ],
                  ),
                );
              }

              return AlertDialog(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
                contentPadding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                title: Text(
                  '선택 제품 재고 등록 (${selectedDocs.length}개)',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                content: SizedBox(
                  width: 760,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(
                          '선택한 제품의 재고 등록 정보를 입력해주세요.',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 14),
                        ...selectedDocs.map(rowCard),
                      ],
                    ),
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('취소'),
                  ),

                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                    ),
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text(
                      '재고 등록',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      for (final entries in entryDrafts.values) {
        for (final entry in entries) {
          entry.dispose();
        }
      }
    }

    if (confirmed != true) return;

    setState(() => _isBulkRegisteringInventory = true);
    try {
      final db = FirebaseFirestore.instance;
      final user = FirebaseAuth.instance.currentUser;
      final nowTs = Timestamp.now();
      final rawEmail = (user?.email ?? '').trim();
      final rawUid = (user?.uid ?? '').trim();
      final actorLabel = rawEmail.isNotEmpty
          ? rawEmail.split('@').first
          : (rawUid.isNotEmpty
          ? rawUid.substring(0, rawUid.length >= 6 ? 6 : rawUid.length)
          : '관리자');
      WriteBatch batch = db.batch();
      int opCount = 0;
      int totalRegistered = 0;

      Future<void> flush() async {
        if (opCount == 0) return;
        await batch.commit();
        batch = db.batch();
        opCount = 0;
      }

      for (final doc in selectedDocs) {
        final entries = entryDrafts[doc.id] ?? const <_SelectedInventoryEntryDraft>[];
        if (entries.isEmpty) continue;
        totalRegistered += entries.length;
        final data = doc.data();
        final productCode = (data['code'] ?? '').toString().trim();
        final setCode = (data['setCode'] ?? '').toString().trim();
        final brand = (data['brand'] ?? '').toString().trim();
        final collection = (data['collection'] ?? '').toString().trim();

        final countPayload = {
          'stockCount': FieldValue.increment(entries.length),
          'inventoryCount': FieldValue.increment(entries.length),
          'updatedAt': nowTs,
        };

        batch.set(
          db.collection('products').doc(doc.id),
          countPayload,
          SetOptions(merge: true),
        );
        opCount++;

        batch.set(
          db.collection('products_public').doc(doc.id),
          countPayload,
          SetOptions(merge: true),
        );
        opCount++;

        for (final entry in entries) {
          final category = entry.category.trim();
          final material = entry.material.trim();
          final color = entry.color.trim();
          final size = entry.sizeController.text.trim();
          final location = entry.location.trim().isEmpty
              ? _inventoryLocationOptions.first
              : entry.location.trim();
          final weightRaw = entry.weightController.text.trim();
          final weightG = _parseWeightValue(weightRaw);

          batch.set(
            db.collection('inventory_items').doc(),
            {
              'productId': doc.id,
              'code': productCode,
              'setCode': setCode,
              'brand': brand,
              'collection': collection,
              'category': category,
              'classification': category,
              'material': material,
              'color': color,
              'size': size,
              'weightG': weightG,
              'weight': weightG,
              'location': location,
              'holder': location,
              'stockOwnerLabel': location,
              'stockTypeLabel': location,
              'ownerType': location == '관리자 보유' ? 'admin' : 'custom',
              'status': 'in_stock',
              'imageUrl': (data['imageUrl'] ?? '').toString().trim(),
              'registeredBy': user?.uid,
              'registeredByUid': user?.uid,
              'source': 'admin_selected_register',
              'registeredAt': nowTs,
              'createdAt': nowTs,
              'updatedAt': nowTs,
            },
          );
          opCount++;
          if (opCount >= 420) {
            await flush();
          }
        }
      }

      await flush();

      if (!mounted) return;
      setState(() {
        _selectedProductIds.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('재고 ${totalRegistered}건을 등록했습니다.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            e.toString().contains('permission-denied')
                ? '재고 등록 권한이 없습니다. Firestore 규칙에서 inventory_items 컬렉션 쓰기 권한을 확인해주세요.'
                : '재고 등록 실패: $e',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isBulkRegisteringInventory = false);
      }
    }
  }

  Future<void> _openUserManageGuarded() async {
    if (!_roleLoaded) return;
    if (!_isSuperAdminUser) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('최종 관리자만 회원 관리에 들어갈 수 있습니다.')));
      return;
    }
    if (!mounted) return;
    Navigator.push(context, MaterialPageRoute(builder: (_) => const UserManagePage()));
  }



  Future<void> _openGradePricingInspector() async {
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const GradePricingInspectorPage()),
    );
  }

  Future<bool> _confirmDeleteProduct(String code) async {
    final cs = Theme.of(context).colorScheme;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: const Text('제품 삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: Text(code.isEmpty ? '이 제품을 완전히 삭제하시겠습니까?\n\n(DB에서 영구 삭제됩니다.)' : '[$code] 제품을 완전히 삭제하시겠습니까?\n\n(DB에서 영구 삭제됩니다.)'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant))),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)), elevation: 0),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제하기', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _tryDeleteStorageImage(String imageUrl) async {
    final url = imageUrl.trim();
    if (url.isEmpty) return;
    try {
      if (url.startsWith('gs://') || url.startsWith('https://') || url.startsWith('http://')) {
        await FirebaseStorage.instance.refFromURL(url).delete();
      }
    } catch (_) {}
  }

  Future<void> _deleteProduct({required String productId, required String code, required String imageUrl}) async {
    if (_deletingIds.contains(productId)) return;

    final ok = await _confirmDeleteProduct(code);
    if (!ok) return;

    setState(() => _deletingIds.add(productId));

    try {
      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.delete(db.collection('products').doc(productId));
      batch.delete(db.collection('products_public').doc(productId));
      await batch.commit();
      await _tryDeleteStorageImage(imageUrl);

      if (mounted) {
        _selectedProductIds.remove(productId);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('제품이 삭제되었습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('삭제 실패: $e')));
    } finally {
      if (mounted) setState(() => _deletingIds.remove(productId));
    }
  }

  Future<Set<String>> _loadFavoriteIds() async {
    final ref = _favoriteItemsRef;
    if (ref == null) return <String>{};
    try {
      final snap = await ref.get();
      return snap.docs.map((e) => e.id).toSet();
    } catch (_) { return <String>{}; }
  }

  Future<void> _toggleFavorite(String productId, bool currentlyFavorite) async {
    final ref = _favoriteItemsRef;
    if (ref == null) return;
    if (_favoritePending.contains(productId)) return;

    setState(() {
      _favoritePending.add(productId);
      if (currentlyFavorite) _favoriteOptimistic.remove(productId);
      else _favoriteOptimistic.add(productId);
    });

    try {
      final docRef = ref.doc(productId);
      if (currentlyFavorite) await docRef.delete();
      else await docRef.set({'createdAt': FieldValue.serverTimestamp()});
    } catch (_) {
      if (!mounted) return;
      setState(() {
        if (currentlyFavorite) _favoriteOptimistic.add(productId);
        else _favoriteOptimistic.remove(productId);
      });
    } finally {
      if (!mounted) return;
      setState(() => _favoritePending.remove(productId));
    }
  }

  Future<void> _toggleNewFlag(String productId, bool currentlyNew) async {
    if (_newPending.contains(productId)) return;
    setState(() => _newPending.add(productId));
    try {
      final data = {'isNew': !currentlyNew, 'updatedAt': FieldValue.serverTimestamp()};
      await FirebaseFirestore.instance.collection('products').doc(productId).set(data, SetOptions(merge: true));
      await FirebaseFirestore.instance.collection('products_public').doc(productId).set(data, SetOptions(merge: true));
    } finally {
      if (mounted) setState(() => _newPending.remove(productId));
    }
  }

  void _toggleSelectedProduct(String productId) {
    setState(() {
      if (_selectedProductIds.contains(productId)) {
        _selectedProductIds.remove(productId);
      } else {
        _selectedProductIds.add(productId);
      }
    });
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _sortProductDocs(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, int goldWon) {
    final list = [...docs];


    int price14kOf(Map<String, dynamic> d) {
      return _displayGoldPriceForCard(
        data: d,
        goldWon: goldWon,
        materialKey: '14k',
        expectedKey: 'expectedPrice14kWon',
        byGradeField: 'expectedPrice14kWonByGrade',
      );
    }

    DateTime updatedAtOf(Map<String, dynamic> d) {
      final ts = d['updatedAt'];
      if (ts is Timestamp) return ts.toDate();
      final created = d['createdAt'];
      if (created is Timestamp) return created.toDate();
      return DateTime.fromMillisecondsSinceEpoch(0);
    }

    String codeOf(Map<String, dynamic> d) => (d['code'] ?? '').toString().trim().toLowerCase();

    list.sort((a, b) {
      final da = a.data();
      final db = b.data();
      int result;
      switch (_sortType) {
        case 'name': result = codeOf(da).compareTo(codeOf(db)); break;
        case 'price': result = price14kOf(da).compareTo(price14kOf(db)); break;
        case 'time': default: result = updatedAtOf(da).compareTo(updatedAtOf(db)); break;
      }
      return _sortAsc ? result : -result;
    });

    return list;
  }


  int _savedOrFallbackGoldPrice({
    required Map<String, dynamic> d,
    required int goldWon,
    required String materialKey,
    required String expectedKey,
  }) {
    final saved = d[expectedKey];
    if (saved is num && saved.toInt() > 0) {
      return _roundTo1000(saved.toInt());
    }

    final weight = (d['weightByMaterial']?[materialKey] as num?)?.toDouble() ?? 0;
    final laborGold = (d['laborWonGold'] as num?)?.toInt() ?? (d['laborWon'] as num?)?.toInt() ?? 0;
    final marginGold = (d['marginWonGold'] as num?)?.toInt() ?? (d['marginWon'] as num?)?.toInt() ?? 0;
    final ratio = _goldRatio(materialKey);

    if (goldWon <= 0 || weight <= 0 || ratio <= 0) return 0;
    final base = ((goldWon * ratio) / 3.75) * weight;
    return _roundTo1000(base.round() + laborGold + marginGold);
  }

  int _displaySilverPrice({
    required Map<String, dynamic> d,
    required int silverWon,
    required bool designatedSilverEnabled,
    required int designatedSilverWon,
  }) {
    final weight = (d['weightByMaterial']?['silver'] as num?)?.toDouble() ?? 0;
    final laborSilver = (d['laborWonSilver'] as num?)?.toInt() ?? 0;
    final marginSilver = (d['marginWonSilver'] as num?)?.toInt() ?? 0;

    final manualSilver = (d['silverManualPriceWon'] as num?)?.toInt() ?? 0;
    final highestPriceWon = (d['highestPriceWon'] as num?)?.toInt() ?? 0;
    final highestFixed = d['highestPriceFixed'] == true;
    final silverMode = (d['silverPriceMode'] ?? '').toString();

    final appliedSilverWon =
    designatedSilverEnabled ? designatedSilverWon : silverWon;

    if (manualSilver > 0 && silverMode == 'manual_or_current') {
      return _roundTo1000(manualSilver);
    }

    if (highestFixed || silverMode == 'highest') {
      return _roundTo1000(highestPriceWon);
    }

    if (appliedSilverWon <= 0 || weight <= 0) return 0;
    final preTax = (((appliedSilverWon * 1.2) / 3.75) * weight) + laborSilver + marginSilver;
    return _roundTo1000((preTax * 1.1).round());
  }

  InputDecoration _officeDeco(String hint, {Widget? prefixIcon}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      hintText: hint,
      prefixIcon: prefixIcon,
      isDense: true,
      filled: true,
      fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: cs.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: cs.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(6),
        borderSide: BorderSide(color: cs.primary, width: 1.4),
      ),
    );
  }



  double _appBarBottomHeightForWidth(
      double width, {
        required bool useToolbarRates,
        required bool isMobile,
      }) {
    if (width >= 1050) return 88;
    if (width >= 760) return 132;
    if (width >= 530) return 172;
    return 214;
  }

  double _toolbarRatesWidthForScreen(double screenWidth) {
    return math.max(360.0, screenWidth - 240.0);
  }


  Widget _buildTopControlPanel(
      int goldWon,
      int silverWon,
      int designatedSilverWon,
      int maxSilverWon,
      bool isMobile, {
        bool embedInToolbar = false,
      }) {
    final cs = Theme.of(context).colorScheme;

    Future<void> toggleDesignatedSilver() async {
      final next = !_designatedSilverEnabled;
      await _rateRef.set({
        'designatedSilverEnabled': next,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (!mounted) return;
      setState(() {
        _designatedSilverEnabled = next;
        if (!_editingSilver) {
          _silverC.text = _formatKRW(next ? designatedSilverWon : silverWon);
        }
      });
    }

    Widget buildRateValueField({
      required TextEditingController controller,
      required bool editing,
      required String valueText,
      required VoidCallback onTapValue,
      required ValueChanged<bool> onChangedEditing,
      ValueChanged<String>? onSubmitted,
      required double minWidth,
      required double maxWidth,
    }) {
      final boxConstraints = BoxConstraints(
        minWidth: minWidth,
        maxWidth: maxWidth,
        minHeight: 30,
      );

      if (editing) {
        return ConstrainedBox(
          constraints: boxConstraints,
          child: TextField(
            controller: controller,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[0-9,만원원\s]')),
              ThousandsSeparatorInputFormatter(),
            ],
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmitted: onSubmitted,
            onTapOutside: (_) => onChangedEditing(false),
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: cs.surface,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: cs.primary, width: 1.2),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: cs.primary, width: 1.2),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(6),
                borderSide: BorderSide(color: cs.primary, width: 1.4),
              ),
            ),
          ),
        );
      }

      return InkWell(
        onTap: onTapValue,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          constraints: boxConstraints,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: Text(
            valueText,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
          ),
        ),
      );
    }

    Widget buildInlineRate({
      required String title,
      required TextEditingController controller,
      required bool editing,
      required String valueText,
      required VoidCallback onTapValue,
      required ValueChanged<bool> onChangedEditing,
      ValueChanged<String>? onSubmitted,
      String? tooltipMessage,
      required double minWidth,
      required double maxWidth,
    }) {
      final label = tooltipMessage == null
          ? Text(
        '$title :',
        style: TextStyle(
          fontWeight: FontWeight.w800,
          fontSize: 12,
          color: cs.onSurfaceVariant,
        ),
      )
          : Tooltip(
        waitDuration: const Duration(milliseconds: 250),
        message: tooltipMessage,
        child: MouseRegion(
          cursor: SystemMouseCursors.help,
          child: Text(
            '$title :',
            style: TextStyle(
              fontWeight: FontWeight.w800,
              fontSize: 12,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      );

      return Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          label,
          buildRateValueField(
            controller: controller,
            editing: editing,
            valueText: valueText,
            onTapValue: onTapValue,
            onChangedEditing: onChangedEditing,
            onSubmitted: onSubmitted,
            minWidth: minWidth,
            maxWidth: maxWidth,
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final valueMinWidth = width < 430 ? 88.0 : 92.0;
        final valueMaxWidth = width < 430 ? 116.0 : 124.0;

        final saveBtn = SizedBox(
          width: 76,
          child: ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.primary,
              foregroundColor: cs.onPrimary,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              elevation: 0,
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _isRecalculatingPrices ? null : _saveRates,
            child: const Text(
              '저장',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
        );

        final resetBtn = SizedBox(
          width: 86,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              side: BorderSide(color: cs.outlineVariant),
              minimumSize: const Size(0, 34),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            onPressed: _isRecalculatingPrices ? null : _resetRates,
            child: const Text(
              '초기화',
              style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12),
            ),
          ),
        );

        final buttonsInline = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            saveBtn,
            const SizedBox(width: 6),
            resetBtn,
          ],
        );

        final buttonsStack = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            saveBtn,
            const SizedBox(height: 6),
            resetBtn,
          ],
        );

        final toggleWrap = Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: toggleDesignatedSilver,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '지정금액',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 11.5,
                    color: _designatedSilverEnabled
                        ? cs.primary
                        : cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 5),
                AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  width: 36,
                  height: 20,
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    color: _designatedSilverEnabled
                        ? const Color(0xFF3DA5FF)
                        : cs.outlineVariant,
                  ),
                  child: AnimatedAlign(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOutCubic,
                    alignment: _designatedSilverEnabled
                        ? Alignment.centerRight
                        : Alignment.centerLeft,
                    child: Container(
                      width: 16,
                      height: 16,
                      decoration: const BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

        final goldInline = buildInlineRate(
          title: '순금',
          controller: _goldC,
          valueText: _formatKRW(goldWon),
          editing: _editingGold,
          onTapValue: () => setState(() {
            _goldC.text = _goldWon <= 0 ? '' : formatWon(_goldWon.toDouble());
            _goldC.selection = TextSelection.collapsed(offset: _goldC.text.length);
            _editingGold = true;
          }),
          onChangedEditing: (v) => setState(() => _editingGold = v),
          onSubmitted: (_) => _saveRates(),
          minWidth: valueMinWidth,
          maxWidth: valueMaxWidth,
        );

        final silverInline = buildInlineRate(
          title: '순은',
          controller: _silverC,
          valueText: _formatKRW(
            _designatedSilverEnabled ? designatedSilverWon : silverWon,
          ),
          editing: _editingSilver,
          onTapValue: () => setState(() {
            final shown = _designatedSilverEnabled
                ? designatedSilverWon
                : (_silverWon <= 0 ? 0 : (_silverWon / 0.9).round());
            _silverC.text = shown <= 0 ? '' : formatWon(shown.toDouble());
            _silverC.selection = TextSelection.collapsed(offset: _silverC.text.length);
            _editingSilver = true;
          }),
          onChangedEditing: (v) => setState(() => _editingSilver = v),
          onSubmitted: (_) => _saveRates(),
          tooltipMessage: '최고 ${_formatKRW(maxSilverWon)}',
          minWidth: valueMinWidth,
          maxWidth: valueMaxWidth,
        );

        if (width >= 650) {
          return Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 2),
            child: Wrap(
              spacing: 12,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [goldInline, silverInline, toggleWrap, buttonsInline],
            ),
          );
        }

        if (width >= 460) {
          return Padding(
            padding: const EdgeInsets.only(top: 2, bottom: 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [goldInline, silverInline, toggleWrap],
                ),
                const SizedBox(height: 6),
                buttonsInline,
              ],
            ),
          );
        }

        return Padding(
          padding: const EdgeInsets.only(top: 2, bottom: 2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              goldInline,
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [silverInline, toggleWrap],
              ),
              const SizedBox(height: 6),
              buttonsStack,
            ],
          ),
        );
      },
    );
  }



  Widget _buildAppBarSearchAndBrandRow(bool isMobile) {
    final cs = Theme.of(context).colorScheme;
    final brandOptions =
    _cachedBrandOptions.isEmpty ? const ['전체'] : _cachedBrandOptions;
    final selectedBrand =
    brandOptions.contains(_selectedBrand) ? _selectedBrand : '전체';

    const fieldHeight = 38.0;

    final searchField = TextField(
      controller: _searchC,
      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
      decoration: _officeDeco(
        '품번 / 설명 검색',
        prefixIcon: const Icon(Icons.search, size: 18),
      ),
    );

    final brandDropdown = Container(
      height: fieldHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: selectedBrand,
          isDense: true,
          isExpanded: true,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: _onText(context),
            fontSize: 13,
          ),
          selectedItemBuilder: (context) => brandOptions
              .map(
                (brand) => Align(
              alignment: Alignment.centerLeft,
              child: Text(
                brand == '전체' ? '브랜드' : brand,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: _onText(context),
                  fontSize: 13,
                ),
              ),
            ),
          )
              .toList(),
          icon: const Icon(Icons.arrow_drop_down, size: 18),
          items: brandOptions
              .map(
                (brand) => DropdownMenuItem<String>(
              value: brand,
              child: Text(brand, overflow: TextOverflow.ellipsis),
            ),
          )
              .toList(),
          onChanged: (v) {
            if (v == null) return;
            setState(() => _selectedBrand = v);
          },
        ),
      ),
    );

    final sortDropdown = Container(
      height: fieldHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String>(
          value: _sortType,
          isDense: true,
          isExpanded: true,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: _onText(context),
            fontSize: 12.5,
          ),
          icon: const Icon(Icons.arrow_drop_down, size: 18),
          items: const [
            DropdownMenuItem(value: 'time', child: Text('등록순')),
            DropdownMenuItem(value: 'name', child: Text('품번순')),
            DropdownMenuItem(value: 'price', child: Text('14K가격순')),
          ],
          onChanged: (v) => setState(() => _sortType = v!),
        ),
      ),
    );

    final gradeDropdown = Container(
      height: fieldHeight,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border.all(color: cs.outlineVariant),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<int>(
          value: _displayPriceGrade,
          isDense: true,
          isExpanded: true,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: _onText(context),
            fontSize: 12.5,
          ),
          icon: const Icon(Icons.arrow_drop_down, size: 18),
          items: List.generate(
            4,
                (index) => DropdownMenuItem<int>(
              value: index,
              child: Text(index == 0 ? '기본가격' : '${index}등급 가격'),
            ),
          ),
          onChanged: (v) {
            if (v == null) return;
            setState(() => _displayPriceGrade = v);
          },
        ),
      ),
    );

    final sortDirBtn = SizedBox(
      width: 54,
      height: fieldHeight,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => setState(() => _sortAsc = !_sortAsc),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border.all(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            _sortAsc ? Icons.arrow_upward : Icons.arrow_downward,
            size: 17,
            color: cs.primary,
          ),
        ),
      ),
    );

    Widget tabBox(
        String label,
        _AdminFilterTab value, {
          Color? textColor,
          double width = 86,
        }) {
      return SizedBox(
        width: width,
        child: _tabButton(
          label,
          _tab == value,
              () => setState(() => _tab = value),
          textColor: textColor,
        ),
      );
    }

    Widget filterTabsWrap() {
      return Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          tabBox('전체', _AdminFilterTab.all, width: 72),
          tabBox('북마크', _AdminFilterTab.bookmarks, width: 88),
          tabBox('신상', _AdminFilterTab.newItems, textColor: Colors.orange, width: 72),
          tabBox('결정된 건', _AdminFilterTab.decidedOnly, width: 98),
          tabBox('재고', _AdminFilterTab.inStockOnly, width: 72),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;

        if (width >= 980) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 8,
                    child: SizedBox(height: fieldHeight, child: searchField),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(width: 120, height: fieldHeight, child: brandDropdown),
                  const SizedBox(width: 8),
                  SizedBox(width: 110, height: fieldHeight, child: sortDropdown),
                  const SizedBox(width: 8),
                  SizedBox(width: 116, height: fieldHeight, child: gradeDropdown),
                  const SizedBox(width: 8),
                  sortDirBtn,
                ],
              ),
              const SizedBox(height: 8),
              filterTabsWrap(),
            ],
          );
        }

        if (width >= 700) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    flex: 6,
                    child: SizedBox(height: fieldHeight, child: searchField),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(width: 120, height: fieldHeight, child: brandDropdown),
                  const SizedBox(width: 8),
                  SizedBox(width: 110, height: fieldHeight, child: sortDropdown),
                  const SizedBox(width: 8),
                  SizedBox(width: 116, height: fieldHeight, child: gradeDropdown),
                  const SizedBox(width: 8),
                  sortDirBtn,
                ],
              ),
              const SizedBox(height: 8),
              filterTabsWrap(),
            ],
          );
        }

        if (width >= 560) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: fieldHeight, child: searchField),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(child: SizedBox(height: fieldHeight, child: brandDropdown)),
                  const SizedBox(width: 8),
                  SizedBox(width: 110, height: fieldHeight, child: sortDropdown),
                  const SizedBox(width: 8),
                  SizedBox(width: 116, height: fieldHeight, child: gradeDropdown),
                  const SizedBox(width: 8),
                  sortDirBtn,
                ],
              ),
              const SizedBox(height: 8),
              filterTabsWrap(),
            ],
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(height: fieldHeight, child: searchField),
            const SizedBox(height: 8),
            SizedBox(height: fieldHeight, child: brandDropdown),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(child: SizedBox(height: fieldHeight, child: sortDropdown)),
                const SizedBox(width: 8),
                SizedBox(width: 116, height: fieldHeight, child: gradeDropdown),
                const SizedBox(width: 8),
                sortDirBtn,
              ],
            ),
            const SizedBox(height: 8),
            filterTabsWrap(),
          ],
        );
      },
    );
  }


  Widget _buildResponsiveTopSection(
      int goldWon,
      int silverWon,
      int designatedSilverWon,
      int maxSilverWon,
      bool isMobile,
      ) {
    final cs = Theme.of(context).colorScheme;
    final horizontalPadding = isMobile ? 12.0 : 18.0;

    return Material(
      color: cs.surface,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 6, horizontalPadding, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: _buildTopControlPanel(
                goldWon,
                silverWon,
                designatedSilverWon,
                maxSilverWon,
                isMobile,
              ),
            ),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(horizontalPadding, 0, horizontalPadding, 10),
            child: _buildAppBarSearchAndBrandRow(isMobile),
          ),
          Container(color: cs.outlineVariant, height: 1),
        ],
      ),
    );
  }

  Widget _buildFilterAndActionBar(
      int favoriteCount,
      List<String> brandOptions,
      bool isMobile,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> allDocs,
      ) {
    final cs = Theme.of(context).colorScheme;
    final width = MediaQuery.of(context).size.width;
    final hasSelection = _selectedProductIds.isNotEmpty;

    final inventoryButton = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: hasSelection ? cs.onPrimary : cs.primary,
        backgroundColor: hasSelection ? cs.primary : null,
        side: BorderSide(
          color: hasSelection ? cs.primary : cs.primary.withOpacity(0.5),
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      onPressed: _isBulkRegisteringInventory ? null : () => _handleInventoryAction(allDocs),
      icon: Icon(
        hasSelection
            ? Icons.playlist_add_check_circle_outlined
            : Icons.inventory_2_outlined,
        size: 16,
      ),
      label: Text(
        hasSelection ? '재고 등록 (${_selectedProductIds.length})' : '재고 확인',
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    final clearSelectionButton = OutlinedButton.icon(
      style: OutlinedButton.styleFrom(
        foregroundColor: cs.onSurfaceVariant,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      onPressed: () => setState(() => _selectedProductIds.clear()),
      icon: const Icon(Icons.close, size: 16),
      label: const Text(
        '선택 해제',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    final createButton = ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        minimumSize: const Size(0, 40),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      onPressed: () => Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const create_page.ProductCreatePage()),
      ),
      icon: const Icon(Icons.add, size: 16),
      label: const Text(
        '제품 등록',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    if (width < 640) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(width: double.infinity, child: inventoryButton),
          const SizedBox(height: 8),
          SizedBox(width: double.infinity, child: createButton),
          if (hasSelection) ...[
            const SizedBox(height: 8),
            SizedBox(width: double.infinity, child: clearSelectionButton),
          ],
        ],
      );
    }

    if (width < 900) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(child: inventoryButton),
              const SizedBox(width: 8),
              Expanded(child: createButton),
            ],
          ),
          if (hasSelection) ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: clearSelectionButton,
            ),
          ],
        ],
      );
    }

    return Row(
      children: [
        Expanded(child: inventoryButton),
        const SizedBox(width: 8),
        Expanded(child: createButton),
        if (hasSelection) ...[
          const SizedBox(width: 8),
          Expanded(child: clearSelectionButton),
        ],
      ],
    );
  }

  Widget _buildVerticalCard(Map<String, dynamic> d, String docId, String code, String setCode, String imageUrl, String stockQty, double g24, double g18, double g14, double g10, int p24, int p18, int p14, int p10, int pSilver, bool isDeleting, bool isSelected, bool isFavorite, bool favoriteLoading, bool isNew, bool newLoading, double imgH) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: isDeleting ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => edit_page.ProductEditPage(productId: docId))),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.outlineVariant)),
        child: Stack(
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: imgH,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      RepaintBoundary(
                        child: Container(
                          color: cs.surfaceContainerHighest.withOpacity(0.5), alignment: Alignment.center,
                          child: imageUrl.isEmpty ? Icon(Icons.image_not_supported_outlined, color: cs.onSurfaceVariant.withOpacity(0.5)) : Image.network(imageUrl, fit: BoxFit.contain, width: double.infinity, height: double.infinity),
                        ),
                      ),
                      Positioned(
                        top: 6, left: 6,
                        child: Row(
                          children: [
                            _CardIconButton(
                              icon: isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                              bgColor: isSelected ? cs.primary : Colors.black.withOpacity(0.4),
                              iconColor: Colors.white,
                              onTap: () => _toggleSelectedProduct(docId),
                            ),
                            const SizedBox(width: 4),
                            _CardIconButton(icon: isFavorite ? Icons.bookmark : Icons.bookmark_border, iconColor: isFavorite ? Colors.yellow[700] : Colors.white, onTap: favoriteLoading ? null : () => _toggleFavorite(docId, isFavorite)),
                            const SizedBox(width: 4),
                            _CardIconButton(icon: isNew ? Icons.local_fire_department : Icons.local_fire_department_outlined, bgColor: isNew ? Colors.orange : null, iconColor: Colors.white, onTap: newLoading ? null : () => _toggleNewFlag(docId, isNew)),
                          ],
                        ),
                      ),
                      Positioned(
                        top: 6, right: 6,
                        child: _CardIconButton(icon: Icons.delete_outline, iconColor: Colors.white, onTap: isDeleting ? null : () => _deleteProduct(productId: docId, code: code, imageUrl: imageUrl)),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            InkWell(
                              onTap: () => _openInventoryPage(),
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                child: Text(
                                  stockQty,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 12,
                                    color: cs.primary,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(child: _buildCodeLabel(d, code)),
                            if (setCode.trim().isNotEmpty)
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  setCode,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: cs.onPrimaryContainer,
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        _PriceRow(loading: _isRecalculatingPrices, label: '24K', weightText: _formatWeight(g24.toDouble()), priceText: _formatKRW(p24), isMobile: false),
                        _PriceRow(loading: _isRecalculatingPrices, label: '18K', weightText: _formatWeight(g18.toDouble()), priceText: _formatKRW(p18), isMobile: false),
                        _PriceRow(loading: _isRecalculatingPrices, label: '14K', weightText: _formatWeight(g14.toDouble()), priceText: _formatKRW(p14), highlight: true, isMobile: false),
                        _PriceRow(loading: _isRecalculatingPrices, label: '10K', weightText: _formatWeight(g10.toDouble()), priceText: _formatKRW(p10), isMobile: false),
                        _PriceRow(loading: _isRecalculatingPrices, label: 'Silver', weightText: _formatWeight((d['weightByMaterial']?['silver'] as num?)?.toDouble() ?? 0), priceText: _formatKRW(pSilver), isMobile: false),
                        const Spacer(),
                        Row(
                          children: [
                            Expanded(child: Text((d['brand'] ?? '').toString().trim().isEmpty ? '-' : (d['brand'] ?? '').toString().trim(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant))),
                            const SizedBox(width: 8),
                            Expanded(child: Text((d['collection'] ?? '').toString().trim().isEmpty ? '-' : (d['collection'] ?? '').toString().trim(), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant))),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            if (isDeleting) Positioned.fill(child: Container(color: Colors.white.withOpacity(0.7), alignment: Alignment.center, child: const CircularProgressIndicator())),
          ],
        ),
      ),
    );
  }

  Widget _buildHorizontalCard(Map<String, dynamic> d, String docId, String code, String setCode, String imageUrl, String stockQty, double g24, double g18, double g14, double g10, int p24, int p18, int p14, int p10, int pSilver, bool isDeleting, bool isSelected, bool isFavorite, bool favoriteLoading, bool isNew, bool newLoading) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      onTap: isDeleting ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => edit_page.ProductEditPage(productId: docId))),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.outlineVariant)),
        child: Stack(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: 108,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: cs.surfaceContainerHighest.withOpacity(0.5), alignment: Alignment.center,
                        child: imageUrl.isEmpty ? Icon(Icons.image_not_supported_outlined, color: cs.onSurfaceVariant.withOpacity(0.5)) : Image.network(imageUrl, fit: BoxFit.cover),
                      ),
                      Positioned(
                        top: 6, left: 6,
                        child: Column(
                          children: [
                            _CardIconButton(
                              icon: isSelected ? Icons.check_circle : Icons.radio_button_unchecked,
                              bgColor: isSelected ? cs.primary : Colors.black.withOpacity(0.4),
                              iconColor: Colors.white,
                              onTap: () => _toggleSelectedProduct(docId),
                            ),
                            const SizedBox(height: 4),
                            _CardIconButton(icon: isFavorite ? Icons.bookmark : Icons.bookmark_border, iconColor: isFavorite ? Colors.yellow[700] : Colors.white, onTap: favoriteLoading ? null : () => _toggleFavorite(docId, isFavorite)),
                            const SizedBox(height: 4),
                            _CardIconButton(icon: isNew ? Icons.local_fire_department : Icons.local_fire_department_outlined, bgColor: isNew ? Colors.orange : null, iconColor: Colors.white, onTap: newLoading ? null : () => _toggleNewFlag(docId, isNew)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            InkWell(
                              onTap: () => _openInventoryPage(),
                              borderRadius: BorderRadius.circular(4),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
                                child: Text(
                                  stockQty,
                                  style: TextStyle(
                                    fontWeight: FontWeight.w900,
                                    fontSize: 12,
                                    color: cs.primary,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(child: _buildCodeLabel(d, code)),
                            if (setCode.trim().isNotEmpty)
                              Container(
                                margin: const EdgeInsets.only(right: 24),
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: cs.primaryContainer,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  setCode,
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: cs.onPrimaryContainer,
                                  ),
                                ),
                              )
                            else
                              const SizedBox(width: 24),
                          ],
                        ),
                        const SizedBox(height: 4),
                        _PriceRow(loading: _isRecalculatingPrices, label: '24K', weightText: _formatWeight(g24), priceText: _formatKRW(p24), isMobile: true),
                        _PriceRow(loading: _isRecalculatingPrices, label: '18K', weightText: _formatWeight(g18), priceText: _formatKRW(p18), isMobile: true),
                        _PriceRow(loading: _isRecalculatingPrices, label: '14K', weightText: _formatWeight(g14), priceText: _formatKRW(p14), highlight: true, isMobile: true),
                        _PriceRow(loading: _isRecalculatingPrices, label: '10K', weightText: _formatWeight(g10), priceText: _formatKRW(p10), isMobile: true),
                        _PriceRow(loading: _isRecalculatingPrices, label: 'Silver', weightText: _formatWeight((d['weightByMaterial']?['silver'] as num?)?.toDouble() ?? 0), priceText: _formatKRW(pSilver), isMobile: true),
                        const Spacer(),
                        Row(
                          children: [
                            Expanded(child: Text((d['brand'] ?? '').toString().trim().isEmpty ? '-' : (d['brand'] ?? '').toString().trim(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant))),
                            Expanded(child: Text((d['collection'] ?? '').toString().trim().isEmpty ? '-' : (d['collection'] ?? '').toString().trim(), textAlign: TextAlign.right, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant))),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            Positioned(
              top: 6, right: 6,
              child: _CardIconButton(icon: Icons.delete_outline, iconColor: cs.error, bgColor: cs.errorContainer.withOpacity(0.8), onTap: isDeleting ? null : () => _deleteProduct(productId: docId, code: code, imageUrl: imageUrl)),
            ),
            if (isDeleting) Positioned.fill(child: Container(color: Colors.white.withOpacity(0.7), alignment: Alignment.center, child: const CircularProgressIndicator())),
          ],
        ),
      ),
    );
  }



  PreferredSizeWidget _buildAppBar(BuildContext context, bool isMobile) {
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.of(context).size.width;

    List<PopupMenuEntry<String>> buildMenuItems({
      bool includeRefresh = true,
      bool includeSettings = true,
      bool includeStaff = true,
      bool includeUser = true,
      bool includeLogout = true,
    }) {
      final items = <PopupMenuEntry<String>>[];
      if (includeRefresh) {
        items.add(const PopupMenuItem(value: 'refresh', child: Text('새로고침')));
      }
      if (includeSettings) {
        items.add(const PopupMenuItem(value: 'settings', child: Text('설정')));
      }
      if (includeStaff) {
        items.add(const PopupMenuItem(value: 'staff', child: Text('직원 관리')));
      }
      if (includeUser) {
        items.add(const PopupMenuItem(value: 'user', child: Text('회원 관리')));
        items.add(const PopupMenuItem(value: 'grade_pricing', child: Text('등급 가격 점검')));
      }
      if (includeLogout) {
        items.add(const PopupMenuItem(value: 'logout', child: Text('로그아웃')));
      }
      return items;
    }

    void onMenuSelected(String val) {
      if (val == 'refresh') _refreshAll();
      if (val == 'settings') {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SettingsPage()),
        );
      }
      if (val == 'staff') {
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StaffManagePage()),
        );
      }
      if (val == 'user') _openUserManageGuarded();
      if (val == 'grade_pricing') _openGradePricingInspector();
      if (val == 'logout') _confirmLogout();
    }

    Widget compactAction({
      required String tooltip,
      required IconData icon,
      required VoidCallback onPressed,
    }) {
      return IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: screenWidth < 560 ? 20 : 22),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        constraints: BoxConstraints.tightFor(
          width: screenWidth < 560 ? 34 : 38,
          height: 38,
        ),
        splashRadius: 18,
      );
    }

    Widget moreButton(List<PopupMenuEntry<String>> items) {
      final buttonWidth = screenWidth < 560 ? 34.0 : 38.0;

      return PopupMenuButton<String>(
        tooltip: '더보기',
        padding: EdgeInsets.zero,
        position: PopupMenuPosition.under,
        offset: const Offset(0, 4),
        constraints: const BoxConstraints(
          minWidth: 172,
          maxWidth: 220,
        ),
        onSelected: onMenuSelected,
        itemBuilder: (_) => items,
        child: SizedBox(
          width: buttonWidth,
          height: 38,
          child: Center(
            child: Icon(
              Icons.more_vert,
              size: screenWidth < 560 ? 20 : 22,
              color: cs.onSurface,
            ),
          ),
        ),
      );
    }

    List<Widget> actions;
    if (screenWidth >= 520) {
      actions = [
        compactAction(
          tooltip: '새로고침',
          onPressed: _refreshAll,
          icon: Icons.refresh,
        ),
        compactAction(
          tooltip: '설정',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SettingsPage()),
          ),
          icon: Icons.settings_outlined,
        ),
        compactAction(
          tooltip: '직원 관리',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const StaffManagePage()),
          ),
          icon: Icons.assignment_ind_outlined,
        ),
        compactAction(
          tooltip: '회원 관리',
          onPressed: _openUserManageGuarded,
          icon: Icons.manage_accounts_outlined,
        ),
        compactAction(
          tooltip: '등급 가격 점검',
          onPressed: _openGradePricingInspector,
          icon: Icons.rule_folder_outlined,
        ),
        compactAction(
          tooltip: '로그아웃',
          onPressed: _confirmLogout,
          icon: Icons.logout,
        ),
      ];
    } else if (screenWidth >= 430) {
      actions = [
        compactAction(
          tooltip: '새로고침',
          onPressed: _refreshAll,
          icon: Icons.refresh,
        ),
        compactAction(
          tooltip: '설정',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const SettingsPage()),
          ),
          icon: Icons.settings_outlined,
        ),
        compactAction(
          tooltip: '직원 관리',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const StaffManagePage()),
          ),
          icon: Icons.assignment_ind_outlined,
        ),
        moreButton(
          buildMenuItems(
            includeRefresh: false,
            includeSettings: false,
            includeStaff: false,
          ),
        ),
      ];
    } else {
      actions = [
        compactAction(
          tooltip: '새로고침',
          onPressed: _refreshAll,
          icon: Icons.refresh,
        ),
        moreButton(buildMenuItems(includeRefresh: false)),
      ];
    }

    return AppBar(
      automaticallyImplyLeading: false,
      title: null,
      centerTitle: false,
      titleSpacing: 0,
      backgroundColor: cs.surface,
      scrolledUnderElevation: 0,
      toolbarHeight: 38,
      actionsPadding: const EdgeInsets.only(right: 6),
      actionsIconTheme: IconThemeData(color: cs.onSurface, size: 22),
      actions: actions,
      bottom: PreferredSize(
        preferredSize: const Size.fromHeight(1),
        child: Container(color: cs.outlineVariant, height: 1),
      ),
    );
  }


  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isMobile = MediaQuery.of(context).size.width < 600;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: _buildAppBar(context, isMobile),
      body: FutureBuilder<Set<String>>(
        future: _loadFavoriteIds(),
        builder: (context, favSnap) {
          final favoriteIds = favSnap.data ?? <String>{};
          final optimisticIds = {...favoriteIds, ..._favoriteOptimistic};

          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: safeDocSnapshots(_rateRef),
            builder: (context, rateSnap) {
              final rateData = rateSnap.data?.data() ?? {};
              final goldWon = (rateData['goldWon'] as num?)?.toInt() ?? _goldWon;
              final silverWon = (rateData['silverWon'] as num?)?.toInt() ?? _silverWon;
              final designatedSilverWon =
                  (rateData['designatedSilverWon'] as num?)?.toInt() ?? silverWon;
              final designatedSilverEnabled =
                  rateData['designatedSilverEnabled'] == true;
              final maxSilverWon = (rateData['maxSilverWon'] as num?)?.toInt() ?? 0;

              if (!_editingGold && _goldWon != goldWon) {
                _goldWon = goldWon;
                _goldC.text = _formatKRW(goldWon);
              }
              if (!_editingSilver &&
                  (_silverWon != silverWon ||
                      _designatedSilverEnabled != designatedSilverEnabled)) {
                _silverWon = silverWon;
                _silverC.text = _formatKRW(
                  designatedSilverEnabled ? designatedSilverWon : silverWon,
                );
              }
              if (_designatedSilverEnabled != designatedSilverEnabled) {
                _designatedSilverEnabled = designatedSilverEnabled;
              }

              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: safeQuerySnapshots(FirebaseFirestore.instance.collection('products')),
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text('데이터베이스 연결 실패: ${snap.error}'));
                  if (!snap.hasData) return const Center(child: CircularProgressIndicator());

                  final allDocs = snap.data!.docs;
                  final brandOptions = _extractBrandOptions(allDocs);
                  _syncBrandOptions(brandOptions);
                  if (!brandOptions.contains(_selectedBrand)) {
                    WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _selectedBrand = '전체'); });
                  }

                  var docs = _sortProductDocs(allDocs, goldWon);
                  final q = _q.trim().toLowerCase();
                  if (q.isNotEmpty) {
                    docs = docs.where((d) {
                      final data = d.data();
                      final code = (data['code'] ?? '').toString().trim().toLowerCase();
                      final setCode = (data['setCode'] ?? '').toString().trim().toLowerCase();
                      final detail = (data['detail'] ?? '').toString().trim().toLowerCase();
                      final brand = (data['brand'] ?? '').toString().trim().toLowerCase();
                      final collection = (data['collection'] ?? '').toString().trim().toLowerCase();
                      return code.contains(q) || setCode.contains(q) || detail.contains(q) || brand.contains(q) || collection.contains(q);
                    }).toList();
                  }

                  if (_selectedBrand != '전체') docs = docs.where((d) => (d.data()['brand'] ?? '').toString().trim() == _selectedBrand).toList();

                  return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: safeQuerySnapshots(FirebaseFirestore.instance.collection('inventory_items')),
                    builder: (context, inventorySnap) {
                      final inventoryCountByProductId = <String, int>{};
                      final inventoryCountByCodeLegacy = <String, int>{};
                      final inventorySnapshotReady = inventorySnap.hasData;

                      if (inventorySnapshotReady) {
                        for (final item in inventorySnap.data!.docs) {
                          final itemData = item.data();
                          if (!_inventoryItemCountsAsStock(itemData)) continue;

                          final itemProductId = (itemData['productId'] ?? '').toString().trim();
                          if (itemProductId.isNotEmpty) {
                            inventoryCountByProductId[itemProductId] =
                                (inventoryCountByProductId[itemProductId] ?? 0) + 1;
                            continue;
                          }

                          final rawCode = (itemData['code'] ?? '').toString();
                          final key = _inventoryCodeKey(rawCode);
                          if (key.isEmpty) continue;
                          inventoryCountByCodeLegacy[key] =
                              (inventoryCountByCodeLegacy[key] ?? 0) + 1;
                        }
                      }

                      var filteredDocs = docs;
                      if (_tab == _AdminFilterTab.bookmarks) {
                        filteredDocs = filteredDocs.where((d) => optimisticIds.contains(d.id)).toList();
                      } else if (_tab == _AdminFilterTab.newItems) {
                        filteredDocs = filteredDocs.where((d) => d.data()['isNew'] == true).toList();
                      } else if (_tab == _AdminFilterTab.decidedOnly) {
                        filteredDocs = filteredDocs.where((d) => _decisionCountOf(d.data()) > 0).toList();
                      } else if (_tab == _AdminFilterTab.inStockOnly) {
                        filteredDocs = filteredDocs.where((d) => _inventoryCountOf(
                          productId: d.id,
                          data: d.data(),
                          inventoryCountByProductId: inventoryCountByProductId,
                          inventoryCountByCodeLegacy: inventoryCountByCodeLegacy,
                          inventorySnapshotReady: inventorySnapshotReady,
                        ) > 0).toList();
                      }

                      final emptyText = q.isNotEmpty
                          ? '검색 결과가 없습니다.'
                          : _selectedBrand != '전체'
                          ? '선택한 브랜드 제품이 없습니다.'
                          : _tab == _AdminFilterTab.bookmarks
                          ? '북마크한 제품이 없습니다.'
                          : _tab == _AdminFilterTab.newItems
                          ? '신상 제품이 없습니다.'
                          : _tab == _AdminFilterTab.decidedOnly
                          ? '결정된 제품이 없습니다.'
                          : _tab == _AdminFilterTab.inStockOnly
                          ? '재고 있는 제품이 없습니다.'
                          : '등록된 제품이 없습니다.';

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _buildResponsiveTopSection(goldWon, silverWon, designatedSilverWon, maxSilverWon, isMobile),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(isMobile ? 12 : 24, isMobile ? 12 : 16, isMobile ? 12 : 24, isMobile ? 12 : 24),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildFilterAndActionBar(favoriteIds.length, brandOptions, isMobile, allDocs),
                                  if (MediaQuery.of(context).size.width >= 900) const SizedBox(height: 16),
                                  Expanded(
                                    child: filteredDocs.isEmpty
                                        ? Center(child: Text(emptyText, style: TextStyle(fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)))
                                        : LayoutBuilder(
                                      builder: (context, c) {
                                        final w = c.maxWidth;
                                        final cross = w >= 1900 ? 8 : w >= 1640 ? 7 : w >= 1380 ? 6 : w >= 1140 ? 5 : w >= 920 ? 4 : w >= 690 ? 3 : w >= 500 ? 2 : 1;

                                        if (cross == 1) {
                                          return GridView.builder(
                                            itemCount: filteredDocs.length,
                                            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 1, mainAxisSpacing: 10, mainAxisExtent: 168),
                                            itemBuilder: (context, i) {
                                              final doc = filteredDocs[i]; final d = doc.data();
                                              final code = (d['code'] ?? '').toString().trim(); final setCode = (d['setCode'] ?? '').toString().trim();
                                              final imageUrl = (d['imageUrl'] ?? '').toString().trim();
                                              final g24 = (d['weightByMaterial']?['24k'] as num?)?.toDouble() ?? 0;
                                              final g18 = (d['weightByMaterial']?['18k'] as num?)?.toDouble() ?? 0;
                                              final g14 = (d['weightByMaterial']?['14k'] as num?)?.toDouble() ?? 0;
                                              final g10 = (d['weightByMaterial']?['10k'] as num?)?.toDouble() ?? 0;
                                              final p24 = _displayGoldPriceForCard(
                                                data: d,
                                                goldWon: goldWon,
                                                materialKey: '24k',
                                                expectedKey: 'expectedPrice24kWon',
                                                byGradeField: 'expectedPrice24kWonByGrade',
                                              );
                                              final p18 = _displayGoldPriceForCard(
                                                data: d,
                                                goldWon: goldWon,
                                                materialKey: '18k',
                                                expectedKey: 'expectedPrice18kWon',
                                                byGradeField: 'expectedPrice18kWonByGrade',
                                              );
                                              final p14 = _displayGoldPriceForCard(
                                                data: d,
                                                goldWon: goldWon,
                                                materialKey: '14k',
                                                expectedKey: 'expectedPrice14kWon',
                                                byGradeField: 'expectedPrice14kWonByGrade',
                                              );
                                              final p10 = _displayGoldPriceForCard(
                                                data: d,
                                                goldWon: goldWon,
                                                materialKey: '10k',
                                                expectedKey: 'expectedPrice10kWon',
                                                byGradeField: 'expectedPrice10kWonByGrade',
                                              );
                                              final pSilver = _displaySilverPriceForCard(
                                                data: d,
                                                silverWon: silverWon,
                                                designatedSilverEnabled: designatedSilverEnabled,
                                                designatedSilverWon: designatedSilverWon,
                                              );
                                              final stockQty = _inventoryCountOf(
                                                productId: doc.id,
                                                data: d,
                                                inventoryCountByProductId: inventoryCountByProductId,
                                                inventoryCountByCodeLegacy: inventoryCountByCodeLegacy,
                                                inventorySnapshotReady: inventorySnapshotReady,
                                              ).toString();

                                              return _buildHorizontalCard(d, doc.id, code, setCode, imageUrl, stockQty, g24, g18, g14, g10, p24, p18, p14, p10, pSilver, _deletingIds.contains(doc.id), _selectedProductIds.contains(doc.id), optimisticIds.contains(doc.id), _favoritePending.contains(doc.id), d['isNew'] == true, _newPending.contains(doc.id));
                                            },
                                          );
                                        }

                                        final cardW = (w - ((cross - 1) * 14)) / cross;
                                        final imgH = cardW * 0.74;
                                        final bodyH = 194.0;
                                        final extent = imgH + bodyH;

                                        return GridView.builder(
                                          itemCount: filteredDocs.length,
                                          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: cross, crossAxisSpacing: 14, mainAxisSpacing: 14, mainAxisExtent: extent),
                                          itemBuilder: (context, i) {
                                            final doc = filteredDocs[i]; final d = doc.data();
                                            final code = (d['code'] ?? '').toString().trim(); final setCode = (d['setCode'] ?? '').toString().trim();
                                            final imageUrl = (d['imageUrl'] ?? '').toString().trim();
                                            final g24 = (d['weightByMaterial']?['24k'] as num?)?.toDouble() ?? 0;
                                            final g18 = (d['weightByMaterial']?['18k'] as num?)?.toDouble() ?? 0;
                                            final g14 = (d['weightByMaterial']?['14k'] as num?)?.toDouble() ?? 0;
                                            final g10 = (d['weightByMaterial']?['10k'] as num?)?.toDouble() ?? 0;
                                            final p24 = _displayGoldPriceForCard(
                                              data: d,
                                              goldWon: goldWon,
                                              materialKey: '24k',
                                              expectedKey: 'expectedPrice24kWon',
                                              byGradeField: 'expectedPrice24kWonByGrade',
                                            );
                                            final p18 = _displayGoldPriceForCard(
                                              data: d,
                                              goldWon: goldWon,
                                              materialKey: '18k',
                                              expectedKey: 'expectedPrice18kWon',
                                              byGradeField: 'expectedPrice18kWonByGrade',
                                            );
                                            final p14 = _displayGoldPriceForCard(
                                              data: d,
                                              goldWon: goldWon,
                                              materialKey: '14k',
                                              expectedKey: 'expectedPrice14kWon',
                                              byGradeField: 'expectedPrice14kWonByGrade',
                                            );
                                            final p10 = _displayGoldPriceForCard(
                                              data: d,
                                              goldWon: goldWon,
                                              materialKey: '10k',
                                              expectedKey: 'expectedPrice10kWon',
                                              byGradeField: 'expectedPrice10kWonByGrade',
                                            );
                                            final pSilver = _displaySilverPriceForCard(
                                              data: d,
                                              silverWon: silverWon,
                                              designatedSilverEnabled: designatedSilverEnabled,
                                              designatedSilverWon: designatedSilverWon,
                                            );
                                            final stockQty = _inventoryCountOf(
                                              productId: doc.id,
                                              data: d,
                                              inventoryCountByProductId: inventoryCountByProductId,
                                              inventoryCountByCodeLegacy: inventoryCountByCodeLegacy,
                                              inventorySnapshotReady: inventorySnapshotReady,
                                            ).toString();

                                            return _buildVerticalCard(d, doc.id, code, setCode, imageUrl, stockQty, g24, g18, g14, g10, p24, p18, p14, p10, pSilver, _deletingIds.contains(doc.id), _selectedProductIds.contains(doc.id), optimisticIds.contains(doc.id), _favoritePending.contains(doc.id), d['isNew'] == true, _newPending.contains(doc.id), imgH);
                                          },
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  );
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _SelectedInventoryEntryDraft {
  _SelectedInventoryEntryDraft({
    required this.category,
    required this.material,
    required this.color,
    required this.location,
    String sizeText = '',
    String weightText = '',
  })  : sizeController = TextEditingController(text: sizeText),
        weightController = TextEditingController(text: weightText);

  String category;
  String material;
  String color;
  String location;
  final TextEditingController sizeController;
  final TextEditingController weightController;

  void dispose() {
    sizeController.dispose();
    weightController.dispose();
  }
}

class _CardIconButton extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final Color? bgColor;
  final VoidCallback? onTap;

  const _CardIconButton({required this.icon, this.iconColor, this.bgColor, this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: bgColor ?? Colors.black.withOpacity(0.4),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      child: InkWell(
        borderRadius: BorderRadius.circular(4),
        onTap: onTap,
        child: SizedBox(width: 28, height: 28, child: Icon(icon, color: iconColor ?? Colors.white, size: 15)),
      ),
    );
  }
}


class _AnimatedWonText extends StatelessWidget {
  final String priceText;
  final TextStyle style;
  final Duration duration;

  const _AnimatedWonText({
    required this.priceText,
    required this.style,
    this.duration = const Duration(milliseconds: 280),
  });

  int _parseWon(String text) {
    final digits = text.replaceAll(RegExp(r'[^0-9]'), '');
    return int.tryParse(digits) ?? 0;
  }

  String _formatWon(int value) {
    final s = value.toString();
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
    final target = _parseWon(priceText);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: target.toDouble()),
      duration: duration,
      curve: Curves.easeOutCubic,
      builder: (context, value, child) {
        return Text(
          _formatWon(value.round()),
          textAlign: TextAlign.right,
          style: style,
        );
      },
    );
  }
}

class _PriceRow extends StatelessWidget {
  final String label;
  final String weightText;
  final String priceText;
  final bool highlight;
  final bool isMobile;
  final bool loading;

  const _PriceRow({required this.label, required this.weightText, required this.priceText, this.highlight = false, required this.isMobile, this.loading = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = highlight ? cs.primary : cs.onSurfaceVariant;
    final fontSize = isMobile ? 11.0 : 12.0;

    return Padding(
      padding: EdgeInsets.only(bottom: isMobile ? 1 : 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: isMobile ? 36 : 42, child: Text(label, style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: fontSize, height: 1.2))),
          Expanded(child: Text(weightText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: fontSize, height: 1.2))),
          const SizedBox(width: 4),
          loading
              ? SizedBox(
            width: isMobile ? 14 : 16,
            height: isMobile ? 14 : 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          )
              : _AnimatedWonText(
            priceText: priceText,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: fontSize,
              color: color,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

class _RateEditField extends StatelessWidget {
  final String label;
  final TextEditingController controller;
  final String valueText;
  final bool editing;
  final VoidCallback onTapValue;
  final ValueChanged<bool> onChangedEditing;
  final ValueChanged<String>? onSubmitted;
  final Widget? inlineToggle;
  final bool inlineToggleInsideField;

  const _RateEditField({
    required this.label,
    required this.controller,
    required this.valueText,
    required this.editing,
    required this.onTapValue,
    required this.onChangedEditing,
    this.onSubmitted,
    this.inlineToggle,
    this.inlineToggleInsideField = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget buildTextOnlyField() {
      if (editing) {
        return TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp(r'[0-9,만원원\s]')),
            ThousandsSeparatorInputFormatter(),
          ],
          autofocus: true,
          textInputAction: TextInputAction.done,
          onSubmitted: onSubmitted,
          onTapOutside: (_) => onChangedEditing(false),
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
          decoration: const InputDecoration(
            isDense: true,
            isCollapsed: true,
            border: InputBorder.none,
            enabledBorder: InputBorder.none,
            focusedBorder: InputBorder.none,
            contentPadding: EdgeInsets.zero,
          ),
        );
      }

      return InkWell(
        onTap: onTapValue,
        borderRadius: BorderRadius.circular(4),
        child: Text(
          valueText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        ),
      );
    }

    if (inlineToggleInsideField) {
      return LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 420;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(
                  label,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(
                  horizontal: compact ? 10 : 12,
                  vertical: compact ? 8 : 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: editing ? cs.primary : cs.outlineVariant),
                  color: cs.surface,
                ),
                child: Row(
                  children: [
                    Expanded(child: buildTextOnlyField()),
                    if (inlineToggle != null) ...[
                      SizedBox(width: compact ? 8 : 12),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: inlineToggle!,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      );
    }

    final fieldView = editing
        ? TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.allow(RegExp(r'[0-9,만원원\s]')),
        ThousandsSeparatorInputFormatter(),
      ],
      autofocus: true,
      textInputAction: TextInputAction.done,
      onSubmitted: onSubmitted,
      onTapOutside: (_) => onChangedEditing(false),
      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      decoration: InputDecoration(
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        filled: true,
        fillColor: cs.surfaceContainerHighest.withOpacity(0.3),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: cs.primary, width: 1.5),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: cs.primary, width: 1.5),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(4),
          borderSide: BorderSide(color: cs.primary, width: 1.5),
        ),
      ),
    )
        : InkWell(
      onTap: onTapValue,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Text(
          valueText,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
        ),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 4),
        fieldView,
      ],
    );
  }
}
