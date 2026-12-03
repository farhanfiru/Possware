part of 'pos_provider.dart';

extension PosProviderBilling on PosProvider {
  // --------------------------------------------------------------------------
  // Recent Bills & Approvals Loaders
  // --------------------------------------------------------------------------
  Future<void> loadRecentBills() async {
    if (!hasSupabaseClient) {
      return;
    }

    // Instant offline display: if offline, immediately load from local disk with 0ms latency
    if (!OfflineSyncService().isOnline) {
      final localBills = LocalStorageService().getBills();
      final filteredLocal = localBills.where((b) => isBillForUser(b)).toList();
      if (filteredLocal.isNotEmpty || _recentBills.isEmpty) {
        _recentBills = filteredLocal;
        notify();
      }
      return;
    }

    try {
      final cutoff = PosProvider.computeBusinessDayCutoff();
      final bizDateStr =
          '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

      final currentUid = _authUserId ?? _supabase.auth.currentUser?.id;
      final currentTerm = _authTerminalPrefix;

      // Always load bills for today's business date (admins and staff with Payments access load all bills; waitstaff restricted to their terminal/bills)
      final canSeeAllBills = _authIsAdmin || _authCanSettleBills;
      dynamic response;
      try {
        var query = _supabase
            .from('bills')
            .select('*, bill_items(*), orders(*, order_items(*))')
            .or('business_date.eq.$bizDateStr,created_at.gte.${cutoff.toUtc().toIso8601String()}');

        if (!canSeeAllBills && currentUid != null && currentUid.isNotEmpty) {
          if (currentTerm != null && currentTerm.isNotEmpty) {
            query = query.or('created_by.eq.$currentUid,bill_number.ilike.%-$currentTerm%');
          } else {
            query = query.eq('created_by', currentUid);
          }
        }

        response = await query
            .order('created_at', ascending: false)
            .limit(200)
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        var fallbackQuery = _supabase
            .from('bills')
            .select('*, bill_items(*), orders(*, order_items(*))')
            .gte('created_at', cutoff.toUtc().toIso8601String());

        if (!canSeeAllBills && currentUid != null && currentUid.isNotEmpty) {
          if (currentTerm != null && currentTerm.isNotEmpty) {
            fallbackQuery = fallbackQuery.or('created_by.eq.$currentUid,bill_number.ilike.%-$currentTerm%');
          } else {
            fallbackQuery = fallbackQuery.eq('created_by', currentUid);
          }
        }

        response = await fallbackQuery
            .order('created_at', ascending: false)
            .limit(200)
            .timeout(const Duration(seconds: 8));
      }

      OfflineSyncService().markOnline();

      // Retain active pending offline bills and local unpaid bills awaiting settlement
      final pendingOfflineBillIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'SAVE_BILL')
          .map((q) {
            final p = q['payload'] as Map<String, dynamic>?;
            return (p?['bill_id'] ?? (p?['bill'] as Map?)?['id'] ?? (p?['full_bill'] as Map?)?['id']) as String?;
          })
          .whereType<String>()
          .toSet();

      final pendingOfflineOrderIds = OfflineSyncService().queue
          .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'SAVE_ORDER')
          .map((q) {
            final p = q['payload'] as Map<String, dynamic>?;
            return (p?['order_id'] ?? (p?['bill'] as Map?)?['order_id'] ?? (p?['order'] as Map?)?['id']) as String?;
          })
          .whereType<String>()
          .toSet();

      final localDiskBills = LocalStorageService().getBills();
      final localPaidMap = <String, Bill>{};
      for (final lb in localDiskBills) {
        if (lb.isPaid && lb.remainingAmount <= 0) {
          localPaidMap[lb.id] = lb;
          if (lb.orderId.isNotEmpty) localPaidMap[lb.orderId] = lb;
        }
      }

      final remoteBills = (response as List).map((json) {
        final order = json['orders'] as Map<String, dynamic>?;
        final billMap = Map<String, dynamic>.from(json);
        if (order != null) {
          billMap['order_number'] = order['order_number'];
          billMap['order_type'] = order['order_type'];
          billMap['customer_name'] = order['customer_name'];
          billMap['customer_phone'] = order['customer_phone'];
          billMap['delivery_address'] = order['delivery_address'];
          billMap['delivery_notes'] = order['delivery_notes'];
        }
        var b = Bill.fromJson(billMap);

        // Phase 6 Queue-Aware Local-First Guard: If server returns UNPAID but this device has a pending
        // offline payment/close waiting in the queue, preserve the local paid state until sync finishes!
        final isPendingInQueue = pendingOfflineBillIds.contains(b.id) ||
            (b.orderId.isNotEmpty && pendingOfflineBillIds.contains(b.orderId));
        final localPaid = localPaidMap[b.id] ?? (b.orderId.isNotEmpty ? localPaidMap[b.orderId] : null);
        if (isPendingInQueue && localPaid != null && !b.isPaid) {
          b = b.copyWith(
            status: 'PAID',
            paymentStatus: 'PAID',
            paidAmount: localPaid.paidAmount,
            cashAmount: localPaid.cashAmount,
            upiAmount: localPaid.upiAmount,
            paymentMethod: localPaid.paymentMethod,
          );
        }
        return b;
      }).toList();

      // Cloud bills for Daily Sales strictly from Supabase
      _cloudBills = remoteBills.where((b) {
        if (b.businessDate != null && b.businessDate!.isNotEmpty) {
          return b.businessDate == bizDateStr;
        }
        final t = b.createdAt.toLocal();
        return !t.isBefore(cutoff);
      }).toList();

      // Preserve all of today's bills on local disk so the tablet always has full offline sequence memory!
      // Only prune older settled bills from past business days.
      for (final rb in remoteBills) {
        final isToday = (rb.businessDate != null && rb.businessDate == bizDateStr) ||
            !rb.createdAt.toLocal().isBefore(cutoff);
        if (isToday) {
          final isPendingInQueue = pendingOfflineBillIds.contains(rb.id) ||
              (rb.orderId.isNotEmpty && pendingOfflineBillIds.contains(rb.orderId));
          final localPaid = localPaidMap[rb.id] ?? (rb.orderId.isNotEmpty ? localPaidMap[rb.orderId] : null);
          if (!isPendingInQueue || localPaid == null) {
            LocalStorageService().upsertBill(rb);
          }
        } else if (rb.isPaid && rb.remainingAmount <= 0) {
          LocalStorageService().deleteBill(rb.id);
          if (rb.orderId.isNotEmpty) {
            LocalStorageService().deleteBill(rb.orderId);
          }
        }
      }

      // Authoritative Supabase Reconciliation:
      // When online and no pending offline mutations exist in the queue, Supabase is the single source of truth.
      // Any paid bills on local disk that no longer exist in Supabase were deleted on the server — purge them!
      // NEVER purge an unpaid/unsettled bill — if it is not on remote, it still needs to be paid or synced!
      final localBills = LocalStorageService().getBills();
      if (pendingOfflineBillIds.isEmpty && pendingOfflineOrderIds.isEmpty) {
        final remoteIds = remoteBills.map((b) => b.id).toSet();
        final remoteOrderIds = remoteBills.map((b) => b.orderId).where((id) => id.isNotEmpty).toSet();
        for (final lb in localBills) {
          if (lb.isPaid && !remoteIds.contains(lb.id) && !remoteOrderIds.contains(lb.orderId)) {
            LocalStorageService().deleteBill(lb.id);
            if (lb.orderId.isNotEmpty) {
              LocalStorageService().deleteBill(lb.orderId);
            }
          }
        }
      }

