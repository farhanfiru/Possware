import 'package:flutter/material.dart';
import '../../core/services/printer_service.dart';
import '../../core/theme/app_theme.dart';

class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final PrinterService _printerService = PrinterService();
  late final TextEditingController _ipController;
  late final TextEditingController _portController;
  bool _isTesting = false;
  bool _isTestingWifi = false;

  @override
  void initState() {
    super.initState();
    _ipController = TextEditingController(text: _printerService.wifiIp);
    _portController = TextEditingController(text: _printerService.wifiPort.toString());
    _printerService.addListener(_onServiceUpdate);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_printerService.isBluetooth) {
        if (_printerService.availableBtDevices.isEmpty && !_printerService.isBtScanning) {
          _printerService.scanBluetoothPrinters();
        }
      } else {
        if (!_printerService.isWifiConnected) {
          _printerService.testWifiConnection();
        }
      }
    });
  }

  @override
  void dispose() {
    _ipController.dispose();
    _portController.dispose();
    _printerService.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (mounted) {
      if (_ipController.text != _printerService.wifiIp && !_isTestingWifi) {
        _ipController.text = _printerService.wifiIp;
      }
      if (_portController.text != _printerService.wifiPort.toString() && !_isTestingWifi) {
        _portController.text = _printerService.wifiPort.toString();
      }
      setState(() {});
    }
  }

  Future<void> _handleTestPrint() async {
    setState(() => _isTesting = true);
    final success = await _printerService.printTestReceipt();
    if (mounted) {
      setState(() => _isTesting = false);
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          dismissDirection: DismissDirection.horizontal,
          showCloseIcon: true,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          content: Text(
            success
                ? (_printerService.isBluetooth
                    ? 'Test slip sent directly to Bluetooth thermal printer!'
                    : 'Test slip sent directly to WiFi printer (${_printerService.wifiIp})!')
                : (_printerService.errorMessage ?? 'Test print failed or dialogue cancelled.'),
          ),
          backgroundColor: success ? AppTheme.cashGreen : AppTheme.primary,
          duration: const Duration(milliseconds: 2200),
        ),
      );
    }
  }

  Future<void> _handleTestWifi() async {
    setState(() => _isTestingWifi = true);
    final targetIp = _ipController.text.trim();
    final targetPort = int.tryParse(_portController.text.trim()) ?? 9100;

    await _printerService.setWifiConfig(targetIp, targetPort);
    final ok = await _printerService.testWifiConnection(ip: targetIp, port: targetPort);

    if (mounted) {
      setState(() => _isTestingWifi = false);
      final messenger = ScaffoldMessenger.of(context);
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          dismissDirection: DismissDirection.horizontal,
          showCloseIcon: true,
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          content: Text(
            ok
                ? '✓ Success! Connected to WiFi printer at $targetIp:$targetPort.'
                : (_printerService.errorMessage ?? 'Failed to reach printer at $targetIp:$targetPort.'),
          ),
          backgroundColor: ok ? AppTheme.cashGreen : Colors.red.shade700,
          duration: const Duration(milliseconds: 2200),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isBluetooth = _printerService.isBluetooth;
    final is58mm = _printerService.is58mm;
    final isScanning = _printerService.isScanning;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
          tooltip: 'Back to Home',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Printer & Thermal Setup',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w800,
            color: AppTheme.textPrimary,
          ),
        ),
        actions: [
          IconButton(
            icon: isScanning
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary),
                  )
                : const Icon(Icons.refresh_rounded, color: AppTheme.textPrimary),
            tooltip: 'Rescan Printers',
            onPressed: isScanning
                ? null
                : () {
                    if (isBluetooth) {
                      _printerService.scanBluetoothPrinters();
                    } else {
                      _printerService.scanLocalNetworkPrinters();
                    }
                  },
          ),
          const SizedBox(width: 8),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(color: AppTheme.surfaceBorder, height: 1),
        ),
      ),
      body: SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Error banner if any
                if (_printerService.errorMessage != null) ...[
                  Container(
                    margin: const EdgeInsets.only(bottom: 16),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.amber.shade50,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.amber.shade300, width: 0.9),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.info_outline_rounded, color: Colors.amber.shade900, size: 20),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _printerService.errorMessage!,
                            style: TextStyle(fontSize: 12, color: Colors.amber.shade900, fontWeight: FontWeight.w500),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],

                // Section 1: Choose Printer Connection Mode (Bluetooth vs WiFi)
                _buildSectionHeader(
                  title: '1. Printer Connection Interface',
                  subtitle: 'Select Bluetooth for direct device pairing, or WiFi if printer is cabled to your Wi-Fi router.',
                  icon: Icons.settings_input_composite_rounded,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildChoiceCard(
                        title: 'Bluetooth Thermal',
                        subtitle: 'Direct Wireless BT\n(ESC/POS Hardware)',
                        icon: Icons.bluetooth_rounded,
                        isSelected: isBluetooth,
                        onTap: () => _printerService.setConnectionType(PrinterConnectionType.bluetooth),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildChoiceCard(
                        title: 'WiFi / Ethernet',
                        subtitle: 'Router / Modem Cable\n(Direct ESC/POS • Port 9100)',
                        icon: Icons.wifi_rounded,
                        isSelected: !isBluetooth,
                        onTap: () => _printerService.setConnectionType(PrinterConnectionType.wifi),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 24),

                // Section 2: Choose Paper Width (58mm vs 80mm)
                _buildSectionHeader(
                  title: '2. Paper Roll Width',
                  subtitle: 'Select the thermal paper roll width installed in your printer.',
                  icon: Icons.aspect_ratio_rounded,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _buildChoiceCard(
                        title: '58 mm',
                        subtitle: '2-inch Compact Thermal\n(32 Columns / Mini Slip)',
                        icon: Icons.receipt_rounded,
                        isSelected: is58mm,
                        onTap: () => _printerService.setPaperSize('58mm'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildChoiceCard(
                        title: '80 mm',
                        subtitle: '3-inch Standard POS\n(48 Columns / Full Counter Slip)',
                        icon: Icons.receipt_long_rounded,
                        isSelected: !is58mm,
                        onTap: () => _printerService.setPaperSize('80mm'),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 24),

                // Section 3: Device Discovery & Connection
                if (isBluetooth) ...[
                  _buildBluetoothDevicesSection(context),
                ] else ...[
                  _buildWifiDevicesSection(context),
                ],

                const SizedBox(height: 24),

                // Section 4: ESC/POS Test Slip & Troubleshooting
                _buildTestPrintSection(context),

                const SizedBox(height: 30),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Bluetooth Devices Section
  // --------------------------------------------------------------------------
  Widget _buildBluetoothDevicesSection(BuildContext context) {
    final devices = _printerService.availableBtDevices;
    final selected = _printerService.selectedBtDevice;
    final isConnected = _printerService.isBtConnected;
    final isScanning = _printerService.isBtScanning;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: '3. Paired Bluetooth Thermal Printers',
          subtitle: 'Pair your Bluetooth thermal printer in Android Settings first, then connect here.',
          icon: Icons.bluetooth_searching_rounded,
          trailing: TextButton.icon(
            onPressed: isScanning ? null : () => _printerService.scanBluetoothPrinters(),
            icon: const Icon(Icons.refresh_rounded, size: 16, color: AppTheme.primary),
            label: Text(
              isScanning ? 'Scanning...' : 'Scan Paired',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppTheme.primary),
            ),
          ),
        ),
        const SizedBox(height: 10),

        Container(
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
          ),
          child: Column(
            children: [
              if (isScanning && devices.isEmpty) ...[
                const Padding(
                  padding: EdgeInsets.all(28.0),
                  child: Center(
                    child: Column(
                      children: [
                        CircularProgressIndicator(color: AppTheme.primary),
                        SizedBox(height: 12),
                        Text(
                          'Searching for paired Bluetooth devices...',
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else if (devices.isEmpty) ...[
                Padding(
                  padding: const EdgeInsets.all(24.0),
                  child: Center(
                    child: Column(
                      children: [
                        const Icon(Icons.bluetooth_disabled_rounded, size: 32, color: AppTheme.primary),
                        const SizedBox(height: 12),
                        const Text(
                          'No Paired Bluetooth Printers Found',
                          style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          'Please turn ON your printer and pair it in Android Bluetooth Settings first.',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                        ),
                        const SizedBox(height: 14),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => _printerService.scanBluetoothPrinters(),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Refresh List', style: TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else ...[
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: devices.length,
                  separatorBuilder: (_, __) => const Divider(height: 1, color: AppTheme.surfaceBorder),
                  itemBuilder: (context, index) {
                    final dev = devices[index];
                    final isThisSelected = selected != null && selected.macAdress == dev.macAdress;
                    final isThisConnected = isThisSelected && isConnected;

                    return ListTile(
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                      leading: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: isThisConnected
                              ? AppTheme.cashGreenBg
                              : (isThisSelected ? AppTheme.primaryLight : const Color(0xFFF1F5F9)),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.print_rounded,
                          color: isThisConnected
                              ? AppTheme.cashGreen
                              : (isThisSelected ? AppTheme.primary : AppTheme.textSecondary),
                          size: 20,
                        ),
                      ),
                      title: Row(
                        children: [
                          Expanded(
                            child: Text(
                              dev.name.isEmpty ? 'Unknown Printer' : dev.name,
                              style: TextStyle(
                                fontWeight: isThisSelected ? FontWeight.w800 : FontWeight.w600,
                                fontSize: 14,
                                color: isThisConnected ? AppTheme.cashGreen : AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          if (isThisConnected)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: AppTheme.cashGreenBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: AppTheme.cashGreen, width: 0.8),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.check_circle_rounded, size: 12, color: AppTheme.cashGreen),
                                  SizedBox(width: 4),
                                  Text(
                                    'Connected',
                                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: AppTheme.cashGreen),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      subtitle: Text(
                        'MAC: ${dev.macAdress}',
                        style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                      ),
                      trailing: isThisConnected
                          ? OutlinedButton(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: Colors.red.shade700,
                                side: BorderSide(color: Colors.red.shade300, width: 0.8),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _printerService.disconnectBluetooth(),
                              child: const Text('Disconnect', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            )
                          : ElevatedButton(
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppTheme.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                                visualDensity: VisualDensity.compact,
                              ),
                              onPressed: () => _printerService.connectBluetooth(dev),
                              child: const Text('Connect', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                            ),
                    );
                  },
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // WiFi / Ethernet Network Devices Section
  // --------------------------------------------------------------------------
  Widget _buildWifiDevicesSection(BuildContext context) {
    final isConnected = _printerService.isWifiConnected;
    final isScanning = _printerService.isWifiScanning;
    final discoveredIps = _printerService.discoveredIps;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionHeader(
          title: '3. WiFi / Ethernet Network Thermal Printer',
          subtitle: 'Connect your thermal printer to your Wi-Fi router with an Ethernet cable, and enter its IP address below.',
          icon: Icons.router_rounded,
          trailing: TextButton.icon(
            onPressed: isScanning ? null : () => _printerService.scanLocalNetworkPrinters(),
            icon: isScanning
                ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.primary))
                : const Icon(Icons.radar_rounded, size: 16, color: AppTheme.primary),
            label: Text(
              isScanning ? 'Detecting...' : 'Detect Printers',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppTheme.primary),
            ),
          ),
        ),
        const SizedBox(height: 10),

        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppTheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Connection Status Indicator Badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: isConnected ? const Color(0xFFF0FDF4) : const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isConnected ? const Color(0xFF86EFAC) : const Color(0xFFFDE68A),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      isConnected ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                      size: 18,
                      color: isConnected ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isConnected
                            ? 'Printer Reachable at ${_printerService.wifiIp}:${_printerService.wifiPort}'
                            : 'Untested or Offline • Enter IP address & tap "Test Connection"',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: isConnected ? const Color(0xFF16A34A) : const Color(0xFFD97706),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // IP & Port Input Fields
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    flex: 3,
                    child: TextField(
                      controller: _ipController,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        labelText: 'Printer IP Address',
                        hintText: 'e.g. 192.168.1.100',
                        prefixIcon: const Icon(Icons.lan_rounded, size: 20),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 1,
                    child: TextField(
                      controller: _portController,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: 'Port',
                        hintText: '9100',
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                      ),
                    ),
                  ),
                ],
              ),

              const SizedBox(height: 12),

              // Action Buttons: Test Connection & Save
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      ),
                      onPressed: _isTestingWifi ? null : _handleTestWifi,
                      icon: _isTestingWifi
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.network_check_rounded, size: 18),
                      label: Text(
                        _isTestingWifi ? 'Connecting...' : 'Test & Save Connection',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ),
                ],
              ),

              // Discovered Printers List (if any)
              if (discoveredIps.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'Detected Network Printers:',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: discoveredIps.map((ip) {
                    final isCurrent = _ipController.text.trim() == ip;
                    return ActionChip(
                      avatar: Icon(Icons.print_rounded, size: 14, color: isCurrent ? Colors.white : AppTheme.primary),
                      label: Text(ip, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: isCurrent ? Colors.white : AppTheme.textPrimary)),
                      backgroundColor: isCurrent ? AppTheme.primary : AppTheme.primaryLight,
                      onPressed: () {
                        setState(() => _ipController.text = ip);
                        _handleTestWifi();
                      },
                    );
                  }).toList(),
                ),
              ],

              const SizedBox(height: 14),

              // Quick IP Presets
              const Text(
                'Common Default IP Presets:',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: AppTheme.textSecondary),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: ['192.168.1.100', '192.168.1.199', '192.168.1.200', '192.168.0.100', '192.168.0.199'].map((preset) {
                  return InkWell(
                    onTap: () {
                      setState(() => _ipController.text = preset);
                      _handleTestWifi();
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: const Color(0xFFE2E8F0)),
                      ),
                      child: Text(
                        preset,
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                      ),
                    ),
                  );
                }).toList(),
              ),

              const SizedBox(height: 16),

              // Educational Helper Box
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFE2E8F0)),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.lightbulb_outline_rounded, size: 18, color: Color(0xFF2563EB)),
                    SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'How to find your printer’s IP address:',
                            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold, color: Color(0xFF1E293B)),
                          ),
                          SizedBox(height: 3),
                          Text(
                            '1. Turn OFF the thermal printer.\n'
                            '2. Press and hold the FEED button.\n'
                            '3. Turn ON the power switch while holding FEED for 3 seconds, then release.\n'
                            '4. The printer will print a Self-Test receipt showing its exact IP address!',
                            style: TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.35),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // ESC/POS Test Slip Section
  // --------------------------------------------------------------------------
  Widget _buildTestPrintSection(BuildContext context) {
    final isBluetooth = _printerService.isBluetooth;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppTheme.surfaceBorder, width: 0.9),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: const BoxDecoration(
                  color: AppTheme.primaryLight,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.receipt_long_rounded, color: AppTheme.primary, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'ESC/POS Thermal Test Slip',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      isBluetooth
                          ? 'Prints directly to thermal roll using ESC/POS Bluetooth commands.'
                          : 'Prints directly to thermal roll over WiFi / Ethernet (Port 9100).',
                      style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppTheme.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: _isTesting ? null : _handleTestPrint,
              icon: _isTesting
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.print_rounded, size: 18),
              label: Text(
                _isTesting ? 'Sending ESC/POS Bytes...' : 'Print Test Diagnostic Slip',
                style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // UI Helpers
  // --------------------------------------------------------------------------
  Widget _buildSectionHeader({
    required String title,
    required String subtitle,
    required IconData icon,
    Widget? trailing,
  }) {
    return Row(
      children: [
        Icon(icon, size: 18, color: AppTheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
              ),
            ],
          ),
        ),
        if (trailing != null) trailing,
      ],
    );
  }

  Widget _buildChoiceCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: isSelected ? AppTheme.primaryLight : AppTheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? AppTheme.primary : AppTheme.surfaceBorder,
              width: isSelected ? 1.8 : 0.9,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                icon,
                color: isSelected ? AppTheme.primary : AppTheme.textSecondary,
                size: 24,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          title,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: isSelected ? AppTheme.primary : AppTheme.textPrimary,
                          ),
                        ),
                        const Spacer(),
                        if (isSelected)
                          const Icon(Icons.check_circle_rounded, size: 16, color: AppTheme.primary),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 10.5,
                        color: isSelected ? AppTheme.primary.withAlpha(200) : AppTheme.textSecondary,
                        height: 1.25,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
