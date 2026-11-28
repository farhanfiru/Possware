import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/dining_table.dart';
import '../../providers/auth_provider.dart';
import '../../providers/pos_provider.dart';
import '../widgets/table_card_skeleton.dart';

class TableManagementScreen extends StatefulWidget {
  final VoidCallback? onSwitchToPos;

  const TableManagementScreen({super.key, this.onSwitchToPos});

  @override
  State<TableManagementScreen> createState() => _TableManagementScreenState();
}

class _TableManagementScreenState extends State<TableManagementScreen> {
  String _selectedFloor = 'All Floors';

  InputDecoration _tableInputDecoration({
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

  void _showAddTableDialog(BuildContext context, PosProvider pos) {
    int nextNum = 1;
    if (pos.tables.isNotEmpty) {
      nextNum = pos.tables.map((t) => t.tableNumber).reduce((a, b) => a > b ? a : b) + 1;
    }

    final numCtrl = TextEditingController(text: nextNum.toString());
    final nameCtrl = TextEditingController(text: 'Table $nextNum');
    final capCtrl = TextEditingController(text: '4');
    String selectedFloor = 'Ground Floor';
    final customFloorCtrl = TextEditingController();
    bool isCustomFloor = false;

    final distinctFloors = pos.tables
        .map((t) => t.floor.trim())
        .where((f) => f.isNotEmpty)
        .toSet()
        .toList();
    if (!distinctFloors.contains('Ground Floor')) distinctFloors.insert(0, 'Ground Floor');
    if (!distinctFloors.contains('First Floor')) distinctFloors.add('First Floor');
    if (!distinctFloors.contains('Second Floor')) distinctFloors.add('Second Floor');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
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
                        child: const Icon(Icons.table_restaurant_rounded, color: AppTheme.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Add New Dining Table',
                              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Configure table number, label, and floor location',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                        splashRadius: 18,
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),

                // Form Content
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 110,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Table #',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                  ),
                                  const SizedBox(height: 5),
                                  TextField(
                                    controller: numCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: _tableInputDecoration(hintText: '1'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Table Name',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                  ),
                                  const SizedBox(height: 5),
                                  TextField(
                                    controller: nameCtrl,
                                    decoration: _tableInputDecoration(hintText: 'e.g. Table 1'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Seating Capacity',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 5),
                        TextField(
                          controller: capCtrl,
                          keyboardType: TextInputType.number,
                          decoration: _tableInputDecoration(
                            hintText: 'e.g. 4',
                            prefixIcon: const Icon(Icons.people_outline_rounded, size: 20, color: Color(0xFF64748B)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Floor / Section',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1), width: 1.0),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: isCustomFloor ? 'Custom...' : selectedFloor,
                              isExpanded: true,
                              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B), size: 20),
                              borderRadius: BorderRadius.circular(10),
                              items: [
                                ...distinctFloors.map((f) => DropdownMenuItem(
                                  value: f,
                                  child: Row(
                                    children: [
                                      const Icon(Icons.layers_outlined, size: 16, color: Color(0xFF64748B)),
                                      const SizedBox(width: 8),
                                      Text(f, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                                    ],
                                  ),
                                )),
                                const DropdownMenuItem(
                                  value: 'Custom...',
                                  child: Row(
                                    children: [
                                      Icon(Icons.add_circle_outline_rounded, size: 16, color: AppTheme.primary),
                                      SizedBox(width: 8),
                                      Text('+ Custom Floor...', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.primary)),
                                    ],
                                  ),
                                ),
                              ],
                              onChanged: (val) {
                                if (val == 'Custom...') {
                                  setDialogState(() => isCustomFloor = true);
                                } else if (val != null) {
                                  setDialogState(() {
                                    selectedFloor = val;
                                    isCustomFloor = false;
                                  });
                                }
                              },
                            ),
                          ),
                        ),
                        if (isCustomFloor) ...[
                          const SizedBox(height: 10),
                          const Text(
                            'Custom Floor Name',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                          ),
                          const SizedBox(height: 5),
                          TextField(
                            controller: customFloorCtrl,
                            decoration: _tableInputDecoration(
                              hintText: 'e.g. Rooftop, Outdoor Patio',
                              prefixIcon: const Icon(Icons.add_location_alt_outlined, size: 20, color: Color(0xFF64748B)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Footer Actions
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 14),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                    color: Color(0xFFFAFAFA),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF64748B),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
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
                          final tNum = int.tryParse(numCtrl.text.trim()) ?? nextNum;
                          final tName = nameCtrl.text.trim().isEmpty ? 'Table $tNum' : nameCtrl.text.trim();
                          final cap = int.tryParse(capCtrl.text.trim()) ?? 4;
                          final floor = isCustomFloor
                              ? (customFloorCtrl.text.trim().isEmpty ? 'Ground Floor' : customFloorCtrl.text.trim())
                              : selectedFloor;

                          final success = await pos.createTable(
                            tableNumber: tNum,
                            tableName: tName,
                            capacity: cap,
                            floor: floor,
                          );

                          if (ctx.mounted) Navigator.pop(ctx);

                          if (!success && pos.errorMessage != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(pos.errorMessage!), backgroundColor: const Color(0xFFDC2626)),
                            );
                          }
                        },
                        child: const Text('Add Table', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _showEditTableDialog(BuildContext context, PosProvider pos, DiningTable table) {
    final numCtrl = TextEditingController(text: table.tableNumber.toString());
    final nameCtrl = TextEditingController(text: table.tableName);
    final capCtrl = TextEditingController(text: table.capacity.toString());
    String selectedFloor = table.floor;
    final customFloorCtrl = TextEditingController();
    bool isCustomFloor = false;

    final distinctFloors = pos.tables
        .map((t) => t.floor.trim())
        .where((f) => f.isNotEmpty)
        .toSet()
        .toList();
    if (!distinctFloors.contains('Ground Floor')) distinctFloors.insert(0, 'Ground Floor');
    if (!distinctFloors.contains('First Floor')) distinctFloors.add('First Floor');
    if (!distinctFloors.contains('Second Floor')) distinctFloors.add('Second Floor');
    if (!distinctFloors.contains(selectedFloor)) distinctFloors.add(selectedFloor);

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: Colors.white,
          surfaceTintColor: Colors.transparent,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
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
                        child: const Icon(Icons.edit_note_rounded, color: AppTheme.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Edit ${table.tableName}',
                              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              table.floor.isNotEmpty ? 'Located in ${table.floor}' : 'Manage table details',
                              style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                        splashRadius: 18,
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),

                // Form Content
                Flexible(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              width: 110,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Table #',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                  ),
                                  const SizedBox(height: 5),
                                  TextField(
                                    controller: numCtrl,
                                    keyboardType: TextInputType.number,
                                    decoration: _tableInputDecoration(hintText: '1'),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Table Name',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                  ),
                                  const SizedBox(height: 5),
                                  TextField(
                                    controller: nameCtrl,
                                    decoration: _tableInputDecoration(hintText: 'e.g. Table 1'),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Seating Capacity',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 5),
                        TextField(
                          controller: capCtrl,
                          keyboardType: TextInputType.number,
                          decoration: _tableInputDecoration(
                            hintText: 'e.g. 4',
                            prefixIcon: const Icon(Icons.people_outline_rounded, size: 20, color: Color(0xFF64748B)),
                          ),
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'Floor / Section',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                        ),
                        const SizedBox(height: 5),
                        Container(
                          height: 44,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1), width: 1.0),
                          ),
                          child: DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              value: isCustomFloor ? 'Custom...' : selectedFloor,
                              isExpanded: true,
                              icon: const Icon(Icons.keyboard_arrow_down_rounded, color: Color(0xFF64748B), size: 20),
                              borderRadius: BorderRadius.circular(10),
                              items: [
                                ...distinctFloors.map((f) => DropdownMenuItem(
                                  value: f,
                                  child: Row(
                                    children: [
                                      const Icon(Icons.layers_outlined, size: 16, color: Color(0xFF64748B)),
                                      const SizedBox(width: 8),
                                      Text(f, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                                    ],
                                  ),
                                )),
                                const DropdownMenuItem(
                                  value: 'Custom...',
                                  child: Row(
                                    children: [
                                      Icon(Icons.add_circle_outline_rounded, size: 16, color: AppTheme.primary),
                                      SizedBox(width: 8),
                                      Text('+ Custom Floor...', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: AppTheme.primary)),
                                    ],
                                  ),
                                ),
                              ],
                              onChanged: (val) {
                                if (val == 'Custom...') {
                                  setDialogState(() => isCustomFloor = true);
                                } else if (val != null) {
                                  setDialogState(() {
                                    selectedFloor = val;
                                    isCustomFloor = false;
                                  });
                                }
                              },
                            ),
                          ),
                        ),
                        if (isCustomFloor) ...[
                          const SizedBox(height: 10),
                          const Text(
                            'Custom Floor Name',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                          ),
                          const SizedBox(height: 5),
                          TextField(
                            controller: customFloorCtrl,
                            decoration: _tableInputDecoration(
                              hintText: 'e.g. Rooftop, Outdoor Patio',
                              prefixIcon: const Icon(Icons.add_location_alt_outlined, size: 20, color: Color(0xFF64748B)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),

                // Footer Actions
                Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                  decoration: const BoxDecoration(
                    border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                    color: Color(0xFFFAFAFA),
                    borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                  ),
                  child: Row(
                    children: [
                      TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: const Color(0xFFDC2626),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        ),
                        onPressed: () async {
                          if (table.isOccupied) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('Cannot delete "${table.tableName}" while it has an active order!'),
                                backgroundColor: const Color(0xFFDC2626),
                              ),
                            );
                            return;
                          }

                          final confirm = await showDialog<bool>(
                            context: context,
                            builder: (cctx) => AlertDialog(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                              title: const Row(
                                children: [
                                  Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 22),
                                  SizedBox(width: 8),
                                  Text('Delete Table?', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                ],
                              ),
                              content: Text('Are you sure you want to permanently delete "${table.tableName}"?'),
                              actions: [
                                OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: const Color(0xFF64748B),
                                    side: const BorderSide(color: Color(0xFFCBD5E1)),
                                  ),
                                  onPressed: () => Navigator.pop(cctx, false),
                                  child: const Text('Cancel'),
                                ),
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFDC2626), foregroundColor: Colors.white),
                                  onPressed: () => Navigator.pop(cctx, true),
                                  child: const Text('Delete'),
                                ),
                              ],
                            ),
                          );

                          if (confirm == true && ctx.mounted) {
                            Navigator.pop(ctx);
                            await pos.deleteTable(table.id);
                          }
                        },
                        icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                        label: const Text('Delete Table', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w600, fontSize: 13)),
                      ),
                      const Spacer(),
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFF64748B),
                          side: const BorderSide(color: Color(0xFFCBD5E1)),
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                        ),
                        onPressed: () => Navigator.pop(ctx),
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
                          final tNum = int.tryParse(numCtrl.text.trim()) ?? table.tableNumber;
                          final tName = nameCtrl.text.trim().isEmpty ? table.tableName : nameCtrl.text.trim();
                          final cap = int.tryParse(capCtrl.text.trim()) ?? table.capacity;
                          final floor = isCustomFloor
                              ? (customFloorCtrl.text.trim().isEmpty ? table.floor : customFloorCtrl.text.trim())
                              : selectedFloor;

                          final success = await pos.editTable(
                            tableId: table.id,
                            tableNumber: tNum,
                            tableName: tName,
                            capacity: cap,
                            floor: floor,
                          );

                          if (ctx.mounted) Navigator.pop(ctx);

                          if (!success && pos.errorMessage != null && context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(content: Text(pos.errorMessage!), backgroundColor: const Color(0xFFDC2626)),
                            );
                          }
                        },
                        child: const Text('Save Changes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final auth = context.watch<AuthProvider>();
    final allTables = pos.tables;

    // Determine unique floors across all tables
    final distinctFloors = allTables
        .map((t) => t.floor.trim())
        .where((f) => f.isNotEmpty)
        .toSet()
        .toList();
    if (!distinctFloors.contains('Ground Floor')) distinctFloors.insert(0, 'Ground Floor');
    if (!distinctFloors.contains('First Floor')) distinctFloors.add('First Floor');

    // Filter tables based on user's assigned floor (if staff) or selected floor tab (if admin/all)
    final staffFloor = auth.assignedFloor;
    final isStaffLocked = !auth.isAdmin && staffFloor != null && staffFloor.isNotEmpty && staffFloor.toLowerCase() != 'all';

    final List<DiningTable> visibleTables = allTables.where((t) {
      if (isStaffLocked) {
        return t.floor.trim().toLowerCase() == staffFloor.trim().toLowerCase();
      }
      if (_selectedFloor == 'All Floors') return true;
      return t.floor.trim().toLowerCase() == _selectedFloor.trim().toLowerCase();
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 600;
        final int crossAxisCount = constraints.maxWidth < 600
            ? 2
            : (constraints.maxWidth < 1000 ? 3 : (constraints.maxWidth < 1400 ? 4 : 5));

        return Scaffold(
          backgroundColor: AppTheme.background,
          body: Padding(
            padding: EdgeInsets.all(isMobile ? 14 : 22),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top Header & Refresh
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Restaurant Tables',
                            style: TextStyle(
                              fontSize: isMobile ? 20 : 24,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            isStaffLocked
                                ? 'Showing your assigned tables on $staffFloor'
                                : 'Select a table to start or manage customer orders',
                            style: const TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    if (auth.isAdmin) ...[
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF0F172A),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          elevation: 0,
                        ),
                        icon: const Icon(Icons.add_rounded, size: 18),
                        label: const Text('Add Table', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold)),
                        onPressed: () => _showAddTableDialog(context, pos),
                      ),
                      const SizedBox(width: 6),
                    ],
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 22, color: AppTheme.textPrimary),
                      tooltip: 'Refresh Tables',
                      visualDensity: VisualDensity.compact,
                      onPressed: () {
                        pos.loadTables();
                        pos.loadActiveOrders();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 12),

                // Floor Filter Bar
                if (isStaffLocked)
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                    decoration: BoxDecoration(
                      color: AppTheme.primaryLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppTheme.primaryBorder),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.layers_rounded, color: AppTheme.primary, size: 16),
                        const SizedBox(width: 8),
                        Text(
                          'Assigned Section: $staffFloor (${visibleTables.length} Tables)',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                        ),
                      ],
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const ClampingScrollPhysics(),
                    child: Row(
                      children: [
                        _buildFloorChip('All Floors', 'All Floors (${allTables.length})'),
                        for (final f in distinctFloors) ...[
                          const SizedBox(width: 8),
                          _buildFloorChip(
                            f,
                            '$f (${allTables.where((t) => t.floor.trim().toLowerCase() == f.trim().toLowerCase()).length})',
                          ),
                        ],
                      ],
                    ),
                  ),

                const SizedBox(height: 14),

                // Interactive Table Grid
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      await pos.loadTables();
                      await pos.loadActiveOrders();
                    },
                    color: AppTheme.primary,
                    child: visibleTables.isEmpty
                        ? (allTables.isEmpty
                            ? TableGridSkeleton(
                                crossAxisCount: crossAxisCount,
                                childAspectRatio: isMobile ? 1.05 : 1.25,
                                spacing: isMobile ? 10 : 14,
                              )
                            : Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(24),
                                  child: Text(
                                    'No tables assigned to $_selectedFloor yet.',
                                    style: const TextStyle(fontSize: 14, color: Color(0xFF64748B)),
                                  ),
                                ),
                              ))
                        : GridView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              childAspectRatio: isMobile ? 1.05 : 1.25,
                              crossAxisSpacing: isMobile ? 10 : 14,
                              mainAxisSpacing: isMobile ? 10 : 14,
                            ),
                            itemCount: visibleTables.length,
                            itemBuilder: (context, index) {
                              final table = visibleTables[index];
                              return _buildTableCard(context, pos, auth, table, isMobile);
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildFloorChip(String floorKey, String label) {
    final isSelected = _selectedFloor.toLowerCase() == floorKey.toLowerCase();
    return InkWell(
      onTap: () => setState(() => _selectedFloor = floorKey),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? const Color(0xFF0F172A) : Colors.transparent,
            width: 1,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
            color: isSelected ? Colors.white : const Color(0xFF475569),
          ),
        ),
      ),
    );
  }

  Widget _buildTableCard(
    BuildContext context,
    PosProvider pos,
    AuthProvider auth,
    DiningTable table,
    bool isMobile,
  ) {
    final hasActiveOrder = table.activeOrderId != null;
    final isMerged = table.isMerged;
    final isOccupied = table.isOccupied || hasActiveOrder || isMerged;

    return Container(
      decoration: BoxDecoration(
        color: isOccupied ? const Color(0xFFFFFBEB) : AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOccupied ? const Color(0xFFF59E0B) : const Color(0xFFE2E8F0),
          width: isOccupied ? 1.5 : 0.9,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x06000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () async {
            await pos.selectTable(table);
            if (widget.onSwitchToPos != null) {
              widget.onSwitchToPos!();
            }
          },
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                // Top Row: Table Name & Status Badge
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          table.tableName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.2,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        if (auth.isAdmin)
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 14, color: Color(0xFF94A3B8)),
                            padding: const EdgeInsets.only(left: 4),
                            constraints: const BoxConstraints(),
                            tooltip: 'Edit Table (${table.tableName})',
                            onPressed: () => _showEditTableDialog(context, pos, table),
                          ),
                      ],
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: isOccupied ? const Color(0xFFFFFBEB) : const Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 5,
                            height: 5,
                            decoration: BoxDecoration(
                              color: isOccupied ? const Color(0xFFD97706) : const Color(0xFF16A34A),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            isOccupied ? 'Occupied' : 'Open',
                            style: TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: isOccupied ? const Color(0xFFB45309) : const Color(0xFF15803D),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),

                // Middle Info: Active Order / Merged or Fresh Table
                if (hasActiveOrder || isOccupied) ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        table.displayOrderNumber.isNotEmpty
                            ? '#${table.displayOrderNumber}'
                            : (table.activeOrderNumber != null ? '#${table.activeOrderNumber}' : 'Occupied'),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFB45309),
                        ),
                      ),
                      const SizedBox(height: 1),
                      if (table.activeOrderTotal != null)
                        Text(
                          Formatters.currency(table.activeOrderTotal!),
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.2,
                            color: Color(0xFF0F172A),
                          ),
                        )
                      else
                        Text(
                          '${table.floor} • In Use',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: Color(0xFFB45309),
                          ),
                        ),
                    ],
                  ),
                ] else ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        table.floor,
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF64748B),
                        ),
                      ),
                      Text(
                        '${table.capacity} Seats capacity',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: Color(0xFF94A3B8),
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ],

                // Bottom Action Button
                SizedBox(
                  width: double.infinity,
                  height: 34,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: isOccupied ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
                      foregroundColor: isOccupied ? Colors.white : const Color(0xFF0F172A),
                      elevation: 0,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    onPressed: () async {
                      await pos.selectTable(table);
                      if (widget.onSwitchToPos != null) {
                        widget.onSwitchToPos!();
                      }
                    },
                    child: Text(
                      isOccupied ? 'VIEW ORDER' : '+ TAKE ORDER',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.3,
                        color: isOccupied ? Colors.white : const Color(0xFF334155),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