      // Re-read local bills after purge and add ONLY genuine pending offline queue items or local unpaid bills
      final freshLocalBills = LocalStorageService().getBills();
      for (final lb in freshLocalBills) {
        final matchesRemote = remoteBills.any((r) => r.id == lb.id || (r.orderId.isNotEmpty && r.orderId == lb.orderId));
        if (!matchesRemote && !lb.isCancelled) {
          final isPending = pendingOfflineBillIds.contains(lb.id) ||
              (lb.orderId.isNotEmpty && pendingOfflineOrderIds.contains(lb.orderId));
          if (isPending || (!lb.isPaid && lb.remainingAmount > 0)) {
            remoteBills.add(lb);
          }
        }
      }

      remoteBills.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));

      _recentBills = remoteBills.where((b) => isBillForUser(b)).toList();
      notify();
    } catch (e) {
      debugPrint('[PosProvider] loadRecentBills offline/error: $e');
      OfflineSyncService().markOffline();
      final localBills = LocalStorageService().getBills();
      final filteredLocal = localBills.where((b) => isBillForUser(b)).toList();
      if (filteredLocal.isNotEmpty || _recentBills.isEmpty) {
        _recentBills = filteredLocal;
        notify();
      }
    }
  }

  /// Fetches bills registered on a specific business date (from 3:00 AM of that day to 3:00 AM the next day)
  Future<List<Bill>> fetchBillsForDate(DateTime date) async {
    if (!hasSupabaseClient) {
      return const [];
    }

    final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final cutoffStart = DateTime(date.year, date.month, date.day, 3, 0, 0);
    final cutoffEnd = cutoffStart.add(const Duration(days: 1));

    try {
      dynamic response;
      try {
        response = await _supabase
            .from('bills')
            .select('*, bill_items(*), orders(*, order_items(*))')
            .or('business_date.eq.$dateStr,and(created_at.gte.${cutoffStart.toUtc().toIso8601String()},created_at.lt.${cutoffEnd.toUtc().toIso8601String()})')
            .order('created_at', ascending: false)
            .limit(200)
            .timeout(const Duration(seconds: 8));
      } catch (_) {
        response = await _supabase
            .from('bills')
            .select('*, bill_items(*), orders(*, order_items(*))')
            .gte('created_at', cutoffStart.toUtc().toIso8601String())
            .lt('created_at', cutoffEnd.toUtc().toIso8601String())
            .order('created_at', ascending: false)
            .limit(200)
            .timeout(const Duration(seconds: 8));
      }

      OfflineSyncService().markOnline();

      final bills = (response as List).map((json) {
        final order = json['orders'] as Map<String, dynamic>?;
        final billMap = Map<String, dynamic>.from(json);
        if (order != null) {
          billMap['order_number'] = order['order_number'];
          billMap['order_type'] = order['order_type'];
          billMap['customer_name'] = order['customer_name'];
          billMap['customer_phone'] = order['customer_phone'];
          billMap['delivery_address'] = order['delivery_address'];
          billMap['delivery_notes'] = order['delivery_notes'];
        }
        return Bill.fromJson(billMap);
      }).toList();

      bills.sort((a, b) => (b.printedAt ?? b.createdAt).compareTo(a.printedAt ?? a.createdAt));
      return bills;
    } catch (e) {
      debugPrint('[PosProvider] fetchBillsForDate offline/error: $e');
      OfflineSyncService().markOffline();
      return const [];
    }
  }

  /// Fetches pre-aggregated daily sales & shop summaries for past dates (<1KB total payload)
  Future<Map<String, dynamic>?> fetchDailySummary(DateTime date) async {
    if (!OfflineSyncService().isOnline || !hasSupabaseClient) return null;
    try {
      final dateStr = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
      final dailyFuture = _supabase
          .from('daily_sales')
          .select('*')
          .eq('sale_date', dateStr)
          .maybeSingle()
          .timeout(const Duration(milliseconds: 2500));
      final shopFuture = _supabase
          .from('daily_shop_sales')
          .select('*')
          .eq('sale_date', dateStr)
          .order('display_order', ascending: true)
          .timeout(const Duration(milliseconds: 2500));

      final results = await Future.wait([dailyFuture, shopFuture]);
      final dailyData = results[0] as Map<String, dynamic>?;
      final shopData = results[1] as List<dynamic>?;

      if (dailyData == null && (shopData == null || shopData.isEmpty)) return null;

      return {
        'daily_sales': dailyData,
        'daily_shop_sales': shopData ?? [],
      };
    } catch (e) {
      debugPrint('[PosProvider] fetchDailySummary error: $e');
      return null;
    }
  }

  Future<void> loadPendingApprovals() async {
    try {
      List<dynamic> requests = [];
      try {
        final response = await _supabase
            .from('void_refund_requests')
            .select('*, bills(bill_number, total_amount)')
            .order('requested_at', ascending: false)
            .limit(50);
        requests = List<dynamic>.from(response);
      } catch (_) {}

      // Also include bills with VOID_PENDING / REFUND_PENDING status that
      // may not have a void_refund_requests row yet (fallback)
      try {
        final pendingBills = await _supabase
            .from('bills')
            .select('id, bill_number, total_amount, status, created_at, updated_at')
            .inFilter('status', ['VOID_PENDING', 'REFUND_PENDING'])
            .order('updated_at', ascending: false);

        final existingBillIds = requests.map((r) => r['bill_id']).toSet();
        for (final b in (pendingBills as List)) {
          if (!existingBillIds.contains(b['id'])) {
            existingBillIds.add(b['id']);
            requests.add({
              'id': b['id'],
              'bill_id': b['id'],
              'request_type': b['status'] == 'VOID_PENDING' ? 'VOID' : 'REFUND',
              'reason': b['status'] == 'VOID_PENDING' ? 'Void requested from counter' : 'Refund requested from counter',
              'status': 'PENDING',
              'requested_at': b['updated_at'] ?? b['created_at'],
              'bills': {
                'bill_number': b['bill_number'],
                'total_amount': b['total_amount'],
              }
            });
          }
        }
      } catch (_) {}

      _pendingApprovals = requests.map((json) {
        final bill = json['bills'] as Map<String, dynamic>?;
        final map = Map<String, dynamic>.from(json);
        if (bill != null) {
          map['bill_number'] = bill['bill_number'];
          map['total_amount'] = bill['total_amount'];
        }
        return VoidRefundRequest.fromJson(map);
      }).toList();
      notify();
    } catch (_) {
      _pendingApprovals = [];
    }
  }

  // --------------------------------------------------------------------------
  // Print Bill (First Print: Version 1 / Unpaid; Edit: Version 2, 3...)
  // --------------------------------------------------------------------------
  Future<Bill?> printBill() async {
    if (_isProcessingBilling) return null;
    if (_cart.isEmpty) {
      _errorMessage = 'Cannot print bill with empty cart.';
      notify();
      return null;
    }

    if (_orderType == OrderType.dineIn && _selectedTable == null) {
      _errorMessage = 'Please select a table for Dine-In order.';
      notify();
      return null;
    }

    final phone = customerPhoneController.text.trim();
    if (phone.isNotEmpty && !RegExp(r'^\d{10}$').hasMatch(phone)) {
      _errorMessage = 'Customer Phone must be exactly 10 digits.';
      notify();
      return null;
    }

    _isProcessingBilling = true;
    _errorMessage = null;
    notify();

    try {
      // Snapshot cart state before saving or billing
      final cartSnapshot = List<OrderItem>.from(_cart);
      final double snapshotSubtotal = subtotal;
      final double snapshotTotal = totalAmount;
      final double snapshotDiscount = _discount;
      final double snapshotTax = _tax;
      final double snapshotParcelCharge = _orderType == OrderType.parcel ? _parcelCharge : 0.0;
      final DiningTable? snapshotTable = _selectedTable;
      final OrderType snapshotOrderType = _orderType;
      final String? custName = customerNameController.text.trim().isNotEmpty
          ? customerNameController.text.trim().toLowerCase()
          : null;
      final String? custPhone = customerPhoneController.text.trim().isNotEmpty
          ? customerPhoneController.text.trim()
          : null;
      final String? delivAddress = deliveryAddressController.text.trim().isNotEmpty
          ? deliveryAddressController.text.trim()
          : null;

      // 1. Ensure order is saved in database first WITHOUT resetting cart
      if (_currentActiveOrderId == null) {
        final saved = await saveOrder(resetCart: false);
        if (!saved || _currentActiveOrderId == null) {
          throw Exception('Failed to initialize order before billing.');
        }
      } else {
        await saveOrder(resetCart: false);
      }

      String billId = '';
      String billNumber = '';
      int versionNumber = 1;
      double currentSubtotal = snapshotSubtotal;
      double currentTotal = snapshotTotal;
      String currentStatus = 'PRINTED';
      double paidAmt = 0.0;
      final effectiveNotes = snapshotOrderType == OrderType.parcel
          ? OrderModel.formatParcelNotes(snapshotParcelCharge, deliveryNotesController.text)
          : (deliveryNotesController.text.trim().isEmpty ? null : deliveryNotesController.text.trim());

      bool isOfflineBill = !OfflineSyncService().isOnline || _currentActiveOrderId!.startsWith('OFFLINE_');

      final cutoff = PosProvider.computeBusinessDayCutoff();
      final bizDateStr = '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';
      final nowTime = DateTime.now();

      // Check if we are updating an existing printed bill (Version 2+)
      if (_activeBillForEdit != null) {
        billId = _activeBillForEdit!.id;
        billNumber = _activeBillForEdit!.billNumber;
        versionNumber = _activeBillForEdit!.currentVersion + 1;
        paidAmt = _activeBillForEdit!.paidAmount;

        if (!isOfflineBill) {
          try {
            final resp = await _supabase.rpc('update_bill_version_transaction', params: {
              'p_bill_id': billId,
              'p_discount': snapshotDiscount,
              'p_tax': snapshotTax,
              'p_print_reason': 'Items updated',
            }).timeout(const Duration(seconds: 3));
            if (resp != null) {
              billId = resp['bill_id'] as String? ?? billId;
              billNumber = resp['bill_number'] as String? ?? billNumber;
              versionNumber = (resp['version_number'] as num?)?.toInt() ?? versionNumber;
              currentTotal = (resp['total_amount'] as num?)?.toDouble() ?? currentTotal;
              currentStatus = resp['status'] as String? ?? 'PRINTED';
              paidAmt = (resp['paid_amount'] as num?)?.toDouble() ?? paidAmt;
            }
          } catch (_) {
            isOfflineBill = true;
          }
        }
      } else {
        // Initial Print (Version 1) - Adopt the order's existing authoritative bill number!
        billId = UuidUtil.newUuid();
        String candidateNum = '';
        if (_currentActiveOrderNumber != null && _currentActiveOrderNumber!.trim().isNotEmpty) {
          final candidate = Bill.formatBillNumber(_currentActiveOrderNumber!, nowTime);
          final isTaken = _recentBills.any((b) => b.billNumber == candidate && b.orderId != _currentActiveOrderId) ||
              LocalStorageService().getBills().any((b) => b.billNumber == candidate && b.orderId != _currentActiveOrderId);
          if (!isTaken) {
            candidateNum = candidate;
          }
        }
        if (candidateNum.isNotEmpty) {
          billNumber = candidateNum;
        } else {
          billNumber = await OfflineSyncService().generateOfflineBillNumber(
            knownBills: _recentBills,
            knownOrders: _activeOrders,
          );
        }
        versionNumber = 1;
        currentTotal = snapshotTotal;
        currentStatus = 'PRINTED';
      }

      final billObj = Bill(
        id: billId,
        billNumber: billNumber,
        currentVersion: versionNumber,
        orderId: _currentActiveOrderId!,
        orderNumber: _currentActiveOrderNumber,
        orderType: snapshotOrderType.displayName,
        subtotal: currentSubtotal,
        discount: snapshotDiscount,
        tax: snapshotTax,
        parcelCharge: snapshotParcelCharge,
        totalAmount: currentTotal,
        paidAmount: paidAmt,
        status: currentStatus,
        paymentMethod: 'PENDING',
        paymentStatus: paidAmt >= currentTotal ? 'PAID' : 'UNPAID',
        tableDisplay: snapshotTable?.tableName,
        customerName: custName,
        customerPhone: custPhone,
        deliveryAddress: delivAddress,
        deliveryNotes: effectiveNotes,
        createdBy: _supabase.auth.currentUser?.id,
        createdAt: nowTime,
        printedAt: nowTime,
        items: cartSnapshot
            .map((i) => BillItem(
                  id: UuidUtil.newUuid(),
                  billId: billId,
                  shopId: i.shopId,
                  shopName: i.shopName,
                  productId: i.productId,
                  productName: i.productName,
                  quantity: i.quantity,
                  unitPrice: i.unitPrice,
                  subtotal: i.subtotal,
                ))
            .toList(),
      );

      final billPayload = <String, dynamic>{
        'id': billObj.id,
        'bill_number': billObj.billNumber,
        'business_date': bizDateStr,
        'order_id': billObj.orderId,
        'order_number': billObj.orderNumber,
        'order_type': billObj.orderType,
        'table_display': billObj.tableDisplay,
        'customer_name': billObj.customerName,
        'customer_phone': billObj.customerPhone,
        'delivery_address': billObj.deliveryAddress,
        'delivery_notes': billObj.deliveryNotes,
        'subtotal': billObj.subtotal,
        'discount': billObj.discount,
        'tax': billObj.tax,
        'total_amount': billObj.totalAmount,
        'paid_amount': billObj.paidAmount,
        'cash_amount': billObj.cashAmount,
        'upi_amount': billObj.upiAmount,
        'current_version': billObj.currentVersion,
        'status': billObj.status,
        'payment_status': billObj.paymentStatus,
        'payment_method': billObj.paymentMethod,
        'created_at': billObj.createdAt.toUtc().toIso8601String(),
        'printed_at': billObj.printedAt?.toUtc().toIso8601String(),
      };
      final billItemsPayload = billObj.items.map((i) => {
        'id': i.id,
        'bill_id': billObj.id,
        'shop_id': i.shopId,
        'product_id': i.productId,
        'product_name': i.productName,
        'quantity': i.quantity,
        'unit_price': i.unitPrice,
        'subtotal': i.subtotal,
      }).toList();

      // If offline, enqueue to sync service so it pushes seamlessly once reconnected
      if (isOfflineBill) {
        await OfflineSyncService().enqueue('SAVE_BILL', {
          'bill': billPayload,
          'bill_items': billItemsPayload,
        });
      }

      // Persist to local storage disk cache immediately
      LocalStorageService().upsertBill(billObj);

      // Print thermal bill immediately or save directly to PDF storage
      await printBillReceipt(billObj);

      // Background remote sync to Supabase (ensures bills table is updated immediately when online)
      scheduleMicrotask(() async {
        final synced = await _syncBillToRemote(billObj);
        if (!synced) {
          // If remote sync timed out or network blipped, guarantee delivery by enqueueing
          await OfflineSyncService().enqueue('SAVE_BILL', {
            'bill': billPayload,
            'bill_items': billItemsPayload,
          });
        }
      });

      // Update local in-memory collections so the bill shows immediately in Payments & Daily Sales
      _recentBills.removeWhere((b) => b.id == billObj.id);
      _recentBills.insert(0, billObj);
      _cloudBills.removeWhere((b) => b.id == billObj.id);
      _cloudBills.insert(0, billObj);
      if (_currentActiveOrderId != null) {
        _activeOrders.removeWhere((o) => o.id == _currentActiveOrderId);
        LocalStorageService().deleteOrder(_currentActiveOrderId!);
      }

      // Reset editing and active order states ONLY AFTER billing is completely done
      _activeBillForEdit = null;
      _clearCartInternal();
      _currentActiveOrderId = null;
      _currentActiveOrderNumber = null;
      _currentActiveSessionId = null;
      _selectedTable = null;

      // Refresh background data
      await Future.wait([
        loadTables(),
        loadActiveOrders(),
        loadRecentBills(),
      ]);

      return billObj;
    } catch (e) {
      _errorMessage = 'Print Bill failed: $e';
      return null;
    } finally {
      _isProcessingBilling = false;
      notify();
    }
  }

  /// Generates and prints/saves bill directly for an existing active order (from Active Orders screen)
  /// Moves the order to Payments and does not affect the active POS draft cart!
  Future<({Bill? bill, PrintResult result})> printBillForOrder(OrderModel order) async {
    try {
      _isLoading = true;
      notify();

      // If order passed has empty items, check local cache and database to guard items
      var effectiveOrder = order;
      if (effectiveOrder.items.isEmpty && effectiveOrder.totalAmount > 0) {
        final localMatch = _activeOrders.where((a) => a.id == order.id && a.items.isNotEmpty).firstOrNull ??
            LocalStorageService().getOrders().where((o) => o.id == order.id && o.items.isNotEmpty).firstOrNull;
        if (localMatch != null && localMatch.items.isNotEmpty) {
          effectiveOrder = localMatch;
        } else if (hasSupabaseClient && OfflineSyncService().isOnline) {
          try {
            final fresh = await _supabase
                .from('orders')
                .select('*, order_items(*)')
                .eq('id', order.id)
                .single();
            final freshOrder = OrderModel.fromJson(fresh);
            if (freshOrder.items.isNotEmpty) {
              effectiveOrder = freshOrder;
            }
          } catch (_) {}
        }
      }

      final double ordSubtotal = effectiveOrder.subtotal > 0
          ? effectiveOrder.subtotal
          : effectiveOrder.items.fold(0.0, (sum, i) => sum + i.subtotal);
      final double ordTotal = effectiveOrder.totalAmount > 0 ? effectiveOrder.totalAmount : ordSubtotal;

      String billId = '';
      String billNumber = '';
      int versionNumber = 1;
      double currentTotal = ordTotal;
      String currentStatus = 'PRINTED';
      double paidAmt = 0.0;

      bool isOfflineBill = !OfflineSyncService().isOnline || effectiveOrder.id.startsWith('OFFLINE_');

      // Check if bill already exists for this order
      Map<String, dynamic>? existingBill;
      if (!isOfflineBill) {
        try {
          existingBill = await _supabase.from('bills').select('*').eq('order_id', effectiveOrder.id).maybeSingle().timeout(const Duration(seconds: 2));
        } catch (_) {
          isOfflineBill = true;
        }
      }

      if (existingBill != null) {
        billId = existingBill['id'] as String;
        billNumber = existingBill['bill_number'] as String;
        versionNumber = (existingBill['current_version'] as num?)?.toInt() ?? 1;
        currentTotal = (existingBill['total_amount'] as num).toDouble();
        paidAmt = (existingBill['paid_amount'] as num?)?.toDouble() ?? 0.0;

        // Keep bill synchronized with latest order totals
        try {
          await _supabase.from('bills').update({
            'subtotal': ordSubtotal,
            'discount': effectiveOrder.discount,
            'tax': effectiveOrder.tax,
            'total_amount': ordTotal,
            'status': 'PRINTED',
            'payment_status': paidAmt >= ordTotal ? 'PAID' : 'UNPAID',
            'payment_method': paidAmt >= ordTotal ? (existingBill['payment_method'] ?? 'CASH') : null,
            'printed_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', billId).timeout(const Duration(seconds: 2));
        } catch (_) {}
      } else {
        // Initial Print (Version 1) - Adopt the order's existing authoritative bill number!
        billId = UuidUtil.newUuid();
        String candidateNum = '';
        if (effectiveOrder.orderNumber.trim().isNotEmpty) {
          final candidate = Bill.formatBillNumber(effectiveOrder.orderNumber, effectiveOrder.createdAt);
          final isTaken = _recentBills.any((b) => b.billNumber == candidate && b.orderId != effectiveOrder.id) ||
              LocalStorageService().getBills().any((b) => b.billNumber == candidate && b.orderId != effectiveOrder.id);
          if (!isTaken) {
            candidateNum = candidate;
          }
        }
        if (candidateNum.isNotEmpty) {
          billNumber = candidateNum;
        } else {
          billNumber = await OfflineSyncService().generateOfflineBillNumber(
            knownBills: _recentBills,
            knownOrders: _activeOrders,
          );
        }
        versionNumber = 1;
        currentTotal = ordTotal;
        currentStatus = 'PRINTED';
      }

      final cutoff = PosProvider.computeBusinessDayCutoff();
      final bizDateStr = '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';
      final nowTime = DateTime.now();

      double initCash = (existingBill?['cash_amount'] as num?)?.toDouble() ?? 0.0;
      double initUpi = (existingBill?['upi_amount'] as num?)?.toDouble() ?? 0.0;
      final existingPm = (existingBill?['payment_method'] as String? ?? 'PENDING').toUpperCase();
      if (initCash == 0.0 && initUpi == 0.0 && paidAmt > 0) {
        if (existingPm == 'SPLIT') {
          final notes = effectiveOrder.deliveryNotes ?? '';
          final cMatch = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false).firstMatch(notes);
          final gMatch = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false).firstMatch(notes);
          initCash = cMatch != null ? double.tryParse(cMatch.group(1)!) ?? 0.0 : 0.0;
          initUpi = gMatch != null ? double.tryParse(gMatch.group(1)!) ?? 0.0 : 0.0;
        } else if (existingPm == 'UPI' || existingPm == 'GPAY' || existingPm == 'CARD') {
          initUpi = paidAmt;
        } else {
          initCash = paidAmt;
        }
      }

      // Construct Bill object
      final billObj = Bill(
        id: billId,
        billNumber: billNumber,
        currentVersion: versionNumber,
        orderId: effectiveOrder.id,
        orderNumber: effectiveOrder.orderNumber,
        orderType: effectiveOrder.orderType.displayName,
        subtotal: ordSubtotal,
        discount: effectiveOrder.discount,
        tax: effectiveOrder.tax,
        parcelCharge: effectiveOrder.orderType == OrderType.parcel ? effectiveOrder.parcelCharge : 0.0,
        totalAmount: currentTotal,
        paidAmount: paidAmt,
        cashAmount: initCash,
        upiAmount: initUpi,
        status: currentStatus,
        paymentMethod: existingPm != 'PENDING' ? existingPm : 'PENDING',
        paymentStatus: paidAmt >= currentTotal ? 'PAID' : 'UNPAID',
        tableDisplay: effectiveOrder.tableDisplay ?? getTableForOrder(effectiveOrder),
        customerName: effectiveOrder.customerName,
        customerPhone: effectiveOrder.customerPhone,
        deliveryAddress: effectiveOrder.deliveryAddress,
        deliveryNotes: effectiveOrder.deliveryNotes,
        createdBy: effectiveOrder.createdBy ?? _supabase.auth.currentUser?.id,
        createdAt: nowTime,
        printedAt: nowTime,
        items: effectiveOrder.items.map((i) => BillItem(
          id: UuidUtil.newUuid(),
          billId: billId,
          shopId: i.shopId,
          shopName: i.shopName,
          productId: i.productId,
          productName: i.productName,
          quantity: i.quantity,
          unitPrice: i.unitPrice,
          subtotal: i.subtotal,
        )).toList(),
      );

      final billPayload = <String, dynamic>{
        'id': billObj.id,
        'bill_number': billObj.billNumber,
        'business_date': bizDateStr,
        'order_id': billObj.orderId,
        'order_number': billObj.orderNumber,
        'order_type': billObj.orderType,
        'table_display': billObj.tableDisplay,
        'customer_name': billObj.customerName,
        'customer_phone': billObj.customerPhone,
        'delivery_address': billObj.deliveryAddress,
        'delivery_notes': billObj.deliveryNotes,
        'subtotal': billObj.subtotal,
        'discount': billObj.discount,
        'tax': billObj.tax,
        'total_amount': billObj.totalAmount,
        'paid_amount': billObj.paidAmount,
        'cash_amount': billObj.cashAmount,
        'upi_amount': billObj.upiAmount,
        'current_version': billObj.currentVersion,
        'status': billObj.status,
        'payment_status': billObj.paymentStatus,
        'payment_method': billObj.paymentMethod,
        'created_at': billObj.createdAt.toUtc().toIso8601String(),
        'printed_at': billObj.printedAt?.toUtc().toIso8601String(),
      };
      final billItemsPayload = billObj.items.map((i) => {
        'id': i.id,
        'bill_id': billObj.id,
        'shop_id': i.shopId,
        'product_id': i.productId,
        'product_name': i.productName,
        'quantity': i.quantity,
        'unit_price': i.unitPrice,
        'subtotal': i.subtotal,
      }).toList();

      if (isOfflineBill) {
        await OfflineSyncService().enqueue('SAVE_BILL', {
          'bill': billPayload,
          'bill_items': billItemsPayload,
        });
      }

      // Persist to local disk cache immediately
      LocalStorageService().upsertBill(billObj);

      // Print to thermal printer if connected, or save PDF to local storage
      final printResult = await ReceiptPrinter.printBill(billObj);

      // Background remote sync to Supabase (ensures bills table is updated immediately when online)
      scheduleMicrotask(() async {
        final synced = await _syncBillToRemote(billObj);
        if (!synced) {
          // If remote sync timed out or network blipped, guarantee delivery by enqueueing
          await OfflineSyncService().enqueue('SAVE_BILL', {
            'bill': billPayload,
            'bill_items': billItemsPayload,
          });
        }
      });

      // Immediately move from active orders to payments in-memory and mark terminal
      _activeOrders.removeWhere((o) => o.id == effectiveOrder.id);
      LocalStorageService().markOrderTerminal(effectiveOrder.id);
      LocalStorageService().deleteOrder(effectiveOrder.id);
      _recentBills.removeWhere((b) => b.id == billId);
      _recentBills.insert(0, billObj);
      _cloudBills.removeWhere((b) => b.id == billId);
      _cloudBills.insert(0, billObj);
      notify();

      // Trigger background refreshes
      loadTables();
      loadActiveOrders();
      loadRecentBills();

      return (bill: billObj, result: printResult);
    } catch (e) {
      _errorMessage = 'Error printing bill: $e';
      return (
        bill: null,
        result: PrintResult(
          success: false,
          printedToThermal: false,
          message: 'Error printing bill: $e',
        ),
      );
    } finally {
      _isLoading = false;
      notify();
    }
  }

  // --------------------------------------------------------------------------
  // Bill Reopening for Edit (Customer adds item -> Version 2, same Bill #)
  // --------------------------------------------------------------------------
  void reopenBillForEdit(Bill bill) {
    _activeBillForEdit = bill;
    _currentActiveOrderId = bill.orderId;
    _currentActiveOrderNumber = bill.orderNumber;

    if (bill.orderType != null) {
      if (bill.orderType!.toUpperCase().contains('PARCEL')) {
        _orderType = OrderType.parcel;
        _parcelCharge = bill.parcelCharge;
      } else if (bill.orderType!.toUpperCase().contains('WALK') ||
          bill.orderType!.toUpperCase().contains('TAKE')) {
        _orderType = OrderType.walkIn;
      } else if (bill.orderType!.toUpperCase().contains('DELIV')) {
        _orderType = OrderType.delivery;
      } else {
        _orderType = OrderType.dineIn;
      }
    }

    customerNameController.text = bill.customerName ?? '';
    customerPhoneController.text = bill.customerPhone ?? '';
    deliveryAddressController.text = bill.deliveryAddress ?? '';
    _discount = bill.discount;
    _tax = bill.tax;

    if (bill.tableDisplay != null && _tables.isNotEmpty) {
      final cleanTable = bill.tableDisplay!.split('+').first.trim().toLowerCase();
      _selectedTable = _tables.firstWhere(
        (t) =>
            t.tableName.toLowerCase() == cleanTable ||
            t.tableNumber.toString() == cleanTable,
        orElse: () => _tables.first,
      );
    }

    _cart.clear();
    for (final item in bill.items) {
      final shop = _shops.firstWhere(
        (s) => s.id == item.shopId,
        orElse: () => Shop(
          id: item.shopId,
          name: item.shopName ?? 'Shop',
          code: 'SH',
          status: 'ACTIVE',
          displayOrder: 1,
          createdAt: DateTime.now(),
        ),
      );

      _cart.add(OrderItem(
        shopId: item.shopId,
        shopName: shop.name,
        productId: item.productId,
        productName: item.productName,
        quantity: item.quantity,
        unitPrice: item.unitPrice,
        subtotal: item.subtotal,
        minQuantity: item.quantity, // Locked: cannot be decreased or deleted
      ));
    }

    notify();
  }

  void cancelBillEdit() {
    _activeBillForEdit = null;
    _clearCartInternal();
    _currentActiveOrderId = null;
    _currentActiveOrderNumber = null;
    _selectedTable = null;
    notify();
  }

  // --------------------------------------------------------------------------
  // Update Bill Parcel Charge
  // --------------------------------------------------------------------------
  Future<bool> updateBillParcelCharge(String billId, double newParcelCharge) async {
    try {
      Bill? b;
      try {
        b = _recentBills.firstWhere((item) => item.id == billId);
      } catch (_) {}

      double sub = b?.subtotal ?? 0.0;
      double disc = b?.discount ?? 0.0;
      double tx = b?.tax ?? 0.0;
      String? existingNotes = b?.deliveryNotes;
      String orderId = b?.orderId ?? '';

      if (b == null) {
        final bResp = await _supabase.from('bills').select('subtotal, discount, tax, order_id').eq('id', billId).maybeSingle();
        if (bResp != null) {
          sub = (bResp['subtotal'] as num?)?.toDouble() ?? 0.0;
          disc = (bResp['discount'] as num?)?.toDouble() ?? 0.0;
          tx = (bResp['tax'] as num?)?.toDouble() ?? 0.0;
          orderId = bResp['order_id'] as String? ?? '';
        }
      }

      final newTotal = (sub - disc + tx + newParcelCharge).clamp(0.0, double.infinity);
      final newNotes = OrderModel.formatParcelNotes(newParcelCharge, existingNotes ?? '');
      await _supabase.from('bills').update({'total_amount': newTotal}).eq('id', billId);
      if (orderId.isNotEmpty) {
        await _supabase.from('orders').update({
          'total_amount': newTotal,
          'delivery_notes': newNotes,
        }).eq('id', orderId);
      }
      await loadRecentBills();
      return true;
    } catch (_) {
      return false;
    }
  }

  // --------------------------------------------------------------------------
  // Record Payment at Counter (Cash, GPay, Split)
  // --------------------------------------------------------------------------
  Future<bool> recordPayment({
    required String billId,
    required List<Map<String, dynamic>> payments,
  }) async {
    if (payments.isEmpty) return false;
    _isLoading = true;
    _errorMessage = null;
    notify();

    try {
      // Compute payment breakdown
      double splitCash = 0.0;
      double splitGPay = 0.0;
      for (final p in payments) {
        final m = (p['payment_method'] ?? p['method'] ?? 'CASH').toString().toUpperCase();
        final a = (p['amount'] as num?)?.toDouble() ?? 0.0;
        if (m == 'CASH') {
          splitCash += a;
        } else {
          splitGPay += a;
        }
      }

      final payMethod = (payments.length > 1 || (splitCash > 0 && splitGPay > 0))
          ? 'SPLIT'
          : (payments.first['method'] ?? payments.first['payment_method'] ?? 'CASH').toString().toUpperCase();

      // Cache exact payment breakdown locally so Reports screen and Receipt Dialog reflect it instantly
      PosProvider.localPaymentsCache[billId] = payments.map((p) => {
        'payment_method': (p['payment_method'] ?? p['method'] ?? 'CASH').toString().toUpperCase(),
        'amount': (p['amount'] as num?)?.toDouble() ?? 0.0,
        'status': 'COMPLETED',
      }).toList();

      double totalPaid = 0.0;
      for (final p in payments) {
        totalPaid += (p['amount'] as num?)?.toDouble() ?? 0.0;
      }

      // Immediately resolve local bill from in-memory or disk cache
      Bill? localBill;
      try {
        localBill = _recentBills.firstWhere((b) => b.id == billId);
      } catch (_) {
        try {
          localBill = _cloudBills.firstWhere((b) => b.id == billId);
        } catch (_) {
          try {
            localBill = LocalStorageService().getBills().firstWhere((b) => b.id == billId);
          } catch (_) {}
        }
      }
      String? orderId = localBill?.orderId;

      final newPaymentRecords = payments.map((p) => PaymentRecord(
        id: UuidUtil.newUuid(),
        billId: billId,
        paymentMethod: (p['payment_method'] ?? p['method'] ?? 'CASH').toString().toUpperCase(),
        amount: (p['amount'] as num?)?.toDouble() ?? 0.0,
        status: 'COMPLETED',
        createdAt: DateTime.now(),
      )).toList();

      Bill? updatedBill;

      if (localBill != null) {
        final nonNullLocalBill = localBill;
        // Keep deliveryNotes clean: NEVER contaminate with split payment tags!
        final rawNotes = nonNullLocalBill.deliveryNotes;
        final cleanNotes = rawNotes
            ?.replaceAll(RegExp(r'\[SPLIT:[^\]]+\]', caseSensitive: false), '')
            .replaceAll(RegExp(r'\[TABLE:[^\]]+\]', caseSensitive: false), '')
            .replaceAll(RegExp(r'\[PARCEL(?::[0-9.]*)?\]', caseSensitive: false), '')
            .trim();

        updatedBill = nonNullLocalBill.copyWith(
          paidAmount: totalPaid,
          cashAmount: splitCash,
          upiAmount: splitGPay,
          status: 'PAID',
          paymentStatus: 'PAID',
          paymentMethod: payMethod,
          deliveryNotes: (cleanNotes != null && cleanNotes.isNotEmpty) ? cleanNotes : null,
          payments: newPaymentRecords,
        );

        await LocalStorageService().upsertBill(updatedBill);
        _recentBills.removeWhere((b) => b.id == billId);
        _recentBills.insert(0, updatedBill);
        // Also update _cloudBills so Daily Sales screen reflects payment immediately
        _cloudBills.removeWhere((b) => b.id == billId);
        _cloudBills.insert(0, updatedBill);
      }

      bool isOffline = !OfflineSyncService().isOnline || billId.startsWith('OFFLINE_');

      if (!isOffline && hasSupabaseClient) {
        try {
          final nowUtcStr = DateTime.now().toUtc().toIso8601String();
          final targetBill = updatedBill ?? localBill;

          if (targetBill != null) {
            final cutoff = PosProvider.computeBusinessDayCutoff(targetBill.createdAt);
            final bizDateStr = '${cutoff.year}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

            // Ensure order exists in orders table so foreign key constraint is satisfied
            if (targetBill.orderId.isNotEmpty) {
              final rawOrdType = targetBill.orderType;
              final hasDelivAddr = targetBill.deliveryAddress != null && targetBill.deliveryAddress!.trim().isNotEmpty;
              final dbOrdType = OrderTypeExtension.resolveDbOrderType(rawOrdType, hasDelivAddr: hasDelivAddr);

              final ordData = <String, dynamic>{
                'id': targetBill.orderId,
                'status': 'COMPLETED',
                'order_type': dbOrdType,
                'total_amount': targetBill.totalAmount,
                'subtotal': targetBill.subtotal,
                'discount': targetBill.discount,
                'tax': targetBill.tax,
                'updated_at': nowUtcStr,
                'completed_at': nowUtcStr,
              };
              if (targetBill.orderNumber != null && targetBill.orderNumber!.isNotEmpty) {
                ordData['order_number'] = targetBill.orderNumber;
              }
              if (targetBill.customerName != null) ordData['customer_name'] = targetBill.customerName;
              if (targetBill.customerPhone != null) ordData['customer_phone'] = targetBill.customerPhone;
              if (targetBill.deliveryAddress != null) ordData['delivery_address'] = targetBill.deliveryAddress;
              if (targetBill.tableDisplay != null && targetBill.tableDisplay!.isNotEmpty) {
                ordData['table_display'] = targetBill.tableDisplay;
              }
              // Clean delivery_notes: ONLY real delivery notes, strictly strip [TABLE], [PARCEL], [SPLIT]
              String? cleanNotes = targetBill.deliveryNotes;
              if (cleanNotes != null && cleanNotes.isNotEmpty) {
                cleanNotes = cleanNotes
                    .replaceAll(RegExp(r'\[TABLE:[^\]]+\]', caseSensitive: false), '')
                    .replaceAll(RegExp(r'\[PARCEL(?::[0-9.]*)?\]', caseSensitive: false), '')
                    .replaceAll(RegExp(r'\[SPLIT:[^\]]+\]', caseSensitive: false), '')
                    .trim();
              }
              ordData['delivery_notes'] = (cleanNotes != null && cleanNotes.isNotEmpty) ? cleanNotes : null;

              await _supabase.from('orders').upsert(ordData, onConflict: 'id').catchError((_) {});
            }

            // A. Upsert Bill directly to Supabase with app-authoritative bill_number
            final billData = <String, dynamic>{
              'id': targetBill.id,
              'bill_number': targetBill.billNumber,
              'order_id': (targetBill.orderId.isNotEmpty) ? targetBill.orderId : null,
              'business_date': bizDateStr,
              'subtotal': targetBill.subtotal,
              'discount': targetBill.discount,
              'tax': targetBill.tax,
              'total_amount': targetBill.totalAmount,
              'paid_amount': totalPaid,
              'cash_amount': splitCash,
              'upi_amount': splitGPay,
              'status': 'PAID',
              'payment_status': 'PAID',
              'payment_method': payMethod == 'GPAY' ? 'UPI' : payMethod,
              'created_at': targetBill.createdAt.toUtc().toIso8601String(),
              'printed_at': (targetBill.printedAt ?? targetBill.createdAt).toUtc().toIso8601String(),
            };
            await _supabase.from('bills').upsert(billData, onConflict: 'id').timeout(const Duration(seconds: 4));

            // B. Upsert Bill Items
            if (targetBill.items.isNotEmpty) {
              final bItemsData = OfflineSyncService.sanitizeAndMergeBillItems(
                targetBill.items.map((i) => {
                  'id': i.id,
                  'shop_id': i.shopId,
                  'product_id': i.productId,
                  'product_name': i.productName,
                  'quantity': i.quantity,
                  'unit_price': i.unitPrice,
                  'subtotal': i.subtotal,
                }),
                targetBill.id,
              );
              try {
                await _supabase.from('bill_items').delete().eq('bill_id', targetBill.id).timeout(const Duration(seconds: 3));
              } catch (_) {}
              await _supabase.from('bill_items').upsert(bItemsData, onConflict: 'id').timeout(const Duration(seconds: 3));
            }

            // Complete order in Supabase
            if (orderId != null && orderId.isNotEmpty) {
              final ordUpdate = <String, dynamic>{
                'status': 'COMPLETED',
                'completed_at': nowUtcStr,
              };
              await _supabase.from('orders').update(ordUpdate).eq('id', orderId).catchError((_) {});
            }

            // E. Free dining table in Supabase
            if (targetBill.tableDisplay != null && targetBill.tableDisplay!.isNotEmpty) {
              await _supabase.from('dining_tables').update({'status': 'AVAILABLE'}).ilike('table_name', targetBill.tableDisplay!).catchError((_) {});
            }

            OfflineSyncService().markOnline();
          }

          // Preserve bill in local storage as PAID; it will be pruned safely once confirmed by Supabase in loadRecentBills
          final settledBill = updatedBill ?? targetBill;
          if (settledBill != null) {
            LocalStorageService().upsertBill(settledBill);
          }

          final isMatchingOrder = _currentActiveOrderId != null &&
              (_currentActiveOrderId == orderId || (targetBill != null && _currentActiveOrderId == targetBill.orderId));
          final isMatchingNum = _currentActiveOrderNumber != null && targetBill != null && (
              _currentActiveOrderNumber == targetBill.orderNumber ||
              _currentActiveOrderNumber == targetBill.billNumber ||
              _currentActiveOrderNumber!.endsWith(targetBill.orderNumber ?? '') ||
              (targetBill.orderNumber != null && targetBill.orderNumber!.endsWith(_currentActiveOrderNumber!)));

          if (isMatchingOrder || isMatchingNum) {
            _clearCartInternal();
            _currentActiveOrderId = null;
            _currentActiveOrderNumber = null;
            _currentActiveSessionId = null;
            _selectedTable = null;
          }
        } catch (netErr) {
          debugPrint('[PosProvider] Direct settlement push failed: $netErr, queueing RECORD_PAYMENT.');
          isOffline = true;
        }
      }

      if (isOffline) {
        final targetBill = updatedBill ?? localBill;
        final paymentRows = payments.map((p) => {
          'id': UuidUtil.newUuid(),
          'bill_id': billId,
          'payment_method': (p['payment_method'] ?? p['method'] ?? 'CASH').toString().toUpperCase(),
          'amount': (p['amount'] as num?)?.toDouble() ?? 0.0,
          'status': 'COMPLETED',
          'created_at': DateTime.now().toUtc().toIso8601String(),
        }).toList();

        final bizDateCutoff = targetBill != null ? PosProvider.computeBusinessDayCutoff(targetBill.createdAt) : PosProvider.computeBusinessDayCutoff();
        final bizDateString = '${bizDateCutoff.year}-${bizDateCutoff.month.toString().padLeft(2, '0')}-${bizDateCutoff.day.toString().padLeft(2, '0')}';

        await OfflineSyncService().enqueue('RECORD_PAYMENT', {
          'bill_id': billId,
          'full_bill': targetBill != null ? {
            'id': targetBill.id,
            'bill_number': targetBill.billNumber,
            'order_id': (targetBill.orderId.isNotEmpty) ? targetBill.orderId : null,
            'order_number': targetBill.orderNumber,
            'order_type': targetBill.orderType,
            'table_display': targetBill.tableDisplay,
            'customer_name': targetBill.customerName,
            'customer_phone': targetBill.customerPhone,
            'delivery_address': targetBill.deliveryAddress,
            'delivery_notes': targetBill.deliveryNotes,
            'business_date': bizDateString,
            'subtotal': targetBill.subtotal,
            'discount': targetBill.discount,
            'tax': targetBill.tax,
            'total_amount': targetBill.totalAmount,
            'paid_amount': totalPaid,
            'cash_amount': splitCash,
            'upi_amount': splitGPay,
            'status': 'PAID',
            'payment_status': 'PAID',
            'payment_method': payMethod == 'GPAY' ? 'UPI' : payMethod,
            'created_at': targetBill.createdAt.toUtc().toIso8601String(),
            'printed_at': (targetBill.printedAt ?? targetBill.createdAt).toUtc().toIso8601String(),
          } : null,
          'bill_items': targetBill != null
              ? OfflineSyncService.sanitizeAndMergeBillItems(
                  targetBill.items.map((i) => {
                    'id': i.id,
                    'shop_id': i.shopId,
                    'product_id': i.productId,
                    'product_name': i.productName,
                    'quantity': i.quantity,
                    'unit_price': i.unitPrice,
                    'subtotal': i.subtotal,
                  }),
                  targetBill.id,
                )
              : null,
          'payments': paymentRows,
          'bill_updates': {
            'paid_amount': totalPaid,
            'cash_amount': splitCash,
            'upi_amount': splitGPay,
            'status': 'PAID',
            'payment_status': 'PAID',
            'payment_method': payMethod,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          'order_id': orderId,
          'order_notes': null,
        });
      }

      if (orderId != null) {
        _activeOrders.removeWhere((o) => o.id == orderId);
        LocalStorageService().markOrderTerminal(orderId);
        LocalStorageService().deleteOrder(orderId);
        final isMatchingId = _currentActiveOrderId == orderId;
        final isMatchingNum = _currentActiveOrderNumber != null &&
            (localBill != null && (_currentActiveOrderNumber == localBill.orderNumber || _currentActiveOrderNumber == localBill.billNumber));
        if (isMatchingId || isMatchingNum) {
          _clearCartInternal();
          _currentActiveOrderId = null;
          _currentActiveOrderNumber = null;
          _currentActiveSessionId = null;
          _selectedTable = null;
        }
      }

      loadTables();
      loadActiveOrders();
      loadRecentBills();

      _paymentEventCount++;
      notify();

      return true;
    } catch (e) {
      _errorMessage = 'Payment recording failed: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }

  // --------------------------------------------------------------------------
  // Void & Refund Request / Approval Workflows
  // --------------------------------------------------------------------------
  Future<bool> requestVoidRefund({
    required String billId,
    required String requestType,
    required String reason,
  }) async {
    if (reason.trim().isEmpty) {
      _errorMessage = 'Please provide a reason for the request.';
      notify();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notify();

    try {
      try {
        await _supabase.rpc('request_void_or_refund', params: {
          'p_bill_id': billId,
          'p_request_type': requestType,
          'p_reason': reason.trim(),
        });
      } catch (_) {
        final newStatus = requestType == 'VOID' ? 'VOID_PENDING' : 'REFUND_PENDING';
        await _supabase.from('bills').update({
          'status': newStatus,
        }).eq('id', billId);

        await _supabase.from('void_refund_requests').insert({
          'bill_id': billId,
          'request_type': requestType,
          'reason': reason.trim(),
          'status': 'PENDING',
        });
      }

      await Future.wait([
        loadRecentBills(),
        loadPendingApprovals(),
      ]);

      return true;
    } catch (e) {
      _errorMessage = 'Request failed: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }

  Future<bool> approveVoidRefund({
    required String requestId,
    required bool approve,
    String? notes,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notify();

    try {
      try {
        await _supabase.rpc('approve_void_or_refund', params: {
          'p_request_id': requestId,
          'p_approve': approve,
          'p_notes': notes,
        });
      } catch (_) {
        final req = await _supabase
            .from('void_refund_requests')
            .select('*')
            .eq('id', requestId)
            .single();
        final billId = req['bill_id'] as String;
        final reqType = req['request_type'] as String;

        if (approve) {
          final newStatus = reqType == 'VOID' ? 'CANCELLED' : 'REFUNDED';
          await _supabase.from('bills').update({
            'status': newStatus,
            'payment_status': newStatus,
          }).eq('id', billId);

          await _supabase.from('void_refund_requests').update({
            'status': 'APPROVED',
            'approved_at': DateTime.now().toUtc().toIso8601String(),
            'notes': notes,
          }).eq('id', requestId);
        } else {
          final revertStatus = reqType == 'VOID' ? 'PRINTED' : 'PAID';
          await _supabase.from('bills').update({
            'status': revertStatus,
          }).eq('id', billId);

          await _supabase.from('void_refund_requests').update({
            'status': 'REJECTED',
            'approved_at': DateTime.now().toUtc().toIso8601String(),
            'notes': notes,
          }).eq('id', requestId);
        }
      }

      await Future.wait([
        loadTables(),
        loadActiveOrders(),
        loadRecentBills(),
        loadPendingApprovals(),
      ]);

      return true;
    } catch (e) {
      _errorMessage = 'Approval failed: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }

  // Legacy compatibility helper
  Future<Bill?> completeBill(String paymentMethod) async {
    final bill = await printBill();
    if (bill != null) {
      await recordPayment(
        billId: bill.id,
        payments: [
          {'method': paymentMethod, 'amount': bill.totalAmount},
        ],
      );
    }
    return bill;
  }

  // --------------------------------------------------------------------------
  // Admin Direct Cancellation (from Daily Sales)
  // --------------------------------------------------------------------------
  /// Exclusively for administrators: cancels an issued or settled bill from Daily Sales.
  Future<bool> adminCancelBill(Bill bill, {String? reason}) async {
    if (!_authIsAdmin) {
      _errorMessage = 'Access denied: Only administrators can cancel bills.';
      notify();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notify();

    try {
      final nowUtcStr = DateTime.now().toUtc().toIso8601String();
      final cancelledBill = bill.copyWith(
        status: 'CANCELLED',
        paymentStatus: 'CANCELLED',
        paymentMethod: 'CANCELLED',
      );

      // 1. Update local storage first
      await LocalStorageService().upsertBill(cancelledBill);

      // 2. Update in-memory lists
      final rIdx = _recentBills.indexWhere((b) => b.id == bill.id);
      if (rIdx != -1) {
        _recentBills[rIdx] = cancelledBill;
      } else {
        _recentBills.insert(0, cancelledBill);
      }

      final cIdx = _cloudBills.indexWhere((b) => b.id == bill.id);
      if (cIdx != -1) {
        _cloudBills[cIdx] = cancelledBill;
      } else {
        _cloudBills.insert(0, cancelledBill);
      }

      // 3. If there is a linked order, cancel it and release table
      if (bill.orderId.isNotEmpty) {
        _activeOrders.removeWhere((o) => o.id == bill.orderId);
        LocalStorageService().markOrderTerminal(bill.orderId);
        LocalStorageService().deleteOrder(bill.orderId);
        syncTableOccupancyFromActiveOrders();
        LocalStorageService().saveTables(_tables);
      }

      // 4. Update Supabase if online
      if (OfflineSyncService().isOnline && hasSupabaseClient) {
        try {
          await _supabase.from('bills').update({
            'status': 'CANCELLED',
            'payment_status': 'CANCELLED',
            'payment_method': 'CANCELLED',
            'updated_at': nowUtcStr,
          }).eq('id', bill.id);

          if (bill.orderId.isNotEmpty) {
            await _supabase.from('orders').update({
              'status': 'CANCELLED',
              'updated_at': nowUtcStr,
            }).eq('id', bill.orderId);
          }
        } catch (supaErr) {
          debugPrint('[PosProvider] adminCancelBill remote update error: $supaErr');
        }
      }

      await Future.wait([
        loadTables(),
        loadActiveOrders(),
        loadRecentBills(),
      ]);

      return true;
    } catch (e) {
      _errorMessage = 'Failed to cancel bill: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }

  // --------------------------------------------------------------------------
  // KOT & Receipt Printing
  // --------------------------------------------------------------------------
  Future<void> printKot() async {
    if (_cart.isEmpty) return;
    await ReceiptPrinter.printKot(
      orderNumber: _currentActiveOrderNumber ?? 'NEW',
      orderType: _orderType.displayName,
      tableDisplay: _selectedTable?.tableName,
      customerName: customerNameController.text.trim().isNotEmpty
          ? customerNameController.text.trim().toLowerCase()
          : null,
      items: _cart,
    );
  }

  Future<void> printBillReceipt(Bill bill) async {
    await ReceiptPrinter.printBill(bill);
  }
}
