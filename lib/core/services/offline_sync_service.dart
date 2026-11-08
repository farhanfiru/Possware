import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cfc_pos/core/services/local_storage_service.dart';
import 'package:cfc_pos/core/utils/uuid_util.dart';
import 'package:cfc_pos/data/models/bill.dart';

/// OfflineSyncService manages the resilient, multi-day background sync queue.
/// Preserves exact creation timestamps, customer details, split payments,
/// and items so that historical data is pushed accurately to Supabase and Owner portal.
class OfflineSyncService extends ChangeNotifier {
  static final OfflineSyncService _instance = OfflineSyncService._internal();
  factory OfflineSyncService() => _instance;
  OfflineSyncService._internal();

  static const String _prefQueueKey = 'cfc_offline_sync_queue';
  static const String _prefOrderSeqKey = 'cfc_offline_order_seq';
  static const String _prefBillSeqKey = 'cfc_offline_bill_seq';

  List<Map<String, dynamic>> _queue = [];
  bool _isSyncing = false;
  bool _isOnline = true;
  bool _hasSyncErrors = false;
  String? _lastSyncErrorMessage;
  Timer? _syncTimer;
  Timer? _heartbeatTimer;
  SupabaseClient? _supabaseClient;
  Directory? _docsDir;

  VoidCallback? onSyncSuccess;

  List<Map<String, dynamic>> get queue => List.unmodifiable(_queue);
  int get pendingCount => _queue.length;
  bool get isSyncing => _isSyncing;
  bool get hasPendingItems => _queue.isNotEmpty;
  bool get isOnline => _isOnline;
  bool get hasSyncErrors => _hasSyncErrors;
  String? get lastSyncErrorMessage => _lastSyncErrorMessage;

  @visibleForTesting
  void clearQueueForTesting() {
    _queue.clear();
    _hasSyncErrors = false;
    _lastSyncErrorMessage = null;
  }

