import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/firestore_compat.dart';

enum MyDecisionMode { today, week, month, single, selectedMonth }

double _normalizeCommissionPercent(dynamic v) {
  final n = (v as num?)?.toDouble() ?? 10.0;
  if (n.isNaN) return 10.0;
  return n.clamp(0.0, 100.0);
}

int _roundTo1000(int won) {
  if (won == 0) return 0;
  return ((won / 1000).round()) * 1000;
}

String _formatWon(int value) {
  final s = value.toString();
  final b = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    b.write(s[i]);
    final remain = s.length - i - 1;
    if (remain > 0 && remain % 3 == 0) b.write(',');
  }
  return '${b.toString()}원';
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

class _CalendarPickResult {
  final DateTime? day;
  final DateTime? month;
  const _CalendarPickResult.day(this.day) : month = null;
  const _CalendarPickResult.month(this.month) : day = null;
}

class StaffMyDecisionsPage extends StatefulWidget {
  const StaffMyDecisionsPage({super.key});

  @override
  State<StaffMyDecisionsPage> createState() => _StaffMyDecisionsPageState();
}

class _StaffMyDecisionsPageState extends State<StaffMyDecisionsPage> {
  MyDecisionMode _mode = MyDecisionMode.today;
  DateTime _singleDate = DateTime.now();
  DateTime _selectedMonth = DateTime(DateTime.now().year, DateTime.now().month, 1);

  final Map<String, int> _decisionCountByDay = <String, int>{};
  bool _calendarMetaLoaded = false;
  bool _printing = false;

