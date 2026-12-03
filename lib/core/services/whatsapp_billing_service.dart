import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../data/models/bill.dart';
import '../../data/models/bill_item.dart';
import '../utils/formatters.dart';
import '../utils/shop_registry.dart';
import 'local_storage_service.dart';
import 'restaurant_settings_service.dart';
import 'whatsapp_settings_service.dart';

class WhatsAppBillingService {
  static final WhatsAppBillingService _instance = WhatsAppBillingService._internal();
  factory WhatsAppBillingService() => _instance;
  WhatsAppBillingService._internal();

  final WhatsAppSettingsService _settingsService = WhatsAppSettingsService();

  /// Format an itemized e-bill for WhatsApp with Date on top, Order Type, Billed By, and Shop Grouping
  String formatBillForWhatsApp(Bill bill, {String? billedBy}) {
    final rSettings = RestaurantSettingsService().settings;
    final rName = rSettings.restaurantName.isNotEmpty ? rSettings.restaurantName : 'CFC FOOD COURT';
    final rTagline = rSettings.tagline;
    final rPhone = rSettings.phone;
    final rFooter = rSettings.footerMessage.isNotEmpty ? rSettings.footerMessage : '*** THANK YOU! VISIT AGAIN ***';

    final buffer = StringBuffer();

    // 1. Restaurant Header
    buffer.writeln('🧾 *$rName*');
    if (rTagline.isNotEmpty) buffer.writeln('_$rTagline' '_');
    if (rPhone.isNotEmpty) buffer.writeln('Ph: $rPhone');
    buffer.writeln('────────────────────────');

    // 2. Bill Meta (Date on top, Order Type, Table, Customer, Billed By)
    buffer.writeln('*Date:* ${Formatters.formatDateTime(bill.printedAt ?? bill.createdAt)}');
    buffer.writeln('*Bill No:* ${bill.displayBillNumber}');
    buffer.writeln('*Order Type:* ${bill.orderType ?? "Walk-in"}');

    if (bill.orderType?.toLowerCase() == 'dine in' &&
        bill.tableDisplay != null &&
        bill.tableDisplay!.isNotEmpty &&
        bill.tableDisplay != 'N/A') {
      buffer.writeln('*Table:* ${bill.tableDisplay}');
    }

    if (bill.customerName != null && bill.customerName!.trim().isNotEmpty) {
      buffer.writeln('*Customer:* ${bill.customerName!.trim()}');
    }

    final staffName = billedBy?.trim() ?? '';
    if (staffName.isNotEmpty) {
      buffer.writeln('*Billed By:* $staffName');
    }

    buffer.writeln('────────────────────────');

    // 3. Itemized List Grouped by Shop / Counter
    final cachedProducts = LocalStorageService().getProducts();
    final Map<String, List<BillItem>> shopGroups = {};
    for (final item in bill.items) {
      String sName = ShopRegistry.resolve(item.shopId, item.shopName);
      if (sName == 'Food Court') {
        // Fallback: look up in local product catalogue by ID or Product Name
        final p = cachedProducts.where((cp) =>
            cp.id == item.productId ||
            cp.name.trim().toLowerCase() == item.productName.trim().toLowerCase()).firstOrNull;
        if (p != null) {
          sName = ShopRegistry.resolve(p.shopId, null);
        }
      }
      shopGroups.putIfAbsent(sName, () => []).add(item);
    }

    if (shopGroups.isEmpty) {
      for (final item in bill.items) {
        final qty = item.quantity;
        final name = item.productName;
        final price = Formatters.printCurrency(item.subtotal);
        buffer.writeln('$qty x $name  -  $price');
      }
    } else {
      final entries = shopGroups.entries.toList();
      for (int i = 0; i < entries.length; i++) {
        final entry = entries[i];
        final shopName = entry.key;
        final shopItems = entry.value;

        buffer.writeln('📍 *${shopName.toUpperCase()}*');
        for (final item in shopItems) {
          final qty = item.quantity;
          final name = item.productName;
          final price = Formatters.printCurrency(item.subtotal);
          buffer.writeln('$qty x $name  -  $price');
        }
        if (i < entries.length - 1) {
          buffer.writeln(''); // Spacing between shops
        }
      }
    }

    buffer.writeln('────────────────────────');

    // 4. Financials
    buffer.writeln('*Subtotal:* ${Formatters.printCurrency(bill.subtotal)}');
    if (bill.discount > 0) {
      buffer.writeln('*Discount:* -${Formatters.printCurrency(bill.discount)}');
    }
    if (bill.tax > 0) {
      buffer.writeln('*Tax:* +${Formatters.printCurrency(bill.tax)}');
    }
    if (bill.parcelCharge > 0) {
      buffer.writeln('*Parcel Charge:* +${Formatters.printCurrency(bill.parcelCharge)}');
    }
    buffer.writeln('*Grand Total:* *${Formatters.printCurrency(bill.totalAmount)}*');

    // 5. Payment details
    if (bill.isPaid) {
      buffer.writeln('*Payment Status:* ✅ *PAID* (${bill.paymentMethod})');
      if (bill.paymentMethod.toUpperCase() == 'SPLIT' && bill.hasSplitDetails) {
        buffer.writeln('  > Cash: ${Formatters.printCurrency(bill.splitCashAmount)}');
        buffer.writeln('  > GPay/UPI: ${Formatters.printCurrency(bill.splitGPayAmount)}');
      }
    } else {
      buffer.writeln('*Payment Status:* ⚠️ *PENDING*');
      if (bill.paidAmount > 0) {
        buffer.writeln('*Paid Amount:* ${Formatters.printCurrency(bill.paidAmount)}');
      }
      buffer.writeln('*Amount Due:* *${Formatters.printCurrency(bill.remainingAmount)}*');
    }

    buffer.writeln('────────────────────────');
    buffer.writeln(rFooter);

    return buffer.toString();
  }

