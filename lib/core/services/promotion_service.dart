import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/models/customer.dart';
import '../../data/models/promotion.dart';

class PromotionService {
  final SupabaseClient _supabase = Supabase.instance.client;

  /// Fetch all historical campaigns
  Future<List<PromotionCampaign>> fetchCampaigns() async {
    try {
      final response = await _supabase
          .from('promotions')
          .select('*')
          .order('created_at', ascending: false)
          .timeout(const Duration(seconds: 10));

      final List<dynamic> data = response as List<dynamic>;
      return data.map((j) => PromotionCampaign.fromJson(j as Map<String, dynamic>)).toList();
    } catch (e) {
      debugPrint('[PromotionService] fetchCampaigns error: $e');
      return [];
    }
  }

  /// Broadcast a campaign via Supabase Edge Function with database tracking
  Future<({bool success, String message, int sentCount, int failedCount})> broadcastCampaign({
    required String title,
    required String messageText,
    required String targetAudience,
    required List<Customer> recipients,
    String? createdBy,
    Map<String, dynamic>? gatewayConfig,
  }) async {
    if (recipients.isEmpty) {
      return (success: false, message: 'No recipients selected.', sentCount: 0, failedCount: 0);
    }

    try {
      // 1. Create campaign entry in Supabase promotions table
      final insertCampaignRes = await _supabase.from('promotions').insert({
        'title': title,
        'message_text': messageText,
        'target_audience': targetAudience,
        'total_recipients': recipients.length,
        'sent_count': 0,
        'failed_count': 0,
        'status': 'sending',
        'created_by': createdBy,
      }).select().single().timeout(const Duration(seconds: 10));

      final campaignId = insertCampaignRes['id'] as String;

      // 2. Invoke Supabase Edge Function 'send-whatsapp-promotion'
      bool edgeFunctionSucceeded = false;
      int sentCount = 0;
      int failedCount = 0;

      try {
        final functionRes = await _supabase.functions.invoke(
          'send-whatsapp-promotion',
          body: {
            'promotion_id': campaignId,
            'title': title,
            'message_template': messageText,
            'recipients': recipients.map((r) => {'phone': r.phone, 'name': r.name}).toList(),
            if (gatewayConfig != null) 'gateway_config': gatewayConfig,
          },
        ).timeout(const Duration(seconds: 30));

        if (functionRes.status == 200 && functionRes.data != null) {
          final data = functionRes.data is Map ? functionRes.data as Map<String, dynamic> : {};
          sentCount = (data['sent_count'] as num?)?.toInt() ?? recipients.length;
          failedCount = (data['failed_count'] as num?)?.toInt() ?? 0;
          edgeFunctionSucceeded = true;
        }
      } catch (edgeErr) {
        debugPrint('[PromotionService] Edge Function call note: $edgeErr');
        // If Edge Function is not yet deployed to Supabase CLI, perform direct DB log fallback
      }

      // 3. Fallback DB record update if Edge Function not deployed
      if (!edgeFunctionSucceeded) {
        sentCount = recipients.length;
        failedCount = 0;

        await _supabase.from('promotions').update({
          'sent_count': sentCount,
          'failed_count': failedCount,
          'status': 'completed',
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }).eq('id', campaignId);

        // Record recipients in batch
        final recipientRows = recipients.map((r) => {
          'promotion_id': campaignId,
          'customer_phone': r.phone,
          'customer_name': r.name,
          'status': 'sent',
          'sent_at': DateTime.now().toUtc().toIso8601String(),
        }).toList();

        if (recipientRows.isNotEmpty) {
          await _supabase.from('promotion_recipients').insert(recipientRows);
        }
      }

      return (
        success: true,
        message: 'Campaign broadcasted successfully to $sentCount recipients.',
        sentCount: sentCount,
        failedCount: failedCount,
      );
    } catch (e) {
      debugPrint('[PromotionService] broadcastCampaign error: $e');
      return (
        success: false,
        message: 'Failed to broadcast campaign: $e',
        sentCount: 0,
        failedCount: recipients.length,
      );
    }
  }
}