  Future<void> initialize(SupabaseClient client) async {
    _supabaseClient = client;
    try {
      _docsDir = await getApplicationDocumentsDirectory();
    } catch (_) {}

    await _loadQueue();

    // Start background sync timer every 8 seconds
    _syncTimer?.cancel();
    _syncTimer = Timer.periodic(const Duration(seconds: 8), (_) {
      drainQueue();
    });

    // Heartbeat connection checker every 10 seconds
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      checkConnection();
    });

    // Initial connection check & drain
    checkConnection().then((online) {
      if (online) drainQueue();
    });
  }

  void disposeService() {
    _syncTimer?.cancel();
    _heartbeatTimer?.cancel();
  }

  void markOnline() {
    if (!_isOnline) {
      _isOnline = true;
      notifyListeners();
      drainQueue();
    }
  }

  void markOffline() {
    if (_isOnline) {
      _isOnline = false;
      notifyListeners();
    }
  }

  Future<bool> checkConnection() async {
    try {
      final client = _supabaseClient ?? Supabase.instance.client;
      await client.from('shops').select('id').limit(1).timeout(const Duration(milliseconds: 1500));
      if (!_isOnline) {
        _isOnline = true;
        notifyListeners();
        drainQueue();
      }
      return true;
    } catch (_) {
      if (_isOnline) {
        _isOnline = false;
        notifyListeners();
      }
      return false;
    }
  }

  File? _getQueueFile() {
    if (_docsDir == null) return null;
    return File('${_docsDir!.path}/cfc_sync_queue.json');
  }

  Future<void> _loadQueue() async {
    try {
      final file = _getQueueFile();
      if (file != null && await file.exists()) {
        final content = await file.readAsString();
        if (content.trim().isNotEmpty) {
          final List<dynamic> list = jsonDecode(content);
          _queue = list.cast<Map<String, dynamic>>();
          notifyListeners();
          return;
        }
      }

      // Fallback to SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefQueueKey);
      if (raw != null && raw.isNotEmpty) {
        final List<dynamic> list = jsonDecode(raw);
        _queue = list.cast<Map<String, dynamic>>();
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> _saveQueue() async {
    try {
      final encoded = jsonEncode(_queue);
      final file = _getQueueFile();
      if (file != null) {
        await file.writeAsString(encoded);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefQueueKey, encoded);
      notifyListeners();
    } catch (_) {}
  }

  Future<String> generateOfflineOrderNumber({List<dynamic>? knownOrders, List<dynamic>? knownBills}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      final adjusted = now.subtract(const Duration(hours: 3));
      final dateStr = '${adjusted.year}${adjusted.month.toString().padLeft(2, '0')}${adjusted.day.toString().padLeft(2, '0')}';
      final dd = adjusted.day.toString().padLeft(2, '0');
      final mm = adjusted.month.toString().padLeft(2, '0');
      final billPrefix = '$dd$mm';

      int seq = prefs.getInt(_prefOrderSeqKey) ?? 0;
      final lastDate = prefs.getString('cfc_offline_order_date');
      if (lastDate != dateStr) {
        seq = 0;
        await prefs.setString('cfc_offline_order_date', dateStr);
        await prefs.setInt(_prefOrderSeqKey, 0);
      }

      // 1. Check highest order number in local storage active orders
      try {
        final localOrders = LocalStorageService().getOrders();
        for (final o in localOrders) {
          final parts = o.orderNumber.split('-');
          if (parts.length >= 3 && parts[1] == dateStr) {
            final n = int.tryParse(parts[2]);
            if (n != null && n > seq) seq = n;
          }
        }
      } catch (_) {}

      // 2. Check all bills on local disk (closed orders survive in bills)
      try {
        final localBills = LocalStorageService().getBills();
        for (final b in localBills) {
          if (b.orderNumber != null && b.orderNumber!.isNotEmpty) {
            final parts = b.orderNumber!.split('-');
            if (parts.length >= 3 && parts[1] == dateStr) {
              final n = int.tryParse(parts[2]);
              if (n != null && n > seq) seq = n;
            } else {
              final n = int.tryParse(b.displayOrderNumber);
              if (n != null && n > seq) seq = n;
            }
          }
          final bNum = b.billNumber.trim();
          if (bNum.startsWith('$billPrefix-')) {
            final parts = bNum.split('-');
            if (parts.length >= 2) {
              final n = int.tryParse(parts[1]);
              if (n != null && n > seq) seq = n;
            }
          }
        }
      } catch (_) {}

      // 3. Scan passed known bills
      if (knownBills != null && knownBills.isNotEmpty) {
        for (final dynamic b in knownBills) {
          try {
            final String? oNum = b.orderNumber as String?;
            if (oNum != null && oNum.isNotEmpty) {
              final parts = oNum.split('-');
              if (parts.length >= 3 && parts[1] == dateStr) {
                final n = int.tryParse(parts[2]);
                if (n != null && n > seq) seq = n;
              }
            }
            final String bNum = (b.billNumber as String? ?? '').trim();
            if (bNum.startsWith('$billPrefix-')) {
              final parts = bNum.split('-');
              if (parts.length >= 2) {
                final n = int.tryParse(parts[1]);
                if (n != null && n > seq) seq = n;
              }
            }
          } catch (_) {}
        }
      }

      // 4. Scan passed known orders
      if (knownOrders != null && knownOrders.isNotEmpty) {
        for (final dynamic o in knownOrders) {
          try {
            final String oNum = (o.orderNumber as String? ?? '').trim();
            final parts = oNum.split('-');
            if (parts.length >= 3 && parts[1] == dateStr) {
              final n = int.tryParse(parts[2]);
              if (n != null && n > seq) seq = n;
            }
          } catch (_) {}
        }
      }

      seq += 1;
      await prefs.setInt(_prefOrderSeqKey, seq);
      return 'ORD-$dateStr-${seq.toString().padLeft(4, '0')}';
    } catch (_) {
      return 'ORD-${DateTime.now().millisecondsSinceEpoch}';
    }
  }

  /// Computes business date respecting 3:00 AM daily cutoff
  static DateTime computeBusinessDate([DateTime? target]) {
    final dt = (target ?? DateTime.now()).toLocal();
    return dt.hour < 3 ? dt.subtract(const Duration(days: 1)) : dt;
  }

  Future<String> generateOfflineBillNumber({
    List<dynamic>? knownBills,
    List<dynamic>? knownOrders,
    int? preferredSequence,
    bool commitSequence = true,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final bizDate = computeBusinessDate();
      final dd = bizDate.day.toString().padLeft(2, '0');
      final mm = bizDate.month.toString().padLeft(2, '0');
      final prefix = '$dd$mm'; // e.g. '0211'
      final bizDateKey = '${bizDate.year}-$mm-$dd';

      final Set<int> existingSequences = {};

      // 1. Authoritative check from Supabase when online (syncs sequences across Tablet 1 & Tablet 2)
      if (_isOnline && _supabaseClient != null) {
        try {
          final cutoff = DateTime(bizDate.year, bizDate.month, bizDate.day, 3);
          final cutoffIso = cutoff.toUtc().toIso8601String();
          final results = await Future.wait([
            _supabaseClient!
                .from('bills')
                .select('bill_number')
                .gte('created_at', cutoffIso)
                .timeout(const Duration(milliseconds: 6000)),
            _supabaseClient!
                .from('orders')
                .select('order_number')
                .gte('created_at', cutoffIso)
                .timeout(const Duration(milliseconds: 6000)),
          ]);
          for (final row in (results[0] as List)) {
            final bNum = (row['bill_number'] as String? ?? '').trim();
            if (bNum.startsWith('$prefix-')) {
              final parts = bNum.split('-');
              if (parts.length >= 2) {
                final n = int.tryParse(parts[1]);
                if (n != null) existingSequences.add(n);
              }
            }
          }
          for (final row in (results[1] as List)) {
            final oNum = (row['order_number'] as String? ?? '').trim();
            if (oNum.startsWith('$prefix-')) {
              final parts = oNum.split('-');
              if (parts.length >= 2) {
                final n = int.tryParse(parts[1]);
                if (n != null) existingSequences.add(n);
              }
            }
          }
        } catch (_) {}
      }

      // 2. Check max bill sequence across known in-memory bills
      if (knownBills != null && knownBills.isNotEmpty) {
        for (final dynamic b in knownBills) {
          final String bNum = (b.billNumber as String? ?? '').trim();
          if (bNum.startsWith('$prefix-')) {
            final parts = bNum.split('-');
            if (parts.length >= 2) {
              final n = int.tryParse(parts[1]);
              if (n != null) existingSequences.add(n);
            }
          }
        }
      }

      // 3. Check max order sequence across known in-memory orders
      if (knownOrders != null && knownOrders.isNotEmpty) {
        for (final dynamic o in knownOrders) {
          final String oNum = (o.orderNumber as String? ?? '').trim();
          if (oNum.startsWith('$prefix-')) {
            final parts = oNum.split('-');
            if (parts.length >= 2) {
              final n = int.tryParse(parts[1]);
              if (n != null) existingSequences.add(n);
            }
          }
        }
      }

      // 4. Check max bill number in local disk storage for this business day prefix
      try {
        final localBills = LocalStorageService().getBills();
        for (final b in localBills) {
          final bNum = b.billNumber.trim();
          if (bNum.startsWith('$prefix-')) {
            final parts = bNum.split('-');
            if (parts.length >= 2) {
              final n = int.tryParse(parts[1]);
              if (n != null) existingSequences.add(n);
            }
          }
        }
      } catch (_) {}

      // 5. Check max order number in local disk storage for this business day prefix
      try {
        final localOrders = LocalStorageService().getOrders();
        for (final o in localOrders) {
          final oNum = o.orderNumber.trim();
          if (oNum.startsWith('$prefix-')) {
            final parts = oNum.split('-');
            if (parts.length >= 2) {
              final n = int.tryParse(parts[1]);
              if (n != null) existingSequences.add(n);
            }
          }
        }
      } catch (_) {}

      // 6. Check pending offline queue items
      for (final item in _queue) {
        try {
          final payload = item['payload'] as Map<String, dynamic>?;
          if (payload != null) {
            final billMap = payload['bill'] as Map<String, dynamic>?;
            final orderMap = payload['order'] as Map<String, dynamic>?;
            final bNum = (billMap?['bill_number'] as String?)?.trim();
            final oNum = (orderMap?['order_number'] as String?)?.trim();
            for (final numStr in [bNum, oNum]) {
              if (numStr != null && numStr.startsWith('$prefix-')) {
                final parts = numStr.split('-');
                if (parts.length >= 2) {
                  final n = int.tryParse(parts[1]);
                  if (n != null) existingSequences.add(n);
                }
              }
            }
          }
        } catch (_) {}
      }

      int assignedSeq;
      if (preferredSequence != null && preferredSequence > 0 && !existingSequences.contains(preferredSequence)) {
        assignedSeq = preferredSequence;
      } else {
        int maxSeq = 0;

        // Baseline floor: always respect the persisted sequence counter for today
        final lastBizDate = prefs.getString('cfc_offline_bill_day_key');
        if (lastBizDate == bizDateKey) {
          final prefSeq = prefs.getInt(_prefBillSeqKey) ?? 0;
          if (prefSeq > maxSeq) maxSeq = prefSeq;
        }

        for (final s in existingSequences) {
          if (s > maxSeq) maxSeq = s;
        }

        int next = maxSeq + 1;
        while (existingSequences.contains(next)) {
          next += 1;
        }
        assignedSeq = next;
      }

      if (commitSequence) {
        await commitBillSequence(assignedSeq, bizDateKey);
      }
      return '$prefix-${assignedSeq.toString().padLeft(3, '0')}';
    } catch (_) {
      final bizDate = computeBusinessDate();
      final dd = bizDate.day.toString().padLeft(2, '0');
      final mm = bizDate.month.toString().padLeft(2, '0');
      final seqStr = (preferredSequence ?? 1).toString().padLeft(3, '0');
      return '$dd$mm-$seqStr';
    }
  }

  /// Strictly commits a bill/order sequence counter so it only advances monotonically
  Future<void> commitBillSequence(int sequence, [String? bizDateKey]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final dateKey = bizDateKey ?? () {
        final bizDate = computeBusinessDate();
        final mm = bizDate.month.toString().padLeft(2, '0');
        final dd = bizDate.day.toString().padLeft(2, '0');
        return '${bizDate.year}-$mm-$dd';
      }();

      final lastDate = prefs.getString('cfc_offline_bill_day_key');
      if (lastDate != dateKey) {
        // Date rollover: reset sequence floor to today's initial sequence
        await prefs.setString('cfc_offline_bill_day_key', dateKey);
        await prefs.setInt(_prefBillSeqKey, sequence);
        return;
      }

      final current = prefs.getInt(_prefBillSeqKey) ?? 0;
      if (sequence > current) {
        await prefs.setInt(_prefBillSeqKey, sequence);
      }
    } catch (_) {}
  }

  Future<void> enqueue(String action, Map<String, dynamic> payload) async {
    // Phase 2 & Phase 6: Queue Coalescing (Last write wins & payment supersedes older drafts/unpaid bills)
    String? targetOrderId;
    String? targetBillId;

    if (action == 'RECORD_PAYMENT') {
      targetBillId = payload['bill_id'] as String?;
      targetOrderId = (payload['full_bill'] as Map?)?['order_id'] as String? ?? payload['order_id'] as String?;
    } else if (action == 'CLOSE_ORDER') {
      targetOrderId = payload['order_id'] as String?;
      targetBillId = (payload['bill'] as Map?)?['id'] as String?;
    } else if (action == 'SAVE_BILL') {
      targetBillId = (payload['bill'] as Map?)?['id'] as String?;
      targetOrderId = (payload['bill'] as Map?)?['order_id'] as String?;
    } else if (action == 'CANCEL_ORDER') {
      targetOrderId = payload['order_id'] as String?;
      targetBillId = (payload['bill'] as Map?)?['id'] as String?;
    } else if (action == 'SAVE_ORDER') {
      targetOrderId = (payload['order'] as Map?)?['id'] as String?;
    }

    if (action == 'RECORD_PAYMENT') {
      // A payment settles the bill and completes the order.
      // Purge any older pending CLOSE_ORDER or SAVE_BILL for this bill or order!
      _queue.removeWhere((q) {
        final qAct = q['action'] as String;
        final qPayload = q['payload'] as Map<String, dynamic>?;
        if (qPayload == null) return false;

        final qBillId = qPayload['bill_id'] as String? ?? (qPayload['bill'] as Map?)?['id'] as String?;
        final qOrdId = qPayload['order_id'] as String? ??
            (qPayload['order'] as Map?)?['id'] as String? ??
            (qPayload['bill'] as Map?)?['order_id'] as String?;

        final matchesBill = targetBillId != null && targetBillId.isNotEmpty && qBillId == targetBillId;
        final matchesOrder = targetOrderId != null && targetOrderId.isNotEmpty && qOrdId == targetOrderId;

        if (matchesBill || matchesOrder) {
          if (qAct == 'CLOSE_ORDER' || qAct == 'SAVE_BILL') {
            return true;
          }
        }
        return false;
      });

      // Refinement 1: DO NOT DROP SAVE_ORDER! Update its status to COMPLETED so all order_items are saved!
      if (targetOrderId != null && targetOrderId.isNotEmpty) {
        for (final q in _queue) {
          if (q['action'] == 'SAVE_ORDER') {
            final qOrdId = (q['payload']?['order'] as Map?)?['id'] as String?;
            if (qOrdId == targetOrderId) {
              final ordMap = q['payload']?['order'] as Map<String, dynamic>?;
              if (ordMap != null) {
                ordMap['status'] = 'COMPLETED';
              }
            }
          }
        }
      }
    } else if (action == 'CLOSE_ORDER' || action == 'CANCEL_ORDER') {
      // If a payment is already queued for this bill/order, do NOT overwrite it with an older CLOSE_ORDER!
      final hasPendingPayment = _queue.any((q) {
        if (q['action'] != 'RECORD_PAYMENT') return false;
        final qP = q['payload'] as Map<String, dynamic>?;
        final qBId = qP?['bill_id'] as String? ?? (qP?['full_bill'] as Map?)?['id'] as String?;
        final qOId = (qP?['full_bill'] as Map?)?['order_id'] as String? ?? qP?['order_id'] as String?;
        return (targetBillId != null && qBId == targetBillId) || (targetOrderId != null && qOId == targetOrderId);
      });
      if (hasPendingPayment) {
        return; // Payment already queued and supersedes this older close
      }

      // Refinement 1: DO NOT DROP SAVE_ORDER! Update its status so order_items are preserved!
      if (targetOrderId != null && targetOrderId.isNotEmpty) {
        final terminalStatus = action == 'CANCEL_ORDER' ? 'CANCELLED' : 'COMPLETED';
        for (final q in _queue) {
          if (q['action'] == 'SAVE_ORDER') {
            final qOrdId = (q['payload']?['order'] as Map?)?['id'] as String?;
            if (qOrdId == targetOrderId) {
              final ordMap = q['payload']?['order'] as Map<String, dynamic>?;
              if (ordMap != null) {
                ordMap['status'] = terminalStatus;
              }
            }
          }
        }
      }
    } else if (action == 'SAVE_ORDER' && targetOrderId != null && targetOrderId.isNotEmpty) {
      // Replace older draft for the same order ID
      _queue.removeWhere((q) {
        if (q['action'] == 'SAVE_ORDER') {
          final qOrdId = (q['payload']?['order'] as Map?)?['id'] as String?;
          return qOrdId == targetOrderId;
        }
        return false;
      });
    }

    final item = {
      'id': 'SYNC_${DateTime.now().microsecondsSinceEpoch}',
      'action': action,
      'payload': payload,
      'createdAt': DateTime.now().toIso8601String(),
      'retryCount': 0,
    };
    _queue.add(item);
    await _saveQueue();
    // Try immediate drain if online
    if (_isOnline) {
      drainQueue();
    }
  }

  Future<void>? _activeDrainFuture;

  /// Phase 4: Strictly awaitable queue drain. If a drain is already running,
  /// callers will await the ongoing drain before proceeding, ensuring all pending
  /// offline items finish pushing before any remote refetch is executed.
  Future<void> drainQueue() async {
    if (_activeDrainFuture != null) {
      return _activeDrainFuture!;
    }
    if (_queue.isEmpty) return;

    _activeDrainFuture = _performDrain();
    try {
      await _activeDrainFuture;
    } finally {
      _activeDrainFuture = null;
    }
  }

  Future<void> _performDrain() async {
    final client = _supabaseClient ?? Supabase.instance.client;

    _isSyncing = true;
    notifyListeners();

    final List<Map<String, dynamic>> remaining = [];
    final Set<String> failedEntityIds = {};
    bool networkFailureOccurred = false;

    for (final item in _queue) {
      if (networkFailureOccurred) {
        remaining.add(item);
        continue;
      }

      final action = item['action'] as String;
      final payload = Map<String, dynamic>.from(item['payload'] as Map);

      final itemBillId = payload['bill_id'] as String? ??
          (payload['bill'] as Map?)?['id'] as String? ??
          (payload['full_bill'] as Map?)?['id'] as String?;
      final itemOrderId = payload['order_id'] as String? ??
          (payload['order'] as Map?)?['id'] as String? ??
          (payload['bill'] as Map?)?['order_id'] as String? ??
          (payload['full_bill'] as Map?)?['order_id'] as String?;

      // Phase 6: Head-of-line blocking per entity. If an earlier operation on this bill or order failed,
      // preserve strict FIFO order by not executing subsequent dependent operations until retry succeeds.
      if ((itemBillId != null && itemBillId.isNotEmpty && failedEntityIds.contains(itemBillId)) ||
          (itemOrderId != null && itemOrderId.isNotEmpty && failedEntityIds.contains(itemOrderId))) {
        remaining.add(item);
        continue;
      }

      // Phase 2: Guard against stale OPEN status replaying over locally closed/cancelled orders
      if (action == 'SAVE_ORDER') {
        final orderMap = payload['order'] as Map<String, dynamic>?;
        final oId = orderMap?['id'] as String?;
        if (oId != null && oId.isNotEmpty) {
          if (LocalStorageService().closedOrCancelledOrderIds.contains(oId)) {
            orderMap!['status'] = 'COMPLETED';
          }
        }
      }

      // Phase 6: Send-time truth resolution for bills.
      // If the bill was settled locally (PAID), upgrade the snapshot before sending so it NEVER sends UNPAID!
      if (action == 'CLOSE_ORDER' || action == 'SAVE_BILL') {
        final billMap = (action == 'CLOSE_ORDER' ? payload['bill'] : payload['bill']) as Map<String, dynamic>?;
        if (billMap != null) {
          final bId = billMap['id'] as String? ?? itemBillId;
          final bOrdId = billMap['order_id'] as String? ?? itemOrderId;

          Bill? localSettled;
          final localBills = LocalStorageService().getBills();
          if (bId != null && bId.isNotEmpty) {
            localSettled = localBills.where((b) => b.id == bId && b.isPaid).firstOrNull;
          }
          if (localSettled == null && bOrdId != null && bOrdId.isNotEmpty) {
            localSettled = localBills.where((b) => b.orderId == bOrdId && b.isPaid).firstOrNull;
          }

          // Refinement 4: Only upgrade if the local bill is genuinely paid (NOT cancelled or refunded)
          if (localSettled != null && !localSettled.isCancelled && !localSettled.isRefunded) {
            billMap['payment_status'] = 'PAID';
            billMap['status'] = 'PAID';
            billMap['paid_amount'] = localSettled.paidAmount;
            billMap['cash_amount'] = localSettled.cashAmount;
            billMap['upi_amount'] = localSettled.upiAmount;
            billMap['payment_method'] = localSettled.paymentMethod;
          }
        }
      }

      try {
        await _executeAction(client, action, payload);
      } catch (e) {
        if (kDebugMode) {
          debugPrint('[OfflineSyncService] Sync action $action failed: $e');
        }

        final errStr = e.toString().toLowerCase();
        final isNetwork = errStr.contains('socket') ||
            errStr.contains('timeout') ||
            errStr.contains('failed host lookup') ||
            errStr.contains('connection refused') ||
            errStr.contains('network is unreachable') ||
            errStr.contains('handshake') ||
            errStr.contains('clientexception');
        final isDependencyError = errStr.contains('23503') || errStr.contains('foreign key');

        if (isNetwork) {
          markOffline();
          networkFailureOccurred = true;
          // Network outages do NOT increment retryCount (prevents flagging healthy items during outages)
        } else if (isDependencyError) {
          // Dependency errors (waiting for parent order/bill) do NOT increment retryCount
        } else {
          // Genuine server rejections or schema errors increment retryCount
          final retries = ((item['retryCount'] as int?) ?? 0) + 1;
          item['retryCount'] = retries;

          if (retries >= 5) {
            _hasSyncErrors = true;
            _lastSyncErrorMessage = 'Action $action failed on ${itemOrderId ?? itemBillId ?? "item"}: $e';
            debugPrint('[OfflineSyncService] Action $action for entity $itemOrderId/$itemBillId reached $retries retries: $e');
          }
        }

        // Always keep in remaining queue (NEVER drop items)
        remaining.add(item);

        if (itemBillId != null && itemBillId.isNotEmpty) failedEntityIds.add(itemBillId);
        if (itemOrderId != null && itemOrderId.isNotEmpty) failedEntityIds.add(itemOrderId);
      }
    }

    _queue = remaining;
    if (_queue.isEmpty) {
      _hasSyncErrors = false;
    }
    await _saveQueue();

    _isSyncing = false;
    notifyListeners();

    if (!networkFailureOccurred) {
      markOnline();
      onSyncSuccess?.call();
    }
  }

  Future<void> _executeAction(
    SupabaseClient client,
    String action,
    Map<String, dynamic> payload,
  ) async {
    switch (action) {
      case 'SAVE_ORDER':
        final orderData = Map<String, dynamic>.from(payload['order'] as Map);
        final itemsData = (payload['items'] as List).cast<Map<String, dynamic>>();

        // Atomic RPC guarantees header & items commit together in one transaction.
        // If RPC fails, this re-throws to remain in the queue rather than partially wiping items.
        await client.rpc('save_order_transaction', params: {
          'p_order': orderData,
          'p_items': itemsData,
        }).timeout(const Duration(seconds: 15));
        break;

      case 'SAVE_BILL':
        final rawBill = Map<String, dynamic>.from(payload['bill'] as Map);
        final billItems = (payload['bill_items'] as List?)?.cast<Map<String, dynamic>>() ?? [];
        final billVersions = (payload['bill_versions'] as List?)?.cast<Map<String, dynamic>>() ?? [];

        final rawCreated = rawBill['created_at']?.toString();
        DateTime dtCreated;
        if (rawCreated != null && rawCreated.isNotEmpty) {
          dtCreated = DateTime.tryParse(rawCreated)?.toUtc() ?? DateTime.now().toUtc();
        } else {
          dtCreated = DateTime.now().toUtc();
        }
        final createdAtStr = dtCreated.toIso8601String();

        final rawPrinted = rawBill['printed_at']?.toString();
        final printedAtStr = (rawPrinted != null && rawPrinted.isNotEmpty)
            ? (DateTime.tryParse(rawPrinted)?.toUtc().toIso8601String() ?? createdAtStr)
            : createdAtStr;

        // Standard 3:00 AM business cutoff: transactions between 12:00 AM and 2:59 AM belong to previous business day
        final localCreated = dtCreated.toLocal();
        final cutoffDate = (localCreated.hour < 3)
            ? DateTime(localCreated.year, localCreated.month, localCreated.day - 1)
            : DateTime(localCreated.year, localCreated.month, localCreated.day);
        final calculatedBizDate = '${cutoffDate.year}-${cutoffDate.month.toString().padLeft(2, '0')}-${cutoffDate.day.toString().padLeft(2, '0')}';
        final bizDate = rawBill['business_date'] ?? calculatedBizDate;
        final pm = rawBill['payment_method']?.toString().toUpperCase();

        double cashAmt = (rawBill['cash_amount'] as num?)?.toDouble() ?? 0.0;
        double upiAmt = (rawBill['upi_amount'] as num?)?.toDouble() ?? 0.0;
        final paidAmt = (rawBill['paid_amount'] as num?)?.toDouble() ?? 0.0;
        if (cashAmt == 0.0 && upiAmt == 0.0 && paidAmt > 0) {
          if (pm == 'SPLIT') {
            final notes = rawBill['delivery_notes']?.toString() ?? '';
            final cMatch = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false).firstMatch(notes);
            final gMatch = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false).firstMatch(notes);
            cashAmt = cMatch != null ? double.tryParse(cMatch.group(1)!) ?? 0.0 : 0.0;
            upiAmt = gMatch != null ? double.tryParse(gMatch.group(1)!) ?? 0.0 : 0.0;
          } else if (pm == 'UPI' || pm == 'GPAY' || pm == 'CARD') {
            upiAmt = paidAmt;
          } else {
            cashAmt = paidAmt;
          }
        }

        // Phase 6: Local-truth check. If local storage already has this bill marked PAID,
        // NEVER allow a stale UNPAID snapshot from an older close_order to overwrite it!
        String effectivePaymentStatus = rawBill['payment_status'] ?? 'UNPAID';
        String effectiveStatus = rawBill['status'] ?? 'PRINTED';
        double effectivePaidAmt = paidAmt;
        double effectiveCashAmt = cashAmt;
        double effectiveUpiAmt = upiAmt;
        String? effectivePm = (pm != null && pm != 'PENDING' && pm.isNotEmpty) ? (pm == 'GPAY' ? 'UPI' : pm) : null;

        final rawBId = rawBill['id']?.toString();
        if (effectivePaymentStatus != 'PAID' && rawBId != null && rawBId.isNotEmpty) {
          final localB = LocalStorageService().getBills().where((b) => b.id == rawBId && b.isPaid).firstOrNull;
          if (localB != null && !localB.isCancelled && !localB.isRefunded) {
            effectivePaymentStatus = 'PAID';
            effectiveStatus = 'PAID';
            effectivePaidAmt = localB.paidAmount;
            effectiveCashAmt = localB.cashAmount;
            effectiveUpiAmt = localB.upiAmount;
            effectivePm = localB.paymentMethod == 'GPAY' ? 'UPI' : localB.paymentMethod;
          }
        }

        // Whitelist ONLY actual columns of the bills table in Supabase
        final billData = <String, dynamic>{
          'id': rawBill['id'],
          'bill_number': rawBill['bill_number'],
          'order_id': (rawBill['order_id'] != null && rawBill['order_id'].toString().trim().isNotEmpty)
              ? rawBill['order_id']
              : null,
          'business_date': bizDate,
          'subtotal': rawBill['subtotal'] ?? 0.0,
          'discount': rawBill['discount'] ?? 0.0,
          'tax': rawBill['tax'] ?? 0.0,
          'total_amount': rawBill['total_amount'] ?? 0.0,
          'paid_amount': effectivePaidAmt,
          'cash_amount': effectiveCashAmt,
          'upi_amount': effectiveUpiAmt,
          'current_version': rawBill['current_version'] ?? 1,
          'status': effectiveStatus,
          'payment_status': effectivePaymentStatus,
          'created_at': createdAtStr,
          'printed_at': printedAtStr,
        };

        if (effectivePm != null && effectivePm.isNotEmpty) {
          billData['payment_method'] = effectivePm;
        }

        // Upsert bill preserving exact created_at, printed_at, bill_number
        try {
          await client.from('bills').upsert(billData, onConflict: 'id');
        } catch (e) {
          final errStr = e.toString().toLowerCase();
          if (errStr.contains('bills_order_id_key')) {
            // Bill already exists for this order in Supabase: adopt its id and update it
            try {
              final existingBillByOrder = await client
                  .from('bills')
                  .select('id, bill_number')
                  .eq('order_id', billData['order_id'])
                  .maybeSingle();
              if (existingBillByOrder != null) {
                billData['id'] = existingBillByOrder['id'];
                billData['bill_number'] = existingBillByOrder['bill_number'];
                await client.from('bills').upsert(billData, onConflict: 'id');
              }
            } catch (_) {}
          } else if (errStr.contains('bills_bill_number_business_date_key') ||
              errStr.contains('duplicate key value violates unique constraint') ||
              errStr.contains('bills_bill_number_key')) {
            // Find highest bill number for this business date and assign next sequential
            final bDate = billData['business_date'] ?? billData['created_at']?.toString().split('T').first;
            try {
              final cutoffIso = DateTime(cutoffDate.year, cutoffDate.month, cutoffDate.day, 3).toUtc().toIso8601String();
              final existingBills = await client
                  .from('bills')
                  .select('bill_number')
                  .or('business_date.eq.$bDate,created_at.gte.$cutoffIso');
              int maxN = 0;
              for (final row in (existingBills as List)) {
                final bStr = row['bill_number']?.toString() ?? '';
                final parts = bStr.split('-');
                final numPart = parts.length > 1 ? parts.last : parts.first;
                final n = int.tryParse(numPart);
                if (n != null && n > maxN) maxN = n;
              }
              final now = DateTime.now();
              final dd = now.day.toString().padLeft(2, '0');
              final mm = now.month.toString().padLeft(2, '0');
              billData['bill_number'] = '$dd$mm-${(maxN + 1).toString().padLeft(3, '0')}';
              await client.from('bills').upsert(billData, onConflict: 'id');
            } catch (_) {
              await client.from('bills').upsert(billData, onConflict: 'id');
            }
          } else {
            rethrow;
          }
        }

        for (final v in billVersions) {
          try {
            await client.from('bill_versions').upsert(v, onConflict: 'id');
          } catch (_) {}
        }

        // Clean up any previously inserted items for this bill before re-inserting, to prevent duplicate items
        final billId = billData['id'] as String?;
        if (billId != null) {
          try {
            await client.from('bill_items').delete().eq('bill_id', billId);
          } catch (_) {}
        }

        final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
        for (final bi in billItems) {
          final m = Map<String, dynamic>.from(bi);
          final pid = m['product_id']?.toString().trim();
          final validPid = (pid != null && pid.isNotEmpty && !pid.startsWith('CUSTOM') && uuidRegex.hasMatch(pid))
              ? pid
              : null;
          final sid = m['shop_id']?.toString().trim();
          final validSid = (sid != null && sid.length >= 10) ? sid : '11111111-1111-1111-1111-111111111101';
          final cleanItem = <String, dynamic>{
            'id': m['id'] ?? UuidUtil.newUuid(),
            'bill_id': billId,
            'shop_id': validSid,
            'product_id': validPid,
            'product_name': m['product_name'] ?? 'Item',
            'quantity': (m['quantity'] as num?)?.toInt() ?? 1,
            'unit_price': (m['unit_price'] as num?)?.toDouble() ?? 0.0,
            'subtotal': (m['subtotal'] as num?)?.toDouble() ?? 0.0,
          };
          try {
            await client.from('bill_items').upsert(cleanItem, onConflict: 'id');
          } catch (_) {
            try {
              await client.from('bill_items').insert(cleanItem);
            } catch (_) {}
          }
        }
        break;

      case 'RECORD_PAYMENT':
        final billId = payload['bill_id'] as String;
        final billUpdates = Map<String, dynamic>.from((payload['bill_updates'] as Map?) ?? {});
        final notesUpdate = payload['order_notes'] as String?;
        final orderId = payload['order_id'] as String?;

        // 0. Ensure order exists in Supabase so foreign key constraint is satisfied
        if (orderId != null && orderId.isNotEmpty) {
          try {
            final fullBill = (payload['full_bill'] as Map?);
            final rawOrdType = (fullBill?['order_type'] as String?)?.toUpperCase();
            final hasDelivAddr = (fullBill?['delivery_address'] as String?)?.trim().isNotEmpty ?? false;
            final isDeliv = rawOrdType == 'DELIVERY' || hasDelivAddr;
            final dbOrdType = isDeliv
                ? 'DELIVERY'
                : (rawOrdType == 'PARCEL'
                    ? 'PARCEL'
                    : (rawOrdType == 'WALKIN' || rawOrdType == 'TAKE_AWAY'
                        ? 'WALKIN'
                        : ((fullBill?['table_display'] as String?)?.trim().isNotEmpty ?? false ? 'DINE_IN' : null)));

            final ordUpsert = <String, dynamic>{
              'id': orderId,
              'status': 'COMPLETED',
              'total_amount': fullBill?['total_amount'] ?? 0.0,
              'subtotal': fullBill?['subtotal'] ?? 0.0,
            };
            if (fullBill?['order_number'] != null) {
              ordUpsert['order_number'] = fullBill!['order_number'];
            }
            if (dbOrdType != null) {
              ordUpsert['order_type'] = dbOrdType;
            }
            await client.from('orders').upsert(ordUpsert, onConflict: 'id');
          } catch (_) {}
        }

        // 1. Upsert complete bill if provided, otherwise apply updates
        if (payload['full_bill'] != null) {
          final billMap = Map<String, dynamic>.from(payload['full_bill'] as Map);
          billMap.remove('parcel_charge');
          billMap.remove('order_number');
          billMap.remove('order_type');
          billMap.remove('customer_name');
          billMap.remove('customer_phone');
          billMap.remove('delivery_address');
          billMap.remove('delivery_notes');
          billMap.remove('table_display');
          if (billMap['payment_method'] == 'GPAY') {
            billMap['payment_method'] = 'UPI';
          }
          final pAmt = (billMap['paid_amount'] as num?)?.toDouble() ?? 0.0;
          final cAmt = (billMap['cash_amount'] as num?)?.toDouble() ?? 0.0;
          final uAmt = (billMap['upi_amount'] as num?)?.toDouble() ?? 0.0;
          if (cAmt == 0.0 && uAmt == 0.0 && pAmt > 0) {
            final m = (billMap['payment_method'] ?? '').toString().toUpperCase();
            if (m == 'SPLIT') {
              final notes = billMap['delivery_notes']?.toString() ?? '';
              final cMatch = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false).firstMatch(notes);
              final gMatch = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false).firstMatch(notes);
              billMap['cash_amount'] = cMatch != null ? double.tryParse(cMatch.group(1)!) ?? 0.0 : 0.0;
              billMap['upi_amount'] = gMatch != null ? double.tryParse(gMatch.group(1)!) ?? 0.0 : 0.0;
            } else if (m == 'UPI' || m == 'GPAY' || m == 'CARD') {
              billMap['upi_amount'] = pAmt;
              billMap['cash_amount'] = 0.0;
            } else {
              billMap['cash_amount'] = pAmt;
              billMap['upi_amount'] = 0.0;
            }
          }
          await client.from('bills').upsert(billMap, onConflict: 'id');
        } else if (billUpdates.isNotEmpty) {
          final cleanUpdates = Map<String, dynamic>.from(billUpdates);
          cleanUpdates.remove('parcel_charge');
          if (cleanUpdates['payment_method'] == 'GPAY') {
            cleanUpdates['payment_method'] = 'UPI';
          }
          final pAmt = (cleanUpdates['paid_amount'] as num?)?.toDouble() ?? 0.0;
          final cAmt = (cleanUpdates['cash_amount'] as num?)?.toDouble() ?? 0.0;
          final uAmt = (cleanUpdates['upi_amount'] as num?)?.toDouble() ?? 0.0;
          if (cAmt == 0.0 && uAmt == 0.0 && pAmt > 0) {
            final m = (cleanUpdates['payment_method'] ?? '').toString().toUpperCase();
            if (m == 'SPLIT') {
              final notes = cleanUpdates['delivery_notes']?.toString() ?? notesUpdate ?? '';
              final cMatch = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false).firstMatch(notes);
              final gMatch = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false).firstMatch(notes);
              cleanUpdates['cash_amount'] = cMatch != null ? double.tryParse(cMatch.group(1)!) ?? 0.0 : 0.0;
              cleanUpdates['upi_amount'] = gMatch != null ? double.tryParse(gMatch.group(1)!) ?? 0.0 : 0.0;
            } else if (m == 'UPI' || m == 'GPAY' || m == 'CARD') {
              cleanUpdates['upi_amount'] = pAmt;
              cleanUpdates['cash_amount'] = 0.0;
            } else {
              cleanUpdates['cash_amount'] = pAmt;
              cleanUpdates['upi_amount'] = 0.0;
            }
          }
          await client.from('bills').update(cleanUpdates).eq('id', billId);
        }

        // 2. Upsert bill items if provided
        if (payload['bill_items'] != null) {
          final uuidRegex = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
          final itemsList = (payload['bill_items'] as List).map((i) {
            final m = Map<String, dynamic>.from(i as Map);
            final pid = m['product_id']?.toString().trim();
            final validPid = (pid != null && pid.isNotEmpty && !pid.startsWith('CUSTOM') && uuidRegex.hasMatch(pid))
                ? pid
                : null;
            final sid = m['shop_id']?.toString().trim();
            final validSid = (sid != null && sid.length >= 10) ? sid : '11111111-1111-1111-1111-111111111101';
            return <String, dynamic>{
              'id': m['id'] ?? UuidUtil.newUuid(),
              'bill_id': billId,
              'shop_id': validSid,
              'product_id': validPid,
              'product_name': m['product_name'] ?? 'Item',
              'quantity': (m['quantity'] as num?)?.toInt() ?? 1,
              'unit_price': (m['unit_price'] as num?)?.toDouble() ?? 0.0,
              'subtotal': (m['subtotal'] as num?)?.toDouble() ?? 0.0,
            };
          }).toList();
          if (itemsList.isNotEmpty) {
            try {
              await client.from('bill_items').delete().eq('bill_id', billId);
            } catch (_) {}
            await client.from('bill_items').upsert(itemsList, onConflict: 'id');
          }
        }

        // 3. Mark order completed (DO NOT touch delivery_notes — it must remain purely customer delivery instructions)
        if (orderId != null) {
          final ordUpdate = <String, dynamic>{'status': 'COMPLETED'};
          try {
            await client.from('orders').update(ordUpdate).eq('id', orderId);
          } catch (_) {}
        }

        // 5. Clean local disk cache only if bill is fully settled (PAID)
        final isPaid = (billUpdates['payment_status'] ?? '').toString().toUpperCase() == 'PAID' ||
            ((payload['full_bill'] as Map?)?['payment_status'] ?? '').toString().toUpperCase() == 'PAID';
        if (isPaid) {
          LocalStorageService().deleteBill(billId);
          if (orderId != null) {
            LocalStorageService().deleteBill(orderId);
          }
        }
        break;

      case 'VOID_REFUND':
        final requestData = Map<String, dynamic>.from(payload['request'] as Map);
        await client.from('void_refund_requests').upsert(requestData, onConflict: 'id');
        break;

      case 'CANCEL_ORDER':
        final orderId = payload['order_id'] as String?;
        final tableId = payload['table_id'] as String?;
        if (orderId != null && orderId.isNotEmpty) {
          try {
            await client.from('orders').update({
              'status': 'CANCELLED',
              'updated_at': DateTime.now().toUtc().toIso8601String(),
            }).eq('id', orderId);
          } catch (_) {}
        }
        if (tableId != null && tableId.isNotEmpty) {
          try {
            await client.from('dining_tables').update({
              'status': 'AVAILABLE',
            }).eq('id', tableId);
          } catch (_) {}
        }
        if (payload['bill'] != null) {
          final billMap = Map<String, dynamic>.from(payload['bill'] as Map);
          final billItems = (billMap['bill_items'] as List?)?.cast<Map<String, dynamic>>() ?? [];
          await _executeAction(client, 'SAVE_BILL', {
            'bill': billMap,
            'bill_items': billItems,
          });
        }
        break;

      case 'CLOSE_ORDER':
        final orderId = payload['order_id'] as String?;
        final billMap = payload['bill'] != null ? Map<String, dynamic>.from(payload['bill'] as Map) : null;
        if (orderId != null && orderId.isNotEmpty) {
          try {
            // Phase 6 Self-Contained Close: Ensure order exists in orders table so foreign key constraint is satisfied
            final rawOrdType = (billMap?['order_type'] as String?)?.toUpperCase();
            final hasDelivAddr = (billMap?['delivery_address'] as String?)?.trim().isNotEmpty ?? false;
            final isDeliv = rawOrdType == 'DELIVERY' || hasDelivAddr;
            final dbOrdType = isDeliv
                ? 'DELIVERY'
                : (rawOrdType == 'PARCEL'
                    ? 'PARCEL'
                    : (rawOrdType == 'WALKIN' || rawOrdType == 'TAKE_AWAY'
                        ? 'WALKIN'
                        : ((billMap?['table_display'] as String?)?.trim().isNotEmpty ?? false ? 'DINE_IN' : null)));

            final ordUpsert = <String, dynamic>{
              'id': orderId,
              'status': 'COMPLETED',
              'completed_at': DateTime.now().toUtc().toIso8601String(),
              'total_amount': billMap?['total_amount'] ?? 0.0,
              'subtotal': billMap?['subtotal'] ?? 0.0,
            };
            if (billMap?['order_number'] != null && billMap!['order_number'].toString().isNotEmpty) {
              ordUpsert['order_number'] = billMap['order_number'];
            }
            if (dbOrdType != null) {
              ordUpsert['order_type'] = dbOrdType;
            }
            if (billMap?['customer_name'] != null) {
              ordUpsert['customer_name'] = billMap!['customer_name'];
            }
            if (billMap?['customer_phone'] != null) {
              ordUpsert['customer_phone'] = billMap!['customer_phone'];
            }
            if (billMap?['table_display'] != null) {
              ordUpsert['table_display'] = billMap!['table_display'];
            }
            await client.from('orders').upsert(ordUpsert, onConflict: 'id');
          } catch (_) {
            try {
              await client.from('orders').update({
                'status': 'COMPLETED',
                'completed_at': DateTime.now().toUtc().toIso8601String(),
              }).eq('id', orderId);
            } catch (_) {}
          }
        }
        if (billMap != null) {
          final billItems = (billMap['bill_items'] as List?)?.cast<Map<String, dynamic>>() ?? [];
          await _executeAction(client, 'SAVE_BILL', {
            'bill': billMap,
            'bill_items': billItems,
          });
        }
        break;

      default:
        break;
    }
  }
}
