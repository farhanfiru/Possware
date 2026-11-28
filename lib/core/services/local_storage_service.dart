import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import '../../data/models/bill.dart';
import '../../data/models/dining_table.dart';
import '../../data/models/order.dart';
import '../../data/models/product.dart';
import '../../data/models/shop.dart';
import '../utils/app_logger.dart';

/// LocalStorageService handles zero-latency offline persistence for CFC POS.
/// Guarantees that the app is 100% functional with full menu, tables, billing,
/// and orders even when completely offline or during network dropouts.
class LocalStorageService {
  static final LocalStorageService _instance = LocalStorageService._internal();
  factory LocalStorageService() => _instance;
  LocalStorageService._internal();

  bool _isInitialized = false;
  Directory? _docsDir;

  List<Shop> _cachedShops = [];
  List<Product> _cachedProducts = [];
  List<DiningTable> _cachedTables = [];
  List<Bill> _cachedBills = [];
  List<OrderModel> _cachedOrders = [];

  List<Shop> getShops() => List.unmodifiable(_cachedShops);
  List<Product> getProducts() => List.unmodifiable(_cachedProducts);
  List<DiningTable> getTables() => List.unmodifiable(_cachedTables);
  List<Bill> getBills() => List.unmodifiable(_cachedBills);
  List<OrderModel> getOrders() => List.unmodifiable(_cachedOrders);

  Future<void> initialize() async {
    if (_isInitialized) return;
    try {
      _docsDir = await getApplicationDocumentsDirectory();
      await Future.wait([
        _loadShopsFromDisk(),
        _loadProductsFromDisk(),
        _loadTablesFromDisk(),
        _loadBillsFromDisk(),
        _loadOrdersFromDisk(),
        _loadTerminalOrdersFromDisk(),
      ]);

      // Seed fallback catalog if disk cache was completely empty
      if (_cachedShops.isEmpty) {
        _cachedShops = _getSeedShops();
        _saveShopsToDisk();
      }
      if (_cachedProducts.isEmpty) {
        _cachedProducts = _getSeedProducts();
        _saveProductsToDisk();
      }
      if (_cachedTables.isEmpty) {
        _cachedTables = _getSeedTables();
        _saveTablesToDisk();
      }

      _isInitialized = true;
    } catch (e) {
      if (kDebugMode) debugPrint('[LocalStorageService] Init error: $e');
      // Ensure seed data is always available in memory even if disk IO fails
      if (_cachedShops.isEmpty) _cachedShops = _getSeedShops();
      if (_cachedProducts.isEmpty) _cachedProducts = _getSeedProducts();
      if (_cachedTables.isEmpty) _cachedTables = _getSeedTables();
      _isInitialized = true;
    }
  }

  File _getFile(String filename) => File('${_docsDir!.path}/$filename');

  static final Map<String, Future<void>> _fileLocks = {};

  Future<void> _safeWriteFile(String filename, String content) async {
    while (_fileLocks.containsKey(filename)) {
      try {
        await _fileLocks[filename];
      } catch (_) {}
    }

    final completer = Completer<void>();
    _fileLocks[filename] = completer.future;

    try {
      if (_docsDir == null) {
        throw StateError('Cannot write $filename: LocalStorageService not initialized (_docsDir is null)');
      }
      final targetFile = _getFile(filename);
      final tmpFile = File('${targetFile.path}.tmp');
      await tmpFile.writeAsString(content, flush: true);

      // On Windows, target must be deleted before rename if it already exists
      if (Platform.isWindows && await targetFile.exists()) {
        try {
          await targetFile.delete();
        } catch (_) {}
      }
      await tmpFile.rename(targetFile.path);
    } catch (e) {
      // Fallback: direct write if rename fails
      try {
        await _getFile(filename).writeAsString(content, flush: true);
      } catch (err) {
        AppLogger.error('[LocalStorageService] Error writing $filename: $err');
        rethrow;
      }
    } finally {
      completer.complete();
      _fileLocks.remove(filename);
    }
  }

