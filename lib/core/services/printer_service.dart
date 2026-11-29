import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart' as sys_print;
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/bill.dart';
import '../../data/models/order.dart';
import '../../data/models/pos_printer.dart';
import '../utils/esc_pos_builder.dart';

enum PrinterConnectionType { bluetooth, wifi }

class PrinterService extends ChangeNotifier {
  static final PrinterService _instance = PrinterService._internal();
  factory PrinterService() => _instance;
  PrinterService._internal();

  static const String _prefPrintersListKey = 'cfc_saved_printers_list_json';
  static const String _prefConnectionTypeKey = 'cfc_printer_connection_type';
  static const String _prefPaperSizeKey = 'cfc_printer_paper_size';
  static const String _prefBtMacKey = 'cfc_printer_bt_mac';
  static const String _prefBtNameKey = 'cfc_printer_bt_name';
  static const String _prefWifiIpKey = 'cfc_printer_wifi_ip';
  static const String _prefWifiPortKey = 'cfc_printer_wifi_port';

  // Multi-Printer List
  List<PosPrinter> _printers = [];

  // Legacy single printer config for backward compatibility
  PrinterConnectionType _connectionType = PrinterConnectionType.bluetooth;
  String _paperSize = '80mm';
  BluetoothInfo? _selectedBtDevice;
  List<BluetoothInfo> _availableBtDevices = [];
  bool _isBtConnected = false;
  bool _isBtScanning = false;

  String _wifiIp = '192.168.1.100';
  int _wifiPort = 9100;
  bool _isWifiConnected = false;
  bool _isWifiScanning = false;
  List<String> _discoveredIps = [];

  String? _errorMessage;
  Timer? _statusCheckTimer;

  // Multi-Printer Getters
  List<PosPrinter> get printers => List.unmodifiable(_printers);
  List<PosPrinter> get kotPrinters => _printers.where((p) => p.isEnabled && p.isKot).toList();
  List<PosPrinter> get billPrinters => _printers.where((p) => p.isEnabled && p.isBill).toList();
  bool get hasKotPrinter => kotPrinters.isNotEmpty;
  bool get hasBillPrinter => billPrinters.isNotEmpty;

  // Legacy Getters
  PrinterConnectionType get connectionType => _connectionType;
  bool get isBluetooth => _connectionType == PrinterConnectionType.bluetooth;
  bool get isWifi => _connectionType == PrinterConnectionType.wifi;
  bool get isCable => isWifi;

  String get paperSize => _paperSize;
  bool get is58mm => _paperSize == '58mm';
  bool get is80mm => _paperSize == '80mm';

  BluetoothInfo? get selectedBtDevice => _selectedBtDevice;
  List<BluetoothInfo> get availableBtDevices => _availableBtDevices;
  bool get isBtConnected => _isBtConnected;
  bool get isBtScanning => _isBtScanning;

  String get wifiIp => _wifiIp;
  int get wifiPort => _wifiPort;
  bool get isWifiConnected => _isWifiConnected;
  bool get isWifiScanning => _isWifiScanning;
  List<String> get discoveredIps => _discoveredIps;
  bool get isScanning => isBluetooth ? _isBtScanning : _isWifiScanning;

  String? get errorMessage => _errorMessage;
  PdfPageFormat get pageFormat => is58mm ? PdfPageFormat.roll57 : PdfPageFormat.roll80;

  String get statusTitle {
    if (_printers.isNotEmpty) {
      final active = _printers.where((p) => p.isEnabled).length;
      return '$active Active Printer${active == 1 ? '' : 's'} (${_printers.length} Total)';
    }
    if (isBluetooth) {
      return _isBtConnected ? 'BT: ${_selectedBtDevice?.name ?? "Printer"}' : 'BT: No Printer';
    } else {
      return 'LAN: $_wifiIp:$_wifiPort';
    }
  }

  bool get isReadyToPrint {
    if (_printers.isNotEmpty) {
      return _printers.any((p) => p.isEnabled);
    }
    return isBluetooth ? _isBtConnected : _wifiIp.trim().isNotEmpty;
  }

