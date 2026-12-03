class PromotionCampaign {
  final String id;
  final String title;
  final String messageText;
  final String targetAudience;
  final int totalRecipients;
  final int sentCount;
  final int failedCount;
  final String status; // 'draft', 'sending', 'completed', 'failed'
  final String? errorMessage;
  final String? createdBy;
  final String? gatewayProvider; // 'evolution' | 'meta' | 'twilio'
  final DateTime createdAt;
  final DateTime? updatedAt;

  const PromotionCampaign({
    required this.id,
    required this.title,
    required this.messageText,
    this.targetAudience = 'all',
    this.totalRecipients = 0,
    this.sentCount = 0,
    this.failedCount = 0,
    this.status = 'completed',
    this.errorMessage,
    this.createdBy,
    this.gatewayProvider,
    required this.createdAt,
    this.updatedAt,
  });

  factory PromotionCampaign.fromJson(Map<String, dynamic> json) {
    return PromotionCampaign(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Campaign',
      messageText: json['message_text']?.toString() ?? '',
      targetAudience: json['target_audience']?.toString() ?? 'all',
      totalRecipients: (json['total_recipients'] as num?)?.toInt() ?? 0,
      sentCount: (json['sent_count'] as num?)?.toInt() ?? 0,
      failedCount: (json['failed_count'] as num?)?.toInt() ?? 0,
      status: json['status']?.toString() ?? 'completed',
      errorMessage: json['error_message']?.toString(),
      createdBy: json['created_by']?.toString(),
      gatewayProvider: json['gateway_used']?.toString() ?? json['gateway_provider']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())?.toLocal() ?? DateTime.now()
          : DateTime.now(),
      updatedAt: json['updated_at'] != null
          ? DateTime.tryParse(json['updated_at'].toString())?.toLocal()
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'message_text': messageText,
      'target_audience': targetAudience,
      'total_recipients': totalRecipients,
      'sent_count': sentCount,
      'failed_count': failedCount,
      'status': status,
      if (errorMessage != null) 'error_message': errorMessage,
      if (createdBy != null) 'created_by': createdBy,
      if (gatewayProvider != null) 'gateway_used': gatewayProvider,
      'created_at': createdAt.toUtc().toIso8601String(),
      if (updatedAt != null) 'updated_at': updatedAt!.toUtc().toIso8601String(),
    };
  }

  String get targetAudienceLabel {
    switch (targetAudience) {
      case 'all':
        return 'All Customers';
      case 'visited_once':
        return 'Visited Once';
      case 'repeat':
        return 'Repeat Customers';
      case 'high_spenders':
        return 'High Spenders (₹500+)';
      case 'inactive_14d':
        return 'Inactive (14+ Days)';
      case 'custom':
        return 'Custom Selected';
      default:
        return targetAudience;
    }
  }

  String get gatewayLabel {
    switch (gatewayProvider) {
      case 'evolution':
        return 'Evolution API (Self-Hosted)';
      case 'meta':
        return 'Meta Cloud API';
      case 'twilio':
        return 'Twilio';
      default:
        return 'WhatsApp Gateway';
    }
  }
}

class PromotionRecipient {
  final String id;
  final String promotionId;
  final String customerPhone;
  final String? customerName;
  final String status; // 'pending', 'sent', 'failed'
  final String? errorReason;
  final DateTime? sentAt;

  const PromotionRecipient({
    required this.id,
    required this.promotionId,
    required this.customerPhone,
    this.customerName,
    this.status = 'sent',
    this.errorReason,
    this.sentAt,
  });

  factory PromotionRecipient.fromJson(Map<String, dynamic> json) {
    return PromotionRecipient(
      id: json['id']?.toString() ?? '',
      promotionId: json['promotion_id']?.toString() ?? '',
      customerPhone: json['customer_phone']?.toString() ?? '',
      customerName: json['customer_name']?.toString(),
      status: json['status']?.toString() ?? 'sent',
      errorReason: json['error_reason']?.toString(),
      sentAt: json['sent_at'] != null
          ? DateTime.tryParse(json['sent_at'].toString())?.toLocal()
          : null,
    );
  }
}
