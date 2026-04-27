import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../core/firestore_compat.dart';
import '../utils/grade_pricing_helper.dart';

class GradePricingInspectorPage extends StatefulWidget {
  const GradePricingInspectorPage({super.key});

  @override
  State<GradePricingInspectorPage> createState() => _GradePricingInspectorPageState();
}

class _GradePricingInspectorPageState extends State<GradePricingInspectorPage> {
  final TextEditingController _searchC = TextEditingController();
  String _query = '';
  bool _backfilling = false;

  @override
  void initState() {
    super.initState();
    _searchC.addListener(() {
      final next = _searchC.text.trim().toLowerCase();
      if (next != _query && mounted) {
        setState(() => _query = next);
      }
    });
  }

  @override
  void dispose() {
    _searchC.dispose();
    super.dispose();
  }

  bool _matchesQuery(Map<String, dynamic> data) {
    if (_query.isEmpty) return true;
    final code = (data['code'] ?? '').toString().toLowerCase();
    final setCode = (data['setCode'] ?? '').toString().toLowerCase();
    final brand = (data['brand'] ?? '').toString().toLowerCase();
    return code.contains(_query) || setCode.contains(_query) || brand.contains(_query);
  }

  Future<void> _runBackfill() async {
    if (_backfilling) return;
    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
        title: const Text('등급 가격 필드 보정', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        content: const Text(
          '기존 제품 문서의 누락된 등급 가격 필드를 products / products_public에 보정합니다.\n\n계속할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              elevation: 0,
            ),
            child: const Text('보정 시작', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _backfilling = true);
    try {
      final db = FirebaseFirestore.instance;
      final rateSnap = await db.collection('rates').doc('current').get();
      final rate = rateSnap.data() ?? <String, dynamic>{};
      final goldWon = intFromDynamic(rate['goldWon']);
      final silverWon = intFromDynamic(rate['silverWon']);
      final maxSilverWon = intFromDynamic(rate['maxSilverWon'], silverWon);

      final productSnaps = await db.collection('products').get();
      int updatedCount = 0;
      WriteBatch batch = db.batch();
      int writeOps = 0;

      Future<void> commitIfNeeded({bool force = false}) async {
        if (writeOps == 0) return;
        if (!force && writeOps < 300) return;
        await batch.commit();
        batch = db.batch();
        writeOps = 0;
      }

      for (final doc in productSnaps.docs) {
        final data = doc.data();
        if (!isGradeBackfillNeeded(data)) continue;

        final payload = buildGradeBackfillPayload(
          data,
          goldWon: goldWon,
          silverWon: silverWon,
          maxSilverWon: maxSilverWon,
        )
          ..['updatedAt'] = FieldValue.serverTimestamp();

        batch.set(doc.reference, payload, SetOptions(merge: true));
        batch.set(db.collection('products_public').doc(doc.id), payload, SetOptions(merge: true));
        writeOps += 2;
        updatedCount += 1;
        await commitIfNeeded();
      }

      await commitIfNeeded(force: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('등급 가격 필드 보정 완료: ${updatedCount}개 제품')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('보정 실패: $e')));
    } finally {
      if (mounted) setState(() => _backfilling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('등급 가격 점검', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: false,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
        ),
      ),
      body: Column(
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(bottom: BorderSide(color: cs.outlineVariant)),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxWidth < 760;
                final search = TextField(
                  controller: _searchC,
                  decoration: InputDecoration(
                    hintText: '품번 / 세트번호 / 브랜드 검색',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _query.isEmpty
                        ? null
                        : IconButton(
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () {
                        _searchC.clear();
                        setState(() => _query = '');
                      },
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: cs.surface,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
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
                  ),
                );

                final action = SizedBox(
                  height: 44,
                  child: FilledButton.icon(
                    onPressed: _backfilling ? null : _runBackfill,
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                      elevation: 0,
                    ),
                    icon: _backfilling
                        ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                        : const Icon(Icons.build_circle_outlined, size: 18),
                    label: Text(
                      _backfilling ? '보정 중...' : '누락된 등급 필드 보정',
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                );

                if (compact) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [search, const SizedBox(height: 12), action],
                  );
                }
                return Row(
                  children: [Expanded(child: search), const SizedBox(width: 12), action],
                );
              },
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: safeQuerySnapshots(
                FirebaseFirestore.instance.collection('products_public').orderBy('updatedAt', descending: true),
              ),
              builder: (context, snap) {
                if (!snap.hasData) return const Center(child: CircularProgressIndicator());
                final docs = snap.data!.docs.where((e) => _matchesQuery(e.data())).toList();
                if (docs.isEmpty) {
                  return const Center(child: Text('표시할 제품이 없습니다.'));
                }

                return ListView.separated(
                  padding: const EdgeInsets.all(16),
                  itemCount: docs.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, index) => _InspectorCard(doc: docs[index]),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _InspectorCard extends StatelessWidget {
  const _InspectorCard({required this.doc});

  final QueryDocumentSnapshot<Map<String, dynamic>> doc;

  Widget _cell(String text, {bool bold = false, TextAlign align = TextAlign.left}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Text(
        text,
        textAlign: align,
        style: TextStyle(fontSize: 12, fontWeight: bold ? FontWeight.bold : FontWeight.w600),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final data = doc.data();
    final code = (data['code'] ?? '').toString();
    final setCode = (data['setCode'] ?? '').toString();
    final imageUrl = (data['imageUrl'] ?? '').toString();
    final selectedIndex = selectedPricingGradeIndexFromData(data);
    final selectedLabel = (data['selectedPricingGradeLabel'] ?? '${selectedIndex + 1}등급').toString();
    final rows = normalizedPricingRowsFromData(data);
    final needsBackfill = isGradeBackfillNeeded(data);

    String gradeKey(int grade) => 'grade$grade';
    int priceFor(String field, int grade) => intFromDynamic((data[field] as Map?)?[gradeKey(grade)]);

    return Container(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: imageUrl.trim().isEmpty
                      ? Icon(Icons.image_not_supported_outlined, color: cs.onSurfaceVariant)
                      : Image.network(imageUrl, fit: BoxFit.contain),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            code.isEmpty ? '(품번 없음)' : code,
                            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                          ),
                          if (setCode.trim().isNotEmpty)
                            Text(
                              setCode,
                              style: TextStyle(fontWeight: FontWeight.bold, color: cs.primary),
                            ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: cs.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              '기본 $selectedLabel',
                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: cs.onPrimaryContainer),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              color: needsBackfill ? cs.errorContainer : cs.secondaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              needsBackfill ? '보정 필요' : '정상',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: needsBackfill ? cs.onErrorContainer : cs.onSecondaryContainer,
                              ),
                            ),
                          ),
                          Text(
                            '업데이트 ${formatTimestampShort(data['updatedAt'])}',
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '직원 등급 1/2/3에 따라 보여질 공임·마진·수수료·예상가를 한 번에 점검합니다.',
                        style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            decoration: BoxDecoration(
              border: Border.all(color: cs.outlineVariant),
              borderRadius: BorderRadius.circular(4),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Table(
                defaultColumnWidth: const IntrinsicColumnWidth(),
                border: TableBorder.all(color: cs.outlineVariant),
                children: [
                  TableRow(
                    decoration: BoxDecoration(color: cs.surfaceContainerHighest.withOpacity(0.35)),
                    children: [
                      _cell('등급', bold: true),
                      _cell('금 공임', bold: true),
                      _cell('금 마진', bold: true),
                      _cell('금 수수료', bold: true),
                      _cell('은 공임', bold: true),
                      _cell('은 마진', bold: true),
                      _cell('은 수수료', bold: true),
                      _cell('24K', bold: true),
                      _cell('18K', bold: true),
                      _cell('14K', bold: true),
                      _cell('10K', bold: true),
                      _cell('Silver', bold: true),
                    ],
                  ),
                  for (int grade = 1; grade <= 3; grade++)
                    TableRow(
                      decoration: BoxDecoration(
                        color: selectedIndex == grade - 1 ? cs.primaryContainer.withOpacity(0.18) : cs.surface,
                      ),
                      children: [
                        _cell('${grade}등급', bold: true),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['gold'] as Map)['laborWon']))),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['gold'] as Map)['marginWon']))),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['gold'] as Map)['feeWon']))),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['silver'] as Map)['laborWon']))),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['silver'] as Map)['marginWon']))),
                        _cell(formatWonKr(intFromDynamic((rows[grade - 1]['silver'] as Map)['feeWon']))),
                        _cell(formatWonKr(priceFor('expectedPrice24kWonByGrade', grade))),
                        _cell(formatWonKr(priceFor('expectedPrice18kWonByGrade', grade))),
                        _cell(formatWonKr(priceFor('expectedPrice14kWonByGrade', grade))),
                        _cell(formatWonKr(priceFor('expectedPrice10kWonByGrade', grade))),
                        _cell(formatWonKr(priceFor('expectedPriceSilverWonByGrade', grade))),
                      ],
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
