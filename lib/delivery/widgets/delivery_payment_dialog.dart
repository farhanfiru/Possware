import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../models/delivery_order.dart';
import '../../providers/pos_provider.dart';

class DeliveryPaymentDialog extends StatefulWidget {
  final DeliveryOrder delivery;
  final PosProvider? posProvider;
  final Future<bool> Function({
    required String paymentMethod,
    double? cashAmount,
    double? gpayAmount,
  })? onConfirm;

  const DeliveryPaymentDialog({
    super.key,
    required this.delivery,
    this.posProvider,
    this.onConfirm,
  });

  @override
  State<DeliveryPaymentDialog> createState() => _DeliveryPaymentDialogState();
}

class _DeliveryPaymentDialogState extends State<DeliveryPaymentDialog> {
  // 'CASH', 'GPAY', 'SPLIT'
  String _selectedMethod = 'CASH';
  late TextEditingController _splitCashController;
  late TextEditingController _splitGPayController;
  bool _isProcessing = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _splitCashController = TextEditingController();
    _splitGPayController = TextEditingController();
  }

  @override
  void dispose() {
    _splitCashController.dispose();
    _splitGPayController.dispose();
    super.dispose();
  }

  double get _amountToCollect => widget.delivery.amountToCollect;
  double get _enteredCash => double.tryParse(_splitCashController.text.trim()) ?? 0.0;
  double get _enteredGPay => double.tryParse(_splitGPayController.text.trim()) ?? 0.0;
  double get _totalSplit => _enteredCash + _enteredGPay;

  bool _isAutoTallying = false;

  String _formatTally(double amt) {
    if (amt <= 0) return '0';
    if (amt == amt.roundToDouble()) return amt.toInt().toString();
    final s = amt.toStringAsFixed(2);
    if (s.endsWith('.00')) return s.substring(0, s.length - 3);
    if (s.contains('.') && s.endsWith('0')) return s.substring(0, s.length - 1);
    return s;
  }

  void _autoTallyFromCash(String text, double totalDue) {
    if (_isAutoTallying) return;
    _isAutoTallying = true;
    try {
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        _splitGPayController.clear();
      } else {
        final val = double.tryParse(trimmed);
        if (val != null) {
          final rem = (totalDue - val).clamp(0.0, totalDue);
          _splitGPayController.text = _formatTally(rem);
        }
      }
    } finally {
      _isAutoTallying = false;
    }
    setState(() => _validationError = null);
  }

  void _autoTallyFromGPay(String text, double totalDue) {
    if (_isAutoTallying) return;
    _isAutoTallying = true;
    try {
      final trimmed = text.trim();
      if (trimmed.isEmpty) {
        _splitCashController.clear();
      } else {
        final val = double.tryParse(trimmed);
        if (val != null) {
          final rem = (totalDue - val).clamp(0.0, totalDue);
          _splitCashController.text = _formatTally(rem);
        }
      }
    } finally {
      _isAutoTallying = false;
    }
    setState(() => _validationError = null);
  }

  @override
  Widget build(BuildContext context) {
    final delivery = widget.delivery;
    final remaining = _amountToCollect;

    return Dialog(
      backgroundColor: AppTheme.surface,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppTheme.orderDelivery.withAlpha(25),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(
                      Icons.delivery_dining_rounded,
                      color: AppTheme.orderDelivery,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Collect Payment at Door',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.textPrimary,
                          ),
                        ),
                        Text(
                          delivery.displayBillNumber != null &&
                                  delivery.displayBillNumber != delivery.orderNumber
                              ? '#${delivery.displayBillNumber} • #${delivery.orderNumber}'
                              : '#${delivery.orderNumber}',
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppTheme.textSecondary),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),

              const SizedBox(height: 14),

              // Customer brief card
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AppTheme.surfaceLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppTheme.surfaceBorder, width: 0.8),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.person_outline_rounded, size: 16, color: AppTheme.textSecondary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        delivery.customerPhone.isNotEmpty
                            ? '${delivery.customerName} (${delivery.customerPhone})'
                            : delivery.customerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: AppTheme.textPrimary),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 12),

              // Amount to Collect Banner
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x180F172A),
                      blurRadius: 8,
                      offset: Offset(0, 3),
                    ),
                  ],
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'AMOUNT TO COLLECT',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 11,
                              color: Color(0xFF94A3B8),
                              letterSpacing: 0.8,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Collect at customer doorstep',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 10.5,
                              color: Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Text(
                          Formatters.currency(remaining),
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 22,
                            letterSpacing: -0.5,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 16),

              // Payment Method Received
              const Text(
                'How did customer pay at doorstep?',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 10),

              Row(
                children: [
                  _buildMethodOption('CASH', Icons.payments_outlined, 'Cash'),
                  const SizedBox(width: 8),
                  _buildMethodOption('GPAY', Icons.qr_code_scanner_rounded, 'GPay / UPI'),
                  const SizedBox(width: 8),
                  _buildMethodOption('SPLIT', Icons.call_split_rounded, 'Split'),
                ],
              ),

              // Split Breakdown Section
              if (_selectedMethod == 'SPLIT') ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0), width: 0.9),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Row(
                            children: [
                              Icon(Icons.call_split_rounded, size: 14, color: Color(0xFF0F172A)),
                              SizedBox(width: 4),
                              Text(
                                'Split Breakdown',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF0F172A)),
                              ),
                            ],
                          ),
                          if (_enteredCash > 0 || _enteredGPay > 0)
                            InkWell(
                              onTap: () {
                                setState(() {
                                  _splitCashController.clear();
                                  _splitGPayController.clear();
                                  _validationError = null;
                                });
                              },
                              borderRadius: BorderRadius.circular(4),
                              child: const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                                child: Text(
                                  'Clear',
                                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Cash (₹)',
                                  style: TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 5),
                                SizedBox(
                                  height: 42,
                                  child: TextField(
                                    controller: _splitCashController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      prefixText: '₹ ',
                                      hintText: '0.00',
                                      filled: true,
                                      fillColor: Colors.white,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.5),
                                      ),
                                    ),
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                    onChanged: (val) => _autoTallyFromCash(val, remaining),
                                  ),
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
                                  'GPay / UPI (₹)',
                                  style: TextStyle(fontSize: 11.5, color: Color(0xFF475569), fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 5),
                                SizedBox(
                                  height: 42,
                                  child: TextField(
                                    controller: _splitGPayController,
                                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                                    decoration: InputDecoration(
                                      prefixText: '₹ ',
                                      hintText: '0.00',
                                      filled: true,
                                      fillColor: Colors.white,
                                      isDense: true,
                                      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(color: Color(0xFF0F172A), width: 1.5),
                                      ),
                                    ),
                                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: Color(0xFF0F172A)),
                                    onChanged: (val) => _autoTallyFromGPay(val, remaining),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if ((remaining - _totalSplit).abs() >= 0.01 && _totalSplit > 0) ...[
                        const SizedBox(height: 8),
                        Text(
                          remaining > _totalSplit
                              ? 'Remaining to collect: ${Formatters.currency(remaining - _totalSplit)}'
                              : 'Exceeds total by: ${Formatters.currency(_totalSplit - remaining)}',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: remaining > _totalSplit ? const Color(0xFFB45309) : const Color(0xFFDC2626),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],

              if (_validationError != null) ...[
                const SizedBox(height: 10),
                Text(
                  _validationError!,
                  style: const TextStyle(fontSize: 12, color: Color(0xFFDC2626), fontWeight: FontWeight.bold),
                ),
              ],

              const SizedBox(height: 16),

              // Action button (matching POS dark slate style)
              SizedBox(
                width: double.infinity,
                height: 46,
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF0F172A), // Slate 900
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    elevation: 0,
                  ),
                  icon: _isProcessing
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : const Icon(Icons.check_circle_rounded, size: 18),
                  label: Text(
                    _isProcessing ? 'RECORDING PAYMENT...' : 'CONFIRM & COMPLETE DELIVERY',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, letterSpacing: 0.3),
                  ),
                  onPressed: _isProcessing ? null : _submitDeliveryPayment,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMethodOption(String method, IconData icon, String label) {
    final isSelected = _selectedMethod == method;

    Color bgColor;
    Color borderColor;
    Color contentColor;
    List<BoxShadow>? shadows;

    if (method == 'CASH') {
      if (isSelected) {
        bgColor = const Color(0xFF15803D); // Emerald Green
        borderColor = const Color(0xFF16A34A);
        contentColor = Colors.white;
        shadows = const [
          BoxShadow(
            color: Color(0x3315803D),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ];
      } else {
        bgColor = const Color(0xFFF0FDF4); // Soft Green
        borderColor = const Color(0xFFBBF7D0);
        contentColor = const Color(0xFF15803D);
        shadows = null;
      }
    } else if (method == 'GPAY') {
      if (isSelected) {
        bgColor = const Color(0xFF2563EB); // Vibrant GPay Blue
        borderColor = const Color(0xFF1D4ED8);
        contentColor = Colors.white;
        shadows = const [
          BoxShadow(
            color: Color(0x332563EB),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ];
      } else {
        bgColor = const Color(0xFFEFF6FF); // Soft Blue
        borderColor = const Color(0xFFBFDBFE);
        contentColor = const Color(0xFF2563EB);
        shadows = null;
      }
    } else {
      // SPLIT
      if (isSelected) {
        bgColor = const Color(0xFF0F172A);
        borderColor = const Color(0xFF0F172A);
        contentColor = Colors.white;
        shadows = const [
          BoxShadow(
            color: Color(0x180F172A),
            blurRadius: 4,
            offset: Offset(0, 2),
          ),
        ];
      } else {
        bgColor = const Color(0xFFF1F5F9);
        borderColor = const Color(0xFFE2E8F0);
        contentColor = const Color(0xFF475569);
        shadows = null;
      }
    }

    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() {
            _selectedMethod = method;
            _validationError = null;
          });
        },
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: borderColor,
              width: isSelected ? 1.4 : 1,
            ),
            boxShadow: shadows,
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 20,
                color: contentColor,
              ),
              const SizedBox(height: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
                  color: contentColor,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _submitDeliveryPayment() async {
    final remaining = _amountToCollect;

    if (_selectedMethod == 'SPLIT') {
      if ((_totalSplit - remaining).abs() > 0.01) {
        setState(() {
          _validationError = 'Split total (${Formatters.currency(_totalSplit)}) must equal Amount to Collect (${Formatters.currency(remaining)}).';
        });
        return;
      }
    }

    setState(() {
      _isProcessing = true;
      _validationError = null;
    });

    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);

    bool ok = false;
    String? err;

    if (widget.onConfirm != null) {
      ok = await widget.onConfirm!(
        paymentMethod: _selectedMethod,
        cashAmount: _selectedMethod == 'SPLIT' ? _enteredCash : null,
        gpayAmount: _selectedMethod == 'SPLIT' ? _enteredGPay : null,
      );
      if (!ok) err = 'Failed to complete delivery.';
    } else if (widget.posProvider != null) {
      ok = await widget.posProvider!.completeDelivery(
        delivery: widget.delivery,
        paymentMethod: _selectedMethod,
        cashAmount: _selectedMethod == 'SPLIT' ? _enteredCash : null,
        gpayAmount: _selectedMethod == 'SPLIT' ? _enteredGPay : null,
      );
      if (!ok) err = widget.posProvider!.errorMessage;
    }

    if (!mounted) return;
    setState(() => _isProcessing = false);

    if (ok) {
      messenger.clearSnackBars();
      messenger.showSnackBar(
        SnackBar(
          content: Text('Delivery completed & ${Formatters.currency(remaining)} collected via $_selectedMethod!'),
          backgroundColor: const Color(0xFF15803D),
          duration: const Duration(milliseconds: 2000),
          showCloseIcon: true,
        ),
      );
      navigator.pop(true);
    } else {
      setState(() {
        _validationError = err ?? 'Failed to complete delivery.';
      });
    }
  }
}
