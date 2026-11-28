class UserProfile {
  final String id;
  final String email;
  final String fullName;
  final String role; // 'admin', 'staff', or 'delivery'
  final List<String> allowedSections;
  final String terminalPrefix; // e.g. 'A' (Upstairs), 'B' (Downstairs)
  final String? assignedFloor; // e.g. 'First Floor', 'Second Floor', or null for All Floors
  final String? phone;
  final bool isActive;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  // Standard Section Constants
  static const String sectionPos = 'pos';
  static const String sectionTables = 'tables';
  static const String sectionActiveOrders = 'active_orders';
  static const String sectionPayments = 'payments';
  static const String sectionDailySales = 'daily_sales';
  static const String sectionCustomers = 'customers';
  static const String sectionDelivery = 'delivery';

  // Granular Action Permissions
  static const String permissionSettleBills = 'settle_bills';
  static const String permissionPaymentsReprintOnly = 'payments_reprint_only';

  static const List<({String key, String label})> allSections = [
    (key: sectionPos, label: 'POS Terminal'),
    (key: sectionTables, label: 'Tables Management'),
    (key: sectionActiveOrders, label: 'Active Orders'),
    (key: sectionPayments, label: 'Payment Counter'),
    (key: sectionDailySales, label: 'Daily Sales & Reports'),
    (key: sectionCustomers, label: 'Customers'),
    (key: sectionDelivery, label: 'Delivery App'),
  ];

  const UserProfile({
    required this.id,
    required this.email,
    required this.fullName,
    required this.role,
    this.allowedSections = const [sectionPos, sectionTables, sectionActiveOrders],
    this.terminalPrefix = 'A',
    this.assignedFloor,
    this.phone,
    this.isActive = true,
    this.createdAt,
    this.updatedAt,
  });

  bool get isAdmin => role.trim().toLowerCase() == 'admin';
  bool get isStaff => role.trim().toLowerCase() == 'staff';
  bool get isDelivery => role.trim().toLowerCase() == 'delivery';

  /// Whether this user is allowed to access the Delivery App
  bool get canAccessDelivery => isAdmin || isDelivery || canAccess(sectionDelivery);

  /// Helper to check if a section key is in allowedSections
  bool hasSection(String sectionKey) => canAccess(sectionKey);

  /// Whether this user is allowed to access the Main POS App
  bool get canAccessPos => isAdmin || (isStaff && !isDeliveryOnly);

  /// True if the user is strictly a delivery rider and blocked from POS billing
  bool get isDeliveryOnly => isDelivery || (allowedSections.length == 1 && allowedSections.contains(sectionDelivery));

  /// Display string for role badge
  String get roleDisplay {
    if (isAdmin) return 'Admin';
    if (isDelivery) return 'Delivery Rider';
    return 'Staff';
  }

  /// Returns true if this user can manage tables on the specified floor.
  /// Admin can always access all floors.
  bool canAccessFloor(String floorName) {
    if (isAdmin) return true;
    if (assignedFloor == null ||
        assignedFloor!.trim().isEmpty ||
        assignedFloor!.trim().toLowerCase() == 'all' ||
        assignedFloor!.trim().toLowerCase() == 'all floors') {
      return true;
    }
    return assignedFloor!.trim().toLowerCase() == floorName.trim().toLowerCase();
  }

  /// Returns true if this user is allowed to access the specified section.
  /// Admin always has full access to all sections.
  bool canAccess(String sectionKey) {
    if (isAdmin) return true;
    if (!isActive) return false;
    return allowedSections.map((s) => s.toLowerCase()).contains(sectionKey.toLowerCase());
  }

  /// Returns true if this user has permission to collect payments and settle bills.
  /// Admin can always settle bills.
  /// Staff without Payments permission cannot settle bills.
  /// Staff with Payments permission can settle unless restricted to reprint-only.
  bool get canSettleBills {
    if (isAdmin) return true;
    if (!canAccess(sectionPayments)) return false;
    final lower = allowedSections.map((s) => s.toLowerCase()).toSet();
    if (lower.contains(permissionPaymentsReprintOnly.toLowerCase())) {
      return false;
    }
    return true;
  }

  factory UserProfile.fromJson(Map<String, dynamic> json) {
    List<String> sections = [];
    if (json['allowed_sections'] is List) {
      sections = (json['allowed_sections'] as List).map((e) => e.toString()).toList();
    } else if (json['allowed_sections'] is String) {
      // Handles PostgreSQL array string e.g. "{pos,tables}"
      final raw = json['allowed_sections'] as String;
      sections = raw
          .replaceAll('{', '')
          .replaceAll('}', '')
          .split(',')
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();
    }

    if (sections.isEmpty) {
      sections = [sectionPos, sectionTables, sectionActiveOrders];
    }

    final rawPrefix = (json['terminal_prefix'] as String? ?? 'A').trim().toUpperCase();
    final cleanPrefix = rawPrefix.isEmpty ? 'A' : rawPrefix;
    final floorVal = json['assigned_floor'] as String?;

    return UserProfile(
      id: json['id'] as String? ?? '',
      email: json['email'] as String? ?? '',
      fullName: json['full_name'] as String? ?? 'User',
      role: (json['role'] as String? ?? 'staff').toLowerCase(),
      allowedSections: sections,
      terminalPrefix: cleanPrefix,
      assignedFloor: (floorVal != null && floorVal.trim().isNotEmpty) ? floorVal.trim() : null,
      phone: json['phone'] as String?,
      isActive: json['is_active'] as bool? ?? true,
      createdAt: json['created_at'] != null ? DateTime.tryParse(json['created_at'].toString()) : null,
      updatedAt: json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'email': email,
      'full_name': fullName,
      'role': role,
      'allowed_sections': allowedSections,
      'terminal_prefix': terminalPrefix,
      if (assignedFloor != null) 'assigned_floor': assignedFloor,
      'phone': phone,
      'is_active': isActive,
      'created_at': createdAt?.toUtc().toIso8601String(),
      'updated_at': updatedAt?.toUtc().toIso8601String(),
    };
  }

  UserProfile copyWith({
    String? id,
    String? email,
    String? fullName,
    String? role,
    List<String>? allowedSections,
    String? terminalPrefix,
    String? assignedFloor,
    String? phone,
    bool? isActive,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return UserProfile(
      id: id ?? this.id,
      email: email ?? this.email,
      fullName: fullName ?? this.fullName,
      role: role ?? this.role,
      allowedSections: allowedSections ?? this.allowedSections,
      terminalPrefix: terminalPrefix ?? this.terminalPrefix,
      assignedFloor: assignedFloor ?? this.assignedFloor,
      phone: phone ?? this.phone,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

