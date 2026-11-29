import 'dart:convert';
import '../../data/models/bill.dart';
import '../../data/models/bill_item.dart';
import '../services/restaurant_settings_service.dart';
import 'formatters.dart';
import 'shop_registry.dart';

enum EscPosAlign { left, center, right }
enum EscPosSize { normal, doubleHeight, doubleWidth, large }

class EscPosBuilder {
  final bool is58mm;
  final List<int> _bytes = [];

  EscPosBuilder({this.is58mm = false});

  int get maxChars => is58mm ? 32 : 48;

  List<int> get bytes => List.unmodifiable(_bytes);

  /// ESC @ - Initialize printer
  EscPosBuilder init() {
    _bytes.addAll([0x1B, 0x40]);
    return this;
  }

  /// Align text
  EscPosBuilder align(EscPosAlign alignment) {
    int val = 0;
    if (alignment == EscPosAlign.center) val = 1;
    if (alignment == EscPosAlign.right) val = 2;
    _bytes.addAll([0x1B, 0x61, val]);
    return this;
  }

  /// Set bold
  EscPosBuilder bold(bool enable) {
    _bytes.addAll([0x1B, 0x45, enable ? 1 : 0]);
    return this;
  }

  /// Set text size
  EscPosBuilder size(EscPosSize s) {
    int val = 0;
    switch (s) {
      case EscPosSize.doubleHeight:
        val = 0x01; // Height x2
        break;
      case EscPosSize.doubleWidth:
        val = 0x10; // Width x2
        break;
      case EscPosSize.large:
        val = 0x11; // Width x2 + Height x2
        break;
      case EscPosSize.normal:
        val = 0x00;
        break;
    }
    _bytes.addAll([0x1D, 0x21, val]);
    return this;
  }

  /// Print a line of text
  EscPosBuilder text(
    String content, {
    EscPosAlign alignment = EscPosAlign.left,
    bool isBold = false,
    EscPosSize textSize = EscPosSize.normal,
  }) {
    align(alignment);
    bold(isBold);
    size(textSize);
    _bytes.addAll(latin1.encode(content));
    _bytes.add(0x0A); // Line feed
    // Reset to defaults
    size(EscPosSize.normal);
    bold(false);
    align(EscPosAlign.left);
    return this;
  }

  /// Print a single horizontal divider
  EscPosBuilder hr({String ch = '-'}) {
    final line = ch * maxChars;
    text(line, alignment: EscPosAlign.center);
    return this;
  }

  /// Print double divider
  EscPosBuilder doubleHr() {
    return hr(ch: '=');
  }

  /// Print two columns (Left and Right aligned on the same line)
  EscPosBuilder row2(
    String left,
    String right, {
    bool isBold = false,
    EscPosSize textSize = EscPosSize.normal,
  }) {
    final effectiveWidth = (textSize == EscPosSize.doubleWidth || textSize == EscPosSize.large)
        ? (maxChars ~/ 2)
        : maxChars;

    final leftLen = left.length;
    final rightLen = right.length;

    String combined;
    if (leftLen + rightLen >= effectiveWidth) {
      final availableLeft = effectiveWidth - rightLen - 1;
      final truncatedLeft = availableLeft > 0 ? left.substring(0, availableLeft) : left;
      final spaces = effectiveWidth - (truncatedLeft.length + rightLen);
      combined = '$truncatedLeft${' ' * (spaces > 0 ? spaces : 1)}$right';
    } else {
      final spaces = effectiveWidth - (leftLen + rightLen);
      combined = '$left${' ' * spaces}$right';
    }

    text(combined, alignment: EscPosAlign.left, isBold: isBold, textSize: textSize);
    return this;
  }

  /// Print three columns (Item, Qty, Amount)
  EscPosBuilder row3(String col1, String col2, String col3, {bool isHeader = false}) {
    final qtyWidth = is58mm ? 4 : 6;
    final amtWidth = is58mm ? 9 : 12;
    final itemWidth = maxChars - qtyWidth - amtWidth;

    // Truncate or pad
    String itemStr = col1;
    if (itemStr.length > itemWidth) {
      itemStr = itemStr.substring(0, itemWidth);
    } else {
      itemStr = itemStr.padRight(itemWidth);
    }

    String qtyStr = col2.padLeft(qtyWidth);
    String amtStr = col3.padLeft(amtWidth);

    text('$itemStr$qtyStr$amtStr', alignment: EscPosAlign.left, isBold: isHeader);
    return this;
  }

