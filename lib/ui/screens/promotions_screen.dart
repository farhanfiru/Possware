import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/services/promotion_service.dart';
import '../../core/services/whatsapp_settings_service.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/customer.dart';
import '../../data/models/promotion.dart';
import '../../providers/auth_provider.dart';

class PromotionsScreen extends StatefulWidget {
  const PromotionsScreen({super.key});

  @override
  State<PromotionsScreen> createState() => _PromotionsScreenState();
}

class _PromotionsScreenState extends State<PromotionsScreen> with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final PromotionService _promotionService = PromotionService();

  // Campaign Form Controllers - Start Empty per user request
  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _messageController = TextEditingController();

  // Audience State
  String _targetAudience = 'all'; // 'all', 'visited_once', 'custom'
  List<Customer> _allCustomers = [];
  final Set<String> _selectedCustomerPhones = {};
  bool _isLoadingCustomers = true;
  bool _isBroadcasting = false;

  // Custom Select Filters (Customizable Spend & Inactive Days)
  final TextEditingController _minSpendController = TextEditingController();
  final TextEditingController _inactiveDaysController = TextEditingController();

  // Campaign History
  List<PromotionCampaign> _campaignHistory = [];
  bool _isLoadingHistory = false;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == 1 && !_tabController.indexIsChanging) {
        _loadHistory();
      }
    });
    _loadCustomers();
    _loadHistory();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _titleController.dispose();
    _messageController.dispose();
    _minSpendController.dispose();
    _inactiveDaysController.dispose();
    super.dispose();
  }

  Future<void> _loadCustomers() async {
    setState(() => _isLoadingCustomers = true);
    try {
      final response = await Supabase.instance.client
          .from('customers')
          .select('*')
          .order('last_order_at', ascending: false)
          .timeout(const Duration(seconds: 10));

      final List<dynamic> data = response as List<dynamic>;
      final list = data.map((j) => Customer.fromJson(j as Map<String, dynamic>)).toList();

      if (mounted) {
        setState(() {
          _allCustomers = list;
          _isLoadingCustomers = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _isLoadingCustomers = false);
    }
  }

  Future<void> _loadHistory() async {
    setState(() => _isLoadingHistory = true);
    final history = await _promotionService.fetchCampaigns();
    if (mounted) {
      setState(() {
        _campaignHistory = history;
        _isLoadingHistory = false;
      });
    }
  }

  List<Customer> get _filteredRecipients {
    switch (_targetAudience) {
      case 'all':
        return _allCustomers;
      case 'visited_once':
        return _allCustomers.where((c) => c.totalOrders == 1).toList();
      case 'custom':
        final minSpend = double.tryParse(_minSpendController.text.trim());
        final inactiveDays = int.tryParse(_inactiveDaysController.text.trim());

        final hasSpendFilter = minSpend != null && minSpend > 0;
        final hasInactiveFilter = inactiveDays != null && inactiveDays > 0;
        final hasManualList = _selectedCustomerPhones.isNotEmpty;

        // If no filters and no manual customers picked, return empty list
        if (!hasSpendFilter && !hasInactiveFilter && !hasManualList) {
          return [];
        }

        return _allCustomers.where((c) {
          // If customer explicitly handpicked in dialog, include them
          if (hasManualList && _selectedCustomerPhones.contains(c.phone)) {
            return true;
          }

          // If criteria are configured
          if (hasSpendFilter || hasInactiveFilter) {
            if (hasSpendFilter && c.totalSpent < minSpend) {
              return false;
            }
            if (hasInactiveFilter) {
              final cutoff = DateTime.now().subtract(Duration(days: inactiveDays));
              if (c.lastOrderAt != null && c.lastOrderAt!.isAfter(cutoff)) {
                return false;
              }
            }
            return true;
          }

          return false;
        }).toList();
      default:
        return _allCustomers;
    }
  }

  void _insertTag(String tag) {
    final text = _messageController.text;
    final selection = _messageController.selection;
    if (selection.isValid && selection.start >= 0) {
      final newText = text.replaceRange(selection.start, selection.end, tag);
      _messageController.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: selection.start + tag.length),
      );
    } else {
      _messageController.text += (text.isEmpty ? '' : ' ') + tag;
    }
    setState(() {});
  }

  void _applyPreset(String title, String message) {
    setState(() {
      _titleController.text = title;
      _messageController.text = message;
    });
  }

  void _showCustomRecipientPicker() {
    final searchCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setPickerState) {
            final query = searchCtrl.text.trim().toLowerCase();
            final displayList = _allCustomers.where((c) {
              if (query.isEmpty) return true;
              return c.name.toLowerCase().contains(query) || c.phone.contains(query);
            }).toList();

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 520,
                height: 600,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.people_outline_rounded, color: AppTheme.primary, size: 22),
                        const SizedBox(width: 8),
                        const Text(
                          'Select Recipients',
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            setPickerState(() {
                              if (_selectedCustomerPhones.length == _allCustomers.length) {
                                _selectedCustomerPhones.clear();
                              } else {
                                _selectedCustomerPhones.addAll(_allCustomers.map((c) => c.phone));
                              }
                            });
                            setState(() {});
                          },
                          child: Text(
                            _selectedCustomerPhones.length == _allCustomers.length ? 'Deselect All' : 'Select All',
                            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppTheme.primary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: searchCtrl,
                      onChanged: (_) => setPickerState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search by customer name or phone...',
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: displayList.length,
                        separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                        itemBuilder: (context, i) {
                          final c = displayList[i];
                          final isChecked = _selectedCustomerPhones.contains(c.phone);
                          return CheckboxListTile(
                            dense: true,
                            activeColor: AppTheme.primary,
                            value: isChecked,
                            title: Text(c.displayName, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5)),
                            subtitle: Text('${c.phone} • ${c.totalOrders} Orders • ₹${c.totalSpent.toStringAsFixed(0)}', style: const TextStyle(fontSize: 11.5, color: Colors.grey)),
                            onChanged: (val) {
                              setPickerState(() {
                                if (val == true) {
                                  _selectedCustomerPhones.add(c.phone);
                                } else {
                                  _selectedCustomerPhones.remove(c.phone);
                                }
                              });
                              setState(() {});
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: AppTheme.primary,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                          ),
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: Text('Done (${_selectedCustomerPhones.length} Selected)'),
                        ),
                      ],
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

  void _showSelectedRecipientsModal(List<Customer> selectedList) {
    final searchCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final query = searchCtrl.text.trim().toLowerCase();
            final displayList = selectedList.where((c) {
              if (query.isEmpty) return true;
              return c.name.toLowerCase().contains(query) || c.phone.contains(query);
            }).toList();

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              child: Container(
                width: 560,
                height: 620,
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: const Icon(Icons.people_alt_rounded, color: AppTheme.primary, size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Selected Recipients (${selectedList.length})',
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF0F172A),
                                ),
                              ),
                              Text(
                                'Audience: ${_getTargetAudienceLabel(_targetAudience)}',
                                style: const TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.of(ctx).pop(),
                          icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                          splashRadius: 20,
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Search field
                    TextField(
                      controller: searchCtrl,
                      onChanged: (_) => setModalState(() {}),
                      decoration: InputDecoration(
                        hintText: 'Search within selected by name or phone...',
                        hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 18),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Customer list
                    Expanded(
                      child: displayList.isEmpty
                          ? Center(
                              child: Text(
                                query.isEmpty ? 'No recipients selected.' : 'No results found for "$query"',
                                style: const TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                              ),
                            )
                          : ListView.separated(
                              itemCount: displayList.length,
                              separatorBuilder: (_, __) => const Divider(height: 1, color: Color(0xFFF1F5F9)),
                              itemBuilder: (context, i) {
                                final c = displayList[i];
                                return Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                  child: Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 18,
                                        backgroundColor: const Color(0xFFF1F5F9),
                                        child: Text(
                                          c.displayName.isNotEmpty ? c.displayName[0].toUpperCase() : '?',
                                          style: const TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.bold,
                                            color: Color(0xFF0F172A),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              c.displayName,
                                              style: const TextStyle(
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w600,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Row(
                                              children: [
                                                const Icon(Icons.phone_outlined, size: 12, color: Color(0xFF64748B)),
                                                const SizedBox(width: 4),
                                                Text(
                                                  c.phone,
                                                  style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
                                                ),
                                                const SizedBox(width: 10),
                                                Text(
                                                  '• Last: ${c.lastOrderAt != null ? DateFormat('dd MMM yyyy').format(c.lastOrderAt!) : 'N/A'}',
                                                  style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFF8FAFC),
                                              borderRadius: BorderRadius.circular(6),
                                              border: Border.all(color: const Color(0xFFCBD5E1)),
                                            ),
                                            child: Text(
                                              '₹${c.totalSpent.toStringAsFixed(0)}',
                                              style: const TextStyle(
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: Color(0xFF0F172A),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${c.totalOrders} order${c.totalOrders == 1 ? '' : 's'}',
                                            style: const TextStyle(fontSize: 10.5, color: Color(0xFF64748B)),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                    ),
                    const SizedBox(height: 14),

                    // Footer
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          '${selectedList.length} total customer(s) queued for broadcast',
                          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: Color(0xFF64748B)),
                        ),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF0F172A),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                          ),
                          onPressed: () => Navigator.of(ctx).pop(),
                          child: const Text('Close'),
                        ),
                      ],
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

  void _confirmAndBroadcast() {
    final recipients = _filteredRecipients;
    if (recipients.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select at least 1 recipient to broadcast.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final title = _titleController.text.trim();
    final message = _messageController.text.trim();

    if (title.isEmpty || message.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter both campaign title and message text.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    final wsSettings = WhatsAppSettingsService().settings;

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Row(
          children: [
            Icon(Icons.campaign_rounded, color: AppTheme.primary, size: 24),
            SizedBox(width: 10),
            Text('Confirm Broadcast Campaign', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Campaign: "$title"', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13.5)),
            const SizedBox(height: 6),
            Text('Target Audience: ${_getTargetAudienceLabel(_targetAudience)}', style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B))),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFFE2E8F0)),
              ),
              child: Row(
                children: [
                  const Icon(Icons.send_rounded, color: AppTheme.primary, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Ready to dispatch personalized message to ${recipients.length} customer(s) via ${wsSettings.isEvolution ? "Evolution API (Self-Hosted)" : "Meta WhatsApp Cloud API"}.',
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: AppTheme.primary,
              foregroundColor: Colors.white,
            ),
            icon: const Icon(Icons.send_rounded, size: 16),
            label: const Text('Start Broadcast'),
            onPressed: () async {
              Navigator.of(ctx).pop();
              await _executeBroadcast(title, message, recipients);
            },
          ),
        ],
      ),
    );
  }

  Future<void> _executeBroadcast(String title, String message, List<Customer> recipients) async {
    setState(() => _isBroadcasting = true);

    final auth = context.read<AuthProvider>();
    final wsSettings = WhatsAppSettingsService().settings;
    final gatewayProvider = wsSettings.gatewayProvider;

    final Map<String, dynamic> gatewayConfig = {};
    if (gatewayProvider == 'evolution') {
      if (wsSettings.evolutionApiUrl.isNotEmpty) gatewayConfig['evolution_api_url'] = wsSettings.evolutionApiUrl;
      if (wsSettings.evolutionApiKey.isNotEmpty) gatewayConfig['evolution_api_key'] = wsSettings.evolutionApiKey;
      if (wsSettings.evolutionInstanceName.isNotEmpty) gatewayConfig['evolution_instance_name'] = wsSettings.evolutionInstanceName;
    } else {
      if (wsSettings.metaPhoneNumberId.isNotEmpty) gatewayConfig['meta_phone_number_id'] = wsSettings.metaPhoneNumberId;
      if (wsSettings.metaAccessToken.isNotEmpty) gatewayConfig['meta_access_token'] = wsSettings.metaAccessToken;
      if (wsSettings.metaTemplateName.isNotEmpty) gatewayConfig['meta_template_name'] = wsSettings.metaTemplateName;
    }

    final result = await _promotionService.broadcastCampaign(
      title: title,
      messageText: message,
      targetAudience: _targetAudience,
      recipients: recipients,
      gatewayProvider: gatewayProvider,
      gatewayConfig: gatewayConfig.isNotEmpty ? gatewayConfig : null,
      createdBy: auth.currentUser?.email ?? 'admin',
    );

    if (mounted) {
      setState(() {
        _isBroadcasting = false;
        // User request: When press broadcast campaign everything should be empty
        if (result.success) {
          _titleController.clear();
          _messageController.clear();
          _selectedCustomerPhones.clear();
          _minSpendController.clear();
          _inactiveDaysController.clear();
        }
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.message),
          backgroundColor: result.success ? const Color(0xFF0F172A) : const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
        ),
      );

      _loadHistory();
      _tabController.animateTo(1);
    }
  }

  String _getTargetAudienceLabel(String key) {
    switch (key) {
      case 'all':
        return 'All Customers';
      case 'visited_once':
        return 'Customers Who Visited Once';
      case 'custom':
        return 'Custom Select';
      default:
        return key;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF0F172A), size: 20),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'WhatsApp Promotions & Campaigns',
              style: TextStyle(
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF0F172A),
                letterSpacing: -0.2,
              ),
            ),
            SizedBox(height: 1),
            Text(
              'Broadcast announcements, festive wishes & offers to customer WhatsApp numbers',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w400,
                color: Color(0xFF64748B),
              ),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: Container(
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
            ),
            child: TabBar(
              controller: _tabController,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: AppTheme.primary,
              indicatorWeight: 2.5,
              labelColor: AppTheme.primary,
              unselectedLabelColor: const Color(0xFF64748B),
              labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              unselectedLabelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w500),
              tabs: const [
                Tab(iconMargin: EdgeInsets.zero, text: 'Create Campaign'),
                Tab(iconMargin: EdgeInsets.zero, text: 'Campaign History'),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _buildCreateCampaignTab(),
          _buildCampaignHistoryTab(),
        ],
      ),
    );
  }

  Widget _buildCreateCampaignTab() {
    final recipients = _filteredRecipients;
    final visitedOnceCount = _allCustomers.where((c) => c.totalOrders == 1).length;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left: Composer & Form Controls
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 1. Campaign Title
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.surfaceBorder),
                    boxShadow: AppTheme.shadowSoft,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Campaign Title',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _titleController,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'e.g. Weekend Special Shawaya Offer',
                          hintStyle: const TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: AppTheme.primary, width: 1.5),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 2. Audience Selector
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.surfaceBorder),
                    boxShadow: AppTheme.shadowSoft,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.group_outlined, size: 18, color: Color(0xFF0F172A)),
                          const SizedBox(width: 8),
                          const Text(
                            'Target Audience',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                          ),
                          const Spacer(),
                          // Clickable Professional Recipient Count Pill
                          Tooltip(
                            message: recipients.isEmpty
                                ? 'No recipients selected'
                                : 'Click to view all ${recipients.length} selected recipients',
                            child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                onTap: recipients.isEmpty
                                    ? null
                                    : () => _showSelectedRecipientsModal(recipients),
                                borderRadius: BorderRadius.circular(8),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 150),
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color: recipients.isEmpty ? const Color(0xFFF1F5F9) : const Color(0xFFF8FAFC),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: recipients.isEmpty ? const Color(0xFFCBD5E1) : const Color(0xFF94A3B8),
                                    ),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.people_alt_outlined,
                                        size: 13,
                                        color: recipients.isEmpty ? const Color(0xFF64748B) : const Color(0xFF0F172A),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        _isLoadingCustomers ? 'Loading...' : '${recipients.length} Selected',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: recipients.isEmpty ? const Color(0xFF64748B) : const Color(0xFF0F172A),
                                        ),
                                      ),
                                      if (recipients.isNotEmpty) ...[
                                        const SizedBox(width: 5),
                                        const Icon(Icons.visibility_outlined, size: 13, color: Color(0xFF64748B)),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildAudienceChip('all', 'All (${_allCustomers.length})', Icons.people_outline_rounded),
                          _buildAudienceChip('visited_once', 'Visited Once ($visitedOnceCount)', Icons.person_outline_rounded),
                          _buildAudienceChip('custom', 'Custom Select', Icons.tune_rounded),
                        ],
                      ),

                      // Customizable Filter Section inside Custom Select
                      if (_targetAudience == 'custom') ...[
                        Container(
                          margin: const EdgeInsets.only(top: 14),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8FAFC),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFFCBD5E1)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  const Icon(Icons.tune_rounded, size: 15, color: Color(0xFF0F172A)),
                                  const SizedBox(width: 6),
                                  const Text(
                                    'Custom Audience Rules',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                                  ),
                                  const Spacer(),
                                  if (_minSpendController.text.isNotEmpty ||
                                      _inactiveDaysController.text.isNotEmpty ||
                                      _selectedCustomerPhones.isNotEmpty)
                                    GestureDetector(
                                      onTap: () {
                                        setState(() {
                                          _minSpendController.clear();
                                          _inactiveDaysController.clear();
                                          _selectedCustomerPhones.clear();
                                        });
                                      },
                                      child: const Text(
                                        'Reset',
                                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppTheme.primary),
                                      ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 12),
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Customizable Min Spend
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Min Spend (₹)',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                        ),
                                        const SizedBox(height: 4),
                                        TextField(
                                          controller: _minSpendController,
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setState(() {}),
                                          decoration: InputDecoration(
                                            hintText: 'e.g. 500',
                                            hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                            isDense: true,
                                            prefixIconConstraints: const BoxConstraints(minWidth: 28, minHeight: 0),
                                            prefixIcon: const Padding(
                                              padding: EdgeInsets.only(left: 8, right: 2),
                                              child: Text('₹', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: Color(0xFF64748B))),
                                            ),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                            filled: true,
                                            fillColor: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Customizable Inactive Days
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Inactive Days',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                        ),
                                        const SizedBox(height: 4),
                                        TextField(
                                          controller: _inactiveDaysController,
                                          keyboardType: TextInputType.number,
                                          onChanged: (_) => setState(() {}),
                                          decoration: InputDecoration(
                                            hintText: 'e.g. 14',
                                            hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                                            isDense: true,
                                            prefixIcon: const Icon(Icons.history_rounded, size: 16, color: Color(0xFF64748B)),
                                            contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                                            filled: true,
                                            fillColor: Colors.white,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  // Pick Specific Customers Modal Trigger
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        const Text(
                                          'Handpick',
                                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                        ),
                                        const SizedBox(height: 4),
                                        SizedBox(
                                          height: 38,
                                          width: double.infinity,
                                          child: OutlinedButton.icon(
                                            style: OutlinedButton.styleFrom(
                                              padding: const EdgeInsets.symmetric(horizontal: 8),
                                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                                              backgroundColor: Colors.white,
                                            ),
                                            onPressed: _showCustomRecipientPicker,
                                            icon: const Icon(Icons.checklist_rounded, size: 15, color: Color(0xFF0F172A)),
                                            label: Text(
                                              _selectedCustomerPhones.isEmpty
                                                  ? 'Pick List'
                                                  : '${_selectedCustomerPhones.length} Picked',
                                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF0F172A)),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  const Text('Quick fills:', style: TextStyle(fontSize: 10.5, color: Color(0xFF64748B))),
                                  _buildQuickFilterPill('₹500+ Spenders', () {
                                    _minSpendController.text = '500';
                                    setState(() {});
                                  }),
                                  _buildQuickFilterPill('₹1000+ Spenders', () {
                                    _minSpendController.text = '1000';
                                    setState(() {});
                                  }),
                                  _buildQuickFilterPill('Inactive 14+ Days', () {
                                    _inactiveDaysController.text = '14';
                                    setState(() {});
                                  }),
                                  _buildQuickFilterPill('Inactive 30+ Days', () {
                                    _inactiveDaysController.text = '30';
                                    setState(() {});
                                  }),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // 3. Message Template Composer
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppTheme.surfaceBorder),
                    boxShadow: AppTheme.shadowSoft,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Text(
                            'Message Template',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0F172A)),
                          ),
                          const Spacer(),
                          const Text('Dynamic Tags:', style: TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                          const SizedBox(width: 8),
                          _buildDynamicTagChip('{name}'),
                          const SizedBox(width: 6),
                          _buildDynamicTagChip('{restaurant}'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: _messageController,
                        maxLines: 5,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: 'Type your promotional WhatsApp message here...\nUse dynamic tags like {name} and {restaurant} for automated customer personalization.',
                          hintStyle: const TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: const BorderSide(color: AppTheme.primary, width: 1.5),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Quick Presets
                      const Text(
                        'Quick Template Presets:',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF64748B)),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          _buildPresetChip(
                            'Weekend Deal',
                            'Weekend Special 🍗',
                            'Hi {name}! Treat yourself this weekend at {restaurant} with our special grilled Shawaya and exclusive food court delights. Dine-in or parcel available!',
                          ),
                          _buildPresetChip(
                            'Festival Greeting',
                            'Festive Wishes 🎉',
                            'Warm festive wishes to you and your family from {restaurant}! Visit us today for delicious celebrations.',
                          ),
                          _buildPresetChip(
                            'We Miss You',
                            'We Miss You ✨',
                            'Hello {name}! We haven\'t seen you lately at {restaurant}. Visit us this week and enjoy your favorite dishes hot and fresh!',
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),

                // Action Bar (Test send button removed per user request)
                Row(
                  children: [
                    const Icon(Icons.shield_outlined, size: 14, color: Color(0xFF64748B)),
                    const SizedBox(width: 6),
                    const Text(
                      'Automated customer personalization • Delivery logs tracked',
                      style: TextStyle(fontSize: 11.5, color: Color(0xFF64748B)),
                    ),
                    const Spacer(),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        elevation: 0,
                      ),
                      onPressed: _isBroadcasting ? null : _confirmAndBroadcast,
                      icon: _isBroadcasting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                            )
                          : const Icon(Icons.campaign_rounded, size: 18),
                      label: Text(
                        _isBroadcasting ? 'Broadcasting...' : 'Broadcast Campaign (${recipients.length})',
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 24),

          // Right: Live Phone Mockup Preview
          Expanded(
            flex: 4,
            child: _buildPhonePreview(),
          ),
        ],
      ),
    );
  }

  Widget _buildAudienceChip(String key, String label, IconData icon) {
    final isSelected = _targetAudience == key;
    return InkWell(
      onTap: () => setState(() => _targetAudience = key),
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF0F172A) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected ? const Color(0xFF0F172A) : const Color(0xFFCBD5E1),
            width: isSelected ? 1.5 : 1,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.12),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? Colors.white : const Color(0xFF475569),
            ),
            const SizedBox(width: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : const Color(0xFF1E293B),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDynamicTagChip(String tag) {
    return InkWell(
      onTap: () => _insertTag(tag),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.add_rounded, size: 12, color: Color(0xFF475569)),
            const SizedBox(width: 4),
            Text(
              tag,
              style: const TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
                color: Color(0xFF0F172A),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQuickFilterPill(String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Text(
          label,
          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w500, color: Color(0xFF334155)),
        ),
      ),
    );
  }

  Widget _buildPresetChip(String label, String title, String body) {
    return InkWell(
      onTap: () => _applyPreset(title, body),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: const Color(0xFFCBD5E1)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.bolt_rounded, size: 13, color: Color(0xFF475569)),
            const SizedBox(width: 4),
            Text(
              label,
              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Color(0xFF1E293B)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPhonePreview() {
    final rawText = _messageController.text;
    final hasMessage = rawText.trim().isNotEmpty;
    final previewText = rawText
        .replaceAll('{name}', 'Farhan')
        .replaceAll('{restaurant}', 'Chembikkal Food Court');

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppTheme.surfaceBorder),
        boxShadow: AppTheme.shadowSoft,
      ),
      child: Column(
        children: [
          // Mockup Header
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: const BoxDecoration(
              color: Color(0xFF075E54),
              borderRadius: BorderRadius.vertical(top: Radius.circular(19)),
            ),
            child: const Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: Colors.white,
                  child: Icon(Icons.storefront_rounded, size: 18, color: Color(0xFF075E54)),
                ),
                SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Chembikkal Food Court',
                        style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13),
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text('Online', style: TextStyle(color: Color(0xFFD1FAE5), fontSize: 10)),
                    ],
                  ),
                ),
                Icon(Icons.videocam_rounded, color: Colors.white, size: 18),
                SizedBox(width: 12),
                Icon(Icons.call_rounded, color: Colors.white, size: 16),
              ],
            ),
          ),

          // Chat Area Wallpaper
          Container(
            height: 380,
            padding: const EdgeInsets.all(14),
            color: const Color(0xFFEFEAE2),
            child: Align(
              alignment: Alignment.topLeft,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 290),
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                decoration: BoxDecoration(
                  color: hasMessage ? const Color(0xFFE7FED9) : Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: const [
                    BoxShadow(color: Colors.black12, blurRadius: 2, offset: Offset(0, 1)),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasMessage
                          ? previewText
                          : 'Message preview will appear here...\n\nType your message or click a template preset on the left.',
                      style: TextStyle(
                        fontSize: 13,
                        color: hasMessage ? const Color(0xFF111827) : const Color(0xFF94A3B8),
                        fontStyle: hasMessage ? FontStyle.normal : FontStyle.italic,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          DateFormat('hh:mm a').format(DateTime.now()),
                          style: const TextStyle(fontSize: 9.5, color: Color(0xFF6B7280)),
                        ),
                        const SizedBox(width: 4),
                        const Icon(Icons.done_all_rounded, size: 14, color: Color(0xFF3B82F6)),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Mockup Input Bar
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: const BoxDecoration(
              color: Color(0xFFF0F2F5),
              borderRadius: BorderRadius.vertical(bottom: Radius.circular(19)),
            ),
            child: Row(
              children: [
                const Icon(Icons.emoji_emotions_outlined, color: Color(0xFF64748B), size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Text('Message', style: TextStyle(color: Colors.grey, fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                const CircleAvatar(
                  radius: 15,
                  backgroundColor: Color(0xFF00A884),
                  child: Icon(Icons.mic_rounded, color: Colors.white, size: 16),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCampaignHistoryTab() {
    if (_isLoadingHistory) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.5));
    }

    if (_campaignHistory.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.campaign_outlined, size: 54, color: Colors.grey),
            const SizedBox(height: 12),
            const Text('No promotion campaigns yet', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            const Text('Create and broadcast your first WhatsApp campaign to see logs here.', style: TextStyle(color: Colors.grey, fontSize: 12)),
          ],
        ),
      );
    }

    final dateFormatter = DateFormat('dd MMM yyyy, hh:mm a');

    return RefreshIndicator(
      onRefresh: _loadHistory,
      child: ListView.separated(
        padding: const EdgeInsets.all(20),
        itemCount: _campaignHistory.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, i) {
          final campaign = _campaignHistory[i];
          final isCompleted = campaign.status == 'completed';

          return Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppTheme.surfaceBorder),
              boxShadow: AppTheme.shadowSoft,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: isCompleted ? const Color(0xFFF1F5F9) : const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        isCompleted ? Icons.check_circle_outline_rounded : Icons.schedule_rounded,
                        color: isCompleted ? const Color(0xFF0F172A) : const Color(0xFFB45309),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(campaign.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                          Text(
                            '${campaign.targetAudienceLabel} • ${campaign.gatewayLabel} • ${dateFormatter.format(campaign.createdAt)}',
                            style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: isCompleted ? const Color(0xFFF1F5F9) : const Color(0xFFFFFBEB),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: isCompleted ? const Color(0xFFCBD5E1) : const Color(0xFFFDE68A)),
                      ),
                      child: Text(
                        '${campaign.sentCount} / ${campaign.totalRecipients} Sent',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: isCompleted ? const Color(0xFF0F172A) : const Color(0xFFB45309),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Text(
                    campaign.messageText,
                    style: const TextStyle(fontSize: 12, color: Color(0xFF334155)),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
