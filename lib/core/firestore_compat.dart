// lib/core/firestore_compat.dart
// ✅ 최종 (Windows 크래시 회피 + Web 빌드 안전 + "진짜 변경"만 emit)
//
// - Windows Desktop: snapshots() 대신 get() 폴링 스트림
// - Android/iOS/macOS/Linux/Web: 원래 snapshots()
// - dart:io 미사용 (Web 빌드 안전)
// - ❗Map.hashCode 사용 금지 (get()마다 새로운 Map 인스턴스로 바뀌어 계속 변경으로 판단됨)
// - ✅ 내용 기반 Stable Hash로 변경 감지

import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;

bool get isWindowsDesktop =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// (선택) main.dart에서 Windows용 설정을 호출하고 싶을 때 사용
Future<void> initFirestoreCompat({
  bool persistenceEnabled = false,
  bool clearCacheOnStart = true,
}) async {
  if (!isWindowsDesktop) return;

  FirebaseFirestore.instance.settings = Settings(
    persistenceEnabled: persistenceEnabled,
    sslEnabled: true,
  );

  if (clearCacheOnStart) {
    try {
      await FirebaseFirestore.instance.clearPersistence();
    } catch (_) {}
  }
}

/// (선택) 기존 코드 호환용 alias
Future<void> configureFirestoreWindowsSafe() async {
  if (!isWindowsDesktop) return;

  FirebaseFirestore.instance.settings = const Settings(
    persistenceEnabled: false,
    sslEnabled: true,
  );

  try {
    await FirebaseFirestore.instance.clearPersistence();
  } catch (_) {}
}

/// ✅ 공통 tick
Stream<int> _ticks({required Duration interval, required bool emitImmediately}) {
  if (!emitImmediately) return Stream<int>.periodic(interval, (i) => i);

  return Stream<int>.multi((controller) {
    controller.add(0);
    final t = Timer.periodic(interval, (timer) => controller.add(timer.tick));
    controller.onCancel = () => t.cancel();
  });
}

/// ✅ 내용 기반 stable hash (추가 패키지 없이, 재귀적으로 동일 내용을 동일 해시로)
int _stableHash(dynamic v) {
  if (v == null) return 0;

  // primitive
  if (v is num || v is bool || v is String) return v.hashCode;

  // Firestore types
  if (v is Timestamp) return Object.hash(v.seconds, v.nanoseconds);
  if (v is GeoPoint) return Object.hash(v.latitude, v.longitude);
  if (v is DocumentReference) return v.path.hashCode;
  if (v is Blob) return v.bytes.length; // 대용량은 길이 기반 (필요 시 강화 가능)

  // List
  if (v is List) {
    return Object.hashAll(v.map(_stableHash));
  }

  // Map (key 정렬 후 hash)
  if (v is Map) {
    final entries = v.entries.toList()
      ..sort((a, b) => a.key.toString().compareTo(b.key.toString()));
    return Object.hashAll(entries.map((e) => Object.hash(
      e.key.toString(),
      _stableHash(e.value),
    )));
  }

  // fallback
  return v.toString().hashCode;
}

int _docSig(QueryDocumentSnapshot<Map<String, dynamic>> d) {
  // id + data stable hash
  return Object.hash(d.id, _stableHash(d.data()));
}

int _querySig(QuerySnapshot<Map<String, dynamic>> snap) {
  // docs stable hash
  return Object.hashAll(snap.docs.map(_docSig));
}

int _singleDocSig(DocumentSnapshot<Map<String, dynamic>> snap) {
  final data = snap.data();
  return Object.hash(snap.exists, _stableHash(data));
}

/// ✅ Query snapshots 안전 버전 (Windows는 폴링 get)
Stream<QuerySnapshot<Map<String, dynamic>>> safeQuerySnapshots(
    Query<Map<String, dynamic>> q, {
      Duration interval = const Duration(seconds: 5),
      bool emitImmediately = true,
    }) {
  if (!isWindowsDesktop) return q.snapshots();

  int? lastSig;

  return _ticks(interval: interval, emitImmediately: emitImmediately)
      .asyncMap((_) async {
    final snap = await q.get();
    final sig = _querySig(snap);
    if (sig == lastSig) return null;
    lastSig = sig;
    return snap;
  })
      .where((s) => s != null)
      .cast<QuerySnapshot<Map<String, dynamic>>>();
}

/// ✅ Document snapshots 안전 버전 (Windows는 폴링 get)
Stream<DocumentSnapshot<Map<String, dynamic>>> safeDocSnapshots(
    DocumentReference<Map<String, dynamic>> ref, {
      Duration interval = const Duration(seconds: 5),
      bool emitImmediately = true,
    }) {
  if (!isWindowsDesktop) return ref.snapshots();

  int? lastSig;

  return _ticks(interval: interval, emitImmediately: emitImmediately)
      .asyncMap((_) async {
    final snap = await ref.get();
    final sig = _singleDocSig(snap);
    if (sig == lastSig) return null;
    lastSig = sig;
    return snap;
  })
      .where((s) => s != null)
      .cast<DocumentSnapshot<Map<String, dynamic>>>();
}