  /// Print four columns (Item, Qty, Price, Total)
  EscPosBuilder row4(
    String col1,
    String col2,
    String col3,
    String col4, {
    bool isHeader = false,
  }) {
    // 80mm (48 chars): Item (23), Qty (4), Price (9), Total (12) -> 23 + 4 + 9 + 12 = 48
    // 58mm (32 chars): Item (14), Qty (3), Price (7), Total (8)  -> 14 + 3 + 7 + 8 = 32
    final qtyWidth = is58mm ? 3 : 4;
    final priceWidth = is58mm ? 7 : 9;
    final totalWidth = is58mm ? 8 : 12;
    final itemWidth = maxChars - qtyWidth - priceWidth - totalWidth;

    String itemStr = col1;
    if (itemStr.length > itemWidth) {
      itemStr = itemStr.substring(0, itemWidth);
    } else {
      itemStr = itemStr.padRight(itemWidth);
    }

    final qtyStr = col2.padLeft(qtyWidth);
    final priceStr = col3.padLeft(priceWidth);
    final totalStr = col4.padLeft(totalWidth);

    text('$itemStr$qtyStr$priceStr$totalStr', alignment: EscPosAlign.left, isBold: isHeader);
    return this;
  }

  /// Feed N lines
  EscPosBuilder feed(int n) {
    for (int i = 0; i < n; i++) {
      _bytes.add(0x0A);
    }
    return this;
  }

  /// Cut paper
  EscPosBuilder cut() {
    feed(3);
    // GS V 66 0 - Partial cut with feed
    _bytes.addAll([0x1D, 0x56, 0x42, 0x00]);
    return this;
  }

  /// Kick cash drawer (optional pin 2 / pin 5)
  EscPosBuilder openDrawer() {
    _bytes.addAll([0x1B, 0x70, 0x00, 0x32, 0xFA]);
    return this;
  }

  // --------------------------------------------------------------------------
  // High-Level Receipt Templates
  // --------------------------------------------------------------------------

