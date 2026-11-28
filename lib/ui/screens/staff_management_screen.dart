import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/user_profile.dart';
import '../../providers/auth_provider.dart';

class StaffManagementScreen extends StatefulWidget {
  const StaffManagementScreen({super.key});

  @override
  State<StaffManagementScreen> createState() => _StaffManagementScreenState();
}

class _StaffManagementScreenState extends State<StaffManagementScreen> {
  List<UserProfile> _staffList = [];
  bool _isLoading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetchStaff();
  }

  Future<void> _fetchStaff() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    final auth = context.read<AuthProvider>();
    final list = await auth.loadAllStaff();

    if (mounted) {
      setState(() {
        _staffList = list;
        _isLoading = false;
      });
    }
  }

  InputDecoration _buildDialogInputDecoration({
    String? hintText,
    String? helperText,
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
    const errorBorder = OutlineInputBorder(
      borderRadius: BorderRadius.all(Radius.circular(10)),
      borderSide: BorderSide(color: Color(0xFFEF4444), width: 1.0),
    );
    return InputDecoration(
      hintText: hintText,
      hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
      helperText: helperText,
      helperStyle: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
      prefixIcon: prefixIcon,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: border,
      enabledBorder: border,
      focusedBorder: focusedBorder,
      errorBorder: errorBorder,
      focusedErrorBorder: errorBorder,
    );
  }

  Widget _buildFloorChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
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
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  Widget _buildRoleChip({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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
            Icon(icon, size: 16, color: isSelected ? Colors.white : const Color(0xFF64748B)),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                color: isSelected ? Colors.white : const Color(0xFF334155),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTerminalChip(String code, String currentText, VoidCallback onTap) {
    final isSel = currentText == code;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: isSel ? AppTheme.primary : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: isSel ? AppTheme.primary : const Color(0xFFCBD5E1),
          ),
        ),
        child: Text(
          code,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.bold,
            color: isSel ? Colors.white : const Color(0xFF334155),
          ),
        ),
      ),
    );
  }

  void _showAddStaffDialog() {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final terminalCtrl = TextEditingController(text: 'A');
    String selectedRole = 'staff';
    String selectedFloor = 'Ground Floor';
    final Set<String> selectedSections = {
      UserProfile.sectionPos,
      UserProfile.sectionTables,
      UserProfile.sectionActiveOrders,
    };
    bool allowSettlePayments = true;
    bool isSaving = false;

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
                constraints: const BoxConstraints(maxWidth: 540, maxHeight: 720),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 16, 16, 14),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withAlpha(25),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.person_add_rounded, color: AppTheme.primary, size: 22),
                          ),
                          const SizedBox(width: 14),
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Create Staff Account',
                                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Assign credentials, floor, and section access permissions',
                                  style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            splashRadius: 18,
                            onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),

                    // Scrollable content
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                        child: Form(
                          key: formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Full Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 5),
                              TextFormField(
                                controller: nameCtrl,
                                decoration: _buildDialogInputDecoration(
                                  hintText: 'e.g. Upstairs Staff',
                                  prefixIcon: const Icon(Icons.badge_outlined, size: 20, color: Color(0xFF64748B)),
                                ),
                                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter full name.' : null,
                              ),
                              const SizedBox(height: 14),
                              const Text('Email Address', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 5),
                              TextFormField(
                                controller: emailCtrl,
                                keyboardType: TextInputType.emailAddress,
                                decoration: _buildDialogInputDecoration(
                                  hintText: 'staff1@cfc.com',
                                  prefixIcon: const Icon(Icons.mail_outline_rounded, size: 20, color: Color(0xFF64748B)),
                                ),
                                validator: (v) {
                                  if (v == null || v.trim().isEmpty) return 'Enter email.';
                                  if (!v.contains('@') || !v.contains('.')) return 'Enter valid email.';
                                  return null;
                                },
                              ),
                              const SizedBox(height: 14),
                              const Text('Initial Password', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 5),
                              TextFormField(
                                controller: passCtrl,
                                obscureText: true,
                                decoration: _buildDialogInputDecoration(
                                  hintText: 'Min 6 characters',
                                  prefixIcon: const Icon(Icons.lock_outline_rounded, size: 20, color: Color(0xFF64748B)),
                                ),
                                validator: (v) => (v == null || v.length < 6) ? 'Password must be at least 6 characters.' : null,
                              ),
                              const SizedBox(height: 14),

                              // Role Selector
                              const Text('Role', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 8),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  _buildRoleChip(
                                    label: 'Staff',
                                    icon: Icons.person_outline_rounded,
                                    isSelected: selectedRole == 'staff',
                                    onTap: () => setDialogState(() => selectedRole = 'staff'),
                                  ),
                                  _buildRoleChip(
                                    label: 'Admin',
                                    icon: Icons.admin_panel_settings_outlined,
                                    isSelected: selectedRole == 'admin',
                                    onTap: () {
                                      setDialogState(() {
                                        selectedRole = 'admin';
                                        selectedSections.addAll(UserProfile.allSections.map((s) => s.key));
                                      });
                                    },
                                  ),
                                  _buildRoleChip(
                                    label: 'Delivery Rider',
                                    icon: Icons.two_wheeler_rounded,
                                    isSelected: selectedRole == 'delivery',
                                    onTap: () {
                                      setDialogState(() {
                                        selectedRole = 'delivery';
                                        selectedSections.clear();
                                        selectedSections.add(UserProfile.sectionDelivery);
                                      });
                                    },
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),

                              // Terminal & Floor only apply to POS staff / admin (Delivery riders have no dining tables or bills)
                              if (selectedRole != 'delivery') ...[
                                // Terminal Code / Prefix
                                const Text('Terminal Code / Bill Prefix', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                const SizedBox(height: 5),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: TextFormField(
                                        controller: terminalCtrl,
                                        textCapitalization: TextCapitalization.characters,
                                        maxLength: 2,
                                        onChanged: (_) => setDialogState(() {}),
                                        decoration: _buildDialogInputDecoration(
                                          hintText: 'A',
                                          helperText: 'A (Upstairs), B (Downstairs)',
                                          prefixIcon: const Icon(Icons.tablet_mac_rounded, size: 20, color: Color(0xFF64748B)),
                                        ),
                                        validator: (v) => (selectedRole != 'delivery' && (v == null || v.trim().isEmpty)) ? 'Required' : null,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      flex: 4,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Quick Assign:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            children: ['A', 'B', 'C', 'D'].map((code) {
                                              return _buildTerminalChip(code, terminalCtrl.text.trim().toUpperCase(), () {
                                                terminalCtrl.text = code;
                                                setDialogState(() {});
                                              });
                                            }).toList(),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),

                                // Assigned Floor / Section
                                const Text(
                                  'Assigned Floor / Section',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: ['All Floors', 'Ground Floor', 'First Floor', 'Second Floor'].map((fl) {
                                    return _buildFloorChip(
                                      label: fl,
                                      isSelected: selectedFloor == fl,
                                      onTap: () => setDialogState(() => selectedFloor = fl),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 16),
                              ],

                              // Delivery Rider Banner Notice
                              if (selectedRole == 'delivery') ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFC7D2FE)),
                                  ),
                                  child: const Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Icon(Icons.two_wheeler_rounded, color: Color(0xFF4338CA), size: 22),
                                      SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Isolated Delivery Rider Account',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF312E81)),
                                            ),
                                            SizedBox(height: 3),
                                            Text(
                                              'This user can ONLY log into the POSWare Delivery App. Database Row-Level Security restricts them exclusively to viewing active delivery orders and settling doorstep payments.',
                                              style: TextStyle(fontSize: 11.5, color: Color(0xFF4338CA)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 16),
                              ],

                              // Section Permissions Checklist (only relevant for standard staff role)
                              if (selectedRole == 'staff') ...[
                                const Text(
                                  'Allowed Sections (Permissions)',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Column(
                                    children: UserProfile.allSections.map((sec) {
                                      final isChecked = selectedSections.contains(sec.key);
                                      final isPayments = sec.key == UserProfile.sectionPayments;
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CheckboxListTile(
                                            dense: true,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                            checkboxShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                            title: Text(sec.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                                            value: isChecked,
                                            activeColor: AppTheme.primary,
                                            onChanged: (val) {
                                              setDialogState(() {
                                                if (val == true) {
                                                  selectedSections.add(sec.key);
                                                } else {
                                                  if (selectedSections.length > 1) {
                                                    selectedSections.remove(sec.key);
                                                  }
                                                }
                                              });
                                            },
                                          ),
                                          if (isPayments && isChecked)
                                            Padding(
                                              padding: const EdgeInsets.only(left: 28, right: 12, bottom: 10),
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(color: const Color(0xFFCBD5E1)),
                                                ),
                                                child: SwitchListTile(
                                                  dense: true,
                                                  contentPadding: EdgeInsets.zero,
                                                  title: const Text('Allow Settle & Collect Payment', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                                                  subtitle: const Text('When disabled, staff can only view & reprint bills (Unpaid section & payment actions are hidden)', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                                  value: allowSettlePayments,
                                                  activeThumbColor: AppTheme.primary,
                                                  onChanged: (val) => setDialogState(() => allowSettlePayments = val),
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Add Staff Actions
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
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
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
                            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate()) return;
                                    setDialogState(() => isSaving = true);

                                    final messenger = ScaffoldMessenger.of(context);
                                    final dialogNav = Navigator.of(ctx);
                                    final auth = context.read<AuthProvider>();
                                    final sectionsToSave = selectedRole == 'admin'
                                        ? UserProfile.allSections.map((s) => s.key).toList()
                                        : selectedRole == 'delivery'
                                            ? [UserProfile.sectionDelivery]
                                            : () {
                                            final s = Set<String>.from(selectedSections);
                                            if (s.contains(UserProfile.sectionPayments)) {
                                              if (allowSettlePayments) {
                                                s.add(UserProfile.permissionSettleBills);
                                                s.remove(UserProfile.permissionPaymentsReprintOnly);
                                              } else {
                                                s.add(UserProfile.permissionPaymentsReprintOnly);
                                                s.remove(UserProfile.permissionSettleBills);
                                              }
                                            } else {
                                              s.remove(UserProfile.permissionSettleBills);
                                              s.remove(UserProfile.permissionPaymentsReprintOnly);
                                            }
                                            return s.toList();
                                          }();

                                    final res = await auth.createStaffAccount(
                                      email: emailCtrl.text,
                                      password: passCtrl.text,
                                      fullName: nameCtrl.text,
                                      role: selectedRole,
                                      terminalPrefix: selectedRole == 'delivery' ? 'D' : terminalCtrl.text.trim().toUpperCase(),
                                      assignedFloor: (selectedRole == 'delivery' || selectedFloor == 'All Floors') ? null : selectedFloor,
                                      allowedSections: sectionsToSave,
                                    );

                                    if (mounted) {
                                      dialogNav.pop();
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(res.message ?? (res.success ? 'Staff created' : 'Failed')),
                                          backgroundColor: res.success ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                                        ),
                                      );
                                      if (res.success) _fetchStaff();
                                    }
                                  },
                            child: isSaving
                                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Text('Create Account', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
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

  void _showEditStaffDialog(UserProfile staff) {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController(text: staff.fullName);
    final terminalCtrl = TextEditingController(text: staff.terminalPrefix);
    String selectedFloor = staff.assignedFloor ?? 'All Floors';
    String selectedRole = staff.role;
    bool isActive = staff.isActive;
    final Set<String> selectedSections = Set.from(staff.allowedSections);
    bool allowSettlePayments = staff.canSettleBills;
    bool isSaving = false;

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
                constraints: const BoxConstraints(maxWidth: 540, maxHeight: 720),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Header
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 16, 16, 14),
                      decoration: const BoxDecoration(
                        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
                      ),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(9),
                            decoration: BoxDecoration(
                              color: AppTheme.primary.withAlpha(25),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.manage_accounts_rounded, color: AppTheme.primary, size: 22),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Edit Staff Member',
                                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                ),
                                const SizedBox(height: 3),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    staff.email,
                                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                            splashRadius: 18,
                            onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                    ),

                    // Scrollable content
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                        child: Form(
                          key: formKey,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text('Full Name', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                              const SizedBox(height: 5),
                              TextFormField(
                                controller: nameCtrl,
                                decoration: _buildDialogInputDecoration(
                                  hintText: 'Full Name',
                                  prefixIcon: const Icon(Icons.badge_outlined, size: 20, color: Color(0xFF64748B)),
                                ),
                                validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter full name.' : null,
                              ),
                              const SizedBox(height: 14),

                              if (!staff.isAdmin) ...[
                                const Text('Role', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _buildRoleChip(
                                      label: 'Staff (POS)',
                                      icon: Icons.person_outline_rounded,
                                      isSelected: selectedRole == 'staff',
                                      onTap: () => setDialogState(() => selectedRole = 'staff'),
                                    ),
                                    _buildRoleChip(
                                      label: 'Delivery Rider',
                                      icon: Icons.two_wheeler_rounded,
                                      isSelected: selectedRole == 'delivery',
                                      onTap: () {
                                        setDialogState(() {
                                          selectedRole = 'delivery';
                                          selectedSections.clear();
                                          selectedSections.add(UserProfile.sectionDelivery);
                                        });
                                      },
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                              ],

                              if (selectedRole == 'delivery') ...[
                                Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFEEF2FF),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFC7D2FE)),
                                  ),
                                  child: const Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Icon(Icons.two_wheeler_rounded, color: Color(0xFF4338CA), size: 22),
                                      SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              'Isolated Delivery Rider Account',
                                              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF312E81)),
                                            ),
                                            SizedBox(height: 3),
                                            Text(
                                              'This rider can only log into the POSWare Delivery App. RLS security restricts them strictly to active delivery orders and doorstep cash/UPI collection.',
                                              style: TextStyle(fontSize: 11.5, color: Color(0xFF4338CA)),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 14),
                              ] else ...[
                                // Terminal Code
                                const Text('Terminal Code / Bill Prefix', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF334155))),
                                const SizedBox(height: 5),
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      flex: 3,
                                      child: TextFormField(
                                        controller: terminalCtrl,
                                        textCapitalization: TextCapitalization.characters,
                                        maxLength: 2,
                                        onChanged: (_) => setDialogState(() {}),
                                        decoration: _buildDialogInputDecoration(
                                          hintText: 'A',
                                          helperText: 'A (Upstairs), B (Downstairs)',
                                          prefixIcon: const Icon(Icons.tablet_mac_rounded, size: 20, color: Color(0xFF64748B)),
                                        ),
                                        validator: (v) => (v == null || v.trim().isEmpty) ? 'Enter terminal code.' : null,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      flex: 4,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          const Text('Quick Assign:', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF64748B))),
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            children: ['A', 'B', 'C', 'D'].map((code) {
                                              return _buildTerminalChip(code, terminalCtrl.text.trim().toUpperCase(), () {
                                                terminalCtrl.text = code;
                                                setDialogState(() {});
                                              });
                                            }).toList(),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 14),

                                // Assigned Floor / Section
                                const Text(
                                  'Assigned Floor / Section',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                ),
                                const SizedBox(height: 8),
                                Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: ['All Floors', 'Ground Floor', 'First Floor', 'Second Floor'].map((fl) {
                                    return _buildFloorChip(
                                      label: fl,
                                      isSelected: selectedFloor == fl,
                                      onTap: () => setDialogState(() => selectedFloor = fl),
                                    );
                                  }).toList(),
                                ),
                                const SizedBox(height: 16),
                              ],

                              // Active / Deactivated Card
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: isActive ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isActive ? const Color(0xFFBBF7D0) : const Color(0xFFE2E8F0),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isActive ? Icons.check_circle_rounded : Icons.block_rounded,
                                      color: isActive ? const Color(0xFF16A34A) : const Color(0xFF94A3B8),
                                      size: 22,
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Account Active',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.bold,
                                              color: isActive ? const Color(0xFF15803D) : const Color(0xFF334155),
                                            ),
                                          ),
                                          Text(
                                            isActive ? 'User can log in to terminal' : 'User is blocked from logging in',
                                            style: TextStyle(fontSize: 11, color: isActive ? const Color(0xFF16A34A) : const Color(0xFF64748B)),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Switch(
                                      value: isActive,
                                      activeThumbColor: const Color(0xFF16A34A),
                                      activeTrackColor: const Color(0xFFBBF7D0),
                                      onChanged: (val) => setDialogState(() => isActive = val),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),

                              if (!staff.isAdmin && selectedRole != 'delivery') ...[
                                const Text(
                                  'Allowed Sections (Permissions)',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF334155)),
                                ),
                                const SizedBox(height: 8),
                                Container(
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFE2E8F0)),
                                  ),
                                  child: Column(
                                    children: UserProfile.allSections.map((sec) {
                                      final isChecked = selectedSections.contains(sec.key);
                                      final isPayments = sec.key == UserProfile.sectionPayments;
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          CheckboxListTile(
                                            dense: true,
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 0),
                                            checkboxShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                                            title: Text(sec.label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF1E293B))),
                                            value: isChecked,
                                            activeColor: AppTheme.primary,
                                            onChanged: (val) {
                                              setDialogState(() {
                                                if (val == true) {
                                                  selectedSections.add(sec.key);
                                                } else {
                                                  if (selectedSections.length > 1) {
                                                    selectedSections.remove(sec.key);
                                                  }
                                                }
                                              });
                                            },
                                          ),
                                          if (isPayments && isChecked)
                                            Padding(
                                              padding: const EdgeInsets.only(left: 28, right: 12, bottom: 10),
                                              child: Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: Colors.white,
                                                  borderRadius: BorderRadius.circular(8),
                                                  border: Border.all(color: const Color(0xFFCBD5E1)),
                                                ),
                                                child: SwitchListTile(
                                                  dense: true,
                                                  contentPadding: EdgeInsets.zero,
                                                  title: const Text('Allow Settle & Collect Payment', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
                                                  subtitle: const Text('When disabled, staff can only view & reprint bills (Unpaid section & payment actions are hidden)', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                                  value: allowSettlePayments,
                                                  activeThumbColor: AppTheme.primary,
                                                  onChanged: (val) => setDialogState(() => allowSettlePayments = val),
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    }).toList(),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),

                    // Edit Staff Actions
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
                      decoration: const BoxDecoration(
                        border: Border(top: BorderSide(color: Color(0xFFE2E8F0))),
                        color: Color(0xFFFAFAFA),
                        borderRadius: BorderRadius.vertical(bottom: Radius.circular(16)),
                      ),
                      child: Row(
                        children: [
                          if (!staff.isAdmin)
                            TextButton.icon(
                              style: TextButton.styleFrom(
                                foregroundColor: const Color(0xFFDC2626),
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                              ),
                              onPressed: isSaving
                                  ? null
                                  : () {
                                      Navigator.of(ctx).pop();
                                      _confirmDeleteStaff(staff);
                                    },
                              icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFDC2626)),
                              label: const Text('Delete Staff', style: TextStyle(color: Color(0xFFDC2626), fontWeight: FontWeight.w600, fontSize: 13)),
                            ),
                          const Spacer(),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF64748B),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: isSaving ? null : () => Navigator.of(ctx).pop(),
                            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                            ),
                            onPressed: isSaving
                                ? null
                                : () async {
                                    if (!formKey.currentState!.validate()) return;
                                    setDialogState(() => isSaving = true);

                                    final messenger = ScaffoldMessenger.of(context);
                                    final dialogNav = Navigator.of(ctx);
                                    final auth = context.read<AuthProvider>();
                                    final res = await auth.updateStaffProfile(
                                      targetUserId: staff.id,
                                      fullName: nameCtrl.text,
                                      terminalPrefix: terminalCtrl.text.trim().toUpperCase(),
                                      assignedFloor: selectedRole == 'delivery' ? null : (selectedFloor == 'All Floors' ? null : selectedFloor),
                                      allowedSections: staff.isAdmin
                                          ? UserProfile.allSections.map((s) => s.key).toList()
                                          : selectedRole == 'delivery'
                                              ? [UserProfile.sectionDelivery]
                                              : () {
                                                  final s = Set<String>.from(selectedSections);
                                                  if (s.contains(UserProfile.sectionPayments)) {
                                                    if (allowSettlePayments) {
                                                      s.add(UserProfile.permissionSettleBills);
                                                      s.remove(UserProfile.permissionPaymentsReprintOnly);
                                                    } else {
                                                      s.add(UserProfile.permissionPaymentsReprintOnly);
                                                      s.remove(UserProfile.permissionSettleBills);
                                                    }
                                                  } else {
                                                    s.remove(UserProfile.permissionSettleBills);
                                                    s.remove(UserProfile.permissionPaymentsReprintOnly);
                                                  }
                                                  return s.toList();
                                                }(),
                                      isActive: isActive,
                                      role: selectedRole,
                                    );

                                    if (mounted) {
                                      dialogNav.pop();
                                      messenger.showSnackBar(
                                        SnackBar(
                                          content: Text(res.message ?? (res.success ? 'Staff updated' : 'Failed')),
                                          backgroundColor: res.success ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                                        ),
                                      );
                                      if (res.success) _fetchStaff();
                                    }
                                  },
                            child: isSaving
                                ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                                : const Text('Save Changes', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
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

  void _confirmDeleteStaff(UserProfile staff) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFDC2626), size: 24),
            SizedBox(width: 10),
            Text('Delete Staff Member?', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete "${staff.fullName}" (${staff.email})?\n\nThis will remove their account and login completely.',
          style: const TextStyle(fontSize: 13.5, color: Color(0xFF475569)),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF64748B),
              side: const BorderSide(color: Color(0xFFCBD5E1)),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(fontWeight: FontWeight.w600)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              elevation: 0,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.of(ctx).pop();
              final messenger = ScaffoldMessenger.of(context);
              final auth = context.read<AuthProvider>();
              final res = await auth.deleteStaffAccount(staff.id);
              if (mounted) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(res.message ?? (res.success ? 'Staff deleted' : 'Failed to delete')),
                    backgroundColor: res.success ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
                  ),
                );
                if (res.success) _fetchStaff();
              }
            },
            child: const Text('Delete', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Text('Staff & Permissions Management', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF0F172A),
        elevation: 0.5,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: 'Refresh list',
            onPressed: _fetchStaff,
          ),
          const SizedBox(width: 8),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: AppTheme.primary,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Add Staff Member', style: TextStyle(fontWeight: FontWeight.bold)),
        onPressed: _showAddStaffDialog,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(_error!, style: const TextStyle(color: Colors.red)),
                      const SizedBox(height: 12),
                      ElevatedButton(onPressed: _fetchStaff, child: const Text('Retry')),
                    ],
                  ),
                )
              : _staffList.isEmpty
                  ? const Center(
                      child: Text('No staff accounts found. Tap "Add Staff Member" to create one.'),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
                      itemCount: _staffList.length,
                      itemBuilder: (ctx, index) {
                        final staff = _staffList[index];
                        final isAdmin = staff.isAdmin;

                        return Card(
                          margin: const EdgeInsets.only(bottom: 14),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: staff.isActive ? const Color(0xFFE2E8F0) : const Color(0xFFFECACA),
                              width: 1,
                            ),
                          ),
                          elevation: 1,
                          color: staff.isActive ? Colors.white : const Color(0xFFFFF1F2),
                          child: Padding(
                            padding: const EdgeInsets.all(18),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 20,
                                      backgroundColor: isAdmin
                                          ? const Color(0xFF0F172A)
                                          : (staff.isDelivery ? const Color(0xFF312E81) : AppTheme.primaryLight),
                                      child: Icon(
                                        isAdmin
                                            ? Icons.shield_rounded
                                            : (staff.isDelivery ? Icons.two_wheeler_rounded : Icons.person_rounded),
                                        color: (isAdmin || staff.isDelivery) ? Colors.white : AppTheme.primary,
                                        size: 20,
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
                                                staff.fullName,
                                                style: const TextStyle(
                                                  fontSize: 15.5,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF0F172A),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: isAdmin
                                                      ? const Color(0xFF0F172A)
                                                      : (staff.isDelivery ? const Color(0xFF4338CA) : AppTheme.primary),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  isAdmin
                                                      ? 'ADMIN'
                                                      : (staff.isDelivery ? 'DELIVERY RIDER' : 'STAFF'),
                                                  style: const TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              if (staff.isDelivery)
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFEEF2FF),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(color: const Color(0xFFC7D2FE), width: 0.8),
                                                  ),
                                                  child: const Row(
                                                    mainAxisSize: MainAxisSize.min,
                                                    children: [
                                                      Icon(Icons.two_wheeler_rounded, size: 11, color: Color(0xFF4338CA)),
                                                      SizedBox(width: 4),
                                                      Text(
                                                        'Doorstep Partner',
                                                        style: TextStyle(
                                                          color: Color(0xFF4338CA),
                                                          fontSize: 10,
                                                          fontWeight: FontWeight.w700,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                )
                                              else ...[
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFF1F5F9),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(color: const Color(0xFFCBD5E1), width: 0.8),
                                                  ),
                                                  child: Text(
                                                    'Terminal ${staff.terminalPrefix}',
                                                    style: const TextStyle(
                                                      color: Color(0xFF334155),
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFEFF6FF),
                                                    borderRadius: BorderRadius.circular(6),
                                                    border: Border.all(color: const Color(0xFFBFDBFE), width: 0.8),
                                                  ),
                                                  child: Text(
                                                    staff.assignedFloor != null ? staff.assignedFloor! : 'All Floors',
                                                    style: const TextStyle(
                                                      color: Color(0xFF1D4ED8),
                                                      fontSize: 10,
                                                      fontWeight: FontWeight.w700,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                              if (!staff.isActive) ...[
                                                const SizedBox(width: 6),
                                                Container(
                                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: const Color(0xFFDC2626),
                                                    borderRadius: BorderRadius.circular(6),
                                                  ),
                                                  child: const Text(
                                                    'DEACTIVATED',
                                                    style: TextStyle(
                                                      color: Colors.white,
                                                      fontSize: 9.5,
                                                      fontWeight: FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            staff.email,
                                            style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined, size: 20, color: Color(0xFF475569)),
                                      tooltip: 'Edit Staff',
                                      onPressed: () => _showEditStaffDialog(staff),
                                    ),
                                    if (!isAdmin) ...[
                                      IconButton(
                                        icon: const Icon(Icons.delete_outline_rounded, size: 20, color: Color(0xFFDC2626)),
                                        tooltip: 'Delete Staff',
                                        onPressed: () => _confirmDeleteStaff(staff),
                                      ),
                                    ],
                                  ],
                                ),
                                const SizedBox(height: 12),
                                const Divider(height: 1, color: Color(0xFFF1F5F9)),
                                const SizedBox(height: 10),

                                // Allowed Sections Display
                                Wrap(
                                  spacing: 6,
                                  runSpacing: 6,
                                  children: isAdmin
                                      ? [
                                          Chip(
                                            visualDensity: VisualDensity.compact,
                                            label: const Text('Full Access (All Sections)', style: TextStyle(fontSize: 11)),
                                            backgroundColor: const Color(0xFFE2E8F0),
                                          ),
                                        ]
                                      : staff.allowedSections
                                          .where((s) =>
                                              s != UserProfile.permissionSettleBills &&
                                              s != UserProfile.permissionPaymentsReprintOnly)
                                          .map((secKey) {
                                          final isPayments = secKey == UserProfile.sectionPayments;
                                          String label;
                                          Color bg = const Color(0xFFF1F5F9);
                                          Color textCol = const Color(0xFF334155);

                                          if (isPayments) {
                                            if (staff.canSettleBills) {
                                              label = 'Payment Counter (Full Access)';
                                            } else {
                                              label = 'Payment Counter (Reprint Only)';
                                              bg = const Color(0xFFEFF6FF);
                                              textCol = const Color(0xFF1D4ED8);
                                            }
                                          } else {
                                            label = UserProfile.allSections
                                                .firstWhere(
                                                  (s) => s.key == secKey,
                                                  orElse: () => (key: secKey, label: secKey),
                                                )
                                                .label;
                                          }

                                          return Chip(
                                            visualDensity: VisualDensity.compact,
                                            label: Text(
                                              label,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: isPayments ? FontWeight.w700 : FontWeight.normal,
                                                color: textCol,
                                              ),
                                            ),
                                            backgroundColor: bg,
                                          );
                                        }).toList(),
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

