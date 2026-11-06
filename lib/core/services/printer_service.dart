import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:pdf/pdf.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../data/models/bill.dart';
import '../utils/esc_pos_builder.dart';

enum PrinterConnectionType { bluetooth, wifi }

class PrinterService extends ChangeNotifier {
  static final PrinterService _instance = PrinterService._internal();
  factory PrinterService() => _instance;
  PrinterService._internal();

  static const String _prefConnectionTypeKey = 'cfc_printer_connection_type';
  static const String _prefPaperSizeKey = 'cfc_printer_paper_size';
  static const String _prefBtMacKey = 'cfc_printer_bt_mac';
  static const String _prefBtNameKey = 'cfc_printer_bt_name';
  static const String _prefWifiIpKey = 'cfc_printer_wifi_ip';
  static const String _prefWifiPortKey = 'cfc_printer_wifi_port';

  // Config
  PrinterConnectionType _connectionType = PrinterConnectionType.bluetooth;
  String _paperSize = '80mm'; // '58mm' or '80mm'

  // Bluetooth State
  BluetoothInfo? _selectedBtDevice;
  List<BluetoothInfo> _availableBtDevices = [];
  bool _isBtConnected = false;
  bool _isBtScanning = false;

  // WiFi / Network State
  String _wifiIp = '192.168.1.100';
  int _wifiPort = 9100;
  bool _isWifiConnected = false;
  bool _isWifiScanning = false;
  List<String> _discoveredIps = [];

  // General State
  String? _errorMessage;
  Timer? _statusCheckTimer;

  // Getters
  PrinterConnectionType get connectionType => _connectionType;
  bool get isBluetooth => _connectionType == PrinterConnectionType.bluetooth;
  bool get isWifi => _connectionType == PrinterConnectionType.wifi;
  bool get isCable => isWifi; // Backwards compatibility alias

  String get paperSize => _paperSize;
  bool get is58mm => _paperSize == '58mm';
  bool get is80mm => _paperSize == '80mm';

  // Bluetooth getters
  BluetoothInfo? get selectedBtDevice => _selectedBtDevice;
  List<BluetoothInfo> get availableBtDevices => _availableBtDevices;
  bool get isBtConnected => _isBtConnected;
  bool get isBtScanning => _isBtScanning;

  // WiFi getters
  String get wifiIp => _wifiIp;
  int get wifiPort => _wifiPort;
  bool get isWifiConnected => _isWifiConnected;
  bool get isWifiScanning => _isWifiScanning;
  List<String> get discoveredIps => _discoveredIps;

  bool get isScanning => isBluetooth ? _isBtScanning : _isWifiScanning;

  String? get errorMessage => _errorMessage;
  PdfPageFormat get pageFormat => is58mm ? PdfPageFormat.roll57 : PdfPageFormat.roll80;

  /// High-level human readable status label for Home Screen Header
  String get statusTitle {
    if (isBluetooth) {
      if (_isBtConnected) {
        final name = _selectedBtDevice?.name ?? 'Thermal POS';
        return 'BT: $name ($_paperSize)';
      } else {
        return _selectedBtDevice != null ? 'BT: Reconnect' : 'BT: No Printer';
      }
    } else {
      return _isWifiConnected ? 'WiFi: $_wifiIp:$_wifiPort' : 'WiFi: $_wifiIp';
    }
  }

  bool get isReadyToPrint {
    if (isBluetooth) {
      return _isBtConnected;
    } else {
      return _wifiIp.trim().isNotEmpty;
    }
  }

  // --------------------------------------------------------------------------
  // Initialization
  // --------------------------------------------------------------------------
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedType = prefs.getString(_prefConnectionTypeKey);
      if (savedType == 'WIFI' || savedType == 'CABLE') {
        _connectionType = PrinterConnectionType.wifi;
      } else {
        _connectionType = PrinterConnectionType.bluetooth;
      }

      _paperSize = prefs.getString(_prefPaperSizeKey) ?? '80mm';
      final savedBtMac = prefs.getString(_prefBtMacKey);
      final savedBtName = prefs.getString(_prefBtNameKey);
      _wifiIp = prefs.getString(_prefWifiIpKey) ?? '192.168.1.100';
      _wifiPort = prefs.getInt(_prefWifiPortKey) ?? 9100;

