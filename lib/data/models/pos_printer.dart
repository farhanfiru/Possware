import '../../core/utils/shop_registry.dart';

enum PrinterRole {
  kot,
  bill,
  both;

  String get displayName {
    switch (this) {
      case PrinterRole.kot:
        return 'KOT (Kitchen)';
      case PrinterRole.bill:
        return 'Customer Bill';
      case PrinterRole.both:
        return 'Both (KOT & Bill)';
    }
  }

  static PrinterRole fromString(String? val) {
    switch (val?.trim().toLowerCase()) {
      case 'kot':
        return PrinterRole.kot;
      case 'bill':
        return PrinterRole.bill;
      case 'both':
      default:
        return PrinterRole.both;
    }
  }
}

enum PrinterInterfaceType {
  bluetooth,
  lan,
  usb;

  String get displayName {
    switch (this) {
      case PrinterInterfaceType.bluetooth:
        return 'Bluetooth';
      case PrinterInterfaceType.lan:
        return 'LAN / Network';
      case PrinterInterfaceType.usb:
        return 'USB Thermal';
    }
  }

  static PrinterInterfaceType fromString(String? val) {
    switch (val?.trim().toLowerCase()) {
      case 'lan':
      case 'wifi':
      case 'network':
        return PrinterInterfaceType.lan;
      case 'usb':
        return PrinterInterfaceType.usb;
      case 'bluetooth':
      case 'bt':
      default:
        return PrinterInterfaceType.bluetooth;
    }
  }
}

class PosPrinter {
  final String id;
  final String name;
  final PrinterRole role;
  final PrinterInterfaceType interfaceType;
  final String? btMacAddress;
  final String? btDeviceName;
  final String? lanIp;
  final int lanPort;
  final String paperSize; // '80mm' or '58mm'
  final bool isEnabled;
  final List<String> assignedShops; // ['ALL'] or specific shop names: ['Thejaj', 'Fruvia', etc.]

  const PosPrinter({
    required this.id,
    required this.name,
    required this.role,
    required this.interfaceType,
    this.btMacAddress,
    this.btDeviceName,
    this.lanIp,
    this.lanPort = 9100,
    this.paperSize = '80mm',
    this.isEnabled = true,
    this.assignedShops = const ['ALL'],
  });

  bool get isKot => role == PrinterRole.kot || role == PrinterRole.both;
  bool get isBill => role == PrinterRole.bill || role == PrinterRole.both;
  bool get is58mm => paperSize == '58mm';
  bool get is80mm => paperSize == '80mm';

  bool get isAllShops =>
      assignedShops.isEmpty ||
      assignedShops.any((s) => s.trim().toUpperCase() == 'ALL');

  /// Checks if this KOT printer handles items for the given shop name
  bool handlesShop(String? shopName) {
    if (isAllShops) return true;
    if (shopName == null || shopName.trim().isEmpty) return false;
    final target = shopName.trim().toLowerCase();
    return assignedShops.any((s) {
      final a = s.trim().toLowerCase();
      if (a == 'all') return true;
      if (a == target) return true;
      if (a.contains('thejaj') && target.contains('thejaj')) return true;
      if (a.contains('fruv') && target.contains('fruv')) return true;
      if (a.contains('chai') && target.contains('chai')) return true;
      if (a.contains('smoo') && target.contains('smoo')) return true;
      return false;
    });
  }

  /// Checks if this KOT printer handles the given order/bill item
  bool handlesItem(dynamic item) {
    if (isAllShops) return true;
    if (item == null) return false;
    String? sId;
    String? sName;
    if (item is Map) {
      sId = (item['shop_id'] ?? item['shopId'])?.toString();
      sName = (item['shop_name'] ?? item['shopName'])?.toString();
    } else {
      try {
        sId = (item as dynamic).shopId?.toString();
        sName = (item as dynamic).shopName?.toString();
      } catch (_) {}
    }
    final resolved = ShopRegistry.resolve(sId, sName);
    return handlesShop(resolved);
  }

  String get assignedShopsSummary {
    if (isAllShops) return 'All Shops';
    return assignedShops.join(', ');
  }

  String get connectionSubtitle {
    switch (interfaceType) {
      case PrinterInterfaceType.bluetooth:
        return btDeviceName != null ? 'BT: $btDeviceName (${btMacAddress ?? ""})' : 'BT: No device selected';
      case PrinterInterfaceType.lan:
        return 'LAN: ${lanIp ?? "192.168.1.100"}:$lanPort';
      case PrinterInterfaceType.usb:
        return 'USB ESC/POS Thermal';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'name': name,
      'role': role.name,
      'interface_type': interfaceType.name,
      'bt_mac_address': btMacAddress,
      'bt_device_name': btDeviceName,
      'lan_ip': lanIp,
      'lan_port': lanPort,
      'paper_size': paperSize,
      'is_enabled': isEnabled,
      'assigned_shops': assignedShops,
    };
  }

  factory PosPrinter.fromJson(Map<String, dynamic> json) {
    return PosPrinter(
      id: json['id'] as String? ?? DateTime.now().millisecondsSinceEpoch.toString(),
      name: json['name'] as String? ?? 'Thermal Printer',
      role: PrinterRole.fromString(json['role'] as String?),
      interfaceType: PrinterInterfaceType.fromString(json['interface_type'] as String?),
      btMacAddress: json['bt_mac_address'] as String?,
      btDeviceName: json['bt_device_name'] as String?,
      lanIp: json['lan_ip'] as String?,
      lanPort: (json['lan_port'] as num?)?.toInt() ?? 9100,
      paperSize: json['paper_size'] as String? ?? '80mm',
      isEnabled: json['is_enabled'] as bool? ?? true,
      assignedShops: (json['assigned_shops'] as List<dynamic>?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const ['ALL'],
    );
  }

  PosPrinter copyWith({
    String? id,
    String? name,
    PrinterRole? role,
    PrinterInterfaceType? interfaceType,
    String? btMacAddress,
    String? btDeviceName,
    String? lanIp,
    int? lanPort,
    String? paperSize,
    bool? isEnabled,
    List<String>? assignedShops,
  }) {
    return PosPrinter(
      id: id ?? this.id,
      name: name ?? this.name,
      role: role ?? this.role,
      interfaceType: interfaceType ?? this.interfaceType,
      btMacAddress: btMacAddress ?? this.btMacAddress,
      btDeviceName: btDeviceName ?? this.btDeviceName,
      lanIp: lanIp ?? this.lanIp,
      lanPort: lanPort ?? this.lanPort,
      paperSize: paperSize ?? this.paperSize,
      isEnabled: isEnabled ?? this.isEnabled,
      assignedShops: assignedShops ?? this.assignedShops,
    );
  }
}