  /// Build standard customer bill with configurable restaurant name, phone, address & footer
  static List<int> buildBillTicket(
    Bill bill, {
    required bool is58mm,
    String? restaurantName,
    String? phone,
    String? address,
    String? tagline,
    String? footerMessage,
  }) {
    final builder = EscPosBuilder(is58mm: is58mm);
    builder.init();

    final store = RestaurantSettingsService().settings;
    final effectiveName = (restaurantName != null && restaurantName.trim().isNotEmpty)
        ? restaurantName.trim()
        : store.restaurantName;
    final effectivePhone = (phone != null && phone.trim().isNotEmpty) ? phone.trim() : store.phone;
    final effectiveAddress = (address != null && address.trim().isNotEmpty) ? address.trim() : store.address;
    final effectiveTagline = (tagline != null && tagline.trim().isNotEmpty) ? tagline.trim() : store.tagline;
    final effectiveFooter = (footerMessage != null && footerMessage.trim().isNotEmpty)
        ? footerMessage.trim()
        : store.footerMessage;

    // 1. Restaurant Header
    builder.text(
      effectiveName,
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );
    if (effectiveTagline.isNotEmpty) {
      builder.text(effectiveTagline, alignment: EscPosAlign.center);
    }
    if (effectiveAddress.isNotEmpty) {
      builder.text(effectiveAddress, alignment: EscPosAlign.center);
    }
    if (effectivePhone.isNotEmpty) {
      builder.text('Ph: $effectivePhone', alignment: EscPosAlign.center, isBold: true);
    }
    builder.doubleHr();

    // 2. Bill Meta
    final dateStr = Formatters.formatDate(bill.printedAt ?? bill.createdAt);
    final timeStr = Formatters.formatTime(bill.printedAt ?? bill.createdAt);
    builder.row2('Bill: #${bill.displayBillNumber}', '$dateStr $timeStr', isBold: true);
    builder.row2('Order Type:', bill.orderType ?? 'Dine In');
    if (bill.currentVersion > 1) {
      builder.row2('Bill Revision:', 'v${bill.currentVersion}', isBold: true);
    }
    final isDineIn = (bill.orderType?.toLowerCase() == 'dine in');
    if (isDineIn && bill.tableDisplay != null && bill.tableDisplay!.isNotEmpty && bill.tableDisplay != 'N/A') {
      builder.row2('Dining Table:', bill.tableDisplay!, isBold: true);
    }
    if (bill.customerName != null && bill.customerName!.trim().isNotEmpty) {
      builder.row2('Customer:', bill.customerName!.trim());
    }
    if (bill.customerPhone != null && bill.customerPhone!.trim().isNotEmpty) {
      builder.row2('Phone:', bill.customerPhone!.trim());
    }
    if (bill.deliveryAddress != null && bill.deliveryAddress!.trim().isNotEmpty) {
      builder.text('Address: ${bill.deliveryAddress!.trim()}');
    }

    builder.hr();

    // 3. Items Table Header (ITEM, QTY, PRICE, TOTAL)
    builder.row4('ITEM', 'QTY', 'PRICE', 'TOTAL', isHeader: true);
    builder.hr(ch: '-');

    // 4. Items List (Grouped by Shop)
    final Map<String, List<BillItem>> itemsByShop = {};
    for (final item in bill.items) {
      final sName = ShopRegistry.resolve(item.shopId, item.shopName);
      itemsByShop.putIfAbsent(sName.toUpperCase(), () => []).add(item);
    }

    for (final entry in itemsByShop.entries) {
      builder.text('--- ${entry.key} ---', isBold: true);
      for (final item in entry.value) {
        builder.row4(
          item.productName,
          '${item.quantity}',
          item.unitPrice.toStringAsFixed(2),
          item.subtotal.toStringAsFixed(2),
        );
      }
    }

    builder.hr(ch: '-');

    // 5. Financial Summary
    if (bill.discount > 0) {
      builder.row2('Subtotal:', 'Rs.${bill.subtotal.toStringAsFixed(2)}');
      builder.row2('Discount:', '-Rs.${bill.discount.toStringAsFixed(2)}');
    }
    if (bill.isParcel && bill.parcelCharge > 0) {
      builder.row2('Packing Charge:', '+Rs.${bill.parcelCharge.toStringAsFixed(2)}');
    }

    builder.doubleHr();

    // 6. Net Total
    builder.row2(
      'TOTAL AMOUNT:',
      'Rs.${bill.totalAmount.toStringAsFixed(2)}',
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );

    builder.doubleHr();

    // 7. Payment Status
    if (bill.isPaid) {
      builder.text('PAID BY ${bill.paymentMethod.toUpperCase()}', alignment: EscPosAlign.center, isBold: true);
      if (bill.paymentMethod.toUpperCase() == 'SPLIT' && bill.hasSplitDetails) {
        builder.text('Cash Paid: Rs.${bill.splitCashAmount.toStringAsFixed(2)}', alignment: EscPosAlign.center);
        builder.text('GPay Paid: Rs.${bill.splitGPayAmount.toStringAsFixed(2)}', alignment: EscPosAlign.center);
      }
    } else if (bill.isPartiallyPaid) {
      builder.text('PARTIALLY PAID: Rs.${bill.paidAmount.toStringAsFixed(2)}', alignment: EscPosAlign.center, isBold: true);
      builder.text('BALANCE DUE: Rs.${(bill.totalAmount - bill.paidAmount).toStringAsFixed(2)}', alignment: EscPosAlign.center, isBold: true);
    } else {
      builder.text('*** PAYMENT PENDING ***', alignment: EscPosAlign.center, isBold: true);
    }

    builder.feed(1);
    builder.text(effectiveFooter, alignment: EscPosAlign.center, isBold: true);
    builder.cut();

    return builder.bytes;
  }

