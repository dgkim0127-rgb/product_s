import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../core/firestore_compat.dart';
import 'inventory_register_page.dart';

enum _InventoryCategory {
  all,
  necklace,
  ring,
  bracelet,
  earring,
  none,
}

enum _PrintOrientation {
  portrait,
  landscape,
}

class _StaffLocationOption {
  final String uid;
  final String label;

  const _StaffLocationOption({required this.uid, required this.label});
}

class _PrintableInventoryRow {
  final int no;
  final String code;
  final String category;
  final String material;
  final String color;
  final String size;
  final String weight;
  final String location;
  final String registeredAt;
  final String status;

  const _PrintableInventoryRow({
    required this.no,
    required this.code,
    required this.category,
    required this.material,
    required this.color,
    required this.size,
    required this.weight,
    required this.location,
    required this.registeredAt,
    required this.status,
  });
}

const List<String> _inventoryMaterialValues = ['18K', '14K', '10K', 'Silver'];
const List<String> _inventoryColorValues = [
  'P',
  'P/W',
  'P/G',
  'W',
  'W/P',
  'W/G',
  'G',
  'G/P',
  'G/W',
  'BG',
];
const Map<String, String> _inventoryCategoryLabelMap = {
  'necklace': '목걸이',
  'ring': '반지',
  'bracelet': '팔찌',
  'earring': '귀걸이',
  'none': '기타(none)',
};

String _normalizeInventoryMaterial(String raw) {
  final v = raw.trim().toLowerCase();
  switch (v) {
    case '18k':
      return '18K';
    case '14k':
      return '14K';
    case '10k':
      return '10K';
    case 'silver':
      return 'Silver';
    default:
      return '';
  }
}

String _normalizeInventoryColor(String raw) {
  final v = raw.trim().toUpperCase();
  return _inventoryColorValues.contains(v) ? v : '';
}

String _normalizeInventoryCategory(String raw) {
  final v = raw.trim().toLowerCase();
  switch (v) {
    case '목걸이':
    case 'necklace':
      return 'necklace';
    case '반지':
    case 'ring':
      return 'ring';
    case '팔찌':
    case 'bracelet':
      return 'bracelet';
    case '귀걸이':
    case 'earring':
      return 'earring';
    case '기타':
    case '기타(none)':
    case '선택 안함':
    case 'none':
    default:
      return 'none';
  }
}

String _normalizeInventoryStatus(String raw) {
  final v = raw.trim().toLowerCase();

  if (v.isEmpty) return '';

  if (v == '보유중' ||
      v == 'in_stock' ||
      v == 'holding' ||
      v == 'loan' ||
      v == 'out') {
    return '보유중';
  }

  if (v == '반납중' ||
      v == '반납' ||
      v == 'returned' ||
      v.contains('return')) {
    return '반납중';
  }

  if (v == '반납 완료' ||
      v == 'return_completed' ||
      v == 'completed') {
    return '반납 완료';
  }

  return '';
}

class _InventoryEditDialog extends StatefulWidget {
  final String docId;
  final Map<String, dynamic> data;
  final List<_StaffLocationOption> staffOptions;
  final String Function(Map<String, dynamic>, List<String>, {String fallback}) pickStr;
  final double Function(Map<String, dynamic>, List<String>, {double fallback}) pickDouble;

  const _InventoryEditDialog({
    required this.docId,
    required this.data,
    required this.staffOptions,
    required this.pickStr,
    required this.pickDouble,
  });

  @override
  State<_InventoryEditDialog> createState() => _InventoryEditDialogState();
}

class _InventoryEditDialogState extends State<_InventoryEditDialog> {
  late final TextEditingController _codeC;
  late final TextEditingController _sizeC;
  late final TextEditingController _weightC;

  late String _selectedMaterial;
  late String _selectedColor;
  late String _selectedCategory;
  late String _selectedOwnerUid;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _codeC = TextEditingController(text: widget.pickStr(widget.data, ['code']));
    _sizeC = TextEditingController(text: widget.pickStr(widget.data, ['size']));
    final weight = widget.pickDouble(widget.data, ['weight']);
    _weightC = TextEditingController(text: weight > 0 ? weight.toString() : '');

    _selectedMaterial = _normalizeInventoryMaterial(
      widget.pickStr(widget.data, ['material']),
    );
    _selectedColor = _normalizeInventoryColor(
      widget.pickStr(widget.data, ['color']),
    );
    _selectedCategory = _normalizeInventoryCategory(
      widget.pickStr(widget.data, ['category', 'categoryLabel']),
    );
    _selectedOwnerUid = widget.pickStr(widget.data, ['stockOwnerUid']);

    final savedOwnerLabel = widget.pickStr(
      widget.data,
      ['stockOwnerLabel', 'stockTypeLabel'],
      fallback: '관리자 보유',
    );
    if (_selectedOwnerUid.isEmpty && savedOwnerLabel != '관리자 보유') {
      for (final option in widget.staffOptions) {
        if (option.label == savedOwnerLabel) {
          _selectedOwnerUid = option.uid;
          break;
        }
      }
    }

