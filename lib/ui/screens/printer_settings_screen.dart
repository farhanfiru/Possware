import 'dart:io';
import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:provider/provider.dart';
import '../../core/services/printer_service.dart';
import '../../core/services/whatsapp_settings_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/pos_printer.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';
import 'whatsapp_settings_screen.dart';

class PrinterSettingsScreen extends StatefulWidget {
  const PrinterSettingsScreen({super.key});

  @override
  State<PrinterSettingsScreen> createState() => _PrinterSettingsScreenState();
}

class _PrinterSettingsScreenState extends State<PrinterSettingsScreen> {
  final PrinterService _printerService = PrinterService();
  String? _testingPrinterId;

  @override
  void initState() {
    super.initState();
    _printerService.addListener(_onServiceUpdate);
    // Scan bluetooth devices in background so they are ready for the Add Printer dialog
    _printerService.scanBluetoothPrinters();
  }

  @override
  void dispose() {
    _printerService.removeListener(_onServiceUpdate);
    super.dispose();
  }

  void _onServiceUpdate() {
    if (mounted) setState(() {});
  }

  Future<void> _handleTestPrint(PosPrinter printer) async {
    setState(() => _testingPrinterId = printer.id);
    final success = await _printerService.printTestTicketForPrinter(printer);
    if (mounted) {
      setState(() => _testingPrinterId = null);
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
                ? '✓ Test ticket successfully sent to "${printer.name}"!'
                : (_printerService.errorMessage ?? 'Failed to print test ticket. Check connection.'),
          ),
          backgroundColor: success ? AppTheme.cashGreen : const Color(0xFFDC2626),
          duration: const Duration(milliseconds: 2500),
        ),
      );
    }
  }

  InputDecoration _printerInputDecoration({
    String? hintText,
    Widget? prefixIcon,
  }) {
    const border = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide(color: Color(0xFFCBD5E1), width: 1.0),
    );
    const focusedBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide(color: AppTheme.primary, width: 1.6),
    );
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
      prefixIcon: prefixIcon,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: focusedBorder,
    );
  }

  Widget _buildSelectChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    Widget? avatar,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.primary : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isSelected ? AppTheme.primary : const Color(0xFFCBD5E1),
            width: 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (avatar != null) ...[
              avatar,
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                color: isSelected ? Colors.white : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddOrEditPrinterDialog([PosPrinter? existing]) {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final ipCtrl = TextEditingController(text: existing?.lanIp ?? '192.168.1.100');
    final portCtrl = TextEditingController(text: (existing?.lanPort ?? 9100).toString());

    PrinterRole selectedRole = existing?.role ?? PrinterRole.kot;
    PrinterInterfaceType selectedInterface = existing?.interfaceType ?? PrinterInterfaceType.lan;
    String selectedPaper = existing?.paperSize ?? '80mm';

    final Set<String> selectedShops = Set<String>.from(existing?.assignedShops ?? const ['ALL']);
    if (selectedShops.isEmpty) selectedShops.add('ALL');

    final posProvider = context.read<PosProvider?>();
    final availableShops = (posProvider?.shops != null && posProvider!.shops.isNotEmpty)
        ? posProvider.shops.map((s) => s.name).toList()
        : ['Thejaj', 'Fruvia', 'Chai Latte', 'Smoocho'];

    BluetoothInfo? selectedBt;
    if (existing?.btMacAddress != null && _printerService.availableBtDevices.isNotEmpty) {
      selectedBt = _printerService.availableBtDevices.where((d) => d.macAdress == existing!.btMacAddress).firstOrNull;
    }

    bool isTestingLan = false;
    String? lanTestMessage;
    bool? lanTestSuccess;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.transparent,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500, maxHeight: 680),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(18, 16, 14, 14),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withAlpha(25),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              existing != null ? Icons.edit_note_rounded : Icons.print_rounded,
                              color: AppTheme.primary,
                              size: 20,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  existing != null ? 'Edit Printer' : 'Add New Printer',
                                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  existing != null ? 'Update hardware connection & role' : 'Configure thermal printer target & connection',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            splashRadius: 18,
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),

                    // Scrollable Form Content
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                        child: Form(
                          key: formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // 1. Printer Name
                              const Text('Printer Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 5),
                              TextFormField(
                                controller: nameCtrl,
                                decoration: _printerInputDecoration(
                                  hintText: 'e.g. Kitchen KOT 1 or Counter Cashier',
                                  prefixIcon: const Icon(Icons.badge_outlined, size: 20, color: Color(0xFF64748B)),
                                ),
                                validator: (v) => (v == null || v.trim().isEmpty) ? 'Please enter a name for this printer.' : null,
                              ),
                              const SizedBox(height: 14),

                              // 2. Printer Role (KOT vs Customer Bill vs Both)
                              const Text(
                                'Printer Role / Target',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildSelectChip(
                                    label: 'KOT (Kitchen)',
                                    isSelected: selectedRole == PrinterRole.kot,
                                    onTap: () => setDialogState(() => selectedRole = PrinterRole.kot),
                                  ),
                                  _buildSelectChip(
                                    label: 'Customer Bill',
                                    isSelected: selectedRole == PrinterRole.bill,
                                    onTap: () => setDialogState(() => selectedRole = PrinterRole.bill),
                                  ),
                                  _buildSelectChip(
                                    label: 'Both (KOT + Bill)',
                                    isSelected: selectedRole == PrinterRole.both,
                                    onTap: () => setDialogState(() => selectedRole = PrinterRole.both),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // 2b. Assigned Shops (Only shown for KOT or Both)
                              if (selectedRole == PrinterRole.kot || selectedRole == PrinterRole.both) ...[
                                Row(
                                  children: [
                                    const Text(
                                      'Assigned Kitchen Counter / Shops',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF1F5F9),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: const Text('Filter KOT', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Color(0xFF475569))),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                const Text(
                                  'Only items belonging to selected shops will print on this KOT printer.',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                                ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _buildSelectChip(
                                      label: 'All Shops',
                                      isSelected: selectedShops.contains('ALL'),
                                      onTap: () => setDialogState(() {
                                        selectedShops.clear();
                                        selectedShops.add('ALL');
                                      }),
                                    ),
                                    ...availableShops.map((sName) {
                                      final isSelected = !selectedShops.contains('ALL') &&
                                          selectedShops.any((s) => s.toLowerCase() == sName.toLowerCase());
                                      return _buildSelectChip(
                                        label: sName,
                                        isSelected: isSelected,
                                        onTap: () => setDialogState(() {
                                          selectedShops.remove('ALL');
                                          if (isSelected) {
                                            selectedShops.removeWhere((s) => s.toLowerCase() == sName.toLowerCase());
                                            if (selectedShops.isEmpty) selectedShops.add('ALL');
                                          } else {
                                            selectedShops.add(sName);
                                          }
                                        }),
                                      );
                                    }),
                                  ],
                                ),
                                const SizedBox(height: 14),
                              ],

                              // 3. Connection Interface Type (Bluetooth, LAN, USB)
                              const Text(
                                'Connection Type',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildSelectChip(
                                    avatar: Icon(Icons.wifi_rounded, size: 15, color: selectedInterface == PrinterInterfaceType.lan ? Colors.white : const Color(0xFF64748B)),
                                    label: 'LAN / Network',
                                    isSelected: selectedInterface == PrinterInterfaceType.lan,
                                    onTap: () => setDialogState(() => selectedInterface = PrinterInterfaceType.lan),
                                  ),
                                  _buildSelectChip(
                                    avatar: Icon(Icons.bluetooth_rounded, size: 15, color: selectedInterface == PrinterInterfaceType.bluetooth ? Colors.white : const Color(0xFF64748B)),
                                    label: 'Bluetooth',
                                    isSelected: selectedInterface == PrinterInterfaceType.bluetooth,
                                    onTap: () {
                                      setDialogState(() => selectedInterface = PrinterInterfaceType.bluetooth);
                                      _printerService.scanBluetoothPrinters().then((_) {
                                        if (ctx.mounted) setDialogState(() {});
                                      });
                                    },
                                  ),
                                  _buildSelectChip(
                                    avatar: Icon(Icons.usb_rounded, size: 15, color: selectedInterface == PrinterInterfaceType.usb ? Colors.white : const Color(0xFF64748B)),
                                    label: 'USB',
                                    isSelected: selectedInterface == PrinterInterfaceType.usb,
                                    onTap: () => setDialogState(() => selectedInterface = PrinterInterfaceType.usb),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),

                              // 4. Interface Specific Configuration
                              if (selectedInterface == PrinterInterfaceType.lan) ...[
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('IP Address', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                          const SizedBox(height: 5),
                                          TextFormField(
                                            controller: ipCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: _printerInputDecoration(
                                              hintText: '192.168.1.100',
                                              prefixIcon: const Icon(Icons.router_rounded, size: 20, color: Color(0xFF64748B)),
                                            ),
                                            validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter IP.' : null,
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      flex: 2,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Port', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                          const SizedBox(height: 5),
                                          TextFormField(
                                            controller: portCtrl,
                                            keyboardType: TextInputType.number,
                                            decoration: _printerInputDecoration(
                                              hintText: '9100',
                                            ),
                                            validator: (v) => (v == null || int.tryParse(v) == null) ? 'Port error' : null,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    OutlinedButton.icon(
                                      style: OutlinedButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        foregroundColor: const Color(0xFF475569),
                                        side: const BorderSide(color: Color(0xFFCBD5E1)),
                                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                      ),
                                      icon: isTestingLan
                                          ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8))
                                          : const Icon(Icons.network_check_rounded, size: 16),
                                      label: const Text('Test LAN Ping', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                      onPressed: isTestingLan
                                          ? null
                                          : () async {
                                              setDialogState(() {
                                                isTestingLan = true;
                                                lanTestMessage = null;
                                              });
                                              final targetIp = ipCtrl.text.trim();
                                              final targetPort = int.tryParse(portCtrl.text.trim()) ?? 9100;
                                              final ok = await _printerService.testWifiConnection(ip: targetIp, port: targetPort);
                                              setDialogState(() {
                                                isTestingLan = false;
                                                lanTestSuccess = ok;
                                                lanTestMessage = ok ? '✓ Printer reachable at $targetIp:$targetPort' : '✗ Cannot reach printer';
                                              });
                                            },
                                    ),
                                    if (lanTestMessage != null) ...[
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          lanTestMessage!,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold,
                                            color: lanTestSuccess == true ? AppTheme.cashGreen : const Color(0xFFDC2626),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ] else if (selectedInterface == PrinterInterfaceType.bluetooth) ...[
                                const Text('Bluetooth Device', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                const SizedBox(height: 5),
                                if (_printerService.isBtScanning) ...[
                                  const Row(
                                    children: [
                                      SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                                      SizedBox(width: 10),
                                      Text('Scanning paired Bluetooth devices...', style: TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                                    ],
                                  ),
                                ] else if (_printerService.availableBtDevices.isEmpty) ...[
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFEF2F2),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFFCA5A5)),
                                    ),
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            const Icon(Icons.info_outline_rounded, color: Color(0xFFDC2626), size: 18),
                                            const SizedBox(width: 8),
                                            const Expanded(
                                              child: Text(
                                                'No paired Bluetooth printers found. Pair in system settings, and ensure "Nearby devices" permission is granted.',
                                                style: TextStyle(fontSize: 11.5, color: Color(0xFF991B1B)),
                                              ),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.refresh_rounded, size: 18),
                                              tooltip: 'Scan again',
                                              onPressed: () {
                                                _printerService.scanBluetoothPrinters().then((_) {
                                                  if (ctx.mounted) setDialogState(() {});
                                                });
                                              },
                                            ),
                                          ],
                                        ),
                                        if (Platform.isAndroid) ...[
                                          const SizedBox(height: 6),
                                          Align(
                                            alignment: Alignment.centerRight,
                                            child: TextButton.icon(
                                              style: TextButton.styleFrom(
                                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                                                visualDensity: VisualDensity.compact,
                                              ),
                                              icon: const Icon(Icons.settings_outlined, size: 14, color: AppTheme.primary),
                                              label: const Text('Open App Settings', style: TextStyle(fontSize: 11, color: AppTheme.primary)),
                                              onPressed: () async {
                                                await openAppSettings();
                                              },
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ] else ...[
                                  Container(
                                    height: 44,
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF8FAFC),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: const Color(0xFFCBD5E1), width: 1.0),
                                    ),
                                    child: DropdownButtonHideUnderline(
                                      child: DropdownButton<BluetoothInfo>(
                                        value: selectedBt ?? _printerService.availableBtDevices.firstOrNull,
                                        isExpanded: true,
                                        icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B), size: 20),
                                        borderRadius: BorderRadius.circular(10),
                                        items: _printerService.availableBtDevices.map((d) {
                                          return DropdownMenuItem<BluetoothInfo>(
                                            value: d,
                                            child: Row(
                                              children: [
                                                const Icon(Icons.bluetooth_connected_rounded, size: 16, color: Color(0xFF64748B)),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: Text(
                                                    '${d.name} (${d.macAdress})',
                                                    overflow: TextOverflow.ellipsis,
                                                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          );
                                        }).toList(),
                                        onChanged: (val) {
                                          setDialogState(() {
                                            selectedBt = val;
                                            if (nameCtrl.text.trim().isEmpty && val != null) {
                                              nameCtrl.text = val.name;
                                            }
                                          });
                                        },
                                      ),
                                    ),
                                  ),
                                ],
                              ] else ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFCBD5E1)),
                                  ),
                                  child: const Row(
                                    children: [
                                      Icon(Icons.usb_rounded, color: Color(0xFF475569), size: 20),
                                      SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          'USB Thermal ESC/POS Mode. Connect the printer using USB OTG cable.',
                                          style: TextStyle(fontSize: 12, color: Color(0xFF334155)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                              const SizedBox(height: 14),

                              // 5. Paper Width
                              const Text(
                                'Thermal Paper Size',
                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                              ),
                              const SizedBox(height: 6),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildSelectChip(
                                    label: '80mm (Standard 3-Inch)',
                                    isSelected: selectedPaper == '80mm',
                                    onTap: () => setDialogState(() => selectedPaper = '80mm'),
                                  ),
                                  _buildSelectChip(
                                    label: '58mm (Small 2-Inch)',
                                    isSelected: selectedPaper == '58mm',
                                    onTap: () => setDialogState(() => selectedPaper = '58mm'),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Actions
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                        color: Color(0xFFFAFAFA),
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                      ),
                      child: Row(
                        children: [
                          if (existing != null)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              ),
                              onPressed: () {
                                Navigator.of(ctx).pop();
                                _confirmDeletePrinter(existing);
                              },
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                              label: const Text('Delete Printer', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w600, fontSize: 13)),
                            ),
                          const Spacer(),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF64748B),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: () async {
                              if (!formKey.currentState!.validate()) return;

                              final pId = existing?.id ?? 'prn_${DateTime.now().millisecondsSinceEpoch}';
                              final printer = PosPrinter(
                                id: pId,
                                name: nameCtrl.text.trim(),
                                role: selectedRole,
                                interfaceType: selectedInterface,
                                btMacAddress: selectedInterface == PrinterInterfaceType.bluetooth ? selectedBt?.macAdress : null,
                                btDeviceName: selectedInterface == PrinterInterfaceType.bluetooth ? selectedBt?.name : null,
                                lanIp: selectedInterface == PrinterInterfaceType.lan ? ipCtrl.text.trim() : null,
                                lanPort: selectedInterface == PrinterInterfaceType.lan ? (int.tryParse(portCtrl.text.trim()) ?? 9100) : 9100,
                                paperSize: selectedPaper,
                                isEnabled: existing?.isEnabled ?? true,
                                assignedShops: (selectedRole == PrinterRole.bill)
                                    ? const ['ALL']
                                    : (selectedShops.isEmpty ? const ['ALL'] : selectedShops.toList()),
                              );

                              if (existing != null) {
                                await _printerService.updatePrinter(printer);
                              } else {
                                await _printerService.addPrinter(printer);
                              }

                              if (ctx.mounted) Navigator.of(ctx).pop();
                            },
                            child: Text(existing != null ? 'Save Changes' : 'Add Printer', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _confirmDeletePrinter(PosPrinter printer) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 22),
            SizedBox(width: 8),
            Text('Remove Printer?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text('Are you sure you want to remove "${printer.name}" from your printer configurations?'),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF64748B),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _printerService.deletePrinter(printer.id);
            },
            child: const Text('Remove', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final printers = _printerService.printers;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: AppTheme.surface,
        elevation: 0.5,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: AppTheme.textPrimary),
          tooltip: 'Back to Home',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Text(
          'Printer & Thermal Setup',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTheme.textPrimary),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppTheme.textPrimary),
            tooltip: 'Rescan Bluetooth & LAN',
            onPressed: () {
              _printerService.scanBluetoothPrinters();
              _printerService.scanLocalNetworkPrinters();
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Printer', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: () => _showAddOrEditPrinterDialog(),
      ),
      body: printers.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        color: AppTheme.primary.withAlpha(20),
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(Icons.print_outlined, size: 56, color: AppTheme.primary),
                    ),
                    const SizedBox(height: 20),
                    const Text(
                      'No Printers Configured Yet',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Tap "Add Printer" to connect your Kitchen KOT or Counter Bill printer via Bluetooth, LAN/WiFi, or USB.',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                    ),
                    const SizedBox(height: 24),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      icon: const Icon(Icons.add_rounded),
                      label: const Text('Add Your First Printer', style: TextStyle(fontWeight: FontWeight.bold)),
                      onPressed: () => _showAddOrEditPrinterDialog(),
                    ),
                  ],
                ),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(18, 18, 18, 88),
              itemCount: printers.length + 1,
              itemBuilder: (ctx, index) {
                if (index == 0) {
                  return Consumer2<WhatsAppSettingsService, AuthProvider>(
                    builder: (context, wsService, auth, _) {
                      final isBillingActive = wsService.isBillingEnabled;
                      final gateway = wsService.gatewayProvider == 'evolution' ? 'Evolution API' : 'Meta Cloud API';
                      final instance = wsService.evolutionInstanceName.isNotEmpty ? wsService.evolutionInstanceName : 'Default';

                      return Container(
                        margin: const EdgeInsets.only(bottom: 16),
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: isBillingActive ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: isBillingActive ? const Color(0xFFA7F3D0) : const Color(0xFFE2E8F0),
                            width: 1.2,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: isBillingActive ? const Color(0xFFDCFCE7) : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                Icons.chat_bubble_outline_rounded,
                                color: isBillingActive ? const Color(0xFF059669) : const Color(0xFF64748B),
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Text(
                                        'WhatsApp e-Billing (Paperless)',
                                        style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                      ),
                                      const SizedBox(width: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: isBillingActive ? const Color(0xFFD1FAE5) : const Color(0xFFF1F5F9),
                                          borderRadius: BorderRadius.circular(6),
                                        ),
                                        child: Text(
                                          isBillingActive ? 'ACTIVE' : 'DISABLED',
                                          style: TextStyle(
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                            color: isBillingActive ? const Color(0xFF047857) : const Color(0xFF64748B),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    isBillingActive
                                        ? 'Direct e-receipts to customer WhatsApp via $gateway ($instance).'
                                        : 'WhatsApp e-billing is currently disabled by Administrator.',
                                    style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            if (auth.isAdmin)
                              OutlinedButton.icon(
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF0F172A),
                                  side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                                ),
                                icon: const Icon(Icons.tune_rounded, size: 15),
                                label: const Text('Configure', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                onPressed: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(builder: (_) => const WhatsAppSettingsScreen()),
                                  );
                                },
                              ),
                          ],
                        ),
                      );
                    },
                  );
                }

                final printer = printers[index - 1];
                final isTestingThis = _testingPrinterId == printer.id;

                Color roleBg = const Color(0xFFE0F2FE);
                Color roleFg = const Color(0xFF0369A1);
                if (printer.role == PrinterRole.kot) {
                  roleBg = const Color(0xFFFEF3C7);
                  roleFg = const Color(0xFFB45309);
                } else if (printer.role == PrinterRole.bill) {
                  roleBg = const Color(0xFFDCFCE7);
                  roleFg = const Color(0xFF15803D);
                }

                return Card(
                  margin: const EdgeInsets.only(bottom: 14),
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(
                      color: printer.isEnabled ? const Color(0xFFE2E8F0) : const Color(0xFFCBD5E1),
                      width: 1,
                    ),
                  ),
                  color: printer.isEnabled ? Colors.white : const Color(0xFFF8FAFC),
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: printer.isEnabled ? AppTheme.primaryLight : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(
                                printer.interfaceType == PrinterInterfaceType.bluetooth
                                    ? Icons.bluetooth_rounded
                                    : (printer.interfaceType == PrinterInterfaceType.lan ? Icons.wifi_rounded : Icons.usb_rounded),
                                color: printer.isEnabled ? AppTheme.primary : const Color(0xFF64748B),
                                size: 22,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        printer.name,
                                        style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.bold,
                                          color: printer.isEnabled ? const Color(0xFF0F172A) : const Color(0xFF94A3B8),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    printer.connectionSubtitle,
                                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                  ),
                                ],
                              ),
                            ),
                            Switch(
                              value: printer.isEnabled,
                              activeThumbColor: AppTheme.primary,
                              onChanged: (val) => _printerService.togglePrinter(printer.id, val),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        const Divider(height: 1, color: Color(0xFFF1F5F9)),
                        const SizedBox(height: 12),

                        // Badges & Action Buttons
                        Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                // Role Badge
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(color: roleBg, borderRadius: BorderRadius.circular(6)),
                                  child: Text(
                                    printer.role.displayName.toUpperCase(),
                                    style: TextStyle(color: roleFg, fontSize: 10.5, fontWeight: FontWeight.w800),
                                  ),
                                ),
                                // Interface Badge
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                                  child: Text(
                                    printer.interfaceType.displayName,
                                    style: const TextStyle(color: Color(0xFF475569), fontSize: 10.5, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                // Paper Size Badge
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(color: const Color(0xFFF1F5F9), borderRadius: BorderRadius.circular(6)),
                                  child: Text(
                                    printer.paperSize,
                                    style: const TextStyle(color: Color(0xFF475569), fontSize: 10.5, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                // Assigned Shops Badge (for KOT)
                                if (printer.isKot)
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: printer.isAllShops ? const Color(0xFFF1F5F9) : const Color(0xFFFEF2F2),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: printer.isAllShops ? const Color(0xFFE2E8F0) : const Color(0xFFFECACA),
                                        width: 0.8,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(
                                          Icons.storefront_rounded,
                                          size: 11,
                                          color: printer.isAllShops ? const Color(0xFF475569) : AppTheme.primary,
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          printer.assignedShopsSummary,
                                          style: TextStyle(
                                            color: printer.isAllShops ? const Color(0xFF475569) : AppTheme.primary,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                              ],
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                // Test Print Button
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  ),
                                  icon: isTestingThis
                                      ? const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.8))
                                      : const Icon(Icons.print_rounded, size: 15),
                                  label: const Text('Test Print', style: TextStyle(fontSize: 12)),
                                  onPressed: (isTestingThis || !printer.isEnabled) ? null : () => _handleTestPrint(printer),
                                ),
                                const SizedBox(width: 4),

                                // Edit Button
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 19, color: Color(0xFF475569)),
                                  tooltip: 'Edit Printer',
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  onPressed: () => _showAddOrEditPrinterDialog(printer),
                                ),
                                const SizedBox(width: 4),

                                // Delete Button
                                IconButton(
                                  icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFFDC2626)),
                                  tooltip: 'Delete Printer',
                                  padding: const EdgeInsets.all(6),
                                  constraints: const BoxConstraints(),
                                  onPressed: () => _confirmDeletePrinter(printer),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
