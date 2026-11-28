import 'bill_item.dart';
import 'bill_version.dart';
import 'order.dart';
import 'payment_record.dart';

class Bill {
  final String id;
  final String billNumber;
  final String orderId;
  final String? orderNumber;
  final String? orderType;
  final double subtotal;
  final double discount;
  final double tax;
  final double parcelCharge;
  final double totalAmount;
  final double paidAmount;
  final double cashAmount;
  final double upiAmount;
  final String? businessDate;
  final int currentVersion;
  final String status; // 'PRINTED', 'UNPAID', 'PARTIALLY_PAID', 'PAID', 'VOID_PENDING', 'CANCELLED', 'REFUND_PENDING', 'REFUNDED'
  final String paymentMethod; // 'CASH', 'GPAY', 'SPLIT', 'CARD', 'UPI', 'OTHER', or 'PENDING'
  final String paymentStatus; // 'UNPAID', 'PARTIALLY_PAID', 'PAID', 'REFUNDED'
  final String? tableDisplay;
  final String? customerName;
  final String? customerPhone;
  final String? deliveryAddress;
  final String? deliveryNotes;
  final String? createdBy;
  final DateTime createdAt;
  final DateTime? printedAt;
  final List<BillItem> items;
  final List<BillVersion> versions;
  final List<PaymentRecord> payments;

  Bill({
    required this.id,
    required this.billNumber,
    required this.orderId,
    this.orderNumber,
    this.orderType,
    required this.subtotal,
    this.discount = 0.0,
    this.tax = 0.0,
    this.parcelCharge = 0.0,
    required this.totalAmount,
    this.paidAmount = 0.0,
    this.cashAmount = 0.0,
    this.upiAmount = 0.0,
    this.businessDate,
    this.currentVersion = 1,
    this.status = 'PRINTED',
    this.paymentMethod = 'PENDING',
    this.paymentStatus = 'UNPAID',
    this.tableDisplay,
    this.customerName,
    this.customerPhone,
    this.deliveryAddress,
    this.deliveryNotes,
    this.createdBy,
    required this.createdAt,
    this.printedAt,
    this.items = const [],
    this.versions = const [],
    this.payments = const [],
  });

  bool get isPaid =>
      status == 'PAID' ||
      paymentStatus == 'PAID' ||
      (totalAmount > 0.0 && paidAmount >= totalAmount);

  bool get isUnpaid =>
      !isPaid &&
      !isPartiallyPaid &&
      !isCancelled &&
      !isRefunded &&
      (remainingAmount > 0.0 || status == 'PRINTED' || status == 'UNPAID');

  bool get isPartiallyPaid =>
      !isPaid &&
      !isCancelled &&
      !isRefunded &&
      (status == 'PARTIALLY_PAID' || (paidAmount > 0.0 && paidAmount < totalAmount));
  bool get isVoidPending => status == 'VOID_PENDING';
  bool get isRefundPending => status == 'REFUND_PENDING';
  bool get isCancelled => status == 'CANCELLED';
  bool get isRefunded => status == 'REFUNDED' || paymentStatus == 'REFUNDED';
  bool get isParcel =>
      orderType?.toLowerCase() == 'parcel' ||
      parcelCharge > 0 ||
      (deliveryNotes != null && deliveryNotes!.contains('[PARCEL'));

  double get remainingAmount =>
      (totalAmount - paidAmount).clamp(0.0, double.infinity);