    final ownerExists = _selectedOwnerUid.isEmpty ||
        widget.staffOptions.any((e) => e.uid == _selectedOwnerUid);
    if (!ownerExists) {
      _selectedOwnerUid = '';
    }
  }

  @override
  void dispose() {
    _codeC.dispose();
    _sizeC.dispose();
    _weightC.dispose();
    super.dispose();
  }

  InputDecoration _deco(BuildContext context, String label, {String? suffix}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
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
    );
  }

  Widget _dropdownField({
    required String label,
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) {
    return DropdownButtonFormField<String>(
      value: value,
      isExpanded: true,
      decoration: _deco(context, label),
      items: items,
      onChanged: _saving ? null : onChanged,
    );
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

  String _displayStatusFromOwnerAndRaw({
    required bool isAdminOwned,
    required String rawStatus,
  }) {
    if (!isAdminOwned) {
      return rawStatus == '반납중' ? '반납중' : '보유중';
    }
    if (rawStatus == '반납 완료') return '반납 완료';
    if (rawStatus == '반납중') return '반납중';
    return '-';
  }

  Future<bool?> _askBinaryConfirm({
    required String title,
    required String content,
    String yesLabel = '네',
    String noLabel = '아니요',
  }) async {
    final cs = Theme.of(context).colorScheme;
    return showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: Text(content),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(noLabel, style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: Text(yesLabel, style: const TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );
  }

  void _showRejectSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _restoreOwnerSelection(String ownerUid) {
    if (!mounted) return;
    setState(() {
      _selectedOwnerUid = ownerUid;
      _saving = false;
    });
  }

  Future<void> _save() async {
    FocusScope.of(context).unfocus();

    final code = _codeC.text.trim().toUpperCase();
    final size = _sizeC.text.trim();
    final weight = double.tryParse(
      _weightC.text
          .trim()
          .replaceAll('g', '')
          .replaceAll('G', '')
          .replaceAll('그램', ''),
    ) ??
        0.0;

    if (code.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('품번을 입력해주세요.')));
      return;
    }

    final selectedStaff = _selectedOwnerUid.isEmpty
        ? null
        : widget.staffOptions
        .where((e) => e.uid == _selectedOwnerUid)
        .cast<_StaffLocationOption?>()
        .firstWhere((e) => e != null, orElse: () => null);
    final ownerUid = selectedStaff?.uid ?? '';
    final ownerLabel = selectedStaff?.label ?? '관리자 보유';
    final category = _selectedCategory.isEmpty ? 'none' : _selectedCategory;

    setState(() => _saving = true);
    try {
      final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final actorLabel = await _currentActorLabel();
      final prev = widget.data;
      final prevOwnerUid = widget.pickStr(prev, ['stockOwnerUid']);
      final prevOwnerLabel = widget.pickStr(
        prev,
        ['stockOwnerLabel', 'stockTypeLabel'],
        fallback: '관리자 보유',
      );
      final prevRawStatus = _normalizeInventoryStatus(
        widget.pickStr(prev, ['status', 'inventoryStatus', 'returnStatus']),
      );

      final prevIsAdminOwned = prevOwnerUid.isEmpty;
      final nextIsAdminOwned = ownerUid.isEmpty;
      final ownerChanged = prevOwnerUid != ownerUid || prevOwnerLabel != ownerLabel;
      final changedToAdmin = ownerChanged && !prevIsAdminOwned && nextIsAdminOwned;
      final changedToAnotherEmployee =
          ownerChanged && !prevIsAdminOwned && !nextIsAdminOwned && prevOwnerUid != ownerUid;

      if (changedToAnotherEmployee) {
        _showRejectSnack(
          '현재 $prevOwnerLabel이(가) 보유 중이므로 반납 완료 후에만 다른 직원으로 변경할 수 있습니다.',
        );
        _restoreOwnerSelection(prevOwnerUid);
        return;
      }

      if (changedToAdmin) {
        if (prevRawStatus != '반납중') {
          final accepted = await _askBinaryConfirm(
            title: '보유 위치 변경 확인',
            content: '현재 $prevOwnerLabel이(가) 보유중입니다.\n반납한 물건을 실제로 받은 건가요?',
          );
          if (!mounted) return;
          if (accepted == null) {
            _restoreOwnerSelection(prevOwnerUid);
            return;
          }
          if (accepted == true) {
            _showRejectSnack('직원이 반납을 했을 때 받으세요.');
          } else {
            _showRejectSnack('직원이 반납을 해야 변경 가능합니다.');
          }
          _restoreOwnerSelection(prevOwnerUid);
          return;
        }

        final accepted = await _askBinaryConfirm(
          title: '반납 확인',
          content: '정말 물건을 받았나요?',
        );
        if (!mounted) return;
        if (accepted == null) {
          _restoreOwnerSelection(prevOwnerUid);
          return;
        }
        if (accepted != true) {
          _showRejectSnack('확인 후 다시 처리하세요.');
          _restoreOwnerSelection(prevOwnerUid);
          return;
        }
      }

      String nextRawStatus = '';
      if (!nextIsAdminOwned) {
        if (!ownerChanged) {
          nextRawStatus = prevRawStatus == '반납중' ? '반납중' : '보유중';
        } else {
          nextRawStatus = '보유중';
        }
      } else {
        if (changedToAdmin && prevRawStatus == '반납중') {
          nextRawStatus = '반납 완료';
        } else if (!ownerChanged && prevRawStatus == '반납 완료') {
          nextRawStatus = '반납 완료';
        } else if (!ownerChanged && prevRawStatus == '반납중') {
          nextRawStatus = '반납중';
        }
      }

      final prevDisplayStatus = _displayStatusFromOwnerAndRaw(
        isAdminOwned: prevIsAdminOwned,
        rawStatus: prevRawStatus,
      );
      final nextDisplayStatus = _displayStatusFromOwnerAndRaw(
        isAdminOwned: nextIsAdminOwned,
        rawStatus: nextRawStatus,
      );

      final changes = <Map<String, dynamic>>[];

      void addChange(String field, dynamic from, dynamic to) {
        final fromText = (from ?? '').toString().trim();
        final toText = (to ?? '').toString().trim();
        if (fromText == toText) return;
        changes.add({'field': field, 'from': fromText, 'to': toText});
      }

      addChange('code', widget.pickStr(prev, ['code']), code);
      addChange('material', widget.pickStr(prev, ['material']), _selectedMaterial);
      addChange('color', widget.pickStr(prev, ['color']), _selectedColor);
      addChange('size', widget.pickStr(prev, ['size']), size);
      addChange(
        'weight',
        widget.pickDouble(prev, ['weight']).toString(),
        weight.toString(),
      );
      addChange('stockOwnerLabel', prevOwnerLabel, ownerLabel);
      addChange(
        'category',
        widget.pickStr(prev, ['category', 'categoryLabel'], fallback: 'none'),
        category,
      );
      addChange('status', prevDisplayStatus, nextDisplayStatus);

      final payload = <String, dynamic>{
        'code': code,
        'material': _selectedMaterial,
        'color': _selectedColor,
        'size': size,
        'weight': weight,
        'stockOwnerUid': ownerUid,
        'stockOwnerLabel': ownerLabel,
        'stockTypeLabel': ownerLabel,
        'category': category,
        'categoryLabel': _inventoryCategoryLabelMap[category] ?? '기타(none)',
        'updatedAt': FieldValue.serverTimestamp(),
        'lastEditedByUid': actorUid,
        'lastEditedByLabel': actorLabel,
      };

      if (nextRawStatus.isEmpty) {
        payload['status'] = FieldValue.delete();
      } else {
        payload['status'] = nextRawStatus;
      }

      if (nextRawStatus == '반납 완료') {
        payload['returnCompletedAt'] = FieldValue.serverTimestamp();
        payload['returnCompletedByUid'] = actorUid;
        payload['returnCompletedByLabel'] = actorLabel;
      } else {
        payload['returnCompletedAt'] = FieldValue.delete();
        payload['returnCompletedByUid'] = FieldValue.delete();
        payload['returnCompletedByLabel'] = FieldValue.delete();
      }

      if (changes.isNotEmpty) {
        payload['editHistory'] = FieldValue.arrayUnion([
          {
            'editedAt': Timestamp.now(),
            'editedByUid': actorUid,
            'editedByLabel': actorLabel,
            'changes': changes,
          }
        ]);
      }

      await FirebaseFirestore.instance
          .collection('inventory_items')
          .doc(widget.docId)
          .set(payload, SetOptions(merge: true));

      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('수정 실패: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
      contentPadding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
      title: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Text('재고 수정', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          IconButton(
            onPressed: _saving ? null : () => Navigator.of(context).pop(false),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _codeC,
              textCapitalization: TextCapitalization.characters,
              decoration: _deco(context, '품번'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _dropdownField(
                    label: '재질',
                    value: _selectedMaterial,
                    items: [
                      const DropdownMenuItem<String>(value: '', child: Text('선택 안함')),
                      ..._inventoryMaterialValues.map((e) => DropdownMenuItem<String>(value: e, child: Text(e))),
                    ],
                    onChanged: (v) => setState(() => _selectedMaterial = v ?? ''),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _dropdownField(
                    label: '색상',
                    value: _selectedColor,
                    items: [
                      const DropdownMenuItem<String>(value: '', child: Text('선택 안함')),
                      ..._inventoryColorValues.map((e) => DropdownMenuItem<String>(value: e, child: Text(e))),
                    ],
                    onChanged: (v) => setState(() => _selectedColor = v ?? ''),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _sizeC,
                    decoration: _deco(context, '사이즈'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _weightC,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: _deco(context, '중량', suffix: 'g'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            _dropdownField(
              label: '보유 위치',
              value: _selectedOwnerUid,
              items: [
                const DropdownMenuItem<String>(value: '', child: Text('관리자 보유')),
                ...widget.staffOptions.map((e) => DropdownMenuItem<String>(value: e.uid, child: Text(e.label, overflow: TextOverflow.ellipsis))),
              ],
              onChanged: (v) => setState(() => _selectedOwnerUid = v ?? ''),
            ),
            const SizedBox(height: 12),
            _dropdownField(
              label: '분류',
              value: _selectedCategory,
              items: _inventoryCategoryLabelMap.entries
                  .map((e) => DropdownMenuItem<String>(value: e.key, child: Text(e.value)))
                  .toList(),
              onChanged: (v) => setState(() => _selectedCategory = v ?? 'none'),
            ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: _saving ? null : _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: cs.primary,
                  foregroundColor: cs.onPrimary,
                  elevation: 0,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                ),
                child: _saving
                    ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.4, color: Colors.white),
                )
                    : const Text('수정 저장', style: TextStyle(fontWeight: FontWeight.bold)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _InventoryBulkEditResult {
  final bool applyCategory;
  final String category;
  final bool applyMaterial;
  final String material;
  final bool applyColor;
  final String color;
  final bool applySize;
  final String size;
  final bool applyWeight;
  final double? weight;

  const _InventoryBulkEditResult({
    required this.applyCategory,
    required this.category,
    required this.applyMaterial,
    required this.material,
    required this.applyColor,
    required this.color,
    required this.applySize,
    required this.size,
    required this.applyWeight,
    required this.weight,
  });

  bool get hasChanges =>
      applyCategory || applyMaterial || applyColor || applySize || applyWeight;
}

class _InventoryBulkEditDialog extends StatefulWidget {
  const _InventoryBulkEditDialog({super.key});

  @override
  State<_InventoryBulkEditDialog> createState() => _InventoryBulkEditDialogState();
}

class _InventoryBulkEditDialogState extends State<_InventoryBulkEditDialog> {
  bool _applyCategory = false;
  String _category = 'none';

  bool _applyMaterial = false;
  String _material = '';

  bool _applyColor = false;
  String _color = '';

  bool _applySize = false;
  final TextEditingController _sizeC = TextEditingController();

  bool _applyWeight = false;
  final TextEditingController _weightC = TextEditingController();

  @override
  void dispose() {
    _sizeC.dispose();
    _weightC.dispose();
    super.dispose();
  }

  InputDecoration _deco(BuildContext context, String label, {String? suffix}) {
    final cs = Theme.of(context).colorScheme;
    return InputDecoration(
      labelText: label,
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
    );
  }

  Widget _sectionCheckbox(String label, bool value, ValueChanged<bool?> onChanged) {
    return CheckboxListTile(
      value: value,
      dense: true,
      contentPadding: EdgeInsets.zero,
      controlAffinity: ListTileControlAffinity.leading,
      title: Text(label, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
      onChanged: onChanged,
    );
  }

  void _submit() {
    final parsedWeight = _applyWeight
        ? double.tryParse(
      _weightC.text
          .trim()
          .replaceAll('g', '')
          .replaceAll('G', '')
          .replaceAll('그램', ''),
    )
        : null;

    if (_applyWeight && (parsedWeight == null || parsedWeight < 0)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('중량 값을 확인해주세요.')));
      return;
    }

    final result = _InventoryBulkEditResult(
      applyCategory: _applyCategory,
      category: _category,
      applyMaterial: _applyMaterial,
      material: _material,
      applyColor: _applyColor,
      color: _color,
      applySize: _applySize,
      size: _sizeC.text.trim(),
      applyWeight: _applyWeight,
      weight: parsedWeight,
    );

    if (!result.hasChanges) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('일괄 수정할 항목을 선택해주세요.')));
      return;
    }

    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      title: const Text(
        '선택 재고 일괄 수정',
        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
      ),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '체크한 항목만 선택된 재고에 동일하게 적용됩니다.',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              _sectionCheckbox(
                '분류 일괄 수정',
                _applyCategory,
                    (v) => setState(() => _applyCategory = v ?? false),
              ),
              DropdownButtonFormField<String>(
                value: _category,
                isExpanded: true,
                decoration: _deco(context, '분류'),
                items: _inventoryCategoryLabelMap.entries
                    .map((e) => DropdownMenuItem<String>(value: e.key, child: Text(e.value)))
                    .toList(),
                onChanged: _applyCategory ? (v) => setState(() => _category = v ?? 'none') : null,
              ),
              const SizedBox(height: 10),
              _sectionCheckbox(
                '재질 일괄 수정',
                _applyMaterial,
                    (v) => setState(() => _applyMaterial = v ?? false),
              ),
              DropdownButtonFormField<String>(
                value: _material,
                isExpanded: true,
                decoration: _deco(context, '재질'),
                items: [
                  const DropdownMenuItem<String>(value: '', child: Text('선택 안함')),
                  ..._inventoryMaterialValues.map((e) => DropdownMenuItem<String>(value: e, child: Text(e))),
                ],
                onChanged: _applyMaterial ? (v) => setState(() => _material = v ?? '') : null,
              ),
              const SizedBox(height: 10),
              _sectionCheckbox(
                '색상 일괄 수정',
                _applyColor,
                    (v) => setState(() => _applyColor = v ?? false),
              ),
              DropdownButtonFormField<String>(
                value: _color,
                isExpanded: true,
                decoration: _deco(context, '색상'),
                items: [
                  const DropdownMenuItem<String>(value: '', child: Text('선택 안함')),
                  ..._inventoryColorValues.map((e) => DropdownMenuItem<String>(value: e, child: Text(e))),
                ],
                onChanged: _applyColor ? (v) => setState(() => _color = v ?? '') : null,
              ),
              const SizedBox(height: 10),
              _sectionCheckbox(
                '사이즈 일괄 수정',
                _applySize,
                    (v) => setState(() => _applySize = v ?? false),
              ),
              TextField(
                controller: _sizeC,
                enabled: _applySize,
                decoration: _deco(context, '사이즈'),
              ),
              const SizedBox(height: 10),
              _sectionCheckbox(
                '중량 일괄 수정',
                _applyWeight,
                    (v) => setState(() => _applyWeight = v ?? false),
              ),
              TextField(
                controller: _weightC,
                enabled: _applyWeight,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: _deco(context, '중량', suffix: 'g'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
        ),
        ElevatedButton(
          onPressed: _submit,
          style: ElevatedButton.styleFrom(
            backgroundColor: cs.primary,
            foregroundColor: cs.onPrimary,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          ),
          child: const Text('선택 재고 수정', style: TextStyle(fontWeight: FontWeight.bold)),
        ),
      ],
    );
  }
}

class InventoryAdminPage extends StatefulWidget {
  const InventoryAdminPage({super.key});

  @override
  State<InventoryAdminPage> createState() => _InventoryAdminPageState();
}

class _InventoryAdminPageState extends State<InventoryAdminPage> {
  final TextEditingController _searchC = TextEditingController();

  _InventoryCategory _selectedCategory = _InventoryCategory.all;

  String _selectedLocation = '전체';
  String _selectedMaterial = '전체';

  DateTime? _startDate;
  DateTime? _endDate;

  static const List<String> _materialOptions = ['전체', '18K', '14K', '10K', 'Silver'];

  List<String> _locationOptions = ['전체', '관리자 보유'];
  List<_StaffLocationOption> _staffOptions = const [];
  bool _staffLoading = true;
  bool _printing = false;
  bool _bulkProcessing = false;
  final Set<String> _selectedInventoryIds = <String>{};
  final Map<String, String> _actorLabelCache = <String, String>{};

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _inventoryDocs =
  const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
  StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? _inventorySub;
  Object? _inventoryError;
  bool _inventoryReady = false;

  @override
  void initState() {
    super.initState();
    _loadStaffLocations();
    _bindInventoryStream();
  }

  @override
  void dispose() {
    _inventorySub?.cancel();
    _searchC.dispose();
    super.dispose();
  }

  Future<void> _bindInventoryStream() async {
    final query = FirebaseFirestore.instance
        .collection('inventory_items')
        .orderBy('registeredAt', descending: true);

    try {
      final cacheSnap = await query.get(const GetOptions(source: Source.cache));
      if (!mounted) return;
      if (cacheSnap.docs.isNotEmpty) {
        setState(() {
          _inventoryDocs = cacheSnap.docs;
          _inventoryReady = true;
          _inventoryError = null;
        });
      }
    } catch (_) {}

    await _inventorySub?.cancel();
    _inventorySub = safeQuerySnapshots(query).listen(
          (snap) {
        if (!mounted) return;
        setState(() {
          _inventoryDocs = snap.docs;
          _inventoryReady = true;
          _inventoryError = null;
        });
      },
      onError: (error) {
        if (!mounted) return;
        setState(() {
          _inventoryError = error;
          if (!_inventoryReady) {
            _inventoryReady = true;
          }
        });
      },
    );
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

  Future<void> _loadStaffLocations() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'staff')
          .get();

      final staffOptions = snap.docs.map((doc) {
        final data = doc.data();
        final email = (data['email'] ?? '').toString().trim();
        final name = (data['name'] ?? '').toString().trim();
        final staffId = (data['staffId'] ?? '').toString().trim();
        final label = staffId.isNotEmpty
            ? staffId
            : (name.isNotEmpty ? name : (email.isNotEmpty ? email.split('@').first : doc.id));
        return _StaffLocationOption(uid: doc.id, label: label);
      }).toList();

      if (!mounted) return;
      setState(() {
        _staffOptions = staffOptions;
        _locationOptions = ['전체', '관리자 보유', ...staffOptions.map((e) => e.label)];
        _staffLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _staffOptions = const [];
        _locationOptions = ['전체', '관리자 보유'];
        _staffLoading = false;
      });
    }
  }

  Future<String?> _resolveProductIdFromInventoryData(Map<String, dynamic> data) async {
    final direct = _pickStr(data, ['productId']).trim();
    if (direct.isNotEmpty) return direct;

    final code = _pickStr(data, ['code', 'productCode']).trim();
    if (code.isEmpty) return null;

    try {
      final productSnap = await FirebaseFirestore.instance
          .collection('products')
          .where('code', isEqualTo: code)
          .limit(1)
          .get();
      if (productSnap.docs.isNotEmpty) return productSnap.docs.first.id;
    } catch (_) {}

    try {
      final publicSnap = await FirebaseFirestore.instance
          .collection('products_public')
          .where('code', isEqualTo: code)
          .limit(1)
          .get();
      if (publicSnap.docs.isNotEmpty) return publicSnap.docs.first.id;
    } catch (_) {}

    return null;
  }

  Future<void> _syncStoredInventoryCountsForDocs(
      List<Map<String, dynamic>> docs,
      ) async {
    if (docs.isEmpty) return;

    final db = FirebaseFirestore.instance;
    final Map<String, String> productIdToCode = <String, String>{};

    for (final data in docs) {
      final productId = await _resolveProductIdFromInventoryData(data);
      if (productId == null || productId.isEmpty) continue;
      productIdToCode[productId] = _pickStr(data, ['code', 'productCode']).trim();
    }

    if (productIdToCode.isEmpty) return;

    WriteBatch batch = db.batch();
    var opCount = 0;

    Future<void> flush() async {
      if (opCount == 0) return;
      await batch.commit();
      batch = db.batch();
      opCount = 0;
    }

    for (final entry in productIdToCode.entries) {
      final productId = entry.key;
      final code = entry.value;
      var count = 0;

      try {
        final byProductId = await db
            .collection('inventory_items')
            .where('productId', isEqualTo: productId)
            .get();
        count = byProductId.docs.length;

        if (count == 0 && code.isNotEmpty) {
          final byCode = await db
              .collection('inventory_items')
              .where('code', isEqualTo: code)
              .get();
          count = byCode.docs.length;
        }
      } catch (_) {}

      final payload = <String, dynamic>{
        'stockCount': count,
        'inventoryCount': count,
        'updatedAt': FieldValue.serverTimestamp(),
      };

      batch.set(
        db.collection('products').doc(productId),
        payload,
        SetOptions(merge: true),
      );
      batch.set(
        db.collection('products_public').doc(productId),
        payload,
        SetOptions(merge: true),
      );
      opCount += 2;
      if (opCount >= 380) {
        await flush();
      }
    }

    await flush();
  }


  String _two(int n) => n.toString().padLeft(2, '0');

  String _formatRegisteredDate(DateTime dt) {
    final yy = dt.year.toString().substring(2);
    return '$yy-${_two(dt.month)}-${_two(dt.day)}';
  }

  String _dateOnly(DateTime dt) {
    return '${dt.year}-${_two(dt.month)}-${_two(dt.day)}';
  }

  String _pickStr(Map<String, dynamic> d, List<String> keys, {String fallback = ''}) {
    for (final k in keys) {
      final v = d[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return fallback;
  }

  double _pickDouble(Map<String, dynamic> d, List<String> keys, {double fallback = 0}) {
    for (final k in keys) {
      final v = d[k];
      if (v is num) return v.toDouble();
      final s = v?.toString().trim() ?? '';
      if (s.isEmpty) continue;
      final parsed = double.tryParse(
        s.replaceAll('g', '').replaceAll('G', '').replaceAll('그램', '').trim(),
      );
      if (parsed != null) return parsed;
    }
    return fallback;
  }

  DateTime? _pickDateTime(Map<String, dynamic> d, List<String> keys) {
    for (final k in keys) {
      final v = d[k];
      if (v is Timestamp) return v.toDate();
      if (v is DateTime) return v;
    }
    return null;
  }

  String _formatWeight(double g) {
    if (g <= 0) return '0g';
    final fixed = g.toStringAsFixed(3);
    final trimmed = fixed.contains('.')
        ? fixed.replaceFirst(RegExp(r'\.?0+$'), '')
        : fixed;
    return '${trimmed}g';
  }

  String _formatDateTime(DateTime? dt) {
    if (dt == null) return '-';
    return '${dt.year}-${_two(dt.month)}-${_two(dt.day)} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  String _categoryLabel(_InventoryCategory c) {
    switch (c) {
      case _InventoryCategory.all:
        return '전체 분류';
      case _InventoryCategory.necklace:
        return '목걸이';
      case _InventoryCategory.ring:
        return '반지';
      case _InventoryCategory.bracelet:
        return '팔찌';
      case _InventoryCategory.earring:
        return '귀걸이';
      case _InventoryCategory.none:
        return '기타(none)';
    }
  }

  String _categoryValue(_InventoryCategory c) {
    switch (c) {
      case _InventoryCategory.all:
        return '';
      case _InventoryCategory.necklace:
        return 'necklace';
      case _InventoryCategory.ring:
        return 'ring';
      case _InventoryCategory.bracelet:
        return 'bracelet';
      case _InventoryCategory.earring:
        return 'earring';
      case _InventoryCategory.none:
        return 'none';
    }
  }

  Future<void> _openRegisterPage() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const InventoryRegisterPage()),
    );
    if (!mounted) return;
    setState(() {});
  }

  Future<void> _pickStartDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _startDate ?? _endDate ?? now,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 3),
      helpText: '시작 날짜 선택',
    );
    if (picked == null) return;
    setState(() {
      _startDate = DateTime(picked.year, picked.month, picked.day);
      if (_endDate != null && _endDate!.isBefore(_startDate!)) {
        _endDate = _startDate;
      }
    });
  }

  Future<void> _pickEndDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _endDate ?? _startDate ?? now,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 3),
      helpText: '종료 날짜 선택',
    );
    if (picked == null) return;
    setState(() {
      _endDate = DateTime(picked.year, picked.month, picked.day);
      if (_startDate != null && _startDate!.isAfter(_endDate!)) {
        _startDate = _endDate;
      }
    });
  }

  void _clearDateFilter() {
    setState(() {
      _startDate = null;
      _endDate = null;
    });
  }

  bool _matchesDateRange(DateTime? value) {
    if (value == null) return _startDate == null && _endDate == null;
    final day = DateTime(value.year, value.month, value.day);

    if (_startDate != null) {
      final start = DateTime(_startDate!.year, _startDate!.month, _startDate!.day);
      if (day.isBefore(start)) return false;
    }
    if (_endDate != null) {
      final end = DateTime(_endDate!.year, _endDate!.month, _endDate!.day);
      if (day.isAfter(end)) return false;
    }
    return true;
  }

  String _pdfSafeValue(String value) {
    final v = value.trim();
    return v.isEmpty ? '-' : v;
  }

  String _formatKoreanDate(DateTime dt) {
    return '${dt.year}년 ${dt.month}월 ${dt.day}일';
  }

  String _displayCategoryLabel(Map<String, dynamic> d) {
    final label = _pickStr(d, ['categoryLabel']);
    if (label.isNotEmpty) return label;

    final raw = _pickStr(d, ['category']);
    if (raw.isEmpty) return '-';

    final normalized = _normalizeInventoryCategory(raw);
    return _inventoryCategoryLabelMap[normalized] ?? raw;
  }

  bool _isAdminOwned(Map<String, dynamic> d) {
    final ownerUid = _pickStr(d, ['stockOwnerUid']);
    final ownerLabel = _pickStr(
      d,
      ['stockOwnerLabel', 'stockTypeLabel'],
      fallback: '관리자 보유',
    );

    if (ownerUid.isNotEmpty) return false;
    if (ownerLabel.isEmpty || ownerLabel == '-' || ownerLabel == '관리자 보유' || ownerLabel == '관리자') {
      return true;
    }
    return false;
  }

  String _inventoryStatusLabelFromData(Map<String, dynamic> d) {
    final rawStatus = _normalizeInventoryStatus(
      _pickStr(d, ['status', 'inventoryStatus', 'returnStatus']),
    );

    if (!_isAdminOwned(d)) {
      if (rawStatus == '반납중') return '반납중';
      return '보유중';
    }

    if (rawStatus == '반납 완료') return '반납 완료';
    if (rawStatus == '반납중') return '반납중';
    return '-';
  }

  bool _canCompleteReturn(Map<String, dynamic> d) {
    return _inventoryStatusLabelFromData(d) == '반납중';
  }

  bool _isEmployeeOwned(Map<String, dynamic> d) {
    return !_isAdminOwned(d);
  }

  Future<pw.Font> _loadPdfFont(String assetPath) async {
    final data = await rootBundle.load(assetPath);
    return pw.Font.ttf(data);
  }

  Future<String> _currentPrintOwnerLabel() async {
    if (_selectedLocation != '전체') {
      return _selectedLocation;
    }

    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return '관리자';

    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .get();
      final data = snap.data();
      if (data != null) {
        return _deriveUserLabel(data, user.uid);
      }
    } catch (_) {}

    final email = (user.email ?? '').trim();
    if (email.isNotEmpty) {
      final at = email.indexOf('@');
      return at > 0 ? email.substring(0, at) : email;
    }

    return '관리자';
  }

  Future<Uint8List> _buildInventoryPdfBytes({
    required List<_PrintableInventoryRow> rows,
    required String ownerLabel,
    required DateTime printedAt,
    required _PrintOrientation orientation,
  }) async {
    final baseFont = await _loadPdfFont('assets/fonts/NotoSansKR-Regular.ttf');
    final boldFont = await _loadPdfFont('assets/fonts/NotoSansKR-Bold.ttf');

    final isPortrait = orientation == _PrintOrientation.portrait;
    final pdf = pw.Document();
    pdf.addPage(
      pw.MultiPage(
        pageFormat: isPortrait ? PdfPageFormat.a4 : PdfPageFormat.a4.landscape,
        margin: pw.EdgeInsets.fromLTRB(
          isPortrait ? 12 : 20,
          16,
          isPortrait ? 12 : 20,
          20,
        ),
        theme: pw.ThemeData.withFont(
          base: baseFont,
          bold: boldFont,
        ),
        build: (context) => [
          pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                '$ownerLabel 재고',
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: isPortrait ? 15 : 18,
                ),
              ),
              pw.Text(
                '출력일: ${_formatKoreanDate(printedAt)}',
                style: pw.TextStyle(
                  font: baseFont,
                  fontSize: isPortrait ? 8.5 : 10,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headers: const ['번호', '품번', '분류', '재질', '색상', '사이즈', '중량', '보유 위치', '등록일', '상태'],
            data: rows
                .map(
                  (row) => [
                row.no.toString(),
                _pdfSafeValue(row.code),
                _pdfSafeValue(row.category),
                _pdfSafeValue(row.material),
                _pdfSafeValue(row.color),
                _pdfSafeValue(row.size),
                _pdfSafeValue(row.weight),
                _pdfSafeValue(row.location),
                _pdfSafeValue(row.registeredAt),
                _pdfSafeValue(row.status),
              ],
            )
                .toList(),
            headerStyle: pw.TextStyle(
              font: boldFont,
              fontSize: isPortrait ? 6.8 : 8.0,
            ),
            cellStyle: pw.TextStyle(
              font: baseFont,
              fontSize: isPortrait ? 6.2 : 7.2,
            ),
            headerDecoration: const pw.BoxDecoration(
              color: PdfColors.grey300,
            ),
            cellPadding: pw.EdgeInsets.symmetric(
              horizontal: isPortrait ? 2.5 : 4,
              vertical: isPortrait ? 4 : 5,
            ),
            border: pw.TableBorder.all(
              color: PdfColors.grey500,
              width: 0.5,
            ),
            cellAlignment: pw.Alignment.centerLeft,
            columnWidths: isPortrait
                ? {
              0: const pw.FixedColumnWidth(22),
              1: const pw.FlexColumnWidth(1.8),
              2: const pw.FlexColumnWidth(1.0),
              3: const pw.FlexColumnWidth(0.75),
              4: const pw.FlexColumnWidth(0.7),
              5: const pw.FlexColumnWidth(0.7),
              6: const pw.FlexColumnWidth(0.8),
              7: const pw.FlexColumnWidth(1.2),
              8: const pw.FlexColumnWidth(0.9),
              9: const pw.FlexColumnWidth(0.9),
              10: const pw.FlexColumnWidth(0.7),
            }
                : {
              0: const pw.FixedColumnWidth(28),
              1: const pw.FlexColumnWidth(2.1),
              2: const pw.FlexColumnWidth(1.2),
              3: const pw.FlexColumnWidth(0.9),
              4: const pw.FlexColumnWidth(0.8),
              5: const pw.FlexColumnWidth(0.8),
              6: const pw.FlexColumnWidth(0.9),
              7: const pw.FlexColumnWidth(1.5),
              8: const pw.FlexColumnWidth(1.0),
              9: const pw.FlexColumnWidth(1.0),
              10: const pw.FlexColumnWidth(0.8),
            },
          ),
        ],
      ),
    );

    return pdf.save();
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _applyInventoryFilters(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final q = _searchC.text.trim().toLowerCase();

    return docs.where((doc) {
      final d = doc.data();
      final code = _pickStr(d, ['code']).toLowerCase();
      final material = _pickStr(d, ['material']).toLowerCase();
      final color = _pickStr(d, ['color']).toLowerCase();
      final size = _pickStr(d, ['size']).toLowerCase();
      final category = _pickStr(d, ['category']).toLowerCase();
      final categoryLabel = _pickStr(d, ['categoryLabel']).toLowerCase();
      final stockOwnerLabel = _pickStr(d, ['stockOwnerLabel', 'stockTypeLabel'], fallback: '관리자 보유');
      final registeredAt = (d['registeredAt'] as Timestamp?)?.toDate();

      final searchOk = q.isEmpty ||
          code.contains(q) ||
          material.contains(q) ||
          color.contains(q) ||
          size.contains(q) ||
          category.contains(q) ||
          categoryLabel.contains(q) ||
          stockOwnerLabel.toLowerCase().contains(q);
      final categoryOk = _selectedCategory == _InventoryCategory.all || category == _categoryValue(_selectedCategory) || category == _categoryLabel(_selectedCategory);
      final materialOk = _selectedMaterial == '전체' || material == _selectedMaterial.toLowerCase();
      final locationOk = _selectedLocation == '전체' || stockOwnerLabel == _selectedLocation;
      final dateOk = _matchesDateRange(registeredAt);

      return searchOk && categoryOk && materialOk && locationOk && dateOk;
    }).toList();
  }

  bool _isInventorySelected(String docId) {
    return _selectedInventoryIds.contains(docId);
  }

  void _toggleInventorySelection(String docId, bool selected) {
    setState(() {
      if (selected) {
        _selectedInventoryIds.add(docId);
      } else {
        _selectedInventoryIds.remove(docId);
      }
    });
  }

  void _toggleSelectAllInventoryDocs(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    if (docs.isEmpty) return;
    final allSelected = docs.every((doc) => _selectedInventoryIds.contains(doc.id));
    setState(() {
      if (allSelected) {
        for (final doc in docs) {
          _selectedInventoryIds.remove(doc.id);
        }
      } else {
        for (final doc in docs) {
          _selectedInventoryIds.add(doc.id);
        }
      }
    });
  }

  void _clearSelectedInventoryIds() {
    if (_selectedInventoryIds.isEmpty) return;
    setState(() => _selectedInventoryIds.clear());
  }

  List<QueryDocumentSnapshot<Map<String, dynamic>>> _selectedInventoryDocs() {
    if (_selectedInventoryIds.isEmpty) {
      return const <QueryDocumentSnapshot<Map<String, dynamic>>>[];
    }
    return _inventoryDocs
        .where((doc) => _selectedInventoryIds.contains(doc.id))
        .toList(growable: false);
  }

  Future<void> _openBulkEditSelected() async {
    final selectedDocs = _selectedInventoryDocs();
    if (selectedDocs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('먼저 수정할 재고를 선택해주세요.')));
      return;
    }

    final result = await showDialog<_InventoryBulkEditResult>(
      context: context,
      builder: (context) => const _InventoryBulkEditDialog(),
    );

    if (result == null || !result.hasChanges) return;
    await _applyBulkEditSelected(result, selectedDocs);
  }

  Future<void> _applyBulkEditSelected(
      _InventoryBulkEditResult result,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) async {
    if (_bulkProcessing) return;

    setState(() => _bulkProcessing = true);
    try {
      final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final actorLabel = await _currentActorLabel();
      final db = FirebaseFirestore.instance;
      WriteBatch batch = db.batch();
      var opCount = 0;
      var changedCount = 0;

      Future<void> flush() async {
        if (opCount == 0) return;
        await batch.commit();
        batch = db.batch();
        opCount = 0;
      }

      for (final doc in docs) {
        final data = doc.data();
        final payload = <String, dynamic>{};
        final changes = <Map<String, dynamic>>[];

        void addChange(String field, dynamic from, dynamic to) {
          final fromText = (from ?? '').toString().trim();
          final toText = (to ?? '').toString().trim();
          if (fromText == toText) return;
          changes.add({'field': field, 'from': fromText, 'to': toText});
        }

        if (result.applyCategory) {
          final nextCategory = result.category.isEmpty ? 'none' : result.category;
          final nextCategoryLabel = _inventoryCategoryLabelMap[nextCategory] ?? '기타(none)';
          addChange(
            'category',
            _pickStr(data, ['category', 'categoryLabel'], fallback: 'none'),
            nextCategory,
          );
          payload['category'] = nextCategory;
          payload['categoryLabel'] = nextCategoryLabel;
        }

        if (result.applyMaterial) {
          addChange('material', _pickStr(data, ['material']), result.material);
          payload['material'] = result.material;
        }

        if (result.applyColor) {
          addChange('color', _pickStr(data, ['color']), result.color);
          payload['color'] = result.color;
        }

        if (result.applySize) {
          addChange('size', _pickStr(data, ['size']), result.size);
          payload['size'] = result.size;
        }

        if (result.applyWeight && result.weight != null) {
          addChange(
            'weight',
            _pickDouble(data, ['weight']).toString(),
            result.weight.toString(),
          );
          payload['weight'] = result.weight;
        }

        if (changes.isEmpty) continue;

        payload['updatedAt'] = FieldValue.serverTimestamp();
        payload['lastEditedByUid'] = actorUid;
        payload['lastEditedByLabel'] = actorLabel;
        payload['editHistory'] = FieldValue.arrayUnion([
          {
            'editedAt': Timestamp.now(),
            'editedByUid': actorUid,
            'editedByLabel': actorLabel,
            'changes': changes,
          }
        ]);

        batch.set(
          db.collection('inventory_items').doc(doc.id),
          payload,
          SetOptions(merge: true),
        );
        changedCount++;
        opCount++;
        if (opCount >= 400) {
          await flush();
        }
      }

      await flush();

      if (!mounted) return;
      setState(() => _selectedInventoryIds.clear());
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('선택 재고 ${changedCount}건을 일괄 수정했습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('일괄 수정 실패: $e')));
    } finally {
      if (mounted) {
        setState(() => _bulkProcessing = false);
      }
    }
  }


  Future<void> _completeSelectedReturns() async {
    final selectedDocs = _selectedInventoryDocs();
    if (selectedDocs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('먼저 반납 완료 처리할 재고를 선택해주세요.')));
      return;
    }

    final completableDocs = selectedDocs
        .where((doc) => _canCompleteReturn(doc.data()))
        .toList(growable: false);
    final skippedCount = selectedDocs.length - completableDocs.length;

    if (completableDocs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('선택한 재고 중 반납 완료 처리할 수 있는 항목이 없습니다.')));
      return;
    }

    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text('선택 일괄 반납 완료', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: Text(
            skippedCount > 0
                ? '선택한 재고 중 반납중 ${completableDocs.length}건을 반납 완료 처리하시겠습니까?\n반납중이 아닌 ${skippedCount}건은 제외됩니다.'
                : '선택한 재고 ${completableDocs.length}건을 반납 완료 처리하시겠습니까?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.secondary,
                foregroundColor: cs.onSecondary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: const Text('반납 완료', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (ok != true) return;
    if (_bulkProcessing) return;

    setState(() => _bulkProcessing = true);
    try {
      final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final actorLabel = await _currentActorLabel();
      final db = FirebaseFirestore.instance;
      WriteBatch batch = db.batch();
      var opCount = 0;

      Future<void> flush() async {
        if (opCount == 0) return;
        await batch.commit();
        batch = db.batch();
        opCount = 0;
      }

      for (final doc in completableDocs) {
        final data = doc.data();
        final prevOwnerLabel = _pickStr(
          data,
          ['stockOwnerLabel', 'stockTypeLabel'],
          fallback: '관리자 보유',
        );
        final prevStatus = _inventoryStatusLabelFromData(data);
        final changes = <Map<String, dynamic>>[];

        void addChange(String field, String from, String to) {
          if (from.trim() == to.trim()) return;
          changes.add({'field': field, 'from': from, 'to': to});
        }

        addChange('stockOwnerLabel', prevOwnerLabel, '관리자 보유');
        addChange('status', prevStatus, '반납 완료');

        final payload = <String, dynamic>{
          'stockOwnerUid': '',
          'stockOwnerLabel': '관리자 보유',
          'stockTypeLabel': '관리자 보유',
          'status': '반납 완료',
          'returnCompletedAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
          'lastEditedByUid': actorUid,
          'lastEditedByLabel': actorLabel,
          'returnCompletedByUid': actorUid,
          'returnCompletedByLabel': actorLabel,
        };

        if (changes.isNotEmpty) {
          payload['editHistory'] = FieldValue.arrayUnion([
            {
              'editedAt': Timestamp.now(),
              'editedByUid': actorUid,
              'editedByLabel': actorLabel,
              'changes': changes,
            }
          ]);
        }

        batch.set(
          db.collection('inventory_items').doc(doc.id),
          payload,
          SetOptions(merge: true),
        );
        opCount++;
        if (opCount >= 400) {
          await flush();
        }
      }

      await flush();

      if (!mounted) return;
      setState(() => _selectedInventoryIds.clear());
      final message = skippedCount > 0
          ? '반납중 ${completableDocs.length}건을 반납 완료 처리했습니다. 제외 ${skippedCount}건'
          : '선택 재고 ${completableDocs.length}건을 반납 완료 처리했습니다.';
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('선택 반납 완료 처리 실패: $e')));
    } finally {
      if (mounted) {
        setState(() => _bulkProcessing = false);
      }
    }
  }

  Future<void> _deleteSelectedInventoryItems() async {
    final selectedDocs = _selectedInventoryDocs();
    if (selectedDocs.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('먼저 삭제할 재고를 선택해주세요.')));
      return;
    }

    final employeeHeldDocs = selectedDocs.where((doc) => _isEmployeeOwned(doc.data())).toList(growable: false);
    if (employeeHeldDocs.isNotEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('직원이 보유중인 재고 ${employeeHeldDocs.length}건은 삭제할 수 없습니다.'),
          ),
        );
      return;
    }

    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text('선택 재고 삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: Text('선택한 재고 ${selectedDocs.length}건을 삭제하시겠습니까?\n삭제 후 복구는 직접 다시 등록해야 합니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.error,
                foregroundColor: cs.onError,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: const Text('삭제', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (ok != true) return;
    if (_bulkProcessing) return;

    setState(() => _bulkProcessing = true);
    try {
      final db = FirebaseFirestore.instance;
      WriteBatch batch = db.batch();
      var opCount = 0;

      Future<void> flush() async {
        if (opCount == 0) return;
        await batch.commit();
        batch = db.batch();
        opCount = 0;
      }

      for (final doc in selectedDocs) {
        batch.delete(db.collection('inventory_items').doc(doc.id));
        opCount++;
        if (opCount >= 400) {
          await flush();
        }
      }

      await flush();
      await _syncStoredInventoryCountsForDocs(
        selectedDocs.map((e) => e.data()).toList(growable: false),
      );

      if (!mounted) return;
      setState(() => _selectedInventoryIds.clear());
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('선택 재고 ${selectedDocs.length}건을 삭제했습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('선택 삭제 실패: $e')));
    } finally {
      if (mounted) {
        setState(() => _bulkProcessing = false);
      }
    }
  }

  Widget _selectionActionBar(
      BuildContext context,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      bool isMobile,
      ) {
    final cs = Theme.of(context).colorScheme;
    final selectedCount = _selectedInventoryIds.length;
    final visibleCount = docs.length;
    final visibleSelectedCount = docs.where((doc) => _selectedInventoryIds.contains(doc.id)).length;
    final allVisibleSelected = visibleCount > 0 && visibleSelectedCount == visibleCount;

    final selectAllButton = OutlinedButton.icon(
      onPressed: (_bulkProcessing || visibleCount == 0)
          ? null
          : () => _toggleSelectAllInventoryDocs(docs),
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 38),
        foregroundColor: cs.onSurface,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: Icon(
        allVisibleSelected ? Icons.check_box : Icons.check_box_outline_blank,
        size: 16,
      ),
      label: Text(
        allVisibleSelected ? '현재 목록 선택 해제' : '현재 목록 전체 선택',
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    final bulkEditButton = ElevatedButton.icon(
      onPressed: (_bulkProcessing || selectedCount == 0) ? null : _openBulkEditSelected,
      style: ElevatedButton.styleFrom(
        backgroundColor: cs.primary,
        foregroundColor: cs.onPrimary,
        elevation: 0,
        minimumSize: const Size(0, 38),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: _bulkProcessing
          ? const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
      )
          : const Icon(Icons.edit_outlined, size: 16),
      label: const Text('선택 일괄 수정', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

    final bulkReturnCompleteButton = OutlinedButton.icon(
      onPressed: (_bulkProcessing || selectedCount == 0) ? null : _completeSelectedReturns,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 38),
        foregroundColor: cs.secondary,
        side: BorderSide(color: cs.secondary.withOpacity(0.35)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: const Icon(Icons.assignment_turned_in_outlined, size: 16),
      label: const Text('선택 반납 완료', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

    final bulkDeleteButton = OutlinedButton.icon(
      onPressed: (_bulkProcessing || selectedCount == 0) ? null : _deleteSelectedInventoryItems,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 38),
        foregroundColor: cs.error,
        side: BorderSide(color: cs.error.withOpacity(0.35)),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      icon: const Icon(Icons.delete_outline, size: 16),
      label: const Text('선택 삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

    final clearButton = TextButton(
      onPressed: selectedCount == 0 ? null : _clearSelectedInventoryIds,
      child: const Text('선택 해제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

    final infoText = selectedCount > 0
        ? '선택 ${selectedCount}건 / 현재 목록 ${visibleCount}건'
        : '현재 목록 ${visibleCount}건';

    if (isMobile) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: cs.surface,
          borderRadius: BorderRadius.circular(4),
          border: Border.all(color: cs.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              infoText,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                selectAllButton,
                bulkEditButton,
                bulkReturnCompleteButton,
                bulkDeleteButton,
                clearButton,
              ],
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: cs.outlineVariant),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              infoText,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: Row(children: [selectAllButton, const SizedBox(width: 8), bulkEditButton, const SizedBox(width: 8), bulkReturnCompleteButton, const SizedBox(width: 8), bulkDeleteButton, const SizedBox(width: 8), clearButton]))),
        ],
      ),
    );
  }

  List<_PrintableInventoryRow> _buildPrintableInventoryRows(
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final filtered = _applyInventoryFilters(docs);

    return List.generate(filtered.length, (index) {
      final d = filtered[index].data();
      final stockType = _pickStr(
        d,
        ['stockOwnerLabel', 'stockTypeLabel'],
        fallback: '관리자 보유',
      );
      final registeredAt = (d['registeredAt'] as Timestamp?)?.toDate();

      return _PrintableInventoryRow(
        no: index + 1,
        code: _pickStr(d, ['code'], fallback: '-'),
        category: _displayCategoryLabel(d),
        material: _pickStr(d, ['material'], fallback: '-'),
        color: _pickStr(d, ['color'], fallback: '-'),
        size: _pickStr(d, ['size'], fallback: '-'),
        weight: _formatWeight(_pickDouble(d, ['weight'])),
        location: stockType,
        registeredAt: registeredAt == null ? '-' : _formatRegisteredDate(registeredAt),
        status: _inventoryStatusLabelFromData(d),
      );
    });
  }

  Future<void> _printInventoryList() async {
    if (_printing) return;

    setState(() => _printing = true);
    try {
      final snap = await FirebaseFirestore.instance
          .collection('inventory_items')
          .orderBy('registeredAt', descending: true)
          .get();

      final rows = _buildPrintableInventoryRows(snap.docs);
      if (rows.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('인쇄할 재고 목록이 없습니다.')));
        return;
      }

      final ownerLabel = await _currentPrintOwnerLabel();
      if (!mounted) return;

      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) {
          final media = MediaQuery.of(dialogContext).size;
          final dialogWidth = math.min(media.width - 24, 1160.0);
          final dialogHeight = math.min(media.height - 24, 940.0);
          final cs = Theme.of(dialogContext).colorScheme;
          var selectedOrientation = _PrintOrientation.portrait;

          return StatefulBuilder(
            builder: (context, setPreviewState) {
              Future<Uint8List> buildPdf() {
                return _buildInventoryPdfBytes(
                  rows: rows,
                  ownerLabel: ownerLabel,
                  printedAt: DateTime.now(),
                  orientation: selectedOrientation,
                );
              }

              Widget orientationButton(
                  _PrintOrientation value,
                  String label,
                  IconData icon,
                  ) {
                final selected = selectedOrientation == value;
                return InkWell(
                  onTap: () => setPreviewState(() => selectedOrientation = value),
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    height: 36,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: selected ? cs.primary.withOpacity(0.10) : cs.surface,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: selected ? cs.primary : cs.outlineVariant,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(icon, size: 16, color: selected ? cs.primary : cs.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Text(
                          label,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: selected ? cs.primary : cs.onSurface,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              return Dialog(
                insetPadding: const EdgeInsets.all(12),
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
                child: SizedBox(
                  width: dialogWidth,
                  height: dialogHeight,
                  child: Column(
                    children: [
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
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
                              onPressed: () => Navigator.of(dialogContext).pop(),
                              icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '인쇄 미리보기',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: cs.onSurface,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: [
                                      orientationButton(
                                        _PrintOrientation.portrait,
                                        '세로',
                                        Icons.stay_current_portrait,
                                      ),
                                      orientationButton(
                                        _PrintOrientation.landscape,
                                        '가로',
                                        Icons.stay_current_landscape,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: '닫기',
                              onPressed: () => Navigator.of(dialogContext).pop(),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Container(
                          color: cs.surfaceContainerLowest,
                          child: PdfPreview(
                            build: (format) async => buildPdf(),
                            allowPrinting: false,
                            allowSharing: false,
                            canChangeOrientation: false,
                            canChangePageFormat: false,
                            canDebug: false,
                            useActions: false,
                            maxPageWidth: selectedOrientation == _PrintOrientation.portrait ? 700 : 980,
                            loadingWidget: const Center(
                              child: CircularProgressIndicator(),
                            ),
                            onError: (context, error) {
                              return Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    '미리보기를 불러오지 못했습니다\n$error',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: cs.onSurface,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                        decoration: BoxDecoration(
                          color: cs.surface,
                          border: Border(
                            top: BorderSide(color: cs.outlineVariant),
                          ),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.of(dialogContext).pop(),
                              child: const Text(
                                '닫기',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () async {
                                await Printing.layoutPdf(
                                  onLayout: (_) async => buildPdf(),
                                );
                              },
                              icon: const Icon(Icons.print_outlined, size: 18),
                              label: const Text(
                                '인쇄',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('인쇄 실패: $e')));
    } finally {
      if (mounted) {
        setState(() => _printing = false);
      }
    }
  }


  bool _looksLikeUid(String value) {
    final v = value.trim();
    return v.length >= 20 && !v.contains("@") && RegExp(r"^[A-Za-z0-9_-]+$").hasMatch(v);
  }

  String _deriveUserLabel(Map<String, dynamic> data, String fallbackUid) {
    final staffId = (data["staffId"] ?? "").toString().trim();
    if (staffId.isNotEmpty) return staffId;

    final name = (data["name"] ?? "").toString().trim();
    if (name.isNotEmpty) return name;

    final email = (data["email"] ?? "").toString().trim();
    if (email.isNotEmpty) {
      final at = email.indexOf("@");
      return at > 0 ? email.substring(0, at) : email;
    }

    return fallbackUid.length > 6 ? fallbackUid.substring(0, 6) : fallbackUid;
  }

  Future<String> _resolveActorLabel(String raw) async {
    final value = raw.trim();
    if (value.isEmpty || value == "-") return "-";

    final at = value.indexOf("@");
    if (at > 0) return value.substring(0, at);

    if (_actorLabelCache.containsKey(value)) return _actorLabelCache[value]!;

    if (!_looksLikeUid(value)) {
      _actorLabelCache[value] = value;
      return value;
    }

    try {
      final snap = await FirebaseFirestore.instance.collection("users").doc(value).get();
      final data = snap.data();
      if (data != null) {
        final label = _deriveUserLabel(data, value);
        _actorLabelCache[value] = label;
        return label;
      }
    } catch (_) {}

    final fallback = value.length > 6 ? value.substring(0, 6) : value;
    _actorLabelCache[value] = fallback;
    return fallback;
  }

  Future<String> _resolveActorFromKeys(
      Map<String, dynamic> d,
      List<String> keys, {
        String fallback = "-",
      }) async {
    for (final k in keys) {
      final v = d[k];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isEmpty) continue;
      return _resolveActorLabel(s);
    }
    return fallback;
  }

  Future<String> _inventoryMetaTooltipAsync(Map<String, dynamic> d) async {
    final lines = <String>[];

    final registeredBy = await _resolveActorFromKeys(
      d,
      ["registeredByLabel", "registeredByName", "registeredByEmail", "registeredByUid", "registeredBy"],
      fallback: "-",
    );
    final registeredAt = _pickDateTime(d, ["registeredAt", "createdAt"]);

    lines.add("등록자: $registeredBy");
    lines.add("등록일: ${_formatDateTime(registeredAt)}");

    final history = (d["editHistory"] as List?) ?? const [];
    if (history.isEmpty) {
      final lastEditedBy = await _resolveActorFromKeys(
        d,
        ["lastEditedByLabel", "lastEditedByName", "lastEditedByUid"],
        fallback: "-",
      );
      final updatedAt = _pickDateTime(d, ["updatedAt"]);
      lines.add("");
      lines.add("수정이력 없음");
      lines.add("최근 수정자: $lastEditedBy");
      lines.add("최근 수정일: ${_formatDateTime(updatedAt)}");
      return lines.join("\n");
    }

    lines.add("");
    lines.add("수정이력");

    final recent = history.reversed.take(3);
    for (final item in recent) {
      if (item is! Map) continue;
      final map = Map<String, dynamic>.from(item as Map);
      final editedBy = await _resolveActorLabel((map["editedByLabel"] ?? map["editedByName"] ?? map["editedByUid"] ?? "-").toString());
      final editedAt = map["editedAt"] is Timestamp
          ? (map["editedAt"] as Timestamp).toDate()
          : (map["editedAt"] is DateTime ? map["editedAt"] as DateTime : null);
      lines.add("• ${_formatDateTime(editedAt)} / $editedBy");

      final changes = map["changes"];
      if (changes is List) {
        for (final change in changes.take(5)) {
          if (change is! Map) continue;
          final c = Map<String, dynamic>.from(change as Map);
          final field = (c["field"] ?? "-").toString();
          final from = (c["from"] ?? "-").toString();
          final to = (c["to"] ?? "-").toString();
          lines.add("   - $field: $from → $to");
        }
      }
    }

    return lines.join("\n");
  }


  Future<void> _completeReturn(String docId, Map<String, dynamic> data) async {
    final cs = Theme.of(context).colorScheme;
    final code = _pickStr(data, ['code'], fallback: '-');
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text(
            '반납 완료 처리',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          content: Text('$code 물건을 관리자 보유로 반납 완료 처리하시겠습니까?'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
              ),
              child: const Text('OK', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    try {
      final actorUid = FirebaseAuth.instance.currentUser?.uid ?? '';
      final actorLabel = await _currentActorLabel();
      final prevOwnerLabel = _pickStr(
        data,
        ['stockOwnerLabel', 'stockTypeLabel'],
        fallback: '관리자 보유',
      );
      final prevStatus = _inventoryStatusLabelFromData(data);
      final changes = <Map<String, dynamic>>[];

      void addChange(String field, String from, String to) {
        if (from.trim() == to.trim()) return;
        changes.add({'field': field, 'from': from, 'to': to});
      }

      addChange('stockOwnerLabel', prevOwnerLabel, '관리자 보유');
      addChange('status', prevStatus, '반납 완료');

      final payload = <String, dynamic>{
        'stockOwnerUid': '',
        'stockOwnerLabel': '관리자 보유',
        'stockTypeLabel': '관리자 보유',
        'status': '반납 완료',
        'returnCompletedAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
        'lastEditedByUid': actorUid,
        'lastEditedByLabel': actorLabel,
        'returnCompletedByUid': actorUid,
        'returnCompletedByLabel': actorLabel,
      };

      if (changes.isNotEmpty) {
        payload['editHistory'] = FieldValue.arrayUnion([
          {
            'editedAt': Timestamp.now(),
            'editedByUid': actorUid,
            'editedByLabel': actorLabel,
            'changes': changes,
          }
        ]);
      }

      await FirebaseFirestore.instance
          .collection('inventory_items')
          .doc(docId)
          .set(payload, SetOptions(merge: true));

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('반납 완료 처리되었습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text('반납 완료 처리 실패: $e')));
    }
  }

  Future<void> _deleteInventoryItem(
      String docId,
      String code,
      Map<String, dynamic> data,
      ) async {
    if (_isEmployeeOwned(data)) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('직원이 보유중인 재고는 삭제할 수 없습니다.')));
      return;
    }

    final cs = Theme.of(context).colorScheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          title: const Text('재고 삭제', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          content: Text('$code 재고를 삭제하시겠습니까?\n삭제 후 복구는 직접 다시 등록해야 합니다.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text('취소', style: TextStyle(color: cs.onSurfaceVariant)),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(context, true),
              style: ElevatedButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, elevation: 0, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4))),
              child: const Text('삭제', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        );
      },
    );

    if (ok != true) return;

    try {
      await FirebaseFirestore.instance.collection('inventory_items').doc(docId).delete();
      await _syncStoredInventoryCountsForDocs(<Map<String, dynamic>>[data]);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('재고가 삭제되었습니다.')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('삭제 실패: $e')));
    }
  }

  Future<void> _openEditSheet(String docId, Map<String, dynamic> data) async {
    final updated = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return _InventoryEditDialog(
          docId: docId,
          data: data,
          staffOptions: _staffOptions,
          pickStr: _pickStr,
          pickDouble: _pickDouble,
        );
      },
    );

    if (updated == true && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('재고 정보가 수정되었습니다.')));
      setState(() {});
    }
  }

  Widget _responsivePage(BuildContext context, Widget child) {
    return child;
  }

  bool _useCompactDesktopTable(double width) => width < 1260;

  Widget _tableHeaderCell(
      BuildContext context,
      String text, {
        required int flex,
        TextAlign align = TextAlign.left,
        bool showRightBorder = true,
        double fontSize = 13,
      }) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      flex: flex,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            right: showRightBorder ? BorderSide(color: cs.outlineVariant) : BorderSide.none,
          ),
        ),
        alignment: align == TextAlign.center ? Alignment.center : Alignment.centerLeft,
        child: Text(
          text,
          textAlign: align,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          softWrap: false,
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: cs.onSurface,
            fontSize: fontSize,
          ),
        ),
      ),
    );
  }

  Widget _tableBodyCell(
      BuildContext context,
      Widget child, {
        required int flex,
        bool showRightBorder = true,
        Alignment alignment = Alignment.centerLeft,
        EdgeInsetsGeometry padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      }) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      flex: flex,
      child: Container(
        padding: padding,
        alignment: alignment,
        decoration: BoxDecoration(
          border: Border(
            right: showRightBorder ? BorderSide(color: cs.outlineVariant.withOpacity(0.85)) : BorderSide.none,
          ),
        ),
        child: child,
      ),
    );
  }

  Widget _buildDropdown<T>({
    required T value,
    required List<DropdownMenuItem<T>> items,
    ValueChanged<T?>? onChanged,
    required double width,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(color: cs.surface, border: Border.all(color: cs.outlineVariant), borderRadius: BorderRadius.circular(4)),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          isExpanded: true,
          icon: Icon(Icons.arrow_drop_down, size: 20, color: cs.onSurfaceVariant),
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: cs.onSurface),
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _dateButton({required String label, required String value, required VoidCallback onTap}) {
    final cs = Theme.of(context).colorScheme;
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        foregroundColor: cs.onSurface,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
      child: Text('$label $value', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );
  }

  Widget _topBar(BuildContext context, bool isMobile) {
    final cs = Theme.of(context).colorScheme;
    final dateActive = _startDate != null || _endDate != null;

    final searchField = SizedBox(
      height: 40,
      child: TextField(
        controller: _searchC,
        onChanged: (_) => setState(() {}),
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
        decoration: InputDecoration(
          hintText: '품번 / 색상 / 사이즈 검색',
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: _searchC.text.trim().isEmpty
              ? null
              : IconButton(
            icon: const Icon(Icons.close, size: 16),
            onPressed: () {
              _searchC.clear();
              setState(() {});
            },
          ),
          isDense: true,
          filled: true,
          fillColor: cs.surface,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.outlineVariant)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(4), borderSide: BorderSide(color: cs.primary)),
        ),
      ),
    );

    final printBtn = OutlinedButton.icon(
      onPressed: _printing ? null : _printInventoryList,
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 40),
        foregroundColor: cs.onSurface,
        side: BorderSide(color: cs.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        padding: const EdgeInsets.symmetric(horizontal: 14),
      ),
      icon: _printing
          ? const SizedBox(
        width: 16,
        height: 16,
        child: CircularProgressIndicator(strokeWidth: 2),
      )
          : const Icon(Icons.print_outlined, size: 18),
      label: Text(
        _printing ? '미리보기 준비 중' : '미리보기 / 인쇄',
        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
      ),
    );

    final registerBtn = ElevatedButton.icon(
      onPressed: _openRegisterPage,
      style: ElevatedButton.styleFrom(backgroundColor: cs.primary, foregroundColor: cs.onPrimary, elevation: 0, minimumSize: const Size(0, 40), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)), padding: const EdgeInsets.symmetric(horizontal: 16)),
      icon: const Icon(Icons.add, size: 18),
      label: const Text('신규 등록', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
    );

    final filterRow = Row(
      children: [
        _buildDropdown<String>(
          value: _selectedLocation,
          width: 140,
          items: _locationOptions.map((e) => DropdownMenuItem(value: e, child: Text(e, overflow: TextOverflow.ellipsis))).toList(),
          onChanged: _staffLoading
              ? null
              : (v) {
            if (v != null) setState(() => _selectedLocation = v);
          },
        ),
        const SizedBox(width: 8),
        _buildDropdown<_InventoryCategory>(
          value: _selectedCategory,
          width: 120,
          items: _InventoryCategory.values.map((e) => DropdownMenuItem(value: e, child: Text(_categoryLabel(e)))).toList(),
          onChanged: (v) {
            if (v != null) setState(() => _selectedCategory = v);
          },
        ),
        const SizedBox(width: 8),
        _buildDropdown<String>(
          value: _selectedMaterial,
          width: 100,
          items: _materialOptions.map((e) => DropdownMenuItem(value: e, child: Text(e))).toList(),
          onChanged: (v) {
            if (v != null) setState(() => _selectedMaterial = v);
          },
        ),
        const SizedBox(width: 8),
        _dateButton(label: '시작', value: _startDate == null ? '전체' : _dateOnly(_startDate!), onTap: _pickStartDate),
        const SizedBox(width: 8),
        _dateButton(label: '종료', value: _endDate == null ? '전체' : _dateOnly(_endDate!), onTap: _pickEndDate),
        if (dateActive) ...[
          const SizedBox(width: 8),
          TextButton(onPressed: _clearDateFilter, child: const Text('초기화', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13))),
        ]
      ],
    );

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          searchField,
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [printBtn, registerBtn],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: filterRow),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: searchField),
            const SizedBox(width: 8),
            printBtn,
            const SizedBox(width: 8),
            registerBtn,
          ],
        ),
        const SizedBox(height: 12),
        SingleChildScrollView(scrollDirection: Axis.horizontal, child: filterRow),
      ],
    );
  }

  Widget _headerRow(
      BuildContext context, {
        required bool compact,
        required List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      }) {
    final cs = Theme.of(context).colorScheme;
    final fontSize = compact ? 12.0 : 13.0;
    final selectedCount = docs.where((doc) => _selectedInventoryIds.contains(doc.id)).length;
    final allSelected = docs.isNotEmpty && selectedCount == docs.length;

    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.4),
        border: Border(
          bottom: BorderSide(color: cs.outlineVariant),
        ),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 1,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                border: Border(right: BorderSide(color: cs.outlineVariant)),
              ),
              child: Checkbox(
                value: docs.isEmpty ? false : (allSelected ? true : (selectedCount > 0 ? null : false)),
                tristate: true,
                onChanged: docs.isEmpty ? null : (_) => _toggleSelectAllInventoryDocs(docs),
              ),
            ),
          ),
          _tableHeaderCell(context, '번호', flex: 2, align: TextAlign.center, fontSize: fontSize),
          _tableHeaderCell(context, '품번', flex: 3, fontSize: fontSize),
          _tableHeaderCell(context, '분류', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '재질', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '색상', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '사이즈', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '중량', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '보유 위치', flex: 3, fontSize: fontSize),
          _tableHeaderCell(context, '등록일', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '상태', flex: 2, fontSize: fontSize),
          _tableHeaderCell(context, '관리', flex: 4, align: TextAlign.center, showRightBorder: false, fontSize: fontSize),
        ],
      ),
    );
  }

  Widget _inventoryList(
      BuildContext context,
      bool isMobile,
      List<QueryDocumentSnapshot<Map<String, dynamic>>> docs,
      ) {
    final cs = Theme.of(context).colorScheme;

    if (_inventoryError != null && _inventoryDocs.isEmpty) {
      return Center(child: Text('불러오기 실패: $_inventoryError'));
    }

    if (!_inventoryReady && _inventoryDocs.isEmpty) {
      return const Center(child: CircularProgressIndicator());
    }


    if (docs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(40),
          child: Text(
            _inventoryReady
                ? '조건에 맞는 재고 데이터가 없습니다.'
                : '재고를 불러오는 중입니다.',
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 14,
              color: cs.onSurfaceVariant,
            ),
          ),
        ),
      );
    }

    return ListView.separated(
      itemCount: docs.length,
      separatorBuilder: (_, __) => isMobile
          ? const SizedBox(height: 12)
          : Divider(height: 1, color: cs.outlineVariant),
      itemBuilder: (context, i) {
        final doc = docs[i];
        final d = doc.data();
        final code = _pickStr(d, ['code'], fallback: '-');
        final material = _pickStr(d, ['material'], fallback: '-');
        final color = _pickStr(d, ['color'], fallback: '-');
        final size = _pickStr(d, ['size'], fallback: '-');
        final categoryLabel = _displayCategoryLabel(d);
        final weight = _pickDouble(d, ['weight']);
        final stockType = _pickStr(
          d,
          ['stockOwnerLabel', 'stockTypeLabel'],
          fallback: '관리자 보유',
        );
        final statusLabel = _inventoryStatusLabelFromData(d);
        final registeredAt = (d['registeredAt'] as Timestamp?)?.toDate();
        final rawImageUrl = _pickStr(d, ['imageUrl', 'thumbnailUrl', 'photoUrl']);

        if (isMobile) {
          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: cs.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Checkbox(
                      value: _isInventorySelected(doc.id),
                      onChanged: (value) => _toggleInventorySelection(doc.id, value ?? false),
                      visualDensity: VisualDensity.compact,
                    ),
                    Expanded(
                      child: FutureBuilder<String>(
                        future: _inventoryMetaTooltipAsync(d),
                        builder: (context, tooltipSnap) {
                          return Tooltip(
                            message: tooltipSnap.data ?? '불러오는 중...',
                            child: _HoverImageCodeText(
                              text: '${i + 1}. $code',
                              rawImageUrl: rawImageUrl,
                              textStyle: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 15,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        alignment: WrapAlignment.end,
                        children: [
                          if (_canCompleteReturn(d))
                            InkWell(
                              onTap: () => _completeReturn(doc.id, d),
                              borderRadius: BorderRadius.circular(4),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: cs.secondary.withOpacity(0.12),
                                  borderRadius: BorderRadius.circular(4),
                                  border: Border.all(
                                    color: cs.secondary.withOpacity(0.25),
                                  ),
                                ),
                                child: Text(
                                  '반납 완료',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: cs.secondary,
                                  ),
                                ),
                              ),
                            ),
                          InkWell(
                            onTap: () => _openEditSheet(doc.id, d),
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: cs.primary.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: cs.primary.withOpacity(0.2),
                                ),
                              ),
                              child: Text(
                                '수정',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: cs.primary,
                                ),
                              ),
                            ),
                          ),
                          InkWell(
                            onTap: _isEmployeeOwned(d)
                                ? null
                                : () => _deleteInventoryItem(doc.id, code, d),
                            borderRadius: BorderRadius.circular(4),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: _isEmployeeOwned(d)
                                    ? cs.outlineVariant.withOpacity(0.14)
                                    : cs.error.withOpacity(0.08),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: _isEmployeeOwned(d)
                                      ? cs.outlineVariant.withOpacity(0.35)
                                      : cs.error.withOpacity(0.2),
                                ),
                              ),
                              child: Text(
                                _isEmployeeOwned(d) ? '삭제 불가' : '삭제',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold,
                                  color: _isEmployeeOwned(d)
                                      ? cs.onSurfaceVariant
                                      : cs.error,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 16,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.location_on_outlined,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          stockType,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.access_time,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          registeredAt == null ? '-' : _formatRegisteredDate(registeredAt),
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.inventory_2_outlined,
                          size: 14,
                          color: cs.onSurfaceVariant,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          statusLabel,
                          style: TextStyle(
                            color: cs.onSurfaceVariant,
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest.withOpacity(0.3),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('분류', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(categoryLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('재질', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(material, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('색상', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(color, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('사이즈', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(size, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('중량', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(_formatWeight(weight), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('상태', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                                const SizedBox(height: 2),
                                Text(statusLabel, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                              ],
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

        final screenWidth = MediaQuery.of(context).size.width;
        final compactDesktop = _useCompactDesktopTable(screenWidth);
        final cellFontSize = compactDesktop ? 12.0 : 13.0;
        final cellPadding = EdgeInsets.symmetric(
          horizontal: compactDesktop ? 8 : 12,
          vertical: compactDesktop ? 10 : 12,
        );

        Widget text(
            String t, {
              int flex = 1,
              TextAlign align = TextAlign.left,
              bool isBold = false,
              bool showRightBorder = true,
            }) {
          return _tableBodyCell(
            context,
            Text(
              t,
              textAlign: align,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: isBold ? FontWeight.bold : FontWeight.w600,
                color: isBold ? cs.onSurface : cs.onSurfaceVariant,
                fontSize: cellFontSize,
              ),
            ),
            flex: flex,
            showRightBorder: showRightBorder,
            alignment: align == TextAlign.center ? Alignment.center : Alignment.centerLeft,
            padding: cellPadding,
          );
        }

        return Container(
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border(
              bottom: BorderSide(color: cs.outlineVariant.withOpacity(0.9)),
            ),
          ),
          child: Row(
            children: [
              _tableBodyCell(
                context,
                Checkbox(
                  value: _isInventorySelected(doc.id),
                  onChanged: (value) => _toggleInventorySelection(doc.id, value ?? false),
                  visualDensity: VisualDensity.compact,
                ),
                flex: 1,
                alignment: Alignment.center,
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
              ),
              _tableBodyCell(
                context,
                FutureBuilder<String>(
                  future: _inventoryMetaTooltipAsync(d),
                  builder: (context, tooltipSnap) {
                    return Tooltip(
                      waitDuration: const Duration(milliseconds: 250),
                      message: tooltipSnap.data ?? '불러오는 중...',
                      child: Text(
                        '${i + 1}',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: cellFontSize),
                      ),
                    );
                  },
                ),
                flex: 2,
                alignment: Alignment.center,
                padding: cellPadding,
              ),
              _tableBodyCell(
                context,
                _HoverImageCodeText(
                  text: code,
                  rawImageUrl: rawImageUrl,
                  textStyle: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: cs.onSurface,
                    fontSize: cellFontSize,
                  ),
                ),
                flex: 3,
                padding: cellPadding,
              ),
              text(categoryLabel, flex: 2),
              text(material, flex: 2),
              text(color, flex: 2),
              text(size, flex: 2),
              text(_formatWeight(weight), flex: 2),
              text(stockType, flex: 3),
              text(registeredAt == null ? '-' : _formatRegisteredDate(registeredAt), flex: 2),
              text(statusLabel, flex: 2),
              _tableBodyCell(
                context,
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (_canCompleteReturn(d)) ...[
                        InkWell(
                          onTap: () => _completeReturn(doc.id, d),
                          borderRadius: BorderRadius.circular(4),
                          child: Container(
                            padding: EdgeInsets.symmetric(
                              horizontal: compactDesktop ? 10 : 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: cs.secondary.withOpacity(0.12),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(color: cs.secondary.withOpacity(0.25)),
                            ),
                            child: Text(
                              '반납 완료',
                              style: TextStyle(
                                fontSize: compactDesktop ? 11 : 12,
                                fontWeight: FontWeight.bold,
                                color: cs.secondary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                      ],
                      InkWell(
                        onTap: () => _openEditSheet(doc.id, d),
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: compactDesktop ? 10 : 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: cs.primary.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: cs.primary.withOpacity(0.2)),
                          ),
                          child: Text(
                            '수정',
                            style: TextStyle(
                              fontSize: compactDesktop ? 11 : 12,
                              fontWeight: FontWeight.bold,
                              color: cs.primary,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      InkWell(
                        onTap: _isEmployeeOwned(d)
                            ? null
                            : () => _deleteInventoryItem(doc.id, code, d),
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          padding: EdgeInsets.symmetric(
                            horizontal: compactDesktop ? 10 : 12,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: _isEmployeeOwned(d)
                                ? cs.outlineVariant.withOpacity(0.14)
                                : cs.error.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: _isEmployeeOwned(d)
                                  ? cs.outlineVariant.withOpacity(0.35)
                                  : cs.error.withOpacity(0.2),
                            ),
                          ),
                          child: Text(
                            _isEmployeeOwned(d) ? '삭제 불가' : '삭제',
                            style: TextStyle(
                              fontSize: compactDesktop ? 11 : 12,
                              fontWeight: FontWeight.bold,
                              color: _isEmployeeOwned(d)
                                  ? cs.onSurfaceVariant
                                  : cs.error,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                flex: 4,
                showRightBorder: false,
                alignment: Alignment.center,
                padding: cellPadding,
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = screenWidth < 900;
    final filteredDocs = _applyInventoryFilters(_inventoryDocs);

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text('관리자 재고 관리', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        centerTitle: false,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(preferredSize: const Size.fromHeight(1), child: Container(color: cs.outlineVariant, height: 1)),
      ),
      body: _responsivePage(
        context,
        Padding(
          padding: EdgeInsets.only(
            left: isMobile ? 0 : 0,
            right: isMobile ? 0 : 0,
            top: isMobile ? 12 : 20,
            bottom: isMobile ? 12 : 20,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: cs.surface, borderRadius: BorderRadius.circular(4), border: Border.all(color: cs.outlineVariant)),
                child: _topBar(context, isMobile),
              ),
              const SizedBox(height: 12),
              _selectionActionBar(context, filteredDocs, isMobile),
              const SizedBox(height: 16),
              Expanded(
                child: Container(
                  margin: EdgeInsets.symmetric(horizontal: isMobile ? 0 : 0),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerLowest,
                    borderRadius: BorderRadius.circular(4),
                    border: isMobile ? null : Border.all(color: cs.outlineVariant),
                  ),
                  child: isMobile
                      ? Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: _inventoryList(context, true, filteredDocs),
                  )
                      : LayoutBuilder(
                    builder: (context, constraints) {
                      final compactDesktop = _useCompactDesktopTable(constraints.maxWidth);
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _headerRow(context, compact: compactDesktop, docs: filteredDocs),
                          Expanded(child: _inventoryList(context, false, filteredDocs)),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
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
                              color: Theme.of(context).colorScheme.surfaceContainerHighest.withOpacity(0.24),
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
            )
        );
      },
    );
  }
}