  /// Send WhatsApp e-bill to a customer number
  Future<({bool success, String message})> sendBill({
    required Bill bill,
    required String phone,
    String? billedBy,
  }) async {
    // 1. Admin Master Switch Guard: Must be enabled across terminals
    if (!_settingsService.isBillingEnabled) {
      return (
        success: false,
        message: 'WhatsApp billing has been disabled by the Administrator.',
      );
    }

    // 2. Validate & normalize recipient phone
    final rawPhone = phone.replaceAll(RegExp(r'\D'), '');
    if (rawPhone.isEmpty || rawPhone.length < 10) {
      return (
        success: false,
        message: 'Invalid phone number. Please enter a valid 10-digit mobile number.',
      );
    }
    final cleanPhone = rawPhone.length == 10 ? '91$rawPhone' : rawPhone;

    // 3. Dispatch based on configured Gateway
    final settings = _settingsService.settings;

    if (settings.isEvolution) {
      if (!settings.isEvolutionConfigured) {
        return (
          success: false,
          message: 'Evolution API server is not configured. Please open WhatsApp Settings as Admin.',
        );
      }

      final text = formatBillForWhatsApp(bill, billedBy: billedBy);
      final serverUrl = settings.evolutionApiUrl.trim().replaceAll(RegExp(r'/+$'), '');
      final apiKey = settings.evolutionApiKey.trim();
      final instance = settings.evolutionInstanceName.trim();

      try {
        final uri = Uri.parse('$serverUrl/message/sendText/$instance');
        final res = await http.post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'apikey': apiKey,
          },
          body: jsonEncode({
            'number': cleanPhone,
            'text': text,
          }),
        ).timeout(const Duration(seconds: 15));

        if (res.statusCode == 200 || res.statusCode == 201) {
          return (
            success: true,
            message: '✓ WhatsApp bill sent to $cleanPhone!',
          );
        } else {
          return (
            success: false,
            message: 'Evolution error (HTTP ${res.statusCode}): ${res.body}',
          );
        }
      } catch (e) {
        return (
          success: false,
          message: 'Failed to connect to Evolution server: $e',
        );
      }
    } else {
      // Meta Cloud API or other
      return (
        success: false,
        message: 'Meta Cloud API billing templates not configured.',
      );
    }
  }
}