  /// Build Kitchen Order Ticket (KOT)
  static List<int> buildKotTicket({
    required bool is58mm,
    required String orderNumber,
    String? tableName,
    String? orderType,
    required List<dynamic> items,
    DateTime? timestamp,
    String? notes,
    bool isRunningOrder = false,
    String? shopHeader,
  }) {
    final builder = EscPosBuilder(is58mm: is58mm);
    builder.init();

    // 1. Header
    builder.text(
      isRunningOrder ? '*** RUNNING KOT (ADD-ON) ***' : '*** KITCHEN ORDER TICKET ***',
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );
    if (shopHeader != null && shopHeader.trim().isNotEmpty) {
      builder.text(
        '>>> ${shopHeader.trim()} <<<',
        alignment: EscPosAlign.center,
        isBold: true,
        textSize: EscPosSize.doubleHeight,
      );
    }
    builder.doubleHr();

    // 2. KOT Meta
    final time = timestamp ?? DateTime.now();
    final dateStr = Formatters.formatDate(time);
    final timeStr = Formatters.formatTime(time);

    builder.row2(
      isRunningOrder ? 'KOT: #$orderNumber (ADD-ON)' : 'KOT: #$orderNumber',
      '$dateStr $timeStr',
      isBold: true,
    );
    if (tableName != null && tableName.trim().isNotEmpty && tableName != 'N/A') {
      builder.text('TABLE: ${tableName.trim().toUpperCase()}', isBold: true, textSize: EscPosSize.doubleHeight);
    }
    builder.row2('Order Type:', orderType ?? 'Dine In', isBold: true);

    builder.hr();

    // 3. Items Header
    builder.row2('QTY', isRunningOrder ? 'NEW ADD-ON ITEMS' : 'ITEM DESCRIPTION', isBold: true);
    builder.hr(ch: '-');

    // 4. Items List (Big, clear font for kitchen staff)
    for (final dynamic item in items) {
      final String name = (item.productName as String? ?? 'Item').trim();
      final int qty = (item.quantity as num?)?.toInt() ?? 1;
      builder.row2(isRunningOrder ? '  +$qty x ' : '  $qty x ', name, isBold: true);
    }

    builder.hr();

    if (isRunningOrder) {
      builder.text('*** PREPARE NEW ITEMS ONLY ***', alignment: EscPosAlign.center, isBold: true);
      builder.text('DO NOT RE-COOK PREVIOUS ITEMS', alignment: EscPosAlign.center, isBold: true);
      builder.hr();
    }

    // 5. Special Notes (if any)
    if (notes != null && notes.trim().isNotEmpty) {
      builder.text('SPECIAL INSTRUCTIONS:', isBold: true);
      builder.text(notes.trim(), isBold: true);
      builder.hr();
    }

    builder.feed(2);
    builder.cut();

    return builder.bytes;
  }

  /// Build Kitchen Order Ticket Cancellation (Full Order Cancelled)
  static List<int> buildKotCancellationTicket({
    required bool is58mm,
    required String orderNumber,
    String? tableName,
    String? orderType,
    required List<dynamic> items,
    DateTime? timestamp,
    String? reason,
    String? shopHeader,
  }) {
    final builder = EscPosBuilder(is58mm: is58mm);
    builder.init();

    // 1. Alert Header
    builder.text(
      '*** ORDER CANCELLED ***',
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );
    if (shopHeader != null && shopHeader.trim().isNotEmpty) {
      builder.text(
        '>>> ${shopHeader.trim()} <<<',
        alignment: EscPosAlign.center,
        isBold: true,
        textSize: EscPosSize.doubleHeight,
      );
    }
    builder.text(
      '*** STOP PREPARATION ***',
      alignment: EscPosAlign.center,
      isBold: true,
    );
    builder.doubleHr();

    // 2. KOT Meta
    final time = timestamp ?? DateTime.now();
    final dateStr = Formatters.formatDate(time);
    final timeStr = Formatters.formatTime(time);

    builder.row2('CANCELLED KOT: #$orderNumber', '$dateStr $timeStr', isBold: true);
    if (tableName != null && tableName.trim().isNotEmpty && tableName != 'N/A') {
      builder.text('TABLE: ${tableName.trim().toUpperCase()}', isBold: true, textSize: EscPosSize.doubleHeight);
    }
    builder.row2('Order Type:', orderType ?? 'Dine In', isBold: true);
    builder.hr();

    // 3. Cancelled Items List
    builder.row2('QTY', 'CANCELLED ITEMS (VOID)', isBold: true);
    builder.hr(ch: '-');

    for (final dynamic item in items) {
      final String name = (item.productName as String? ?? 'Item').trim();
      final int qty = (item.quantity as num?)?.toInt() ?? 1;
      builder.row2('  [VOID] $qty x ', name, isBold: true);
    }

    builder.hr();
    builder.text('*** DO NOT PREPARE / DISCARD ***', alignment: EscPosAlign.center, isBold: true);
    builder.text('THIS ORDER WAS CANCELLED BY POS', alignment: EscPosAlign.center, isBold: true);
    if (reason != null && reason.trim().isNotEmpty) {
      builder.text('Reason: ${reason.trim()}', alignment: EscPosAlign.center);
    }
    builder.hr();

    builder.feed(2);
    builder.cut();

    return builder.bytes;
  }

