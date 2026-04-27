import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/firestore_compat.dart';
import '../utils/number_input_formatter.dart';
import '../utils/price_calc.dart' as price_calc;
import '../utils/price_parser.dart';

class ProductEditPage extends StatefulWidget {
  final String productId;
  final bool showOwnAppBar;
  const ProductEditPage({
    super.key,
    required this.productId,
    this.showOwnAppBar = true,
  });

  @override
  State<ProductEditPage> createState() => _ProductEditPageState();
}

class _ProductEditPageState extends State<ProductEditPage> {
  DocumentReference<Map<String, dynamic>> get _ref =>
      FirebaseFirestore.instance.collection('products').doc(widget.productId);

  DocumentReference<Map<String, dynamic>> get _publicRef =>
      FirebaseFirestore.instance.collection('products_public').doc(widget.productId);

  DocumentReference<Map<String, dynamic>> get _rateRef =>
      FirebaseFirestore.instance.collection('rates').doc('current');

  FirebaseStorage get _storage => FirebaseStorage.instance;

  final _codeC = TextEditingController();
  final _setCodeC = TextEditingController();
  final _brandC = TextEditingController();
  final _collectionC = TextEditingController();
  final _detailC = TextEditingController();

  final _w24C = TextEditingController();
  final _w18C = TextEditingController();
  final _w14C = TextEditingController();
  final _w10C = TextEditingController();
  final _wSilverC = TextEditingController();

  final _w24F = FocusNode();
  final _w18F = FocusNode();
  final _w14F = FocusNode();
  final _w10F = FocusNode();
  final _wSilverF = FocusNode();

  final List<_GradePricingDraft> _gradeRows = List.generate(
    3,
        (i) => _GradePricingDraft(label: '${i + 1}등급'),
  );
  int _selectedGradeIndex = 0;
  final _expectedSilverC = TextEditingController();

  _GradePricingDraft get _selectedGrade {
    if (_gradeRows.isEmpty) {
      throw StateError('gradeRows must contain 3 fixed grades.');
    }
    if (_selectedGradeIndex < 0) _selectedGradeIndex = 0;
    if (_selectedGradeIndex >= _gradeRows.length) {
      _selectedGradeIndex = _gradeRows.length - 1;
    }
    return _gradeRows[_selectedGradeIndex];
  }

  String get _selectedGradeLabel => _selectedGrade.label;

  TextEditingController get _laborGoldC => _selectedGrade.laborGoldC;
  TextEditingController get _laborSilverC => _selectedGrade.laborSilverC;
  TextEditingController get _marginGoldC => _selectedGrade.marginGoldC;
  TextEditingController get _marginSilverC => _selectedGrade.marginSilverC;
  TextEditingController get _feeGoldC => _selectedGrade.feeGoldC;
  TextEditingController get _feeSilverC => _selectedGrade.feeSilverC;

  bool _loadedOnce = false;
  bool _saving = false;
  bool _deleting = false;

  bool get _marginGoldEdited => _selectedGrade.marginGoldEdited;
  set _marginGoldEdited(bool value) => _selectedGrade.marginGoldEdited = value;
  bool get _marginSilverEdited => _selectedGrade.marginSilverEdited;
  set _marginSilverEdited(bool value) => _selectedGrade.marginSilverEdited = value;
  bool get _feeGoldEdited => _selectedGrade.feeGoldEdited;
  set _feeGoldEdited(bool value) => _selectedGrade.feeGoldEdited = value;
  bool get _feeSilverEdited => _selectedGrade.feeSilverEdited;
  set _feeSilverEdited(bool value) => _selectedGrade.feeSilverEdited = value;

  XFile? _picked;
  String _imageUrl = '';
  String? _category;
  bool _showHighestSilver = false;

  static const List<String> _categoryOptions = [
    '목걸이',
    '반지',
    '팔찌',
    '귀걸이',
    'none',
  ];

  String _categoryValueForSave(String? value) {
    switch ((value ?? '').trim()) {
      case '목걸이': return 'necklace';
      case '반지': return 'ring';
      case '팔찌': return 'bracelet';
      case '귀걸이': return 'earring';
      case 'none': default: return 'none';
    }
  }

  static final _moneyFormatters = <TextInputFormatter>[
    FilteringTextInputFormatter.digitsOnly,
    ThousandsSeparatorInputFormatter(),
  ];

  static final _decimalFree = <TextInputFormatter>[
    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*$')),
  ];

  int _i(dynamic v, [int fb = 0]) => v is num ? v.toInt() : fb;
  double _d(dynamic v, [double fb = 0]) => v is num ? v.toDouble() : fb;

  int _parseWon(String raw) => (parseKoreanPrice(raw) ?? 0).round();

  double _parseGram(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0.0;
    final cleaned = t.replaceAll(',', '').replaceAll('g', '').replaceAll('G', '').replaceAll('그램', '').replaceAll(' ', '');
    final v = double.tryParse(cleaned);
    if (v == null) return 0.0;
    return double.parse(v.toStringAsFixed(3));
  }

  int _roundTo1000(int v) => price_calc.roundTo1000(v);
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

  String _formatWonText(int value) => formatWon(value.toDouble());

