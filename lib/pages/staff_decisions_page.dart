import 'dart:collection';
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/firestore_compat.dart';

enum DecisionRangeFilter {
  today,
  all,
  week,
  month,
  custom,
}

double _normalizeCommissionPercent(dynamic v) {
  final n = (v as num?)?.toDouble() ?? 10.0;
  if (n.isNaN) return 10.0;
  return n.clamp(0.0, 100.0);
}

String _commissionLabel(double percent) {
  final p = _normalizeCommissionPercent(percent);
  final isInt = p == p.roundToDouble();
  return isInt ? '${p.toInt()}%' : '${p.toStringAsFixed(1)}%';
}

String _formatWon(int v) {
  final s = v.toString();
  final b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    b.write(s[i]);
    final remain = s.length - i - 1;
    if (remain > 0 && remain % 3 == 0) b.write(',');
  }
  return '${b.toString()}₩';
}

class _PrintDecisionRow {
  final String code;
  final String category;
  final String material;
  final String color;
  final String size;
  final String note;
  final String date;
  final String history;

  const _PrintDecisionRow({
    required this.code,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.note,
    required this.date,
    required this.history,
  });
}

class StaffDecisionsPage extends StatefulWidget {
  final String title;
  final String staffUid;

  const StaffDecisionsPage({
    super.key,
    required this.title,
    required this.staffUid,
  });

  @override
  State<StaffDecisionsPage> createState() => _StaffDecisionsPageState();
}

class _StaffDecisionsPageState extends State<StaffDecisionsPage> {
  DecisionRangeFilter _rangeFilter = DecisionRangeFilter.today;
  DateTimeRange? _customRange;

  final Map<String, int> _decisionCountByDay = SplayTreeMap<String, int>();
  bool _calendarMetaLoaded = false;
  bool _printing = false;

  String _two(int n) => n.toString().padLeft(2, '0');
  String _ymd(DateTime dt) => '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';

  DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  String _kDateTime24(DateTime dt) {
    final yy = (dt.year % 100).toString().padLeft(2, '0');
    return '$yy/${_two(dt.month)}/${_two(dt.day)} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  DateTime _toDt(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  Query<Map<String, dynamic>> _baseQuery() {
    return FirebaseFirestore.instance
        .collection('staff_decisions')
        .where('staffUid', isEqualTo: widget.staffUid);
  }

  DateTime _createdBase(Map<String, dynamic> d) =>
      _toDt(d['createdAt'] ?? d['decidedAt']);

