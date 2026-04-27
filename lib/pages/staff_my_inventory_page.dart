import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/firestore_compat.dart';
import '../utils/inventory_history_helper.dart';

enum _MyInventoryDateFilter { all, today, last7Days, last30Days }

class StaffMyInventoryPage extends StatefulWidget {
  const StaffMyInventoryPage({super.key});

  @override
  State<StaffMyInventoryPage> createState() => _StaffMyInventoryPageState();
}

class _StaffMyInventoryPageState extends State<StaffMyInventoryPage> {
  final TextEditingController _searchC = TextEditingController();

  String _query = '';
  String _selectedMaterial = '전체';
  String _selectedStatus = '전체';
  _MyInventoryDateFilter _selectedDateFilter = _MyInventoryDateFilter.all;

  final Set<String> _statusUpdatingIds = <String>{};
  final ScrollController _desktopHorizontalC = ScrollController();
  bool _printing = false;

  @override
  void initState() {
    super.initState();
    _searchC.addListener(() {
      final next = _searchC.text.trim();
      if (_query != next && mounted) {
        setState(() => _query = next);
      }
    });
  }

  @override
  void dispose() {
    _desktopHorizontalC.dispose();
    _searchC.dispose();
    super.dispose();
  }

  String _staffIdFromUserDoc(Map<String, dynamic> u, String uid, String email) {
    final direct = (u['staffId'] ?? u['name'] ?? '').toString().trim();
    if (direct.isNotEmpty) return direct;

    if (email.isNotEmpty) {
      final at = email.indexOf('@');
      final id = at > 0 ? email.substring(0, at) : email;
      if (id.isNotEmpty) return id;
    }

    return uid.length > 6 ? 'STAFF_${uid.substring(0, 6)}' : 'STAFF_$uid';
  }

  bool _matchesMyInventory(
      Map<String, dynamic> data, {
        required String uid,
        required String staffId,
      }) {
    final ownerUid = (data['stockOwnerUid'] ?? '').toString().trim();
    final ownerLabel = (data['stockOwnerLabel'] ??
        data['stockTypeLabel'] ??
        data['holder'] ??
        data['location'] ??
        '')
        .toString()
        .trim();

    if (ownerUid.isNotEmpty) {
      return ownerUid == uid;
    }
    return ownerLabel == staffId;
  }

