import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/services/whatsapp_settings_service.dart';
import '../../data/models/whatsapp_settings.dart';
import '../../providers/auth_provider.dart';

class WhatsAppSettingsScreen extends StatefulWidget {
  const WhatsAppSettingsScreen({super.key});

  @override
  State<WhatsAppSettingsScreen> createState() => _WhatsAppSettingsScreenState();
}

class _WhatsAppSettingsScreenState extends State<WhatsAppSettingsScreen> {
  late final WhatsAppSettingsService _service;

  String _gatewayProvider = 'evolution';
  final TextEditingController _evolutionUrlCtrl = TextEditingController();
  final TextEditingController _evolutionKeyCtrl = TextEditingController();
  final TextEditingController _evolutionInstanceCtrl = TextEditingController();

  final TextEditingController _metaPhoneIdCtrl = TextEditingController();
  final TextEditingController _metaTokenCtrl = TextEditingController();
  final TextEditingController _metaTemplateCtrl = TextEditingController();

  bool _enableBilling = false;
  bool _autoSendBilling = false;

  bool _isSaving = false;
  bool _isTesting = false;
  String? _testMessage;
  bool _testSuccess = false;
  bool _obscureKey = true;

  @override
  void initState() {
    super.initState();
    _service = WhatsAppSettingsService();
    _loadFromService();
  }

  void _loadFromService() {
    final s = _service.settings;
    _gatewayProvider = s.gatewayProvider;
    _evolutionUrlCtrl.text = s.evolutionApiUrl;
    _evolutionKeyCtrl.text = s.evolutionApiKey;
    _evolutionInstanceCtrl.text = s.evolutionInstanceName;
    _metaPhoneIdCtrl.text = s.metaPhoneNumberId;
    _metaTokenCtrl.text = s.metaAccessToken;
    _metaTemplateCtrl.text = s.metaTemplateName;
    _enableBilling = s.enableBillingReceipts;
    _autoSendBilling = s.autoSendBillingReceipts;
  }

