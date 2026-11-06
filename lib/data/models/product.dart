class Product {
  final String id;
  final String shopId;
  final String name;
  final String? description;
  final String category;
  final double price;
  final String? sku;
  final String? imageUrl;
  final bool isActive;

  Product({
    required this.id,
    required this.shopId,
    required this.name,
    this.description,
    this.category = 'General',
    required this.price,
    this.sku,
    this.imageUrl,
    this.isActive = true,
  });

  factory Product.fromJson(Map<String, dynamic> json) {
    return Product(
      id: json['id']?.toString() ?? '',
      shopId: json['shop_id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Unnamed Dish',
      description: json['description']?.toString(),
      category: (json['category'] != null && json['category'].toString().trim().isNotEmpty)
          ? json['category'].toString().trim()
          : 'General',
      price: (num.tryParse(json['price']?.toString() ?? '0') ?? 0.0).toDouble(),
      sku: json['sku']?.toString(),
      imageUrl: json['image_url']?.toString(),
      isActive: json['is_active'] == null ? true : (json['is_active'] == true || json['is_active'] == 'true' || json['is_active'] == 1),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'shop_id': shopId,
      'name': name,
      'description': description,
      'category': category,
      'price': price,
      'sku': sku,
      'image_url': imageUrl,
      'is_active': isActive,
    };
  }
}
