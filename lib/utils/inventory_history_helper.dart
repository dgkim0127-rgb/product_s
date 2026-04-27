import 'package:cloud_firestore/cloud_firestore.dart';

String trimInventoryActorLabel(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '-';
  final at = value.indexOf('@');
  if (at > 0) return value.substring(0, at);
  return value;
}

String normalizeInventoryRawStatus(String raw) {
  final value = raw.trim().toLowerCase();
  if (value.isEmpty) return '';
  if (value == '반납 완료' || value == 'return_completed' || value == 'completed') {
    return '반납 완료';
  }
  if (value == '반납중' || value == '반납' || value.contains('return')) {
    return '반납중';
  }
  if (value == '보유중' || value == 'in_stock' || value == 'holding' || value == 'loan' || value == 'out') {
    return '보유중';
  }
  return raw.trim();
}

Map<String, dynamic> buildInventoryStatusHistoryEntry({
  required String status,
  required String actorUid,
  required String actorLabel,
  DateTime? at,
}) {
  return <String, dynamic>{
    'status': status,
    'changedAt': Timestamp.fromDate(at ?? DateTime.now()),
    'changedByUid': actorUid,
    'changedByLabel': trimInventoryActorLabel(actorLabel),
    'actorUid': actorUid,
    'actorLabel': trimInventoryActorLabel(actorLabel),
  };
}

Map<String, dynamic> buildInventoryTransferHistoryEntry({
  required String fromUid,
  required String fromLabel,
  required String toUid,
  required String toLabel,
  required String actorUid,
  required String actorLabel,
  String event = 'transfer',
  DateTime? at,
}) {
  return <String, dynamic>{
    'event': event,
    'fromUid': fromUid,
    'fromLabel': fromLabel,
    'toUid': toUid,
    'toLabel': toLabel,
    'stockOwnerUidFrom': fromUid,
    'stockOwnerLabelFrom': fromLabel,
    'stockOwnerUidTo': toUid,
    'stockOwnerLabelTo': toLabel,
    'changedAt': Timestamp.fromDate(at ?? DateTime.now()),
    'changedByUid': actorUid,
    'changedByLabel': trimInventoryActorLabel(actorLabel),
    'actorUid': actorUid,
    'actorLabel': trimInventoryActorLabel(actorLabel),
  };
}
