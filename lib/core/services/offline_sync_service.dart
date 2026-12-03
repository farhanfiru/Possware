import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:cfc_pos/core/services/local_storage_service.dart';
import 'package:cfc_pos/core/utils/app_logger.dart';
import 'package:cfc_pos/core/utils/uuid_util.dart';
import 'package:cfc_pos/data/models/bill.dart';
import 'package:cfc_pos/data/models/order.dart';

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
  String _terminalPrefix = 'A';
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

  /// Sanitizes UUIDs and merges duplicate non-null `product_id` rows so
  /// upserts into `bill_items` never violate `uq_bill_items_product (bill_id, product_id)`.
  static List<Map<String, dynamic>> sanitizeAndMergeBillItems(
    Iterable<Map<String, dynamic>> rawItems,
    String billId,
  ) {
    final uuidRegex = RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
    );
    final List<Map<String, dynamic>> merged = [];
    final Map<String, int> byProductId = {};

    for (final m in rawItems) {
      final pid = m['product_id']?.toString().trim();
      final validPid = (pid != null &&
              pid.isNotEmpty &&
              !pid.startsWith('CUSTOM') &&
              uuidRegex.hasMatch(pid))
          ? pid
          : null;
      final sid = m['shop_id']?.toString().trim();
      final validSid = (sid != null && sid.length >= 10)
          ? sid
          : '11111111-1111-1111-1111-111111111101';
      final qty = (m['quantity'] as num?)?.toInt() ?? 1;
      final unitPrice = (m['unit_price'] as num?)?.toDouble() ?? 0.0;
      final subtotal = (m['subtotal'] as num?)?.toDouble() ?? 0.0;

      if (validPid != null && byProductId.containsKey(validPid)) {
        final existing = merged[byProductId[validPid]!];
        existing['quantity'] = (existing['quantity'] as int) + qty;
        existing['subtotal'] = (existing['subtotal'] as double) + subtotal;
        continue;
      }

      if (validPid != null) {
        byProductId[validPid] = merged.length;
      }
      merged.add(<String, dynamic>{
        'id': m['id'] ?? UuidUtil.newUuid(),
        'bill_id': billId,
        'shop_id': validSid,
        'product_id': validPid,
        'product_name': m['product_name'] ?? 'Item',
        'quantity': qty,
        'unit_price': unitPrice,
        'subtotal': subtotal,
      });
    }
    return merged;
  }

  /// Dismiss the red sync-error banner without retrying, and drop permanently failing items.
  void clearSyncError() {
    _hasSyncErrors = false;
    _lastSyncErrorMessage = null;
    _queue.removeWhere((item) => ((item['retryCount'] as int?) ?? 0) >= 5);
    _saveQueue();
    notifyListeners();
  }
  String get terminalPrefix => _terminalPrefix;

  void setTerminalPrefix(String prefix) {
    final clean = prefix.trim().toUpperCase();
    if (clean.isNotEmpty) {
      _terminalPrefix = clean;
    }
  }

  @visibleForTesting
  void clearQueueForTesting() {
    _queue.clear();
    _hasSyncErrors = false;
    _lastSyncErrorMessage = null;
  }

  /// Loads disk directory, queue files, and SharedPreferences offline state.
  /// Always called at app startup regardless of network or Supabase status.
  Future<void> loadFromDisk() async {
    try {
      _docsDir = await getApplicationDocumentsDirectory();
    } catch (e) {
      AppLogger.error('[OfflineSyncService] getApplicationDocumentsDirectory error: $e');
    }

    await _loadQueue();

    try {
      final prefs = await SharedPreferences.getInstance();
      final savedTerm = prefs.getString('cfc_current_terminal_prefix');
      if (savedTerm != null && savedTerm.trim().isNotEmpty) {
        _terminalPrefix = savedTerm.trim().toUpperCase();
      }
    } catch (_) {}
  }

  /// Starts background sync and heartbeat timers once Supabase client is ready.
  void start(SupabaseClient client) {
    _supabaseClient = client;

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

  /// Convenience initialization for both disk load and timer start.
  Future<void> initialize(SupabaseClient client) async {
    await loadFromDisk();
    start(client);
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
      final Map<String, Map<String, dynamic>> mergedById = {};

      // 1. Preserve any items currently in memory
      for (final item in _queue) {
        final id = (item['id'] as String?) ?? 'SYNC_${DateTime.now().microsecondsSinceEpoch}';
        mergedById[id] = item;
      }

      // 2. Load from disk file (with .tmp recovery if prior atomic write was interrupted)
      final file = _getQueueFile();
      if (file != null) {
        final tmpFile = File('${file.path}.tmp');
        if (await tmpFile.exists()) {
          final tmpNewer = !(await file.exists()) ||
              (await tmpFile.lastModified()).isAfter(await file.lastModified());
          if (tmpNewer) {
            AppLogger.info('[OfflineSyncService] Recovering queue from interrupted write (.tmp is newer). Renaming .tmp → queue file.');
            try {
              if (Platform.isWindows && await file.exists()) {
                await file.delete();
              }
              await tmpFile.rename(file.path);
            } catch (renameErr) {
              AppLogger.error('[OfflineSyncService] Failed to recover .tmp queue file: $renameErr');
            }
          } else {
            try { await tmpFile.delete(); } catch (_) {}
          }
        }

        if (await file.exists()) {
          final content = await file.readAsString();
          if (content.trim().isNotEmpty) {
            final List<dynamic> list = jsonDecode(content);
            for (final dynamic item in list) {
              if (item is Map) {
                final map = Map<String, dynamic>.from(item);
                final id = (map['id'] as String?) ?? 'SYNC_${DateTime.now().microsecondsSinceEpoch}_${mergedById.length}';
                mergedById[id] = map;
              }
            }
          }
        }
      }

      // 3. Load from SharedPreferences and merge any items not present on disk
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(_prefQueueKey);
        if (raw != null && raw.isNotEmpty) {
          final List<dynamic> list = jsonDecode(raw);
          for (final dynamic item in list) {
            if (item is Map) {
              final map = Map<String, dynamic>.from(item);
              final id = (map['id'] as String?) ?? 'SYNC_${DateTime.now().microsecondsSinceEpoch}_${mergedById.length}';
              mergedById.putIfAbsent(id, () => map);
            }
          }
        }
      } catch (e) {
        AppLogger.error('[OfflineSyncService] Error loading queue from SharedPreferences: $e');
      }

      _queue = mergedById.values.toList();
      notifyListeners();
    } catch (e) {
      AppLogger.error('[OfflineSyncService] _loadQueue error: $e');
    }
  }

  static Future<void>? _queueWriteFuture;

  Future<void> _saveQueue() async {
    while (_queueWriteFuture != null) {
      try {
        await _queueWriteFuture;
      } catch (_) {}
    }

    final completer = Completer<void>();
    _queueWriteFuture = completer.future;

    try {
      final encoded = jsonEncode(_queue);
      final file = _getQueueFile();
      if (file != null) {
        // Atomic write: write to .tmp first, then rename so a power cut mid-write
        // never leaves a corrupt queue file. _loadQueue recovers from .tmp on next start.
        final tmpFile = File('${file.path}.tmp');
        try {
          await tmpFile.writeAsString(encoded, flush: true);
          if (Platform.isWindows && await file.exists()) {
            await file.delete();
          }
          await tmpFile.rename(file.path);
        } catch (_) {
          // Fallback: direct write if rename fails
          await file.writeAsString(encoded, flush: true);
        }
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefQueueKey, encoded);
      notifyListeners();
    } catch (e) {
      AppLogger.error('[OfflineSyncService] _saveQueue error: $e');
      rethrow;
    } finally {
      completer.complete();
      _queueWriteFuture = null;
    }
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
    String? terminalPrefix,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedTerm = prefs.getString('cfc_current_terminal_prefix');
      final cleanTerminal = (terminalPrefix ?? (cachedTerm != null && cachedTerm.isNotEmpty ? cachedTerm : _terminalPrefix)).trim().toUpperCase();
      final term = cleanTerminal.isEmpty ? 'A' : cleanTerminal;

      final bizDate = computeBusinessDate();
      final dd = bizDate.day.toString().padLeft(2, '0');
      final mm = bizDate.month.toString().padLeft(2, '0');
      final prefix = '$dd$mm'; // e.g. '1411'
      final bizDateKey = '${bizDate.year}-$mm-$dd';

      final Set<int> existingSequences = {};

      // 1. Authoritative generation directly in Supabase when online
      if (_isOnline && _supabaseClient != null) {
        try {
          final dynamic remoteBillNumber = await _supabaseClient!
              .rpc('generate_next_bill_number', params: {'p_terminal': term})
              .timeout(const Duration(milliseconds: 1500));
          if (remoteBillNumber != null && remoteBillNumber.toString().trim().isNotEmpty) {
            final billNumStr = remoteBillNumber.toString().trim();
            final isTaken = (knownBills?.any((b) => (b.billNumber as String?) == billNumStr) ?? false) ||
                (knownOrders?.any((o) => (o.orderNumber as String?) == billNumStr) ?? false) ||
                LocalStorageService().getBills().any((b) => b.billNumber == billNumStr) ||
                LocalStorageService().getOrders().any((o) => o.orderNumber == billNumStr);

            if (!isTaken) {
              final parts = billNumStr.split('-');
              if (parts.length >= 2) {
                final digits = parts[1].replaceAll(RegExp(r'[^0-9]'), '');
                final seq = int.tryParse(digits);
                if (seq != null) {
                  await prefs.setInt('last_seq_${bizDateKey}_$term', seq);
                  await commitBillSequence(seq, bizDateKey, term);
                }
              }
              return billNumStr;
            } else {
              debugPrint('[OfflineSyncService] Remote bill number $billNumStr was already used locally. Falling back to local high-water calculation.');
            }
          }
        } catch (e) {
          debugPrint('[OfflineSyncService] Remote bill number RPC fallback: $e');
        }
      }

      // Helper to extract sequence for this terminal
      void checkNum(String? numStr) {
        if (numStr == null) return;
        final trimmed = numStr.trim();
        if (trimmed.startsWith('$prefix-$term')) {
          final suffix = trimmed.substring('$prefix-$term'.length);
          final digits = suffix.replaceAll(RegExp(r'[^0-9]'), '');
          final n = int.tryParse(digits);
          if (n != null) existingSequences.add(n);
        } else if (term == 'A' && trimmed.startsWith('$prefix-')) {
          // If terminal is A and legacy bill format (e.g. 1411-001)
          final parts = trimmed.split('-');
          if (parts.length >= 2 && !RegExp(r'^[A-Z]').hasMatch(parts[1])) {
            final n = int.tryParse(parts[1]);
            if (n != null) existingSequences.add(n);
          }
        }
      }

      // 2. Check max bill sequence across known in-memory bills
      if (knownBills != null && knownBills.isNotEmpty) {
        for (final dynamic b in knownBills) {
          checkNum(b.billNumber as String?);
        }
      }

      // 3. Check max order sequence across known in-memory orders
      if (knownOrders != null && knownOrders.isNotEmpty) {
        for (final dynamic o in knownOrders) {
          checkNum(o.orderNumber as String?);
        }
      }

      // 4. Check max bill number in local disk storage for this business day prefix
      try {
        final localBills = LocalStorageService().getBills();
        for (final b in localBills) {
          checkNum(b.billNumber);
        }
      } catch (_) {}

      // 5. Check max order number in local disk storage for this business day prefix
      try {
        final localOrders = LocalStorageService().getOrders();
        for (final o in localOrders) {
          checkNum(o.orderNumber);
        }
      } catch (_) {}

      // 6. Check pending offline queue items
      for (final item in _queue) {
        try {
          final payload = item['payload'] as Map<String, dynamic>?;
          if (payload != null) {
            final billMap = payload['bill'] as Map<String, dynamic>?;
            final orderMap = payload['order'] as Map<String, dynamic>?;
            checkNum((billMap?['bill_number'] as String?)?.trim());
            checkNum((orderMap?['order_number'] as String?)?.trim());
          }
        } catch (_) {}
      }

      int assignedSeq;
      if (preferredSequence != null && preferredSequence > 0 && !existingSequences.contains(preferredSequence)) {
        assignedSeq = preferredSequence;
      } else {
        int maxSeq = 0;
        final seqPrefKey = '${_prefBillSeqKey}_$term';
        final dayPrefKey = 'cfc_offline_bill_day_key_$term';

        // Baseline floor: always respect the persisted sequence counter for today and this terminal
        final lastBizDate = prefs.getString(dayPrefKey);
        if (lastBizDate == bizDateKey) {
          final prefSeq = prefs.getInt(seqPrefKey) ?? 0;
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
        await commitBillSequence(assignedSeq, bizDateKey, term);
      }
      return '$prefix-$term${assignedSeq.toString().padLeft(3, '0')}';
    } catch (e) {
      AppLogger.error('[OfflineSyncService] generateOfflineBillNumber error: $e');
      final bizDate = computeBusinessDate();
      final dd = bizDate.day.toString().padLeft(2, '0');
      final mm = bizDate.month.toString().padLeft(2, '0');
      final term = (terminalPrefix ?? _terminalPrefix).trim().toUpperCase();
      final cleanTerm = term.isEmpty ? 'A' : term;
      final prefix = '$dd$mm';

      int fallbackSeq = 0;
      try {
        final prefs = await SharedPreferences.getInstance();
        final seqPrefKey = '${_prefBillSeqKey}_$cleanTerm';
        fallbackSeq = prefs.getInt(seqPrefKey) ?? 0;

        for (final b in LocalStorageService().getBills()) {
          final bNum = b.billNumber.trim();
          if (bNum.startsWith('$prefix-$cleanTerm')) {
            final suffix = bNum.substring('$prefix-$cleanTerm'.length);
            final n = int.tryParse(suffix.replaceAll(RegExp(r'[^0-9]'), ''));
            if (n != null && n > fallbackSeq) fallbackSeq = n;
          } else if (cleanTerm == 'A' && bNum.startsWith('$prefix-')) {
            final parts = bNum.split('-');
            if (parts.length >= 2 && !RegExp(r'^[A-Z]').hasMatch(parts[1])) {
              final n = int.tryParse(parts[1]);
              if (n != null && n > fallbackSeq) fallbackSeq = n;
            }
          }
        }
        for (final item in _queue) {
          final payload = item['payload'] as Map<String, dynamic>?;
          final bMap = payload?['bill'] as Map<String, dynamic>?;
          final bNum = (bMap?['bill_number'] as String?)?.trim() ?? '';
          if (bNum.startsWith('$prefix-$cleanTerm')) {
            final suffix = bNum.substring('$prefix-$cleanTerm'.length);
            final n = int.tryParse(suffix.replaceAll(RegExp(r'[^0-9]'), ''));
            if (n != null && n > fallbackSeq) fallbackSeq = n;
          }
        }
      } catch (_) {}

      final next = fallbackSeq > 0 ? (fallbackSeq + 1) : (preferredSequence ?? 1);
      final seqStr = next.toString().padLeft(3, '0');
      return '$prefix-$cleanTerm$seqStr';
    }
  }

  /// Strictly commits a bill/order sequence counter so it only advances monotonically per terminal
  Future<void> commitBillSequence(int sequence, [String? bizDateKey, String? terminalPrefix]) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final term = (terminalPrefix ?? _terminalPrefix).trim().toUpperCase();
      final cleanTerm = term.isEmpty ? 'A' : term;
      final seqPrefKey = '${_prefBillSeqKey}_$cleanTerm';
      final dayPrefKey = 'cfc_offline_bill_day_key_$cleanTerm';

      final dateKey = bizDateKey ?? () {
        final bizDate = computeBusinessDate();
        final mm = bizDate.month.toString().padLeft(2, '0');
        final dd = bizDate.day.toString().padLeft(2, '0');
        return '${bizDate.year}-$mm-$dd';
      }();

      final lastDate = prefs.getString(dayPrefKey);
      if (lastDate != dateKey) {
        // Date rollover: reset sequence floor to today's initial sequence
        await prefs.setString(dayPrefKey, dateKey);
        await prefs.setInt(seqPrefKey, sequence);
        return;
      }

      final current = prefs.getInt(seqPrefKey) ?? 0;
      if (sequence > current) {
        await prefs.setInt(seqPrefKey, sequence);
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
      // DO NOT drop pending CLOSE_ORDER or SAVE_BILL! Dropping them destroys the safety net if the bill
      // was not yet confirmed in Supabase. Instead, upgrade any queued CLOSE_ORDER or SAVE_BILL to PAID!
      for (final q in _queue) {
        final qAct = q['action'] as String;
        final qPayload = q['payload'] as Map<String, dynamic>?;
        if (qPayload == null) continue;

        final qBillId = qPayload['bill_id'] as String? ?? (qPayload['bill'] as Map?)?['id'] as String?;
        final qOrdId = qPayload['order_id'] as String? ??
            (qPayload['order'] as Map?)?['id'] as String? ??
            (qPayload['bill'] as Map?)?['order_id'] as String?;

        final matchesBill = targetBillId != null && targetBillId.isNotEmpty && qBillId == targetBillId;
        final matchesOrder = targetOrderId != null && targetOrderId.isNotEmpty && qOrdId == targetOrderId;

        if (matchesBill || matchesOrder) {
          if (qAct == 'CLOSE_ORDER' || qAct == 'SAVE_BILL') {
            final bMap = qPayload['bill'] as Map<String, dynamic>?;
            if (bMap != null) {
              bMap['payment_status'] = 'PAID';
              bMap['status'] = 'PAID';
              final fullB = payload['full_bill'] as Map<String, dynamic>?;
              if (fullB != null) {
                if (fullB['paid_amount'] != null) bMap['paid_amount'] = fullB['paid_amount'];
                if (fullB['cash_amount'] != null) bMap['cash_amount'] = fullB['cash_amount'];
                if (fullB['upi_amount'] != null) bMap['upi_amount'] = fullB['upi_amount'];
                if (fullB['payment_method'] != null) bMap['payment_method'] = fullB['payment_method'];
              }
            }
          }
        }
      }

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
    try {
      await _saveQueue();
    } catch (e) {
      _queue.removeLast();
      rethrow;
    }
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
    final Set<String> succeededItemIds = {};
    bool networkFailureOccurred = false;

    // Track whether the previous item was a bill-writing action so we can
    // insert a short pause between consecutive bill writes. This prevents
    // the MAX(bill_number) query in the collision-recovery path from reading
    // a stale value and assigning a duplicate/skipped sequence number when
    // two bills flush back-to-back in the same drain cycle.
    bool lastItemWasBillAction = false;

    final queueSnapshot = List<Map<String, dynamic>>.from(_queue);

    for (final item in queueSnapshot) {
      if (networkFailureOccurred) {
        remaining.add(item);
        continue;
      }

      final action = item['action'] as String;
      final isBillAction = action == 'CLOSE_ORDER' ||
          action == 'SAVE_BILL' ||
          action == 'RECORD_PAYMENT';

      // If both this item AND the previous item write a bill, wait 2 seconds
      // so that Supabase has committed the previous bill_number before the
      // next collision-recovery MAX query runs.
      if (isBillAction && lastItemWasBillAction) {
        await Future.delayed(const Duration(seconds: 2));
      }
      lastItemWasBillAction = isBillAction;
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
        final itemId = item['id'] as String?;
        if (itemId != null) succeededItemIds.add(itemId);
        if (action == 'CLOSE_ORDER' || action == 'SAVE_BILL' || action == 'RECORD_PAYMENT') {
          await Future.delayed(const Duration(seconds: 2));
        }
      } catch (e) {
        AppLogger.error('[OfflineSyncService] Sync action $action failed: $e');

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
            AppLogger.error('[OfflineSyncService] Action $action for entity $itemOrderId/$itemBillId reached $retries retries: $e');
          }
        }

        // Always keep in remaining queue (NEVER drop items)
        remaining.add(item);

        if (itemBillId != null && itemBillId.isNotEmpty) failedEntityIds.add(itemBillId);
        if (itemOrderId != null && itemOrderId.isNotEmpty) failedEntityIds.add(itemOrderId);
      }
    }

    _queue.removeWhere((item) => succeededItemIds.contains(item['id']));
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

        try {
          // Atomic RPC guarantees header & items commit together in one transaction.
          await client.rpc('save_order_transaction', params: {
            'p_order': orderData,
            'p_items': itemsData,
          }).timeout(const Duration(seconds: 15));
        } catch (e) {
          final errStr = e.toString().toLowerCase();
          if (errStr.contains('orders_order_number_key') ||
              errStr.contains('duplicate key value violates unique constraint') ||
              errStr.contains('23505')) {
            // First: check if this order already exists in Supabase by ID
            final oId = orderData['id'] as String?;
            if (oId != null && oId.isNotEmpty) {
              try {
                final existingOrder = await client
                    .from('orders')
                    .select('id, order_number')
                    .eq('id', oId)
                    .maybeSingle()
                    .timeout(const Duration(seconds: 4));
                if (existingOrder != null && existingOrder['id'] != null) {
                  // Order already exists in Supabase — update its status and succeed!
                  await client.from('orders').update({
                    'status': orderData['status'] ?? 'COMPLETED',
                    'updated_at': DateTime.now().toUtc().toIso8601String(),
                  }).eq('id', oId);
                  break;
                }
              } catch (_) {}
            }

            // Verify whether another order in Supabase actually owns this order_number.
            // Never burn/skip an order number if the 23505 was caused by something else
            // or if the order_number is not actually taken in Supabase.
            final currentOrdNum = (orderData['order_number'] as String? ?? '').trim();
            bool orderNumTakenByOther = false;
            if (currentOrdNum.isNotEmpty) {
              try {
                final ownerRow = await client
                    .from('orders')
                    .select('id')
                    .eq('order_number', currentOrdNum)
                    .maybeSingle()
                    .timeout(const Duration(seconds: 4));
                if (ownerRow != null && ownerRow['id'] != null && ownerRow['id'] != oId) {
                  orderNumTakenByOther = true;
                }
              } catch (_) {}
            }

            if (!orderNumTakenByOther) {
              // The 23505 was NOT caused by order_number collision with another order!
              // Do NOT bump the sequence — rethrow so the root error is preserved.
              rethrow;
            }

            // Real order_number collision: query Supabase directly for the true max sequence today
            final bizDate = computeBusinessDate();
            final dd = bizDate.day.toString().padLeft(2, '0');
            final mm = bizDate.month.toString().padLeft(2, '0');
            final prefix = '$dd$mm';
            final cutoff = DateTime(bizDate.year, bizDate.month, bizDate.day, 3);
            final cutoffIso = cutoff.toUtc().toIso8601String();

            int maxSeq = 0;
            try {
              final results = await Future.wait([
                client.from('orders').select('order_number').gte('created_at', cutoffIso).timeout(const Duration(seconds: 4)),
                client.from('bills').select('bill_number').gte('created_at', cutoffIso).timeout(const Duration(seconds: 4)),
              ]);
              for (final row in (results[0] as List)) {
                final oNum = (row['order_number'] as String? ?? '').trim();
                if (oNum.startsWith('$prefix-')) {
                  final parts = oNum.split('-');
                  if (parts.length >= 2) {
                    final n = int.tryParse(parts[1].replaceAll(RegExp(r'[^0-9]'), ''));
                    if (n != null && n > maxSeq) maxSeq = n;
                  }
                }
              }
              for (final row in (results[1] as List)) {
                final bNum = (row['bill_number'] as String? ?? '').trim();
                if (bNum.startsWith('$prefix-')) {
                  final parts = bNum.split('-');
                  if (parts.length >= 2) {
                    final n = int.tryParse(parts[1].replaceAll(RegExp(r'[^0-9]'), ''));
                    if (n != null && n > maxSeq) maxSeq = n;
                  }
                }
              }
            } catch (_) {}

            // Consult local bills and SharedPreferences floor
            for (final b in LocalStorageService().getBills()) {
              final bNum = b.billNumber.trim();
              if (bNum.startsWith('$prefix-')) {
                final parts = bNum.split('-');
                if (parts.length >= 2) {
                  final n = int.tryParse(parts[1].replaceAll(RegExp(r'[^0-9]'), ''));
                  if (n != null && n > maxSeq) maxSeq = n;
                }
              }
            }
            final term = (orderData['terminal_prefix'] as String? ?? _terminalPrefix).trim().toUpperCase();
            final cleanTerm = term.isEmpty ? 'A' : term;
            final prefs = await SharedPreferences.getInstance();
            final prefSeq = prefs.getInt('${_prefBillSeqKey}_$cleanTerm') ?? 0;
            if (prefSeq > maxSeq) maxSeq = prefSeq;

            final newSeq = maxSeq + 1;
            final newOrderNumber = '$prefix-$cleanTerm${newSeq.toString().padLeft(3, '0')}';
            await commitBillSequence(newSeq, null, cleanTerm);

            orderData['order_number'] = newOrderNumber;
            payload['order'] = orderData;

            // Propagate the unique number to any matching bill in the sync queue and local storage
            if (oId != null && oId.isNotEmpty) {
              for (final q in _queue) {
                final p = q['payload'] as Map<String, dynamic>?;
                if (p != null) {
                  final bMap = p['bill'] as Map<String, dynamic>?;
                  if (bMap != null && (bMap['order_id'] == oId || bMap['order_number'] == orderData['order_number'])) {
                    bMap['order_number'] = newOrderNumber;
                    bMap['bill_number'] = newOrderNumber;
                  }
                }
              }
            }

            // Retry saving order with newly assigned unique number
            await client.rpc('save_order_transaction', params: {
              'p_order': orderData,
              'p_items': itemsData,
            }).timeout(const Duration(seconds: 15));
            break;
          } else if (errStr.contains('table_already_occupied') ||
              errStr.contains('idx_unique_active_dine_in_table')) {
            debugPrint('[OfflineSync] Table occupied conflict on background replay: $e. Dropping stale offline save.');
            break;
          }
          rethrow;
        }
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
        if (rawBill['created_by'] != null) {
          billData['created_by'] = rawBill['created_by'];
        } else if (client.auth.currentUser?.id != null) {
          billData['created_by'] = client.auth.currentUser!.id;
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
              String existingTerm = _terminalPrefix;
              for (final row in (existingBills as List)) {
                final bStr = row['bill_number']?.toString() ?? '';
                final parts = bStr.split('-');
                final numPart = parts.length > 1 ? parts.last : parts.first;
                final digits = numPart.replaceAll(RegExp(r'[^0-9]'), '');
                final n = int.tryParse(digits);
                if (n != null && n > maxN) {
                  maxN = n;
                  final letters = numPart.replaceAll(RegExp(r'[^A-Z]'), '');
                  if (letters.isNotEmpty) existingTerm = letters;
                }
              }
              final now = DateTime.now();
              final dd = now.day.toString().padLeft(2, '0');
              final mm = now.month.toString().padLeft(2, '0');
              billData['bill_number'] = '$dd$mm-$existingTerm${(maxN + 1).toString().padLeft(3, '0')}';
              await client.from('bills').upsert(billData, onConflict: 'id');
            } catch (innerErr) {
              AppLogger.error('[OfflineSyncService] Failed to assign next sequential bill number: $innerErr');
              rethrow;
            }
          } else if (errStr.contains('23503') || errStr.contains('foreign key') || errStr.contains('bills_order_id_fkey')) {
            // Foreign key auto-recovery: If parent order was never created/synced, create it and retry bill upsert
            final ordId = billData['order_id']?.toString();
            bool recovered = false;
            if (ordId != null && ordId.isNotEmpty) {
              try {
                final ordType = OrderTypeExtension.resolveDbOrderType(rawBill['order_type']?.toString());
                await client.from('orders').upsert({
                  'id': ordId,
                  'order_number': rawBill['order_number'] ?? billData['bill_number'],
                  'order_type': ordType,
                  'status': 'COMPLETED',
                  'total_amount': billData['total_amount'] ?? 0.0,
                  'subtotal': billData['subtotal'] ?? 0.0,
                  'created_at': billData['created_at'],
                  'completed_at': billData['printed_at'] ?? billData['created_at'],
                }, onConflict: 'id');
                await client.from('bills').upsert(billData, onConflict: 'id');
                recovered = true;
              } catch (_) {}
            }
            if (!recovered) {
              try {
                final bNum = billData['bill_number']?.toString();
                if (bNum != null && bNum.isNotEmpty) {
                  final existingOrder = await client
                      .from('orders')
                      .select('id')
                      .eq('order_number', bNum)
                      .maybeSingle();
                  if (existingOrder != null && existingOrder['id'] != null) {
                    billData['order_id'] = existingOrder['id'];
                    await client.from('bills').upsert(billData, onConflict: 'id');
                    recovered = true;
                  }
                }
              } catch (_) {}
            }
            if (!recovered) {
              rethrow;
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

        if (billId != null) {
          final cleanedItems = sanitizeAndMergeBillItems(
            billItems.map((bi) => Map<String, dynamic>.from(bi)),
            billId,
          );
          for (final cleanItem in cleanedItems) {
            try {
              await client.from('bill_items').upsert(cleanItem, onConflict: 'id');
            } catch (_) {
              try {
                await client.from('bill_items').insert(cleanItem);
              } catch (_) {}
            }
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
            final rawOrdType = fullBill?['order_type']?.toString();
            final hasDelivAddr = (fullBill?['delivery_address'] as String?)?.trim().isNotEmpty ?? false;
            final dbOrdType = OrderTypeExtension.resolveDbOrderType(rawOrdType, hasDelivAddr: hasDelivAddr);

            final ordUpsert = <String, dynamic>{
              'id': orderId,
              'status': 'COMPLETED',
              'order_type': dbOrdType,
              'total_amount': fullBill?['total_amount'] ?? 0.0,
              'subtotal': fullBill?['subtotal'] ?? 0.0,
            };
            if (fullBill?['order_number'] != null) {
              ordUpsert['order_number'] = fullBill!['order_number'];
            }
            if (fullBill?['customer_name'] != null) {
              ordUpsert['customer_name'] = fullBill!['customer_name'];
            }
            if (fullBill?['customer_phone'] != null) {
              ordUpsert['customer_phone'] = fullBill!['customer_phone'];
            }
            if (fullBill?['table_display'] != null) {
              ordUpsert['table_display'] = fullBill!['table_display'];
            }
            await client.from('orders').upsert(ordUpsert, onConflict: 'id');
          } catch (e) {
            final err = e.toString().toLowerCase();
            if (err.contains('orders_order_number_key') || err.contains('unique constraint')) {
              try {
                final fullBill = (payload['full_bill'] as Map?);
                final oNum = fullBill?['order_number'];
                if (oNum != null) {
                  final existing = await client
                      .from('orders')
                      .select('id')
                      .eq('order_number', oNum)
                      .maybeSingle();
                  if (existing != null && existing['id'] != null) {
                    final existingId = existing['id'] as String;
                    if (payload['full_bill'] is Map) {
                      (payload['full_bill'] as Map)['order_id'] = existingId;
                    }
                    if (payload['bill_updates'] is Map) {
                      (payload['bill_updates'] as Map)['order_id'] = existingId;
                    }
                  }
                }
              } catch (_) {}
            }
          }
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
          try {
            await client.from('bills').upsert(billMap, onConflict: 'id');
          } catch (e) {
            final errStr = e.toString().toLowerCase();
            if (errStr.contains('bills_order_id_key')) {
              try {
                final existingBillByOrder = await client
                    .from('bills')
                    .select('id, bill_number')
                    .eq('order_id', billMap['order_id'])
                    .maybeSingle();
                if (existingBillByOrder != null) {
                  billMap['id'] = existingBillByOrder['id'];
                  billMap['bill_number'] = existingBillByOrder['bill_number'];
                  await client.from('bills').upsert(billMap, onConflict: 'id');
                }
              } catch (_) {}
            } else {
              rethrow;
            }
          }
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

          // Self-healing check: Verify whether the bill row exists in Supabase.
          // If the bill was never pushed, update() will silently affect 0 rows.
          // In that case, recover the full bill from LocalStorageService and upsert it!
          final billCheck = await client.from('bills').select('id').eq('id', billId).maybeSingle();
          if (billCheck == null) {
            final localBill = LocalStorageService().getBills().where((b) => b.id == billId || (orderId != null && b.orderId == orderId)).firstOrNull;
            if (localBill != null) {
              final fullMap = Map<String, dynamic>.from(localBill.toJson());
              fullMap.addAll(cleanUpdates);
              fullMap.remove('parcel_charge');
              fullMap.remove('bill_items');
              fullMap.remove('payments');
              fullMap.remove('order_number');
              fullMap.remove('order_type');
              fullMap.remove('customer_name');
              fullMap.remove('customer_phone');
              fullMap.remove('delivery_address');
              fullMap.remove('delivery_notes');
              fullMap.remove('table_display');
              await client.from('bills').upsert(fullMap, onConflict: 'id');

              if (localBill.items.isNotEmpty) {
                final itemsData = sanitizeAndMergeBillItems(
                  localBill.items.map((i) => {
                    'id': i.id,
                    'shop_id': i.shopId,
                    'product_id': i.productId,
                    'product_name': i.productName,
                    'quantity': i.quantity,
                    'unit_price': i.unitPrice,
                    'subtotal': i.subtotal,
                  }),
                  billId,
                );
                try {
                  await client.from('bill_items').delete().eq('bill_id', billId);
                  await client.from('bill_items').upsert(itemsData, onConflict: 'id');
                } catch (itemsErr) {
                  AppLogger.error('[OfflineSyncService] Self-healing bill_items sync warning for $billId: $itemsErr');
                }
              }
            } else {
              await client.from('bills').upsert(cleanUpdates, onConflict: 'id');
            }
          } else {
            await client.from('bills').update(cleanUpdates).eq('id', billId);
          }
        }

        // 2. Upsert bill items if provided
        if (payload['bill_items'] != null) {
          final itemsList = sanitizeAndMergeBillItems(
            (payload['bill_items'] as List).map((i) => Map<String, dynamic>.from(i as Map)),
            billId,
          );
          if (itemsList.isNotEmpty) {
            try {
              await client.from('bill_items').delete().eq('bill_id', billId);
              await client.from('bill_items').upsert(itemsList, onConflict: 'id');
            } catch (itemsErr) {
              AppLogger.error('[OfflineSyncService] RECORD_PAYMENT bill_items sync warning for $billId: $itemsErr');
            }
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
          Map<String, dynamic>? ordUpsert;
          try {
            // Phase 6 Self-Contained Close: Ensure order exists in orders table so foreign key constraint is satisfied
            final rawOrdType = billMap?['order_type']?.toString();
            final hasDelivAddr = (billMap?['delivery_address'] as String?)?.trim().isNotEmpty ?? false;
            final dbOrdType = OrderTypeExtension.resolveDbOrderType(rawOrdType, hasDelivAddr: hasDelivAddr);

            ordUpsert = <String, dynamic>{
              'id': orderId,
              'status': 'COMPLETED',
              'order_type': dbOrdType,
              'completed_at': DateTime.now().toUtc().toIso8601String(),
              'total_amount': billMap?['total_amount'] ?? 0.0,
              'subtotal': billMap?['subtotal'] ?? 0.0,
            };
            if (billMap?['order_number'] != null && billMap!['order_number'].toString().isNotEmpty) {
              ordUpsert['order_number'] = billMap['order_number'];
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
          } catch (e) {
            final err = e.toString().toLowerCase();
            if (err.contains('orders_order_number_key') || err.contains('unique constraint')) {
              try {
                final oNum = billMap?['order_number'];
                if (oNum != null && oNum.toString().isNotEmpty) {
                  final existing = await client
                      .from('orders')
                      .select('id')
                      .eq('order_number', oNum)
                      .maybeSingle();
                  if (existing != null && existing['id'] != null) {
                    final existingId = existing['id'] as String;
                    if (existingId == orderId) {
                      // It's this same order already saved
                    } else {
                      // Two different orders collided on the same number!
                      // Find next unique number instead of hijacking the wrong order ID!
                      final bizDate = computeBusinessDate();
                      final dd = bizDate.day.toString().padLeft(2, '0');
                      final mm = bizDate.month.toString().padLeft(2, '0');
                      final prefix = '$dd$mm';
                      final cutoff = DateTime(bizDate.year, bizDate.month, bizDate.day, 3);
                      final cutoffIso = cutoff.toUtc().toIso8601String();

                      int maxSeq = 0;
                      try {
                        final existingOrders = await client
                            .from('orders')
                            .select('order_number')
                            .gte('created_at', cutoffIso);
                        for (final row in (existingOrders as List)) {
                          final numStr = (row['order_number'] as String? ?? '').trim();
                          if (numStr.startsWith('$prefix-')) {
                            final parts = numStr.split('-');
                            if (parts.length >= 2) {
                              final n = int.tryParse(parts[1].replaceAll(RegExp(r'[^0-9]'), ''));
                              if (n != null && n > maxSeq) maxSeq = n;
                            }
                          }
                        }
                      } catch (_) {}

                      final newSeq = maxSeq + 1;
                      final term = (billMap?['terminal_prefix'] as String? ?? _terminalPrefix).trim().toUpperCase();
                      final cleanTerm = term.isEmpty ? 'A' : term;
                      final newNum = '$prefix-$cleanTerm${newSeq.toString().padLeft(3, '0')}';
                      await commitBillSequence(newSeq, null, cleanTerm);

                      if (billMap != null) {
                        billMap['order_number'] = newNum;
                        billMap['bill_number'] = newNum;
                      }
                      if (ordUpsert != null) {
                        ordUpsert['order_number'] = newNum;
                        await client.from('orders').upsert(ordUpsert, onConflict: 'id');
                      } else {
                        await client.from('orders').update({
                          'order_number': newNum,
                        }).eq('id', orderId);
                      }
                    }
                  }
                }
              } catch (_) {}
            }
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
