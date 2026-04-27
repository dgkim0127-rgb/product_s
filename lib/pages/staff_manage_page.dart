import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';

import '../core/firestore_compat.dart';
import 'inventory_admin_page.dart';
import 'staff_decisions_page.dart';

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

int _calcPayoutFromMargin(int marginWon, double percent) {
  if (marginWon <= 0) return 0;
  final p = _normalizeCommissionPercent(percent);
  return ((marginWon * p) / 100).round();
}

int _normalizeStaffPriceGrade(dynamic v) {
  final n = (v as num?)?.toInt() ?? int.tryParse(v?.toString() ?? '') ?? 1;
  if (n < 1) return 1;
  if (n > 3) return 3;
  return n;
}

String _staffPriceGradeLabel(int grade) => '${_normalizeStaffPriceGrade(grade)}등급';

class StaffManagePage extends StatefulWidget {
  const StaffManagePage({super.key});

  @override
  State<StaffManagePage> createState() => _StaffManagePageState();
}

class _StaffManagePageState extends State<StaffManagePage> {
  Query<Map<String, dynamic>> _staffQuery() {
    return FirebaseFirestore.instance
        .collection('users')
        .where('role', isEqualTo: 'staff');
  }

  String _staffIdFromUserDoc(Map<String, dynamic> u, String uid, String email) {
    final a = (u['staffId'] ?? u['name'] ?? '').toString().trim();
    if (a.isNotEmpty) return a;
    if (email.isNotEmpty) {
      final at = email.indexOf('@');
      final id = (at > 0) ? email.substring(0, at) : email;
      if (id.isNotEmpty) return id;
    }
    return uid.length > 6 ? 'STAFF_${uid.substring(0, 6)}' : 'STAFF_$uid';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isMobile = MediaQuery.of(context).size.width < 600;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text(
          '직원 관리',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
        ),
        centerTitle: false,
        titleSpacing: 16,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
        ),
        actions: [
          if (!isMobile) ...[
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                side: BorderSide(color: cs.outlineVariant),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.inventory_2_outlined, size: 18),
              label: const Text(
                '관리자 재고',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const InventoryAdminPage()),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 12),
                elevation: 0,
              ),
              icon: const Icon(Icons.analytics_outlined, size: 18),
              label: const Text(
                '수수료 대시보드',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
              onPressed: () => showDialog(
                context: context,
                builder: (_) => const _MonthlyFeeDashboardDialog(),
              ),
            ),
            const SizedBox(width: 16),
          ] else ...[
            IconButton(
              tooltip: '관리자 재고 관리',
              icon: const Icon(Icons.inventory_2_outlined, size: 22),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const InventoryAdminPage()),
              ),
            ),
            IconButton(
              tooltip: '직원 수수료 대시보드',
              icon: const Icon(Icons.analytics_outlined, size: 22),
              onPressed: () => showDialog(
                context: context,
                builder: (_) => const _MonthlyFeeDashboardDialog(),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ],
      ),
      body: StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
        stream: safeDocSnapshots(
          FirebaseFirestore.instance
              .collection('users')
              .doc(FirebaseAuth.instance.currentUser?.uid ?? '__none__'),
        ),
        builder: (context, actorSnap) {
          final actorData = actorSnap.data?.data() ?? <String, dynamic>{};
          final actorRole = (actorData['role'] ?? '').toString().trim();
          final actorIsFinalAdmin = actorRole == 'super_admin' ||
              actorData['isSuperAdmin'] == true ||
              actorData['isFinalAdmin'] == true;

          return StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
            stream: safeQuerySnapshots(_staffQuery()),
            builder: (context, snap) {
              if (snap.hasError) {
                return Center(child: Text('불러오기 실패: ${snap.error}'));
              }
              if (!snap.hasData) {
                return const Center(child: CircularProgressIndicator());
              }

              final docs = snap.data!.docs;
              if (docs.isEmpty) {
                return Center(
                  child: Text(
                    '등록된 직원이 없습니다.',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                );
              }

              return LayoutBuilder(
                builder: (context, c) {
                  final w = c.maxWidth;
                  final cross =
                  w >= 1500 ? 4 : (w >= 1100 ? 3 : (w >= 700 ? 2 : 1));
                  const spacing = 16.0;
                  const outer = 16.0;
                  final usableWidth =
                      w - (outer * 2) - (spacing * (cross - 1));
                  final cardWidth = usableWidth / cross;

                  return SingleChildScrollView(
                    padding: const EdgeInsets.all(outer),
                    child: Wrap(
                      spacing: spacing,
                      runSpacing: spacing,
                      children: List.generate(docs.length, (i) {
                        final u = docs[i].data();
                        final staffUid = docs[i].id;
                        final email = (u['email'] ?? '').toString();
                        final staffId = _staffIdFromUserDoc(u, staffUid, email);

                        return SizedBox(
                          width: cardWidth,
                          child: _StaffCardCompact(
                            staffUid: staffUid,
                            staffId: staffId,
                            canManageCommission: actorIsFinalAdmin,
                          ),
                        );
                      }),
                    ),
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

class _StaffCardCompact extends StatefulWidget {
  final String staffUid;
  final String staffId;
  final bool canManageCommission;

  const _StaffCardCompact({
    required this.staffUid,
    required this.staffId,
    required this.canManageCommission,
  });

  @override
  State<_StaffCardCompact> createState() => _StaffCardCompactState();
}

class _StaffCardCompactState extends State<_StaffCardCompact> {
  CollectionReference<Map<String, dynamic>> get _decisions =>
      FirebaseFirestore.instance.collection('staff_decisions');
  DocumentReference<Map<String, dynamic>> get _userDoc =>
      FirebaseFirestore.instance.collection('users').doc(widget.staffUid);
  CollectionReference<Map<String, dynamic>> get _inventoryItems =>
      FirebaseFirestore.instance.collection('inventory_items');

  String _two(int n) => n.toString().padLeft(2, '0');
  String _dayKey(DateTime dt) => '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
  String get _todayKey => _dayKey(DateTime.now());

  DateTime _toDt(dynamic v) {
    if (v is Timestamp) return v.toDate();
    if (v is DateTime) return v;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  String _kDateTimeAmPm(DateTime dt) {
    final am = dt.hour < 12;
    int h12 = dt.hour % 12;
    if (h12 == 0) h12 = 12;
    final hh = h12.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    final ap = am ? '오전' : '오후';
    return '${dt.year}-${_two(dt.month)}-${_two(dt.day)} $ap $hh:$mm';
  }

  List<Map<String, dynamic>> _commissionHistoryList(Map<String, dynamic> d) {
    final raw = d['commissionHistory'];
    if (raw is List) {
      return raw.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
    }
    return <Map<String, dynamic>>[];
  }

  Future<String> _currentActorLabel() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return '알 수 없음';

    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = snap.data() ?? <String, dynamic>{};

      final staffId = (data['staffId'] ?? '').toString().trim();
      if (staffId.isNotEmpty) return staffId;

      final name = (data['name'] ?? '').toString().trim();
      if (name.isNotEmpty) return name;

      final email = (data['email'] ?? user.email ?? '').toString().trim();
      if (email.isNotEmpty) {
        final at = email.indexOf('@');
        return at > 0 ? email.substring(0, at) : email;
      }

      return user.uid.length > 6 ? user.uid.substring(0, 6) : user.uid;
    } catch (_) {
      final email = (user.email ?? '').trim();
      if (email.isNotEmpty) {
        final at = email.indexOf('@');
        return at > 0 ? email.substring(0, at) : email;
      }
      return user.uid.length > 6 ? user.uid.substring(0, 6) : user.uid;
    }
  }

  String _historyActorLabel(Map<String, dynamic> h) {
    final label = (h['changedByLabel'] ??
        h['changedByName'] ??
        h['changedByStaffId'] ??
        '')
        .toString()
        .trim();
    if (label.isNotEmpty) return label;

    final uid = (h['changedByUid'] ?? '').toString().trim();
    if (uid.isNotEmpty) {
      return uid.length > 6 ? uid.substring(0, 6) : uid;
    }

    return '변경자 정보 없음';
  }

  bool get _canManageCommission => widget.canManageCommission;

  Future<bool> _guardCommissionChangeAccess() async {
    if (_canManageCommission) return true;
    if (!mounted) return false;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('수수료 변경은 최종 관리자만 가능합니다.')));
    return false;
  }

  Future<int> _countToday() async {
    try {
      final s = await _decisions.where('staffUid', isEqualTo: widget.staffUid).get();
      int n = 0;
      for (final d in s.docs) {
        final dayKey = (d.data()['dayKey'] ?? '').toString();
        if (dayKey == _todayKey) n++;
      }
      return n;
    } catch (_) {
      return 0;
    }
  }

  String _itemCodeFromData(String docId, Map<String, dynamic> data) {
    final code = (data['productCode'] ??
        data['code'] ??
        data['itemCode'] ??
        data['sku'] ??
        '')
        .toString()
        .trim();
    if (code.isNotEmpty) return code;
    return docId;
  }

  String _itemNameFromData(Map<String, dynamic> data) {
    return (data['productName'] ?? data['name'] ?? data['title'] ?? '')
        .toString()
        .trim();
  }

  bool _matchesStaffInventory(Map<String, dynamic> data) {
    final ownerUid = (data['stockOwnerUid'] ?? '').toString().trim();
    final ownerLabel =
    (data['stockOwnerLabel'] ?? data['stockTypeLabel'] ?? '').toString().trim();

    if (ownerUid.isNotEmpty) {
      return ownerUid == widget.staffUid;
    }
    return ownerLabel == widget.staffId;
  }

  String _inventoryCategoryLabel(Map<String, dynamic> data) {
    final label = (data['categoryLabel'] ?? '').toString().trim();
    if (label.isNotEmpty) return label;

    switch ((data['category'] ?? '').toString().trim().toLowerCase()) {
      case 'necklace':
        return '목걸이';
      case 'ring':
        return '반지';
      case 'bracelet':
        return '팔찌';
      case 'earring':
        return '귀걸이';
      case 'none':
        return '기타';
      default:
        return '-';
    }
  }

  double _inventoryWeightValue(Map<String, dynamic> data) {
    final raw = data['weight'];
    if (raw is num) return raw.toDouble();
    final text = raw?.toString().trim() ?? '';
    if (text.isEmpty) return 0;
    return double.tryParse(
      text.replaceAll('g', '').replaceAll('G', '').replaceAll('그램', '').trim(),
    ) ??
        0;
  }

  String _inventoryWeightLabel(Map<String, dynamic> data) {
    final weight = _inventoryWeightValue(data);
    if (weight <= 0) return '-';
    final fixed = weight.toStringAsFixed(3);
    final trimmed = fixed.contains('.')
        ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
        : fixed;
    return '${trimmed}g';
  }

  DateTime? _inventoryRegisteredAt(Map<String, dynamic> data) {
    final raw = data['registeredAt'] ?? data['createdAt'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  String _inventoryRegisteredDateLabel(Map<String, dynamic> data) {
    final dt = _inventoryRegisteredAt(data);
    if (dt == null) return '-';
    return '${_two(dt.year % 100)}-${_two(dt.month)}-${_two(dt.day)}';
  }

  String _trimActorLabel(String raw) {
    final value = raw.trim();
    if (value.isEmpty) return '-';
    final at = value.indexOf('@');
    if (at > 0) return value.substring(0, at);
    return value;
  }

  List<Map<String, dynamic>> _mapList(dynamic raw) {
    if (raw is! List) return const <Map<String, dynamic>>[];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  String _mapText(Map<String, dynamic> data, List<String> keys, {String fallback = ''}) {
    for (final key in keys) {
      final value = data[key];
      if (value == null) continue;
      final text = value.toString().trim();
      if (text.isNotEmpty) return text;
    }
    return fallback;
  }

  DateTime? _dateFromAny(dynamic raw) {
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return null;
  }

  DateTime? _mapDate(Map<String, dynamic> data, List<String> keys) {
    for (final key in keys) {
      final dt = _dateFromAny(data[key]);
      if (dt != null) return dt;
    }
    return null;
  }

  String _actorLabelFromMap(Map<String, dynamic> data) {
    final direct = _mapText(
      data,
      const [
        'changedByLabel',
        'editedByLabel',
        'registeredByLabel',
        'actorLabel',
        'changedByName',
        'editedByName',
        'registeredByName',
        'changedByEmail',
        'editedByEmail',
        'registeredByEmail',
        'lastEditedByLabel',
        'lastEditedByName',
      ],
    );
    if (direct.isNotEmpty) return _trimActorLabel(direct);

    final uid = _mapText(
      data,
      const [
        'changedByUid',
        'editedByUid',
        'registeredByUid',
        'actorUid',
        'lastEditedByUid',
      ],
    );
    if (uid.isNotEmpty) {
      return uid.length > 6 ? uid.substring(0, 6) : uid;
    }
    return '-';
  }

  bool _isReturningInventory(Map<String, dynamic> data) {
    final statusText = (data['status'] ?? '').toString().trim();
    if (statusText.contains('반납') && !statusText.contains('완료')) return true;

    if (data['returnPending'] == true || data['isReturning'] == true) return true;
    if (_dateFromAny(data['returnRequestedAt']) != null) return true;
    if (_dateFromAny(data['returningAt']) != null) return true;
    if (_dateFromAny(data['returnStartedAt']) != null) return true;

    final returnState = (data['returnStatus'] ?? '').toString().trim();
    if (returnState.contains('pending') || returnState.contains('requested')) return true;

    return false;
  }

  String _inventoryStatusLabel(Map<String, dynamic> data) {
    final status = (data['status'] ?? '').toString().trim();
    if (status == '반납 완료') return '반납 완료';
    if (_isReturningInventory(data)) return '반납중';
    if (status == '반납중') return '반납중';
    if (status == '보유중') return '보유중';
    return '보유중';
  }

  _InventorySendEvent? _findLastSendEventToStaff(Map<String, dynamic> data) {
    final transferHistory = _mapList(data['transferHistory']);
    for (final item in transferHistory.reversed) {
      final toUid = _mapText(item, const ['toUid', 'stockOwnerUidTo']);
      final toLabel = _mapText(item, const ['toLabel', 'stockOwnerLabelTo', 'toOwnerLabel']);
      if ((toUid.isNotEmpty && toUid == widget.staffUid) ||
          (toLabel.isNotEmpty && toLabel == widget.staffId)) {
        return _InventorySendEvent(
          actorLabel: _actorLabelFromMap(item),
          when: _mapDate(item, const ['changedAt', 'sentAt', 'createdAt', 'editedAt', 'at']),
        );
      }
    }

    final editHistory = _mapList(data['editHistory']);
    for (final item in editHistory.reversed) {
      final changes = _mapList(item['changes']);
      for (final change in changes) {
        final field = (change['field'] ?? '').toString().trim();
        final to = (change['to'] ?? '').toString().trim();
        if ((field == 'stockOwnerUid' && to == widget.staffUid) ||
            ((field == 'stockOwnerLabel' || field == 'stockTypeLabel') && to == widget.staffId)) {
          return _InventorySendEvent(
            actorLabel: _actorLabelFromMap(item),
            when: _mapDate(item, const ['editedAt', 'changedAt', 'createdAt']),
          );
        }
      }
    }

    final ownerUid = (data['stockOwnerUid'] ?? '').toString().trim();
    final ownerLabel = (data['stockOwnerLabel'] ?? data['stockTypeLabel'] ?? '').toString().trim();
    if ((ownerUid.isNotEmpty && ownerUid == widget.staffUid) || ownerLabel == widget.staffId) {
      return _InventorySendEvent(
        actorLabel: _actorLabelFromMap(data),
        when: _mapDate(data, const ['registeredAt', 'createdAt']),
      );
    }
    return null;
  }

  String _numberTooltipText(Map<String, dynamic> data) {
    final sendEvent = _findLastSendEventToStaff(data);
    if (sendEvent == null) return '보낸 기록이 없습니다.';

    return '보낸 사람: ${sendEvent.actorLabel}\n보낸 시각: ${sendEvent.when == null ? '-' : _kDateTimeAmPm(sendEvent.when!)}';
  }

  String _statusTooltipText(Map<String, dynamic> data) {
    final lines = <String>[];
    final statusHistory = _mapList(data['statusHistory']);
    for (final item in statusHistory) {
      final status = _inventoryStatusLabel(item);
      final actor = _actorLabelFromMap(item);
      final when = _mapDate(item, const ['changedAt', 'statusAt', 'requestedAt', 'createdAt']);
      lines.add('$status · ${when == null ? '-' : _kDateTimeAmPm(when)} · $actor');
    }

    final editHistory = _mapList(data['editHistory']);
    for (final item in editHistory) {
      final changes = _mapList(item['changes']);
      for (final change in changes) {
        final field = (change['field'] ?? '').toString().trim();
        if (field != 'status') continue;
        final to = (change['to'] ?? '').toString().trim();
        final status = to.isEmpty ? _inventoryStatusLabel(data) : to;
        final actor = _actorLabelFromMap(item);
        final when = _mapDate(item, const ['editedAt', 'changedAt', 'createdAt']);
        final line = '$status · ${when == null ? '-' : _kDateTimeAmPm(when)} · $actor';
        if (!lines.contains(line)) lines.add(line);
      }
    }

    final sendEvent = _findLastSendEventToStaff(data);
    if (sendEvent != null) {
      final line = '보유중 · ${sendEvent.when == null ? '-' : _kDateTimeAmPm(sendEvent.when!)} · ${sendEvent.actorLabel}';
      if (!lines.contains(line)) lines.insert(0, line);
    }

    final returnRequestedAt = _mapDate(data, const ['returnRequestedAt', 'returningAt', 'returnStartedAt']);
    if (returnRequestedAt != null) {
      final actor = _actorLabelFromMap(Map<String, dynamic>.from(data)..['actorLabel'] = _mapText(data, const ['returnRequestedByLabel', 'returnRequestedByName', 'returnRequestedByEmail', 'returnRequestedByUid'], fallback: widget.staffId));
      final line = '반납중 · ${_kDateTimeAmPm(returnRequestedAt)} · $actor';
      if (!lines.contains(line)) lines.add(line);
    }

    final returnCompletedAt = _mapDate(data, const ['returnCompletedAt']);
    if (returnCompletedAt != null) {
      final actor = _trimActorLabel(_mapText(data, const ['returnCompletedByLabel', 'returnCompletedByName', 'returnCompletedByEmail', 'returnCompletedByUid'], fallback: '관리자'));
      final line = '반납 완료 · ${_kDateTimeAmPm(returnCompletedAt)} · $actor';
      if (!lines.contains(line)) lines.add(line);
    }

    if (lines.isEmpty) {
      final current = _inventoryStatusLabel(data);
      final dt = _mapDate(data, const ['updatedAt', 'registeredAt', 'createdAt']);
      lines.add('$current · ${dt == null ? '-' : _kDateTimeAmPm(dt)}');
    }

    return lines.join('\n');
  }

  String _inventoryImageUrl(Map<String, dynamic> data) {
    return _mapText(data, const ['imageUrl', 'thumbnailUrl', 'photoUrl']);
  }

  Future<void> _setStaffPriceGrade(int grade) async {
    if (!await _guardCommissionChangeAccess()) return;

    final newGrade = _normalizeStaffPriceGrade(grade);
    final snap = await _userDoc.get();
    final data = snap.data() ?? <String, dynamic>{};
    final oldGrade = _normalizeStaffPriceGrade(data['priceGrade'] ?? data['staffGrade']);
    if (oldGrade == newGrade) return;

    final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final actorLabel = await _currentActorLabel();

    await _userDoc.set({
      'priceGrade': newGrade,
      'staffGrade': newGrade,
      'updatedAt': FieldValue.serverTimestamp(),
      'priceGradeHistory': FieldValue.arrayUnion([
        {
          'fromGrade': oldGrade,
          'toGrade': newGrade,
          'changedAt': Timestamp.now(),
          'changedByUid': actorUid,
          'changedByLabel': actorLabel,
        }
      ]),
    }, SetOptions(merge: true));
  }

  void _openGradePicker(int currentGrade) {
    showDialog(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text(
            '직원 등급 설정',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: SizedBox(
            width: 320,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: List.generate(3, (index) {
                final grade = index + 1;
                final selected = currentGrade == grade;
                return ChoiceChip(
                  label: Text(_staffPriceGradeLabel(grade)),
                  selected: selected,
                  onSelected: (_) async {
                    Navigator.pop(ctx);
                    try {
                      await _setStaffPriceGrade(grade);
                      if (!mounted) return;
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text('${widget.staffId} 등급이 ${_staffPriceGradeLabel(grade)}로 변경되었습니다.')));
                      setState(() {});
                    } catch (e) {
                      if (!mounted) return;
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(SnackBar(content: Text('등급 변경 실패: $e')));
                    }
                  },
                  labelStyle: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: selected ? cs.onPrimary : cs.onSurface,
                  ),
                );
              }),
            ),
          ),
          actions: [
            OutlinedButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        );
      },
    );
  }

  List<_StaffInventoryRowView> _buildInventoryRows(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final rows = <_StaffInventoryRowView>[];

    for (final doc in docs) {
      final data = doc.data();
      if (!_matchesStaffInventory(data)) continue;

      rows.add(
        _StaffInventoryRowView(
          docId: doc.id,
          code: _itemCodeFromData(doc.id, data),
          name: _itemNameFromData(data),
          category: _inventoryCategoryLabel(data),
          material: (data['material'] ?? '').toString().trim().isEmpty
              ? '-'
              : (data['material'] ?? '').toString().trim(),
          color: (data['color'] ?? '').toString().trim().isEmpty
              ? '-'
              : (data['color'] ?? '').toString().trim(),
          size: (data['size'] ?? '').toString().trim().isEmpty
              ? '-'
              : (data['size'] ?? '').toString().trim(),
          weight: _inventoryWeightLabel(data),
          registeredAt: _inventoryRegisteredAt(data),
          registeredDateText: _inventoryRegisteredDateLabel(data),
          status: _inventoryStatusLabel(data),
          statusTooltip: _statusTooltipText(data),
          numberTooltip: _numberTooltipText(data),
          rawImageUrl: _inventoryImageUrl(data),
        ),
      );
    }

    rows.sort((a, b) {
      final codeCompare = a.code.toLowerCase().compareTo(b.code.toLowerCase());
      if (codeCompare != 0) return codeCompare;
      final aTime = a.registeredAt?.millisecondsSinceEpoch ?? 0;
      final bTime = b.registeredAt?.millisecondsSinceEpoch ?? 0;
      return bTime.compareTo(aTime);
    });

    return rows;
  }

  Future<int> _inventorySummaryCount() async {
    try {
      final snap = await _inventoryItems.get();
      return _buildInventoryRows(snap.docs).length;
    } catch (_) {
      return 0;
    }
  }

  Future<void> _setCommissionPercent(double percent) async {
    if (!await _guardCommissionChangeAccess()) return;

    final newPercent = _normalizeCommissionPercent(percent);
    final snap = await _userDoc.get();
    final data = snap.data() ?? <String, dynamic>{};
    final oldPercent = _normalizeCommissionPercent(data['commissionPercent']);
    if (oldPercent == newPercent) return;

    final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
    final actorLabel = await _currentActorLabel();

    await _userDoc.set({
      'commissionPercent': newPercent,
      'updatedAt': FieldValue.serverTimestamp(),
      'commissionHistory': FieldValue.arrayUnion([
        {
          'fromPercent': oldPercent,
          'toPercent': newPercent,
          'changedAt': Timestamp.now(),
          'changedByUid': actorUid,
          'changedByLabel': actorLabel,
        }
      ]),
    }, SetOptions(merge: true));
  }

  void _openDecisionsPage() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StaffDecisionsPage(
          title: '${widget.staffId} 결정 내역',
          staffUid: widget.staffUid,
        ),
      ),
    );
  }

  InputDecoration _officeDeco({
    required String hint,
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
    );
  }

  Future<void> _showInventoryDialog() async {
    final cs = Theme.of(context).colorScheme;
    final searchController = TextEditingController();
    String query = '';

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setLocalState) {
            final width = MediaQuery.of(context).size.width;
            final height = MediaQuery.of(context).size.height;
            final isMobile = width < 760;

            Widget headerCell(
                String text, {
                  required int flex,
                  TextAlign align = TextAlign.left,
                }) {
              return Expanded(
                flex: flex,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  child: Text(
                    text,
                    textAlign: align,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                      color: cs.onSurface,
                    ),
                  ),
                ),
              );
            }

            Widget tableCell({
              required int flex,
              required Widget child,
              Alignment alignment = Alignment.centerLeft,
              bool withRightBorder = true,
            }) {
              return Expanded(
                flex: flex,
                child: Container(
                  alignment: alignment,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
                  decoration: BoxDecoration(
                    border: withRightBorder
                        ? Border(right: BorderSide(color: cs.outlineVariant))
                        : null,
                  ),
                  child: child,
                ),
              );
            }

            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
              titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    '${widget.staffId} 재고',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: searchController,
                    onChanged: (v) => setLocalState(() => query = v.trim()),
                    decoration: _officeDeco(
                      hint: '품번 / 색상 / 사이즈 / 상태 검색',
                      prefixIcon: const Icon(Icons.search, size: 20),
                      suffixIcon: query.isEmpty
                          ? null
                          : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          searchController.clear();
                          setLocalState(() => query = '');
                        },
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: isMobile ? width * 0.94 : 1120,
                height: isMobile ? height * 0.74 : 640,
                child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                  stream: safeQuerySnapshots(_inventoryItems),
                  builder: (context, snap) {
                    if (!snap.hasData) {
                      return const Center(child: CircularProgressIndicator());
                    }

                    final allRows = _buildInventoryRows(snap.data!.docs);
                    final q = query.trim().toLowerCase();
                    final filtered = allRows.where((e) {
                      return q.isEmpty ||
                          e.code.toLowerCase().contains(q) ||
                          e.category.toLowerCase().contains(q) ||
                          e.material.toLowerCase().contains(q) ||
                          e.color.toLowerCase().contains(q) ||
                          e.size.toLowerCase().contains(q) ||
                          e.status.toLowerCase().contains(q);
                    }).toList();

                    if (allRows.isEmpty) {
                      return const Center(child: Text('현재 보유 재고가 없습니다.'));
                    }

                    return Column(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest.withOpacity(0.5),
                            border: Border.all(color: cs.outlineVariant),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            children: [
                              Text(
                                '총 재고: ',
                                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                              ),
                              Text(
                                '${allRows.length}건',
                                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              const Spacer(),
                              Text(
                                '결과: ${filtered.length}건',
                                style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: filtered.isEmpty
                              ? const Center(child: Text('검색 결과가 없습니다.'))
                              : isMobile
                              ? ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, __) => const SizedBox(height: 10),
                            itemBuilder: (context, index) {
                              final item = filtered[index];
                              return Container(
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: cs.surface,
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(color: cs.outlineVariant),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Tooltip(
                                          message: item.numberTooltip,
                                          child: Text(
                                            '${index + 1}',
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: _HoverImageCodeText(
                                            text: item.code,
                                            rawImageUrl: item.rawImageUrl,
                                            textStyle: const TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        _inventoryInfoChip(context, '분류', item.category),
                                        _inventoryInfoChip(context, '재질', item.material),
                                        _inventoryInfoChip(context, '색상', item.color),
                                        _inventoryInfoChip(context, '사이즈', item.size),
                                        _inventoryInfoChip(context, '중량', item.weight),
                                        _inventoryInfoChip(context, '등록일', item.registeredDateText),
                                        Tooltip(
                                          message: item.statusTooltip,
                                          child: _inventoryInfoChip(context, '상태', item.status),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          )
                              : Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: cs.outlineVariant),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Column(
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    color: cs.surfaceContainerHighest.withOpacity(0.35),
                                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    border: Border(bottom: BorderSide(color: cs.outlineVariant)),
                                  ),
                                  child: Row(
                                    children: [
                                      headerCell('넘버', flex: 1, align: TextAlign.center),
                                      headerCell('품번', flex: 3),
                                      headerCell('분류', flex: 2),
                                      headerCell('재질', flex: 2),
                                      headerCell('색상', flex: 2),
                                      headerCell('사이즈', flex: 2),
                                      headerCell('중량', flex: 2),
                                      headerCell('등록일', flex: 2),
                                      headerCell('상태', flex: 2),
                                    ],
                                  ),
                                ),
                                Expanded(
                                  child: ListView.separated(
                                    itemCount: filtered.length,
                                    separatorBuilder: (_, __) => Divider(height: 1, color: cs.outlineVariant),
                                    itemBuilder: (context, index) {
                                      final item = filtered[index];
                                      return Container(
                                        color: cs.surface,
                                        child: Row(
                                          children: [
                                            tableCell(
                                              flex: 1,
                                              alignment: Alignment.center,
                                              child: Tooltip(
                                                message: item.numberTooltip,
                                                child: Text(
                                                  '${index + 1}',
                                                  textAlign: TextAlign.center,
                                                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                                                ),
                                              ),
                                            ),
                                            tableCell(
                                              flex: 3,
                                              child: _HoverImageCodeText(
                                                text: item.code,
                                                rawImageUrl: item.rawImageUrl,
                                                textStyle: TextStyle(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 12,
                                                  color: cs.onSurface,
                                                ),
                                              ),
                                            ),
                                            tableCell(flex: 2, child: Text(item.category, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(flex: 2, child: Text(item.material, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(flex: 2, child: Text(item.color, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(flex: 2, child: Text(item.size, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(flex: 2, child: Text(item.weight, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(flex: 2, child: Text(item.registeredDateText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, fontWeight: FontWeight.w600))),
                                            tableCell(
                                              flex: 2,
                                              withRightBorder: false,
                                              child: Tooltip(
                                                message: item.statusTooltip,
                                                child: Text(
                                                  item.status,
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: item.status == '반납중' ? cs.error : cs.onSurfaceVariant,
                                                    fontWeight: FontWeight.bold,
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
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
                ),
              ),
              actions: [
                OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                  ),
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('닫기'),
                ),
              ],
            );
          },
        );
      },
    );
    searchController.dispose();
  }

  void _showCommissionHistoryDialog(List<Map<String, dynamic>> hist) {
    final cs = Theme.of(context).colorScheme;
    final list = [...hist];
    list.sort((a, b) => _toDt(b['changedAt']).compareTo(_toDt(a['changedAt'])));

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          title: Text(
            '${widget.staffId} 수수료 변경 이력',
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: SizedBox(
            width: 480,
            child: list.isEmpty
                ? const Text('수수료 변경 이력이 없습니다.')
                : ListView.separated(
              shrinkWrap: true,
              itemCount: list.length,
              separatorBuilder: (_, __) =>
                  Divider(height: 1, color: cs.outlineVariant),
              itemBuilder: (context, i) {
                final h = list[i];
                final changedAt = _toDt(h['changedAt']);
                final fromPercent =
                _normalizeCommissionPercent(h['fromPercent']);
                final toPercent = _normalizeCommissionPercent(h['toPercent']);

                final actorLabel = _historyActorLabel(h);

                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text(
                            _kDateTimeAmPm(changedAt),
                            style: TextStyle(
                              fontSize: 13,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Row(
                            children: [
                              Text(
                                _commissionLabel(fromPercent),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: cs.onSurfaceVariant,
                                  decoration: TextDecoration.lineThrough,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Icon(Icons.arrow_forward_rounded, size: 14),
                              const SizedBox(width: 8),
                              Text(
                                _commissionLabel(toPercent),
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: cs.primary,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '변경자: $actorLabel',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          actions: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('닫기'),
            ),
          ],
        );
      },
    );
  }

  void _openCommissionPicker(double currentPercent) async {
    if (!await _guardCommissionChangeAccess()) return;

    final cs = Theme.of(context).colorScheme;
    final controller = TextEditingController(
      text: currentPercent == currentPercent.roundToDouble()
          ? currentPercent.toInt().toString()
          : currentPercent.toString(),
    );

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
          title: const Text(
            '수수료 비율 설정',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: SizedBox(
            width: 320,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: controller,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: _officeDeco(
                    hint: '예: 10 / 17.5',
                    suffixIcon: const Padding(
                      padding: EdgeInsets.all(12),
                      child: Text('%', style: TextStyle(fontWeight: FontWeight.bold)),
                    ),
                  ),
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  autofocus: true,
                ),
                const SizedBox(height: 12),
                Text(
                  '0~100 사이의 숫자를 입력하여 수수료율을 설정합니다.',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                elevation: 0,
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
              ),
              onPressed: () async {
                final raw = controller.text.trim().replaceAll('%', '');
                final percent = double.tryParse(raw);
                if (percent == null) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('올바른 숫자를 입력해 주세요.')),
                  );
                  return;
                }
                final normalized = _normalizeCommissionPercent(percent);
                Navigator.pop(ctx);
                try {
                  await _setCommissionPercent(normalized);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        '${widget.staffId} 수수료가 ${_commissionLabel(normalized)}로 변경되었습니다.',
                      ),
                    ),
                  );
                  setState(() {});
                } catch (e) {
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('수수료 변경 실패: $e')),
                  );
                }
              },
              child: const Text('저장', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  Widget _summaryBox(
      BuildContext context,
      String title,
      String value, {
        VoidCallback? onTap,
      }) {
    final cs = Theme.of(context).colorScheme;
    final child = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.3),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: cs.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
          ),
        ],
      ),
    );

    if (onTap == null) return Expanded(child: child);
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(4),
          onTap: onTap,
          child: child,
        ),
      ),
    );
  }

  Widget _actionButton(
      BuildContext context, {
        required IconData icon,
        required String label,
        required VoidCallback onTap,
      }) {
    final cs = Theme.of(context).colorScheme;
    return SizedBox(
      height: 40,
      child: OutlinedButton.icon(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 6),
          side: BorderSide(color: cs.outlineVariant),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        ),
        icon: Icon(icon, size: 16, color: cs.onSurfaceVariant),
        label: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            fontSize: 13,
            color: cs.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _countTag(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: cs.primaryContainer,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 12,
          color: cs.onPrimaryContainer,
        ),
      ),
    );
  }

  Widget _inventoryInfoChip(BuildContext context, String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.45),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: RichText(
        text: TextSpan(
          style: TextStyle(fontSize: 12, color: cs.onSurface),
          children: [
            TextSpan(
              text: '$label ',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: cs.onSurfaceVariant,
              ),
            ),
            TextSpan(
              text: value,
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ],
        ),
      ),
    );
  }

  Widget _staffGradeTag(BuildContext context, int grade) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.secondaryContainer,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Text(
        _staffPriceGradeLabel(grade),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 12,
          color: cs.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _commissionTag(BuildContext context, double percent) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: cs.primary.withOpacity(0.1),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.primary.withOpacity(0.3)),
      ),
      child: Text(
        _commissionLabel(percent),
        style: TextStyle(
          fontWeight: FontWeight.bold,
          fontSize: 12,
          color: cs.primary,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
      stream: safeDocSnapshots(_userDoc),
      builder: (context, userSnap) {
        final userData = userSnap.data?.data() ?? <String, dynamic>{};
        final commissionPercent =
        _normalizeCommissionPercent(userData['commissionPercent']);
        final commissionHist = _commissionHistoryList(userData);
        final staffGrade = _normalizeStaffPriceGrade(userData['priceGrade'] ?? userData['staffGrade']);

        return FutureBuilder<List<dynamic>>(
          future: Future.wait<dynamic>([_countToday(), _inventorySummaryCount()]),
          builder: (context, snap) {
            final todayCount = (snap.data?[0] as int?) ?? 0;
            final inventoryCount = (snap.data?[1] as int?) ?? 0;

            return Container(
              decoration: BoxDecoration(
                color: cs.surface,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: cs.outlineVariant),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withOpacity(0.3),
                      border: Border(bottom: BorderSide(color: cs.outlineVariant)),
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(5)),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            widget.staffId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 15,
                            ),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _staffGradeTag(context, staffGrade),
                            if (_canManageCommission) ...[
                              const SizedBox(width: 6),
                              _commissionTag(context, commissionPercent),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            _summaryBox(
                              context,
                              '오늘 결정',
                              '$todayCount건',
                              onTap: _openDecisionsPage,
                            ),
                            const SizedBox(width: 10),
                            _summaryBox(
                              context,
                              '재고',
                              '$inventoryCount건',
                              onTap: _showInventoryDialog,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        LayoutBuilder(
                          builder: (context, actionConstraints) {
                            final actionWidth = actionConstraints.maxWidth;
                            final buttons = [
                              if (_canManageCommission)
                                _actionButton(
                                  context,
                                  icon: Icons.workspace_premium_outlined,
                                  label: '등급 변경',
                                  onTap: () => _openGradePicker(staffGrade),
                                ),
                              if (_canManageCommission)
                                _actionButton(
                                  context,
                                  icon: Icons.percent,
                                  label: '수수료 변경',
                                  onTap: () => _openCommissionPicker(commissionPercent),
                                ),
                              if (_canManageCommission)
                                _actionButton(
                                  context,
                                  icon: Icons.history,
                                  label: '수수료 이력',
                                  onTap: () => _showCommissionHistoryDialog(commissionHist),
                                ),
                            ];
                            final isVeryNarrow = actionWidth < 360;
                            final columns = isVeryNarrow ? 1 : (buttons.length >= 3 ? 3 : 2);
                            final buttonWidth = isVeryNarrow
                                ? actionWidth
                                : (actionWidth - (8 * (columns - 1))) / columns;

                            return Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: buttons
                                  .map(
                                    (button) => SizedBox(
                                  width: buttonWidth,
                                  child: button,
                                ),
                              )
                                  .toList(),
                            );
                          },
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
    );
  }
}


enum _TransferFilterType { all, loan, returnType, adjust }

class _InventorySendEvent {
  final String actorLabel;
  final DateTime? when;

  const _InventorySendEvent({
    required this.actorLabel,
    required this.when,
  });
}

class _StaffInventoryRowView {
  final String docId;
  final String code;
  final String name;
  final String category;
  final String material;
  final String color;
  final String size;
  final String weight;
  final DateTime? registeredAt;
  final String registeredDateText;
  final String status;
  final String statusTooltip;
  final String numberTooltip;
  final String rawImageUrl;

  const _StaffInventoryRowView({
    required this.docId,
    required this.code,
    required this.name,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.weight,
    required this.registeredAt,
    required this.registeredDateText,
    required this.status,
    required this.statusTooltip,
    required this.numberTooltip,
    required this.rawImageUrl,
  });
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
        final cs = Theme.of(context).colorScheme;
        return Positioned.fill(
          child: IgnorePointer(
            child: Stack(
              children: [
                CompositedTransformFollower(
                  link: _layerLink,
                  showWhenUnlinked: false,
                  offset: const Offset(0, 32),
                  child: Material(
                    color: Colors.transparent,
                    child: Container(
                      width: 220,
                      height: 220,
                      decoration: BoxDecoration(
                        color: cs.surface,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: cs.outlineVariant),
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
                              color: cs.surfaceContainerHighest.withOpacity(0.24),
                              child: _SmartImage(widget.rawImageUrl, fit: BoxFit.contain),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                            child: Text(
                              widget.text,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 12),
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
        cursor: widget.rawImageUrl.trim().isEmpty ? MouseCursor.defer : SystemMouseCursors.click,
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

class _MonthlyDashboardResult {
  final DateTime monthStart;
  final DateTime monthEnd;
  final int totalPayoutWon;
  final int totalCount;
  final int avgPayoutPerStaff;
  final List<_StaffMonthlyRow> rows;

  _MonthlyDashboardResult({
    required this.monthStart,
    required this.monthEnd,
    required this.totalPayoutWon,
    required this.totalCount,
    required this.avgPayoutPerStaff,
    required this.rows,
  });
}

class _StaffMonthlyRow {
  final String uid;
  final String name;
  final double commissionPercent;
  final int payoutWon;
  final int count;

  _StaffMonthlyRow({
    required this.uid,
    required this.name,
    required this.commissionPercent,
    required this.payoutWon,
    required this.count,
  });
}

class _MonthlyFeeDashboardDialog extends StatefulWidget {
  const _MonthlyFeeDashboardDialog();

  @override
  State<_MonthlyFeeDashboardDialog> createState() =>
      _MonthlyFeeDashboardDialogState();
}

class _MonthlyFeeDashboardDialogState extends State<_MonthlyFeeDashboardDialog> {
  late DateTime _selectedMonth;
  late Future<_MonthlyDashboardResult> _future;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedMonth = DateTime(now.year, now.month, 1);
    _future = _load(_selectedMonth);
  }

  String _two(int n) => n.toString().padLeft(2, '0');
  String _dayKey(DateTime dt) => '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';

  String _won(int v) {
    final s = v.toString();
    final b = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      b.write(s[i]);
      final remain = s.length - i - 1;
      if (remain > 0 && remain % 3 == 0) b.write(',');
    }
    return '${b.toString()}원';
  }

  String _kMonth(DateTime dt) => '${dt.year}년 ${dt.month}월';

  String _staffIdOnly(Map<String, dynamic> u, String uid) {
    final staffId = (u['staffId'] ?? '').toString().trim();
    if (staffId.isNotEmpty) return staffId;
    final email = (u['email'] ?? '').toString().trim();
    if (email.isNotEmpty) {
      final at = email.indexOf('@');
      if (at > 0) return email.substring(0, at);
      return email;
    }
    return uid.length > 6 ? 'STAFF_${uid.substring(0, 6)}' : 'STAFF_$uid';
  }

  int _decisionPayout(Map<String, dynamic> d, double fallbackPercent) {
    final savedPayout = (d['payoutWonAtDecision'] as num?)?.toInt();
    if (savedPayout != null) return savedPayout;
    final margin = (d['marginWonAtDecision'] as num?)?.toInt();
    final savedPercent = d['commissionPercentAtDecision'];
    if (margin != null && savedPercent != null) {
      return _calcPayoutFromMargin(
        margin,
        _normalizeCommissionPercent(savedPercent),
      );
    }
    final fee = (d['feeWonAtDecision'] as num?)?.toInt() ?? 0;
    return fee > 0 ? fee : _calcPayoutFromMargin(margin ?? 0, fallbackPercent);
  }

  Future<_MonthlyDashboardResult> _load(DateTime month) async {
    final db = FirebaseFirestore.instance;
    final monthStart = DateTime(month.year, month.month, 1);
    final nextMonth = DateTime(month.year, month.month + 1, 1);
    final monthEnd = nextMonth.subtract(const Duration(milliseconds: 1));

    final staffSnap = await db.collection('users').where('role', isEqualTo: 'staff').get();
    final staffDocs = staffSnap.docs;

    final fromKey = _dayKey(monthStart);
    final toKey = _dayKey(monthEnd);

    final rows = await Future.wait(
      staffDocs.map((udoc) async {
        final uid = udoc.id;
        final udata = udoc.data();
        final name = _staffIdOnly(udata, uid);
        final percent = _normalizeCommissionPercent(udata['commissionPercent']);

        final decisionsSnap = await db
            .collection('staff_decisions')
            .where('staffUid', isEqualTo: uid)
            .where('dayKey', isGreaterThanOrEqualTo: fromKey)
            .where('dayKey', isLessThanOrEqualTo: toKey)
            .get();

        int payoutWon = 0;
        int countSum = 0;
        for (final d in decisionsSnap.docs) {
          payoutWon += _decisionPayout(d.data(), percent);
          countSum += 1;
        }
        return _StaffMonthlyRow(
          uid: uid,
          name: name,
          commissionPercent: percent,
          payoutWon: payoutWon,
          count: countSum,
        );
      }).toList(),
    );

    rows.sort((a, b) => b.payoutWon.compareTo(a.payoutWon));

    final totalPayoutWon = rows.fold<int>(0, (p, e) => p + e.payoutWon);
    final totalCount = rows.fold<int>(0, (p, e) => p + e.count);
    final avgPayoutPerStaff =
    rows.isEmpty ? 0 : (totalPayoutWon / rows.length).round();

    return _MonthlyDashboardResult(
      monthStart: monthStart,
      monthEnd: monthEnd,
      totalPayoutWon: totalPayoutWon,
      totalCount: totalCount,
      avgPayoutPerStaff: avgPayoutPerStaff,
      rows: rows,
    );
  }

  void _changeMonth(int delta) {
    setState(() {
      _selectedMonth = DateTime(_selectedMonth.year, _selectedMonth.month + delta, 1);
      _future = _load(_selectedMonth);
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final isMobileNarrow = size.width < 520;
    final dialogW = isMobileNarrow ? size.width * 0.94 : 980.0;
    final dialogH = isMobileNarrow ? size.height * 0.76 : 620.0;

    Widget summaryCard({
      required String title,
      required String value,
      required IconData icon,
      String? helper,
    }) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 16, color: cs.onSurfaceVariant),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 20),
              ),
            ),
            if (helper != null) ...[
              const SizedBox(height: 8),
              Text(helper, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            ],
          ],
        ),
      );
    }

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      titlePadding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 12),
      title: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('수수료 대시보드', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.3),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Row(
              children: [
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _changeMonth(-1),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: Center(
                    child: Text(
                      _kMonth(_selectedMonth),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                    ),
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _changeMonth(1),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: dialogW,
        height: dialogH,
        child: FutureBuilder<_MonthlyDashboardResult>(
          future: _future,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snap.hasError || !snap.hasData) {
              return Center(child: Text('불러오기 실패: ${snap.error}'));
            }

            final r = snap.data!;
            final rows = r.rows;

            return Column(
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: isMobileNarrow ? dialogW : 300,
                      child: summaryCard(
                        title: '총 지급 수수료',
                        value: _won(r.totalPayoutWon),
                        icon: Icons.monetization_on,
                        helper: '${_kMonth(r.monthStart)} 합산',
                      ),
                    ),
                    SizedBox(
                      width: isMobileNarrow ? dialogW : 300,
                      child: summaryCard(
                        title: '총 결정 건수',
                        value: '${r.totalCount}건',
                        icon: Icons.receipt_long,
                        helper: '직원 전체 건수',
                      ),
                    ),
                    SizedBox(
                      width: isMobileNarrow ? dialogW : 300,
                      child: summaryCard(
                        title: '직원 평균 지급액',
                        value: _won(r.avgPayoutPerStaff),
                        icon: Icons.groups,
                        helper: '직원 수 기준 평균',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: cs.outlineVariant),
                    ),
                    child: rows.isEmpty
                        ? const Center(child: Text('해당 월의 내역이 없습니다.'))
                        : isMobileNarrow
                        ? ListView.separated(
                      padding: const EdgeInsets.all(12),
                      itemCount: rows.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 12),
                      itemBuilder: (ctx, i) {
                        final e = rows[i];
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerHighest.withOpacity(0.2),
                            border: Border.all(color: cs.outlineVariant),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '${i + 1}. ${e.name}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                    ),
                                  ),
                                  Text(
                                    _commissionLabel(e.commissionPercent),
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 13,
                                      color: cs.primary,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    '지급액: ${_won(e.payoutWon)}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.bold,
                                      color: Colors.blue,
                                    ),
                                  ),
                                  Text(
                                    '처리건수: ${e.count}건',
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: cs.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    )
                        : Scrollbar(
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        scrollDirection: Axis.vertical,
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: DataTable(
                            headingRowColor: MaterialStateProperty.all(
                              cs.surfaceContainerHighest.withOpacity(0.3),
                            ),
                            headingTextStyle: TextStyle(
                              fontWeight: FontWeight.bold,
                              color: cs.onSurface,
                            ),
                            columns: const [
                              DataColumn(label: Text('순위')),
                              DataColumn(label: Text('직원명')),
                              DataColumn(label: Text('수수료율')),
                              DataColumn(
                                label: Text(
                                  '지급액',
                                  style: TextStyle(color: Colors.blue),
                                ),
                              ),
                              DataColumn(label: Text('처리 건수')),
                            ],
                            rows: List.generate(rows.length, (i) {
                              final e = rows[i];
                              return DataRow(
                                cells: [
                                  DataCell(Text('${i + 1}')),
                                  DataCell(
                                    Text(
                                      e.name,
                                      style: const TextStyle(fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                  DataCell(Text(_commissionLabel(e.commissionPercent))),
                                  DataCell(
                                    Text(
                                      _won(e.payoutWon),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        color: Colors.blue,
                                      ),
                                    ),
                                  ),
                                  DataCell(Text('${e.count}건')),
                                ],
                              );
                            }),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
      actions: [
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          onPressed: () => setState(() => _future = _load(_selectedMonth)),
          child: const Text('새로고침'),
        ),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          onPressed: () => Navigator.pop(context),
          child: const Text('닫기'),
        ),
      ],
    );
  }
}