  String _two(int n) => n.toString().padLeft(2, '0');
  String _ymd(DateTime dt) => '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
  DateTime _dateOnly(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

  DateTime _toDt(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  String _kDate(DateTime dt) => '${dt.year}년 ${dt.month}월 ${dt.day}일';
  String _kMonth(DateTime dt) => '${dt.year}년 ${dt.month}월';
  String _kDateTime24(DateTime dt) {
    final yy = (dt.year % 100).toString().padLeft(2, '0');
    return '$yy/${_two(dt.month)}/${_two(dt.day)} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  int _commissionFromData(Map<String, dynamic> d, int fallbackPercent) {
    final saved = (d['payoutWonAtDecision'] as num?)?.toInt();
    if (saved != null) return _roundTo1000(saved);
    final fee = (d['feeWonAtDecision'] as num?)?.toInt();
    if (fee != null) return _roundTo1000(fee);
    final margin = (d['marginWonAtDecision'] as num?)?.toInt() ?? 0;
    if (margin <= 0) return 0;
    final percent = _normalizeCommissionPercent(
      d['commissionPercentAtDecision'] ?? fallbackPercent,
    );
    return _roundTo1000(((margin * percent) / 100).round());
  }

  Query<Map<String, dynamic>> _baseQuery(String staffUid) {
    return FirebaseFirestore.instance
        .collection('staff_decisions')
        .where('staffUid', isEqualTo: staffUid);
  }

  DateTime _weekStart(DateTime now) {
    final d = _dateOnly(now);
    return d.subtract(Duration(days: d.weekday - 1));
  }

  DateTime _weekEnd(DateTime now) => _weekStart(now).add(const Duration(days: 6));
  DateTime _monthStart(DateTime now) => DateTime(now.year, now.month, 1);
  DateTime _monthEnd(DateTime now) => DateTime(now.year, now.month + 1, 0);

  bool _isInDateRange(DateTime value, DateTime a, DateTime b) {
    final d = _dateOnly(value);
    return !d.isBefore(_dateOnly(a)) && !d.isAfter(_dateOnly(b));
  }

  Future<void> _loadCalendarMeta(List<QueryDocumentSnapshot<Map<String, dynamic>>> docs) async {
    final next = <String, int>{};
    for (final doc in docs) {
      final data = doc.data();
      final key = (data['dayKey'] ?? '').toString().trim();
      if (key.isNotEmpty) {
        next[key] = (next[key] ?? 0) + 1;
      } else {
        final dt = _toDt(data['decidedAt'] ?? data['createdAt']);
        final ymd = _ymd(_dateOnly(dt));
        next[ymd] = (next[ymd] ?? 0) + 1;
      }
    }
    if (!mounted) return;
    setState(() {
      _decisionCountByDay
        ..clear()
        ..addAll(next);
      _calendarMetaLoaded = true;
    });
  }

  bool _hasDecisionOnDate(DateTime day) {
    return (_decisionCountByDay[_ymd(_dateOnly(day))] ?? 0) > 0;
  }

  int _decisionCountOnDate(DateTime day) {
    return _decisionCountByDay[_ymd(_dateOnly(day))] ?? 0;
  }

  bool _hasDecisionInMonth(DateTime month) {
    final start = DateTime(month.year, month.month, 1);
    final end = DateTime(month.year, month.month + 1, 0);
    for (final entry in _decisionCountByDay.entries) {
      if (entry.value <= 0) continue;
      final dt = DateTime.tryParse(entry.key);
      if (dt == null) continue;
      if (_isInDateRange(dt, start, end)) return true;
    }
    return false;
  }

  Future<void> _pickFromKoreanCalendar() async {
    final picked = await showDialog<_CalendarPickResult>(
      context: context,
      builder: (context) => Dialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 20),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480, maxHeight: 600),
          child: CalendarSingleDatePickerDialog(
            firstDate: DateTime(2024, 1, 1),
            lastDate: DateTime(DateTime.now().year + 1, 12, 31),
            initialSelectedDate: _singleDate,
            initialDisplayMonth: _selectedMonth,
            selectableDayPredicate: _hasDecisionOnDate,
            dayCountResolver: _decisionCountOnDate,
            selectableMonthPredicate: _hasDecisionInMonth,
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;

    if (picked.month != null) {
      setState(() {
        _mode = MyDecisionMode.selectedMonth;
        _selectedMonth = DateTime(picked.month!.year, picked.month!.month, 1);
      });
      return;
    }
    if (picked.day != null) {
      setState(() {
        _mode = MyDecisionMode.single;
        _singleDate = picked.day!;
      });
    }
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
    final trimmed = fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '${trimmed}g';
  }

  String _categoryText(Map<String, dynamic>? product) {
    if (product == null) return '-';
    final raw = (product['categoryLabel'] ?? product['category'] ?? '')
        .toString()
        .trim();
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
    switch (_mode) {
      case MyDecisionMode.today:
        return '오늘';
      case MyDecisionMode.week:
        return '이번주';
      case MyDecisionMode.month:
        return '이번달';
      case MyDecisionMode.single:
        return _kDate(_singleDate);
      case MyDecisionMode.selectedMonth:
        return _kMonth(_selectedMonth);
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
      final createdDt = _toDt(d['decidedAt'] ?? d['createdAt']);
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
      final regularData = await rootBundle.load('assets/fonts/NotoSansKR-Regular.ttf');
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
    required int totalCommission,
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
                  '내 결정(주문) 이력',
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
                  '기간 ${_activeRangePrintLabel()} | 총 ${rows.length}건 | 예상 수수료 합계 ${_formatWon(totalCommission)}',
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
    required int totalCommission,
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
                      pdfFileName: 'my_decisions_a4.pdf',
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
                          totalCommission: totalCommission,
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
    final user = FirebaseAuth.instance.currentUser;
    final cs = Theme.of(context).colorScheme;

    if (user == null) {
      return const Scaffold(body: Center(child: Text('로그인이 필요합니다.')));
    }

    final userRef = FirebaseFirestore.instance.collection('users').doc(user.uid);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('내 결정(주문) 이력', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: false,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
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

          return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
            stream: safeDocSnapshots(userRef),
            builder: (context, userSnap) {
              final userData = userSnap.data?.data() ?? <String, dynamic>{};
              final currentCommissionPercent =
              _normalizeCommissionPercent(userData['commissionPercent']).round();

              return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                stream: safeQuerySnapshots(_baseQuery(user.uid)),
                builder: (context, snap) {
                  if (snap.hasError) return Center(child: Text('에러: ${snap.error}'));
                  if (!snap.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  final docs = [...snap.data!.docs];
                  docs.sort((a, b) {
                    final adt = _toDt(a.data()['decidedAt'] ?? a.data()['createdAt']);
                    final bdt = _toDt(b.data()['decidedAt'] ?? b.data()['createdAt']);
                    return bdt.compareTo(adt);
                  });

                  if (!_calendarMetaLoaded) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      _loadCalendarMeta(docs);
                    });
                  }

                  final now = DateTime.now();
                  final filtered = docs.where((doc) {
                    final data = doc.data();
                    final dt = _toDt(data['decidedAt'] ?? data['createdAt']);
                    switch (_mode) {
                      case MyDecisionMode.today:
                        return _isInDateRange(dt, now, now);
                      case MyDecisionMode.week:
                        return _isInDateRange(dt, _weekStart(now), _weekEnd(now));
                      case MyDecisionMode.month:
                        return _isInDateRange(dt, _monthStart(now), _monthEnd(now));
                      case MyDecisionMode.single:
                        return _isInDateRange(dt, _singleDate, _singleDate);
                      case MyDecisionMode.selectedMonth:
                        final start = DateTime(_selectedMonth.year, _selectedMonth.month, 1);
                        final end = DateTime(_selectedMonth.year, _selectedMonth.month + 1, 0);
                        return _isInDateRange(dt, start, end);
                    }
                  }).toList();

                  int totalCommission = 0;
                  for (final doc in filtered) {
                    totalCommission += _commissionFromData(doc.data(), currentCommissionPercent);
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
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
                            _MyDecisionFilterBar(
                              mode: _mode,
                              singleDate: _singleDate,
                              selectedMonth: _selectedMonth,
                              onChanged: (v) => setState(() => _mode = v),
                              onPickDate: _pickFromKoreanCalendar,
                              dateLabel: _kDate,
                              monthLabel: _kMonth,
                              totalCommissionText: _formatWon(totalCommission),
                            ),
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
                                Flexible(
                                  child: OutlinedButton.icon(
                                    onPressed: _printing
                                        ? null
                                        : () => _openPrintPreview(
                                      docs: filtered,
                                      goldWon: goldWon,
                                      silverWon: silverWon,
                                      totalCommission: totalCommission,
                                    ),
                                    icon: _printing
                                        ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                        : const Icon(Icons.print_outlined, size: 16),
                                    label: Text(
                                      _printing ? '준비 중' : '미리보기 / 인쇄',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(fontWeight: FontWeight.w900),
                                    ),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 34),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 12,
                                        vertical: 8,
                                      ),
                                      side: BorderSide(color: cs.onSurface.withOpacity(0.14)),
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
                            '해당 기간에 결정한 제품이 없습니다.',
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
          );
        },
      ),
    );
  }
}

class _MyDecisionFilterBar extends StatelessWidget {
  final MyDecisionMode mode;
  final DateTime singleDate;
  final DateTime selectedMonth;
  final ValueChanged<MyDecisionMode> onChanged;
  final VoidCallback onPickDate;
  final String Function(DateTime) dateLabel;
  final String Function(DateTime) monthLabel;
  final String totalCommissionText;

