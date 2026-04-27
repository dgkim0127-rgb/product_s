import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

class InventoryRegisterPage extends StatefulWidget {
  const InventoryRegisterPage({super.key});

  @override
  State<InventoryRegisterPage> createState() => _InventoryRegisterPageState();
}

class _InventoryRegisterPageState extends State<InventoryRegisterPage> {
  static const double _wNo = 44;
  static const double _wRemove = 48;
  static const double _wCode = 190;
  static const double _wCategory = 100;
  static const double _wMaterial = 92;
  static const double _wColor = 92;
  static const double _wSize = 84;
  static const double _wWeight = 84;
  static const double _wStock = 132;

  static const double _tableWidth =
      _wNo +
          _wRemove +
          _wCode +
          _wCategory +
          _wMaterial +
          _wColor +
          _wSize +
          _wWeight +
          _wStock;

  static const List<String> _materialOptions = ['18K', '14K', '10K', 'Silver'];
  static const List<String> _colorOptions = [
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

  static const Map<String, String> _categoryOptions = {
    'necklace': '목걸이',
    'ring': '반지',
    'bracelet': '팔찌',
    'earring': '귀걸이',
  };

  final ScrollController _horizontalC = ScrollController();
  final ScrollController _listC = ScrollController();

  late final List<_InventoryRegisterRowData> _rows =
  List.generate(8, (_) => _InventoryRegisterRowData());

  bool _saving = false;
  List<_StaffOption> _staffOptions = [];
  bool _staffLoading = true;

  OverlayEntry? _previewEntry;

  @override
  void initState() {
    super.initState();
    _loadStaffOptions();
  }

  @override
  void dispose() {
    _removePreview();
    _horizontalC.dispose();
    _listC.dispose();
    for (final row in _rows) {
      row.dispose();
    }
    super.dispose();
  }

  Future<void> _loadStaffOptions() async {
    try {
      final snap = await FirebaseFirestore.instance
          .collection('users')
          .where('role', isEqualTo: 'staff')
          .get();

      final staff = snap.docs.map((doc) {
        final data = doc.data();
        final email = (data['email'] ?? '').toString().trim();
        final name = (data['name'] ?? '').toString().trim();
        final staffId = (data['staffId'] ?? '').toString().trim();

        final label = staffId.isNotEmpty
            ? staffId
            : (name.isNotEmpty
            ? name
            : (email.isNotEmpty ? email.split('@').first : doc.id));

        return _StaffOption(uid: doc.id, label: label);
      }).toList();

      if (!mounted) return;
      setState(() {
        _staffOptions = staff;
        _staffLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _staffOptions = [];
        _staffLoading = false;
      });
    }
  }

  void _addRows(int count) {
    setState(() {
      for (int i = 0; i < count; i++) {
        _rows.add(_InventoryRegisterRowData());
      }
    });
  }

  void _removeRow(int index) {
    if (_rows.length <= 1) {
      setState(() => _rows.first.clear());
      return;
    }
    final row = _rows.removeAt(index);
    row.dispose();
    setState(() {});
  }

  void _removePreview() {
    _previewEntry?.remove();
    _previewEntry = null;
  }

  void _showPreview(BuildContext context, GlobalKey key, String imageUrl) {
    _removePreview();
    final renderObject = key.currentContext?.findRenderObject() as RenderBox?;
    final overlay = Overlay.of(context);
    if (renderObject == null || !overlay.mounted) return;

    final offset = renderObject.localToGlobal(Offset.zero);
    final size = renderObject.size;

    _previewEntry = OverlayEntry(
      builder: (context) => Positioned(
        left: offset.dx,
        top: offset.dy + size.height + 6,
        child: IgnorePointer(
          child: Material(
            color: Colors.transparent,
            child: Container(
              width: 150,
              height: 150,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Theme.of(context).colorScheme.outlineVariant,
                ),
                boxShadow: [
                  BoxShadow(
                    blurRadius: 18,
                    offset: const Offset(0, 8),
                    color: Colors.black.withOpacity(0.14),
                  ),
                ],
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.network(imageUrl, fit: BoxFit.cover),
            ),
          ),
        ),
      ),
    );

    overlay.insert(_previewEntry!);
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

  Future<Map<String, dynamic>?> _lookupProductByCode(String code) async {
    final clean = code.trim().toUpperCase();
    if (clean.isEmpty) return null;

    final db = FirebaseFirestore.instance;

    final publicSnap = await db
        .collection('products_public')
        .where('code', isEqualTo: clean)
        .limit(1)
        .get();

    if (publicSnap.docs.isNotEmpty) {
      final data = publicSnap.docs.first.data();
      return {
        ...data,
        '_docId': publicSnap.docs.first.id,
        '_source': 'products_public',
      };
    }

    final privateSnap = await db
        .collection('products')
        .where('code', isEqualTo: clean)
        .limit(1)
        .get();

    if (privateSnap.docs.isNotEmpty) {
      final data = privateSnap.docs.first.data();
      return {
        ...data,
        '_docId': privateSnap.docs.first.id,
        '_source': 'products',
      };
    }

    return null;
  }

  String _formatWon(dynamic value) {
    final number = value is num ? value.toInt() : int.tryParse(value?.toString() ?? '');
    if (number == null || number <= 0) return '';
    final s = number.toString();
    final out = StringBuffer();
    for (int i = 0; i < s.length; i++) {
      out.write(s[i]);
      final left = s.length - i - 1;
      if (left > 0 && left % 3 == 0) out.write(',');
    }
    return '${out.toString()}원';
  }

  String _extractMaterialSummary(Map<String, dynamic> data) {
    final items = <String>[];

    final weightByMaterial = data['weightByMaterial'];
    if (weightByMaterial is Map) {
      for (final key in ['18K', '14K', '10K', 'Silver']) {
        final raw = weightByMaterial[key] ?? weightByMaterial[key.toLowerCase()];
        if (raw is num && raw > 0) {
          final weight = raw.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');
          items.add('$key ${weight}g');
        }
      }
    }

    if (items.isEmpty) {
      final material = _pickStr(data, ['material']);
      if (material.isNotEmpty) items.add(material);
    }

    return items.take(3).join(' · ');
  }

  String _extractPriceSummary(Map<String, dynamic> data) {
    for (final key in [
      'expectedPrice18kWon',
      'expectedPrice14kWon',
      'expectedPrice10kWon',
      'expectedPriceSilverWon',
      'highestPriceWon',
    ]) {
      final value = _formatWon(data[key]);
      if (value.isNotEmpty) return value;
    }
    return '';
  }

  String _extractDetailSummary(Map<String, dynamic> data) {
    final detail = _pickStr(data, ['detail', 'description']);
    if (detail.isEmpty) return '';
    return detail.length > 44 ? '${detail.substring(0, 44)}...' : detail;
  }

  DateTime _productSortAt(Map<String, dynamic> data) {
    final raw = data['updatedAt'] ?? data['createdAt'] ?? data['registeredAt'];
    if (raw is Timestamp) return raw.toDate();
    if (raw is DateTime) return raw;
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  int _storedInventoryCount(Map<String, dynamic> data) {
    return (data['inventoryCount'] as num?)?.toInt() ??
        (data['stockCount'] as num?)?.toInt() ??
        0;
  }

  bool _isActiveInventoryData(Map<String, dynamic> data) {
    if (data['isDeleted'] == true) return false;
    if (data['deleted'] == true) return false;
    if (data['archived'] == true) return false;
    if (data['deletedAt'] != null) return false;
    return true;
  }

  bool _matchesProductSearchData(Map<String, dynamic> data, String q) {
    if (q.isEmpty) return true;

    final code = _pickStr(data, ['code']).toLowerCase();
    final setCode = _pickStr(data, ['setCode']).toLowerCase();
    final detail = _pickStr(data, ['detail', 'description']).toLowerCase();
    final brand = _pickStr(data, ['brand']).toLowerCase();
    final collection = _pickStr(data, ['collection']).toLowerCase();

    return code.contains(q) ||
        setCode.contains(q) ||
        detail.contains(q) ||
        brand.contains(q) ||
        collection.contains(q);
  }

  int _productSearchScore(_ProductSearchItem item, String q) {
    if (q.isEmpty) return 0;

    final code = item.code.toLowerCase();
    final setCode = item.setCode.toLowerCase();

    if (code == q) return 0;
    if (code.startsWith(q)) return 1;
    if (setCode.startsWith(q)) return 2;
    if (code.contains(q)) return 3;
    if (setCode.contains(q)) return 4;
    return 5;
  }

  Future<QuerySnapshot<Map<String, dynamic>>> _loadRecentProductDocs(
      FirebaseFirestore db,
      String collection,
      int limit,
      ) async {
    try {
      return await db
          .collection(collection)
          .orderBy('updatedAt', descending: true)
          .limit(limit)
          .get();
    } catch (_) {
      try {
        return await db
            .collection(collection)
            .orderBy('createdAt', descending: true)
            .limit(limit)
            .get();
      } catch (_) {
        return await db.collection(collection).limit(limit).get();
      }
    }
  }

  Future<Map<String, int>> _fetchInventoryCounts(
      List<_ProductSearchItem> items,
      ) async {
    if (items.isEmpty) return <String, int>{};

    final productIds = items
        .map((e) => e.docId.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final codes = items
        .map((e) => e.code.trim().toUpperCase())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();

    if (productIds.isEmpty && codes.isEmpty) return <String, int>{};

    final productIdSet = productIds.toSet();
    final codeSet = codes.toSet();
    final byProductId = <String, int>{};
    final byCode = <String, int>{};
    final seenInventoryDocIds = <String>{};
    const chunkSize = 10;
    final collection = FirebaseFirestore.instance.collection('inventory_items');

    void absorb(QuerySnapshot<Map<String, dynamic>> snap) {
      for (final doc in snap.docs) {
        if (!seenInventoryDocIds.add(doc.id)) continue;
        final data = doc.data();
        if (!_isActiveInventoryData(data)) continue;

        final productId = (data['productId'] ?? data['productDocId'] ?? '')
            .toString()
            .trim();
        final code = (data['code'] ?? '').toString().trim().toUpperCase();

        if (productId.isNotEmpty && productIdSet.contains(productId)) {
          byProductId[productId] = (byProductId[productId] ?? 0) + 1;
          continue;
        }
        if (code.isNotEmpty && codeSet.contains(code)) {
          byCode[code] = (byCode[code] ?? 0) + 1;
        }
      }
    }

    for (int i = 0; i < productIds.length; i += chunkSize) {
      final chunk = productIds.sublist(
        i,
        i + chunkSize > productIds.length ? productIds.length : i + chunkSize,
      );
      absorb(await collection.where('productId', whereIn: chunk).get());
      absorb(await collection.where('productDocId', whereIn: chunk).get());
    }

    for (int i = 0; i < codes.length; i += chunkSize) {
      final chunk = codes.sublist(
        i,
        i + chunkSize > codes.length ? codes.length : i + chunkSize,
      );
      absorb(await collection.where('code', whereIn: chunk).get());
    }

    final resolved = <String, int>{};
    for (final item in items) {
      final byId = byProductId[item.docId] ?? 0;
      if (byId > 0) {
        resolved[item.docId] = byId;
        continue;
      }

      final byCodeCount = byCode[item.code.toUpperCase()] ?? 0;
      resolved[item.docId] = byCodeCount > 0 ? byCodeCount : item.inventoryCount;
    }
    return resolved;
  }

  Future<List<_ProductSearchItem>> _searchProducts(String query) async {
    final q = query.trim().toLowerCase();
    final db = FirebaseFirestore.instance;
    final byCode = <String, _ProductSearchItem>{};

    Future<void> addFromCollection(String collection) async {
      QuerySnapshot<Map<String, dynamic>> snap;
      if (q.isEmpty) {
        snap = await _loadRecentProductDocs(db, collection, 60);
      } else {
        try {
          snap = await db
              .collection(collection)
              .orderBy('codeLowercase')
              .where('codeLowercase', isGreaterThanOrEqualTo: q)
              .where('codeLowercase', isLessThanOrEqualTo: '$q')
              .limit(60)
              .get();
        } catch (_) {
          snap = await _loadRecentProductDocs(db, collection, 120);
        }
      }

      for (final doc in snap.docs) {
        final data = doc.data();
        final code = _pickStr(data, ['code']).toUpperCase();
        if (code.isEmpty) continue;
        if (!_matchesProductSearchData(data, q)) continue;

        final item = _ProductSearchItem(
          code: code,
          docId: doc.id,
          source: collection,
          categoryValue: _pickStr(data, ['category']),
          imageUrl: _pickStr(data, [
            'imageUrl',
            'mainImageUrl',
            'thumbnailUrl',
            'photoUrl',
          ]),
          setCode: _pickStr(data, ['setCode']),
          materialSummary: _extractMaterialSummary(data),
          priceSummary: _extractPriceSummary(data),
          detailSummary: _extractDetailSummary(data),
          inventoryCount: _storedInventoryCount(data),
          sortAt: _productSortAt(data),
        );

        final existing = byCode[code];
        if (existing == null || item.sortAt.isAfter(existing.sortAt)) {
          byCode[code] = item;
        }
      }
    }

    await addFromCollection('products_public');
    await addFromCollection('products');

    final results = byCode.values.toList();
    results.sort((a, b) {
      final scoreCompare = _productSearchScore(a, q).compareTo(_productSearchScore(b, q));
      if (scoreCompare != 0) return scoreCompare;
      final byDate = b.sortAt.compareTo(a.sortAt);
      if (byDate != 0) return byDate;
      return a.code.compareTo(b.code);
    });

    final trimmed = results.take(48).toList();
    final counts = await _fetchInventoryCounts(trimmed);

    return trimmed
        .map((e) => e.copyWith(inventoryCount: counts[e.docId] ?? e.inventoryCount))
        .toList();
  }

  Future<_ProductSearchItem?> _openProductSearchDialog({
    String initialQuery = '',
  }) async {
    final searchC = TextEditingController(text: initialQuery.trim().toUpperCase());

    try {
      return await showDialog<_ProductSearchItem>(
        context: context,
        builder: (dialogContext) {
          Future<List<_ProductSearchItem>> future = _searchProducts(searchC.text);

          return StatefulBuilder(
            builder: (context, setDialogState) {
              void refresh() {
                setDialogState(() {
                  future = _searchProducts(searchC.text);
                });
              }

              return AlertDialog(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                contentPadding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
                title: const Text(
                  '품번 검색',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                ),
                content: SizedBox(
                  width: 760,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: searchC,
                        autofocus: true,
                        onChanged: (_) => refresh(),
                        textCapitalization: TextCapitalization.characters,
                        decoration: InputDecoration(
                          hintText: '품번 검색',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: searchC.text.trim().isEmpty
                              ? null
                              : IconButton(
                            onPressed: () {
                              searchC.clear();
                              refresh();
                            },
                            icon: const Icon(Icons.close),
                          ),
                          filled: true,
                          fillColor: Theme.of(context)
                              .colorScheme
                              .surfaceContainerHighest
                              .withOpacity(0.14),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.outlineVariant,
                            ),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.4,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 430,
                        child: FutureBuilder<List<_ProductSearchItem>>(
                          future: future,
                          builder: (context, snap) {
                            if (!snap.hasData) {
                              return const Center(
                                child: CircularProgressIndicator(),
                              );
                            }

                            final items = snap.data!;
                            if (items.isEmpty) {
                              return const Center(
                                child: Text(
                                  '검색 결과가 없습니다.',
                                  style: TextStyle(fontWeight: FontWeight.w800),
                                ),
                              );
                            }

                            return LayoutBuilder(
                              builder: (context, constraints) {
                                final width = constraints.maxWidth;
                                int crossAxisCount = 4;
                                if (width < 700) crossAxisCount = 3;
                                if (width < 520) crossAxisCount = 2;

                                return GridView.builder(
                                  itemCount: items.length,
                                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: crossAxisCount,
                                    mainAxisSpacing: 10,
                                    crossAxisSpacing: 10,
                                    childAspectRatio: 0.92,
                                  ),
                                  itemBuilder: (context, i) {
                                    final item = items[i];
                                    final cs = Theme.of(context).colorScheme;

                                    return Material(
                                      color: Colors.transparent,
                                      child: InkWell(
                                        borderRadius: BorderRadius.circular(12),
                                        onTap: () => Navigator.pop(dialogContext, item),
                                        child: Container(
                                          padding: const EdgeInsets.all(10),
                                          decoration: BoxDecoration(
                                            color: cs.surface,
                                            borderRadius: BorderRadius.circular(12),
                                            border: Border.all(color: cs.outlineVariant),
                                          ),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.stretch,
                                            children: [
                                              Expanded(
                                                child: ClipRRect(
                                                  borderRadius: BorderRadius.circular(10),
                                                  child: item.imageUrl.trim().isEmpty
                                                      ? Container(
                                                    color: cs.surfaceContainerHighest
                                                        .withOpacity(0.45),
                                                    child: Icon(
                                                      Icons.inventory_2_outlined,
                                                      size: 28,
                                                      color: cs.onSurfaceVariant,
                                                    ),
                                                  )
                                                      : Image.network(
                                                    item.imageUrl,
                                                    fit: BoxFit.cover,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(height: 10),
                                              Text(
                                                item.code,
                                                textAlign: TextAlign.center,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w900,
                                                  fontSize: 14,
                                                ),
                                              ),
                                              const SizedBox(height: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 6,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: cs.surfaceContainerHighest
                                                      .withOpacity(0.35),
                                                  borderRadius: BorderRadius.circular(999),
                                                ),
                                                child: Text(
                                                  '재고 ${item.inventoryCount}개',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w800,
                                                    color: cs.onSurface,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(dialogContext),
                    child: const Text('닫기'),
                  ),
                ],
              );
            },
          );
        },
      );
    } finally {
      searchC.dispose();
    }
  }

  void _copyFromPreviousIfEmpty(int index, _CopyTarget target) {
    if (index <= 0 || index >= _rows.length) return;

    final current = _rows[index];
    final prev = _rows[index - 1];

    bool changed = false;

    switch (target) {
      case _CopyTarget.code:
        if (current.codeC.text.trim().isNotEmpty || prev.codeC.text.trim().isEmpty) {
          return;
        }
        current.codeC.text = prev.codeC.text;
        current.codeC.selection = TextSelection.collapsed(
          offset: current.codeC.text.length,
        );
        current.productDocId = prev.productDocId;
        current.productSource = prev.productSource;
        current.productImageUrl = prev.productImageUrl;
        current.lastValidatedCode = prev.lastValidatedCode;
        current.categoryValue = prev.categoryValue;
        current.errorText = null;
        changed = true;
        break;
      case _CopyTarget.category:
        if (current.categoryValue != null || prev.categoryValue == null) return;
        current.categoryValue = prev.categoryValue;
        changed = true;
        break;
      case _CopyTarget.material:
        if (current.material != null || prev.material == null) return;
        current.material = prev.material;
        changed = true;
        break;
      case _CopyTarget.color:
        if (current.color != null || prev.color == null) return;
        current.color = prev.color;
        changed = true;
        break;
      case _CopyTarget.stockOwner:
        if (current.stockOwnerUid != null || prev.stockOwnerUid == null) return;
        current.stockOwnerUid = prev.stockOwnerUid;
        changed = true;
        break;
    }

    if (changed && mounted) {
      setState(() {});
    }
  }

  Future<void> _pickCodeForRow(int index) async {
    if (index < 0 || index >= _rows.length) return;

    final row = _rows[index];
    final picked = await _openProductSearchDialog(initialQuery: row.codeC.text);
    if (picked == null || !mounted) return;

    setState(() {
      row.codeC.text = picked.code;
      row.codeC.selection = TextSelection.collapsed(offset: picked.code.length);
      row.productDocId = picked.docId;
      row.productSource = picked.source;
      row.productImageUrl = picked.imageUrl;
      row.lastValidatedCode = picked.code;
      row.categoryValue = _categoryOptions.containsKey(picked.categoryValue)
          ? picked.categoryValue
          : null;
      row.errorText = null;
    });

    await _validateAndBindProduct(index);
  }

  Future<void> _validateAndBindProduct(int index) async {
    if (index < 0 || index >= _rows.length) return;
    final row = _rows[index];
    final code = row.codeC.text.trim().toUpperCase();

    if (row.codeC.text != code) {
      row.codeC.value = row.codeC.value.copyWith(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
    }

    if (code.isEmpty) {
      if (!mounted) return;
      setState(() {
        row.errorText = null;
        row.productDocId = '';
        row.productImageUrl = '';
        row.productSource = '';
        row.lastValidatedCode = '';
        row.categoryValue = null;
      });
      return;
    }

    if (row.lastValidatedCode == code &&
        (row.productDocId.isNotEmpty || row.errorText != null)) {
      return;
    }

    if (mounted) {
      setState(() {
        row.loading = true;
        row.errorText = null;
      });
    }

    try {
      final product = await _lookupProductByCode(code);
      if (product == null) {
        if (!mounted) return;
        setState(() {
          row.productDocId = '';
          row.productImageUrl = '';
          row.productSource = '';
          row.lastValidatedCode = code;
          row.categoryValue = null;
          row.errorText = '등록되지 않은 품번입니다.';
        });
        return;
      }

      if (!mounted) return;
      setState(() {
        row.lastValidatedCode = code;
        row.productDocId = (product['_docId'] ?? '').toString();
        row.productSource = (product['_source'] ?? '').toString();
        row.productImageUrl = _pickStr(product, [
          'imageUrl',
          'mainImageUrl',
          'thumbnailUrl',
          'photoUrl',
        ]);
        final fetchedCategory = _pickStr(product, ['category']);
        row.categoryValue =
        _categoryOptions.containsKey(fetchedCategory) ? fetchedCategory : null;
        row.errorText = null;
      });
    } finally {
      if (mounted) {
        setState(() => row.loading = false);
      }
    }
  }

  Future<void> _saveAll() async {
    if (_saving) return;

    final enteredRows =
    _rows.where((row) => row.codeC.text.trim().isNotEmpty).toList();

    if (enteredRows.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('최소 1개 이상의 품번을 입력해 주세요.')),
      );
      return;
    }

    setState(() => _saving = true);

    try {
      for (int i = 0; i < _rows.length; i++) {
        if (_rows[i].codeC.text.trim().isNotEmpty) {
          await _validateAndBindProduct(i);
        }
      }

      final invalidRows = <int>[];
      for (int i = 0; i < _rows.length; i++) {
        final row = _rows[i];
        if (row.codeC.text.trim().isEmpty) continue;
        if (row.productDocId.isEmpty) {
          invalidRows.add(i + 1);
          row.errorText ??= '등록되지 않은 품번입니다.';
        }
      }

      if (invalidRows.isNotEmpty) {
        if (!mounted) return;
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('오류가 있는 행을 먼저 수정해 주세요. (${invalidRows.join(', ')}행)'),
          ),
        );
        return;
      }

      final batch = FirebaseFirestore.instance.batch();
      final collection = FirebaseFirestore.instance.collection('inventory_items');

      for (final row in enteredRows) {
        final weight = double.tryParse(
          row.weightC.text
              .trim()
              .replaceAll('g', '')
              .replaceAll('G', '')
              .trim(),
        ) ??
            0.0;

        final selectedStaff = row.stockOwnerUid == null || row.stockOwnerUid!.isEmpty
            ? null
            : _staffOptions.cast<_StaffOption?>().firstWhere(
              (e) => e != null && e.uid == row.stockOwnerUid,
          orElse: () => null,
        );

        final docRef = collection.doc();
        batch.set(docRef, {
          'code': row.codeC.text.trim().toUpperCase(),
          'category': row.categoryValue ?? '',
          'categoryLabel': row.categoryValue == null
              ? ''
              : (_categoryOptions[row.categoryValue!] ?? ''),
          'material': row.material ?? '',
          'color': row.color ?? '',
          'size': row.sizeC.text.trim(),
          'weight': weight,
          'productDocId': row.productDocId,
          'productSource': row.productSource,
          'imageUrl': row.productImageUrl,
          'stockOwnerUid': selectedStaff?.uid ?? '',
          'stockOwnerLabel': selectedStaff?.label ?? '관리자 보유',
          'stockTypeLabel': selectedStaff?.label ?? '관리자 보유',
          'registeredAt': FieldValue.serverTimestamp(),
          'updatedAt': FieldValue.serverTimestamp(),
        });
      }

      await batch.commit();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${enteredRows.length}개 재고가 등록되었습니다.')),
      );
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('재고 등록 실패: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  int get _enteredCount =>
      _rows.where((row) => row.codeC.text.trim().isNotEmpty).length;

  int get _validatedCount => _rows
      .where((row) => row.codeC.text.trim().isNotEmpty && row.productDocId.isNotEmpty)
      .length;

  int get _errorCount => _rows
      .where((row) => row.codeC.text.trim().isNotEmpty && row.errorText != null)
      .length;

  Widget _cellHeader(String text, double width) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: 42,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.42),
        border: Border(
          right: BorderSide(color: cs.outlineVariant),
          bottom: BorderSide(color: cs.outlineVariant),
        ),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w900,
          color: cs.onSurface,
        ),
      ),
    );
  }

  Widget _dataCell({
    required Widget child,
    required double width,
    required bool hasError,
    Color? backgroundColor,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      width: width,
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: backgroundColor ?? cs.surface,
        border: Border(
          right: BorderSide(
            color: hasError ? cs.error.withOpacity(0.45) : cs.outlineVariant,
          ),
          bottom: BorderSide(
            color: hasError ? cs.error.withOpacity(0.45) : cs.outlineVariant,
          ),
        ),
      ),
      alignment: Alignment.center,
      child: child,
    );
  }

  Widget _codeCell(_InventoryRegisterRowData row, int index) {
    final cs = Theme.of(context).colorScheme;
    final hasPreview =
        row.productDocId.isNotEmpty && row.productImageUrl.trim().isNotEmpty;
    final hasError = row.errorText != null;

    final borderColor = hasError
        ? cs.error.withOpacity(0.45)
        : row.productDocId.isNotEmpty
        ? Colors.green.withOpacity(0.28)
        : cs.outlineVariant;

    return MouseRegion(
      onEnter: (_) {
        if (hasPreview) {
          _showPreview(context, row.previewKey, row.productImageUrl);
        }
      },
      onExit: (_) => _removePreview(),
      child: Container(
        key: row.previewKey,
        width: _wCode,
        height: 48,
        decoration: BoxDecoration(
          color: hasError
              ? cs.error.withOpacity(0.035)
              : row.productDocId.isNotEmpty
              ? Colors.green.withOpacity(0.03)
              : cs.surface,
          border: Border(
            right: BorderSide(color: borderColor),
            bottom: BorderSide(color: borderColor),
          ),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => _pickCodeForRow(index),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      row.codeC.text.trim().isEmpty ? '품번 선택' : row.codeC.text.trim(),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: row.codeC.text.trim().isEmpty
                            ? cs.onSurfaceVariant
                            : cs.onSurface,
                      ),
                    ),
                  ),
                  if (row.loading)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else if (row.productDocId.isNotEmpty)
                    Icon(
                      Icons.check_circle,
                      size: 16,
                      color: Colors.green.shade600,
                    )
                  else if (hasError)
                      Icon(Icons.error, size: 16, color: cs.error)
                    else
                      const SizedBox(width: 16, height: 16),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _dropdownCell<T>({
    required double width,
    required T? value,
    required String hint,
    required List<DropdownMenuItem<T>> items,
    required ValueChanged<T?> onChanged,
    required bool hasError,
    VoidCallback? onTap,
  }) {
    return _dataCell(
      width: width,
      hasError: hasError,
      child: DropdownButtonHideUnderline(
        child: DropdownButton<T>(
          value: value,
          hint: Center(
            child: Text(
              hint,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          items: items,
          onTap: onTap,
          onChanged: onChanged,
          isExpanded: true,
          alignment: Alignment.center,
          icon: Icon(
            Icons.arrow_drop_down,
            size: 16,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w800,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _textInputCell(
      TextEditingController controller,
      double width, {
        String? hint,
        TextInputType? keyboardType,
        required bool hasError,
      }) {
    return _dataCell(
      width: width,
      hasError: hasError,
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: const TextStyle(fontSize: 12),
          isDense: true,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 4,
            vertical: 10,
          ),
        ),
      ),
    );
  }

  Widget _rowItem(int index) {
    final row = _rows[index];
    final cs = Theme.of(context).colorScheme;
    final hasError = row.errorText != null;
    final isValidated = row.productDocId.isNotEmpty;

    final noBg = hasError
        ? cs.error.withOpacity(0.06)
        : isValidated
        ? Colors.green.withOpacity(0.05)
        : cs.surfaceContainerHighest.withOpacity(0.18);

    return Row(
      children: [
        Container(
          width: _wNo,
          height: 48,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: noBg,
            border: Border(
              right: BorderSide(
                color: hasError ? cs.error.withOpacity(0.45) : cs.outlineVariant,
              ),
              bottom: BorderSide(
                color: hasError ? cs.error.withOpacity(0.45) : cs.outlineVariant,
              ),
            ),
          ),
          child: Text(
            '${index + 1}',
            style: TextStyle(
              fontSize: 12,
              color: cs.onSurface,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        _dataCell(
          width: _wRemove,
          hasError: hasError,
          child: IconButton(
            padding: EdgeInsets.zero,
            visualDensity: VisualDensity.compact,
            tooltip: '행 삭제',
            onPressed: () => _removeRow(index),
            icon: Icon(
              Icons.remove_circle_outline,
              color: cs.error.withOpacity(0.85),
              size: 19,
            ),
          ),
        ),
        _codeCell(row, index),
        _dropdownCell<String>(
          width: _wCategory,
          value: row.categoryValue,
          hint: '',
          hasError: hasError,
          items: [
            const DropdownMenuItem<String>(
              value: '',
              alignment: Alignment.center,
              child: Text(' '),
            ),
            ..._categoryOptions.entries.map(
                  (e) => DropdownMenuItem<String>(
                value: e.key,
                alignment: Alignment.center,
                child: Center(
                  child: Text(e.value, textAlign: TextAlign.center),
                ),
              ),
            ),
          ],
          onTap: () => _copyFromPreviousIfEmpty(index, _CopyTarget.category),
          onChanged: (v) => setState(() => row.categoryValue =
          (v == null || (v is String && v.isEmpty)) ? null : v),
        ),
        _dropdownCell<String>(
          width: _wMaterial,
          value: row.material,
          hint: '',
          hasError: hasError,
          items: [
            const DropdownMenuItem<String>(
              value: '',
              alignment: Alignment.center,
              child: Text(' '),
            ),
            ..._materialOptions.map(
                  (e) => DropdownMenuItem<String>(
                value: e,
                alignment: Alignment.center,
                child: Center(child: Text(e, textAlign: TextAlign.center)),
              ),
            ),
          ],
          onTap: () => _copyFromPreviousIfEmpty(index, _CopyTarget.material),
          onChanged: (v) => setState(() => row.material =
          (v == null || (v is String && v.isEmpty)) ? null : v),
        ),
        _dropdownCell<String>(
          width: _wColor,
          value: row.color,
          hint: '',
          hasError: hasError,
          items: [
            const DropdownMenuItem<String>(
              value: '',
              alignment: Alignment.center,
              child: Text(' '),
            ),
            ..._colorOptions.map(
                  (e) => DropdownMenuItem<String>(
                value: e,
                alignment: Alignment.center,
                child: Center(child: Text(e, textAlign: TextAlign.center)),
              ),
            ),
          ],
          onTap: () => _copyFromPreviousIfEmpty(index, _CopyTarget.color),
          onChanged: (v) => setState(() => row.color =
          (v == null || (v is String && v.isEmpty)) ? null : v),
        ),
        _textInputCell(
          row.sizeC,
          _wSize,
          hint: '사이즈',
          hasError: hasError,
        ),
        _textInputCell(
          row.weightC,
          _wWeight,
          hint: '중량',
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          hasError: hasError,
        ),
        _dropdownCell<String?>(
          width: _wStock,
          value: row.stockOwnerUid,
          hint: '관리자 보유',
          hasError: hasError,
          items: [
            const DropdownMenuItem<String?>(
              value: null,
              alignment: Alignment.center,
              child: Center(
                child: Text('관리자 보유', textAlign: TextAlign.center),
              ),
            ),
            ..._staffOptions.map(
                  (e) => DropdownMenuItem<String?>(
                value: e.uid,
                alignment: Alignment.center,
                child: Center(
                  child: Text(
                    e.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ],
          onTap: () => _copyFromPreviousIfEmpty(index, _CopyTarget.stockOwner),
          onChanged: _staffLoading
              ? (_) {}
              : (v) => setState(() => row.stockOwnerUid = v),
        ),
      ],
    );
  }

  Widget _tableFooterActions(BuildContext context) {
    final cs = Theme.of(context).colorScheme;

    return Container(
      alignment: Alignment.center,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
      ),
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 10,
        runSpacing: 8,
        children: [
          OutlinedButton(
            onPressed: () => _addRows(1),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            child: const Text(
              '+ 1행',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
          OutlinedButton(
            onPressed: () => _addRows(10),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(0, 38),
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            child: const Text(
              '+ 10행',
              style: TextStyle(fontWeight: FontWeight.w800),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bottomBar(BuildContext context, bool isMobile) {
    final cs = Theme.of(context).colorScheme;

    final meta = Text(
      '입력 $_enteredCount개 · 완료 $_validatedCount개 · 오류 $_errorCount개',
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: cs.onSurfaceVariant,
      ),
    );

    final saveActions = Wrap(
      spacing: 8,
      runSpacing: 8,
      alignment: WrapAlignment.end,
      children: [
        OutlinedButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
          child: const Text(
            '취소',
            style: TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
        ElevatedButton.icon(
          onPressed: _saving ? null : _saveAll,
          icon: _saving
              ? const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          )
              : const Icon(Icons.save_outlined, size: 18),
          label: Text(
            _saving ? '저장 중...' : '데이터 저장',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: cs.primary,
            foregroundColor: cs.onPrimary,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ],
    );

    return Container(
      padding: EdgeInsets.fromLTRB(
        14,
        10,
        14,
        10 + MediaQuery.of(context).padding.bottom,
      ),
      decoration: BoxDecoration(
        color: cs.surface,
        border: Border(top: BorderSide(color: cs.outlineVariant)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.04),
            blurRadius: 14,
            offset: const Offset(0, -2),
          ),
        ],
      ),
      child: isMobile
          ? Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          meta,
          const SizedBox(height: 10),
          saveActions,
        ],
      )
          : Row(
        children: [
          meta,
          const Spacer(),
          saveActions,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isMobile = MediaQuery.of(context).size.width < 800;

    return Scaffold(
      backgroundColor: cs.surfaceContainerLowest,
      appBar: AppBar(
        title: const Text(
          '신규 재고 일괄 등록',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        centerTitle: false,
        backgroundColor: cs.surface,
        scrolledUnderElevation: 0,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: cs.outlineVariant, height: 1),
        ),
      ),
      bottomNavigationBar: _bottomBar(context, isMobile),
      body: Padding(
        padding: EdgeInsets.fromLTRB(
          isMobile ? 12 : 18,
          isMobile ? 12 : 18,
          isMobile ? 12 : 18,
          12,
        ),
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border.all(color: cs.outlineVariant),
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.02),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                return Scrollbar(
                  controller: _horizontalC,
                  thumbVisibility: true,
                  child: SingleChildScrollView(
                    controller: _horizontalC,
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: constraints.maxWidth,
                      ),
                      child: Align(
                        alignment: Alignment.topCenter,
                        child: SizedBox(
                          width: _tableWidth,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  _cellHeader('No.', _wNo),
                                  _cellHeader('삭제', _wRemove),
                                  _cellHeader('* 품번', _wCode),
                                  _cellHeader('분류', _wCategory),
                                  _cellHeader('재질', _wMaterial),
                                  _cellHeader('색상', _wColor),
                                  _cellHeader('사이즈', _wSize),
                                  _cellHeader('중량(g)', _wWeight),
                                  _cellHeader('보유 위치', _wStock),
                                ],
                              ),
                              Expanded(
                                child: Scrollbar(
                                  controller: _listC,
                                  thumbVisibility: true,
                                  child: ListView.builder(
                                    controller: _listC,
                                    itemCount: _rows.length,
                                    itemBuilder: (context, i) => _rowItem(i),
                                  ),
                                ),
                              ),
                              _tableFooterActions(context),
                            ],
                          ),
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
    );
  }
}

class _InventoryRegisterRowData {
  final TextEditingController codeC = TextEditingController();
  final TextEditingController sizeC = TextEditingController();
  final TextEditingController weightC = TextEditingController();
  final GlobalKey previewKey = GlobalKey();

  String? categoryValue;
  String? material;
  String? color;
  String? stockOwnerUid;
  String? errorText;

  String productDocId = '';
  String productSource = '';
  String productImageUrl = '';
  String lastValidatedCode = '';

  bool loading = false;

  void clear() {
    codeC.clear();
    sizeC.clear();
    weightC.clear();
    categoryValue = null;
    material = null;
    color = null;
    stockOwnerUid = null;
    errorText = null;
    productDocId = '';
    productSource = '';
    productImageUrl = '';
    lastValidatedCode = '';
    loading = false;
  }

  void dispose() {
    codeC.dispose();
    sizeC.dispose();
    weightC.dispose();
  }
}

class _StaffOption {
  final String uid;
  final String label;

  const _StaffOption({required this.uid, required this.label});
}

class _ProductSearchItem {
  final String code;
  final String docId;
  final String source;
  final String categoryValue;
  final String imageUrl;
  final String setCode;
  final String materialSummary;
  final String priceSummary;
  final String detailSummary;
  final int inventoryCount;
  final DateTime sortAt;

  const _ProductSearchItem({
    required this.code,
    required this.docId,
    required this.source,
    required this.categoryValue,
    required this.imageUrl,
    required this.setCode,
    required this.materialSummary,
    required this.priceSummary,
    required this.detailSummary,
    required this.inventoryCount,
    required this.sortAt,
  });

  _ProductSearchItem copyWith({int? inventoryCount, DateTime? sortAt}) {
    return _ProductSearchItem(
      code: code,
      docId: docId,
      source: source,
      categoryValue: categoryValue,
      imageUrl: imageUrl,
      setCode: setCode,
      materialSummary: materialSummary,
      priceSummary: priceSummary,
      detailSummary: detailSummary,
      inventoryCount: inventoryCount ?? this.inventoryCount,
      sortAt: sortAt ?? this.sortAt,
    );
  }
}

enum _CopyTarget { code, category, material, color, stockOwner }
