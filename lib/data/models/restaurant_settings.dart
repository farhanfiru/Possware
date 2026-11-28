class RestaurantSettings {
  final String restaurantName;
  final String phone;
  final String tagline;
  final String address;
  final String footerMessage;
  final DateTime? updatedAt;

  const RestaurantSettings({
    this.restaurantName = 'POSWare Food Court',
    this.phone = '',
    this.tagline = '',
    this.address = '',
    this.footerMessage = '*** THANK YOU! VISIT AGAIN ***',
    this.updatedAt,
  });

  factory RestaurantSettings.fromJson(Map<String, dynamic> json) {
    return RestaurantSettings(
      restaurantName: json['restaurant_name'] as String? ?? 'POSWare Food Court',
      phone: json['phone'] as String? ?? '',
      tagline: json['tagline'] as String? ?? '',
      address: json['address'] as String? ?? '',
      footerMessage: json['footer_message'] as String? ?? '*** THANK YOU! VISIT AGAIN ***',
      updatedAt: json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'restaurant_name': restaurantName,
      'phone': phone,
      'tagline': tagline,
      'address': address,
      'footer_message': footerMessage,
      'updated_at': updatedAt?.toIso8601String(),
    };
  }

  RestaurantSettings copyWith({
    String? restaurantName,
    String? phone,
    String? tagline,
    String? address,
    String? footerMessage,
    DateTime? updatedAt,
  }) {
    return RestaurantSettings(
      restaurantName: restaurantName ?? this.restaurantName,
      phone: phone ?? this.phone,
      tagline: tagline ?? this.tagline,
      address: address ?? this.address,
      footerMessage: footerMessage ?? this.footerMessage,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