  /// Build KOT Add-On Item Cancellation (Specific items reduced or removed from running order)
  static List<int> buildKotItemCancellationTicket({
    required bool is58mm,
    required String orderNumber,
    String? tableName,
    String? orderType,
    required List<dynamic> cancelledItems,
    DateTime? timestamp,
    String? shopHeader,
  }) {
    final builder = EscPosBuilder(is58mm: is58mm);
    builder.init();

    // 1. Alert Header
    builder.text(
      '*** ITEM CANCELLED ***',
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );
    if (shopHeader != null && shopHeader.trim().isNotEmpty) {
      builder.text(
        '>>> ${shopHeader.trim()} <<<',
        alignment: EscPosAlign.center,
        isBold: true,
        textSize: EscPosSize.doubleHeight,
      );
    }
    builder.text(
      '*** DO NOT PREPARE REMOVED ITEMS ***',
      alignment: EscPosAlign.center,
      isBold: true,
    );
    builder.doubleHr();

    // 2. Meta
    final time = timestamp ?? DateTime.now();
    final dateStr = Formatters.formatDate(time);
    final timeStr = Formatters.formatTime(time);

    builder.row2('KOT: #$orderNumber (CANCELLED)', '$dateStr $timeStr', isBold: true);
    if (tableName != null && tableName.trim().isNotEmpty && tableName != 'N/A') {
      builder.text('TABLE: ${tableName.trim().toUpperCase()}', isBold: true, textSize: EscPosSize.doubleHeight);
    }
    builder.row2('Order Type:', orderType ?? 'Dine In', isBold: true);
    builder.hr();

    // 3. Removed Items
    builder.row2('QTY', 'REMOVED / CANCELLED ITEMS', isBold: true);
    builder.hr(ch: '-');

    for (final dynamic item in cancelledItems) {
      final String name = (item.productName as String? ?? 'Item').trim();
      final int qty = (item.quantity as num?)?.toInt() ?? 1;
      builder.row2('  -$qty x ', name, isBold: true);
    }

    builder.hr();
    builder.text('*** STOP PREPARATION FOR ABOVE ITEMS ***', alignment: EscPosAlign.center, isBold: true);
    builder.text('REMOVED FROM RUNNING ORDER', alignment: EscPosAlign.center, isBold: true);
    builder.hr();

    builder.feed(2);
    builder.cut();

    return builder.bytes;
  }

  /// Build ESC/POS Diagnostic Test Slip
  static List<int> buildTestTicket({
    required bool is58mm,
    required String printerName,
    required String connectionType,
  }) {
    final builder = EscPosBuilder(is58mm: is58mm);
    builder.init();

    builder.text(
      'POSWARE POS',
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: is58mm ? EscPosSize.doubleHeight : EscPosSize.large,
    );
    builder.text('Thermal Printer Diagnostic Slip', alignment: EscPosAlign.center);
    builder.doubleHr();

    builder.row2('Printer Type:', connectionType, isBold: true);
    builder.row2('Device Name:', printerName);
    builder.row2('Roll Width:', is58mm ? '58 mm (2-inch)' : '80 mm (3-inch)');
    builder.row2('Protocol:', 'ESC/POS Direct Stream');
    builder.row2('Timestamp:', Formatters.formatDateTime(DateTime.now()));
    builder.hr();

    builder.text(
      'PRINTER CONNECTION OK',
      alignment: EscPosAlign.center,
      isBold: true,
      textSize: EscPosSize.doubleHeight,
    );
    builder.text('Thermal print head verified successfully.', alignment: EscPosAlign.center);
    builder.hr();
    builder.text('*** END OF DIAGNOSTIC TEST ***', alignment: EscPosAlign.center);
    builder.cut();

    return builder.bytes;
  }
}
