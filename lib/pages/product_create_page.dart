import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../core/firestore_compat.dart';
import '../utils/number_input_formatter.dart';
import '../utils/price_calc.dart' as price_calc;
import '../utils/price_parser.dart';

class ProductCreatePage extends StatefulWidget {
  const ProductCreatePage({
    super.key,
    this.showOwnAppBar = true,
  });

  final bool showOwnAppBar;

  @override
  State<ProductCreatePage> createState() => _ProductCreatePageState();
}

class _ProductCreatePageState extends State<ProductCreatePage> {
  bool _saving = false;

  final List<_DraftProduct> _items = [
    _DraftProduct(),
  ];

  FirebaseStorage get _storage => FirebaseStorage.instance;

  static final _moneyFormatters = <TextInputFormatter>[
    FilteringTextInputFormatter.digitsOnly,
    ThousandsSeparatorInputFormatter(),
  ];

  static final _decimalFree = <TextInputFormatter>[
    FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*$')),
  ];

  @override
  void initState() {
    super.initState();
    for (final item in _items) {
      _initDraft(item);
    }
  }

  @override
  void dispose() {
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  void _initDraft(_DraftProduct item) {
    _attachRound3(item.w24C, item.w24F);
    _attachRound3(item.w18C, item.w18F);
    _attachRound3(item.w14C, item.w14F);
    _attachRound3(item.w10C, item.w10F);
    _attachRound3(item.wSilverC, item.wSilverF);
    for (final grade in item.gradeRows) {
      _syncDerivedValuesForGrade(
        grade,
        forceMarginGold: true,
        forceMarginSilver: true,
        forceFeeGold: true,
        forceFeeSilver: true,
      );
    }
  }

  void _addDraft() {
    final item = _DraftProduct();
    _initDraft(item);
    setState(() => _items.add(item));
  }

  void _removeDraft(int index) {
    if (_items.length <= 1) {
      _items.first.clear();
      setState(() {});
      return;
    }
    final item = _items.removeAt(index);
    item.dispose();
    setState(() {});
  }


  int _roundTo1000(int v) => price_calc.roundTo1000(v);
  int _applyTaxAndRound(int preTaxWon) =>
      _roundTo1000((preTaxWon * 1.1).round());

  double _goldRatio(String material) {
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

  void _attachRound3(TextEditingController c, FocusNode f) {
    f.addListener(() {
      if (!f.hasFocus) _formatToFixed3(c);
    });
  }

  void _formatToFixed3(TextEditingController c) {
    final raw = c.text.trim();
    if (raw.isEmpty) return;
    final v = double.tryParse(raw);
    if (v == null) return;
    final fixed = v.toStringAsFixed(3);
    if (fixed != raw) {
      c.value = TextEditingValue(
        text: fixed,
        selection: TextSelection.collapsed(offset: fixed.length),
      );
    }
  }

  int _parseWon(String raw) => (parseKoreanPrice(raw) ?? 0).round();

  double _parseGram(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return 0.0;
    final v = double.tryParse(t);
    if (v == null) return 0.0;
    return double.parse(v.toStringAsFixed(3));
  }

  int _i(dynamic v, [int fb = 0]) => v is num ? v.toInt() : fb;

  String _formatKRW(int won) {
    final rounded = _roundTo1000(won);
    return '${rounded.toString().replaceAllMapped(RegExp(r'(\d{1,3})(?=(\d{3})+(?!\d))'), (Match m) => '${m[1]},')}원';
  }

  String _formatWonText(int value) => formatWon(value.toDouble());

  void _setMoneyController(TextEditingController c, int value) {
    final next = value <= 0 ? '' : _formatWonText(value);
    if (c.text != next) {
      c.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
  }

  int _calcFinalPriceWonGold({
    required int goldRateWon,
    required String material,
    required double weightG,
    required int laborWon,
    required int marginWon,
  }) {
    final ratio = _goldRatio(material);
    if (goldRateWon <= 0 || weightG <= 0 || ratio <= 0) return 0;
    final materialWon = (((goldRateWon * ratio) / 3.75) * weightG).round();
    final preTax = materialWon + laborWon + marginWon;
    return _applyTaxAndRound(preTax);
  }

  int _calcFinalPriceWonSilver({
    required int silverRateWon,
    required double weightG,
    required int laborWonSilver,
    required int marginWonSilver,
  }) {
    if (silverRateWon <= 0 || weightG <= 0) return 0;
    final materialWon = (((silverRateWon * 1.2) / 3.75) * weightG).round();
    final preTax = materialWon + laborWonSilver + marginWonSilver;
    return _applyTaxAndRound(preTax);
  }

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

  void _syncDerivedValues(
      _DraftProduct item, {
        bool forceMarginGold = false,
        bool forceMarginSilver = false,
        bool forceFeeGold = false,
        bool forceFeeSilver = false,
      }) {
    _syncDerivedValuesForGrade(
      item.selectedGrade,
      forceMarginGold: forceMarginGold,
      forceMarginSilver: forceMarginSilver,
      forceFeeGold: forceFeeGold,
      forceFeeSilver: forceFeeSilver,
    );
  }

  Stream<DocumentSnapshot<Map<String, dynamic>>> _ratesStream() {
    return safeDocSnapshots(
      FirebaseFirestore.instance.collection('rates').doc('current'),
    );
  }

  Future<void> _pickImage(_DraftProduct item) async {
    final picker = ImagePicker();
    final x = await picker.pickImage(
      source: ImageSource.gallery,
      imageQuality: 88,
      maxWidth: 1920,
    );
    if (x == null) return;
    setState(() => item.picked = x);
  }

  Future<String> _uploadPickedToProductPath(String productId, XFile picked) async {
    final fileName = 'main_${DateTime.now().millisecondsSinceEpoch}.jpg';
    final ref = _storage.ref().child('products/$productId/$fileName');
    final meta = SettableMetadata(
      contentType: 'image/jpeg',
      cacheControl: 'public,max-age=3600',
    );

    if (kIsWeb) {
      final bytes = await picked.readAsBytes();
      await ref.putData(bytes, meta);
    } else {
      final f = File(picked.path);
      await ref.putFile(f, meta);
    }
    return await ref.getDownloadURL();
  }

  Future<void> _deleteUploadedImageByUrl(String imageUrl) async {
    try {
      final ref = FirebaseStorage.instance.refFromURL(imageUrl);
      await ref.delete();
    } catch (_) {}
  }

  String _friendlyFirebaseError(FirebaseException e) {
    switch (e.code) {
      case 'permission-denied':
        return '저장 권한이 없습니다. Firestore/Storage 규칙을 확인해주세요.';
      case 'unavailable':
        return '네트워크 상태가 불안정합니다. 잠시 후 다시 시도해주세요.';
      case 'cancelled':
        return '업로드 또는 저장이 취소되었습니다.';
      case 'not-found':
        return '필요한 저장 경로를 찾지 못했습니다.';
      case 'already-exists':
        return '이미 존재하는 데이터입니다.';
      default:
        return e.message?.trim().isNotEmpty == true
            ? e.message!.trim()
            : '알 수 없는 저장 오류가 발생했습니다.';
    }
  }

  Future<void> _showError(String message) async {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _saveAll() async {
    if (_saving) return;

    final activeItems = _items.where((e) => e.hasAnyValue).toList();
    if (activeItems.isEmpty) {
      await _showError('최소 1개 이상의 제품 정보를 입력해주세요.');
      return;
    }

    for (final item in activeItems) {
      _formatToFixed3(item.w24C);
      _formatToFixed3(item.w18C);
      _formatToFixed3(item.w14C);
      _formatToFixed3(item.w10C);
      _formatToFixed3(item.wSilverC);
    }

    setState(() => _saving = true);

    final uploadedUrls = <String>[];

    try {
      final productsRef = FirebaseFirestore.instance.collection('products');
      final productsPublicRef = FirebaseFirestore.instance.collection('products_public');

      final ratesDoc = await FirebaseFirestore.instance
          .collection('rates')
          .doc('current')
          .get();

      if (!ratesDoc.exists) {
        throw Exception('시세 정보(rates/current)를 찾을 수 없습니다.');
      }

      final rates = ratesDoc.data() ?? <String, dynamic>{};
      final goldWon = _i(rates['goldWon'], 0);
      final silverWon = _i(rates['silverWon'], 0);
      final maxSilverWon = math.max(_i(rates['maxSilverWon'], silverWon), silverWon);

      final normalizedCodes = <String>{};
      for (final item in activeItems) {
        final code = item.codeC.text.trim();
        final setCode = item.setCodeC.text.trim();

        if (item.picked == null) {
          throw Exception('모든 등록 항목에 이미지를 넣어주세요.');
        }
        if (code.isEmpty) {
          throw Exception('모든 등록 항목에 품번을 입력해주세요.');
        }
        if (setCode.isEmpty) {
          throw Exception('모든 등록 항목에 세트번호를 입력해주세요.');
        }

        final normalized = code.toLowerCase();
        if (normalizedCodes.contains(normalized)) {
          throw Exception('현재 등록 목록 안에 중복된 품번이 있습니다: $code');
        }
        normalizedCodes.add(normalized);
      }

      for (final codeLower in normalizedCodes) {
        final duplicate = await productsRef
            .where('codeLower', isEqualTo: codeLower)
            .limit(1)
            .get();
        if (duplicate.docs.isNotEmpty) {
          final dupCode = (duplicate.docs.first.data()['code'] ?? '').toString();
          throw Exception('이미 같은 품번이 등록되어 있습니다: $dupCode');
        }
      }

      final batch = FirebaseFirestore.instance.batch();

      for (final item in activeItems) {
        final code = item.codeC.text.trim();
        final setCode = item.setCodeC.text.trim();

        final w24 = _parseGram(item.w24C.text);
        final w18 = _parseGram(item.w18C.text);
        final w14 = _parseGram(item.w14C.text);
        final w10 = _parseGram(item.w10C.text);
        final ws = _parseGram(item.wSilverC.text);

        final selectedGrade = item.selectedGrade;
        final laborGold = _parseWon(selectedGrade.laborGoldC.text);
        final laborSilver = _parseWon(selectedGrade.laborSilverC.text);
        final marginGold = _parseWon(selectedGrade.marginGoldC.text);
        final marginSilver = _parseWon(selectedGrade.marginSilverC.text);
        final feeGold = _parseWon(selectedGrade.feeGoldC.text);
        final feeSilver = _parseWon(selectedGrade.feeSilverC.text);

        final pricingByGrade = <Map<String, dynamic>>[];
        for (int gradeIndex = 0; gradeIndex < item.gradeRows.length; gradeIndex++) {
          final grade = item.gradeRows[gradeIndex];
          pricingByGrade.add({
            'label': grade.label,
            'rank': gradeIndex,
            'isDefault': gradeIndex == item.selectedGradeIndex,
            'gold': {
              'laborWon': _parseWon(grade.laborGoldC.text),
              'marginWon': _parseWon(grade.marginGoldC.text),
              'feeWon': _parseWon(grade.feeGoldC.text),
            },
            'silver': {
              'laborWon': _parseWon(grade.laborSilverC.text),
              'marginWon': _parseWon(grade.marginSilverC.text),
              'feeWon': _parseWon(grade.feeSilverC.text),
            },
          });
        }

        final selectedGradeLabel = pricingByGrade.isEmpty
            ? '기본'
            : (pricingByGrade[item.selectedGradeIndex]['label'] ?? '기본').toString();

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

        for (int gradeIndex = 0; gradeIndex < item.gradeRows.length; gradeIndex++) {
          final grade = item.gradeRows[gradeIndex];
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
          expectedPriceSilverWonByGrade[gradeKey] = item.showHighestSilver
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

        final expectedPrice24k = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '24k',
          weightG: w24,
          laborWon: laborGold,
          marginWon: marginGold,
        );
        final expectedPrice18k = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '18k',
          weightG: w18,
          laborWon: laborGold,
          marginWon: marginGold,
        );
        final expectedPrice14k = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '14k',
          weightG: w14,
          laborWon: laborGold,
          marginWon: marginGold,
        );
        final expectedPrice10k = _calcFinalPriceWonGold(
          goldRateWon: goldWon,
          material: '10k',
          weightG: w10,
          laborWon: laborGold,
          marginWon: marginGold,
        );
        final autoSilverPrice = _calcFinalPriceWonSilver(
          silverRateWon: silverWon,
          weightG: ws,
          laborWonSilver: laborSilver,
          marginWonSilver: marginSilver,
        );

        final manualSilverPriceWon = item.expectedSilverC.text.trim().isNotEmpty
            ? _parseWon(item.expectedSilverC.text)
            : 0;
        final currentSilverPrice =
        manualSilverPriceWon > 0 ? manualSilverPriceWon : autoSilverPrice;
        final highestPriceWon = _calcFinalPriceWonSilver(
          silverRateWon: maxSilverWon,
          weightG: ws,
          laborWonSilver: laborSilver,
          marginWonSilver: marginSilver,
        );
        final finalSilverPrice =
        item.showHighestSilver ? highestPriceWon : currentSilverPrice;

        final doc = productsRef.doc();
        final uploadedImageUrl = await _uploadPickedToProductPath(doc.id, item.picked!);
        uploadedUrls.add(uploadedImageUrl);

        final payload = <String, dynamic>{
          'code': code,
          'setCode': setCode,
          'brand': item.brandC.text.trim(),
          'collection': item.collectionC.text.trim(),
          'category': item.categoryValueForSave(item.category),
          'categoryLabel': (item.category ?? 'none'),
          'codeLower': code.toLowerCase(),
          'setCodeLower': setCode.toLowerCase(),
          'brandLower': item.brandC.text.trim().toLowerCase(),
          'collectionLower': item.collectionC.text.trim().toLowerCase(),
          'imageUrl': uploadedImageUrl,
          'detail': item.detailC.text.trim(),
          'weightByMaterial': <String, dynamic>{
            '24k': w24,
            '18k': w18,
            '14k': w14,
            '10k': w10,
            'silver': ws,
          },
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
          'selectedPricingGradeIndex': item.selectedGradeIndex,
          'selectedPricingGradeLabel': selectedGradeLabel,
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
          'silverManualPriceWon': item.showHighestSilver ? 0 : manualSilverPriceWon,
          'highestPriceWon': highestPriceWon,
          'highestPriceFixed': item.showHighestSilver,
          'silverPriceMode': item.showHighestSilver ? 'highest' : 'manual_or_current',
          'maxSilverWon': maxSilverWon,
          'laborWon': laborGold,
          'marginWon': marginGold,
          'feeWon': feeGold,
          'createdAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        };

        batch.set(doc, payload);
        batch.set(productsPublicRef.doc(doc.id), payload, SetOptions(merge: true));
      }

      await batch.commit();

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${activeItems.length}개 제품이 정상 등록되었습니다.')),
        );
      Navigator.pop(context, true);
    } on FirebaseException catch (e) {
      for (final url in uploadedUrls) {
        await _deleteUploadedImageByUrl(url);
      }
      await _showError('데이터 저장 오류: ${_friendlyFirebaseError(e)}');
    } on Exception catch (e) {
      for (final url in uploadedUrls) {
        await _deleteUploadedImageByUrl(url);
      }
      await _showError(e.toString().replaceFirst('Exception: ', ''));
    } catch (e) {
      for (final url in uploadedUrls) {
        await _deleteUploadedImageByUrl(url);
      }
      await _showError('데이터 저장 중 오류가 발생했습니다: $e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _responsivePage(BuildContext context, Widget child) {
    return LayoutBuilder(
      builder: (context, c) {
        final w = c.maxWidth;
        final maxW = w >= 1680
            ? 1500.0
            : w >= 1440
            ? 1380.0
            : w >= 1180
            ? 1280.0
            : double.infinity;
        return Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxW),
            child: child,
          ),
        );
      },
    );
  }

  InputDecoration _officeDeco({
    required String label,
    String? hint,
    String? suffix,
  }) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      suffixText: suffix,
      isDense: true,
      filled: true,
      fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: cs.outlineVariant),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: cs.outlineVariant),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: cs.primary, width: 1.5),
      ),
      floatingLabelStyle: TextStyle(
        color: cs.primary,
        fontWeight: FontWeight.bold,
      ),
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
                bottom: BorderSide(
                  color: cs.outlineVariant.withOpacity(0.8),
                ),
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

  Widget _buildSlimMarketPriceSection({
    required int goldWon,
    required int silverWon,
    required int maxSilverWon,
  }) {
    final cs = Theme.of(context).colorScheme;

    Widget chip(String label, int price) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurfaceVariant,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              _formatKRW(price),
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

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final compact = constraints.maxWidth < 880;
          final chips = Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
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
                ],
              ),
              chip('금(Gold)', goldWon),
              chip('은(Silver)', silverWon),
              chip('은 최고가', maxSilverWon),
            ],
          );

          final addButton = FilledButton.icon(
            onPressed: _saving ? null : _addDraft,
            style: FilledButton.styleFrom(
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('제품 추가', style: TextStyle(fontWeight: FontWeight.bold)),
          );

          if (compact) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                chips,
                const SizedBox(height: 10),
                Align(alignment: Alignment.centerRight, child: addButton),
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: chips),
              const SizedBox(width: 12),
              addButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildDraftCard(
      _DraftProduct item,
      int index, {
        required bool isWide,
        required int goldWon,
        required int silverWon,
        required int maxSilverWon,
      }) {
    final cs = Theme.of(context).colorScheme;

    final laborGold = _parseWon(item.laborGoldC.text);
    final laborSilver = _parseWon(item.laborSilverC.text);
    final marginGold = _parseWon(item.marginGoldC.text);
    final marginSilver = _parseWon(item.marginSilverC.text);

    final p24 = _calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '24k',
      weightG: _parseGram(item.w24C.text),
      laborWon: laborGold,
      marginWon: marginGold,
    );
    final p18 = _calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '18k',
      weightG: _parseGram(item.w18C.text),
      laborWon: laborGold,
      marginWon: marginGold,
    );
    final p14 = _calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '14k',
      weightG: _parseGram(item.w14C.text),
      laborWon: laborGold,
      marginWon: marginGold,
    );
    final p10 = _calcFinalPriceWonGold(
      goldRateWon: goldWon,
      material: '10k',
      weightG: _parseGram(item.w10C.text),
      laborWon: laborGold,
      marginWon: marginGold,
    );
    final silverAuto = _calcFinalPriceWonSilver(
      silverRateWon: silverWon,
      weightG: _parseGram(item.wSilverC.text),
      laborWonSilver: laborSilver,
      marginWonSilver: marginSilver,
    );
    final silverHighest = _calcFinalPriceWonSilver(
      silverRateWon: maxSilverWon,
      weightG: _parseGram(item.wSilverC.text),
      laborWonSilver: laborSilver,
      marginWonSilver: marginSilver,
    );
    final silverManual = item.expectedSilverC.text.trim().isNotEmpty
        ? _parseWon(item.expectedSilverC.text)
        : 0;
    final silverShown = item.showHighestSilver
        ? silverHighest
        : (silverManual > 0 ? silverManual : silverAuto);

    Widget imageUploadBox = InkWell(
      onTap: _saving ? null : () => _pickImage(item),
      borderRadius: BorderRadius.circular(4),
      child: Container(
        width: isWide ? 200 : double.infinity,
        height: isWide ? 300 : 220,
        decoration: BoxDecoration(
          color: cs.surfaceContainerLowest,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: item.picked == null
            ? Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add_photo_alternate_outlined, size: 32, color: cs.onSurfaceVariant),
            const SizedBox(height: 8),
            Text(
              '이미지 등록',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        )
            : kIsWeb
            ? FutureBuilder<Uint8List>(
          future: item.picked!.readAsBytes(),
          builder: (context, s) {
            return s.hasData
                ? ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: Image.memory(s.data!, fit: BoxFit.cover),
            )
                : const Center(child: CircularProgressIndicator(strokeWidth: 2));
          },
        )
            : ClipRRect(
          borderRadius: BorderRadius.circular(3),
          child: Image.file(File(item.picked!.path), fit: BoxFit.cover),
        ),
      ),
    );

    Widget materialWeightRow({
      required String label,
      required TextEditingController controller,
      required FocusNode focusNode,
    }) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          children: [
            SizedBox(
              width: 52,
              child: Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: cs.onSurface,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _labeledField(
                controller: controller,
                focusNode: focusNode,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: _decimalFree,
                label: '중량',
                suffix: 'g',
                onChanged: (_) => setState(() {}),
              ),
            ),
          ],
        ),
      );
    }

    Widget headerFields = LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth < 820;

        final codeField = _labeledField(
          controller: item.codeC,
          enabled: !_saving,
          label: '품번',
          hint: '예: B0015R',
          onChanged: (_) => setState(() {}),
        );
        final setCodeField = _labeledField(
          controller: item.setCodeC,
          enabled: !_saving,
          label: '세트번호',
          hint: '예: B15',
        );
        final deleteButton = OutlinedButton.icon(
          onPressed: _saving ? null : () => _removeDraft(index),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            side: BorderSide(color: cs.outlineVariant),
          ),
          icon: const Icon(Icons.delete_outline, size: 18),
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
              controller: item.brandC,
              enabled: !_saving,
              label: '브랜드',
              hint: '예: Rene',
            );
            final collectionField = _labeledField(
              controller: item.collectionC,
              enabled: !_saving,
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
          value: item.category,
          decoration: _officeDeco(label: '분류', hint: '카테고리 선택'),
          icon: const Icon(Icons.arrow_drop_down),
          style: TextStyle(fontSize: 14, color: cs.onSurface, fontWeight: FontWeight.w600),
          items: item.categoryOptions
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: _saving ? null : (v) => setState(() => item.category = v),
        ),
        const SizedBox(height: 16),
        _labeledField(
          controller: item.detailC,
          enabled: !_saving,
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
          materialWeightRow(label: '24 K', controller: item.w24C, focusNode: item.w24F),
          materialWeightRow(label: '18 K', controller: item.w18C, focusNode: item.w18F),
          materialWeightRow(label: '14 K', controller: item.w14C, focusNode: item.w14F),
          materialWeightRow(label: '10 K', controller: item.w10C, focusNode: item.w10F),
          materialWeightRow(label: '은', controller: item.wSilverC, focusNode: item.wSilverF),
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
              enabled: !_saving,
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
              final grade = item.gradeRows[gradeIndex];
              final isSelected = item.selectedGradeIndex == gradeIndex;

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
                      onTap: _saving ? null : () => setState(() => item.selectedGradeIndex = gradeIndex),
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
                        _syncDerivedValuesForGrade(grade, forceMarginGold: true, forceFeeGold: true);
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
                        _syncDerivedValuesForGrade(grade, forceMarginSilver: true, forceFeeSilver: true);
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
                for (int i = 0; i < item.gradeRows.length; i++) dataRow(i),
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
              for (int gradeIndex = 0; gradeIndex < item.gradeRows.length; gradeIndex++) ...[
                Builder(
                  builder: (context) {
                    final grade = item.gradeRows[gradeIndex];
                    final isSelected = item.selectedGradeIndex == gradeIndex;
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
                            onTap: _saving ? null : () => setState(() => item.selectedGradeIndex = gradeIndex),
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
                if (gradeIndex != item.gradeRows.length - 1) const SizedBox(height: 12),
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
                  item.selectedGradeLabel,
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
          _priceRow(cs, '은', silverShown),
          const SizedBox(height: 14),
          _labeledField(
            controller: item.expectedSilverC,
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
                  value: item.showHighestSilver,
                  onChanged: _saving
                      ? null
                      : (v) => setState(() => item.showHighestSilver = v ?? false),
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
        ],
      ),
    );

    return _panel(
      title: '제품 ${index + 1}',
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

  Widget _buildPageBody() {
    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: _ratesStream(),
      builder: (context, snap) {
        final data = snap.data?.data() ?? <String, dynamic>{};
        final goldWon = _i(data['goldWon'], 0);
        final silverWon = _i(data['silverWon'], 0);
        final maxSilverWon = math.max(_i(data['maxSilverWon'], silverWon), silverWon);

        return LayoutBuilder(
          builder: (context, c) {
            final isWide = c.maxWidth >= 980;
            final activeCount = _items.where((e) => e.hasAnyValue).length;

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
                          ...List.generate(_items.length, (index) {
                            return Padding(
                              padding: EdgeInsets.only(bottom: index == _items.length - 1 ? 0 : 16),
                              child: _buildDraftCard(
                                _items[index],
                                index,
                                isWide: isWide,
                                goldWon: goldWon,
                                silverWon: silverWon,
                                maxSilverWon: maxSilverWon,
                              ),
                            );
                          }),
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
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final compact = constraints.maxWidth < 760;

                        final summaryText = Text(
                          '작성 중 ${_items.length}개 · 입력된 제품 ${activeCount}개',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        );

                        final addButton = OutlinedButton.icon(
                          onPressed: _saving ? null : _addDraft,
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                          ),
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('제품 추가', style: TextStyle(fontWeight: FontWeight.bold)),
                        );

                        final saveButton = SizedBox(
                          height: 48,
                          child: ElevatedButton(
                            onPressed: _saving ? null : _saveAll,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: Theme.of(context).colorScheme.primary,
                              foregroundColor: Theme.of(context).colorScheme.onPrimary,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                              elevation: 0,
                            ),
                            child: _saving
                                ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                            )
                                : Text(
                              '${activeCount == 0 ? _items.length : activeCount}개 저장',
                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                            ),
                          ),
                        );

                        if (compact) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              summaryText,
                              const SizedBox(height: 12),
                              Row(
                                children: [
                                  Expanded(child: addButton),
                                  const SizedBox(width: 12),
                                  Expanded(child: saveButton),
                                ],
                              ),
                            ],
                          );
                        }

                        return Row(
                          children: [
                            Expanded(child: summaryText),
                            addButton,
                            const SizedBox(width: 12),
                            saveButton,
                          ],
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: widget.showOwnAppBar
          ? AppBar(
        leading: Navigator.of(context).canPop()
            ? IconButton(
          icon: const Icon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        )
            : null,
        title: const Text(
          '신규 제품 멀티 등록',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        centerTitle: false,
        scrolledUnderElevation: 0,
        backgroundColor: cs.surface,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
        ),
      )
          : null,
      body: SafeArea(
        top: !widget.showOwnAppBar,
        child: _buildPageBody(),
      ),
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

  bool get hasAnyValue {
    return laborGoldC.text.trim().isNotEmpty ||
        laborSilverC.text.trim().isNotEmpty ||
        marginGoldC.text.trim().isNotEmpty ||
        marginSilverC.text.trim().isNotEmpty ||
        feeGoldC.text.trim().isNotEmpty ||
        feeSilverC.text.trim().isNotEmpty;
  }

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

class _DraftProduct {
  XFile? picked;

  final codeC = TextEditingController();
  final setCodeC = TextEditingController();
  final brandC = TextEditingController();
  final collectionC = TextEditingController();
  final detailC = TextEditingController();

  final w24C = TextEditingController();
  final w18C = TextEditingController();
  final w14C = TextEditingController();
  final w10C = TextEditingController();
  final wSilverC = TextEditingController();

  final w24F = FocusNode();
  final w18F = FocusNode();
  final w14F = FocusNode();
  final w10F = FocusNode();
  final wSilverF = FocusNode();

  final expectedSilverC = TextEditingController();

  bool showHighestSilver = false;
  String? category;

  final List<_GradePricingDraft> gradeRows = List.generate(3, (i) => _GradePricingDraft(label: '${i + 1}등급'));
  int selectedGradeIndex = 0;

  _GradePricingDraft get selectedGrade {
    if (gradeRows.isEmpty) {
      throw StateError('gradeRows must contain 3 fixed grades.');
    }
    if (selectedGradeIndex < 0) selectedGradeIndex = 0;
    if (selectedGradeIndex >= gradeRows.length) {
      selectedGradeIndex = gradeRows.length - 1;
    }
    return gradeRows[selectedGradeIndex];
  }

  TextEditingController get laborGoldC => selectedGrade.laborGoldC;
  TextEditingController get laborSilverC => selectedGrade.laborSilverC;
  TextEditingController get marginGoldC => selectedGrade.marginGoldC;
  TextEditingController get marginSilverC => selectedGrade.marginSilverC;
  TextEditingController get feeGoldC => selectedGrade.feeGoldC;
  TextEditingController get feeSilverC => selectedGrade.feeSilverC;

  bool get marginGoldEdited => selectedGrade.marginGoldEdited;
  set marginGoldEdited(bool value) => selectedGrade.marginGoldEdited = value;
  bool get marginSilverEdited => selectedGrade.marginSilverEdited;
  set marginSilverEdited(bool value) => selectedGrade.marginSilverEdited = value;
  bool get feeGoldEdited => selectedGrade.feeGoldEdited;
  set feeGoldEdited(bool value) => selectedGrade.feeGoldEdited = value;
  bool get feeSilverEdited => selectedGrade.feeSilverEdited;
  set feeSilverEdited(bool value) => selectedGrade.feeSilverEdited = value;

  String get selectedGradeLabel {
    return selectedGrade.label;
  }

  List<String> get categoryOptions => const [
    '목걸이',
    '반지',
    '팔찌',
    '귀걸이',
    'none',
  ];

  String categoryValueForSave(String? value) {
    switch ((value ?? '').trim()) {
      case '목걸이':
        return 'necklace';
      case '반지':
        return 'ring';
      case '팔찌':
        return 'bracelet';
      case '귀걸이':
        return 'earring';
      case 'none':
      default:
        return 'none';
    }
  }

  bool get hasAnyValue {
    return picked != null ||
        codeC.text.trim().isNotEmpty ||
        setCodeC.text.trim().isNotEmpty ||
        brandC.text.trim().isNotEmpty ||
        collectionC.text.trim().isNotEmpty ||
        detailC.text.trim().isNotEmpty ||
        w24C.text.trim().isNotEmpty ||
        w18C.text.trim().isNotEmpty ||
        w14C.text.trim().isNotEmpty ||
        w10C.text.trim().isNotEmpty ||
        wSilverC.text.trim().isNotEmpty ||
        expectedSilverC.text.trim().isNotEmpty ||
        category != null ||
        gradeRows.any((g) => g.hasAnyValue);
  }

  void clear() {
    picked = null;
    codeC.clear();
    setCodeC.clear();
    brandC.clear();
    collectionC.clear();
    detailC.clear();
    w24C.clear();
    w18C.clear();
    w14C.clear();
    w10C.clear();
    wSilverC.clear();
    expectedSilverC.clear();
    showHighestSilver = false;
    category = null;
    for (final grade in gradeRows) {
      grade.clear();
    }
    selectedGradeIndex = 0;
  }

  void dispose() {
    codeC.dispose();
    setCodeC.dispose();
    brandC.dispose();
    collectionC.dispose();
    detailC.dispose();
    w24C.dispose();
    w18C.dispose();
    w14C.dispose();
    w10C.dispose();
    wSilverC.dispose();
    w24F.dispose();
    w18F.dispose();
    w14F.dispose();
    w10F.dispose();
    wSilverF.dispose();
    expectedSilverC.dispose();
    for (final grade in gradeRows) {
      grade.dispose();
    }
  }
}