  // --------------------------------------------------------------------------
  // Initialization & Storage
  // --------------------------------------------------------------------------
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Load Multi-Printer list
      final rawList = prefs.getString(_prefPrintersListKey);
      if (rawList != null && rawList.trim().isNotEmpty) {
        try {
          final List<dynamic> decoded = jsonDecode(rawList);
          _printers = decoded.map((j) => PosPrinter.fromJson(j as Map<String, dynamic>)).toList();
        } catch (_) {}
      }

      // Legacy single printer restore
      final savedType = prefs.getString(_prefConnectionTypeKey);
      _connectionType = (savedType == 'WIFI' || savedType == 'CABLE')
          ? PrinterConnectionType.wifi
          : PrinterConnectionType.bluetooth;
      _paperSize = prefs.getString(_prefPaperSizeKey) ?? '80mm';
      final savedBtMac = prefs.getString(_prefBtMacKey);
      final savedBtName = prefs.getString(_prefBtNameKey);
      _wifiIp = prefs.getString(_prefWifiIpKey) ?? '192.168.1.100';
      _wifiPort = prefs.getInt(_prefWifiPortKey) ?? 9100;

      if (savedBtMac != null && savedBtName != null) {
        _selectedBtDevice = BluetoothInfo(name: savedBtName, macAdress: savedBtMac);
      }

      // If no printers in list, migrate legacy single printer if available
      if (_printers.isEmpty && (savedBtMac != null || savedType == 'WIFI')) {
        final legacyPrinter = PosPrinter(
          id: 'default_printer_1',
          name: _connectionType == PrinterConnectionType.bluetooth
              ? (savedBtName ?? 'Thermal Bluetooth')
              : 'Counter LAN Printer',
          role: PrinterRole.both,
          interfaceType: _connectionType == PrinterConnectionType.bluetooth
              ? PrinterInterfaceType.bluetooth
              : PrinterInterfaceType.lan,
          btMacAddress: savedBtMac,
          btDeviceName: savedBtName,
          lanIp: _wifiIp,
          lanPort: _wifiPort,
          paperSize: _paperSize,
          isEnabled: true,
        );
        _printers.add(legacyPrinter);
        await _savePrintersList();
      }

      // Check Bluetooth gently
      if (_selectedBtDevice != null) {
        try {
          final isBtOn = await PrintBluetoothThermal.bluetoothEnabled.timeout(const Duration(seconds: 2));
          if (isBtOn) {
            connectBluetooth(_selectedBtDevice!).timeout(const Duration(seconds: 3)).catchError((_) => false);
          }
        } catch (_) {}
      }

