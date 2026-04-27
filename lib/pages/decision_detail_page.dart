// lib/pages/decision_detail_page.dart
// ✅ 최종(Windows 크래시 방지): ref.snapshots() 제거 -> safeDocSnapshots 사용

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

import '../core/firestore_compat.dart'; // ✅ 추가
import '../utils/price_parser.dart';

class DecisionDetailPage extends StatefulWidget {
  final String decisionId;
  const DecisionDetailPage({super.key, required this.decisionId});

  @override
  State<DecisionDetailPage> createState() => _DecisionDetailPageState();
}

class _DecisionDetailPageState extends State<DecisionDetailPage> {
  String _formatKRW(int won) => '${formatWon(won.toDouble())}₩';
  int _i(dynamic v, [int fb = 0]) => v is num ? v.toInt() : fb;

  Future<Map<String, dynamic>?> _loadProduct(String productId) async {
    if (productId.trim().isEmpty) return null;
    try {
      final s = await FirebaseFirestore.instance.collection('products_public').doc(productId).get();
      return s.data();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    final ref = FirebaseFirestore.instance.collection('staff_decisions').doc(widget.decisionId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('결정 상세', style: TextStyle(fontWeight: FontWeight.w900)),
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        // ✅ FIX: snapshots() 제거
        stream: safeDocSnapshots(ref),
        builder: (context, snap) {
          if (snap.hasError) return Center(child: Text('에러: ${snap.error}'));
          if (!snap.hasData) return const Center(child: CircularProgressIndicator());
          if (!snap.data!.exists) return const Center(child: Text('문서가 없습니다.'));

          final data = snap.data!.data() ?? {};

          final productId = (data['productId'] ?? '').toString();
          final code = (data['productCode'] ?? '').toString();
          final setCode = (data['productSetCode'] ?? '').toString();

          final staffName = (data['staffId'] ?? data['staffEmail'] ?? data['staffUid'] ?? '').toString();

          final material = (data['material'] ?? '').toString();
          final color = (data['color'] ?? '').toString();
          final size = (data['size'] ?? '').toString();
          final feature = (data['feature'] ?? '').toString();

          final goldWon = _i(data['goldWonAtDecision'], 0);
          final silverWon = _i(data['silverWonAtDecision'], 0);
          final feeWon = _i(data['feeWonAtDecision'], 0);

          final decidedAt = data['decidedAt'];
          final decidedDt = decidedAt is Timestamp ? decidedAt.toDate() : null;

          final usedRateText = (material.toUpperCase() == '은')
              ? '은시세(당시): ${_formatKRW(silverWon)}'
              : '금시세(당시): ${_formatKRW(goldWon)}';

          final directImage = (data['productImageUrl'] ?? '').toString();

          return FutureBuilder<Map<String, dynamic>?>(
            future: _loadProduct(productId),
            builder: (context, psnap) {
              final p = psnap.data;
              final productImage = (p?['imageUrl'] ?? '').toString();
              final imageUrl = directImage.trim().isNotEmpty ? directImage : productImage;

              return SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: AspectRatio(
                        aspectRatio: 16 / 10,
                        child: _SmartImage(imageUrl, fit: BoxFit.cover),
                      ),
                    ),
                    const SizedBox(height: 14),

                    Text(
                      code.isEmpty ? '(품번 없음)' : code,
                      style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 22),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (setCode.trim().isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('세트번호: $setCode', style: const TextStyle(fontWeight: FontWeight.w800)),
                    ],
                    const SizedBox(height: 10),
                    Text('직원: $staffName', style: const TextStyle(fontWeight: FontWeight.w800)),
                    if (decidedDt != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        '결정일시: ${decidedDt.year}-${decidedDt.month.toString().padLeft(2, '0')}-${decidedDt.day.toString().padLeft(2, '0')} '
                            '${decidedDt.hour.toString().padLeft(2, '0')}:${decidedDt.minute.toString().padLeft(2, '0')}',
                        style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface.withOpacity(0.65)),
                      ),
                    ],
                    const SizedBox(height: 12),

                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        border: Border.all(color: Theme.of(context).dividerColor.withOpacity(0.8)),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(usedRateText, style: const TextStyle(fontWeight: FontWeight.w900)),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Icon(Icons.monetization_on_outlined, size: 18),
                              const SizedBox(width: 6),
                              Text('수수료: ${_formatKRW(feeWon)}', style: const TextStyle(fontWeight: FontWeight.w900)),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text('재질: $material', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('색상: $color', style: const TextStyle(fontWeight: FontWeight.w800)),
                          Text('사이즈: $size', style: const TextStyle(fontWeight: FontWeight.w800)),
                          const SizedBox(height: 10),
                          const Text('특징', style: TextStyle(fontWeight: FontWeight.w900)),
                          const SizedBox(height: 6),
                          Text(
                            feature.trim().isEmpty ? '(없음)' : feature.trim(),
                            style: const TextStyle(fontWeight: FontWeight.w700, height: 1.25),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _SmartImage extends StatefulWidget {
  final String rawUrl;
  final BoxFit fit;
  const _SmartImage(this.rawUrl, {this.fit = BoxFit.cover});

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

    return FutureBuilder<String?>(
      future: _future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return Container(
            color: cs.onSurface.withOpacity(0.04),
            child: Center(
              child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
            ),
          );
        }

        final url = snap.data;
        if (url == null || url.isEmpty) {
          return Container(
            color: cs.onSurface.withOpacity(0.04),
            child: Center(
              child: Text('No Image', style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface.withOpacity(0.55))),
            ),
          );
        }

        return Image.network(
          url,
          fit: widget.fit,
          errorBuilder: (_, __, ___) => Container(
            color: cs.onSurface.withOpacity(0.04),
            child: Center(
              child: Text('No Image', style: TextStyle(fontWeight: FontWeight.w800, color: cs.onSurface.withOpacity(0.55))),
            ),
          ),
        );
      },
    );
  }
}