part of 'pos_provider.dart';

extension PosProviderDelivery on PosProvider {
  // --------------------------------------------------------------------------
  // Delivery Orders Management
  // --------------------------------------------------------------------------
  Future<void> loadDeliveryOrders() async {
    if (!OfflineSyncService().isOnline || !hasSupabaseClient) {
      _loadDeliveryOrdersFallback();
      return;
    }

    try {
      // 1. Fetch delivery orders from database
      final ordersResp = await _supabase
          .from('orders')
          .select('*, order_items(*)')
          .eq('order_type', 'DELIVERY')
          .order('created_at', ascending: false)
          .limit(60)
          .timeout(const Duration(milliseconds: 2000));

      final allOrdersList = (ordersResp as List).map((json) => OrderModel.fromJson(json)).toList();
      final orderIds = allOrdersList.map((o) => o.id).toList();

      Map<String, Bill> billsMap = {};
      if (orderIds.isNotEmpty) {
        try {
          final billsResp = await _supabase
              .from('bills')
              .select('*, bill_items(*)')
              .inFilter('order_id', orderIds);
          for (final b in (billsResp as List)) {
            final bill = Bill.fromJson(b);
            billsMap[bill.orderId] = bill;
          }
        } catch (_) {}
      }

      // Merge with _recentBills in memory
      for (final b in _recentBills) {
        if (b.orderId.isNotEmpty && !billsMap.containsKey(b.orderId)) {
          billsMap[b.orderId] = b;
        }
      }

      final Map<String, DeliveryOrder> activeMap = {};
      final Map<String, DeliveryOrder> completedMap = {};

      for (final order in allOrdersList) {
        if (order.status == 'CANCELLED') continue;
        final bill = billsMap[order.id];
        final deliveryOrder = DeliveryOrder.fromOrder(order, bill: bill);
        if (deliveryOrder.isDelivered) {
          completedMap[order.id] = deliveryOrder;
        } else {
          activeMap[order.id] = deliveryOrder;
        }
      }

      // Also merge any delivery bills from _recentBills
      for (final bill in _recentBills) {
        final isDelivery = (bill.orderType?.toLowerCase() == 'delivery') ||
            (bill.deliveryAddress != null && bill.deliveryAddress!.trim().isNotEmpty);
        if (isDelivery && !bill.isCancelled) {
          final key = bill.orderId.isNotEmpty ? bill.orderId : bill.id;
          if (!activeMap.containsKey(key) && !completedMap.containsKey(key)) {
            final deliveryOrder = DeliveryOrder.fromBill(bill);
            if (deliveryOrder.isDelivered) {
              completedMap[key] = deliveryOrder;
            } else {
              activeMap[key] = deliveryOrder;
            }
          }
        }
      }

      _activeDeliveryOrders = activeMap.values.toList();
      _activeDeliveryOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));

      _completedDeliveryOrders = completedMap.values.toList();
      _completedDeliveryOrders.sort((a, b) => (b.completedAt ?? b.createdAt).compareTo(a.completedAt ?? a.createdAt));

