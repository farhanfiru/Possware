import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/product.dart';
import '../../data/models/shop.dart';
import '../../providers/pos_provider.dart';

class MenuManagementScreen extends StatefulWidget {
  const MenuManagementScreen({super.key});

  @override
  State<MenuManagementScreen> createState() => _MenuManagementScreenState();
}

class _MenuManagementScreenState extends State<MenuManagementScreen> {
  Shop? _selectedShop;
  String _selectedCategory = 'ALL';
  String _selectedStatusFilter = 'ALL'; // 'ALL', 'ACTIVE', 'OUT_OF_STOCK'
  final TextEditingController _searchController = TextEditingController();
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pos = context.read<PosProvider>();
      if (pos.shops.isNotEmpty && _selectedShop == null) {
        setState(() => _selectedShop = pos.shops.first);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<Product> _getFilteredProducts(List<Product> allProducts) {
    if (_selectedShop == null) return [];
    final query = _searchController.text.trim().toLowerCase();

    return allProducts.where((p) {
      if (p.shopId != _selectedShop!.id) return false;
      if (_selectedStatusFilter == 'ACTIVE' && !p.isActive) return false;
      if (_selectedStatusFilter == 'OUT_OF_STOCK' && p.isActive) return false;
      if (_selectedCategory != 'ALL' && p.category.toLowerCase() != _selectedCategory.toLowerCase()) {
        return false;
      }
      if (query.isNotEmpty) {
        return p.name.toLowerCase().contains(query) || p.category.toLowerCase().contains(query);
      }
      return true;
    }).toList();
  }

  List<String> _getCategoriesForShop(List<Product> allProducts) {
    if (_selectedShop == null) return ['ALL'];
    final cats = allProducts
        .where((p) => p.shopId == _selectedShop!.id && p.category.trim().isNotEmpty)
        .map((p) => p.category.trim())
        .toSet()
        .toList();
    cats.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['ALL', ...cats];
  }

  Future<void> _toggleProductActive(Product product) async {
    final pos = context.read<PosProvider>();
    final newActive = !product.isActive;

    try {
      final client = Supabase.instance.client;
      await client.from('products').update({'is_active': newActive}).eq('id', product.id);
      await pos.loadProducts();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${product.name} marked as ${newActive ? 'Active' : 'Out of Stock'}'),
            duration: const Duration(seconds: 1),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update status: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  Future<void> _deleteProduct(Product product) async {
    final messenger = ScaffoldMessenger.of(context);
    final pos = context.read<PosProvider>();

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.delete_outline_rounded, color: Color(0xFFDC2626), size: 22),
            const SizedBox(width: 8),
            Text('Delete "${product.name}"?', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          ],
        ),
        content: Text(
          'Are you sure you want to permanently delete this dish from ${_selectedShop?.name ?? 'menu'}?',
          style: const TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    try {
      final client = Supabase.instance.client;
      await client.from('products').delete().eq('id', product.id);
      await pos.loadProducts();
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Deleted "${product.name}"'),
            backgroundColor: AppTheme.cashGreen,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
            content: Text('Failed to delete dish: $e'),
            backgroundColor: const Color(0xFFDC2626),
          ),
        );
      }
    }
  }

  void _showAddEditProductDialog([Product? existing]) {
    if (_selectedShop == null) return;

    final nameController = TextEditingController(text: existing?.name ?? '');
    final priceController = TextEditingController(
      text: existing != null ? existing.price.toStringAsFixed(0) : '',
    );
    final categoryController = TextEditingController(text: existing?.category ?? '');
    final descController = TextEditingController(text: existing?.description ?? '');
    bool isActive = existing?.isActive ?? true;

    final pos = context.read<PosProvider>();
    final existingCategories = _getCategoriesForShop(pos.allProducts).where((c) => c != 'ALL').toList();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
              title: Row(
                children: [
                  Icon(
                    existing != null ? Icons.edit_rounded : Icons.add_circle_outline_rounded,
                    color: AppTheme.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    existing != null ? 'Edit Dish' : 'Add New Dish to ${_selectedShop!.name}',
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Dish Name
                      const Text('Dish Name *', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: nameController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Blue Curacao Mojito',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Price
                      const Text('Price (₹) *', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: priceController,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          hintText: 'e.g. 90',
                          prefixText: '₹ ',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        ),
                      ),
                      const SizedBox(height: 14),

                      // Category with Quick Select
                      const Text('Category *', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: categoryController,
                        decoration: InputDecoration(
                          hintText: 'e.g. Mojitos, Shakes, Starters',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                        ),
                      ),
                      if (existingCategories.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: existingCategories.map((cat) {
                            return InkWell(
                              onTap: () {
                                setDialogState(() => categoryController.text = cat);
                              },
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: const Color(0xFFCBD5E1)),
                                ),
                                child: Text(cat, style: const TextStyle(fontSize: 11, color: Color(0xFF475569))),
                              ),
                            );
                          }).toList(),
                        ),
                      ],
                      const SizedBox(height: 14),

                      // Description
                      const Text('Description (Optional)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 5),
                      TextField(
                        controller: descController,
                        maxLines: 2,
                        decoration: InputDecoration(
                          hintText: 'e.g. Fresh lime, mint, and crushed ice',
                          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Availability Status Toggle
                      Row(
                        children: [
                          Switch(
                            value: isActive,
                            activeThumbColor: AppTheme.cashGreen,
                            onChanged: (val) => setDialogState(() => isActive = val),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isActive ? 'Available in POS' : 'Marked Out of Stock',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: isActive ? AppTheme.cashGreen : const Color(0xFFDC2626),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: _isSaving ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: _isSaving
                      ? null
                      : () async {
                          final name = nameController.text.trim();
                          final price = double.tryParse(priceController.text.trim()) ?? 0.0;
                          final cat = categoryController.text.trim().isEmpty ? 'General' : categoryController.text.trim();
                          final desc = descController.text.trim();

                          if (name.isEmpty) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Please enter a dish name')),
                            );
                            return;
                          }

                          setDialogState(() => _isSaving = true);
                          try {
                            final client = Supabase.instance.client;
                            if (existing != null) {
                              // Update
                              await client.from('products').update({
                                'name': name,
                                'price': price,
                                'category': cat,
                                'description': desc.isNotEmpty ? desc : null,
                                'is_active': isActive,
                              }).eq('id', existing.id);
                            } else {
                              // Insert
                              await client.from('products').insert({
                                'shop_id': _selectedShop!.id,
                                'name': name,
                                'price': price,
                                'category': cat,
                                'description': desc.isNotEmpty ? desc : null,
                                'is_active': isActive,
                              });
                            }

                            await pos.loadProducts();
                            if (ctx.mounted) Navigator.pop(ctx);

                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(existing != null ? 'Dish updated successfully!' : 'Dish added to ${_selectedShop!.name}!'),
                                  backgroundColor: AppTheme.cashGreen,
                                  behavior: SnackBarBehavior.floating,
                                ),
                              );
                            }
                          } catch (e) {
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(ctx).showSnackBar(
                                SnackBar(content: Text('Save error: $e'), backgroundColor: const Color(0xFFDC2626)),
                              );
                            }
                          } finally {
                            setDialogState(() => _isSaving = false);
                          }
                        },
                  child: Text(existing != null ? 'Save Changes' : 'Add Dish'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final shops = pos.shops;
    final allProducts = pos.allProducts;

    if (_selectedShop == null && shops.isNotEmpty) {
      _selectedShop = shops.first;
    }

    final categories = _getCategoriesForShop(allProducts);
    final filtered = _getFilteredProducts(allProducts);
    final shopProducts = _selectedShop != null ? allProducts.where((p) => p.shopId == _selectedShop!.id).toList() : <Product>[];
    final activeCount = shopProducts.where((p) => p.isActive).length;
    final outOfStockCount = shopProducts.where((p) => !p.isActive).length;

    return Scaffold(
      backgroundColor: AppTheme.background,
      appBar: AppBar(
        title: const Text('Menu Management', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        backgroundColor: Colors.white,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        iconTheme: const IconThemeData(color: AppTheme.textPrimary),
        actions: [
          if (_selectedShop != null)
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: AppTheme.primary,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add Dish', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                onPressed: () => _showAddEditProductDialog(),
              ),
            ),
        ],
      ),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Shop Selector Tabs
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select Shop to Edit Menu:', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
                  const SizedBox(height: 8),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    physics: const BouncingScrollPhysics(),
                    child: Row(
                      children: shops.map((shop) {
                        final isSelected = _selectedShop?.id == shop.id;
                        final count = allProducts.where((p) => p.shopId == shop.id).length;

                        return Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                _selectedShop = shop;
                                _selectedCategory = 'ALL';
                              });
                            },
                            borderRadius: BorderRadius.circular(12),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                              decoration: BoxDecoration(
                                color: isSelected ? AppTheme.primary : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: isSelected ? AppTheme.primary : AppTheme.surfaceBorder,
                                  width: 1.1,
                                ),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.storefront_rounded,
                                    size: 16,
                                    color: isSelected ? Colors.white : AppTheme.textSecondary,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    shop.name,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: isSelected ? Colors.white : AppTheme.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                    decoration: BoxDecoration(
                                      color: isSelected ? Colors.white.withValues(alpha: 0.25) : const Color(0xFFE2E8F0),
                                      borderRadius: BorderRadius.circular(10),
                                    ),
                                    child: Text(
                                      '$count',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold,
                                        color: isSelected ? Colors.white : const Color(0xFF475569),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, thickness: 0.8, color: AppTheme.surfaceBorder),

            // 2. Search & Category Filters
            Container(
              color: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchController,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            hintText: 'Search dishes in ${_selectedShop?.name ?? 'shop'}...',
                            prefixIcon: const Icon(Icons.search_rounded, size: 18, color: AppTheme.textMuted),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? IconButton(
                                    icon: const Icon(Icons.clear_rounded, size: 16),
                                    onPressed: () {
                                      _searchController.clear();
                                      setState(() {});
                                    },
                                  )
                                : null,
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppTheme.surfaceBorder)),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppTheme.surfaceBorder)),
                            focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: const BorderSide(color: AppTheme.primary, width: 1.5)),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Availability Status Filter Tabs
                  Row(
                    children: [
                      _buildStatusFilterChip('ALL', 'All (${shopProducts.length})'),
                      const SizedBox(width: 6),
                      _buildStatusFilterChip('ACTIVE', 'Active ($activeCount)'),
                      const SizedBox(width: 6),
                      _buildStatusFilterChip('OUT_OF_STOCK', 'Out of Stock ($outOfStockCount)', isAlert: outOfStockCount > 0),
                    ],
                  ),
                  if (categories.length > 1) ...[
                    const SizedBox(height: 8),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const BouncingScrollPhysics(),
                      child: Row(
                        children: categories.map((cat) {
                          final isSelected = _selectedCategory.toLowerCase() == cat.toLowerCase();
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: FilterChip(
                              label: Text(cat),
                              selected: isSelected,
                              onSelected: (_) => setState(() => _selectedCategory = cat),
                              selectedColor: AppTheme.primary,
                              labelStyle: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : AppTheme.textPrimary,
                              ),
                              backgroundColor: const Color(0xFFF1F5F9),
                              checkmarkColor: Colors.white,
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1, thickness: 0.8, color: AppTheme.surfaceBorder),

            // 3. Dishes List
            Expanded(
              child: filtered.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.fastfood_outlined, size: 48, color: AppTheme.textMuted),
                          const SizedBox(height: 12),
                          Text(
                            _searchController.text.isNotEmpty
                                ? 'No dishes match "${_searchController.text.trim()}"'
                                : 'No dishes added for ${_selectedShop?.name ?? 'this shop'} yet',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: AppTheme.textPrimary),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppTheme.primary,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                            ),
                            icon: const Icon(Icons.add_rounded, size: 18),
                            label: const Text('Add First Dish'),
                            onPressed: () => _showAddEditProductDialog(),
                          ),
                        ],
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: filtered.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final product = filtered[index];
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: AppTheme.surfaceBorder),
                            boxShadow: AppTheme.shadowSoft,
                          ),
                          child: Row(
                            children: [
                              // Avatar / Category Icon
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  color: product.isActive ? AppTheme.primaryLight : const Color(0xFFF1F5F9),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(
                                  Icons.restaurant_rounded,
                                  color: product.isActive ? AppTheme.primary : AppTheme.textMuted,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 12),

                              // Product Name & Category
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            product.name,
                                            style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: FontWeight.bold,
                                              color: product.isActive ? AppTheme.textPrimary : AppTheme.textMuted,
                                              decoration: product.isActive ? null : TextDecoration.lineThrough,
                                            ),
                                          ),
                                        ),
                                        if (!product.isActive) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFFFEF2F2),
                                              borderRadius: BorderRadius.circular(4),
                                              border: Border.all(color: const Color(0xFFFECACA), width: 0.8),
                                            ),
                                            child: const Text(
                                              'OUT OF STOCK',
                                              style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFFDC2626)),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 3),
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFF1F5F9),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            product.category,
                                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: Color(0xFF475569)),
                                          ),
                                        ),
                                        if (product.description != null && product.description!.isNotEmpty) ...[
                                          const SizedBox(width: 6),
                                          Expanded(
                                            child: Text(
                                              product.description!,
                                              style: const TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),

                              // Price
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                child: Text(
                                  Formatters.currency(product.price),
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                    color: AppTheme.textPrimary,
                                  ),
                                ),
                              ),

                              // Active / Inactive Quick Toggle
                              Tooltip(
                                message: product.isActive ? 'Active (Click to mark Out of Stock)' : 'Out of Stock (Click to activate)',
                                child: IconButton(
                                  icon: Icon(
                                    product.isActive ? Icons.check_circle_rounded : Icons.cancel_outlined,
                                    color: product.isActive ? AppTheme.cashGreen : const Color(0xFFDC2626),
                                    size: 22,
                                  ),
                                  onPressed: () => _toggleProductActive(product),
                                ),
                              ),

                              // Edit Button
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 19, color: Color(0xFF475569)),
                                tooltip: 'Edit Dish',
                                onPressed: () => _showAddEditProductDialog(product),
                              ),

                              // Delete Button
                              IconButton(
                                icon: const Icon(Icons.delete_outline_rounded, size: 19, color: Color(0xFFDC2626)),
                                tooltip: 'Delete Dish',
                                onPressed: () => _deleteProduct(product),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusFilterChip(String key, String label, {bool isAlert = false}) {
    final isSelected = _selectedStatusFilter == key;
    return InkWell(
      onTap: () => setState(() => _selectedStatusFilter = key),
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: isSelected
              ? (key == 'OUT_OF_STOCK' ? const Color(0xFFDC2626) : const Color(0xFF0F172A))
              : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected
                ? (key == 'OUT_OF_STOCK' ? const Color(0xFFDC2626) : const Color(0xFF0F172A))
                : (isAlert ? const Color(0xFFFECACA) : const Color(0xFFCBD5E1)),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isAlert && !isSelected) ...[
              Container(
                width: 6,
                height: 6,
                margin: const EdgeInsets.only(right: 5),
                decoration: const BoxDecoration(
                  color: Color(0xFFDC2626),
                  shape: BoxShape.circle,
                ),
              ),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                color: isSelected ? Colors.white : (isAlert ? const Color(0xFFDC2626) : const Color(0xFF334155)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