  void _setMoneyController(TextEditingController c, int value) {
    final next = value <= 0 ? '' : _formatWonText(value);
    if (c.text != next) {
      c.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
    }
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


  int _calcExpectedPrice({required price_calc.MaterialType type, required double weightG, required int goldRateWonPerDon, required int silverRateWonPerDon, required int laborWon, required int marginWon}) {
    final materialWon = price_calc.calcMaterialWon(type: type, weightG: weightG, goldRateWonPerDon: goldRateWonPerDon, silverRateWonPerDon: silverRateWonPerDon);
    final baseProductWon = price_calc.calcBaseProductWon(materialWon: materialWon, laborWon: laborWon, marginWon: marginWon);
    return price_calc.calcFinalPriceWon(baseProductWon: baseProductWon);
  }

  int _calcFinalPriceWonGold({required int goldRateWon, required String material, required double weightG, required int laborWon, required int marginWon}) {
    final ratio = _goldRatio(material);
    if (goldRateWon <= 0 || weightG <= 0 || ratio <= 0) return 0;
    final materialWon = (((goldRateWon * ratio) / 3.75) * weightG).round();
    final preTax = materialWon + laborWon + marginWon;
    return _applyTaxAndRound(preTax);
  }

  int _calcFinalPriceWonSilver({required int silverRateWon, required double weightG, required int laborWonSilver, required int marginWonSilver}) {
    if (silverRateWon <= 0 || weightG <= 0) return 0;
    final materialWon = (((silverRateWon * 1.2) / 3.75) * weightG).round();
    final preTax = materialWon + laborWonSilver + marginWonSilver;
    return _applyTaxAndRound(preTax);
  }

  int _savedOrCalculatedGoldPrice({
    required Map<String, dynamic> data,
    required String expectedKey,
    required int goldRateWon,
    required String material,
    required double weightG,
    required int laborWon,
    required int marginWon,
  }) {
    final saved = _i(data[expectedKey], 0);
    if (saved > 0) return _roundTo1000(saved);
    return _calcFinalPriceWonGold(
      goldRateWon: goldRateWon,
      material: material,
      weightG: weightG,
      laborWon: laborWon,
      marginWon: marginWon,
    );
  }

  int _savedOrCalculatedSilverPrice({
    required Map<String, dynamic> data,
    required int silverRateWon,
    required double weightG,
    required int laborWonSilver,
    required int marginWonSilver,
  }) {
    final saved = _i(data['expectedPriceSilverWon'], 0);
    if (saved > 0) return _roundTo1000(saved);
    return _calcFinalPriceWonSilver(
      silverRateWon: silverRateWon,
      weightG: weightG,
      laborWonSilver: laborWonSilver,
      marginWonSilver: marginWonSilver,
    );
  }

  String _fmtNum(num v) {
    if (v is int) return v.toString();
    final s = v.toStringAsFixed(3);
    return s.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  int _selectedGradeIndexFromData(Map<String, dynamic> data) {
    final saved = data['selectedPricingGradeIndex'];
    if (saved is num) {
      return saved.toInt().clamp(0, 2);
    }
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

  List<Map<String, dynamic>> _normalizedPricingRowsFromData(Map<String, dynamic> data) {
    final selectedIndex = _selectedGradeIndexFromData(data);
    final rows = List.generate(3, (i) {
      return <String, dynamic>{
        'label': '${i + 1}등급',
        'rank': i,
        'isDefault': i == selectedIndex,
        'gold': <String, dynamic>{
          'laborWon': _i(data['laborWonGold'], _i(data['laborWon'], 0)),
          'marginWon': _i(data['marginWonGold'], _i(data['marginWon'], 0)),
          'feeWon': _i(data['feeWonGold'], _i(data['feeWon'], 0)),
        },
        'silver': <String, dynamic>{
          'laborWon': _i(data['laborWonSilver'], 0),
          'marginWon': _i(data['marginWonSilver'], 0),
          'feeWon': _i(data['feeWonSilver'], 0),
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
            'laborWon': _i(gold['laborWon'], _i(data['laborWonGold'], _i(data['laborWon'], 0))),
            'marginWon': _i(gold['marginWon'], _i(data['marginWonGold'], _i(data['marginWon'], 0))),
            'feeWon': _i(gold['feeWon'], _i(data['feeWonGold'], _i(data['feeWon'], 0))),
          },
          'silver': <String, dynamic>{
            'laborWon': _i(silver['laborWon'], _i(data['laborWonSilver'], 0)),
            'marginWon': _i(silver['marginWon'], _i(data['marginWonSilver'], 0)),
            'feeWon': _i(silver['feeWon'], _i(data['feeWonSilver'], 0)),
          },
        };
      }
    }
    return rows;
  }

  List<Map<String, dynamic>> _buildPricingByGradePayload() {
    return List.generate(_gradeRows.length, (gradeIndex) {
      final grade = _gradeRows[gradeIndex];
      return <String, dynamic>{
        'label': grade.label,
        'rank': gradeIndex,
        'isDefault': gradeIndex == _selectedGradeIndex,
        'gold': <String, dynamic>{
          'laborWon': _parseWon(grade.laborGoldC.text),
          'marginWon': _parseWon(grade.marginGoldC.text),
          'feeWon': _parseWon(grade.feeGoldC.text),
        },
        'silver': <String, dynamic>{
          'laborWon': _parseWon(grade.laborSilverC.text),
          'marginWon': _parseWon(grade.marginSilverC.text),
          'feeWon': _parseWon(grade.feeSilverC.text),
        },
      };
    });
  }

  void _loadPricingRowsFromData(Map<String, dynamic> data) {
    final rows = _normalizedPricingRowsFromData(data);
    final selectedIndex = _selectedGradeIndexFromData(data);

    for (final grade in _gradeRows) {
      grade.clear();
    }

    for (int i = 0; i < _gradeRows.length; i++) {
      final grade = _gradeRows[i];
      final row = rows[i];
      final gold = (row['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final silver = (row['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};

      grade.laborGoldC.text = _formatWonText(_i(gold['laborWon'], 0));
      grade.marginGoldC.text = _formatWonText(_i(gold['marginWon'], 0));
      grade.feeGoldC.text = _formatWonText(_i(gold['feeWon'], 0));

      grade.laborSilverC.text = _formatWonText(_i(silver['laborWon'], 0));
      grade.marginSilverC.text = _formatWonText(_i(silver['marginWon'], 0));
      grade.feeSilverC.text = _formatWonText(_i(silver['feeWon'], 0));

      grade.marginGoldEdited = false;
      grade.marginSilverEdited = false;
      grade.feeGoldEdited = false;
      grade.feeSilverEdited = false;
    }

    _selectedGradeIndex = selectedIndex;
  }

  Map<String, dynamic> _selectedPricingRowFromData(Map<String, dynamic> data) {
    final rows = _normalizedPricingRowsFromData(data);
    final selectedIndex = _selectedGradeIndexFromData(data);
    return rows[selectedIndex];
  }

  List<String> _buildChangeSummary({
    required Map<String, dynamic> oldData,
    required String code,
    required String setCode,
    required String brand,
    required String collection,
    required String detail,
    required String categoryLabel,
    required double w24,
    required double w18,
    required double w14,
    required double w10,
    required double ws,
    required int expectedPrice24k,
    required int expectedPrice18k,
    required int expectedPrice14k,
    required int expectedPrice10k,
    required int finalSilverPrice,
    required List<Map<String, dynamic>> pricingByGrade,
    required int selectedPricingGradeIndex,
  }) {
    final changes = <String>[];

    void addStr(String label, String before, String after) {
      if (before != after) changes.add('$label: $before → $after');
    }

    void addNum(String label, num before, num after, {String suffix = ''}) {
      if (before != after) {
        changes.add('$label: ${_fmtNum(before)}$suffix → ${_fmtNum(after)}$suffix');
      }
    }

    final oldW =
        (oldData['weightByMaterial'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
    addStr('품번', (oldData['code'] ?? '').toString(), code);
    addStr('세트번호', (oldData['setCode'] ?? '').toString(), setCode);
    addStr('브랜드', (oldData['brand'] ?? '').toString(), brand);
    addStr('컬렉션', (oldData['collection'] ?? '').toString(), collection);
    addStr('분류', (oldData['categoryLabel'] ?? 'none').toString(), categoryLabel);
    addStr('상세설명', (oldData['detail'] ?? '').toString(), detail);
    addNum('24K 중량', _d(oldW['24k'], 0), w24, suffix: 'g');
    addNum('18K 중량', _d(oldW['18k'], 0), w18, suffix: 'g');
    addNum('14K 중량', _d(oldW['14k'], 0), w14, suffix: 'g');
    addNum('10K 중량', _d(oldW['10k'], 0), w10, suffix: 'g');
    addNum('Silver 중량', _d(oldW['silver'], 0), ws, suffix: 'g');

    final oldRows = _normalizedPricingRowsFromData(oldData);
    final oldSelectedIndex = _selectedGradeIndexFromData(oldData);
    if (oldSelectedIndex != selectedPricingGradeIndex) {
      changes.add('기본 등급: ${oldSelectedIndex + 1}등급 → ${selectedPricingGradeIndex + 1}등급');
    }

    for (int i = 0; i < 3; i++) {
      final oldRow = oldRows[i];
      final newRow = pricingByGrade[i];
      final oldGold = (oldRow['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final oldSilver = (oldRow['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final newGold = (newRow['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final newSilver = (newRow['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
      final prefix = '${i + 1}등급';
      addNum('$prefix 금 공임', _i(oldGold['laborWon'], 0), _i(newGold['laborWon'], 0), suffix: '원');
      addNum('$prefix 금 마진', _i(oldGold['marginWon'], 0), _i(newGold['marginWon'], 0), suffix: '원');
      addNum('$prefix 금 수수료', _i(oldGold['feeWon'], 0), _i(newGold['feeWon'], 0), suffix: '원');
      addNum('$prefix 은 공임', _i(oldSilver['laborWon'], 0), _i(newSilver['laborWon'], 0), suffix: '원');
      addNum('$prefix 은 마진', _i(oldSilver['marginWon'], 0), _i(newSilver['marginWon'], 0), suffix: '원');
      addNum('$prefix 은 수수료', _i(oldSilver['feeWon'], 0), _i(newSilver['feeWon'], 0), suffix: '원');
    }

    addNum('24K 가격', _i(oldData['expectedPrice24kWon'], 0), expectedPrice24k, suffix: '원');
    addNum('18K 가격', _i(oldData['expectedPrice18kWon'], 0), expectedPrice18k, suffix: '원');
    addNum('14K 가격', _i(oldData['expectedPrice14kWon'], 0), expectedPrice14k, suffix: '원');
    addNum('10K 가격', _i(oldData['expectedPrice10kWon'], 0), expectedPrice10k, suffix: '원');
    addNum('Silver 가격', _i(oldData['expectedPriceSilverWon'], 0), finalSilverPrice, suffix: '원');
    return changes;
  }

  String _formatWeightView(double g) {
    if (g <= 0) return '-';
    return '${g.toStringAsFixed(3)}g';
  }

  void _attachRound3(TextEditingController c, FocusNode f) {
    f.addListener(() {
      if (!f.hasFocus) _formatToFixed3(c);
    });
  }

  void _formatToFixed3(TextEditingController c) {
    final raw = c.text.trim();
    if (raw.isEmpty) return;
    final v = double.tryParse(raw.replaceAll(',', ''));
    if (v == null) return;
    final fixed = v.toStringAsFixed(3);
    if (c.text != fixed) {
      c.value = TextEditingValue(text: fixed, selection: TextSelection.collapsed(offset: fixed.length));
    }
  }

  // ✨ 은 마진 1:1 로직 적용
  void _syncDerivedValuesForGrade(
      _GradePricingDraft grade, {
        bool forceMarginGold = false,
        bool forceMarginSilver = false,
        bool forceFeeGold = false,
        bool forceFeeSilver = false,
      }) {
    final laborGold = _parseWon(grade.laborGoldC.text);
    final laborSilver = _parseWon(grade.laborSilverC.text);

    final marginGold = laborGold <= 0 ? 0 : laborGold * 2;
    final marginSilver = laborSilver <= 0 ? 0 : laborSilver;

    if (!grade.marginGoldEdited || forceMarginGold) {
      _setMoneyController(grade.marginGoldC, marginGold);
    }
    if (!grade.marginSilverEdited || forceMarginSilver) {
      _setMoneyController(grade.marginSilverC, marginSilver);
    }

    final currentMarginGold = _parseWon(grade.marginGoldC.text);
    final currentMarginSilver = _parseWon(grade.marginSilverC.text);

    if (!grade.feeGoldEdited || forceFeeGold) {
      _setMoneyController(grade.feeGoldC, currentMarginGold);
    }
    if (!grade.feeSilverEdited || forceFeeSilver) {
      _setMoneyController(grade.feeSilverC, currentMarginSilver);
    }
  }

  void _syncDerivedValues({bool forceMarginGold = false, bool forceMarginSilver = false, bool forceFeeGold = false, bool forceFeeSilver = false}) {
    _syncDerivedValuesForGrade(
      _selectedGrade,
      forceMarginGold: forceMarginGold,
      forceMarginSilver: forceMarginSilver,
      forceFeeGold: forceFeeGold,
      forceFeeSilver: forceFeeSilver,
    );
  }

  @override
  void initState() {
    super.initState();
    _attachRound3(_w24C, _w24F);
    _attachRound3(_w18C, _w18F);
    _attachRound3(_w14C, _w14F);
    _attachRound3(_w10C, _w10F);
    _attachRound3(_wSilverC, _wSilverF);
  }

  @override
  void dispose() {
    _codeC.dispose(); _setCodeC.dispose(); _brandC.dispose(); _collectionC.dispose(); _detailC.dispose();
    _w24C.dispose(); _w18C.dispose(); _w14C.dispose(); _w10C.dispose(); _wSilverC.dispose();
    _w24F.dispose(); _w18F.dispose(); _w14F.dispose(); _w10F.dispose(); _wSilverF.dispose();
    for (final grade in _gradeRows) {
      grade.dispose();
    }
    _expectedSilverC.dispose();
    super.dispose();
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _ratesStream() {
    return safeDocSnapshots(_rateRef);
  }

  Future<void> _pickImage() async {
    final picker = ImagePicker();
    final x = await picker.pickImage(source: ImageSource.gallery, imageQuality: 90, maxWidth: 1920);
    if (x == null) return;
    setState(() => _picked = x);
  }

  Future<String> _uploadPickedToProductPath() async {
    if (_picked == null) throw Exception('이미지가 없습니다.');
    final fileName = 'main_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final ref = _storage.ref().child('products/${widget.productId}/$fileName');
    final meta = SettableMetadata(contentType: 'image/jpeg', cacheControl: 'public,max-age=3600');

    if (kIsWeb) {
      final bytes = await _picked!.readAsBytes();
      await ref.putData(bytes, meta);
    } else {
      final f = File(_picked!.path);
      await ref.putFile(f, meta);
    }
    return await ref.getDownloadURL();
  }

  Future<void> _tryDeleteImageFromStorage(String imageUrl) async {
    final url = imageUrl.trim();
    if (url.isEmpty) return;
    try {
      if (url.startsWith('gs://') || url.startsWith('https://') || url.startsWith('http://')) {
        await FirebaseStorage.instance.refFromURL(url).delete();
      }
    } catch (_) {}
  }

  Future<bool> _showDeleteDialog() async {
    final cs = Theme.of(context).colorScheme;
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text('제품 삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: const Text('이 제품을 데이터베이스에서 완전히 삭제하시겠습니까?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.error, foregroundColor: cs.onError,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                elevation: 0,
              ),
              onPressed: () => Navigator.pop(context, true),
              child: const Text('삭제하기', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
    return result == true;
  }

  Future<void> _deleteProduct() async {
    if (_saving || _deleting) return;
    final ok = await _showDeleteDialog();
    if (!ok) return;

    setState(() => _deleting = true);
    try {
      final currentSnap = await _ref.get();
      final currentData = currentSnap.data() ?? {};
      final imageUrl = (currentData['imageUrl'] ?? _imageUrl).toString();

      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.delete(_ref);
      batch.delete(_publicRef);

      await batch.commit();
      await _tryDeleteImageFromStorage(imageUrl);

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('제품이 삭제되었습니다.')));
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('삭제 실패: $e')));
      setState(() => _deleting = false);
    }
  }

  Future<void> _save() async {
    if (_saving || _deleting) return;

    _formatToFixed3(_w24C);
    _formatToFixed3(_w18C);
    _formatToFixed3(_w14C);
    _formatToFixed3(_w10C);
    _formatToFixed3(_wSilverC);

    final code = _codeC.text.trim();
    final setCode = _setCodeC.text.trim();

    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('품번을 입력하세요.')));
      return;
    }
    if (setCode.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('세트번호를 입력하세요.')));
      return;
    }

    setState(() => _saving = true);
    try {
      final oldSnap = await _ref.get();
      final oldData = oldSnap.data() ?? <String, dynamic>{};
      final user = FirebaseAuth.instance.currentUser;
      final editor = (user?.email ?? user?.uid ?? 'unknown').toString();
      final editedAt = Timestamp.now();

      final rateSnap = await _rateRef.get();
      final rate = rateSnap.data() ?? {};
      final goldWon = _i(rate['goldWon'], 0);
      final silverWon = _i(rate['silverWon'], 0);
      final maxSilverWon = math.max(_i(rate['maxSilverWon'], silverWon), silverWon);

      String imageUrl = _imageUrl;
      if (_picked != null) imageUrl = await _uploadPickedToProductPath();

      final w24 = _parseGram(_w24C.text);
      final w18 = _parseGram(_w18C.text);
      final w14 = _parseGram(_w14C.text);
      final w10 = _parseGram(_w10C.text);
      final ws = _parseGram(_wSilverC.text);

      final pricingByGrade = _buildPricingByGradePayload();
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

      for (int gradeIndex = 0; gradeIndex < _gradeRows.length; gradeIndex++) {
        final grade = _gradeRows[gradeIndex];
        final gradeKey = 'grade${gradeIndex + 1}';
        final gradeLaborGold = _parseWon(grade.laborGoldC.text);
        final gradeMarginGold = _parseWon(grade.marginGoldC.text);
        final gradeFeeGold = _parseWon(grade.feeGoldC.text);
        final gradeLaborSilver = _parseWon(grade.laborSilverC.text);
        final gradeMarginSilver = _parseWon(grade.marginSilverC.text);
        final gradeFeeSilver = _parseWon(grade.feeSilverC.text);

        laborWonGoldByGrade[gradeKey] = gradeLaborGold;
        marginWonGoldByGrade[gradeKey] = gradeMarginGold;
        feeWonGoldByGrade[gradeKey] = gradeFeeGold;
        laborWonSilverByGrade[gradeKey] = gradeLaborSilver;
        marginWonSilverByGrade[gradeKey] = gradeMarginSilver;
        feeWonSilverByGrade[gradeKey] = gradeFeeSilver;

        expectedPrice24kWonByGrade[gradeKey] = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '24k',
          weightG: w24,
          laborWon: gradeLaborGold,
          marginWon: gradeMarginGold,
        );
        expectedPrice18kWonByGrade[gradeKey] = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '18k',
          weightG: w18,
          laborWon: gradeLaborGold,
          marginWon: gradeMarginGold,
        );
        expectedPrice14kWonByGrade[gradeKey] = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '14k',
          weightG: w14,
          laborWon: gradeLaborGold,
          marginWon: gradeMarginGold,
        );
        expectedPrice10kWonByGrade[gradeKey] = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '10k',
          weightG: w10,
          laborWon: gradeLaborGold,
          marginWon: gradeMarginGold,
        );
        expectedPriceSilverWonByGrade[gradeKey] = _showHighestSilver
            ? _calcFinalPriceWonSilver(
          silverRateWon: maxSilverWon,
          weightG: ws,
          laborWonSilver: gradeLaborSilver,
          marginWonSilver: gradeMarginSilver,
        )
            : _calcFinalPriceWonSilver(
          silverRateWon: silverWon,
          weightG: ws,
          laborWonSilver: gradeLaborSilver,
          marginWonSilver: gradeMarginSilver,
        );
      }

      final selectedGrade = _selectedGrade;
      final laborGold = _parseWon(selectedGrade.laborGoldC.text);
      final laborSilver = _parseWon(selectedGrade.laborSilverC.text);
      final marginGold = _parseWon(selectedGrade.marginGoldC.text);
      final marginSilver = _parseWon(selectedGrade.marginSilverC.text);
      final feeGold = _parseWon(selectedGrade.feeGoldC.text);
      final feeSilver = _parseWon(selectedGrade.feeSilverC.text);

      final expectedPrice24k = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '24k', weightG: w24, laborWon: laborGold, marginWon: marginGold);
      final expectedPrice18k = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '18k', weightG: w18, laborWon: laborGold, marginWon: marginGold);
      final expectedPrice14k = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '14k', weightG: w14, laborWon: laborGold, marginWon: marginGold);
      final expectedPrice10k = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '10k', weightG: w10, laborWon: laborGold, marginWon: marginGold);

      final autoSilverCurrent = _calcFinalPriceWonSilver(silverRateWon: silverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver);
      final manualSilverPriceWon = _expectedSilverC.text.trim().isNotEmpty ? _parseWon(_expectedSilverC.text) : 0;
      final currentSilverPrice = manualSilverPriceWon > 0 ? manualSilverPriceWon : autoSilverCurrent;

      final highestPriceWon = _calcFinalPriceWonSilver(silverRateWon: maxSilverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver);
      final finalSilverPrice = _showHighestSilver ? highestPriceWon : currentSilverPrice;

      final changeSummary = _buildChangeSummary(
        oldData: oldData,
        code: code,
        setCode: setCode,
        brand: _brandC.text.trim(),
        collection: _collectionC.text.trim(),
        detail: _detailC.text.trim(),
        categoryLabel: (_category ?? 'none'),
        w24: w24,
        w18: w18,
        w14: w14,
        w10: w10,
        ws: ws,
        expectedPrice24k: expectedPrice24k,
        expectedPrice18k: expectedPrice18k,
        expectedPrice14k: expectedPrice14k,
        expectedPrice10k: expectedPrice10k,
        finalSilverPrice: finalSilverPrice,
        pricingByGrade: pricingByGrade,
        selectedPricingGradeIndex: _selectedGradeIndex,
      );

      final payload = <String, dynamic>{
        'code': code,
        'setCode': setCode,
        'brand': _brandC.text.trim(),
        'collection': _collectionC.text.trim(),
        'category': _categoryValueForSave(_category),
        'categoryLabel': (_category ?? 'none'),
        'codeLower': code.toLowerCase(),
        'setCodeLower': setCode.toLowerCase(),
        'brandLower': _brandC.text.trim().toLowerCase(),
        'collectionLower': _collectionC.text.trim().toLowerCase(),
        'imageUrl': imageUrl,
        'detail': _detailC.text.trim(),
        'weightByMaterial': <String, dynamic>{'24k': w24, '18k': w18, '14k': w14, '10k': w10, 'silver': ws},
        'laborWonGold': laborGold,
        'laborWonSilver': laborSilver,
        'marginWonGold': marginGold,
        'marginWonSilver': marginSilver,
        'feeWonGold': feeGold,
        'feeWonSilver': feeSilver,
        'laborWonGoldByGrade': laborWonGoldByGrade,
        'marginWonGoldByGrade': marginWonGoldByGrade,
        'feeWonGoldByGrade': feeWonGoldByGrade,
        'laborWonSilverByGrade': laborWonSilverByGrade,
        'marginWonSilverByGrade': marginWonSilverByGrade,
        'feeWonSilverByGrade': feeWonSilverByGrade,
        'pricingByGrade': pricingByGrade,
        'selectedPricingGradeIndex': _selectedGradeIndex,
        'selectedPricingGradeLabel': _selectedGradeLabel,
        'expectedPrice24kWon': expectedPrice24k,
        'expectedPrice18kWon': expectedPrice18k,
        'expectedPrice14kWon': expectedPrice14k,
        'expectedPrice10kWon': expectedPrice10k,
        'expectedPriceSilverWon': finalSilverPrice,
        'expectedPrice24kWonByGrade': expectedPrice24kWonByGrade,
        'expectedPrice18kWonByGrade': expectedPrice18kWonByGrade,
        'expectedPrice14kWonByGrade': expectedPrice14kWonByGrade,
        'expectedPrice10kWonByGrade': expectedPrice10kWonByGrade,
        'expectedPriceSilverWonByGrade': expectedPriceSilverWonByGrade,
        'silverManualPriceWon': _showHighestSilver ? 0 : manualSilverPriceWon,
        'highestPriceWon': highestPriceWon,
        'highestPriceFixed': _showHighestSilver,
        'silverPriceMode': _showHighestSilver ? 'highest' : 'manual_or_current',
        'maxSilverWon': maxSilverWon,
        'laborWon': laborGold,
        'marginWon': marginGold,
        'feeWon': feeGold,
        'commissionPolicy': 'manual_percent_from_fee',
        'commissionPolicyNote': 'default fee follows margin, but fee is editable and actual staff commission is calculated at decision time by manually entered percent deduction',
        'lastEditedAt': editedAt,
        'lastEditedBy': editor,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (changeSummary.isNotEmpty) {
        payload['editHistory'] = FieldValue.arrayUnion([
          {
            'editedAt': editedAt,
            'editedBy': editor,
            'changes': changeSummary,
          }
        ]);
      }

      final db = FirebaseFirestore.instance;
      final batch = db.batch();
      batch.set(_ref, payload, SetOptions(merge: true));
      batch.set(_publicRef, payload, SetOptions(merge: true));
      await batch.commit();

      if (!mounted) return;
      setState(() {
        _picked = null;
        _imageUrl = imageUrl;
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('수정사항이 저장되었습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장 실패: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _responsivePage(BuildContext context, Widget child) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final maxW = w >= 1500 ? 1440.0 : w >= 1200 ? 1200.0 : w >= 900 ? 960.0 : double.infinity;
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: child,
          ),
        );
      },
    );
  }

  InputDecoration _officeDeco({required String label, String? hint, String? suffix}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      isDense: true,
      filled: true,
      fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.primary, width: 1.5)),
      floatingLabelStyle: TextStyle(color: cs.primary, fontWeight: FontWeight.bold),
      labelStyle: TextStyle(fontSize: 14, color: cs.onSurfaceVariant),
    );
  }

  Widget _panel({
    required String title,
    required Widget child,
    EdgeInsets padding = const EdgeInsets.all(20),
    Widget? headerTrailing,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cs.outlineVariant.withOpacity(0.8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.3),
              border: Border(
                bottom: BorderSide(color: cs.outlineVariant.withOpacity(0.8)),
              ),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 760;
                final titleWidget = Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: cs.onSurface,
                  ),
                );

                if (headerTrailing == null) return titleWidget;

                if (isCompact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      titleWidget,
                      const SizedBox(height: 12),
                      headerTrailing,
                    ],
                  );
                }

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    titleWidget,
                    const SizedBox(width: 20),
                    Expanded(child: headerTrailing),
                  ],
                );
              },
            ),
          ),
          Padding(padding: padding, child: child),
        ],
      ),
    );
  }

  Widget _priceRow(ColorScheme cs, String label, int value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: cs.onSurfaceVariant)),
          Text(
            _formatKRW(value),
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
        ],
      ),
    );
  }

  Widget _labeledField({
    required TextEditingController controller,
    FocusNode? focusNode,
    required String label,
    String? hint,
    String? suffix,
    bool enabled = true,
    TextInputType? keyboardType,
    List<TextInputFormatter>? inputFormatters,
    int minLines = 1,
    int maxLines = 1,
    ValueChanged<String>? onChanged,
  }) {
    return TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      minLines: minLines,
      maxLines: maxLines,
      keyboardType: keyboardType,
      inputFormatters: inputFormatters,
      decoration: _officeDeco(label: label, hint: hint, suffix: suffix),
      style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
      onChanged: onChanged,
    );
  }

  Widget _buildSlimMarketPriceSection({required int goldWon, required int silverWon, required int maxSilverWon}) {
    final cs = Theme.of(context).colorScheme;

    Widget metric(String label, int price) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surface.withOpacity(0.95),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: cs.outlineVariant.withOpacity(0.9)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _formatKRW(price),
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: cs.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    Widget highestText() {
      return Text(
        '최고기록: ${_formatKRW(maxSilverWon)}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withOpacity(0.5),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: cs.outlineVariant),
          ),
          child: isWide
              ? Row(
            children: [
              Icon(Icons.monitor_weight_outlined, size: 16, color: cs.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(
                '실시간 기준 시세',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(width: 16),
              Flexible(child: metric('금(Gold)', goldWon)),
              const SizedBox(width: 8),
              Flexible(child: metric('은(Silver)', silverWon)),
              const SizedBox(width: 12),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: highestText(),
                ),
              ),
            ],
          )
              : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.monitor_weight_outlined, size: 16, color: cs.onSurfaceVariant),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '실시간 기준 시세',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  metric('금(Gold)', goldWon),
                  metric('은(Silver)', silverWon),
                  highestText(),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildImageAndBasicInfoPanel(bool isWide) {
    final cs = Theme.of(context).colorScheme;

    Widget imageUploadBox = InkWell(
      onTap: (_saving || _deleting) ? null : _pickImage,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: isWide ? 200 : double.infinity,
        height: isWide ? 260 : 200,
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant, style: BorderStyle.solid),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: _SmartImage(_picked ?? _imageUrl, fit: BoxFit.cover),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: cs.surface.withOpacity(0.9),
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Icon(Icons.edit_outlined, size: 16, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );

    Widget formFields = Column(
      children: [
        Row(children: [
          Expanded(child: _labeledField(controller: _codeC, label: '품번', hint: '예: B0015R')),
          const SizedBox(width: 12),
          Expanded(child: _labeledField(controller: _setCodeC, label: '세트번호', hint: '예: B15')),
        ]),
        const SizedBox(height: 16),
        Row(children: [
          Expanded(child: _labeledField(controller: _brandC, label: '브랜드', hint: '예: Rene')),
          const SizedBox(width: 12),
          Expanded(child: _labeledField(controller: _collectionC, label: '컬렉션', hint: '예: Classic')),
        ]),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          value: _category,
          decoration: _officeDeco(label: '분류', hint: '카테고리 선택'),
          icon: const Icon(Icons.arrow_drop_down),
          style: TextStyle(fontSize: 14, color: cs.onSurface, fontWeight: FontWeight.w600),
          items: _categoryOptions.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: (_saving || _deleting) ? null : (v) => setState(() => _category = v),
        ),
        const SizedBox(height: 16),
        _labeledField(controller: _detailC, label: '상세 설명 (메모)', hint: '제품에 대한 추가 정보를 입력하세요.', minLines: 2, maxLines: 4),
      ],
    );

    return _panel(
      title: '기본 정보',
      child: isWide
          ? Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          imageUploadBox,
          const SizedBox(width: 24),
          Expanded(child: formFields),
        ],
      )
          : Column(
        children: [
          imageUploadBox,
          const SizedBox(height: 16),
          formFields,
        ],
      ),
    );
  }

  Widget _buildSpecPanel({required double ow24, required double ow18, required double ow14, required double ow10, required double ows}) {
    final cs = Theme.of(context).colorScheme;

    Widget weightRow(String label, double original, TextEditingController c, FocusNode f) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('기존값: ${_formatWeightView(original)}', style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 4),
            _labeledField(
              controller: c,
              focusNode: f,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalFree,
              label: label,
              suffix: 'g',
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      );
    }

    Widget weightFields = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('소재별 중량 (g)', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant)),
        const SizedBox(height: 12),
        weightRow('24K', ow24, _w24C, _w24F),
        weightRow('18K', ow18, _w18C, _w18F),
        weightRow('14K', ow14, _w14C, _w14F),
        weightRow('10K', ow10, _w10C, _w10F),
        weightRow('Silver', ows, _wSilverC, _wSilverF),
      ],
    );

    Widget moneyFields = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final denseTable = constraints.maxWidth < 620;

          Widget compactMoneyField(
              TextEditingController controller,
              ValueChanged<String> onChanged,
              ) {
            return TextField(
              controller: controller,
              enabled: !_saving && !_deleting,
              keyboardType: TextInputType.number,
              inputFormatters: _moneyFormatters,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: denseTable ? 12 : 13,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '0',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 0,
                  vertical: denseTable ? 6 : 8,
                ),
              ),
              onChanged: onChanged,
            );
          }

          Widget buildInputShell(Widget child) {
            return Container(
              height: denseTable ? 38 : 40,
              alignment: Alignment.centerLeft,
              padding: EdgeInsets.symmetric(horizontal: denseTable ? 6 : 8),
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: child,
            );
          }

          if (constraints.maxWidth >= 520) {
            final headerHeight = denseTable ? 38.0 : 42.0;
            final rowHeight = denseTable ? 48.0 : 56.0;
            final cellPadding = denseTable ? 8.0 : 10.0;
            final textFont = denseTable ? 11.0 : 12.0;
            final radioGap = denseTable ? 4.0 : 6.0;
            final iconSize = denseTable ? 14.0 : 16.0;

            TableRow headerRow() {
              Widget headerCell(String text) {
                return Container(
                  height: headerHeight,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.symmetric(horizontal: cellPadding),
                  color: cs.surfaceContainerHighest.withOpacity(0.35),
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: textFont,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                );
              }

              return TableRow(
                children: [
                  headerCell('등급'),
                  headerCell('금 공임'),
                  headerCell('금 마진'),
                  headerCell('금 수수료'),
                  headerCell('은 공임'),
                  headerCell('은 마진'),
                  headerCell('은 수수료'),
                ],
              );
            }

            TableRow dataRow(int gradeIndex) {
              final grade = _gradeRows[gradeIndex];
              final isSelected = _selectedGradeIndex == gradeIndex;

              Widget cell({required Widget child, bool selected = false}) {
                return Container(
                  height: rowHeight,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.symmetric(horizontal: cellPadding, vertical: 4),
                  color: selected ? cs.primaryContainer.withOpacity(0.4) : cs.surface,
                  child: child,
                );
              }

              return TableRow(
                children: [
                  cell(
                    selected: isSelected,
                    child: InkWell(
                      onTap: (_saving || _deleting)
                          ? null
                          : () => setState(() => _selectedGradeIndex = gradeIndex),
                      child: Row(
                        children: [
                          Icon(
                            isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                            size: iconSize,
                            color: isSelected ? cs.primary : cs.onSurfaceVariant,
                          ),
                          SizedBox(width: radioGap),
                          Flexible(
                            child: Text(
                              '${gradeIndex + 1}',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: denseTable ? 12 : 13,
                                color: isSelected ? cs.primary : cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.laborGoldC,
                          (_) => setState(() {
                        grade.marginGoldEdited = false;
                        grade.feeGoldEdited = false;
                        _syncDerivedValuesForGrade(
                          grade,
                          forceMarginGold: true,
                          forceFeeGold: true,
                        );
                      }),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.marginGoldC,
                          (_) {
                        grade.marginGoldEdited = true;
                        if (!grade.feeGoldEdited) {
                          _setMoneyController(grade.feeGoldC, _parseWon(grade.marginGoldC.text));
                        }
                        setState(() {});
                      },
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.feeGoldC,
                          (_) => setState(() => grade.feeGoldEdited = true),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.laborSilverC,
                          (_) => setState(() {
                        grade.marginSilverEdited = false;
                        grade.feeSilverEdited = false;
                        _syncDerivedValuesForGrade(
                          grade,
                          forceMarginSilver: true,
                          forceFeeSilver: true,
                        );
                      }),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.marginSilverC,
                          (_) {
                        grade.marginSilverEdited = true;
                        if (!grade.feeSilverEdited) {
                          _setMoneyController(grade.feeSilverC, _parseWon(grade.marginSilverC.text));
                        }
                        setState(() {});
                      },
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.feeSilverC,
                          (_) => setState(() => grade.feeSilverEdited = true),
                    ),
                  ),
                ],
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '등급별 공임 / 마진 / 수수료',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    InkWell(
                      onTap: (_saving || _deleting)
                          ? null
                          : () => setState(() {
                        for (final grade in _gradeRows) {
                          grade.marginGoldEdited = false;
                          grade.marginSilverEdited = false;
                          grade.feeGoldEdited = false;
                          grade.feeSilverEdited = false;
                          _syncDerivedValuesForGrade(
                            grade,
                            forceMarginGold: true,
                            forceMarginSilver: true,
                            forceFeeGold: true,
                            forceFeeSilver: true,
                          );
                        }
                      }),
                      child: Text(
                        '초기화',
                        style: TextStyle(
                          fontSize: 12,
                          decoration: TextDecoration.underline,
                          color: cs.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Table(
                  border: TableBorder.all(color: cs.outlineVariant),
                  defaultVerticalAlignment: TableCellVerticalAlignment.middle,
                  columnWidths: const {
                    0: FlexColumnWidth(0.72),
                    1: FlexColumnWidth(1.04),
                    2: FlexColumnWidth(1.04),
                    3: FlexColumnWidth(1.04),
                    4: FlexColumnWidth(1.04),
                    5: FlexColumnWidth(1.04),
                    6: FlexColumnWidth(1.04),
                  },
                  children: [
                    headerRow(),
                    for (int i = 0; i < _gradeRows.length; i++) dataRow(i),
                  ],
                ),
              ],
            );
          }

          Widget mobileMoneyCell({
            required String label,
            required TextEditingController controller,
            required ValueChanged<String> onChanged,
          }) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                buildInputShell(compactMoneyField(controller, onChanged)),
              ],
            );
          }

          Widget mobileSectionTitle(String title) {
            return Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '등급별 공임 / 마진 / 수수료',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  InkWell(
                    onTap: (_saving || _deleting)
                        ? null
                        : () => setState(() {
                      for (final grade in _gradeRows) {
                        grade.marginGoldEdited = false;
                        grade.marginSilverEdited = false;
                        grade.feeGoldEdited = false;
                        grade.feeSilverEdited = false;
                        _syncDerivedValuesForGrade(
                          grade,
                          forceMarginGold: true,
                          forceMarginSilver: true,
                          forceFeeGold: true,
                          forceFeeSilver: true,
                        );
                      }
                    }),
                    child: Text(
                      '초기화',
                      style: TextStyle(
                        fontSize: 12,
                        decoration: TextDecoration.underline,
                        color: cs.primary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (int gradeIndex = 0; gradeIndex < _gradeRows.length; gradeIndex++) ...[
                Builder(
                  builder: (context) {
                    final grade = _gradeRows[gradeIndex];
                    final isSelected = _selectedGradeIndex == gradeIndex;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? cs.primaryContainer.withOpacity(0.22)
                            : cs.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? cs.primary.withOpacity(0.4) : cs.outlineVariant,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            onTap: (_saving || _deleting)
                                ? null
                                : () => setState(() => _selectedGradeIndex = gradeIndex),
                            child: Row(
                              children: [
                                Icon(
                                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                  size: 18,
                                  color: isSelected ? cs.primary : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${gradeIndex + 1}등급',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: isSelected ? cs.primary : cs.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          mobileSectionTitle('금'),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '공임',
                                  controller: grade.laborGoldC,
                                  onChanged: (_) => setState(() {
                                    grade.marginGoldEdited = false;
                                    grade.feeGoldEdited = false;
                                    _syncDerivedValuesForGrade(
                                      grade,
                                      forceMarginGold: true,
                                      forceFeeGold: true,
                                    );
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '마진',
                                  controller: grade.marginGoldC,
                                  onChanged: (_) {
                                    grade.marginGoldEdited = true;
                                    if (!grade.feeGoldEdited) {
                                      _setMoneyController(grade.feeGoldC, _parseWon(grade.marginGoldC.text));
                                    }
                                    setState(() {});
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '수수료',
                                  controller: grade.feeGoldC,
                                  onChanged: (_) => setState(() => grade.feeGoldEdited = true),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          mobileSectionTitle('은'),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '공임',
                                  controller: grade.laborSilverC,
                                  onChanged: (_) => setState(() {
                                    grade.marginSilverEdited = false;
                                    grade.feeSilverEdited = false;
                                    _syncDerivedValuesForGrade(
                                      grade,
                                      forceMarginSilver: true,
                                      forceFeeSilver: true,
                                    );
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '마진',
                                  controller: grade.marginSilverC,
                                  onChanged: (_) {
                                    grade.marginSilverEdited = true;
                                    if (!grade.feeSilverEdited) {
                                      _setMoneyController(grade.feeSilverC, _parseWon(grade.marginSilverC.text));
                                    }
                                    setState(() {});
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '수수료',
                                  controller: grade.feeSilverC,
                                  onChanged: (_) => setState(() => grade.feeSilverEdited = true),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
                if (gradeIndex != _gradeRows.length - 1) const SizedBox(height: 12),
              ],
            ],
          );
        },
      ),
    );

    return _panel(
      title: '제작 스펙 수정',
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useTwoColumns = constraints.maxWidth >= 760;

          if (useTwoColumns) {
            final weightColumnWidth = math.min(
              360.0,
              math.max(260.0, constraints.maxWidth * 0.34),
            );

            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: weightColumnWidth,
                  child: weightFields,
                ),
                const SizedBox(width: 20),
                Container(
                  width: 1,
                  height: 320,
                  margin: const EdgeInsets.only(top: 4),
                  color: cs.outlineVariant,
                ),
                const SizedBox(width: 20),
                Expanded(child: moneyFields),
              ],
            );
          }

          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              weightFields,
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Divider(height: 1, color: cs.outlineVariant),
              ),
              moneyFields,
            ],
          );
        },
      ),
    );
  }

  Widget _buildEditCard({
    required bool isWide,
    required int original24,
    required int original18,
    required int original14,
    required int original10,
    required int originalFinalSilver,
    required double ow24,
    required double ow18,
    required double ow14,
    required double ow10,
    required double ows,
    required int p24,
    required int p18,
    required int p14,
    required int p10,
    required int silverCurrentPrice,
    required int silverHighestShown,
    required int silverShownPrice,
  }) {
    final cs = Theme.of(context).colorScheme;

    Widget imageUploadBox = InkWell(
      onTap: (_saving || _deleting) ? null : _pickImage,
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: isWide ? 200 : double.infinity,
        height: isWide ? 300 : 220,
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: _SmartImage(_picked ?? _imageUrl, fit: BoxFit.cover),
              ),
            ),
            Positioned(
              right: 8,
              top: 8,
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: cs.surface.withOpacity(0.9),
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Icon(Icons.edit_outlined, size: 16, color: cs.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );

    Widget materialWeightRow({
      required String label,
      required double original,
      required TextEditingController controller,
      required FocusNode focusNode,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '기존값: ${_formatWeightView(original)}',
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            _labeledField(
              controller: controller,
              focusNode: focusNode,
              enabled: !_saving && !_deleting,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: _decimalFree,
              label: label,
              suffix: 'g',
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      );
    }

    Widget headerFields = LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 820;

        final codeField = _labeledField(
          controller: _codeC,
          enabled: !_saving && !_deleting,
          label: '품번',
          hint: '예: B0015R',
        );
        final setCodeField = _labeledField(
          controller: _setCodeC,
          enabled: !_saving && !_deleting,
          label: '세트번호',
          hint: '예: B15',
        );
        final deleteButton = OutlinedButton.icon(
          onPressed: (_saving || _deleting) ? null : _deleteProduct,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            side: BorderSide(color: cs.error.withOpacity(0.4)),
            foregroundColor: cs.error,
          ),
          icon: _deleting
              ? SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2, color: cs.error),
          )
              : const Icon(Icons.delete_outline, size: 18),
          label: const Text('삭제', style: TextStyle(fontWeight: FontWeight.bold)),
        );

        if (compact) {
          return Column(
            children: [
              codeField,
              const SizedBox(height: 10),
              setCodeField,
              const SizedBox(height: 10),
              Align(alignment: Alignment.centerRight, child: deleteButton),
            ],
          );
        }

        return Row(
          children: [
            Expanded(flex: 11, child: codeField),
            const SizedBox(width: 10),
            Expanded(flex: 9, child: setCodeField),
            const SizedBox(width: 10),
            deleteButton,
          ],
        );
      },
    );

    Widget basicFields = Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 520;
            final brandField = _labeledField(
              controller: _brandC,
              enabled: !_saving && !_deleting,
              label: '브랜드',
              hint: '예: Rene',
            );
            final collectionField = _labeledField(
              controller: _collectionC,
              enabled: !_saving && !_deleting,
              label: '컬렉션',
              hint: '예: Classic',
            );

            if (compact) {
              return Column(
                children: [
                  brandField,
                  const SizedBox(height: 12),
                  collectionField,
                ],
              );
            }

            return Row(
              children: [
                Expanded(child: brandField),
                const SizedBox(width: 12),
                Expanded(child: collectionField),
              ],
            );
          },
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          value: _category,
          decoration: _officeDeco(label: '분류', hint: '카테고리 선택'),
          icon: const Icon(Icons.arrow_drop_down),
          style: TextStyle(fontSize: 14, color: cs.onSurface, fontWeight: FontWeight.w600),
          items: _categoryOptions
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (_saving || _deleting) ? null : (v) => setState(() => _category = v),
        ),
        const SizedBox(height: 16),
        _labeledField(
          controller: _detailC,
          enabled: !_saving && !_deleting,
          label: '상세 설명',
          hint: '제품에 대한 추가 정보를 입력하세요.',
          minLines: isWide ? 8 : 6,
          maxLines: isWide ? 10 : 8,
        ),
      ],
    );

    Widget weightFields = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '재질별 중량',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          materialWeightRow(label: '24 K', original: ow24, controller: _w24C, focusNode: _w24F),
          materialWeightRow(label: '18 K', original: ow18, controller: _w18C, focusNode: _w18F),
          materialWeightRow(label: '14 K', original: ow14, controller: _w14C, focusNode: _w14F),
          materialWeightRow(label: '10 K', original: ow10, controller: _w10C, focusNode: _w10F),
          materialWeightRow(label: '은', original: ows, controller: _wSilverC, focusNode: _wSilverF),
        ],
      ),
    );

    Widget moneyFields = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final denseTable = constraints.maxWidth < 620;

          Widget compactMoneyField(
              TextEditingController controller,
              ValueChanged<String> onChanged,
              ) {
            return TextField(
              controller: controller,
              enabled: !_saving && !_deleting,
              keyboardType: TextInputType.number,
              inputFormatters: _moneyFormatters,
              textAlign: TextAlign.left,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: denseTable ? 12 : 13,
              ),
              decoration: InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: '0',
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 0,
                  vertical: denseTable ? 6 : 8,
                ),
              ),
              onChanged: onChanged,
            );
          }

          Widget buildInputShell(Widget child) {
            return Container(
              height: denseTable ? 38 : 40,
              alignment: Alignment.centerLeft,
              padding: EdgeInsets.symmetric(horizontal: denseTable ? 6 : 8),
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: child,
            );
          }

          if (constraints.maxWidth >= 520) {
            final headerHeight = denseTable ? 38.0 : 42.0;
            final rowHeight = denseTable ? 48.0 : 56.0;
            final cellPadding = denseTable ? 8.0 : 10.0;
            final textFont = denseTable ? 11.0 : 12.0;
            final radioGap = denseTable ? 4.0 : 6.0;
            final iconSize = denseTable ? 14.0 : 16.0;

            TableRow headerRow() {
              Widget headerCell(String text) {
                return Container(
                  height: headerHeight,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.symmetric(horizontal: cellPadding),
                  color: cs.surfaceContainerHighest.withOpacity(0.35),
                  child: Text(
                    text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: textFont,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                );
              }

              return TableRow(
                children: [
                  headerCell('등급'),
                  headerCell('금 공임'),
                  headerCell('금 마진'),
                  headerCell('금 수수료'),
                  headerCell('은 공임'),
                  headerCell('은 마진'),
                  headerCell('은 수수료'),
                ],
              );
            }

            TableRow dataRow(int gradeIndex) {
              final grade = _gradeRows[gradeIndex];
              final isSelected = _selectedGradeIndex == gradeIndex;

              Widget cell({
                required Widget child,
                bool selected = false,
              }) {
                return Container(
                  height: rowHeight,
                  alignment: Alignment.centerLeft,
                  padding: EdgeInsets.symmetric(horizontal: cellPadding, vertical: 4),
                  color: selected
                      ? cs.primaryContainer.withOpacity(0.4)
                      : cs.surface,
                  child: child,
                );
              }

              return TableRow(
                children: [
                  cell(
                    selected: isSelected,
                    child: InkWell(
                      onTap: (_saving || _deleting) ? null : () => setState(() => _selectedGradeIndex = gradeIndex),
                      child: Row(
                        children: [
                          Icon(
                            isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                            size: iconSize,
                            color: isSelected ? cs.primary : cs.onSurfaceVariant,
                          ),
                          SizedBox(width: radioGap),
                          Flexible(
                            child: Text(
                              '${gradeIndex + 1}',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: denseTable ? 12 : 13,
                                color: isSelected ? cs.primary : cs.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.laborGoldC,
                          (_) => setState(() {
                        _syncDerivedValuesForGrade(
                          grade,
                          forceMarginGold: true,
                          forceFeeGold: true,
                        );
                      }),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.marginGoldC,
                          (_) {
                        grade.marginGoldEdited = true;
                        if (!grade.feeGoldEdited) {
                          _setMoneyController(grade.feeGoldC, _parseWon(grade.marginGoldC.text));
                        }
                        setState(() {});
                      },
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.feeGoldC,
                          (_) => setState(() => grade.feeGoldEdited = true),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.laborSilverC,
                          (_) => setState(() {
                        _syncDerivedValuesForGrade(
                          grade,
                          forceMarginSilver: true,
                          forceFeeSilver: true,
                        );
                      }),
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.marginSilverC,
                          (_) {
                        grade.marginSilverEdited = true;
                        if (!grade.feeSilverEdited) {
                          _setMoneyController(grade.feeSilverC, _parseWon(grade.marginSilverC.text));
                        }
                        setState(() {});
                      },
                    ),
                  ),
                  cell(
                    child: compactMoneyField(
                      grade.feeSilverC,
                          (_) => setState(() => grade.feeSilverEdited = true),
                    ),
                  ),
                ],
              );
            }

            return Table(
              border: TableBorder.all(color: cs.outlineVariant),
              defaultVerticalAlignment: TableCellVerticalAlignment.middle,
              columnWidths: const {
                0: FlexColumnWidth(0.72),
                1: FlexColumnWidth(1.04),
                2: FlexColumnWidth(1.04),
                3: FlexColumnWidth(1.04),
                4: FlexColumnWidth(1.04),
                5: FlexColumnWidth(1.04),
                6: FlexColumnWidth(1.04),
              },
              children: [
                headerRow(),
                for (int i = 0; i < _gradeRows.length; i++) dataRow(i),
              ],
            );
          }

          Widget mobileMoneyCell({
            required String label,
            required TextEditingController controller,
            required ValueChanged<String> onChanged,
          }) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 6),
                buildInputShell(
                  compactMoneyField(controller, onChanged),
                ),
              ],
            );
          }

          Widget mobileSectionTitle(String title) {
            return Text(
              title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
            );
          }

          return Column(
            children: [
              for (int gradeIndex = 0; gradeIndex < _gradeRows.length; gradeIndex++) ...[
                Builder(
                  builder: (context) {
                    final grade = _gradeRows[gradeIndex];
                    final isSelected = _selectedGradeIndex == gradeIndex;
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? cs.primaryContainer.withOpacity(0.22)
                            : cs.surface,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: isSelected ? cs.primary.withOpacity(0.4) : cs.outlineVariant,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            onTap: (_saving || _deleting) ? null : () => setState(() => _selectedGradeIndex = gradeIndex),
                            child: Row(
                              children: [
                                Icon(
                                  isSelected ? Icons.radio_button_checked : Icons.radio_button_off,
                                  size: 18,
                                  color: isSelected ? cs.primary : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${gradeIndex + 1}등급',
                                  style: TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: isSelected ? cs.primary : cs.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          mobileSectionTitle('금'),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '공임',
                                  controller: grade.laborGoldC,
                                  onChanged: (_) => setState(() {
                                    _syncDerivedValuesForGrade(
                                      grade,
                                      forceMarginGold: true,
                                      forceFeeGold: true,
                                    );
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '마진',
                                  controller: grade.marginGoldC,
                                  onChanged: (_) {
                                    grade.marginGoldEdited = true;
                                    if (!grade.feeGoldEdited) {
                                      _setMoneyController(grade.feeGoldC, _parseWon(grade.marginGoldC.text));
                                    }
                                    setState(() {});
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '수수료',
                                  controller: grade.feeGoldC,
                                  onChanged: (_) => setState(() => grade.feeGoldEdited = true),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          mobileSectionTitle('은'),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '공임',
                                  controller: grade.laborSilverC,
                                  onChanged: (_) => setState(() {
                                    _syncDerivedValuesForGrade(
                                      grade,
                                      forceMarginSilver: true,
                                      forceFeeSilver: true,
                                    );
                                  }),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '마진',
                                  controller: grade.marginSilverC,
                                  onChanged: (_) {
                                    grade.marginSilverEdited = true;
                                    if (!grade.feeSilverEdited) {
                                      _setMoneyController(grade.feeSilverC, _parseWon(grade.marginSilverC.text));
                                    }
                                    setState(() {});
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: mobileMoneyCell(
                                  label: '수수료',
                                  controller: grade.feeSilverC,
                                  onChanged: (_) => setState(() => grade.feeSilverEdited = true),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
                if (gradeIndex != _gradeRows.length - 1) const SizedBox(height: 12),
              ],
            ],
          );
        },
      ),
    );

    Widget summaryPanel = Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: cs.primaryContainer.withOpacity(0.18),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.primary.withOpacity(0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.calculate_outlined, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '산출 단가',
                  style: TextStyle(fontWeight: FontWeight.bold, color: cs.onSurface),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: cs.outlineVariant),
                ),
                child: Text(
                  _selectedGradeLabel,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: cs.primary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _priceRow(cs, '24 K', p24),
          _priceRow(cs, '18 K', p18),
          _priceRow(cs, '14 K', p14),
          _priceRow(cs, '10 K', p10),
          _priceRow(cs, '은', silverShownPrice),
          const SizedBox(height: 14),
          _labeledField(
            controller: _expectedSilverC,
            enabled: !_saving && !_deleting,
            keyboardType: TextInputType.number,
            inputFormatters: _moneyFormatters,
            label: '은 수동 단가',
            hint: '비워두면 자동 계산',
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: cs.outlineVariant),
              borderRadius: BorderRadius.circular(4),
              color: cs.surface,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                Checkbox(
                  value: _showHighestSilver,
                  onChanged: (_saving || _deleting)
                      ? null
                      : (v) => setState(() => _showHighestSilver = v ?? false),
                  visualDensity: VisualDensity.compact,
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '은 최고가 강제 적용',
                    style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Text(
            '현재값 ${_formatKRW(silverCurrentPrice)} · 최고가 ${_formatKRW(silverHighestShown)}',
            textAlign: TextAlign.right,
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    return _panel(
      title: '제품 수정',
      headerTrailing: headerFields,
      child: Column(
        children: [
          isWide
              ? Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              imageUploadBox,
              const SizedBox(width: 24),
              Expanded(child: basicFields),
            ],
          )
              : Column(
            children: [
              imageUploadBox,
              const SizedBox(height: 16),
              basicFields,
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(
            builder: (context, constraints) {
              const gap = 12.0;

              if (constraints.maxWidth >= 980) {
                final weightWidth = math.min(250.0, math.max(210.0, constraints.maxWidth * 0.19));
                final summaryWidth = math.min(280.0, math.max(220.0, constraints.maxWidth * 0.22));
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: weightWidth, child: weightFields),
                    const SizedBox(width: gap),
                    Expanded(child: moneyFields),
                    const SizedBox(width: gap),
                    SizedBox(width: summaryWidth, child: summaryPanel),
                  ],
                );
              }

              if (constraints.maxWidth >= 760) {
                return Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: weightFields),
                        const SizedBox(width: gap),
                        Expanded(flex: 4, child: summaryPanel),
                      ],
                    ),
                    const SizedBox(height: gap),
                    moneyFields,
                  ],
                );
              }

              return Column(
                children: [
                  weightFields,
                  const SizedBox(height: gap),
                  moneyFields,
                  const SizedBox(height: gap),
                  summaryPanel,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPriceSummaryPanel({
    required int original24,
    required int original18,
    required int original14,
    required int original10,
    required int originalFinalSilver,
    required int p24,
    required int p18,
    required int p14,
    required int p10,
    required int silverCurrentPrice,
    required int silverHighestShown,
    required int silverDesignatedPreview,
    required int silverShownPrice,
  }) {
    final cs = Theme.of(context).colorScheme;

    Widget priceRow(String label, int original, int edited) {
      final isChanged = original != edited;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(label, style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (isChanged)
                    Text(
                      _formatKRW(original),
                      textAlign: TextAlign.right,
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, decoration: TextDecoration.lineThrough),
                    ),
                  Text(
                    _formatKRW(edited),
                    textAlign: TextAlign.right,
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: isChanged ? cs.primary : cs.onSurface),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }

    final isSilverChanged = originalFinalSilver != silverShownPrice;

    return _panel(
      title: '수정 단가 결과',
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          priceRow('24K 골드', original24, p24),
          priceRow('18K 골드', original18, p18),
          priceRow('14K 골드', original14, p14),
          priceRow('10K 골드', original10, p10),
          Divider(height: 24, color: cs.outlineVariant),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text('실버 (Silver)', style: TextStyle(fontSize: 14, color: cs.onSurfaceVariant)),
              ),
              const SizedBox(width: 12),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (isSilverChanged)
                      Text(
                        _formatKRW(originalFinalSilver),
                        textAlign: TextAlign.right,
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, decoration: TextDecoration.lineThrough),
                      ),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 120),
                      child: TextField(
                        controller: _expectedSilverC,
                        enabled: !_saving && !_deleting,
                        keyboardType: TextInputType.number,
                        inputFormatters: _moneyFormatters,
                        textAlign: TextAlign.right,
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: formatWon(silverCurrentPrice.toDouble()),
                          suffixText: '원',
                          border: const UnderlineInputBorder(),
                          contentPadding: const EdgeInsets.only(bottom: 4),
                        ),
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                          color: isSilverChanged ? cs.primary : cs.onSurface,
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.35),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: cs.outlineVariant.withOpacity(0.8)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '지정 금액 적용 결과',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatKRW(silverDesignatedPreview),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '참고용 최고가',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _formatKRW(silverHighestShown),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: cs.onSurface,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildActionButtons() {
    final cs = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          flex: 2,
          child: SizedBox(
            height: 48,
            child: OutlinedButton(
              onPressed: (_saving || _deleting) ? null : _deleteProduct,
              style: OutlinedButton.styleFrom(
                foregroundColor: cs.error,
                side: BorderSide(color: cs.error.withOpacity(0.5)),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: _deleting
                  ? SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: cs.error))
                  : const Text('삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 5,
          child: SizedBox(
            height: 48,
            child: ElevatedButton(
              onPressed: (_saving || _deleting) ? null : _save,
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                elevation: 0,
              ),
              child: _saving
                  ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : const Text('수정 내용 저장', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: safeDocSnapshots(_ref),
      builder: (context, snap) {
        if (!snap.hasData) return const Scaffold(body: Center(child: CircularProgressIndicator()));
        if (!snap.data!.exists) return const Scaffold(body: Center(child: Text('문서가 없습니다.')));

        final data = snap.data!.data() ?? {};

        if (!_loadedOnce) {
          _loadedOnce = true;
          _codeC.text = (data['code'] ?? '').toString();
          _setCodeC.text = (data['setCode'] ?? '').toString();
          _brandC.text = (data['brand'] ?? '').toString();
          _collectionC.text = (data['collection'] ?? '').toString();
          _detailC.text = (data['detail'] ?? '').toString();
          _imageUrl = (data['imageUrl'] ?? '').toString();
          _category = (data['categoryLabel'] ?? '').toString();
          if (!_categoryOptions.contains(_category)) _category = 'none';
          _showHighestSilver = data['highestPriceFixed'] == true;

          final w = (data['weightByMaterial'] as Map?)?.cast<String, dynamic>() ?? {};
          final loadW24 = _d(w['24k'], 0);
          final loadW18 = _d(w['18k'], 0);
          final loadW14 = _d(w['14k'], 0);
          final loadW10 = _d(w['10k'], 0);
          final loadWS = _d(w['silver'], 0);

          _w24C.text = loadW24 > 0 ? loadW24.toStringAsFixed(3) : '';
          _w18C.text = loadW18 > 0 ? loadW18.toStringAsFixed(3) : '';
          _w14C.text = loadW14 > 0 ? loadW14.toStringAsFixed(3) : '';
          _w10C.text = loadW10 > 0 ? loadW10.toStringAsFixed(3) : '';
          _wSilverC.text = loadWS > 0 ? loadWS.toStringAsFixed(3) : '';

          _loadPricingRowsFromData(data);

          final savedSilverManual = _i(data['silverManualPriceWon'], 0);
          if (savedSilverManual > 0) {
            _expectedSilverC.text = _formatWonText(savedSilverManual);
          }
        }

        return Scaffold(
          backgroundColor: cs.surfaceContainerLowest,
          appBar: widget.showOwnAppBar
              ? AppBar(
            leading: Navigator.of(context).canPop() ? IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).pop()) : null,
            title: const Text('제품 수정', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            centerTitle: false,
            scrolledUnderElevation: 0,
            backgroundColor: cs.surface,
            bottom: PreferredSize(preferredSize: const Size.fromHeight(1), child: Container(color: cs.outlineVariant, height: 1)),
          )
              : null,
          body: SafeArea(
            top: !widget.showOwnAppBar,
            child: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: _ratesStream(),
              builder: (context, rateSnap) {
                final rate = rateSnap.data?.data() ?? {};
                final goldWon = _i(rate['goldWon'], 0);
                final silverWon = _i(rate['silverWon'], 0);
                final maxSilverWon = math.max(_i(rate['maxSilverWon'], silverWon), silverWon);

                final originalWeights = (data['weightByMaterial'] as Map?)?.cast<String, dynamic>() ?? {};
                final ow24 = _d(originalWeights['24k'], 0);
                final ow18 = _d(originalWeights['18k'], 0);
                final ow14 = _d(originalWeights['14k'], 0);
                final ow10 = _d(originalWeights['10k'], 0);
                final ows = _d(originalWeights['silver'], 0);

                final originalSelectedPricing = _selectedPricingRowFromData(data);
                final originalSelectedGold = (originalSelectedPricing['gold'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
                final originalSelectedSilver = (originalSelectedPricing['silver'] as Map?)?.cast<String, dynamic>() ?? <String, dynamic>{};
                final oLaborGold = _i(originalSelectedGold['laborWon'], _i(data['laborWonGold'], _i(data['laborWon'], 0)));
                final oMarginGold = _i(originalSelectedGold['marginWon'], _i(data['marginWonGold'], _i(data['marginWon'], 0)));
                final oLaborSilver = _i(originalSelectedSilver['laborWon'], _i(data['laborWonSilver'], 0));
                final oMarginSilver = _i(originalSelectedSilver['marginWon'], _i(data['marginWonSilver'], 0));

                final original24 = _savedOrCalculatedGoldPrice(data: data, expectedKey: 'expectedPrice24kWon', goldRateWon: goldWon, material: '24k', weightG: ow24, laborWon: oLaborGold, marginWon: oMarginGold);
                final original18 = _savedOrCalculatedGoldPrice(data: data, expectedKey: 'expectedPrice18kWon', goldRateWon: goldWon, material: '18k', weightG: ow18, laborWon: oLaborGold, marginWon: oMarginGold);
                final original14 = _savedOrCalculatedGoldPrice(data: data, expectedKey: 'expectedPrice14kWon', goldRateWon: goldWon, material: '14k', weightG: ow14, laborWon: oLaborGold, marginWon: oMarginGold);
                final original10 = _savedOrCalculatedGoldPrice(data: data, expectedKey: 'expectedPrice10kWon', goldRateWon: goldWon, material: '10k', weightG: ow10, laborWon: oLaborGold, marginWon: oMarginGold);
                final originalFinalSilver = _savedOrCalculatedSilverPrice(data: data, silverRateWon: silverWon, weightG: ows, laborWonSilver: oLaborSilver, marginWonSilver: oMarginSilver);

                final w24 = _parseGram(_w24C.text);
                final w18 = _parseGram(_w18C.text);
                final w14 = _parseGram(_w14C.text);
                final w10 = _parseGram(_w10C.text);
                final ws = _parseGram(_wSilverC.text);

                final laborGold = _parseWon(_laborGoldC.text);
                final laborSilver = _parseWon(_laborSilverC.text);
                final marginGold = _parseWon(_marginGoldC.text);
                final marginSilver = _parseWon(_marginSilverC.text);

                final p24 = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '24k', weightG: w24, laborWon: laborGold, marginWon: marginGold);
                final p18 = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '18k', weightG: w18, laborWon: laborGold, marginWon: marginGold);
                final p14 = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '14k', weightG: w14, laborWon: laborGold, marginWon: marginGold);
                final p10 = _calcFinalPriceWonGold(goldRateWon: goldWon, material: '10k', weightG: w10, laborWon: laborGold, marginWon: marginGold);

                final silverAutoCurrent = _calcFinalPriceWonSilver(silverRateWon: silverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver);
                final silverManual = _expectedSilverC.text.trim().isNotEmpty ? _parseWon(_expectedSilverC.text) : 0;
                final silverCurrentShown = silverManual > 0 ? silverManual : silverAutoCurrent;
                final silverHighestShown = _calcFinalPriceWonSilver(silverRateWon: maxSilverWon, weightG: ws, laborWonSilver: laborSilver, marginWonSilver: marginSilver);
                final editedSilverShown = _showHighestSilver ? silverHighestShown : silverCurrentShown;

                return _responsivePage(
                  context,
                  Column(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _buildSlimMarketPriceSection(
                                goldWon: goldWon,
                                silverWon: silverWon,
                                maxSilverWon: maxSilverWon,
                              ),
                              const SizedBox(height: 16),
                              _buildEditCard(
                                isWide: MediaQuery.sizeOf(context).width >= 980,
                                original24: original24,
                                original18: original18,
                                original14: original14,
                                original10: original10,
                                originalFinalSilver: originalFinalSilver,
                                ow24: ow24,
                                ow18: ow18,
                                ow14: ow14,
                                ow10: ow10,
                                ows: ows,
                                p24: p24,
                                p18: p18,
                                p14: p14,
                                p10: p10,
                                silverCurrentPrice: silverAutoCurrent,
                                silverHighestShown: silverHighestShown,
                                silverShownPrice: editedSilverShown,
                              ),
                              const SizedBox(height: 20),
                            ],
                          ),
                        ),
                      ),
                      Container(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          12,
                          16,
                          12 + MediaQuery.of(context).viewPadding.bottom,
                        ),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.surface,
                          border: Border(
                            top: BorderSide(
                              color: Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                        ),
                        child: _buildActionButtons(),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        );
      },
    );
  }
}


class _GradePricingDraft {
  _GradePricingDraft({required this.label});

  final String label;
  final TextEditingController laborGoldC = TextEditingController();
  final TextEditingController laborSilverC = TextEditingController();
  final TextEditingController marginGoldC = TextEditingController();
  final TextEditingController marginSilverC = TextEditingController();
  final TextEditingController feeGoldC = TextEditingController();
  final TextEditingController feeSilverC = TextEditingController();

  bool marginGoldEdited = false;
  bool marginSilverEdited = false;
  bool feeGoldEdited = false;
  bool feeSilverEdited = false;

  void clear() {
    laborGoldC.clear();
    laborSilverC.clear();
    marginGoldC.clear();
    marginSilverC.clear();
    feeGoldC.clear();
    feeSilverC.clear();
    marginGoldEdited = false;
    marginSilverEdited = false;
    feeGoldEdited = false;
    feeSilverEdited = false;
  }

  void dispose() {
    laborGoldC.dispose();
    laborSilverC.dispose();
    marginGoldC.dispose();
    marginSilverC.dispose();
    feeGoldC.dispose();
    feeSilverC.dispose();
  }
}

class _SmartImage extends StatelessWidget {
  final Object? source;
  final BoxFit fit;

  const _SmartImage(this.source, {this.fit = BoxFit.cover});

  Future<String?> _resolveUrl(String rawUrl) async {
    final u = rawUrl.trim();
    if (u.isEmpty) return null;
    if (u.startsWith('https://') || u.startsWith('http://')) return u;
    if (u.startsWith('gs://')) {
      try {
        final ref = FirebaseStorage.instance.refFromURL(u);
        return await ref.getDownloadURL();
      } catch (_) {
        return null;
      }
    }
    return u;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    Widget placeholder() => Container(
      color: cs.surfaceContainerHighest.withOpacity(0.5),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.image_not_supported_outlined, size: 28, color: cs.onSurfaceVariant.withOpacity(0.5)),
            const SizedBox(height: 4),
            Text('No Image', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: cs.onSurfaceVariant.withOpacity(0.6))),
          ],
        ),
      ),
    );

    if (source == null) return placeholder();

    if (source is XFile) {
      final x = source as XFile;
      if (kIsWeb) {
        return FutureBuilder<Uint8List>(
          future: x.readAsBytes(),
          builder: (context, s) {
            if (!s.hasData) {
              return Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)));
            }
            return Image.memory(s.data!, fit: fit);
          },
        );
      }
      return Image.file(File(x.path), fit: fit);
    }

    final rawUrl = source.toString();
    return FutureBuilder<String?>(
      future: _resolveUrl(rawUrl),
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)));
        }
        final url = snap.data;
        if (url == null || url.isEmpty) return placeholder();
        return Image.network(url, fit: fit, errorBuilder: (_, __, ___) => placeholder());
      },
    );
  }
}