  @override
  void dispose() {
    _evolutionUrlCtrl.dispose();
    _evolutionKeyCtrl.dispose();
    _evolutionInstanceCtrl.dispose();
    _metaPhoneIdCtrl.dispose();
    _metaTokenCtrl.dispose();
    _metaTemplateCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleTestConnection() async {
    setState(() {
      _isTesting = true;
      _testMessage = null;
    });

    final res = await _service.testEvolutionConnection(
      serverUrl: _evolutionUrlCtrl.text,
      apiKey: _evolutionKeyCtrl.text,
      instanceName: _evolutionInstanceCtrl.text,
    );

    if (mounted) {
      setState(() {
        _isTesting = false;
        _testSuccess = res.success && res.instanceConnected;
        _testMessage = res.message;
      });
    }
  }

  Future<void> _handleSave() async {
    setState(() => _isSaving = true);
    final auth = context.read<AuthProvider>();

    final updated = WhatsAppSettings(
      gatewayProvider: _gatewayProvider,
      evolutionApiUrl: _evolutionUrlCtrl.text.trim(),
      evolutionApiKey: _evolutionKeyCtrl.text.trim(),
      evolutionInstanceName: _evolutionInstanceCtrl.text.trim(),
      metaPhoneNumberId: _metaPhoneIdCtrl.text.trim(),
      metaAccessToken: _metaTokenCtrl.text.trim(),
      metaTemplateName: _metaTemplateCtrl.text.trim(),
      enableBillingReceipts: _enableBilling,
      autoSendBillingReceipts: _autoSendBilling,
      updatedBy: auth.currentUser?.email ?? 'admin',
    );

    final res = await _service.updateSettings(
      updated,
      updatedBy: auth.currentUser?.email ?? 'admin',
    );

    if (mounted) {
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.message),
          backgroundColor: res.success ? const Color(0xFF0F172A) : const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.chat_bubble_outline_rounded, color: Color(0xFF10B981), size: 22),
            SizedBox(width: 10),
            Text('WhatsApp Gateway & Billing Settings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
          ],
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(1),
          child: Divider(height: 1, color: Color(0xFFE2E8F0)),
        ),
      ),
      body: Consumer<WhatsAppSettingsService>(
        builder: (context, service, _) {
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 820),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Cloud Sync Info Banner
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: const Color(0xFFA7F3D0)),
                      ),
                      child: const Row(
                        children: [
                          Icon(Icons.cloud_done_rounded, color: Color(0xFF059669), size: 22),
                          SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Centralized Cloud Configuration',
                                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF065F46)),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Details configured here are saved to Supabase and automatically retrieved by all staff logins. When you disable WhatsApp billing, it instantly disables across all staff screens in real-time.',
                                  style: TextStyle(fontSize: 11.5, color: Color(0xFF047857), height: 1.3),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Section 1: Gateway Selection
                    _buildSectionCard(
                      title: 'Gateway Route',
                      subtitle: 'Choose which gateway powers promotional campaigns and e-bills.',
                      icon: Icons.alt_route_rounded,
                      child: Row(
                        children: [
                          Expanded(
                            child: _buildGatewayOption(
                              id: 'evolution',
                              title: 'Evolution API (Self-Hosted)',
                              badge: 'Free / Unlimited',
                              badgeColor: const Color(0xFF10B981),
                              desc: 'Direct connection to your local server or VPS. Supports free unlimited text & media with anti-ban delay.',
                              isSelected: _gatewayProvider == 'evolution',
                              onTap: () => setState(() => _gatewayProvider = 'evolution'),
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: _buildGatewayOption(
                              id: 'meta',
                              title: 'Meta Cloud API (Official)',
                              badge: 'Official Meta',
                              badgeColor: const Color(0xFF2563EB),
                              desc: 'Official WhatsApp Business Cloud API. Requires verified Meta business account & pre-approved templates.',
                              isSelected: _gatewayProvider == 'meta',
                              onTap: () => setState(() => _gatewayProvider = 'meta'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Section 2: Gateway Credentials
                    if (_gatewayProvider == 'evolution')
                      _buildSectionCard(
                        title: 'Evolution API Server Configuration',
                        subtitle: 'Local network or VPS credentials for your Evolution API v2 instance.',
                        icon: Icons.dns_rounded,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextField(
                              controller: _evolutionUrlCtrl,
                              decoration: _inputDecoration(
                                label: 'Server URL',
                                hint: 'e.g. http://192.168.100.8:8081 or https://wa.yourdomain.com',
                                icon: Icons.link_rounded,
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _evolutionKeyCtrl,
                              obscureText: _obscureKey,
                              decoration: _inputDecoration(
                                label: 'API Key (AUTHENTICATION_API_KEY)',
                                hint: 'e.g. 429644-ABCD-EFGH (From your server .env file)',
                                helper: 'Note: Enter your Evolution authentication key, not a server URL.',
                                icon: Icons.vpn_key_rounded,
                                suffix: IconButton(
                                  icon: Icon(_obscureKey ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                                  onPressed: () => setState(() => _obscureKey = !_obscureKey),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _evolutionInstanceCtrl,
                              decoration: _inputDecoration(
                                label: 'Instance Name',
                                hint: 'e.g. POSWare',
                                icon: Icons.phone_android_rounded,
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Test Connection Feedback Box
                            if (_testMessage != null) ...[
                              Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: _testSuccess ? const Color(0xFFECFDF5) : const Color(0xFFFEF2F2),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _testSuccess ? const Color(0xFFA7F3D0) : const Color(0xFFFECACA)),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      _testSuccess ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                                      size: 20,
                                      color: _testSuccess ? const Color(0xFF059669) : const Color(0xFFDC2626),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Text(
                                        _testMessage!,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                          color: _testSuccess ? const Color(0xFF065F46) : const Color(0xFF991B1B),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),
                            ],

                            // Test Connection Button
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: const Color(0xFF0F172A),
                                side: const BorderSide(color: Color(0xFFCBD5E1)),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                              ),
                              onPressed: _isTesting ? null : _handleTestConnection,
                              icon: _isTesting
                                  ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                  : const Icon(Icons.wifi_tethering_rounded, size: 16),
                              label: Text(_isTesting ? 'Testing Server Connection...' : 'Test Connection & WhatsApp Status'),
                            ),
                          ],
                        ),
                      )
                    else
                      _buildSectionCard(
                        title: 'Meta Cloud API Credentials',
                        subtitle: 'Official WhatsApp Business Platform credentials.',
                        icon: Icons.shield_outlined,
                        child: Column(
                          children: [
                            TextField(
                              controller: _metaPhoneIdCtrl,
                              decoration: _inputDecoration(
                                label: 'Phone Number ID',
                                hint: 'e.g. 109876543210987',
                                icon: Icons.badge_outlined,
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _metaTokenCtrl,
                              obscureText: _obscureKey,
                              decoration: _inputDecoration(
                                label: 'System User Permanent Access Token',
                                hint: 'EAAB...',
                                icon: Icons.key_rounded,
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _metaTemplateCtrl,
                              decoration: _inputDecoration(
                                label: 'Approved Template Name (Optional)',
                                hint: 'e.g. order_receipt',
                                icon: Icons.text_snippet_outlined,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 16),

                    // Section 3: WhatsApp e-Billing Master Controls
                    _buildSectionCard(
                      title: 'WhatsApp e-Billing (Paperless Receipts)',
                      subtitle: 'Master switch to control digital bill dispatch across all staff tablets and terminals.',
                      icon: Icons.receipt_long_rounded,
                      child: Column(
                        children: [
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Enable WhatsApp Billing across all Staff Terminals',
                              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                            ),
                            subtitle: const Text(
                              'When ON, staff can send digital bills to customer WhatsApp numbers. When OFF, the WhatsApp bill button disappears from all staff screens instantly.',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                            value: _enableBilling,
                            activeThumbColor: const Color(0xFF10B981),
                            onChanged: (val) => setState(() => _enableBilling = val),
                          ),
                          const Divider(height: 20, color: Color(0xFFF1F5F9)),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Auto-Send WhatsApp e-Bill on Payment Settlement',
                              style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                            ),
                            subtitle: const Text(
                              'Automatically sends an itemized e-bill to the customer when payment is completed (only if a phone number was recorded for that order).',
                              style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                            ),
                            value: _autoSendBilling && _enableBilling,
                            activeThumbColor: const Color(0xFF10B981),
                            onChanged: _enableBilling
                                ? (val) => setState(() => _autoSendBilling = val)
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Save Action Button
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: _isSaving ? null : _handleSave,
                          icon: _isSaving
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                              : const Icon(Icons.cloud_upload_rounded, size: 18),
                          label: Text(
                            _isSaving ? 'Saving & Syncing...' : 'Save Settings to Cloud',
                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSectionCard({
    required String title,
    required String subtitle,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withAlpha(5),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: const Color(0xFF0F172A), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0F172A))),
                    Text(subtitle, style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          child,
        ],
      ),
    );
  }

  Widget _buildGatewayOption({
    required String id,
    required String title,
    required String badge,
    required Color badgeColor,
    required String desc,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFF0FDF4) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? const Color(0xFF10B981) : const Color(0xFFE2E8F0),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: isSelected ? const Color(0xFF065F46) : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  decoration: BoxDecoration(
                    color: badgeColor.withAlpha(25),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    badge,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: badgeColor),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              desc,
              style: const TextStyle(fontSize: 11, color: Color(0xFF64748B), height: 1.3),
            ),
          ],
        ),
      ),
    );
  }

  InputDecoration _inputDecoration({
    required String label,
    required String hint,
    required IconData icon,
    String? helper,
    Widget? suffix,
  }) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      helperText: helper,
      helperStyle: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
      prefixIcon: Icon(icon, size: 18, color: const Color(0xFF64748B)),
      suffixIcon: suffix,
      filled: true,
      fillColor: const Color(0xFFF8FAFC),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFFCBD5E1))),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: Color(0xFF10B981), width: 1.6)),
    );
  }
}