      notify();
    } catch (e) {
      OfflineSyncService().markOffline();
      _loadDeliveryOrdersFallback();
    }
  }

  void _loadDeliveryOrdersFallback() {
    // Fallback: build from _activeOrders and _recentBills
    final Map<String, DeliveryOrder> activeMap = {};
    final Map<String, DeliveryOrder> completedMap = {};

    for (final o in _activeOrders) {
      if (o.orderType == OrderType.delivery && o.status != 'CANCELLED') {
        final bill = _recentBills.cast<Bill?>().firstWhere(
          (b) => b?.orderId == o.id,
          orElse: () => null,
        );
        final deliveryOrder = DeliveryOrder.fromOrder(o, bill: bill);
        if (deliveryOrder.isDelivered) {
          completedMap[o.id] = deliveryOrder;
        } else {
          activeMap[o.id] = deliveryOrder;
        }
      }
    }

    for (final bill in _recentBills) {
      final isDelivery = (bill.orderType?.toLowerCase() == 'delivery') ||
          (bill.deliveryAddress != null && bill.deliveryAddress!.trim().isNotEmpty);
      if (isDelivery && !bill.isCancelled) {
        final key = bill.orderId.isNotEmpty ? bill.orderId : bill.id;
        if (!activeMap.containsKey(key) && !completedMap.containsKey(key)) {
          final deliveryOrder = DeliveryOrder.fromBill(bill);
          if (deliveryOrder.isDelivered) {
            completedMap[key] = deliveryOrder;
          } else {
            activeMap[key] = deliveryOrder;
          }
        }
      }
    }

    _activeDeliveryOrders = activeMap.values.toList();
    _activeDeliveryOrders.sort((a, b) => b.createdAt.compareTo(a.createdAt));

    _completedDeliveryOrders = completedMap.values.toList();
    _completedDeliveryOrders.sort((a, b) => (b.completedAt ?? b.createdAt).compareTo(a.completedAt ?? a.createdAt));

    notify();
  }

  Future<bool> completeDelivery({
    required DeliveryOrder delivery,
    required String paymentMethod,
    double? cashAmount,
    double? gpayAmount,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notify();

    try {
      final orderId = delivery.orderId;
      var bill = delivery.bill;

      // 1. If not yet paid, ensure bill exists and record payment
      if (!delivery.isPaid && delivery.amountToCollect > 0) {
        if (bill == null && delivery.billId != null) {
          final bResp = await _supabase
              .from('bills')
              .select('id, total_amount, paid_amount, status, payment_status')
              .eq('id', delivery.billId!)
              .maybeSingle();
          if (bResp != null) {
            bill = Bill.fromJson(bResp);
          }
        }

        if (bill == null && orderId.isNotEmpty) {
          final bResp = await _supabase
              .from('bills')
              .select('id, total_amount, paid_amount, status, payment_status')
              .eq('order_id', orderId)
              .maybeSingle();

          if (bResp != null) {
            bill = Bill.fromJson(bResp);
          } else {
            String bNum;
            if (delivery.billNumber != null && delivery.billNumber!.trim().isNotEmpty) {
              bNum = Bill.formatBillNumber(delivery.billNumber!, DateTime.now());
            } else if (delivery.orderNumber.trim().isNotEmpty) {
              bNum = Bill.formatBillNumber(delivery.orderNumber, DateTime.now());
            } else {
              bNum = await OfflineSyncService().generateOfflineBillNumber();
            }
            final newBillResp = await _supabase.from('bills').insert({
              'bill_number': bNum,
              'order_id': orderId,
              'subtotal': delivery.totalAmount,
              'discount': 0.0,
              'tax': 0.0,
              'total_amount': delivery.totalAmount,
              'paid_amount': 0.0,
              'current_version': 1,
              'status': 'PRINTED',
              'payment_method': 'CASH',
              'payment_status': 'UNPAID',
            }).select().single();
            bill = Bill.fromJson(newBillResp);
          }
        }

        List<Map<String, dynamic>> payments = [];
        if (paymentMethod == 'CASH') {
          payments = [{'method': 'CASH', 'amount': delivery.amountToCollect}];
        } else if (paymentMethod == 'GPAY') {
          payments = [{'method': 'GPAY', 'amount': delivery.amountToCollect}];
        } else if (paymentMethod == 'SPLIT') {
          if ((cashAmount ?? 0) > 0) payments.add({'method': 'CASH', 'amount': cashAmount});
          if ((gpayAmount ?? 0) > 0) payments.add({'method': 'GPAY', 'amount': gpayAmount});
        }

        if (bill != null) {
          await recordPayment(billId: bill.id, payments: payments);
        }
      }

      // 2. Mark order completed & append [DELIVERED] to notes
      final currentNotes = delivery.deliveryNotes ?? '';
      final updatedNotes = currentNotes.contains('[DELIVERED]')
          ? currentNotes
          : (currentNotes.isEmpty ? '[DELIVERED]' : '$currentNotes [DELIVERED]');

      if (orderId.isNotEmpty) {
        try {
          await _supabase.from('orders').update({
            'status': 'COMPLETED',
            'delivery_notes': updatedNotes,
            'completed_at': DateTime.now().toUtc().toIso8601String(),
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', orderId);
        } catch (_) {}
      }

      // Also ensure bill payment status is marked PAID
      final effectiveBillId = bill?.id ?? delivery.billId;
      if (effectiveBillId != null) {
        double dCash = 0.0;
        double dUpi = 0.0;
        if (paymentMethod == 'CASH') {
          dCash = delivery.totalAmount;
        } else if (paymentMethod == 'GPAY') {
          dUpi = delivery.totalAmount;
        } else if (paymentMethod == 'SPLIT') {
          dCash = cashAmount ?? 0.0;
          dUpi = gpayAmount ?? 0.0;
        }
        try {
          await _supabase.from('bills').update({
            'status': 'PAID',
            'payment_status': 'PAID',
            'payment_method': paymentMethod == 'GPAY' ? 'UPI' : paymentMethod,
            'paid_amount': delivery.totalAmount,
            'cash_amount': dCash,
            'upi_amount': dUpi,
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          }).eq('id', effectiveBillId);
        } catch (_) {}
      }

      // 3. Refresh state across all screens
      await Future.wait([
        loadDeliveryOrders(),
        loadRecentBills(),
        loadActiveOrders(),
      ]);

      return true;
    } catch (e) {
      _errorMessage = 'Failed to complete delivery: $e';
      return false;
    } finally {
      _isLoading = false;
      notify();
    }
  }
}