  const _MyDecisionFilterBar({
    required this.mode,
    required this.singleDate,
    required this.selectedMonth,
    required this.onChanged,
    required this.onPickDate,
    required this.dateLabel,
    required this.monthLabel,
    required this.totalCommissionText,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _FilterChip(
              label: '오늘',
              selected: mode == MyDecisionMode.today,
              onTap: () => onChanged(MyDecisionMode.today),
            ),
            _FilterChip(
              label: '이번주',
              selected: mode == MyDecisionMode.week,
              onTap: () => onChanged(MyDecisionMode.week),
            ),
            _FilterChip(
              label: '이번달',
              selected: mode == MyDecisionMode.month,
              onTap: () => onChanged(MyDecisionMode.month),
            ),
            OutlinedButton.icon(
              onPressed: onPickDate,
              style: OutlinedButton.styleFrom(
                backgroundColor: cs.surface,
                side: BorderSide(
                  color: (mode == MyDecisionMode.single || mode == MyDecisionMode.selectedMonth)
                      ? cs.primary.withOpacity(0.95)
                      : cs.onSurface.withOpacity(0.16),
                  width: (mode == MyDecisionMode.single || mode == MyDecisionMode.selectedMonth)
                      ? 1.8
                      : 1.0,
                ),
                minimumSize: const Size(0, 36),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
              ),
              icon: Icon(
                mode == MyDecisionMode.selectedMonth ? Icons.calendar_month : Icons.event,
                size: 16,
              ),
              label: Text(
                mode == MyDecisionMode.single
                    ? '선택 날짜: ${dateLabel(singleDate)}'
                    : (mode == MyDecisionMode.selectedMonth
                    ? '선택 월: ${monthLabel(selectedMonth)}'
                    : '날짜/월 직접 선택'),
                style: TextStyle(
                  fontWeight: FontWeight.w900,
                  color: (mode == MyDecisionMode.single || mode == MyDecisionMode.selectedMonth)
                      ? cs.onSurface
                      : cs.onSurface.withOpacity(0.72),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: cs.primaryContainer.withOpacity(0.3),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: cs.primary.withOpacity(0.2)),
          ),
          child: Row(
            children: [
              Icon(Icons.monetization_on, size: 18, color: cs.primary),
              const SizedBox(width: 8),
              const Text(
                '해당 기간 예상 수수료 합계',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const Spacer(),
              Text(
                totalCommissionText,
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18, color: cs.primary),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FilterChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _FilterChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ChoiceChip(
      showCheckmark: false,
      label: Text(
        label,
        style: TextStyle(
          fontWeight: FontWeight.w900,
          color: selected ? cs.onSurface : cs.onSurface.withOpacity(0.72),
        ),
      ),
      selected: selected,
      selectedColor: cs.surface,
      backgroundColor: cs.surface,
      side: BorderSide(
        color: selected ? cs.primary.withOpacity(0.95) : cs.onSurface.withOpacity(0.16),
        width: selected ? 1.8 : 1.0,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
      onSelected: (_) => onTap(),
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
  final double manage;

  const _DecisionColumnWidths({
    required this.code,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.note,
    required this.date,
    required this.manage,
  });

  double get minTableWidth =>
      code + category + material + color + size + note + date + manage;

  factory _DecisionColumnWidths.fromAvailable(double width) {
    const code = 150.0;
    const category = 84.0;
    const material = 70.0;
    const color = 66.0;
    const size = 88.0;
    const date = 108.0;
    const manage = 170.0;
    final note = (width - (code + category + material + color + size + date + manage))
        .clamp(180.0, 420.0)
        .toDouble();
    return _DecisionColumnWidths(
      code: code,
      category: category,
      material: material,
      color: color,
      size: size,
      note: note,
      date: date,
      manage: manage,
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
          _TableCellBox(width: widths.manage, child: _headerText('관리')),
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
  static const List<String> _materialItems = ['18K', '14K', '10K', '은'];
  static const List<String> _colorItems = [
    'P', 'W', 'G', 'BG', 'G/P', 'G/W', 'N/S', 'P/G', 'P/W', 'W/B', 'W/P', 'W/G'
  ];

  Future<Map<String, dynamic>?>? _productFuture;
  bool _saving = false;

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

  String _normalizeMaterial(dynamic v) {
    final t = v.toString().trim().toLowerCase();
    if (t == '18k' || t == '18') return '18K';
    if (t == '14k' || t == '14') return '14K';
    if (t == '10k' || t == '10') return '10K';
    if (t == '은' || t == 'silver') return '은';
    return '18K';
  }

  String _normalizeColor(dynamic v) {
    final t = v.toString().trim().toUpperCase().replaceAll(' ', '');
    return _colorItems.contains(t) ? t : 'P';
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
    final trimmed = fixed
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
    return '${trimmed}g';
  }

  String _categoryText(Map<String, dynamic>? product) {
    if (product == null) return '-';
    final raw = (product['categoryLabel'] ?? product['category'] ?? '')
        .toString()
        .trim();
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

  Future<void> _showEditDialog(Map<String, dynamic> d) async {
    final cs = Theme.of(context).colorScheme;
    final actor = FirebaseAuth.instance.currentUser;
    if (actor == null) return;

    String material = _normalizeMaterial(
      _pickStr(d, ['material', 'materialAtDecision', 'mat'], fallback: '18K'),
    );
    String color = _normalizeColor(
      _pickStr(d, ['color', 'colorAtDecision', 'col'], fallback: 'P'),
    );
    final sizeC = TextEditingController(
      text: _pickStr(d, ['size', 'sizeAtDecision', 'ringSize'], fallback: ''),
    );
    final featureC = TextEditingController(
      text: _pickStr(d, ['feature', 'featureAtDecision', 'note', 'memo'], fallback: ''),
    );

    bool dialogSaving = false;

    try {
      final saved = await showDialog<bool>(
        context: context,
        builder: (ctx) {
          return StatefulBuilder(
            builder: (ctx, setDialogState) {
              final screenSize = MediaQuery.sizeOf(ctx);
              final isMobile = screenSize.width < 600;
              final dialogHorizontalInset = isMobile ? 12.0 : 40.0;
              final dialogVerticalInset = isMobile ? 16.0 : 24.0;
              final dialogContentWidth = isMobile
                  ? (screenSize.width - dialogHorizontalInset * 2 - 48)
                  .clamp(0.0, 420.0)
                  .toDouble()
                  : 420.0;
              final stackDropdowns = dialogContentWidth < 360;

              return AlertDialog(
                insetPadding: EdgeInsets.symmetric(
                  horizontal: dialogHorizontalInset,
                  vertical: dialogVerticalInset,
                ),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                title: const Text(
                  '결정 내역 수정',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                content: SizedBox(
                  width: dialogContentWidth,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Wrap(
                        spacing: 10,
                        runSpacing: 10,
                        children: [
                          SizedBox(
                            width: stackDropdowns
                                ? dialogContentWidth
                                : (dialogContentWidth - 10) / 2,
                            child: DropdownButtonFormField<String>(
                              value: material,
                              decoration: InputDecoration(
                                labelText: '재질',
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                              ),
                              items: _materialItems
                                  .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                                  .toList(),
                              onChanged: dialogSaving
                                  ? null
                                  : (v) => setDialogState(() => material = v ?? '18K'),
                            ),
                          ),
                          SizedBox(
                            width: stackDropdowns
                                ? dialogContentWidth
                                : (dialogContentWidth - 10) / 2,
                            child: DropdownButtonFormField<String>(
                              value: color,
                              decoration: InputDecoration(
                                labelText: '색상',
                                isDense: true,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                              ),
                              items: _colorItems
                                  .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                                  .toList(),
                              onChanged: dialogSaving
                                  ? null
                                  : (v) => setDialogState(() => color = v ?? 'P'),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: sizeC,
                        enabled: !dialogSaving,
                        decoration: InputDecoration(
                          labelText: '사이즈',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: featureC,
                        enabled: !dialogSaving,
                        maxLines: 3,
                        decoration: InputDecoration(
                          labelText: '비고',
                          isDense: true,
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(4)),
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: dialogSaving ? null : () => Navigator.pop(ctx, false),
                    child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                    ),
                    onPressed: dialogSaving
                        ? null
                        : () async {
                      final size = sizeC.text.trim();
                      final feature = featureC.text.trim();
                      if (size.isEmpty || feature.isEmpty) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('사이즈와 비고를 입력하세요.')),
                        );
                        return;
                      }

                      setDialogState(() => dialogSaving = true);
                      setState(() => _saving = true);

                      try {
                        final product = await _productFuture;
                        final marginGold = (product?['marginWonGold'] as num?)?.toInt() ??
                            (product?['marginWon'] as num?)?.toInt() ??
                            (d['marginWonAtDecision'] as num?)?.toInt() ??
                            0;
                        final marginSilver = (product?['marginWonSilver'] as num?)?.toInt() ??
                            (d['marginWonAtDecision'] as num?)?.toInt() ??
                            0;

                        final savedPercent = _normalizeCommissionPercent(
                          d['commissionPercentAtDecision'] ?? 10,
                        );
                        final newMargin = material == '은' ? marginSilver : marginGold;
                        final newPayout = _roundTo1000(((newMargin * savedPercent) / 100).round());

                        final before = {
                          'material': d['material'],
                          'color': d['color'],
                          'size': d['size'],
                          'feature': d['feature'],
                          'marginWonAtDecision': d['marginWonAtDecision'],
                          'payoutWonAtDecision': d['payoutWonAtDecision'],
                        };
                        final after = {
                          'material': material,
                          'color': color,
                          'size': size,
                          'feature': feature,
                          'marginWonAtDecision': newMargin,
                          'payoutWonAtDecision': newPayout,
                        };

                        final changes = <Map<String, dynamic>>[];
                        for (final key in after.keys) {
                          final beforeValue = before[key];
                          final afterValue = after[key];
                          if ('$beforeValue' != '$afterValue') {
                            changes.add({
                              'field': key,
                              'from': beforeValue,
                              'to': afterValue,
                            });
                          }
                        }

                        await widget.doc.reference.update({
                          'material': material,
                          'color': color,
                          'size': size,
                          'feature': feature,
                          'marginWonAtDecision': newMargin,
                          'payoutWonAtDecision': newPayout,
                          'updatedAt': FieldValue.serverTimestamp(),
                          'editHistory': FieldValue.arrayUnion([
                            {
                              'editedAt': Timestamp.now(),
                              'editedBy': actor.uid,
                              'changes': changes,
                            }
                          ]),
                        });

                        if (!mounted) return;
                        Navigator.pop(ctx, true);
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('수정 실패: $e')),
                        );
                        setDialogState(() => dialogSaving = false);
                        setState(() => _saving = false);
                      }
                    },
                    child: dialogSaving
                        ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                        : const Text(
                      '저장',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              );
            },
          );
        },
      );

      if (saved == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('수정 저장 완료')),
        );
      }
    } finally {
      sizeC.dispose();
      featureC.dispose();
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }


  int _commissionFromData(Map<String, dynamic> d) {
    final saved = (d['payoutWonAtDecision'] as num?)?.toInt();
    if (saved != null) return _roundTo1000(saved);
    final fee = (d['feeWonAtDecision'] as num?)?.toInt();
    if (fee != null) return _roundTo1000(fee);
    final margin = (d['marginWonAtDecision'] as num?)?.toInt() ?? 0;
    final percent = _normalizeCommissionPercent(
      d['commissionPercentAtDecision'] ?? 10,
    );
    return _roundTo1000(((margin * percent) / 100).round());
  }

  Future<void> _deleteDecision(Map<String, dynamic> d) async {
    if (_saving) return;
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: const Text(
          '삭제',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        content: const Text('이 결정 내역을 삭제할까요?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.error,
              foregroundColor: cs.onError,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('삭제', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );

    if (ok != true) return;

    final staffUid = (d['staffUid'] ?? '').toString();
    final dayKey = (d['dayKey'] ?? '').toString();
    final payout = _commissionFromData(d);
    final productId = _pickStr(
      d,
      ['productId', 'productPublicId', 'productDocId', 'productRefId'],
    );

    try {
      setState(() => _saving = true);
      final db = FirebaseFirestore.instance;
      final batch = db.batch();

      batch.delete(widget.doc.reference);

      if (staffUid.isNotEmpty && dayKey.isNotEmpty) {
        final statsRef = db.collection('staff_stats').doc(staffUid);
        final dayRef = statsRef.collection('days').doc(dayKey);
        batch.set(
          statsRef,
          {
            'updatedAt': FieldValue.serverTimestamp(),
            'totalCount': FieldValue.increment(-1),
            'totalPayoutWon': FieldValue.increment(-payout),
          },
          SetOptions(merge: true),
        );
        batch.set(
          dayRef,
          {
            'updatedAt': FieldValue.serverTimestamp(),
            'count': FieldValue.increment(-1),
            'payoutWon': FieldValue.increment(-payout),
          },
          SetOptions(merge: true),
        );
      }

      if (productId.isNotEmpty) {
        batch.update(
          db.collection('products_public').doc(productId),
          {
            'decisionCount': FieldValue.increment(-1),
            'lastDecisionAt': FieldValue.serverTimestamp(),
          },
        );
      }

      await batch.commit();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('삭제 완료')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('삭제 실패: $e')),
      );
    } finally {
      if (mounted) {
        setState(() => _saving = false);
      }
    }
  }

  void _showAllHistoryDialog(List<Map<String, dynamic>> hist) {
    final list = [...hist];
    list.sort((a, b) => _toDt(b['editedAt']).compareTo(_toDt(a['editedAt'])));

    showDialog(
      context: context,
      builder: (ctx) {
        final screenSize = MediaQuery.sizeOf(ctx);
        final isMobile = screenSize.width < 600;
        final dialogHorizontalInset = isMobile ? 12.0 : 40.0;
        final dialogVerticalInset = isMobile ? 16.0 : 24.0;
        final dialogContentWidth = isMobile
            ? (screenSize.width - dialogHorizontalInset * 2 - 48)
            .clamp(0.0, 560.0)
            .toDouble()
            : 560.0;

        return AlertDialog(
          insetPadding: EdgeInsets.symmetric(
            horizontal: dialogHorizontalInset,
            vertical: dialogVerticalInset,
          ),
          title: const Text('수정 이력'),
          content: SizedBox(
            width: dialogContentWidth,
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

  Text _cellText(
      String text, {
        int maxLines = 1,
        TextAlign textAlign = TextAlign.left,
        FontWeight fontWeight = FontWeight.w800,
        Color? color,
      }) {
    return Text(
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
        final weightText = _formatWeight(_weightOf(product ?? const {}, material));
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
                  text: widget.kDateTime(createdDt).replaceFirst(' ', '\n'),
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  color: cs.onSurface.withOpacity(0.72),
                ),
              ),
              _TableCellBox(
                width: widget.widths.manage,
                alignment: Alignment.center,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  alignment: WrapAlignment.center,
                  children: [
                    if (edited)
                      OutlinedButton(
                        onPressed: () => _showAllHistoryDialog(hist),
                        style: OutlinedButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                          minimumSize: const Size(0, 32),
                          side: BorderSide(color: cs.primary.withOpacity(0.32)),
                        ),
                        child: const Text(
                          '보기',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                        ),
                      ),
                    FilledButton.tonal(
                      onPressed: _saving ? null : () => _showEditDialog(d),
                      style: FilledButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        minimumSize: const Size(0, 32),
                      ),
                      child: _saving
                          ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                          : const Text(
                        '수정',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _saving ? null : () => _deleteDecision(d),
                      style: OutlinedButton.styleFrom(
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                        minimumSize: const Size(0, 32),
                        side: BorderSide(color: cs.error.withOpacity(0.35)),
                      ),
                      child: Text(
                        '삭제',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w900,
                          color: cs.error,
                        ),
                      ),
                    ),
                  ],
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
                          color: Theme.of(context).colorScheme.onSurface.withOpacity(0.12),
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
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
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
  final DateTime? initialDisplayMonth;
  final bool Function(DateTime day)? selectableDayPredicate;
  final bool Function(DateTime month)? selectableMonthPredicate;
  final int Function(DateTime day)? dayCountResolver;

  const CalendarSingleDatePickerDialog({
    super.key,
    required this.firstDate,
    required this.lastDate,
    this.initialSelectedDate,
    this.initialDisplayMonth,
    this.selectableDayPredicate,
    this.selectableMonthPredicate,
    this.dayCountResolver,
  });

  @override
  State<CalendarSingleDatePickerDialog> createState() =>
      _CalendarSingleDatePickerDialogState();
}

class _CalendarSingleDatePickerDialogState extends State<CalendarSingleDatePickerDialog> {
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
    final base = widget.initialDisplayMonth ?? _selected ?? DateTime.now();
    _displayMonth = DateTime(base.year, base.month, 1);
  }

  DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
  bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

  bool _isSelectable(DateTime d) {
    if (d.isBefore(_dateOnly(widget.firstDate)) ||
        d.isAfter(_dateOnly(widget.lastDate))) {
      return false;
    }
    final pred = widget.selectableDayPredicate;
    if (pred == null) return true;
    return pred(d);
  }

  bool _isSelectableMonth(DateTime month) {
    final pred = widget.selectableMonthPredicate;
    if (pred == null) return true;
    return pred(month);
  }

  int _countOf(DateTime d) {
    final resolver = widget.dayCountResolver;
    if (resolver == null) return 0;
    return resolver(d);
  }

  void _onTapDay(DateTime day) {
    if (!_isSelectable(day)) return;
    setState(() => _selected = day);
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

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cells = _buildMonthCells(_displayMonth);
    final monthSelectable = _isSelectableMonth(_displayMonth);

    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '조회할 날짜 선택',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: cs.onSurface,
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month - 1, 1);
                    });
                  },
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: InkWell(
                    borderRadius: BorderRadius.circular(4),
                    onTap: monthSelectable
                        ? () => Navigator.pop(context, _CalendarPickResult.month(_displayMonth))
                        : null,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        children: [
                          Text(
                            '${_displayMonth.year}년 ${_displayMonth.month}월',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 15,
                              color: monthSelectable
                                  ? cs.onSurface
                                  : cs.onSurface.withOpacity(0.35),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            monthSelectable ? '이 달 전체 보기' : '결정된 내역 없음',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: monthSelectable
                                  ? cs.primary
                                  : cs.onSurface.withOpacity(0.35),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () {
                    setState(() {
                      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month + 1, 1);
                    });
                  },
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
            const SizedBox(height: 12),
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
            const SizedBox(height: 8),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: cells.length,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7,
                mainAxisSpacing: 2,
                crossAxisSpacing: 2,
                childAspectRatio: 1.1,
              ),
              itemBuilder: (context, i) {
                final day = cells[i];
                if (day == null) return const SizedBox.shrink();
                final selectable = _isSelectable(day);
                final selected = _selected != null && _sameDay(day, _selected!);
                final count = _countOf(day);

                final fg = selectable
                    ? (selected ? cs.onPrimary : cs.onSurface)
                    : cs.onSurface.withOpacity(0.3);
                final bg = selected ? cs.primary : Colors.transparent;
                final border = (_sameDay(day, DateTime.now()) && !selected)
                    ? BorderSide(color: cs.primary, width: 1.5)
                    : null;

                return InkWell(
                  borderRadius: BorderRadius.circular(4),
                  onTap: selectable ? () => _onTapDay(day) : null,
                  child: Container(
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(4),
                      border: border == null ? null : Border.fromBorderSide(border),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${day.day}',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 13,
                            height: 1.0,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 2),
                        if (count > 0)
                          Text(
                            '+$count',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              height: 1.0,
                              color: selected
                                  ? cs.onPrimary.withOpacity(0.9)
                                  : cs.primary,
                            ),
                          )
                        else
                          const SizedBox(height: 10),
                      ],
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: cs.primary,
                    foregroundColor: cs.onPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                  ),
                  onPressed: _selected == null
                      ? null
                      : () => Navigator.pop(context, _CalendarPickResult.day(_selected!)),
                  child: const Text('적용', style: TextStyle(fontWeight: FontWeight.bold)),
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
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}