  String _pickStr(
      Map<String, dynamic> data,
      List<String> keys, {
        String fallback = '',
      }) {
    for (final key in keys) {
      final raw = data[key];
      if (raw == null) continue;
      final text = raw.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return fallback;
  }

  DateTime _toDt(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  double _readWeightG(Map<String, dynamic> data) {
    final candidates = <dynamic>[data['weightG'], data['weight']];
    for (final value in candidates) {
      if (value is num) return value.toDouble();
      final text = value?.toString().trim() ?? '';
      if (text.isEmpty) continue;
      final parsed = double.tryParse(text.replaceAll(RegExp(r'[^0-9\.]'), ''));
      if (parsed != null) return parsed;
    }
    return 0;
  }

  String _formatWeight(double g) {
    if (g <= 0) return '-';
    final fixed = g.toStringAsFixed(3);
    return fixed.replaceFirst(RegExp(r'\.?0+$'), '');
  }

  String _normalizeStatus(Map<String, dynamic> data) {
    final raw = (data['status'] ?? '').toString().trim().toLowerCase();
    if (raw.contains('return') || raw.contains('반납')) return '반납중';
    if (raw.contains('out') || raw.contains('loan') || raw.contains('holding')) {
      return '보유중';
    }
    if (raw == 'in_stock') return '보유중';
    return '보유중';
  }

  String _statusValueForSave(String status) {
    return normalizeInventoryRawStatus(status) == '반납중' ? '반납중' : '보유중';
  }

  Future<String> _currentActorLabel() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return '알 수 없음';

    try {
      final snap = await FirebaseFirestore.instance.collection('users').doc(user.uid).get();
      final data = snap.data() ?? <String, dynamic>{};
      final staffId = (data['staffId'] ?? '').toString().trim();
      if (staffId.isNotEmpty) return staffId;
      final name = (data['name'] ?? '').toString().trim();
      if (name.isNotEmpty) return name;
      final email = (data['email'] ?? user.email ?? '').toString().trim();
      if (email.isNotEmpty) return trimInventoryActorLabel(email);
    } catch (_) {}

    return trimInventoryActorLabel(user.email ?? user.uid);
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  String _kDateTime(DateTime dt) {
    if (dt.millisecondsSinceEpoch == 0) return '-';
    return '${dt.year}-${_two(dt.month)}-${_two(dt.day)} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  String _dateFilterLabel(_MyInventoryDateFilter value) {
    switch (value) {
      case _MyInventoryDateFilter.all:
        return '등록일 전체';
      case _MyInventoryDateFilter.today:
        return '오늘 등록';
      case _MyInventoryDateFilter.last7Days:
        return '최근 7일';
      case _MyInventoryDateFilter.last30Days:
        return '최근 30일';
    }
  }

  bool _matchesDateFilter(DateTime date) {
    if (_selectedDateFilter == _MyInventoryDateFilter.all) return true;
    if (date.millisecondsSinceEpoch == 0) return false;

    final now = DateTime.now();
    final todayStart = DateTime(now.year, now.month, now.day);

    switch (_selectedDateFilter) {
      case _MyInventoryDateFilter.all:
        return true;
      case _MyInventoryDateFilter.today:
        final nextDay = todayStart.add(const Duration(days: 1));
        return !date.isBefore(todayStart) && date.isBefore(nextDay);
      case _MyInventoryDateFilter.last7Days:
        final start = todayStart.subtract(const Duration(days: 6));
        return !date.isBefore(start);
      case _MyInventoryDateFilter.last30Days:
        final start = todayStart.subtract(const Duration(days: 29));
        return !date.isBefore(start);
    }
  }

  List<_MyInventoryRow> _buildRows(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs, {
        required String uid,
        required String staffId,
      }) {
    final rows = <_MyInventoryRow>[];

    for (final doc in docs) {
      final data = doc.data();
      if (!_matchesMyInventory(data, uid: uid, staffId: staffId)) continue;

      final code = _pickStr(
        data,
        ['code', 'productCode', 'itemCode', 'sku'],
        fallback: doc.id,
      );
      final category = _pickStr(data, ['category', 'classification'], fallback: '-');
      final material = _pickStr(data, ['material'], fallback: '-');
      final color = _pickStr(data, ['color'], fallback: '-');
      final size = _pickStr(data, ['size'], fallback: '-');
      final weightG = _readWeightG(data);
      final registeredAt = _toDt(
        data['registeredAt'] ?? data['createdAt'] ?? data['updatedAt'],
      );
      final status = _normalizeStatus(data);
      final location = _pickStr(
        data,
        ['stockOwnerLabel', 'stockTypeLabel', 'location', 'holder'],
        fallback: staffId,
      );
      final name = _pickStr(data, ['productName', 'name', 'title']);
      final imageUrl = _pickStr(data, ['imageUrl', 'photoUrl', 'thumbnailUrl']);
      final statusChangedAt = _toDt(
        data['statusUpdatedAt'] ??
            data['lastStatusChangedAt'] ??
            data['updatedAt'] ??
            data['registeredAt'] ??
            data['createdAt'],
      );

      rows.add(
        _MyInventoryRow(
          docId: doc.id,
          code: code,
          name: name,
          category: category,
          material: material,
          color: color,
          size: size,
          weightG: weightG,
          registeredAt: registeredAt,
          status: status,
          location: location,
          statusChangedAt: statusChangedAt,
          imageUrl: imageUrl,
        ),
      );
    }

    final q = _query.trim().toLowerCase();
    final filtered = rows.where((row) {
      final matchesQuery =
          q.isEmpty ||
              row.code.toLowerCase().contains(q) ||
              row.name.toLowerCase().contains(q) ||
              row.category.toLowerCase().contains(q) ||
              row.material.toLowerCase().contains(q);

      final matchesMaterial =
          _selectedMaterial == '전체' || row.material == _selectedMaterial;
      final matchesStatus = _selectedStatus == '전체' || row.status == _selectedStatus;
      final matchesDate = _matchesDateFilter(row.registeredAt);

      return matchesQuery && matchesMaterial && matchesStatus && matchesDate;
    }).toList();

    filtered.sort((a, b) {
      final byDate = b.registeredAt.compareTo(a.registeredAt);
      if (byDate != 0) return byDate;
      return a.code.toLowerCase().compareTo(b.code.toLowerCase());
    });

    return filtered;
  }


  String _printText(String value) {
    final trimmed = value.trim();
    return trimmed.isEmpty ? '-' : trimmed;
  }

  String _printStatus(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '-';
    return trimmed;
  }

  String _printDateOnly(DateTime dt) {
    if (dt.millisecondsSinceEpoch == 0) return '-';
    return '${dt.year.toString().substring(2)}-${_two(dt.month)}-${_two(dt.day)}';
  }

  String _printIssuedDate(DateTime dt) {
    return '출력일: ${dt.year}년 ${dt.month}월 ${dt.day}일';
  }

  Future<Uint8List> _buildPrintPdf(
      List<_MyInventoryRow> rows,
      String staffId,
      PdfPageFormat pageFormat,
      ) async {
    final pdf = pw.Document();
    final generatedAt = DateTime.now();
    final regularFont = await PdfGoogleFonts.notoSansKRRegular();
    final boldFont = await PdfGoogleFonts.notoSansKRBold();

    pdf.addPage(
      pw.MultiPage(
        pageFormat: pageFormat,
        margin: const pw.EdgeInsets.fromLTRB(24, 20, 24, 24),
        theme: pw.ThemeData.withFont(
          base: regularFont,
          bold: boldFont,
        ),
        build: (context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                '${staffId.trim().isEmpty ? '내' : staffId} 재고',
                style: pw.TextStyle(font: boldFont, fontSize: 20),
              ),
              pw.Text(
                _printIssuedDate(generatedAt),
                style: pw.TextStyle(font: regularFont, fontSize: 10),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Table(
            border: pw.TableBorder.all(color: PdfColors.grey500, width: 0.5),
            columnWidths: {
              0: const pw.FixedColumnWidth(42),
              1: const pw.FixedColumnWidth(88),
              2: const pw.FixedColumnWidth(84),
              3: const pw.FixedColumnWidth(56),
              4: const pw.FixedColumnWidth(52),
              5: const pw.FixedColumnWidth(56),
              6: const pw.FixedColumnWidth(58),
              7: const pw.FixedColumnWidth(82),
              8: const pw.FixedColumnWidth(54),
              9: const pw.FixedColumnWidth(56),
            },
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: PdfColors.grey300),
                children: [
                  '번호',
                  '품번',
                  '분류',
                  '재질',
                  '색상',
                  '사이즈',
                  '중량',
                  '보유 위치',
                  '등록일',
                  '상태',
                ]
                    .map(
                      (header) => pw.Container(
                    padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 7),
                    alignment: pw.Alignment.center,
                    child: pw.Text(
                      header,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(font: boldFont, fontSize: 9),
                    ),
                  ),
                )
                    .toList(),
              ),
              for (int i = 0; i < rows.length; i++)
                pw.TableRow(
                  children: [
                    '${i + 1}',
                    _printText(rows[i].code),
                    _printText(rows[i].category),
                    _printText(rows[i].material),
                    _printText(rows[i].color),
                    _printText(rows[i].size),
                    rows[i].weightG > 0 ? '${_formatWeight(rows[i].weightG)}g' : '-',
                    _printText(rows[i].location),
                    _printDateOnly(rows[i].registeredAt),
                    _printStatus(rows[i].status),
                  ]
                      .map(
                        (cell) => pw.Container(
                      padding: const pw.EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                      alignment: pw.Alignment.centerLeft,
                      child: pw.Text(
                        cell,
                        style: pw.TextStyle(font: regularFont, fontSize: 8.5),
                      ),
                    ),
                  )
                      .toList(),
                ),
            ],
          ),
        ],
      ),
    );

    return pdf.save();
  }

  Future<void> _openPrintPreview(List<_MyInventoryRow> rows, String staffId) async {
    if (_printing) return;
    if (rows.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('인쇄할 재고가 없습니다.')));
      return;
    }

    setState(() => _printing = true);
    try {
      await showDialog<void>(
        context: context,
        builder: (ctx) {
          final size = MediaQuery.of(ctx).size;
          final inset = size.width < 600
              ? const EdgeInsets.symmetric(horizontal: 8, vertical: 12)
              : const EdgeInsets.all(20);
          final dialogWidth = math.min(size.width - inset.horizontal, 1200.0);
          final dialogHeight = math.min(size.height - inset.vertical, 820.0);
          final cs = Theme.of(ctx).colorScheme;

          return Dialog(
            insetPadding: inset,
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
                      border: Border(
                        bottom: BorderSide(color: cs.outlineVariant),
                      ),
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: '뒤로가기',
                          onPressed: () => Navigator.pop(ctx),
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
                          onPressed: () => Navigator.pop(ctx),
                          icon: const Icon(Icons.close),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: PdfPreview(
                      build: (format) => _buildPrintPdf(rows, staffId, format),
                      initialPageFormat: PdfPageFormat.a4,
                      canChangePageFormat: false,
                      canChangeOrientation: true,
                      canDebug: false,
                      allowSharing: false,
                      pdfPreviewPageDecoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withOpacity(0.25),
                      ),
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
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('인쇄 미리보기 실패: $e')));
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _updateStatus(_MyInventoryRow row, String nextStatus) async {
    if (_statusUpdatingIds.contains(row.docId)) return;
    if (row.status == nextStatus) return;

    setState(() => _statusUpdatingIds.add(row.docId));
    try {
      final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final actorLabel = await _currentActorLabel();
      final nextRawStatus = _statusValueForSave(nextStatus);
      final payload = <String, dynamic>{
        'status': nextRawStatus,
        'statusUpdatedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'lastStatusChangedByUid': actorUid,
        'lastStatusChangedByLabel': trimInventoryActorLabel(actorLabel),
        'statusHistory': FieldValue.arrayUnion([
          buildInventoryStatusHistoryEntry(
            status: nextStatus,
            actorUid: actorUid,
            actorLabel: actorLabel,
          ),
        ]),
        'editHistory': FieldValue.arrayUnion([
          {
            'editedAt': Timestamp.now(),
            'editedByUid': actorUid,
            'editedByLabel': trimInventoryActorLabel(actorLabel),
            'changes': [
              {
                'field': 'status',
                'from': row.status,
                'to': nextStatus,
              }
            ],
          }
        ]),
      };

      if (nextRawStatus == '반납중') {
        payload['returnRequestedAt'] = FieldValue.serverTimestamp();
        payload['returnRequestedByUid'] = actorUid;
        payload['returnRequestedByLabel'] = trimInventoryActorLabel(actorLabel);
      } else {
        payload['returnRequestedAt'] = FieldValue.delete();
        payload['returnRequestedByUid'] = FieldValue.delete();
        payload['returnRequestedByLabel'] = FieldValue.delete();
      }

      await FirebaseFirestore.instance
          .collection('inventory_items')
          .doc(row.docId)
          .set(payload, SetOptions(merge: true));

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('${row.code} 상태를 $nextStatus(으)로 변경했습니다.')),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              e.toString().contains('permission-denied')
                  ? '상태 변경 권한이 없습니다. Firestore 규칙 또는 현재 재고 보유자를 확인해 주세요.'
                  : '상태 변경 실패: $e',
            ),
          ),
        );
    } finally {
      if (mounted) setState(() => _statusUpdatingIds.remove(row.docId));
    }
  }

  InputDecoration _deco(
      BuildContext context,
      String hint, {
        Widget? prefixIcon,
        Widget? suffixIcon,
      }) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      hintText: hint,
      prefixIcon: prefixIcon,
      suffixIcon: suffixIcon,
      isDense: true,
      filled: true,
      fillColor: cs.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
        borderSide: BorderSide(color: cs.primary, width: 1.5),
      ),
    );
  }

  Widget _buildFilterDropdown<T>({
    required BuildContext context,
    required T value,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
  }) {
    return DropdownButtonFormField<T>(
      value: value,
      decoration: _deco(context, ''),
      isExpanded: true,
      items: items,
      onChanged: onChanged,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );
  }

  Widget _buildHeaderCell(
      String text, {
        required double width,
        Alignment alignment = Alignment.centerLeft,
      }) {
    return Container(
      width: width,
      height: 54,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      alignment: alignment,
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5),
      ),
    );
  }

  Widget _buildBodyCell(
      String text, {
        required double width,
        Alignment alignment = Alignment.centerLeft,
        Color? color,
        FontWeight fontWeight = FontWeight.w600,
        Widget? child,
      }) {
    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      alignment: alignment,
      child: child ??
          Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: fontWeight,
              color: color,
              height: 1.2,
            ),
          ),
    );
  }

  Widget _buildNumberCell(
      _MyInventoryRow row,
      int index, {
        required double width,
      }) {
    final label = row.statusChangedAt.millisecondsSinceEpoch == 0
        ? '상태 조정 시간이 없습니다.'
        : '상태 조정 시간: ${_kDateTime(row.statusChangedAt)}';

    return _buildBodyCell(
      '${index + 1}',
      width: width,
      fontWeight: FontWeight.w800,
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 250),
        child: const Align(
          alignment: Alignment.centerLeft,
          child: SizedBox.expand(
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '',
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildNumberCellText(
      _MyInventoryRow row,
      int index, {
        required double width,
      }) {
    final label = row.statusChangedAt.millisecondsSinceEpoch == 0
        ? '상태 조정 시간이 없습니다.'
        : '상태 조정 시간: ${_kDateTime(row.statusChangedAt)}';

    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      alignment: Alignment.centerLeft,
      child: Tooltip(
        message: label,
        waitDuration: const Duration(milliseconds: 250),
        child: Text(
          '${index + 1}',
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
            height: 1.2,
          ),
        ),
      ),
    );
  }

  Widget _buildStatusMenuCell(
      BuildContext context,
      _MyInventoryRow row, {
        required double width,
      }) {
    final cs = Theme.of(context).colorScheme;
    final isHolding = row.status == '보유중';
    final bg = isHolding
        ? cs.primaryContainer.withOpacity(0.72)
        : cs.errorContainer.withOpacity(0.72);
    final fg = isHolding ? cs.onPrimaryContainer : cs.onErrorContainer;
    final loading = _statusUpdatingIds.contains(row.docId);

    return Container(
      width: width,
      constraints: const BoxConstraints(minHeight: 58),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      alignment: Alignment.centerLeft,
      child: loading
          ? SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2.2,
          valueColor: AlwaysStoppedAnimation<Color>(cs.primary),
        ),
      )
          : PopupMenuButton<String>(
        tooltip: '상태 변경',
        onSelected: (value) => _updateStatus(row, value),
        itemBuilder: (_) => const [
          PopupMenuItem<String>(
            value: '보유중',
            child: Text('보유중'),
          ),
          PopupMenuItem<String>(
            value: '반납중',
            child: Text('반납중'),
          ),
        ],
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                row.status,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: fg,
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.arrow_drop_down, size: 18, color: fg),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isCompact = MediaQuery.of(context).size.width < 980;
    final user = FirebaseAuth.instance.currentUser;

    if (user == null) {
      return const Scaffold(
        body: Center(child: Text('로그인이 필요합니다.')),
      );
    }

    final userRef = FirebaseFirestore.instance.collection('users').doc(user.uid);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text(
          '내 재고',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        centerTitle: false,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
        ),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: safeDocSnapshots(userRef),
        builder: (context, userSnap) {
          final userData = userSnap.data?.data() ?? <String, dynamic>{};
          final staffId = _staffIdFromUserDoc(
            userData,
            user.uid,
            (userData['email'] ?? user.email ?? '').toString(),
          );

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: safeQuerySnapshots(
              FirebaseFirestore.instance.collection('inventory_items'),
            ),
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(child: Text('불러오기 실패: ${snap.error}'));
              }
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final rows = _buildRows(
                snap.data!.docs,
                uid: user.uid,
                staffId: staffId,
              );

              final allRows = <_MyInventoryRow>[];
              for (final doc in snap.data!.docs) {
                final data = doc.data();
                if (!_matchesMyInventory(data, uid: user.uid, staffId: staffId)) continue;
                allRows.add(
                  _MyInventoryRow(
                    docId: doc.id,
                    code: _pickStr(
                      data,
                      ['code', 'productCode', 'itemCode', 'sku'],
                      fallback: doc.id,
                    ),
                    name: _pickStr(data, ['productName', 'name', 'title']),
                    category: _pickStr(data, ['category', 'classification'], fallback: '-'),
                    material: _pickStr(data, ['material'], fallback: '-'),
                    color: _pickStr(data, ['color'], fallback: '-'),
                    size: _pickStr(data, ['size'], fallback: '-'),
                    weightG: _readWeightG(data),
                    registeredAt: _toDt(
                      data['registeredAt'] ?? data['createdAt'] ?? data['updatedAt'],
                    ),
                    status: _normalizeStatus(data),
                    location: _pickStr(
                      data,
                      ['stockOwnerLabel', 'stockTypeLabel', 'location', 'holder'],
                      fallback: staffId,
                    ),
                    statusChangedAt: _toDt(
                      data['statusUpdatedAt'] ??
                          data['lastStatusChangedAt'] ??
                          data['updatedAt'] ??
                          data['registeredAt'] ??
                          data['createdAt'],
                    ),
                    imageUrl: _pickStr(data, ['imageUrl', 'photoUrl', 'thumbnailUrl']),
                  ),
                );
              }

              final materialOptions = <String>{'전체'}
                ..addAll(
                  allRows
                      .map((e) => e.material.trim())
                      .where((e) => e.isNotEmpty && e != '-'),
                );
              final materialList = materialOptions.toList()
                ..sort((a, b) {
                  if (a == '전체') return -1;
                  if (b == '전체') return 1;
                  return a.toLowerCase().compareTo(b.toLowerCase());
                });

              return Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1360),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                        child: Column(
                          children: [
                            isCompact
                                ? Column(
                              children: [
                                TextField(
                                  controller: _searchC,
                                  decoration: _deco(
                                    context,
                                    '품번 / 상품명 / 재질 검색',
                                    prefixIcon: const Icon(Icons.search, size: 18),
                                    suffixIcon: _query.isEmpty
                                        ? null
                                        : IconButton(
                                      icon: const Icon(Icons.close, size: 18),
                                      onPressed: () {
                                        _searchC.clear();
                                        setState(() => _query = '');
                                      },
                                    ),
                                  ),
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Row(
                                  children: [
                                    Expanded(
                                      child: _buildFilterDropdown<String>(
                                        context: context,
                                        value: _selectedMaterial,
                                        items: materialList
                                            .map(
                                              (e) => DropdownMenuItem<String>(
                                            value: e,
                                            child: Text(e == '전체' ? '재질 전체' : e),
                                          ),
                                        )
                                            .toList(),
                                        onChanged: (v) {
                                          if (v == null) return;
                                          setState(() => _selectedMaterial = v);
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: _buildFilterDropdown<_MyInventoryDateFilter>(
                                        context: context,
                                        value: _selectedDateFilter,
                                        items: _MyInventoryDateFilter.values
                                            .map(
                                              (e) => DropdownMenuItem<_MyInventoryDateFilter>(
                                            value: e,
                                            child: Text(_dateFilterLabel(e)),
                                          ),
                                        )
                                            .toList(),
                                        onChanged: (v) {
                                          if (v == null) return;
                                          setState(() => _selectedDateFilter = v);
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                _buildFilterDropdown<String>(
                                  context: context,
                                  value: _selectedStatus,
                                  items: const [
                                    DropdownMenuItem<String>(
                                      value: '전체',
                                      child: Text('상태 전체'),
                                    ),
                                    DropdownMenuItem<String>(
                                      value: '보유중',
                                      child: Text('보유중'),
                                    ),
                                    DropdownMenuItem<String>(
                                      value: '반납중',
                                      child: Text('반납중'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v == null) return;
                                    setState(() => _selectedStatus = v);
                                  },
                                ),
                              ],
                            )
                                : Row(
                              children: [
                                Expanded(
                                  flex: 7,
                                  child: TextField(
                                    controller: _searchC,
                                    decoration: _deco(
                                      context,
                                      '품번 / 상품명 / 재질 검색',
                                      prefixIcon: const Icon(Icons.search, size: 18),
                                      suffixIcon: _query.isEmpty
                                          ? null
                                          : IconButton(
                                        icon: const Icon(Icons.close, size: 18),
                                        onPressed: () {
                                          _searchC.clear();
                                          setState(() => _query = '');
                                        },
                                      ),
                                    ),
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 155,
                                  child: _buildFilterDropdown<String>(
                                    context: context,
                                    value: _selectedMaterial,
                                    items: materialList
                                        .map(
                                          (e) => DropdownMenuItem<String>(
                                        value: e,
                                        child: Text(e == '전체' ? '재질 전체' : e),
                                      ),
                                    )
                                        .toList(),
                                    onChanged: (v) {
                                      if (v == null) return;
                                      setState(() => _selectedMaterial = v);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 155,
                                  child: _buildFilterDropdown<_MyInventoryDateFilter>(
                                    context: context,
                                    value: _selectedDateFilter,
                                    items: _MyInventoryDateFilter.values
                                        .map(
                                          (e) => DropdownMenuItem<_MyInventoryDateFilter>(
                                        value: e,
                                        child: Text(_dateFilterLabel(e)),
                                      ),
                                    )
                                        .toList(),
                                    onChanged: (v) {
                                      if (v == null) return;
                                      setState(() => _selectedDateFilter = v);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 140,
                                  child: _buildFilterDropdown<String>(
                                    context: context,
                                    value: _selectedStatus,
                                    items: const [
                                      DropdownMenuItem<String>(
                                        value: '전체',
                                        child: Text('상태 전체'),
                                      ),
                                      DropdownMenuItem<String>(
                                        value: '보유중',
                                        child: Text('보유중'),
                                      ),
                                      DropdownMenuItem<String>(
                                        value: '반납중',
                                        child: Text('반납중'),
                                      ),
                                    ],
                                    onChanged: (v) {
                                      if (v == null) return;
                                      setState(() => _selectedStatus = v);
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                              decoration: BoxDecoration(
                                color: cs.surface,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: cs.outlineVariant),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '조회 결과 ${rows.length}건',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                  OutlinedButton.icon(
                                    onPressed: _printing ? null : () => _openPrintPreview(rows, staffId),
                                    style: OutlinedButton.styleFrom(
                                      minimumSize: const Size(0, 36),
                                      padding: const EdgeInsets.symmetric(horizontal: 12),
                                      foregroundColor: cs.onSurface,
                                      side: BorderSide(color: cs.outlineVariant),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                    ),
                                    icon: _printing
                                        ? const SizedBox(
                                      width: 14,
                                      height: 14,
                                      child: CircularProgressIndicator(strokeWidth: 2),
                                    )
                                        : const Icon(Icons.print_outlined, size: 16),
                                    label: Text(
                                      _printing ? '미리보기 여는 중' : '인쇄 / 미리보기',
                                      style: const TextStyle(fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Text(
                                    '상태 변경 가능',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      fontSize: 12,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: rows.isEmpty
                            ? Center(
                          child: Text(
                            '현재 조건에 맞는 재고가 없습니다.',
                            style: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        )
                            : Padding(
                          padding: const EdgeInsets.all(14),
                          child: Container(
                            decoration: BoxDecoration(
                              color: cs.surface,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: cs.outlineVariant),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final rawWidth = constraints.maxWidth.isFinite
                                    ? constraints.maxWidth
                                    : 1100.0;
                                const minWidth = 1040.0;
                                final tableWidth = math.max(rawWidth, minWidth);

                                const units = <double>[0.65, 1.45, 1.1, 0.8, 0.8, 0.85, 0.85, 1.35, 1.05];
                                final totalUnits = units.fold<double>(0, (a, b) => a + b);
                                double w(double unit) => tableWidth * (unit / totalUnits);

                                final numberWidth = w(units[0]);
                                final codeWidth = w(units[1]);
                                final categoryWidth = w(units[2]);
                                final materialWidth = w(units[3]);
                                final colorWidth = w(units[4]);
                                final sizeWidth = w(units[5]);
                                final weightWidth = w(units[6]);
                                final dateWidth = w(units[7]);
                                final statusWidth = w(units[8]);
                                const headerHeight = 54.0;

                                return RepaintBoundary(
                                  child: Scrollbar(
                                    controller: _desktopHorizontalC,
                                    thumbVisibility: tableWidth > rawWidth,
                                    trackVisibility: tableWidth > rawWidth,
                                    notificationPredicate: (notification) => notification.depth == 1,
                                    child: SingleChildScrollView(
                                      controller: _desktopHorizontalC,
                                      scrollDirection: Axis.horizontal,
                                      physics: const ClampingScrollPhysics(),
                                      child: SizedBox(
                                        width: tableWidth,
                                        child: Column(
                                          children: [
                                            Container(
                                              height: headerHeight,
                                              decoration: BoxDecoration(
                                                color: cs.surfaceContainerHighest.withOpacity(0.32),
                                                borderRadius: const BorderRadius.vertical(
                                                  top: Radius.circular(8),
                                                ),
                                                border: Border(
                                                  bottom: BorderSide(color: cs.outlineVariant),
                                                ),
                                              ),
                                              child: Row(
                                                children: [
                                                  _buildHeaderCell('번호', width: numberWidth),
                                                  _buildHeaderCell('품번', width: codeWidth),
                                                  _buildHeaderCell('분류', width: categoryWidth),
                                                  _buildHeaderCell('재질', width: materialWidth),
                                                  _buildHeaderCell('색상', width: colorWidth),
                                                  _buildHeaderCell('사이즈', width: sizeWidth),
                                                  _buildHeaderCell('중량', width: weightWidth),
                                                  _buildHeaderCell('등록일', width: dateWidth),
                                                  _buildHeaderCell('상태', width: statusWidth),
                                                ],
                                              ),
                                            ),
                                            Expanded(
                                              child: RepaintBoundary(
                                                child: ListView.separated(
                                                  primary: true,
                                                  cacheExtent: 900,
                                                  itemCount: rows.length,
                                                  separatorBuilder: (_, __) => Divider(
                                                    height: 1,
                                                    thickness: 1,
                                                    color: cs.outlineVariant,
                                                  ),
                                                  itemBuilder: (context, index) {
                                                    final row = rows[index];
                                                    return Container(
                                                      width: tableWidth,
                                                      color: index.isEven
                                                          ? Colors.transparent
                                                          : cs.surfaceContainerHighest.withOpacity(0.10),
                                                      child: Row(
                                                        children: [
                                                          _buildNumberCellText(
                                                            row,
                                                            index,
                                                            width: numberWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            row.code,
                                                            width: codeWidth,
                                                            fontWeight: FontWeight.w800,
                                                            child: _HoverImageCodeCell(
                                                              code: row.code,
                                                              imageUrl: row.imageUrl,
                                                              width: codeWidth - 28,
                                                            ),
                                                          ),
                                                          _buildBodyCell(
                                                            row.category,
                                                            width: categoryWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            row.material,
                                                            width: materialWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            row.color,
                                                            width: colorWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            row.size,
                                                            width: sizeWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            _formatWeight(row.weightG),
                                                            width: weightWidth,
                                                          ),
                                                          _buildBodyCell(
                                                            _kDateTime(row.registeredAt),
                                                            width: dateWidth,
                                                          ),
                                                          _buildStatusMenuCell(
                                                            context,
                                                            row,
                                                            width: statusWidth,
                                                          ),
                                                        ],
                                                      ),
                                                    );
                                                  },
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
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
        },
      ),
    );
  }
}

class _MyInventoryRow {
  final String docId;
  final String code;
  final String name;
  final String category;
  final String material;
  final String color;
  final String size;
  final double weightG;
  final DateTime registeredAt;
  final String status;
  final String location;
  final DateTime statusChangedAt;
  final String imageUrl;

  const _MyInventoryRow({
    required this.docId,
    required this.code,
    required this.name,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.weightG,
    required this.registeredAt,
    required this.status,
    required this.location,
    required this.statusChangedAt,
    required this.imageUrl,
  });
}

class _HoverImageCodeCell extends StatefulWidget {
  final String code;
  final String imageUrl;
  final double width;

  const _HoverImageCodeCell({
    required this.code,
    required this.imageUrl,
    required this.width,
  });

  @override
  State<_HoverImageCodeCell> createState() => _HoverImageCodeCellState();
}

class _HoverImageCodeCellState extends State<_HoverImageCodeCell> {
  final LayerLink _layerLink = LayerLink();
  OverlayEntry? _entry;
  Timer? _showTimer;
  Timer? _hideTimer;
  bool _hoveringTarget = false;
  bool _hoveringOverlay = false;

  ImageProvider? get _imageProvider {
    final url = widget.imageUrl.trim();
    if (url.isEmpty) return null;
    return NetworkImage(url);
  }

  void _cancelTimers() {
    _showTimer?.cancel();
    _hideTimer?.cancel();
    _showTimer = null;
    _hideTimer = null;
  }

  void _scheduleShow() {
    _hideTimer?.cancel();
    if (_entry != null) return;
    if (_imageProvider == null) return;

    _showTimer?.cancel();
    _showTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted || !_hoveringTarget) return;
      _showPreview();
    });
  }

  void _scheduleHide() {
    _showTimer?.cancel();
    _hideTimer?.cancel();
    _hideTimer = Timer(const Duration(milliseconds: 140), () {
      if (!mounted) return;
      if (_hoveringTarget || _hoveringOverlay) return;
      _removePreview();
    });
  }

  Future<void> _showPreview() async {
    if (_entry != null) return;
    final provider = _imageProvider;
    if (provider == null) return;

    final overlay = Overlay.of(context);
    if (overlay == null) return;

    try {
      await precacheImage(provider, context);
    } catch (_) {}

    _entry = OverlayEntry(
      builder: (context) => Positioned.fill(
        child: IgnorePointer(
          ignoring: false,
          child: Stack(
            children: [
              CompositedTransformFollower(
                link: _layerLink,
                showWhenUnlinked: false,
                offset: const Offset(18, -8),
                child: MouseRegion(
                  opaque: false,
                  onEnter: (_) {
                    _hoveringOverlay = true;
                    _hideTimer?.cancel();
                  },
                  onExit: (_) {
                    _hoveringOverlay = false;
                    _scheduleHide();
                  },
                  child: Material(
                    elevation: 12,
                    borderRadius: BorderRadius.circular(10),
                    clipBehavior: Clip.antiAlias,
                    child: Container(
                      width: 240,
                      height: 240,
                      color: Colors.white,
                      alignment: Alignment.center,
                      child: Image(
                        image: provider,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                        filterQuality: FilterQuality.low,
                        frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                          if (wasSynchronouslyLoaded || frame != null) {
                            return child;
                          }
                          return const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        },
                        errorBuilder: (_, __, ___) => const Center(
                          child: Padding(
                            padding: EdgeInsets.all(12),
                            child: Text(
                              '이미지를 불러올 수 없습니다.',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    overlay.insert(_entry!);
  }

  void _removePreview() {
    _entry?.remove();
    _entry = null;
  }

  @override
  void dispose() {
    _cancelTimers();
    _removePreview();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = widget.imageUrl.trim().isNotEmpty;
    final textStyle = TextStyle(
      fontSize: 12.5,
      fontWeight: FontWeight.w800,
      height: 1.2,
      color: Theme.of(context).colorScheme.onSurface,
      decoration: hasImage ? TextDecoration.underline : TextDecoration.none,
      decorationThickness: 1.2,
    );

    return CompositedTransformTarget(
      link: _layerLink,
      child: MouseRegion(
        opaque: false,
        onEnter: (_) {
          _hoveringTarget = true;
          _scheduleShow();
        },
        onExit: (_) {
          _hoveringTarget = false;
          _scheduleHide();
        },
        child: SizedBox(
          width: widget.width,
          child: Text(
            widget.code,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: textStyle,
          ),
        ),
      ),
    );
  }
}
