class WhatsAppSettings {
  final String gatewayProvider; // 'evolution' | 'meta'
  final String evolutionApiUrl;
  final String evolutionApiKey;
  final String evolutionInstanceName;
  final String metaPhoneNumberId;
  final String metaAccessToken;
  final String metaTemplateName;
  final bool enableBillingReceipts;
  final bool autoSendBillingReceipts;
  final DateTime? updatedAt;
  final String? updatedBy;

  const WhatsAppSettings({
    this.gatewayProvider = 'evolution',
    this.evolutionApiUrl = '',
    this.evolutionApiKey = '',
    this.evolutionInstanceName = '',
    this.metaPhoneNumberId = '',
    this.metaAccessToken = '',
    this.metaTemplateName = '',
    this.enableBillingReceipts = false,
    this.autoSendBillingReceipts = false,
    this.updatedAt,
    this.updatedBy,
  });

  bool get isEvolution => gatewayProvider.toLowerCase() == 'evolution';
  bool get isMeta => gatewayProvider.toLowerCase() == 'meta';

  bool get isEvolutionConfigured =>
      isEvolution &&
      evolutionApiUrl.trim().isNotEmpty &&
      evolutionApiKey.trim().isNotEmpty &&
      evolutionInstanceName.trim().isNotEmpty;

  WhatsAppSettings copyWith({
    String? gatewayProvider,
    String? evolutionApiUrl,
    String? evolutionApiKey,
    String? evolutionInstanceName,
    String? metaPhoneNumberId,
    String? metaAccessToken,
    String? metaTemplateName,
    bool? enableBillingReceipts,
    bool? autoSendBillingReceipts,
    DateTime? updatedAt,
    String? updatedBy,
  }) {
    return WhatsAppSettings(
      gatewayProvider: gatewayProvider ?? this.gatewayProvider,
      evolutionApiUrl: evolutionApiUrl ?? this.evolutionApiUrl,
      evolutionApiKey: evolutionApiKey ?? this.evolutionApiKey,
      evolutionInstanceName: evolutionInstanceName ?? this.evolutionInstanceName,
      metaPhoneNumberId: metaPhoneNumberId ?? this.metaPhoneNumberId,
      metaAccessToken: metaAccessToken ?? this.metaAccessToken,
      metaTemplateName: metaTemplateName ?? this.metaTemplateName,
      enableBillingReceipts: enableBillingReceipts ?? this.enableBillingReceipts,
      autoSendBillingReceipts: autoSendBillingReceipts ?? this.autoSendBillingReceipts,
      updatedAt: updatedAt ?? this.updatedAt,
      updatedBy: updatedBy ?? this.updatedBy,
    );
  }

  factory WhatsAppSettings.fromJson(Map<String, dynamic> json) {
    return WhatsAppSettings(
      gatewayProvider: json['gateway_provider']?.toString() ?? 'evolution',
      evolutionApiUrl: json['evolution_api_url']?.toString() ?? '',
      evolutionApiKey: json['evolution_api_key']?.toString() ?? '',
      evolutionInstanceName: json['evolution_instance_name']?.toString() ?? '',
      metaPhoneNumberId: json['meta_phone_number_id']?.toString() ?? '',
      metaAccessToken: json['meta_access_token']?.toString() ?? '',
      metaTemplateName: json['meta_template_name']?.toString() ?? '',
      enableBillingReceipts: json['enable_billing_receipts'] == true,
      autoSendBillingReceipts: json['auto_send_billing_receipts'] == true,
      updatedAt: json['updated_at'] != null ? DateTime.tryParse(json['updated_at'].toString()) : null,
      updatedBy: json['updated_by']?.toString(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': 'default',
      'gateway_provider': gatewayProvider,
      'evolution_api_url': evolutionApiUrl.trim(),
      'evolution_api_key': evolutionApiKey.trim(),
      'evolution_instance_name': evolutionInstanceName.trim(),
      'meta_phone_number_id': metaPhoneNumberId.trim(),
      'meta_access_token': metaAccessToken.trim(),
      'meta_template_name': metaTemplateName.trim(),
      'enable_billing_receipts': enableBillingReceipts,
      'auto_send_billing_receipts': autoSendBillingReceipts,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
      'updated_by': updatedBy,
    };
  }
}
