class Customer {
  final String phone;
  final String name;
  final int totalOrders;
  final double totalSpent;
  final DateTime? lastOrderAt;
  final DateTime? createdAt;

  const Customer({
    required this.phone,
    required this.name,
    this.totalOrders = 0,
    this.totalSpent = 0.0,
    this.lastOrderAt,
    this.createdAt,
  });

  factory Customer.fromJson(Map<String, dynamic> json) {
    return Customer(
      phone: json['phone']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      totalOrders: (json['total_orders'] as num?)?.toInt() ?? 0,
      totalSpent: (json['total_spent'] as num?)?.toDouble() ?? 0.0,
      lastOrderAt: json['last_order_at'] != null
          ? DateTime.tryParse(json['last_order_at'].toString())?.toLocal()
          : null,
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())?.toLocal()
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'phone': phone,
      'name': name,
      'total_orders': totalOrders,
      'total_spent': totalSpent,
      'last_order_at': lastOrderAt?.toUtc().toIso8601String(),
      'created_at': createdAt?.toUtc().toIso8601String(),
    };
  }

  String get displayName {
    if (name.trim().isEmpty) return 'Customer';
    // Title case for UI display (e.g. "firu" -> "Firu")
    return name
        .trim()
        .split(' ')
        .map((part) => part.isNotEmpty
            ? '${part[0].toUpperCase()}${part.substring(1)}'
            : '')
        .join(' ');
  }
}
