import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/dining_table.dart';
import '../../providers/pos_provider.dart';
import '../widgets/table_card_skeleton.dart';

class TableManagementScreen extends StatelessWidget {
  final VoidCallback? onSwitchToPos;

  const TableManagementScreen({super.key, this.onSwitchToPos});

  @override
  Widget build(BuildContext context) {
    final pos = context.watch<PosProvider>();
    final tables = pos.tables;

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
                // Top Header & Actions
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
                          const Text(
                            'Select a table to start or manage customer orders',
                            style: TextStyle(color: AppTheme.textSecondary, fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 22, color: AppTheme.textPrimary),
                      tooltip: 'Refresh Tables',
                      visualDensity: VisualDensity.compact,
                      onPressed: pos.loadTables,
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Table Map Interactive Grid with Slide Down to Refresh
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async {
                      await pos.loadTables();
                      await pos.loadActiveOrders();
                    },
                    color: AppTheme.primary,
                    child: tables.isEmpty
                        ? TableGridSkeleton(
                            crossAxisCount: crossAxisCount,
                            childAspectRatio: isMobile ? 1.05 : 1.25,
                            spacing: isMobile ? 10 : 14,
                          )
                        : GridView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: crossAxisCount,
                              childAspectRatio: isMobile ? 1.05 : 1.25,
                              crossAxisSpacing: isMobile ? 10 : 14,
                              mainAxisSpacing: isMobile ? 10 : 14,
                            ),
                            itemCount: tables.length,
                            itemBuilder: (context, index) {
                              final table = tables[index];
                              return _buildTableCard(context, pos, table, isMobile);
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

  Widget _buildTableCard(
    BuildContext context,
    PosProvider pos,
    DiningTable table,
    bool isMobile,
  ) {
    final hasActiveOrder = table.activeOrderId != null;
    final isMerged = table.isMerged;
    final isOccupied = hasActiveOrder || isMerged;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isOccupied ? const Color(0xFFFDE68A) : const Color(0xFFE2E8F0),
          width: isOccupied ? 1.2 : 0.9,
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
            if (onSwitchToPos != null) {
              onSwitchToPos!();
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
                    Text(
                      table.tableName,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.2,
                        color: AppTheme.textPrimary,
                      ),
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
                if (hasActiveOrder) ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        table.displayOrderNumber.isNotEmpty ? '#${table.displayOrderNumber}' : (table.activeOrderNumber != null ? '#${table.activeOrderNumber}' : ''),
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF64748B),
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
                        ),
                    ],
                  ),
                ] else ...[
                  Text(
                    '${table.capacity} Seats capacity',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: Color(0xFF94A3B8),
                      fontWeight: FontWeight.w500,
                    ),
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
                      if (onSwitchToPos != null) {
                        onSwitchToPos!();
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