      _startStatusTimer();
      notifyListeners();
    } catch (e) {
      debugPrint('[PrinterService] Init error: $e');
    }
  }

  Future<void> _savePrintersList() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_printers.map((p) => p.toJson()).toList());
      await prefs.setString(_prefPrintersListKey, encoded);
    } catch (_) {}
  }

  void _startStatusTimer() {
    _statusCheckTimer?.cancel();
    _statusCheckTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (_selectedBtDevice != null && !_isBtScanning) {
        await checkBluetoothConnection();
      }
    });
  }

  @override
  void dispose() {
    _statusCheckTimer?.cancel();
    super.dispose();
  }

  // --------------------------------------------------------------------------
  // Multi-Printer Management Methods
  // --------------------------------------------------------------------------
  Future<void> addPrinter(PosPrinter printer) async {
    _printers.add(printer);
    await _savePrintersList();
    notifyListeners();
  }

  Future<void> updatePrinter(PosPrinter printer) async {
    final idx = _printers.indexWhere((p) => p.id == printer.id);
    if (idx >= 0) {
      _printers[idx] = printer;
      await _savePrintersList();
      notifyListeners();
    }
  }

  Future<void> deletePrinter(String id) async {
    _printers.removeWhere((p) => p.id == id);
    await _savePrintersList();
    notifyListeners();
  }

  Future<void> togglePrinter(String id, bool enabled) async {
    final idx = _printers.indexWhere((p) => p.id == id);
    if (idx >= 0) {
      _printers[idx] = _printers[idx].copyWith(isEnabled: enabled);
      await _savePrintersList();
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // Printing Execution Pipeline (Per Printer)
  // --------------------------------------------------------------------------
  Future<bool> printBytesToPrinter(PosPrinter printer, List<int> bytes) async {
    if (bytes.isEmpty || !printer.isEnabled) return false;

    switch (printer.interfaceType) {
      case PrinterInterfaceType.bluetooth:
        return await _printToBluetooth(printer, bytes);

      case PrinterInterfaceType.lan:
        return await _printToLan(printer, bytes);

      case PrinterInterfaceType.usb:
        // Attempt raw write or USB stream fallback
        try {
          return await PrintBluetoothThermal.writeBytes(bytes);
        } catch (_) {
          return false;
        }
    }
  }

  Future<bool> _printToBluetooth(PosPrinter printer, List<int> bytes) async {
    if (printer.btMacAddress == null || printer.btMacAddress!.isEmpty) {
      _errorMessage = 'Bluetooth address missing for "${printer.name}".';
      notifyListeners();
      return false;
    }

    try {
      final bool isBtOn = await PrintBluetoothThermal.bluetoothEnabled;
      if (!isBtOn) {
        _errorMessage = 'Bluetooth is OFF. Turn ON Bluetooth to print to "${printer.name}".';
        notifyListeners();
        return false;
      }

      // If not connected to this specific printer, connect now
      final isConn = await PrintBluetoothThermal.connectionStatus;
      if (!isConn || _selectedBtDevice?.macAdress != printer.btMacAddress) {
        await PrintBluetoothThermal.connect(macPrinterAddress: printer.btMacAddress!);
        _selectedBtDevice = BluetoothInfo(
          name: printer.btDeviceName ?? printer.name,
          macAdress: printer.btMacAddress!,
        );
        _isBtConnected = true;
      }

      return await PrintBluetoothThermal.writeBytes(bytes);
    } catch (e) {
      _errorMessage = 'Bluetooth print error on "${printer.name}": $e';
      notifyListeners();
      return false;
    }
  }

  Future<bool> _printToLan(PosPrinter printer, List<int> bytes) async {
    final ip = (printer.lanIp ?? '').trim();
    final port = printer.lanPort;

    if (ip.isEmpty) {
      _errorMessage = 'IP address missing for LAN printer "${printer.name}".';
      notifyListeners();
      return false;
    }

    Socket? socket;
    try {
      socket = await Socket.connect(ip, port, timeout: const Duration(seconds: 4));
      socket.add(bytes);
      await socket.flush();
      await socket.close();
      return true;
    } catch (e) {
      _errorMessage = 'LAN print failed on "${printer.name}" ($ip:$port): $e';
      notifyListeners();
      return false;
    } finally {
      socket?.destroy();
    }
  }

  // --------------------------------------------------------------------------
  // High-Level Automated KOT & Bill Dispatching
  // --------------------------------------------------------------------------

  /// Auto-sends Kitchen Order Ticket (KOT) to all assigned KOT printers!
  Future<bool> printKot(
    dynamic orderOrBill, {
    List<dynamic>? deltaItems,
    bool isRunningOrder = false,
  }) async {
    final targets = kotPrinters;
    if (targets.isEmpty) {
      debugPrint('[PrinterService] No KOT printer configured. Skipping auto KOT print.');
      return false;
    }

    String orderNum = '';
    String? tableName;
    String? orderType;
    List<dynamic> items = [];
    DateTime? time;
    String? notes;

    if (orderOrBill is OrderModel) {
      orderNum = orderOrBill.displayOrderNumber;
      tableName = orderOrBill.tableDisplay;
      orderType = orderOrBill.orderType.displayName;
      items = deltaItems ?? orderOrBill.items;
      time = orderOrBill.createdAt;
      notes = orderOrBill.deliveryNotes;
    } else if (orderOrBill is Bill) {
      orderNum = orderOrBill.displayBillNumber;
      tableName = orderOrBill.tableDisplay;
      orderType = orderOrBill.orderType;
      items = deltaItems ?? orderOrBill.items;
      time = orderOrBill.printedAt ?? orderOrBill.createdAt;
      notes = orderOrBill.deliveryNotes;
    } else if (deltaItems != null) {
      items = deltaItems;
    }

    if (items.isEmpty) {
      debugPrint('[PrinterService] No delta items to print for KOT.');
      return false;
    }

    bool anySuccess = false;
    for (final printer in targets) {
      // Filter items according to this printer's assigned shops
      final targetItems = items.where((it) => printer.handlesItem(it)).toList();
      if (targetItems.isEmpty) {
        debugPrint('[PrinterService] Skipping printer "${printer.name}": No items for assigned shops (${printer.assignedShopsSummary})');
        continue;
      }

      final bytes = EscPosBuilder.buildKotTicket(
        is58mm: printer.is58mm,
        orderNumber: orderNum,
        tableName: tableName,
        orderType: orderType,
        items: targetItems,
        timestamp: time,
        notes: notes,
        isRunningOrder: isRunningOrder,
        shopHeader: printer.isAllShops ? null : printer.assignedShopsSummary.toUpperCase(),
      );
      final ok = await printBytesToPrinter(printer, bytes);
      if (ok) anySuccess = true;
    }

    return anySuccess;
  }

  /// Auto-sends Kitchen Order Ticket Cancellation (Full order cancelled)
  Future<bool> printKotCancellation(OrderModel order, {String? reason}) async {
    final targets = kotPrinters;
    if (targets.isEmpty) {
      debugPrint('[PrinterService] No KOT printer configured. Skipping cancellation KOT print.');
      return false;
    }

    if (order.items.isEmpty) return false;

    bool anySuccess = false;
    for (final printer in targets) {
      final targetItems = order.items.where((it) => printer.handlesItem(it)).toList();
      if (targetItems.isEmpty) {
        debugPrint('[PrinterService] Skipping cancellation for "${printer.name}": No items for assigned shops (${printer.assignedShopsSummary})');
        continue;
      }

      final bytes = EscPosBuilder.buildKotCancellationTicket(
        is58mm: printer.is58mm,
        orderNumber: order.displayOrderNumber,
        tableName: order.tableDisplay,
        orderType: order.orderType.displayName,
        items: targetItems,
        timestamp: DateTime.now(),
        reason: reason,
        shopHeader: printer.isAllShops ? null : printer.assignedShopsSummary.toUpperCase(),
      );
      final ok = await printBytesToPrinter(printer, bytes);
      if (ok) anySuccess = true;
    }

    return anySuccess;
  }

  /// Auto-sends Kitchen Order Ticket for items reduced or removed from running order
  Future<bool> printKotItemCancellation(
    OrderModel order, {
    required List<dynamic> cancelledItems,
  }) async {
    final targets = kotPrinters;
    if (targets.isEmpty || cancelledItems.isEmpty) return false;

    bool anySuccess = false;
    for (final printer in targets) {
      final targetItems = cancelledItems.where((it) => printer.handlesItem(it)).toList();
      if (targetItems.isEmpty) {
        debugPrint('[PrinterService] Skipping item cancellation for "${printer.name}": No items for assigned shops (${printer.assignedShopsSummary})');
        continue;
      }

      final bytes = EscPosBuilder.buildKotItemCancellationTicket(
        is58mm: printer.is58mm,
        orderNumber: order.displayOrderNumber,
        tableName: order.tableDisplay,
        orderType: order.orderType.displayName,
        cancelledItems: targetItems,
        timestamp: DateTime.now(),
        shopHeader: printer.isAllShops ? null : printer.assignedShopsSummary.toUpperCase(),
      );
      final ok = await printBytesToPrinter(printer, bytes);
      if (ok) anySuccess = true;
    }

    return anySuccess;
  }

  /// Auto-sends Bill receipt to all assigned Bill printers!
  Future<bool> printBill(Bill bill, {String? restaurantName}) async {
    final targets = billPrinters;
    if (targets.isEmpty) {
      // Fallback: If no multi-printer assigned to bill, try legacy single printer
      final bytes = EscPosBuilder.buildBillTicket(
        bill,
        is58mm: is58mm,
        restaurantName: restaurantName,
      );
      return await printEscPosBytes(bytes);
    }

    bool anySuccess = false;
    for (final printer in targets) {
      final bytes = EscPosBuilder.buildBillTicket(
        bill,
        is58mm: printer.is58mm,
        restaurantName: restaurantName,
      );
      final ok = await printBytesToPrinter(printer, bytes);
      if (ok) anySuccess = true;
    }

    return anySuccess;
  }

  /// Print Diagnostic Test Slip for a specific printer
  Future<bool> printTestTicketForPrinter(PosPrinter printer) async {
    final bytes = EscPosBuilder.buildTestTicket(
      is58mm: printer.is58mm,
      printerName: printer.name,
      connectionType: '${printer.interfaceType.displayName} (${printer.role.displayName})',
    );
    return await printBytesToPrinter(printer, bytes);
  }

  // --------------------------------------------------------------------------
  // Legacy Methods & Backward Compatibility
  // --------------------------------------------------------------------------
  Future<bool> printEscPosBytes(List<int> bytes) async {
    if (bytes.isEmpty) return false;
    if (isBluetooth) {
      if (!_isBtConnected && _selectedBtDevice != null) {
        await connectBluetooth(_selectedBtDevice!);
      }
      if (!_isBtConnected) {
        _errorMessage = 'Bluetooth printer is disconnected. Please reconnect.';
        notifyListeners();
        return false;
      }
      try {
        return await PrintBluetoothThermal.writeBytes(bytes);
      } catch (e) {
        _errorMessage = 'Bluetooth ESC/POS Write error: $e';
        notifyListeners();
        return false;
      }
    } else if (isWifi) {
      return await printWifiBytes(bytes);
    }
    return false;
  }

  Future<bool> printWifiBytes(List<int> bytes) async {
    if (_wifiIp.trim().isEmpty) return false;
    Socket? socket;
    try {
      socket = await Socket.connect(_wifiIp.trim(), _wifiPort, timeout: const Duration(seconds: 4));
      socket.add(bytes);
      await socket.flush();
      await socket.close();
      _isWifiConnected = true;
      return true;
    } catch (e) {
      _isWifiConnected = false;
      _errorMessage = 'WiFi print failed: $e';
      notifyListeners();
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<bool> printTestReceipt() async {
    if (_printers.isNotEmpty) {
      final p = _printers.firstWhere((pr) => pr.isEnabled, orElse: () => _printers.first);
      return await printTestTicketForPrinter(p);
    }
    final devName = isBluetooth ? (_selectedBtDevice?.name ?? 'Thermal BT') : 'WiFi ($_wifiIp:$_wifiPort)';
    final bytes = EscPosBuilder.buildTestTicket(
      is58mm: is58mm,
      printerName: devName,
      connectionType: isBluetooth ? 'Bluetooth Thermal' : 'LAN / Network',
    );
    return await printEscPosBytes(bytes);
  }

  Future<void> setConnectionType(PrinterConnectionType type) async {
    if (_connectionType == type) return;
    _connectionType = type;
    notifyListeners();
  }

  Future<void> setPaperSize(String size) async {
    if (size != '58mm' && size != '80mm') return;
    _paperSize = size;
    notifyListeners();
  }

  Future<void> setWifiConfig(String ip, int port) async {
    _wifiIp = ip.trim();
    _wifiPort = port;
    notifyListeners();
    await testWifiConnection();
  }

  Future<bool> testWifiConnection({String? ip, int? port}) async {
    final targetIp = (ip ?? _wifiIp).trim();
    final targetPort = port ?? _wifiPort;
    if (targetIp.isEmpty) return false;

    Socket? socket;
    try {
      socket = await Socket.connect(targetIp, targetPort, timeout: const Duration(seconds: 3));
      _isWifiConnected = true;
      notifyListeners();
      return true;
    } catch (e) {
      _isWifiConnected = false;
      _errorMessage = 'Cannot reach printer at $targetIp:$targetPort.';
      notifyListeners();
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<void> scanLocalNetworkPrinters() async {
    if (_isWifiScanning) return;
    _isWifiScanning = true;
    _discoveredIps = [];
    notifyListeners();

    try {
      String? subnet;
      try {
        final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
        for (final interface in interfaces) {
          for (final addr in interface.addresses) {
            if (!addr.isLoopback &&
                (addr.address.startsWith('192.168.') ||
                 addr.address.startsWith('10.') ||
                 addr.address.startsWith('172.'))) {
              final parts = addr.address.split('.');
              if (parts.length == 4) {
                subnet = '${parts[0]}.${parts[1]}.${parts[2]}';
                break;
              }
            }
          }
          if (subnet != null) break;
        }
      } catch (_) {}

      subnet ??= '192.168.1';
      final candidateHosts = [100, 199, 200, 201, 101, 102, 50, 80, 2, 254];
      final List<Future> checks = [];

      for (final host in candidateHosts) {
        final testIp = '$subnet.$host';
        checks.add(() async {
          try {
            final s = await Socket.connect(testIp, _wifiPort, timeout: const Duration(milliseconds: 700));
            await s.close();
            s.destroy();
            if (!_discoveredIps.contains(testIp)) {
              _discoveredIps.add(testIp);
              notifyListeners();
            }
          } catch (_) {}
        }());
      }

      await Future.wait(checks);
      if (_discoveredIps.isNotEmpty && !_discoveredIps.contains(_wifiIp)) {
        _wifiIp = _discoveredIps.first;
      }
    } catch (_) {
    } finally {
      _isWifiScanning = false;
      notifyListeners();
    }
  }

  Future<List<BluetoothInfo>> scanBluetoothPrinters() async {
    if (_isBtScanning) return _availableBtDevices;
    _isBtScanning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      if (Platform.isAndroid) {
        try {
          final statuses = await [
            Permission.bluetoothConnect,
            Permission.bluetoothScan,
            Permission.locationWhenInUse,
          ].request();
          if (statuses[Permission.bluetoothConnect]?.isDenied == true ||
              statuses[Permission.bluetoothConnect]?.isPermanentlyDenied == true) {
            _errorMessage = 'Bluetooth permission ("Nearby devices") is required to discover paired printers. Please enable it in Settings.';
          }
        } catch (_) {}
      }

      final bool isBtOn = await PrintBluetoothThermal.bluetoothEnabled.timeout(
        const Duration(seconds: 4),
        onTimeout: () => false,
      );
      if (!isBtOn && !Platform.isWindows) {
        _isBtConnected = false;
        _isBtScanning = false;
        notifyListeners();
        return [];
      }

      final List<BluetoothInfo> list = await PrintBluetoothThermal.pairedBluetooths.timeout(
        const Duration(seconds: 10),
        onTimeout: () => <BluetoothInfo>[],
      );

      // Windows or fallback: if on Windows or list is empty, also discover system printers via printing package
      if (Platform.isWindows || list.isEmpty) {
        try {
          final sysPrinters = await sys_print.Printing.listPrinters();
          for (final sp in sysPrinters) {
            if (!list.any((d) => d.macAdress == sp.url || d.name == sp.name)) {
              list.add(BluetoothInfo(
                name: sp.name,
                macAdress: sp.url.isNotEmpty ? sp.url : sp.name,
              ));
            }
          }
        } catch (_) {}
      }

      _availableBtDevices = list;
    } catch (e) {
      _errorMessage = 'Error scanning Bluetooth printers: $e';
    } finally {
      _isBtScanning = false;
      notifyListeners();
    }

    return _availableBtDevices;
  }

  Future<bool> connectBluetooth(BluetoothInfo device) async {
    _selectedBtDevice = device;
    notifyListeners();

    try {
      final bool isAlreadyConnected = await PrintBluetoothThermal.connectionStatus;
      if (isAlreadyConnected) {
        try {
          await PrintBluetoothThermal.disconnect;
          await Future.delayed(const Duration(milliseconds: 200));
        } catch (_) {}
      }

      final bool result = await PrintBluetoothThermal.connect(
        macPrinterAddress: device.macAdress,
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () => false,
      );

      _isBtConnected = result;
    } catch (e) {
      _isBtConnected = false;
    }

    notifyListeners();
    return _isBtConnected;
  }

  Future<void> disconnectBluetooth() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {}
    _isBtConnected = false;
    notifyListeners();
  }

  Future<bool> checkBluetoothConnection() async {
    try {
      final bool status = await PrintBluetoothThermal.connectionStatus;
      if (_isBtConnected != status) {
        _isBtConnected = status;
        notifyListeners();
      }
      return status;
    } catch (_) {
      return false;
    }
  }
}