  // --------------------------------------------------------------------------
  // Shops
  // --------------------------------------------------------------------------
  Future<void> _loadShopsFromDisk() async {
    try {
      final file = _getFile('cfc_cache_shops.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        _cachedShops = list.map((j) => Shop.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> saveShops(List<Shop> shops) async {
    if (shops.isEmpty) return;
    _cachedShops = List.from(shops);
    await _saveShopsToDisk();
  }

  Future<void> _saveShopsToDisk() async {
    try {
      if (_docsDir == null) return;
      await _safeWriteFile('cfc_cache_shops.json', jsonEncode(_cachedShops.map((s) => s.toJson()).toList()));
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // Products
  // --------------------------------------------------------------------------
  Future<void> _loadProductsFromDisk() async {
    try {
      final file = _getFile('cfc_cache_products.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        _cachedProducts = list.map((j) => Product.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> saveProducts(List<Product> products) async {
    if (products.isEmpty) return;
    _cachedProducts = List.from(products);
    await _saveProductsToDisk();
  }

  Future<void> _saveProductsToDisk() async {
    try {
      if (_docsDir == null) return;
      await _safeWriteFile('cfc_cache_products.json', jsonEncode(_cachedProducts.map((p) => p.toJson()).toList()));
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // Dining Tables
  // --------------------------------------------------------------------------
  Future<void> _loadTablesFromDisk() async {
    try {
      final file = _getFile('cfc_cache_tables.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        _cachedTables = list.map((j) => DiningTable.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> saveTables(List<DiningTable> tables) async {
    if (tables.isEmpty) return;
    _cachedTables = List.from(tables);
    await _saveTablesToDisk();
  }

  Future<void> _saveTablesToDisk() async {
    try {
      if (_docsDir == null) return;
      await _safeWriteFile('cfc_cache_tables.json', jsonEncode(_cachedTables.map((t) => t.toJson()).toList()));
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // Bills (Historical & Today's bills)
  // --------------------------------------------------------------------------
  Future<void> _loadBillsFromDisk() async {
    try {
      final file = _getFile('cfc_cache_bills.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        _cachedBills = list.map((j) => Bill.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> saveBills(List<Bill> bills) async {
    _cachedBills = List.from(bills);
    await _saveBillsToDisk();
  }

  Future<void> upsertBill(Bill bill) async {
    final idx = _cachedBills.indexWhere((b) => b.id == bill.id);
    final previousBill = idx >= 0 ? _cachedBills[idx] : null;
    if (idx >= 0) {
      _cachedBills[idx] = bill;
    } else {
      _cachedBills.insert(0, bill);
    }
    try {
      await _saveBillsToDisk();
    } catch (e) {
      // Rollback in-memory cache on disk write failure
      if (idx >= 0) {
        _cachedBills[idx] = previousBill!;
      } else {
        _cachedBills.removeAt(0);
      }
      rethrow;
    }
  }

  Future<void> deleteBill(String billId) async {
    _cachedBills.removeWhere((b) => b.id == billId || b.orderId == billId);
    await _saveBillsToDisk();
  }

  Future<void> _saveBillsToDisk() async {
    if (_docsDir == null) {
      throw StateError('Cannot save bills: LocalStorageService not initialized (_docsDir is null)');
    }
    // Limit to latest 300 bills on disk for optimal mobile performance
    final toStore = _cachedBills.take(300).map((b) => b.toJson()).toList();
    await _safeWriteFile('cfc_cache_bills.json', jsonEncode(toStore));
  }

  // --------------------------------------------------------------------------
  // Active Orders
  // --------------------------------------------------------------------------
  Future<void> _loadOrdersFromDisk() async {
    try {
      final file = _getFile('cfc_cache_orders.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final List<dynamic> list = jsonDecode(content);
        _cachedOrders = list.map((j) => OrderModel.fromJson(j as Map<String, dynamic>)).toList();
      }
    } catch (_) {}
  }

  Future<void> saveOrders(List<OrderModel> orders) async {
    _cachedOrders = List.from(orders);
    await _saveOrdersToDisk();
  }

  Future<void> upsertOrder(OrderModel order) async {
    final idx = _cachedOrders.indexWhere((o) => o.id == order.id);
    final previousOrder = idx >= 0 ? _cachedOrders[idx] : null;
    if (idx >= 0) {
      _cachedOrders[idx] = order;
    } else {
      _cachedOrders.insert(0, order);
    }
    try {
      await _saveOrdersToDisk();
    } catch (e) {
      // Rollback in-memory cache on disk write failure
      if (idx >= 0) {
        _cachedOrders[idx] = previousOrder!;
      } else {
        _cachedOrders.removeAt(0);
      }
      rethrow;
    }
  }

  // Phase 3: Maps orderId -> timestamp when it was marked terminal with 24h TTL
  final Map<String, DateTime> _terminalOrderTimestamps = {};
  Set<String> get closedOrCancelledOrderIds => Set.unmodifiable(_terminalOrderTimestamps.keys);

  Future<void> _loadTerminalOrdersFromDisk() async {
    try {
      final file = _getFile('cfc_cache_terminal_orders.json');
      if (await file.exists()) {
        final content = await file.readAsString();
        final dynamic decoded = jsonDecode(content);
        final now = DateTime.now();
        final cutoff24h = now.subtract(const Duration(hours: 24));

        _terminalOrderTimestamps.clear();

        if (decoded is List) {
          // Backward compatibility: legacy simple list of string IDs
          for (final item in decoded) {
            if (item is String && item.isNotEmpty) {
              _terminalOrderTimestamps[item] = now;
            }
          }
        } else if (decoded is Map) {
          // Modern format: { "order_id": "ISO_TIMESTAMP" }
          for (final entry in decoded.entries) {
            final oId = entry.key;
            final tStr = entry.value as String?;
            if (tStr != null) {
              final t = DateTime.tryParse(tStr);
              if (t != null && t.isAfter(cutoff24h)) {
                _terminalOrderTimestamps[oId] = t;
              }
            }
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _saveTerminalOrdersToDisk() async {
    try {
      if (_docsDir == null) return;
      final Map<String, String> toSave = {};
      for (final entry in _terminalOrderTimestamps.entries) {
        toSave[entry.key] = entry.value.toIso8601String();
      }
      await _safeWriteFile('cfc_cache_terminal_orders.json', jsonEncode(toSave));
    } catch (_) {}
  }

  void markOrderTerminal(String orderId) {
    if (orderId.trim().isEmpty) return;
    _terminalOrderTimestamps[orderId.trim()] = DateTime.now();
    _saveTerminalOrdersToDisk();
  }

  void unmarkOrderTerminal(String orderId) {
    if (orderId.trim().isEmpty) return;
    if (_terminalOrderTimestamps.remove(orderId.trim()) != null) {
      _saveTerminalOrdersToDisk();
    }
  }

  /// Self-healing: if an order is marked terminal locally but has no bill locally or remotely,
  /// purge it from terminal status so it can be restored to active orders rather than lost.
  /// Never purges orders that have pending queue actions or were explicitly cancelled!
  void purgeOrphanTerminalOrders({
    required Set<String> knownBilledOrderIds,
    required Set<String> pendingQueueOrderIds,
    required Set<String> cancelledOrderIds,
  }) {
    final orphaned = _terminalOrderTimestamps.keys
        .where((oId) =>
            !knownBilledOrderIds.contains(oId) &&
            !pendingQueueOrderIds.contains(oId) &&
            !cancelledOrderIds.contains(oId))
        .toList();
    if (orphaned.isNotEmpty) {
      for (final id in orphaned) {
        _terminalOrderTimestamps.remove(id);
      }
      _saveTerminalOrdersToDisk();
    }
  }

  /// Phase 3 Reconcile: Purges any orders that Supabase authoritatively says are OPEN
  void reconcileWithRemoteOpenOrders(Iterable<String> openOrderIds) {
    bool changed = false;
    for (final id in openOrderIds) {
      if (_terminalOrderTimestamps.remove(id.trim()) != null) {
        changed = true;
      }
    }
    if (changed) {
      _saveTerminalOrdersToDisk();
    }
  }

  void clearTerminalOrders() {
    _terminalOrderTimestamps.clear();
    _saveTerminalOrdersToDisk();
  }

  Future<void> removeOrder(String orderId) async {
    if (orderId.trim().isEmpty) return;
    _cachedOrders.removeWhere((o) => o.id == orderId.trim());
    await _saveOrdersToDisk();
  }

  Future<void> deleteOrder(String orderId) {
    return removeOrder(orderId);
  }

  Future<void> _saveOrdersToDisk() async {
    if (_docsDir == null) {
      throw StateError('Cannot save orders: LocalStorageService not initialized (_docsDir is null)');
    }
    await _safeWriteFile('cfc_cache_orders.json', jsonEncode(_cachedOrders.map((o) => o.toJson()).toList()));
  }

  // --------------------------------------------------------------------------
  // Embedded Seed Data for First-Install Instant Offline Readiness
  // --------------------------------------------------------------------------
  List<Shop> _getSeedShops() {
    final now = DateTime.now();
    return [
      Shop(id: '11111111-1111-1111-1111-111111111101', name: 'Thejaj', code: 'THEJAJ', description: 'Authentic Shawarma & Shawaya Specialists', status: 'ACTIVE', displayOrder: 1, createdAt: now),
      Shop(id: '11111111-1111-1111-1111-111111111102', name: 'Fruvia', code: 'FRUVIA', description: 'Fresh Juices, Coolers & Thick Shakes', status: 'ACTIVE', displayOrder: 2, createdAt: now),
      Shop(id: '11111111-1111-1111-1111-111111111103', name: 'Chai Latte', code: 'CHAI-LATTE', description: 'Freshly Brewed Tea, Coffee & Hot Evening Snacks', status: 'ACTIVE', displayOrder: 3, createdAt: now),
      Shop(id: '11111111-1111-1111-1111-111111111104', name: 'Smoocho', code: 'SMOOCHO', description: 'Kunafa Bowls, Flavour Storm Cakes, Signature Desserts & Milk Specials', status: 'ACTIVE', displayOrder: 4, createdAt: now),
    ];
  }

  List<DiningTable> _getSeedTables() {
    return List.generate(10, (i) => DiningTable(
      id: 'table_${i + 1}',
      tableNumber: i + 1,
      tableName: 'Table ${i + 1}',
      capacity: (i == 3 || i == 7) ? 6 : (i == 9 ? 8 : (i % 2 == 0 ? 2 : 4)),
      status: 'AVAILABLE',
      isActive: true,
      floor: i < 5 ? 'Ground Floor' : 'First Floor',
    ));
  }

  List<Product> _getSeedProducts() {
    return [
      // Thejaj
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574212', shopId: '11111111-1111-1111-1111-111111111101', name: 'Shawaya (Full)', category: 'Shawaya', price: 550.0),
      Product(id: '7b0356d0-cfce-4f8e-ac2b-391ec9c066e4', shopId: '11111111-1111-1111-1111-111111111101', name: 'Shawaya (Half)', category: 'Shawaya', price: 300.0),
      Product(id: '749fb1d3-4b31-4441-a348-25c5e70c4759', shopId: '11111111-1111-1111-1111-111111111101', name: 'Shawaya (Quarter)', category: 'Shawaya', price: 150.0),
      Product(id: '0615c62a-021f-4d75-94a0-72d67a751536', shopId: '11111111-1111-1111-1111-111111111101', name: 'Rumali Roll Shawarma', category: 'Shawarma', price: 130.0),
      Product(id: 'fd551307-bf43-4578-a081-0c6b177fc5ec', shopId: '11111111-1111-1111-1111-111111111101', name: 'Rumali Plate Shawarma', category: 'Shawarma', price: 150.0),
      Product(id: '0615c62a-021f-4d75-94a0-72d67a751537', shopId: '11111111-1111-1111-1111-111111111101', name: 'Normal Roll Shawarma', category: 'Shawarma', price: 100.0),

      // Fruvia
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574221', shopId: '11111111-1111-1111-1111-111111111102', name: 'Avocado Shake', category: 'Shakes', price: 110.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574222', shopId: '11111111-1111-1111-1111-111111111102', name: 'Avocado Juice', category: 'Juice', price: 80.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574223', shopId: '11111111-1111-1111-1111-111111111102', name: 'Chikku Juice', category: 'Juice', price: 80.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574224', shopId: '11111111-1111-1111-1111-111111111102', name: 'Chikku Shake', category: 'Shakes', price: 110.0),
      Product(id: 'a918cde7-3a5e-4481-aef3-3f09157d8c5c', shopId: '11111111-1111-1111-1111-111111111102', name: 'Watermelon Juice', category: 'Juice', price: 80.0),
      Product(id: '66f521fa-2393-4807-b951-4a419fbe27b9', shopId: '11111111-1111-1111-1111-111111111102', name: 'Snickers Shake', category: 'Shakes', price: 110.0),
      Product(id: 'e001d91d-89cf-40ea-b97e-7f5fc2a3f05c', shopId: '11111111-1111-1111-1111-111111111102', name: 'Tender Coconut Juice', category: 'Juice', price: 80.0),
      Product(id: '92b3eb53-90bc-46e7-8a96-5c71136e35d1', shopId: '11111111-1111-1111-1111-111111111102', name: 'Tender Coconut Shake', category: 'Shakes', price: 110.0),

      // Chai Latte
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574231', shopId: '11111111-1111-1111-1111-111111111103', name: 'Chicken Kabab', category: 'Snacks', price: 35.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574232', shopId: '11111111-1111-1111-1111-111111111103', name: 'Boost', category: 'Hot Drinks', price: 25.0),
      Product(id: 'b2797f53-f347-4b26-a735-9ccb91278dd7', shopId: '11111111-1111-1111-1111-111111111103', name: 'Tea', category: 'Hot Drinks', price: 15.0),
      Product(id: 'f388d155-0582-400c-a7b4-ce1e8ba8e79b', shopId: '11111111-1111-1111-1111-111111111103', name: 'Samoosa', category: 'Snacks', price: 15.0),
      Product(id: '137042db-f2ca-4127-ab77-9521ef642ca7', shopId: '11111111-1111-1111-1111-111111111103', name: 'Ullivada', category: 'Snacks', price: 15.0),
      Product(id: 'bd8e8028-0ef6-4b68-9be1-f42bf86f0e40', shopId: '11111111-1111-1111-1111-111111111103', name: 'Thurakkalappam', category: 'Snacks', price: 25.0),

      // Smoocho
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574241', shopId: '11111111-1111-1111-1111-111111111104', name: 'Aseerathul Pistachio', category: 'Smoocho Signature', price: 150.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574242', shopId: '11111111-1111-1111-1111-111111111104', name: 'Aseerathul Kinder', category: 'Smoocho Signature', price: 150.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574243', shopId: '11111111-1111-1111-1111-111111111104', name: 'Aseerathul Hazelnut', category: 'Smoocho Signature', price: 150.0),
      Product(id: '22e97e85-9331-4781-9cd1-986b9c574244', shopId: '11111111-1111-1111-1111-111111111104', name: 'Aseerathul Coffee', category: 'Smoocho Signature', price: 150.0),
      Product(id: '86e64203-3dfd-4aa3-bd95-02bdd4ecd487', shopId: '11111111-1111-1111-1111-111111111104', name: 'Pista Kunafa', category: 'Kunafa Bowls', price: 279.0),
      Product(id: 'eea3e1df-204d-481a-a789-ce6660894f8d', shopId: '11111111-1111-1111-1111-111111111104', name: 'Pista Biscoff Kunafa', category: 'Kunafa Bowls', price: 279.0),
      Product(id: '923a8c68-a066-4665-a33b-30cb74736959', shopId: '11111111-1111-1111-1111-111111111104', name: 'White Chocolate Kunafa', category: 'Kunafa Bowls', price: 249.0),
      Product(id: '0da85e03-832d-41a8-890d-2b5516e245f1', shopId: '11111111-1111-1111-1111-111111111104', name: 'Salankatia Pistachio', category: 'Salankatia', price: 349.0),
      Product(id: 'e7cd474b-55d3-41e2-9685-0918311c050e', shopId: '11111111-1111-1111-1111-111111111104', name: 'Salankatia Biscoff', category: 'Salankatia', price: 349.0),
      Product(id: '57f76071-1a6a-4245-8009-544f43f63b36', shopId: '11111111-1111-1111-1111-111111111104', name: 'Salankatia Hazelnut', category: 'Salankatia', price: 349.0),
      Product(id: '286e6a9c-184f-47a7-bced-f20a77a95bbc', shopId: '11111111-1111-1111-1111-111111111104', name: 'Smoocho Bueno', category: 'Smoocho Signature', price: 199.0),
      Product(id: '0b6fd2ab-bd7f-4c97-af99-425fa7f2c720', shopId: '11111111-1111-1111-1111-111111111104', name: 'Vietnamese Iced Coffee', category: 'Crafted to Refresh', price: 99.0),
    ];
  }
}
