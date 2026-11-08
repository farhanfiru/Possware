import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:cfc_pos/core/services/offline_sync_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('Phase 5: generateOfflineBillNumber with commitSequence=false does not advance prefs', () async {
    final service = OfflineSyncService();

    final bNum = await service.generateOfflineBillNumber(commitSequence: false);
    expect(bNum, matches(r'^\d{4}-\d{3}$'));

    final prefs = await SharedPreferences.getInstance();
    final prefSeq = prefs.getInt('cfc_offline_bill_seq');
    // Because commitSequence was false, prefs should not have recorded this sequence yet
    expect(prefSeq, isNull);

    // Now commit explicitly after successful save
    final parts = bNum.split('-');
    final seq = int.parse(parts[1]);
    await service.commitBillSequence(seq);

    expect(prefs.getInt('cfc_offline_bill_seq'), equals(seq));

    // Next generated number should strictly be seq + 1
    final nextNum = await service.generateOfflineBillNumber(commitSequence: true);
    final nextSeq = int.parse(nextNum.split('-')[1]);
    expect(nextSeq, equals(seq + 1));
  });

  test('Phase 5: Monotonic sequence floor is strictly respected', () async {
    final service = OfflineSyncService();

    // Set an established baseline floor of 15
    await service.commitBillSequence(15);

    // Next sequence must be 16, even if in-memory list is empty
    final nextNum = await service.generateOfflineBillNumber(commitSequence: true);
    final nextSeq = int.parse(nextNum.split('-')[1]);
    expect(nextSeq, equals(16));
  });

  test('Day rollover resets sequence counter to 1 and does not carry over yesterday sequence', () async {
    final service = OfflineSyncService();
    final prefs = await SharedPreferences.getInstance();

    // Yesterday ended at bill 113
    await prefs.setString('cfc_offline_bill_day_key', '2026-11-07');
    await prefs.setInt('cfc_offline_bill_seq', 113);

    // Today is 2026-11-08. Committing sequence 1 for today must reset prefs sequence to 1
    await service.commitBillSequence(1, '2026-11-08');

    expect(prefs.getString('cfc_offline_bill_day_key'), equals('2026-11-08'));
    expect(prefs.getInt('cfc_offline_bill_seq'), equals(1));
  });
}
