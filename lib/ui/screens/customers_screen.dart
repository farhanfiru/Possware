import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/customer.dart';

enum CustomerSortOption {
  recent('Recently Active', Icons.schedule_rounded),
  oldest('Oldest Activity', Icons.history_rounded),
  mostOrders('Most Orders', Icons.format_list_numbered_rounded),
  leastOrders('Fewest Orders', Icons.numbers_rounded),
  highestSpend('Highest Spend (₹)', Icons.trending_up_rounded),
  lowestSpend('Lowest Spend (₹)', Icons.trending_down_rounded),
  nameAZ('Name (A - Z)', Icons.sort_by_alpha_rounded),
  nameZA('Name (Z - A)', Icons.sort_by_alpha_rounded);

  final String label;
  final IconData icon;
  const CustomerSortOption(this.label, this.icon);
}

enum CustomerFilterType {
  all('All'),
  repeat('Repeat Customers'),
  single('Single Order'),
  highSpenders('High Spenders (₹500+)');

  final String label;
  const CustomerFilterType(this.label);
}

class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final TextEditingController _searchController = TextEditingController();
  List<Customer> _allCustomers = [];
  bool _isLoading = true;
  String? _errorMessage;
  RealtimeChannel? _customersChannel;

  CustomerSortOption _sortOption = CustomerSortOption.recent;
  CustomerFilterType _filterType = CustomerFilterType.all;

  @override
  void initState() {
    super.initState();
    _fetchCustomers();
    _setupRealtime();
  }

  @override
  void dispose() {
    _customersChannel?.unsubscribe();
    _searchController.dispose();
    super.dispose();
  }

  void _setupRealtime() {
    try {
      _customersChannel = Supabase.instance.client
          .channel('public:customers_realtime')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'customers',
            callback: (payload) {
              _handleRealtimeCustomerChange(payload);
            },
          )
          .subscribe();
    } catch (e) {
      debugPrint('[CustomersScreen] Realtime subscription error: $e');
    }
  }

  void _handleRealtimeCustomerChange(PostgresChangePayload payload) {
    if (!mounted) return;
    try {
      final eventType = payload.eventType;
      if (eventType == PostgresChangeEvent.insert || eventType == PostgresChangeEvent.update) {
        final record = payload.newRecord;
        if (record.isNotEmpty) {
          final customer = Customer.fromJson(record);
          final existingIdx = _allCustomers.indexWhere((c) => c.phone == customer.phone);
          setState(() {
            if (existingIdx >= 0) {
              _allCustomers[existingIdx] = customer;
            } else {
              _allCustomers.insert(0, customer);
            }
          });
        }
      } else if (eventType == PostgresChangeEvent.delete) {
        final record = payload.oldRecord;
        final phone = record['phone']?.toString();
        if (phone != null && phone.isNotEmpty) {
          setState(() {
            _allCustomers.removeWhere((c) => c.phone == phone);
          });
        }
      }
      // Re-fetch in the background to ensure aggregates and sorting are fully in sync
      _fetchCustomers(silent: true);
    } catch (e) {
      debugPrint('[CustomersScreen] Realtime handler error: $e');
      _fetchCustomers(silent: true);
    }
  }

  Future<void> _fetchCustomers({bool silent = false}) async {
    if (!silent && _allCustomers.isEmpty) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final client = Supabase.instance.client;
      final response = await client
          .from('customers')
          .select('*')
          .order('last_order_at', ascending: false)
          .timeout(const Duration(seconds: 10));

      final List<dynamic> data = response as List<dynamic>;
      final list = data.map((j) => Customer.fromJson(j as Map<String, dynamic>)).toList();

      if (mounted) {
        setState(() {
          _allCustomers = list;
          _isLoading = false;
          _errorMessage = null;
        });
      }
    } catch (e) {
      if (mounted) {
        if (_allCustomers.isEmpty) {
          setState(() {
            _errorMessage = 'Failed to load customers: $e';
            _isLoading = false;
          });
        }
      }
    }
  }

  List<Customer> get _processedCustomers {
    final query = _searchController.text.trim().toLowerCase();

    // 1. Text Search Filter
    var list = _allCustomers.where((c) {
      if (query.isEmpty) return true;
      return c.name.toLowerCase().contains(query) || c.phone.toLowerCase().contains(query);
    }).toList();

    // 2. Segment Filter
    switch (_filterType) {
      case CustomerFilterType.all:
        break;
      case CustomerFilterType.repeat:
        list = list.where((c) => c.totalOrders > 1).toList();
        break;
      case CustomerFilterType.single:
        list = list.where((c) => c.totalOrders <= 1).toList();
        break;
      case CustomerFilterType.highSpenders:
        list = list.where((c) => c.totalSpent >= 500).toList();
        break;
    }

    // 3. Sorting
    switch (_sortOption) {
      case CustomerSortOption.recent:
        list.sort((a, b) {
          final aTime = a.lastOrderAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = b.lastOrderAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bTime.compareTo(aTime);
        });
        break;
      case CustomerSortOption.oldest:
        list.sort((a, b) {
          final aTime = a.lastOrderAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bTime = b.lastOrderAt ?? DateTime.fromMillisecondsSinceEpoch(0);
          return aTime.compareTo(bTime);
        });
        break;
      case CustomerSortOption.mostOrders:
        list.sort((a, b) => b.totalOrders.compareTo(a.totalOrders));
        break;
      case CustomerSortOption.leastOrders:
        list.sort((a, b) => a.totalOrders.compareTo(b.totalOrders));
        break;
      case CustomerSortOption.highestSpend:
        list.sort((a, b) => b.totalSpent.compareTo(a.totalSpent));
        break;
      case CustomerSortOption.lowestSpend:
        list.sort((a, b) => a.totalSpent.compareTo(b.totalSpent));
        break;
      case CustomerSortOption.nameAZ:
        list.sort((a, b) => a.displayName.toLowerCase().compareTo(b.displayName.toLowerCase()));
        break;
      case CustomerSortOption.nameZA:
        list.sort((a, b) => b.displayName.toLowerCase().compareTo(a.displayName.toLowerCase()));
        break;
    }

    return list;
  }

  @override
  Widget build(BuildContext context) {
    final processed = _processedCustomers;
    final totalCustomersCount = _allCustomers.length;
    final totalOrdersCount = _allCustomers.fold<int>(0, (sum, c) => sum + c.totalOrders);
    final totalSpentSum = _allCustomers.fold<double>(0.0, (sum, c) => sum + c.totalSpent);

    final repeatCount = _allCustomers.where((c) => c.totalOrders > 1).length;
    final singleCount = _allCustomers.where((c) => c.totalOrders <= 1).length;
    final highSpendersCount = _allCustomers.where((c) => c.totalSpent >= 500).length;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Title & Action Bar
              Row(
                children: [
                  const Icon(Icons.people_alt_rounded, color: AppTheme.primary, size: 28),
                  const SizedBox(width: 10),
                  const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Customers Directory',
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTheme.textPrimary,
                          letterSpacing: -0.4,
                        ),
                      ),
                      Text(
                        'Registered guest profiles, contact numbers & order insights',
                        style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                      ),
                    ],
                  ),
                  const Spacer(),
                  IconButton.filledTonal(
                    onPressed: _isLoading ? null : () => _fetchCustomers(silent: false),
                    icon: _isLoading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2),
                          )
                        : const Icon(Icons.refresh_rounded, size: 20),
                    tooltip: 'Reload Customers (or pull down to refresh)',
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // KPI Stats Row
              Row(
                children: [
                  _buildMetricCard(
                    title: 'Total Customers',
                    value: '$totalCustomersCount',
                    icon: Icons.person_outline_rounded,
                    color: const Color(0xFF0F172A),
                    bgColor: const Color(0xFFF1F5F9),
                  ),
                  const SizedBox(width: 12),
                  _buildMetricCard(
                    title: 'Total Orders',
                    value: '$totalOrdersCount',
                    icon: Icons.receipt_long_rounded,
                    color: AppTheme.primary,
                    bgColor: AppTheme.primaryLight,
                  ),
                  const SizedBox(width: 12),
                  _buildMetricCard(
                    title: 'Total Revenue',
                    value: '₹${NumberFormat('#,##,###.##').format(totalSpentSum)}',
                    icon: Icons.currency_rupee_rounded,
                    color: AppTheme.cashGreen,
                    bgColor: AppTheme.cashGreenBg,
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // Search Bar & Sort Dropdown Row (Single unified border, NO inner oval)
              Row(
                children: [
                  // Clean Search Input
                  Expanded(
                    child: TextField(
                      controller: _searchController,
                      onChanged: (_) => setState(() {}),
                      style: const TextStyle(fontSize: 13.5),
                      decoration: InputDecoration(
                        hintText: 'Search by customer name or phone number...',
                        hintStyle: const TextStyle(fontSize: 13, color: AppTheme.textMuted),
                        prefixIcon: const Icon(Icons.search_rounded, color: AppTheme.textMuted, size: 20),
                        suffixIcon: _searchController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear_rounded, size: 18, color: AppTheme.textMuted),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() {});
                                },
                              )
                            : null,
                        filled: true,
                        fillColor: Colors.white,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppTheme.surfaceBorder),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: AppTheme.primary, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),

                  // Sort Dropdown Button
                  PopupMenuButton<CustomerSortOption>(
                    tooltip: 'Sort Customers',
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    offset: const Offset(0, 44),
                    onSelected: (opt) => setState(() => _sortOption = opt),
                    itemBuilder: (ctx) => CustomerSortOption.values.map((opt) {
                      final isSelected = opt == _sortOption;
                      return PopupMenuItem<CustomerSortOption>(
                        value: opt,
                        child: Row(
                          children: [
                            Icon(opt.icon, size: 18, color: isSelected ? AppTheme.primary : const Color(0xFF64748B)),
                            const SizedBox(width: 10),
                            Text(
                              opt.label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                                color: isSelected ? AppTheme.primary : AppTheme.textPrimary,
                              ),
                            ),
                            if (isSelected) ...[
                              const Spacer(),
                              const Icon(Icons.check_rounded, size: 16, color: AppTheme.primary),
                            ],
                          ],
                        ),
                      );
                    }).toList(),
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: AppTheme.surfaceBorder),
                        boxShadow: AppTheme.shadowSoft,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_sortOption.icon, size: 16, color: AppTheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            _sortOption.label,
                            style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppTheme.textPrimary),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.arrow_drop_down_rounded, size: 20, color: Color(0xFF64748B)),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Filter Chips Strip
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: [
                    _buildFilterChip(
                      CustomerFilterType.all,
                      'All ($totalCustomersCount)',
                      Icons.people_outline_rounded,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      CustomerFilterType.repeat,
                      'Repeat Customers ($repeatCount)',
                      Icons.repeat_rounded,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      CustomerFilterType.single,
                      'Single Order ($singleCount)',
                      Icons.person_outline_rounded,
                    ),
                    const SizedBox(width: 8),
                    _buildFilterChip(
                      CustomerFilterType.highSpenders,
                      'High Spenders ($highSpendersCount)',
                      Icons.star_outline_rounded,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Main Customer List
              Expanded(
                child: _buildMainContent(processed),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFilterChip(CustomerFilterType type, String label, IconData icon) {
    final isSelected = _filterType == type;
    return InkWell(
      onTap: () => setState(() => _filterType = type),
      borderRadius: BorderRadius.circular(20),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? AppTheme.primary : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected ? AppTheme.primary : AppTheme.surfaceBorder,
          ),
          boxShadow: isSelected ? AppTheme.shadowSoft : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected ? Colors.white : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required IconData icon,
    required Color color,
    required Color bgColor,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppTheme.surfaceBorder),
          boxShadow: AppTheme.shadowSoft,
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: bgColor,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: color, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500, color: AppTheme.textSecondary),
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    value,
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: color,
                      letterSpacing: -0.3,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMainContent(List<Customer> customers) {
    if (_isLoading && _allCustomers.isEmpty) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(strokeWidth: 2.5),
            SizedBox(height: 12),
            Text('Loading customers...', style: TextStyle(color: AppTheme.textSecondary, fontSize: 13)),
          ],
        ),
      );
    }

    if (_errorMessage != null && _allCustomers.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 36),
            const SizedBox(height: 10),
            Text(_errorMessage!, style: const TextStyle(color: Color(0xFFDC2626), fontSize: 13)),
            const SizedBox(height: 12),
            FilledButton.tonalIcon(
              onPressed: () => _fetchCustomers(silent: false),
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try Again'),
            ),
          ],
        ),
      );
    }

    Widget content;
    if (customers.isEmpty) {
      content = LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight > 0 ? constraints.maxHeight : 300),
            child: Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.person_search_rounded, size: 54, color: AppTheme.textMuted.withValues(alpha: 0.5)),
                  const SizedBox(height: 12),
                  Text(
                    _searchController.text.isNotEmpty
                        ? 'No customers match "${_searchController.text.trim()}"'
                        : 'No customers match this filter',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Try clearing your search or pull down to refresh.',
                    style: TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    } else {
      final dateFormatter = DateFormat('dd MMM yyyy, hh:mm a');
      content = Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AppTheme.surfaceBorder),
          boxShadow: AppTheme.shadowSoft,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ListView.separated(
            physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
            itemCount: customers.length,
            separatorBuilder: (_, __) => const Divider(height: 1, thickness: 0.8, color: Color(0xFFF1F5F9)),
            itemBuilder: (context, index) {
              final customer = customers[index];
              final initials = customer.name.trim().isNotEmpty
                  ? customer.name.trim().split(' ').map((s) => s.isNotEmpty ? s[0] : '').take(2).join().toUpperCase()
                  : 'C';

              return ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                leading: CircleAvatar(
                  radius: 20,
                  backgroundColor: customer.totalOrders > 1 ? const Color(0xFFEFF6FF) : AppTheme.primaryLight,
                  child: Text(
                    initials,
                    style: TextStyle(
                      color: customer.totalOrders > 1 ? const Color(0xFF2563EB) : AppTheme.primary,
                      fontWeight: FontWeight.w800,
                      fontSize: 13,
                    ),
                  ),
                ),
                title: Text(
                  customer.displayName,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.textPrimary,
                  ),
                ),
                subtitle: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(
                    children: [
                      const Icon(Icons.phone_outlined, size: 13, color: AppTheme.textMuted),
                      const SizedBox(width: 4),
                      Text(
                        customer.phone.isNotEmpty ? customer.phone : 'No phone',
                        style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary, fontFamily: 'monospace'),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: () {
                          Clipboard.setData(ClipboardData(text: customer.phone));
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('Copied ${customer.phone} to clipboard'),
                              duration: const Duration(seconds: 1),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        },
                        child: const Icon(Icons.copy_rounded, size: 13, color: AppTheme.textMuted),
                      ),
                    ],
                  ),
                ),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Order Count Badge placed neatly on the right
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: customer.totalOrders > 1
                            ? const Color(0xFFEFF6FF)
                            : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: customer.totalOrders > 1
                              ? const Color(0xFFBFDBFE)
                              : const Color(0xFFE2E8F0),
                          width: 0.8,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            customer.totalOrders > 1
                                ? Icons.repeat_rounded
                                : Icons.shopping_bag_outlined,
                            size: 13,
                            color: customer.totalOrders > 1
                                ? const Color(0xFF2563EB)
                                : const Color(0xFF475569),
                          ),
                          const SizedBox(width: 5),
                          Text(
                            '${customer.totalOrders} ${customer.totalOrders == 1 ? 'Order' : 'Orders'}',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: customer.totalOrders > 1
                                  ? const Color(0xFF1D4ED8)
                                  : const Color(0xFF334155),
                            ),
                          ),
                        ],
                      ),
                    ),

                    const SizedBox(width: 24),

                    // Last Order timestamp
                    if (customer.lastOrderAt != null)
                      SizedBox(
                        width: 170,
                        child: Row(
                          children: [
                            const Icon(Icons.schedule_rounded, size: 13, color: AppTheme.textMuted),
                            const SizedBox(width: 5),
                            Expanded(
                              child: Text(
                                dateFormatter.format(customer.lastOrderAt!),
                                style: const TextStyle(fontSize: 11.5, color: AppTheme.textSecondary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),

                    const SizedBox(width: 20),

                    // Total Spent
                    SizedBox(
                      width: 90,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          const Text('Total Spent', style: TextStyle(fontSize: 9.5, color: AppTheme.textMuted, fontWeight: FontWeight.w500)),
                          const SizedBox(height: 1),
                          Text(
                            '₹${NumberFormat('#,##,###.##').format(customer.totalSpent)}',
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w800,
                              color: AppTheme.cashGreen,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
    }

    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(
        dragDevices: {
          PointerDeviceKind.touch,
          PointerDeviceKind.mouse,
          PointerDeviceKind.trackpad,
          PointerDeviceKind.stylus,
        },
      ),
      child: RefreshIndicator(
        onRefresh: () => _fetchCustomers(silent: false),
        color: AppTheme.primary,
        backgroundColor: Colors.white,
        child: content,
      ),
    );
  }
}
