import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cfc_pos/core/services/offline_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    OfflineSyncService().clearQueueForTesting();
  });

  test('Phase 6: RECORD_PAYMENT drops prior CLOSE_ORDER and SAVE_BILL for the same bill', () async {
    final service = OfflineSyncService();
    // Simulate offline
    service.markOffline();

    const orderId = 'test-ord-001';
    const billId = 'test-bill-001';

    // 1. Order is closed in Active Orders -> CLOSE_ORDER enqueued
    await service.enqueue('CLOSE_ORDER', {
      'order_id': orderId,
      'status': 'COMPLETED',
      'bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'UNPAID',
        'paid_amount': 0.0,
      },
    });

    expect(service.queue.length, equals(1));
    expect(service.queue.first['action'], equals('CLOSE_ORDER'));

    // 2. Staff records Cash payment in Payments -> RECORD_PAYMENT enqueued
    await service.enqueue('RECORD_PAYMENT', {
      'bill_id': billId,
      'full_bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'PAID',
        'paid_amount': 150.0,
        'cash_amount': 150.0,
        'payment_method': 'CASH',
      },
    });

    // 3. Coalescing verification: CLOSE_ORDER must be purged, only RECORD_PAYMENT remains!
    expect(service.queue.length, equals(1));
    expect(service.queue.first['action'], equals('RECORD_PAYMENT'));
    expect((service.queue.first['payload']['full_bill'] as Map)['payment_status'], equals('PAID'));
  });

  test('Phase 6: Older CLOSE_ORDER cannot replay over an already queued RECORD_PAYMENT', () async {
    final service = OfflineSyncService();
    service.markOffline();

    const orderId = 'test-ord-002';
    const billId = 'test-bill-002';

    // 1. Payment is queued
    await service.enqueue('RECORD_PAYMENT', {
      'bill_id': billId,
      'full_bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'PAID',
        'paid_amount': 200.0,
      },
    });

    expect(service.queue.length, equals(1));

    // 2. An older/delayed CLOSE_ORDER arrives
    await service.enqueue('CLOSE_ORDER', {
      'order_id': orderId,
      'status': 'COMPLETED',
      'bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'UNPAID',
        'paid_amount': 0.0,
      },
    });

    // Queue must STILL only have the RECORD_PAYMENT item!
    expect(service.queue.length, equals(1));
    expect(service.queue.first['action'], equals('RECORD_PAYMENT'));
  });

  test('Phase 6: SAVE_ORDER items are preserved when order is closed or paid offline', () async {
    final service = OfflineSyncService();
    service.markOffline();

    const orderId = 'test-ord-003';
    const billId = 'test-bill-003';

    // 1. Table order created with 2 items -> SAVE_ORDER enqueued
    await service.enqueue('SAVE_ORDER', {
      'order': {
        'id': orderId,
        'order_number': '0511-099',
        'status': 'OPEN',
      },
      'items': [
        {'id': 'item-1', 'product_name': 'Shawarma', 'quantity': 1},
        {'id': 'item-2', 'product_name': 'Juice', 'quantity': 2},
      ],
    });

    expect(service.queue.length, equals(1));
    expect(service.queue.first['action'], equals('SAVE_ORDER'));

    // 2. Order is closed in Active Orders -> CLOSE_ORDER enqueued
    await service.enqueue('CLOSE_ORDER', {
      'order_id': orderId,
      'status': 'COMPLETED',
      'bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'UNPAID',
      },
    });

    // SAVE_ORDER must NOT be deleted! Its status must be updated to COMPLETED!
    expect(service.queue.length, equals(2));
    final saveOrderAction = service.queue.firstWhere((q) => q['action'] == 'SAVE_ORDER');
    expect((saveOrderAction['payload']['order'] as Map)['status'], equals('COMPLETED'));
    expect((saveOrderAction['payload']['items'] as List).length, equals(2));

    // 3. Staff pays in Cash -> RECORD_PAYMENT enqueued
    await service.enqueue('RECORD_PAYMENT', {
      'bill_id': billId,
      'full_bill': {
        'id': billId,
        'order_id': orderId,
        'payment_status': 'PAID',
      },
    });

    // CLOSE_ORDER is purged, SAVE_ORDER (with status COMPLETED & 2 items) and RECORD_PAYMENT remain!
    expect(service.queue.length, equals(2));
    expect(service.queue.any((q) => q['action'] == 'CLOSE_ORDER'), isFalse);
    expect(service.queue.any((q) => q['action'] == 'SAVE_ORDER'), isTrue);
    expect(service.queue.any((q) => q['action'] == 'RECORD_PAYMENT'), isTrue);

    // Items are 100% intact!
    final preservedSaveOrder = service.queue.firstWhere((q) => q['action'] == 'SAVE_ORDER');
    expect((preservedSaveOrder['payload']['items'] as List).length, equals(2));
  });

  test('Phase 6: Pending terminal order IDs accurately extract from CLOSE_ORDER and RECORD_PAYMENT', () async {
    final service = OfflineSyncService();
    service.markOffline();

    await service.enqueue('CLOSE_ORDER', {
      'order_id': 'ord-closed-01',
      'bill': {'id': 'bill-01', 'order_id': 'ord-closed-01'},
    });

    await service.enqueue('RECORD_PAYMENT', {
      'bill_id': 'bill-02',
      'full_bill': {'id': 'bill-02', 'order_id': 'ord-paid-02'},
    });

    final pendingTerminalOrderIds = service.queue
        .where((q) => q['action'] == 'CLOSE_ORDER' || q['action'] == 'RECORD_PAYMENT' || q['action'] == 'CANCEL_ORDER')
        .map((q) {
          final payload = q['payload'] as Map?;
          return (payload?['order_id'] ?? (payload?['bill'] as Map?)?['order_id'] ?? (payload?['full_bill'] as Map?)?['order_id'] ?? payload?['orderId']) as String?;
        })
        .whereType<String>()
        .toSet();

    expect(pendingTerminalOrderIds.contains('ord-closed-01'), isTrue);
    expect(pendingTerminalOrderIds.contains('ord-paid-02'), isTrue);
  });
}