      // Restore saved Bluetooth device info
      if (savedBtMac != null && savedBtName != null) {
        _selectedBtDevice = BluetoothInfo(name: savedBtName, macAdress: savedBtMac);
      }

      // Initialize Bluetooth gently without blocking cold startup
      if (isBluetooth && _selectedBtDevice != null) {
        try {
          final isBtOn = await PrintBluetoothThermal.bluetoothEnabled.timeout(const Duration(seconds: 2));
          if (isBtOn) {
            connectBluetooth(_selectedBtDevice!).timeout(const Duration(seconds: 3)).catchError((_) => false);
          }
        } catch (_) {}
      } else if (isWifi && _wifiIp.trim().isNotEmpty) {
        testWifiConnection().timeout(const Duration(seconds: 3)).catchError((_) => false);
      }

      // Start periodic status check for Bluetooth connection
      _startStatusTimer();
      notifyListeners();
    } catch (e) {
      debugPrint('[PrinterService] Init error: $e');
    }
  }

  void _startStatusTimer() {
    _statusCheckTimer?.cancel();
    _statusCheckTimer = Timer.periodic(const Duration(seconds: 15), (_) async {
      if (isBluetooth && _selectedBtDevice != null && !_isBtScanning) {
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
  // Connection Type & Paper Size Switchers
  // --------------------------------------------------------------------------
  Future<void> setConnectionType(PrinterConnectionType type) async {
    if (_connectionType == type) return;
    _connectionType = type;
    _errorMessage = null;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefConnectionTypeKey, type == PrinterConnectionType.bluetooth ? 'BLUETOOTH' : 'WIFI');
    } catch (_) {}

    if (type == PrinterConnectionType.bluetooth) {
      await scanBluetoothPrinters();
      if (_selectedBtDevice != null && !_isBtConnected) {
        await connectBluetooth(_selectedBtDevice!);
      }
    } else {
      await testWifiConnection();
    }
  }

  Future<void> setPaperSize(String size) async {
    if (size != '58mm' && size != '80mm') return;
    _paperSize = size;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefPaperSizeKey, size);
    } catch (_) {}
  }

  // --------------------------------------------------------------------------
  // WiFi / Network Management
  // --------------------------------------------------------------------------
  Future<void> setWifiConfig(String ip, int port) async {
    _wifiIp = ip.trim();
    _wifiPort = port;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefWifiIpKey, _wifiIp);
      await prefs.setInt(_prefWifiPortKey, _wifiPort);
    } catch (_) {}
    await testWifiConnection();
  }

  Future<bool> testWifiConnection({String? ip, int? port}) async {
    final targetIp = (ip ?? _wifiIp).trim();
    final targetPort = port ?? _wifiPort;
    if (targetIp.isEmpty) {
      _errorMessage = 'Please enter a valid IP address.';
      _isWifiConnected = false;
      notifyListeners();
      return false;
    }

    Socket? socket;
    try {
      socket = await Socket.connect(targetIp, targetPort, timeout: const Duration(seconds: 3));
      _isWifiConnected = true;
      _errorMessage = null;
      notifyListeners();
      return true;
    } catch (e) {
      _isWifiConnected = false;
      _errorMessage = 'Cannot reach printer at $targetIp:$targetPort. Ensure printer is turned on and connected to the router.';
      notifyListeners();
      return false;
    } finally {
      socket?.destroy();
    }
  }

  Future<bool> printWifiBytes(List<int> bytes) async {
    if (_wifiIp.trim().isEmpty) {
      _errorMessage = 'Printer IP address is not configured.';
      notifyListeners();
      return false;
    }

    Socket? socket;
    try {
      socket = await Socket.connect(_wifiIp.trim(), _wifiPort, timeout: const Duration(seconds: 4));
      socket.add(bytes);
      await socket.flush();
      await socket.close();
      _isWifiConnected = true;
      _errorMessage = null;
      return true;
    } catch (e) {
      _isWifiConnected = false;
      _errorMessage = 'WiFi print failed: $e. Check IP $_wifiIp:$_wifiPort and router connection.';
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
    _errorMessage = null;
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

      // Scan common POS thermal printer IPs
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

  // --------------------------------------------------------------------------
  // Bluetooth Management
  // --------------------------------------------------------------------------
  Future<List<BluetoothInfo>> scanBluetoothPrinters() async {
    if (_isBtScanning) return _availableBtDevices;
    _isBtScanning = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final bool isBtOn = await PrintBluetoothThermal.bluetoothEnabled.timeout(
        const Duration(seconds: 3),
        onTimeout: () => false,
      );
      if (!isBtOn) {
        _errorMessage = 'Bluetooth is currently turned OFF. Please enable Bluetooth in tablet settings.';
        _isBtConnected = false;
        _isBtScanning = false;
        notifyListeners();
        return [];
      }

      final List<BluetoothInfo> list = await PrintBluetoothThermal.pairedBluetooths.timeout(
        const Duration(seconds: 4),
        onTimeout: () => <BluetoothInfo>[],
      );
      _availableBtDevices = list;

      if (_selectedBtDevice != null) {
        final stillExists = list.any((d) => d.macAdress == _selectedBtDevice!.macAdress);
        if (!stillExists && list.isNotEmpty) {
          _selectedBtDevice = list.first;
        }
      } else if (list.isNotEmpty) {
        _selectedBtDevice = list.first;
      }

      try {
        final bool status = await PrintBluetoothThermal.connectionStatus;
        if (_isBtConnected != status) {
          _isBtConnected = status;
        }
      } catch (_) {}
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
    _errorMessage = null;
    notifyListeners();

    try {
      final bool isBtOn = await PrintBluetoothThermal.bluetoothEnabled;
      if (!isBtOn) {
        _errorMessage = 'Bluetooth is OFF. Please enable Bluetooth first.';
        _isBtConnected = false;
        notifyListeners();
        return false;
      }

      final bool isAlreadyConnected = await PrintBluetoothThermal.connectionStatus;
      if (isAlreadyConnected) {
        try {
          await PrintBluetoothThermal.disconnect;
          await Future.delayed(const Duration(milliseconds: 250));
        } catch (_) {}
      }

      final bool result = await PrintBluetoothThermal.connect(
        macPrinterAddress: device.macAdress,
      ).timeout(
        const Duration(seconds: 6),
        onTimeout: () => false,
      );

      _isBtConnected = result;

      if (result) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_prefBtMacKey, device.macAdress);
        await prefs.setString(_prefBtNameKey, device.name);
        _errorMessage = null;
      } else {
        _errorMessage = 'Failed to connect to "${device.name}". Ensure printer is ON and close enough.';
      }
    } catch (e) {
      _isBtConnected = false;
      _errorMessage = 'Connection error: $e';
    }

    notifyListeners();
    return _isBtConnected;
  }

  Future<void> disconnectBluetooth() async {
    try {
      await PrintBluetoothThermal.disconnect;
    } catch (_) {}
    _isBtConnected = false;
    _errorMessage = null;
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

  // --------------------------------------------------------------------------
  // ESC/POS Direct Thermal Printing Pipeline (Bluetooth + WiFi)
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
        final bool success = await PrintBluetoothThermal.writeBytes(bytes);
        return success;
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

  /// Print Test Slip (ESC/POS over Bluetooth or WiFi)
  Future<bool> printTestReceipt() async {
    if (isBluetooth) {
      if (_selectedBtDevice == null && _availableBtDevices.isNotEmpty) {
        _selectedBtDevice = _availableBtDevices.first;
      }
      final devName = _selectedBtDevice?.name ?? 'Thermal Bluetooth Printer';
      final bytes = EscPosBuilder.buildTestTicket(
        is58mm: is58mm,
        printerName: devName,
        connectionType: 'Bluetooth Thermal (ESC/POS)',
      );
      return await printEscPosBytes(bytes);
    } else {
      final devName = 'WiFi Thermal Printer ($_wifiIp:$_wifiPort)';
      final bytes = EscPosBuilder.buildTestTicket(
        is58mm: is58mm,
        printerName: devName,
        connectionType: 'WiFi / Ethernet Network (Port $_wifiPort)',
      );
      return await printEscPosBytes(bytes);
    }
  }

  /// High level Bill Print:
  /// Uses ESC/POS stream directly to thermal printer (Bluetooth or WiFi)
  Future<bool> printBill(Bill bill, {String restaurantName = 'CFC FOOD COURT'}) async {
    final bytes = EscPosBuilder.buildBillTicket(
      bill,
      is58mm: is58mm,
      restaurantName: restaurantName,
    );
    return await printEscPosBytes(bytes);
  }
}