  DateTime _startOfDay(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  DateTimeRange _todayRange() {
    final now = DateTime.now();
    final start = _startOfDay(now);
    final end = start.add(const Duration(days: 1));
    return DateTimeRange(start: start, end: end);
  }

  DateTimeRange _weekRange() {
    final now = DateTime.now();
    final start = _startOfDay(now).subtract(Duration(days: now.weekday - 1));
    final end = start.add(const Duration(days: 7));
    return DateTimeRange(start: start, end: end);
  }

  DateTimeRange _monthRange() {
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    final end = now.month == 12
        ? DateTime(now.year + 1, 1, 1)
        : DateTime(now.year, now.month + 1, 1);
    return DateTimeRange(start: start, end: end);
  }

  DateTimeRange? _activeRange() {
    switch (_rangeFilter) {
      case DecisionRangeFilter.today:
        return _todayRange();
      case DecisionRangeFilter.all:
        return null;
      case DecisionRangeFilter.week:
        return _weekRange();
      case DecisionRangeFilter.month:
        return _monthRange();
      case DecisionRangeFilter.custom:
        return _customRange;
    }
  }

  bool _isInRange(DateTime dt, DateTimeRange range) {
    return !dt.isBefore(range.start) && dt.isBefore(range.end);
  }

  String _rangeChipLabel(DecisionRangeFilter filter) {
    switch (filter) {
      case DecisionRangeFilter.today:
        return '오늘';
      case DecisionRangeFilter.all:
        return '전체';
      case DecisionRangeFilter.week:
        return '이번주';
      case DecisionRangeFilter.month:
        return '이번달';
      case DecisionRangeFilter.custom:
        return '기간 선택';
    }
  }

  String _customRangeText(DateTimeRange range) {
    final end = range.end.subtract(const Duration(days: 1));
    if (range.start.year == end.year &&
        range.start.month == end.month &&
        range.start.day == end.day) {
      return '${range.start.year}.${_two(range.start.month)}.${_two(range.start.day)}';
    }
    return '${range.start.year}.${_two(range.start.month)}.${_two(range.start.day)} ~ '
        '${end.year}.${_two(end.month)}.${_two(end.day)}';
  }

  Future<void> _loadDecisionCalendarMeta(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) async {
    final map = <String, int>{};

    for (final doc in docs) {
      final d = doc.data();
      final key = (d['dayKey'] ?? '').toString().trim();

      if (key.isNotEmpty) {
        map[key] = (map[key] ?? 0) + 1;
        continue;
      }

      final dt = _createdBase(d);
      final fallbackKey = _ymd(_dateOnly(dt));
      map[fallbackKey] = (map[fallbackKey] ?? 0) + 1;
    }

    if (!mounted) return;
    setState(() {
      _decisionCountByDay
        ..clear()
        ..addAll(map);
      _calendarMetaLoaded = true;
    });
  }

  bool _hasDecisionOnDate(DateTime day) {
    return (_decisionCountByDay[_ymd(_dateOnly(day))] ?? 0) > 0;
  }

  int _decisionCountOnDate(DateTime day) {
    return _decisionCountByDay[_ymd(_dateOnly(day))] ?? 0;
  }

  Future<void> _pickCustomRange() async {
    final now = DateTime.now();

    final picked = await showDialog<DateTime>(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) {
        final theme = Theme.of(dialogContext);
        final cs = theme.colorScheme;
        final size = MediaQuery.of(dialogContext).size;
        final isNarrow = size.width < 720;

        return Theme(
          data: theme.copyWith(
            colorScheme: cs.copyWith(
              primary: cs.primary,
              onPrimary: cs.onPrimary,
              surface: cs.surface,
              onSurface: cs.onSurface,
            ),
            dialogTheme: DialogThemeData(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24),
              ),
              backgroundColor: cs.surface,
              surfaceTintColor: Colors.transparent,
            ),
          ),
          child: Dialog(
            insetPadding: EdgeInsets.symmetric(
              horizontal: isNarrow ? 12 : 20,
              vertical: 20,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: isNarrow ? size.width - 24 : 520,
                maxHeight: size.height * 0.72,
              ),
              child: CalendarSingleDatePickerDialog(
                firstDate: DateTime(2024, 1, 1),
                lastDate: DateTime(now.year + 1, 12, 31),
                initialSelectedDate: _customRange?.start,
                selectableDayPredicate: (day) {
                  return _hasDecisionOnDate(day);
                },
                dayCountResolver: (day) {
                  return _decisionCountOnDate(day);
                },
              ),
            ),
          ),
        );
      },
    );

    if (picked == null) return;

    final start = DateTime(picked.year, picked.month, picked.day);
    final end = start.add(const Duration(days: 1));

    if (!mounted) return;
    setState(() {
      _rangeFilter = DecisionRangeFilter.custom;
      _customRange = DateTimeRange(start: start, end: end);
    });
  }

  Widget _buildRatesBar(
      BuildContext context, {
        required int goldWon,
        required int silverWon,
      }) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: cs.onSurface.withOpacity(0.12)),
      ),
      child: LayoutBuilder(
        builder: (context, c) {
          final wide = c.maxWidth >= 460;

          if (wide) {
            return Row(
              children: [
                Expanded(
                  child: Text(
                    '금시세 | ${_formatWon(goldWon)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: cs.onSurface.withOpacity(0.84),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    '은시세 | ${_formatWon(silverWon)}',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontWeight: FontWeight.w900,
                      color: cs.onSurface.withOpacity(0.84),
                    ),
                  ),
                ),
              ],
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '금시세 | ${_formatWon(goldWon)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: cs.onSurface.withOpacity(0.84),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                '은시세 | ${_formatWon(silverWon)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: cs.onSurface.withOpacity(0.84),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRangeFilterBar(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final filter in const [
              DecisionRangeFilter.today,
              DecisionRangeFilter.all,
              DecisionRangeFilter.week,
              DecisionRangeFilter.month,
            ])
              ChoiceChip(
                showCheckmark: false,
                label: Text(
                  _rangeChipLabel(filter),
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: _rangeFilter == filter
                        ? cs.onSurface
                        : cs.onSurface.withOpacity(0.72),
                  ),
                ),
                selected: _rangeFilter == filter,
                selectedColor: cs.surface,
                backgroundColor: cs.surface,
                side: BorderSide(
                  color: _rangeFilter == filter
                      ? cs.primary.withOpacity(0.95)
                      : cs.onSurface.withOpacity(0.16),
                  width: _rangeFilter == filter ? 1.8 : 1.0,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
                onSelected: (_) {
                  setState(() {
                    _rangeFilter = filter;
                    if (filter != DecisionRangeFilter.custom) {
                      _customRange = null;
                    }
                  });
                },
              ),
            OutlinedButton(
              onPressed: _pickCustomRange,
              style: OutlinedButton.styleFrom(
                backgroundColor: cs.surface,
                side: BorderSide(
                  color: _rangeFilter == DecisionRangeFilter.custom
                      ? cs.primary.withOpacity(0.95)
                      : cs.onSurface.withOpacity(0.16),
                  width: _rangeFilter == DecisionRangeFilter.custom ? 1.8 : 1.0,
                ),
                minimumSize: const Size(0, 36),
                padding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              child: Text(
                _rangeFilter == DecisionRangeFilter.custom && _customRange != null
                    ? _customRangeText(_customRange!)
                    : '기간 선택',
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: _rangeFilter == DecisionRangeFilter.custom
                      ? cs.onSurface
                      : cs.onSurface.withOpacity(0.72),
                ),
              ),
            ),
          ],
        ),
        if (_rangeFilter == DecisionRangeFilter.custom && _customRange != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: TextButton.icon(
              onPressed: () {
                setState(() {
                  _rangeFilter = DecisionRangeFilter.all;
                  _customRange = null;
                });
              },
              icon: const Icon(Icons.close_rounded, size: 16),
              label: const Text('기간 선택 해제'),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                minimumSize: const Size(0, 0),
              ),
            ),
          ),
      ],
    );
  }

  String _pickStr(
      Map<String, dynamic> d,
      List<String> keys, {
        String fallback = '',
      }) {
    for (final k in keys) {
      final v = d[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return fallback;
  }

  List<Map<String, dynamic>> _editHistoryList(Map<String, dynamic> d) {
    final raw = d['editHistory'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return <Map<String, dynamic>>[];
  }

  String _materialKey(String material) {
    final m = material.trim().toLowerCase();
    if (m.contains('24')) return '24k';
    if (m.contains('18')) return '18k';
    if (m.contains('14')) return '14k';
    if (m.contains('10')) return '10k';
    if (m == '은' || m.contains('silver')) return 'silver';
    return '';
  }

  double _weightOf(Map<String, dynamic> product, String material) {
    final key = _materialKey(material);
    if (key.isEmpty) return 0.0;
    final raw = product['weightByMaterial'];
    if (raw is Map) {
      final map = raw.cast<String, dynamic>();
      final value = map[key];
      if (value is num) return value.toDouble();
    }
    return 0.0;
  }

  String _formatWeight(double value) {
    if (value <= 0) return '-';
    final fixed = value.toStringAsFixed(3);
    final trimmed =
    fixed.replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
    return '${trimmed}g';
  }

  String _categoryText(Map<String, dynamic>? product) {
    if (product == null) return '-';
    final raw =
    (product['categoryLabel'] ?? product['category'] ?? '').toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'none') return '-';
    switch (raw.toLowerCase()) {
      case 'necklace':
        return '목걸이';
      case 'ring':
        return '반지';
      case 'bracelet':
        return '팔찌';
      case 'earring':
        return '귀걸이';
      default:
        return raw;
    }
  }

  Future<Map<String, dynamic>?> _loadProductById(String productId) async {
    if (productId.trim().isEmpty) return null;
    try {
      final s = await FirebaseFirestore.instance
          .collection('products_public')
          .doc(productId)
          .get();
      return s.data();
    } catch (_) {
      return null;
    }
  }

  String _activeRangePrintLabel() {
    switch (_rangeFilter) {
      case DecisionRangeFilter.today:
        return '오늘';
      case DecisionRangeFilter.all:
        return '전체';
      case DecisionRangeFilter.week:
        return '이번주';
      case DecisionRangeFilter.month:
        return '이번달';
      case DecisionRangeFilter.custom:
        if (_customRange != null) return _customRangeText(_customRange!);
        return '기간 선택';
    }
  }

  Future<List<_PrintDecisionRow>> _buildPrintRows(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) async {
    final productCache = <String, Map<String, dynamic>?>{};
    final rows = <_PrintDecisionRow>[];

    for (final doc in docs) {
      final d = doc.data();
      final productId = _pickStr(
        d,
        ['productId', 'productPublicId', 'productDocId', 'productRefId'],
      );
      Map<String, dynamic>? product;
      if (productId.isNotEmpty) {
        if (!productCache.containsKey(productId)) {
          productCache[productId] = await _loadProductById(productId);
        }
        product = productCache[productId];
      }

      final material =
      _pickStr(d, ['material', 'materialAtDecision', 'mat'], fallback: '-');
      final createdDt = _createdBase(d);
      final hist = _editHistoryList(d);

      rows.add(
        _PrintDecisionRow(
          code: _pickStr(d, ['productCode', 'code'], fallback: '(품번 없음)'),
          category: _categoryText(product),
          material: material,
          color: _pickStr(d, ['color', 'colorAtDecision', 'col'], fallback: '-'),
          size: _pickStr(d, ['size', 'sizeAtDecision', 'ringSize'], fallback: '-'),
          note: _pickStr(
            d,
            ['feature', 'featureAtDecision', 'note', 'memo'],
            fallback: '-',
          ),
          date: _kDateTime24(createdDt),
          history: hist.isEmpty ? '-' : '${hist.length}건',
        ),
      );
    }

    return rows;
  }

  Future<pw.ThemeData?> _loadOptionalPdfTheme() async {
    try {
      final regularData =
      await rootBundle.load('assets/fonts/NotoSansKR-Regular.ttf');
      final boldData = await rootBundle.load('assets/fonts/NotoSansKR-Bold.ttf');
      final base = pw.Font.ttf(regularData);
      final bold = pw.Font.ttf(boldData);
      return pw.ThemeData.withFont(base: base, bold: bold);
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List> _buildPdfBytes({
    required List<_PrintDecisionRow> rows,
    required int goldWon,
    required int silverWon,
    required PdfPageFormat pageFormat,
  }) async {
    final theme = await _loadOptionalPdfTheme();
    final pdf = theme == null ? pw.Document() : pw.Document(theme: theme);

    final printedAt = DateTime.now();
    final printedAtText =
        '${printedAt.year}-${_two(printedAt.month)}-${_two(printedAt.day)} ${_two(printedAt.hour)}:${_two(printedAt.minute)}';

    pdf.addPage(
      pw.MultiPage(
        pageTheme: pw.PageTheme(
          pageFormat: pageFormat,
          margin: const pw.EdgeInsets.fromLTRB(20, 18, 20, 18),
        ),
        header: (context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  widget.title,
                  style: pw.TextStyle(
                    fontSize: 18,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.Text(
                  '출력일시 $printedAtText',
                  style: const pw.TextStyle(fontSize: 9),
                ),
              ],
            ),
            pw.SizedBox(height: 6),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text(
                  '기간 ${_activeRangePrintLabel()} | 총 ${rows.length}건',
                  style: const pw.TextStyle(fontSize: 10),
                ),
                pw.Text(
                  '금시세 ${_formatWon(goldWon)}   은시세 ${_formatWon(silverWon)}',
                  style: const pw.TextStyle(fontSize: 10),
                ),
              ],
            ),
            pw.SizedBox(height: 10),
          ],
        ),
        footer: (context) => pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            '${context.pageNumber} / ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 9),
          ),
        ),
        build: (context) => [
          pw.TableHelper.fromTextArray(
            headers: const [
              '품번',
              '분류',
              '재질',
              '색상',
              '사이즈',
              '비고',
              '날짜',
              '수정이력',
            ],
            data: rows
                .map(
                  (e) => [
                e.code,
                e.category,
                e.material,
                e.color,
                e.size,
                e.note,
                e.date,
                e.history,
              ],
            )
                .toList(),
            border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.5),
            headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
            headerStyle: pw.TextStyle(
              fontSize: 9,
              fontWeight: pw.FontWeight.bold,
            ),
            cellStyle: const pw.TextStyle(fontSize: 8),
            cellAlignments: {
              0: pw.Alignment.centerLeft,
              1: pw.Alignment.center,
              2: pw.Alignment.center,
              3: pw.Alignment.center,
              4: pw.Alignment.center,
              5: pw.Alignment.centerLeft,
              6: pw.Alignment.center,
              7: pw.Alignment.center,
            },
            columnWidths: {
              0: const pw.FixedColumnWidth(86),
              1: const pw.FixedColumnWidth(48),
              2: const pw.FixedColumnWidth(42),
              3: const pw.FixedColumnWidth(42),
              4: const pw.FixedColumnWidth(48),
              5: const pw.FlexColumnWidth(2.9),
              6: const pw.FixedColumnWidth(82),
              7: const pw.FixedColumnWidth(52),
            },
            cellPadding: const pw.EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 4,
            ),
            headerPadding: const pw.EdgeInsets.symmetric(
              horizontal: 5,
              vertical: 5,
            ),
          ),
        ],
      ),
    );

    return pdf.save();
  }

  Future<void> _openPrintPreview({
    required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
    required int goldWon,
    required int silverWon,
  }) async {
    if (_printing) return;
    if (docs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('인쇄할 결정 내역이 없습니다.')),
      );
      return;
    }

    setState(() => _printing = true);

    try {
      final rows = await _buildPrintRows(docs);
      if (!mounted) return;

      setState(() => _printing = false);

      await showDialog<void>(
        context: context,
        builder: (dialogContext) {
          final screenSize = MediaQuery.sizeOf(dialogContext);
          final isMobile = screenSize.width < 600;
          final dialogInset = isMobile ? 8.0 : 20.0;
          final availableWidth =
          (screenSize.width - dialogInset * 2).clamp(0.0, double.infinity).toDouble();
          final availableHeight =
          (screenSize.height - dialogInset * 2).clamp(0.0, double.infinity).toDouble();
          final dialogWidth =
          isMobile ? availableWidth : availableWidth.clamp(0.0, 1200.0).toDouble();
          final dialogHeight =
          isMobile ? availableHeight : availableHeight.clamp(0.0, 820.0).toDouble();
          final cs = Theme.of(dialogContext).colorScheme;

          return Dialog(
            insetPadding: EdgeInsets.all(dialogInset),
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: SizedBox(
              width: dialogWidth,
              height: dialogHeight,
              child: Column(
                children: [
                  Container(
                    height: 52,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      border: Border(
                        bottom: BorderSide(color: cs.outlineVariant),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '뒤로가기',
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                        ),
                        const SizedBox(width: 4),
                        const Expanded(
                          child: Text(
                            '인쇄 미리보기',
                            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15),
                          ),
                        ),
                        IconButton(
                          tooltip: '닫기',
                          onPressed: () => Navigator.pop(dialogContext),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PdfPreview(
                      pdfFileName: '${widget.title}_A4.pdf',
                      initialPageFormat: PdfPageFormat.a4,
                      canChangePageFormat: false,
                      canChangeOrientation: true,
                      allowSharing: false,
                      canDebug: false,
                      maxPageWidth: 900,
                      loadingWidget: const Center(
                        child: CircularProgressIndicator(),
                      ),
                      build: (format) async {
                        return _buildPdfBytes(
                          rows: rows,
                          goldWon: goldWon,
                          silverWon: silverWon,
                          pageFormat: format,
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _printing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('미리보기 준비 중 오류가 발생했습니다: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title,
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: safeDocSnapshots(
          FirebaseFirestore.instance.collection('rates').doc('current'),
        ),
        builder: (context, rateSnap) {
          final rate = rateSnap.data?.data() ?? <String, dynamic>{};
          final goldWon = (rate['goldWon'] as num?)?.toInt() ?? 0;
          final silverWon = (rate['silverWon'] as num?)?.toInt() ?? 0;

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: safeQuerySnapshots(_baseQuery()),
            builder: (context, snap) {
              if (snap.hasError) return Center(child: Text('에러: ${snap.error}'));
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final docs = [...snap.data!.docs];
              docs.sort(
                    (a, b) => _createdBase(b.data()).compareTo(_createdBase(a.data())),
              );

              if (!_calendarMetaLoaded) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _loadDecisionCalendarMeta(docs);
                });
              }

              final activeRange = _activeRange();

              final filtered = docs.where((d) {
                final data = d.data();
                if (activeRange == null) return true;
                return _isInRange(_createdBase(data), activeRange);
              }).toList();

              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildRatesBar(
                          context,
                          goldWon: goldWon,
                          silverWon: silverWon,
                        ),
                        const SizedBox(height: 10),
                        _buildRangeFilterBar(context),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                '총 ${filtered.length}건',
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 13,
                                  color: cs.onSurface.withOpacity(0.68),
                                ),
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _printing
                                  ? null
                                  : () => _openPrintPreview(
                                docs: filtered,
                                goldWon: goldWon,
                                silverWon: silverWon,
                              ),
                              icon: _printing
                                  ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                                  : const Icon(Icons.print_outlined, size: 16),
                              label: Text(
                                _printing ? '준비 중' : '미리보기 / 인쇄',
                                style:
                                const TextStyle(fontWeight: FontWeight.w900),
                              ),
                              style: OutlinedButton.styleFrom(
                                minimumSize: const Size(0, 34),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                side: BorderSide(
                                  color: cs.onSurface.withOpacity(0.14),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: filtered.isEmpty
                        ? Center(
                      child: Text(
                        '결정 내역이 없습니다.',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: cs.onSurface.withOpacity(0.65),
                        ),
                      ),
                    )
                        : Padding(
                      padding: const EdgeInsets.fromLTRB(14, 10, 14, 14),
                      child: _DecisionTable(
                        docs: filtered,
                        kDateTime: _kDateTime24,
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

class _DecisionColumnWidths {
  final double code;
  final double category;
  final double material;
  final double color;
  final double size;
  final double note;
  final double date;
  final double history;

  const _DecisionColumnWidths({
    required this.code,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.note,
    required this.date,
    required this.history,
  });

  double get minTableWidth =>
      code + category + material + color + size + note + date + history;

  factory _DecisionColumnWidths.fromAvailable(double width) {
    const code = 150.0;
    const category = 84.0;
    const material = 70.0;
    const color = 66.0;
    const size = 88.0;
    const date = 108.0;
    const history = 88.0;
    final note = (width - (code + category + material + color + size + date + history))
        .clamp(180.0, 420.0)
        .toDouble();
    return const _DecisionColumnWidths(
      code: code,
      category: category,
      material: material,
      color: color,
      size: size,
      note: 180.0,
      date: date,
      history: history,
    ).copyWith(note: note);
  }

  _DecisionColumnWidths copyWith({
    double? code,
    double? category,
    double? material,
    double? color,
    double? size,
    double? note,
    double? date,
    double? history,
  }) {
    return _DecisionColumnWidths(
      code: code ?? this.code,
      category: category ?? this.category,
      material: material ?? this.material,
      color: color ?? this.color,
      size: size ?? this.size,
      note: note ?? this.note,
      date: date ?? this.date,
      history: history ?? this.history,
    );
  }
}

class _DecisionTable extends StatelessWidget {
  final List<QueryDocumentSnapshot<Map<String, dynamic>>> docs;
  final String Function(DateTime) kDateTime;

  const _DecisionTable({
    required this.docs,
    required this.kDateTime,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return LayoutBuilder(
      builder: (context, c) {
        final widths = _DecisionColumnWidths.fromAvailable(c.maxWidth);
        final tableWidth = c.maxWidth < widths.minTableWidth
            ? widths.minTableWidth
            : c.maxWidth;

        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: cs.onSurface.withOpacity(0.12)),
          ),
          clipBehavior: Clip.antiAlias,
          child: Scrollbar(
            thumbVisibility: c.maxWidth < widths.minTableWidth,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: tableWidth,
                height: c.maxHeight,
                child: Column(
                  children: [
                    _DecisionTableHeader(widths: widths),
                    Expanded(
                      child: ListView.separated(
                        itemCount: docs.length,
                        separatorBuilder: (context, index) => Divider(
                          height: 1,
                          thickness: 1,
                          color: cs.onSurface.withOpacity(0.08),
                        ),
                        itemBuilder: (context, index) {
                          return _DecisionTableRow(
                            key: ValueKey(docs[index].id),
                            doc: docs[index],
                            kDateTime: kDateTime,
                            widths: widths,
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _TableCellBox extends StatelessWidget {
  final double width;
  final Widget child;
  final Alignment alignment;
  final EdgeInsetsGeometry padding;

  const _TableCellBox({
    required this.width,
    required this.child,
    this.alignment = Alignment.centerLeft,
    this.padding = const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: width,
      alignment: alignment,
      padding: padding,
      child: child,
    );
  }
}

class _DecisionTableHeader extends StatelessWidget {
  final _DecisionColumnWidths widths;

  const _DecisionTableHeader({
    required this.widths,
  });

  Text _headerText(String text) {
    return Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(
        fontWeight: FontWeight.w900,
        fontSize: 13,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      color: cs.surfaceContainerHighest.withOpacity(0.35),
      child: Row(
        children: [
          _TableCellBox(width: widths.code, child: _headerText('품번')),
          _TableCellBox(width: widths.category, child: _headerText('분류')),
          _TableCellBox(width: widths.material, child: _headerText('재질')),
          _TableCellBox(width: widths.color, child: _headerText('색상')),
          _TableCellBox(width: widths.size, child: _headerText('사이즈')),
          _TableCellBox(width: widths.note, child: _headerText('비고')),
          _TableCellBox(width: widths.date, child: _headerText('날짜')),
          _TableCellBox(width: widths.history, child: _headerText('수정이력')),
        ],
      ),
    );
  }
}

class _DecisionTableRow extends StatefulWidget {
  final QueryDocumentSnapshot<Map<String, dynamic>> doc;
  final String Function(DateTime) kDateTime;
  final _DecisionColumnWidths widths;

  const _DecisionTableRow({
    super.key,
    required this.doc,
    required this.kDateTime,
    required this.widths,
  });

  @override
  State<_DecisionTableRow> createState() => _DecisionTableRowState();
}

class _DecisionTableRowState extends State<_DecisionTableRow> {
  Future<Map<String, dynamic>?>? _productFuture;

  @override
  void initState() {
    super.initState();
    final d = widget.doc.data();
    final productId = _pickStr(
      d,
      ['productId', 'productPublicId', 'productDocId', 'productRefId'],
    );
    _productFuture = _loadProduct(productId);
  }

  String _pickStr(
      Map<String, dynamic> d,
      List<String> keys, {
        String fallback = '',
      }) {
    for (final k in keys) {
      final v = d[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return fallback;
  }

  DateTime _toDt(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  Future<Map<String, dynamic>?> _loadProduct(String productId) async {
    if (productId.trim().isEmpty) return null;
    try {
      final s = await FirebaseFirestore.instance
          .collection('products_public')
          .doc(productId)
          .get();
      return s.data();
    } catch (_) {
      return null;
    }
  }

  List<Map<String, dynamic>> _editHistoryList(Map<String, dynamic> d) {
    final raw = d['editHistory'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return <Map<String, dynamic>>[];
  }

  String _labelField(String f) {
    final k = f.trim().toLowerCase();
    if (k == 'material') return '재질';
    if (k == 'color') return '색상';
    if (k == 'size') return '사이즈';
    if (k == 'feature') return '비고';
    if (k == 'feewonatdecision') return '수수료';
    if (k == 'payoutwonatdecision') return '지급수수료';
    if (k == 'commissionpercentatdecision') return '수수료비율';
    return f;
  }

  String _categoryText(Map<String, dynamic>? product) {
    if (product == null) return '-';
    final raw =
    (product['categoryLabel'] ?? product['category'] ?? '').toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'none') return '-';
    switch (raw.toLowerCase()) {
      case 'necklace':
        return '목걸이';
      case 'ring':
        return '반지';
      case 'bracelet':
        return '팔찌';
      case 'earring':
        return '귀걸이';
      default:
        return raw;
    }
  }

  void _showAllHistoryDialog(List<Map<String, dynamic>> hist) {
    final list = [...hist];
    list.sort((a, b) => _toDt(b['editedAt']).compareTo(_toDt(a['editedAt'])));

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('수정 이력'),
          content: SizedBox(
            width: 560,
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: list.length,
              itemBuilder: (context, i) {
                final h = list[i];
                final t = _toDt(h['editedAt']);
                final changes = h['changes'];

                return Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        widget.kDateTime(t),
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                      ),
                      const SizedBox(height: 8),
                      if (changes is List)
                        ...changes.map((c) {
                          if (c is! Map) return const SizedBox.shrink();
                          final f = _labelField((c['field'] ?? '').toString());
                          final from = (c['from'] ?? '-').toString();
                          final to = (c['to'] ?? '-').toString();
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              '• $f: $from → $to',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurface
                                    .withOpacity(0.82),
                              ),
                            ),
                          );
                        }).toList(),
                    ],
                  ),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        );
      },
    );
  }

  String _dateTwoLines(DateTime dt) {
    final full = widget.kDateTime(dt);
    return full.contains(' ') ? full.replaceFirst(' ', '\n') : full;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final d = widget.doc.data();

    final code = _pickStr(d, ['productCode', 'code'], fallback: '(품번 없음)');
    final material =
    _pickStr(d, ['material', 'materialAtDecision', 'mat'], fallback: '-');
    final color =
    _pickStr(d, ['color', 'colorAtDecision', 'col'], fallback: '-');
    final size =
    _pickStr(d, ['size', 'sizeAtDecision', 'ringSize'], fallback: '-');
    final feature = _pickStr(
      d,
      ['feature', 'featureAtDecision', 'note', 'memo'],
      fallback: '-',
    );

    final createdAt = d['createdAt'] ?? d['decidedAt'];
    final createdDt = createdAt is Timestamp ? createdAt.toDate() : _toDt(createdAt);

    final hist = _editHistoryList(d);
    hist.sort((a, b) => _toDt(b['editedAt']).compareTo(_toDt(a['editedAt'])));
    final edited = hist.isNotEmpty;

    return FutureBuilder<Map<String, dynamic>?>(
      future: _productFuture,
      builder: (context, snap) {
        final product = snap.data;
        final category = _categoryText(product);
        final rawImageUrl = _pickStr(
          product ?? const <String, dynamic>{},
          ['imageUrl', 'mainImageUrl', 'thumbnailUrl', 'photoUrl'],
          fallback: _pickStr(
            d,
            [
              'productImageUrl',
              'product_image_url',
              'imageUrl',
              'image_url',
              'imgUrl',
              'img',
              'productImg',
              'product_img',
              'thumbnailUrl',
              'photoUrl',
            ],
          ),
        );

        return Container(
          color: edited ? cs.primary.withOpacity(0.025) : null,
          child: Row(
            children: [
              _TableCellBox(
                width: widget.widths.code,
                child: _HoverImageCodeText(
                  text: code,
                  rawImageUrl: rawImageUrl,
                  textStyle: const TextStyle(
                    fontSize: 12.5,
                    height: 1.25,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              _TableCellBox(
                width: widget.widths.category,
                child: _ExpandableCellText(text: category),
              ),
              _TableCellBox(
                width: widget.widths.material,
                child: _ExpandableCellText(text: material),
              ),
              _TableCellBox(
                width: widget.widths.color,
                child: _ExpandableCellText(text: color),
              ),
              _TableCellBox(
                width: widget.widths.size,
                child: _ExpandableCellText(text: size),
              ),
              _TableCellBox(
                width: widget.widths.note,
                child: _ExpandableCellText(
                  text: feature,
                  maxLines: 2,
                  color: cs.onSurface.withOpacity(0.78),
                ),
              ),
              _TableCellBox(
                width: widget.widths.date,
                child: _ExpandableCellText(
                  text: _dateTwoLines(createdDt),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  color: cs.onSurface.withOpacity(0.72),
                ),
              ),
              _TableCellBox(
                width: widget.widths.history,
                alignment: Alignment.center,
                child: edited
                    ? OutlinedButton(
                  onPressed: () => _showAllHistoryDialog(hist),
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 8,
                    ),
                    minimumSize: const Size(0, 34),
                    side: BorderSide(
                      color: cs.primary.withOpacity(0.32),
                    ),
                  ),
                  child: const Text(
                    '보기',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                )
                    : Text(
                  '-',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: cs.onSurface.withOpacity(0.50),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ExpandableCellText extends StatelessWidget {
  final String text;
  final int maxLines;
  final TextAlign textAlign;
  final FontWeight fontWeight;
  final Color? color;
  final String? title;

  const _ExpandableCellText({
    required this.text,
    this.maxLines = 1,
    this.textAlign = TextAlign.left,
    this.fontWeight = FontWeight.w800,
    this.color,
    this.title,
  });

  bool get _expandable => text.trim().isNotEmpty && text.trim() != '-';

  @override
  Widget build(BuildContext context) {
    final child = Text(
      text,
      maxLines: maxLines,
      overflow: TextOverflow.ellipsis,
      textAlign: textAlign,
      style: TextStyle(
        fontSize: 12.5,
        height: 1.25,
        fontWeight: fontWeight,
        color: color,
      ),
    );

    if (!_expandable) return child;

    return InkWell(
      onTap: () {
        showDialog<void>(
          context: context,
          builder: (ctx) {
            final cs = Theme.of(ctx).colorScheme;
            return AlertDialog(
              title: Text(title ?? '내용 보기'),
              content: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520, maxHeight: 420),
                child: SingleChildScrollView(
                  child: SelectableText(
                    text.replaceAll('\n', ' '),
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.6,
                      fontWeight: FontWeight.w700,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('닫기'),
                ),
              ],
            );
          },
        );
      },
      child: child,
    );
  }
}

class _HoverImageCodeText extends StatefulWidget {
  final String text;
  final String rawImageUrl;
  final TextStyle? textStyle;

  const _HoverImageCodeText({
    required this.text,
    required this.rawImageUrl,
    this.textStyle,
  });

  @override
  State<_HoverImageCodeText> createState() => _HoverImageCodeTextState();
}

class _HoverImageCodeTextState extends State<_HoverImageCodeText> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _overlayEntry;

  void _showPreview() {
    if (_overlayEntry != null) return;
    if (widget.rawImageUrl.trim().isEmpty) return;

    final overlay = Overlay.of(context);
    if (overlay == null) return;

    _overlayEntry = OverlayEntry(
      builder: (context) {
        return Positioned.fill(
          child: IgnorePointer(
            child: Stack(
              children: [
                CompositedTransformFollower(
                  link: _layerLink,
                  showWhenUnlinked: false,
                  offset: const Offset(0, 34),
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      width: 220,
                      height: 220,
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: Theme.of(context)
                              .colorScheme
                              .onSurface
                              .withOpacity(0.12),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.12),
                            blurRadius: 16,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: Container(
                              color: Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest
                                  .withOpacity(0.24),
                              child: _SmartImage(widget.rawImageUrl, fit: BoxFit.contain),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            child: Text(
                              widget.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    overlay.insert(_overlayEntry!);
  }

  void _hidePreview() {
    _overlayEntry?.remove();
    _overlayEntry = null;
  }

  @override
  void dispose() {
    _hidePreview();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        cursor: widget.rawImageUrl.trim().isEmpty
            ? MouseCursor.defer
            : SystemMouseCursors.click,
        onEnter: (_) => _showPreview(),
        onExit: (_) => _hidePreview(),
        child: Text(
          widget.text,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: widget.textStyle,
        ),
      ),
    );
  }
}

class _SmartImage extends StatelessWidget {
  final String rawUrl;
  final BoxFit fit;

  const _SmartImage(this.rawUrl, {this.fit = BoxFit.contain});

  Future<String?> _resolveUrl() async {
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
    final onText = Theme.of(context).colorScheme.onSurface;

    return FutureBuilder<String?>(
      future: _resolveUrl(),
      builder: (context, snap) {
        final url = snap.data;
        if (snap.connectionState != ConnectionState.done) {
          return const Center(
            child: SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
          );
        }
        if (url == null || url.isEmpty) {
          return Center(
            child: Text(
              'No Image',
              style: TextStyle(
                color: onText.withOpacity(0.55),
                fontWeight: FontWeight.w700,
              ),
            ),
          );
        }
        return Image.network(
          url,
          fit: fit,
          errorBuilder: (_, __, ___) => Center(
            child: Text(
              'No Image',
              style: TextStyle(
                color: onText.withOpacity(0.55),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        );
      },
    );
  }
}

class CalendarSingleDatePickerDialog extends StatefulWidget {
  final DateTime firstDate;
  final DateTime lastDate;
  final DateTime? initialSelectedDate;
  final bool Function(DateTime day)? selectableDayPredicate;
  final int Function(DateTime day)? dayCountResolver;

  const CalendarSingleDatePickerDialog({
    super.key,
    required this.firstDate,
    required this.lastDate,
    this.initialSelectedDate,
    this.selectableDayPredicate,
    this.dayCountResolver,
  });

  @override
  State<CalendarSingleDatePickerDialog> createState() =>
      _CalendarSingleDatePickerDialogState();
}

class _CalendarSingleDatePickerDialogState
    extends State<CalendarSingleDatePickerDialog> {
  late DateTime _displayMonth;
  DateTime? _selected;

  @override
  void initState() {
    super.initState();
    _selected = widget.initialSelectedDate == null
        ? null
        : DateTime(
      widget.initialSelectedDate!.year,
      widget.initialSelectedDate!.month,
      widget.initialSelectedDate!.day,
    );

    final base = _selected ?? DateTime.now();
    _displayMonth = DateTime(base.year, base.month, 1);
  }

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

  bool _sameDay(DateTime a, DateTime b) {
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  bool _isSelectable(DateTime d) {
    if (d.isBefore(_dateOnly(widget.firstDate)) ||
        d.isAfter(_dateOnly(widget.lastDate))) {
      return false;
    }
    final pred = widget.selectableDayPredicate;
    if (pred == null) return true;
    return pred(d);
  }

  int _countOf(DateTime d) {
    final resolver = widget.dayCountResolver;
    if (resolver == null) return 0;
    return resolver(d);
  }

  void _onTapDay(DateTime day) {
    if (!_isSelectable(day)) return;
    setState(() {
      _selected = day;
    });
  }

  List<DateTime?> _buildMonthCells(DateTime month) {
    final first = DateTime(month.year, month.month, 1);
    final firstWeekday = first.weekday % 7;
    final daysInMonth = DateTime(month.year, month.month + 1, 0).day;

    final cells = <DateTime?>[];

    for (int i = 0; i < firstWeekday; i++) {
      cells.add(null);
    }

    for (int d = 1; d <= daysInMonth; d++) {
      cells.add(DateTime(month.year, month.month, d));
    }

    while (cells.length % 7 != 0) {
      cells.add(null);
    }

    return cells;
  }

  String _monthTitle(DateTime month) => '${month.year}년 ${month.month}월';

  String _selectedText() {
    if (_selected == null) return '날짜를 선택하세요';
    return '${_selected!.year}.${_selected!.month.toString().padLeft(2, '0')}.${_selected!.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cells = _buildMonthCells(_displayMonth);

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '기간 선택',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _selectedText(),
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: cs.onSurface.withOpacity(0.72),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _displayMonth =
                          DateTime(_displayMonth.year, _displayMonth.month - 1, 1);
                    });
                  },
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      _monthTitle(_displayMonth),
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 15,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _displayMonth =
                          DateTime(_displayMonth.year, _displayMonth.month + 1, 1);
                    });
                  },
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              children: const [
                _WeekLabel('일'),
                _WeekLabel('월'),
                _WeekLabel('화'),
                _WeekLabel('수'),
                _WeekLabel('목'),
                _WeekLabel('금'),
                _WeekLabel('토'),
              ],
            ),
            const SizedBox(height: 3),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cells.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
                childAspectRatio: 1.22,
              ),
              itemBuilder: (context, i) {
                final day = cells[i];
                if (day == null) return const SizedBox.shrink();

                final selectable = _isSelectable(day);
                final selected = _selected != null && _sameDay(day, _selected!);
                final count = _countOf(day);

                Color fg;
                Color bg = Colors.transparent;
                BorderSide? border;

                if (!selectable) {
                  fg = Colors.grey.shade400;
                } else if (selected) {
                  fg = cs.onPrimary;
                  bg = cs.primary;
                } else {
                  fg = Colors.black;
                }

                final today = _sameDay(day, DateTime.now());
                if (today && !selected) {
                  border = BorderSide(
                    color: cs.primary.withOpacity(0.8),
                    width: 1.2,
                  );
                }

                return InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: selectable ? () => _onTapDay(day) : null,
                  child: Container(
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(10),
                      border: border == null ? null : Border.fromBorderSide(border),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${day.day}',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 12,
                            height: 1.0,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 1),
                        if (count > 0)
                          Text(
                            '+$count',
                            style: TextStyle(
                              fontSize: 9,
                              fontWeight: FontWeight.w900,
                              height: 1.0,
                              color: selected
                                  ? cs.onPrimary.withOpacity(0.92)
                                  : cs.primary,
                            ),
                          )
                        else
                          const SizedBox(height: 9),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('취소'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: _selected == null
                      ? null
                      : () => Navigator.pop(context, _selected),
                  child: const Text('적용'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _WeekLabel extends StatelessWidget {
  final String text;

  const _WeekLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w900,
            color: Theme.of(context).colorScheme.onSurface.withOpacity(0.72),
          ),
        ),
      ),
    );
  }
}