  /// Returns granular Cash amount for split payments
  double get splitCashAmount {
    if (cashAmount > 0) return cashAmount;
    if (payments.isNotEmpty) {
      final sum = payments
          .where((p) => p.paymentMethod == 'CASH')
          .fold<double>(0.0, (acc, p) => acc + p.amount);
      if (sum > 0) return sum;
    }
    final reg = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false);
    final match = reg.firstMatch(deliveryNotes ?? '');
    if (match != null) {
      return double.tryParse(match.group(1)!) ?? 0.0;
    }
    if (paymentMethod == 'CASH' && isPaid) {
      return paidAmount > 0 ? paidAmount : totalAmount;
    }
    // SPLIT bill with no explicit breakdown: no gpay tag found, assume all cash
    if (paymentMethod.toUpperCase() == 'SPLIT' && isPaid && splitGPayAmount == 0.0) {
      return paidAmount > 0 ? paidAmount : totalAmount;
    }
    return 0.0;
  }

  /// Returns granular GPay/UPI amount for split payments
  double get splitGPayAmount {
    if (upiAmount > 0) return upiAmount;
    if (payments.isNotEmpty) {
      final sum = payments
          .where((p) => p.paymentMethod == 'GPAY' || p.paymentMethod == 'UPI' || p.paymentMethod == 'CARD')
          .fold<double>(0.0, (acc, p) => acc + p.amount);
      if (sum > 0) return sum;
    }
    final reg = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false);
    final match = reg.firstMatch(deliveryNotes ?? '');
    if (match != null) {
      return double.tryParse(match.group(1)!) ?? 0.0;
    }
    if ((paymentMethod == 'GPAY' || paymentMethod == 'UPI' || paymentMethod == 'CARD') && isPaid) {
      return paidAmount > 0 ? paidAmount : totalAmount;
    }
    return 0.0;
  }

  /// True if payment breakdown is available for split payment
  bool get hasSplitDetails =>
      (cashAmount > 0 && upiAmount > 0) ||
      (splitCashAmount > 0 || splitGPayAmount > 0) ||
      (payments.any((p) => p.paymentMethod == 'CASH') &&
       payments.any((p) => p.paymentMethod == 'GPAY' || p.paymentMethod == 'UPI' || p.paymentMethod == 'CARD'));

  /// Standardizes any bill number into the DDMM-001 format (e.g. '2910-001')
  /// Strictly respects the 3:00 AM business day cutoff rule.
  static String formatBillNumber(String rawNumber, [DateTime? date]) {
    final d = (date ?? DateTime.now()).toLocal();
    // 3:00 AM business day cutoff rule (hours 00:00 to 02:59 belong to previous calendar day)
    final bizDate = d.hour < 3 ? d.subtract(const Duration(days: 1)) : d;
    final dd = bizDate.day.toString().padLeft(2, '0');
    final mm = bizDate.month.toString().padLeft(2, '0');
    final prefix = '$dd$mm';
    final trimmed = rawNumber.trim();
    if (trimmed.isEmpty) return '$prefix-001';

    // Already in standard format with terminal code: e.g. 1411-A001 or 1411-B002
    if (RegExp(r'^\d{4}-[A-Za-z]+-?\d+$').hasMatch(trimmed)) {
      final parts = trimmed.split('-');
      if (d.hour < 3 && parts[0] != prefix) {
        return '$prefix-${parts.sublist(1).join('-')}';
      }
      return trimmed;
    }

    // Already in standard numeric format: 2910-001
    if (RegExp(r'^\d{4}-\d+$').hasMatch(trimmed)) {
      final parts = trimmed.split('-');
      // If the bill was recorded between 00:00 and 02:59, the 3:00 AM rule means it belongs to previous calendar day.
      // Auto-correct any next-day prefix assigned by calendar midnight back to the true business day prefix:
      if (d.hour < 3 && parts[0] != prefix) {
        return '$prefix-${parts[1].padLeft(3, '0')}';
      }
      return '${parts[0]}-${parts[1].padLeft(3, '0')}';
    }

    // Terminal prefix + number: e.g. "A001" or "A-1"
    final termMatch = RegExp(r'^([A-Za-z]+)-?(\d+)$').firstMatch(trimmed);
    if (termMatch != null) {
      final t = termMatch.group(1)!.toUpperCase();
      final n = termMatch.group(2)!.padLeft(3, '0');
      return '$prefix-$t$n';
    }

    // Pure sequential number: e.g. "1" or "001"
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return '$prefix-${trimmed.padLeft(3, '0')}';
    }

    // Legacy format: BILL-20261029-001 or ORD-XXX
    final match = RegExp(r'(\d+)$').firstMatch(trimmed);
    if (match != null) {
      return '$prefix-${match.group(1)!.padLeft(3, '0')}';
    }

    return '$prefix-$trimmed';
  }

  /// Always returns standard format (e.g. '2910-001')
  String get displayBillNumber {
    return formatBillNumber(billNumber, createdAt);
  }

  /// Clean display order number format (e.g. '001', '002')
  String get displayOrderNumber {
    if (orderNumber == null || orderNumber!.isEmpty) return '';
    final trimmed = orderNumber!.trim();
    if (RegExp(r'^\d+$').hasMatch(trimmed)) {
      return trimmed.padLeft(3, '0');
    }
    final match = RegExp(r'(\d+)$').firstMatch(trimmed);
    if (match != null) {
      final digits = match.group(1)!;
      final n = int.tryParse(digits);
      if (n != null) {
        return n.toString().padLeft(3, '0');
      }
    }
    return trimmed;
  }

  /// True if orderNumber is non-empty and represents a distinct order identifier from billNumber
  bool get hasDifferentOrderNumber {
    if (orderNumber == null || orderNumber!.trim().isEmpty) return false;
    final oNum = orderNumber!.trim();
    if (oNum == billNumber.trim()) return false;
    // If bill number ends with the order sequence, they represent the same sequence
    if (displayBillNumber.endsWith('-$displayOrderNumber') || displayBillNumber == displayOrderNumber) {
      return false;
    }
    return true;
  }

  factory Bill.fromJson(Map<String, dynamic> json) {
    // Unpack nested 'orders' relation if joined from Supabase
    Map<String, dynamic>? orderObj;
    if (json['orders'] is Map<String, dynamic>) {
      orderObj = json['orders'] as Map<String, dynamic>;
    } else if (json['orders'] is List && (json['orders'] as List).isNotEmpty) {
      final first = (json['orders'] as List).first;
      if (first is Map<String, dynamic>) {
        orderObj = first;
      }
    }

    final statusVal = (json['status'] as String? ??
            json['payment_status'] as String? ??
            'PRINTED')
        .toUpperCase();

    final notes = json['delivery_notes'] as String? ?? orderObj?['delivery_notes'] as String?;
    final parsedParcel = OrderModel.parseParcelNotes(notes);

    final custName = json['customer_name'] as String? ?? orderObj?['customer_name'] as String?;
    final custPhone = json['customer_phone'] as String? ?? orderObj?['customer_phone'] as String?;
    final delivAddr = json['delivery_address'] as String? ?? orderObj?['delivery_address'] as String?;
    final ordNum = json['order_number'] as String? ?? orderObj?['order_number'] as String?;
    final tableDisp = json['tables_display'] as String? ??
        json['table_display'] as String? ??
        orderObj?['table_display'] as String?;

    var rawType = json['order_type'] as String? ?? orderObj?['order_type'] as String?;
    if (rawType == null) {
      if (delivAddr != null && delivAddr.trim().isNotEmpty) {
        rawType = 'DELIVERY';
      } else if (tableDisp != null && tableDisp.trim().isNotEmpty) {
        rawType = 'DINE_IN';
      }
    }

    String? resolvedType;
    if (rawType != null) {
      resolvedType = OrderTypeExtension.fromString(rawType, notes: notes).displayName;
    }

    // A table / Dine-In bill must NEVER have a parcel / packing charge!
    final isDineIn = (resolvedType?.toLowerCase() == 'dine in') ||
        (rawType?.toLowerCase() == 'dine in') ||
        (tableDisp != null && tableDisp.toString().trim().isNotEmpty);

    final double pCharge = isDineIn ? 0.0 : ((json['parcel_charge'] as num?)?.toDouble() ?? parsedParcel.charge);
    final bool isParcelVal = !isDineIn &&
        ((resolvedType?.toLowerCase() == 'parcel') ||
            (rawType?.toLowerCase() == 'parcel') ||
            (notes != null && notes.contains('[PARCEL')));

    final sub = (json['subtotal'] as num?)?.toDouble() ?? 0.0;
    final disc = (json['discount'] as num?)?.toDouble() ?? 0.0;
    final tx = (json['tax'] as num?)?.toDouble() ?? 0.0;
    double totalVal = (json['total_amount'] as num?)?.toDouble() ?? 0.0;

    // Only for actual parcel orders where parcel charge was explicitly omitted in legacy data
    if (isParcelVal && pCharge > 0) {
      final expectedWithParcel = (sub - disc + tx + pCharge).clamp(0.0, double.infinity);
      if ((totalVal - (sub - disc + tx)).abs() < 0.01) {
        totalVal = expectedWithParcel;
      }
    } else if (isDineIn) {
      // Auto-heal table orders that accidentally had a 10rs packing charge attached:
      final expectedDineInTotal = (sub - disc + tx).clamp(0.0, double.infinity);
      if (expectedDineInTotal > 0 && (totalVal - (expectedDineInTotal + 10.0)).abs() < 0.01) {
        totalVal = expectedDineInTotal;
      }
    }

    final rawPaid = (json['paid_amount'] as num?)?.toDouble();
    final paidAmt = (statusVal == 'PAID' && (rawPaid == null || rawPaid == 0.0 || rawPaid < totalVal))
        ? totalVal
        : (rawPaid ?? (statusVal == 'PAID' ? totalVal : 0.0));

    final createdAtVal = json['created_at'] != null
        ? DateTime.parse(json['created_at'] as String)
        : (json['bill_time'] != null
            ? DateTime.parse(json['bill_time'] as String)
            : DateTime.now());

    final rawBillNum = json['bill_number'] as String? ?? '';
    final sanitizedBillNum = formatBillNumber(rawBillNum, createdAtVal);

    final double rawCash = (json['cash_amount'] as num?)?.toDouble() ?? 0.0;
    final double rawUpi = (json['upi_amount'] as num?)?.toDouble() ?? 0.0;
    double resolvedCash = rawCash;
    double resolvedUpi = rawUpi;
    final pMethod = (json['payment_method'] as String? ?? 'PENDING').toUpperCase();
    if (resolvedCash == 0.0 && resolvedUpi == 0.0 && (statusVal == 'PAID' || paidAmt > 0)) {
      if (pMethod == 'CASH') {
        resolvedCash = paidAmt;
      } else if (pMethod == 'UPI' || pMethod == 'GPAY' || pMethod == 'CARD') {
        resolvedUpi = paidAmt;
      }
    }

    return Bill(
      id: json['id'] as String? ?? json['bill_id'] as String? ?? '',
      billNumber: sanitizedBillNum,
      orderId: json['order_id'] as String? ?? '',
      orderNumber: ordNum,
      orderType: isParcelVal ? 'Parcel' : (resolvedType ?? rawType),
      subtotal: sub,
      discount: disc,
      tax: tx,
      parcelCharge: pCharge,
      totalAmount: totalVal,
      paidAmount: paidAmt,
      cashAmount: resolvedCash,
      upiAmount: resolvedUpi,
      businessDate: json['business_date'] as String?,
      currentVersion: (json['current_version'] as num?)?.toInt() ?? 1,
      status: statusVal,
      paymentMethod: (json['payment_method'] as String? ?? 'PENDING').toUpperCase(),
      paymentStatus: json['payment_status'] as String? ??
          (paidAmt >= ((json['total_amount'] as num?)?.toDouble() ?? 0.0)
              ? 'PAID'
              : 'UNPAID'),
      tableDisplay: tableDisp,
      customerName: custName,
      customerPhone: custPhone,
      deliveryAddress: delivAddr,
      deliveryNotes: notes,
      createdBy: json['created_by'] as String?,
      createdAt: createdAtVal,
      printedAt: json['printed_at'] != null
          ? DateTime.parse(json['printed_at'] as String)
          : null,
      items: (() {
        final bItemsList = (json['bill_items'] as List?)
            ?.map((i) => BillItem.fromJson(i as Map<String, dynamic>))
            .toList() ?? [];
        final oItemsList = (orderObj != null && orderObj['order_items'] != null)
            ? (orderObj['order_items'] as List)
                .map((i) => BillItem.fromJson(i as Map<String, dynamic>))
                .toList()
            : <BillItem>[];
        final raw = bItemsList.isNotEmpty ? bItemsList : oItemsList;
        // Deduplicate identical items to prevent duplicate line bug
        final List<BillItem> consolidated = [];
        for (final it in raw) {
          final idx = consolidated.indexWhere(
            (e) => (e.productId != null && e.productId == it.productId) ||
                   (e.productName == it.productName && (e.unitPrice - it.unitPrice).abs() < 0.01),
          );
          if (idx >= 0) {
            final ex = consolidated[idx];
            consolidated[idx] = BillItem(
              id: ex.id,
              billId: ex.billId,
              billVersionId: ex.billVersionId,
              shopId: ex.shopId,
              shopName: ex.shopName,
              productId: ex.productId,
              productName: ex.productName,
              quantity: ex.quantity + it.quantity,
              unitPrice: ex.unitPrice,
              subtotal: (ex.quantity + it.quantity) * ex.unitPrice,
            );
          } else {
            consolidated.add(it);
          }
        }
        return consolidated;
      })(),
      versions: json['bill_versions'] != null
          ? (json['bill_versions'] as List)
              .map((v) => BillVersion.fromJson(v as Map<String, dynamic>))
              .toList()
          : [],
      payments: (() {
        List<PaymentRecord> pList = json['payments'] != null
            ? (json['payments'] as List)
                .map((p) => PaymentRecord.fromJson(p as Map<String, dynamic>))
                .toList()
            : <PaymentRecord>[];

        if (pList.isEmpty) {
          final bId = json['id'] as String? ?? '';
          final now = DateTime.now();
          if (resolvedCash > 0) {
            pList.add(PaymentRecord(id: '${bId}_cash', billId: bId, paymentMethod: 'CASH', amount: resolvedCash, createdAt: now));
          }
          if (resolvedUpi > 0) {
            pList.add(PaymentRecord(id: '${bId}_gpay', billId: bId, paymentMethod: 'GPAY', amount: resolvedUpi, createdAt: now));
          }
          if (pList.isEmpty && notes != null) {
            final cMatch = RegExp(r'\[SPLIT:(?:.*?)CASH=([0-9.]+)', caseSensitive: false).firstMatch(notes);
            final gMatch = RegExp(r'\[SPLIT:(?:.*?)GPAY=([0-9.]+)', caseSensitive: false).firstMatch(notes);
            final c = cMatch != null ? double.tryParse(cMatch.group(1)!) ?? 0.0 : 0.0;
            final g = gMatch != null ? double.tryParse(gMatch.group(1)!) ?? 0.0 : 0.0;
            if (c > 0) {
              pList.add(PaymentRecord(id: '${bId}_cash', billId: bId, paymentMethod: 'CASH', amount: c, createdAt: now));
            }
            if (g > 0) {
              pList.add(PaymentRecord(id: '${bId}_gpay', billId: bId, paymentMethod: 'GPAY', amount: g, createdAt: now));
            }
          }
        }
        return pList;
      })(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'bill_number': billNumber,
      'order_id': orderId,
      'order_number': orderNumber,
      'order_type': orderType,
      'subtotal': subtotal,
      'discount': discount,
      'tax': tax,
      'parcel_charge': parcelCharge,
      'total_amount': totalAmount,
      'paid_amount': paidAmount,
      'cash_amount': cashAmount,
      'upi_amount': upiAmount,
      if (businessDate != null) 'business_date': businessDate,
      'current_version': currentVersion,
      'status': status,
      'payment_method': paymentMethod,
      'payment_status': paymentStatus,
      'tables_display': tableDisplay,
      'customer_name': customerName,
      'customer_phone': customerPhone,
      'delivery_address': deliveryAddress,
      'delivery_notes': deliveryNotes,
      if (createdBy != null) 'created_by': createdBy,
      'created_at': createdAt.toUtc().toIso8601String(),
      'printed_at': (printedAt ?? createdAt).toUtc().toIso8601String(),
      'bill_items': items.map((i) => i.toJson()).toList(),
      'payments': payments.map((p) => p.toJson()).toList(),
    };
  }

  Bill copyWith({
    String? id,
    String? billNumber,
    String? orderId,
    String? orderNumber,
    String? orderType,
    double? subtotal,
    double? discount,
    double? tax,
    double? parcelCharge,
    double? totalAmount,
    double? paidAmount,
    double? cashAmount,
    double? upiAmount,
    String? businessDate,
    int? currentVersion,
    String? status,
    String? paymentMethod,
    String? paymentStatus,
    String? tableDisplay,
    String? customerName,
    String? customerPhone,
    String? deliveryAddress,
    String? deliveryNotes,
    String? createdBy,
    DateTime? createdAt,
    DateTime? printedAt,
    List<BillItem>? items,
    List<BillVersion>? versions,
    List<PaymentRecord>? payments,
  }) {
    return Bill(
      id: id ?? this.id,
      billNumber: billNumber ?? this.billNumber,
      orderId: orderId ?? this.orderId,
      orderNumber: orderNumber ?? this.orderNumber,
      orderType: orderType ?? this.orderType,
      subtotal: subtotal ?? this.subtotal,
      discount: discount ?? this.discount,
      tax: tax ?? this.tax,
      parcelCharge: parcelCharge ?? this.parcelCharge,
      totalAmount: totalAmount ?? this.totalAmount,
      paidAmount: paidAmount ?? this.paidAmount,
      cashAmount: cashAmount ?? this.cashAmount,
      upiAmount: upiAmount ?? this.upiAmount,
      businessDate: businessDate ?? this.businessDate,
      currentVersion: currentVersion ?? this.currentVersion,
      status: status ?? this.status,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      paymentStatus: paymentStatus ?? this.paymentStatus,
      tableDisplay: tableDisplay ?? this.tableDisplay,
      customerName: customerName ?? this.customerName,
      customerPhone: customerPhone ?? this.customerPhone,
      deliveryAddress: deliveryAddress ?? this.deliveryAddress,
      deliveryNotes: deliveryNotes ?? this.deliveryNotes,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt ?? this.createdAt,
      printedAt: printedAt ?? this.printedAt,
      items: items ?? this.items,
      versions: versions ?? this.versions,
      payments: payments ?? this.payments,
    );
  }
}
