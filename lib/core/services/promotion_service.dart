import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/models/customer.dart';
import '../../data/models/promotion.dart';
import 'restaurant_settings_service.dart';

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

  /// Test connection to self-hosted Evolution API server
  Future<({bool success, String message, List<String> instances, bool instanceConnected})> testEvolutionConnection({
    required String serverUrl,
    required String apiKey,
    String? instanceName,
  }) async {
    final cleanUrl = serverUrl.trim().replaceAll(RegExp(r'/+$'), '');
    if (cleanUrl.isEmpty) {
      return (
        success: false,
        message: 'Server URL cannot be empty.',
        instances: <String>[],
        instanceConnected: false,
      );
    }
    if (apiKey.trim().isEmpty) {
      return (
        success: false,
        message: 'API Key cannot be empty. Please enter the AUTHENTICATION_API_KEY from your Evolution API .env file.',
        instances: <String>[],
        instanceConnected: false,
      );
    }

    try {
      final uri = Uri.parse('$cleanUrl/instance/fetchInstances');
      final res = await http.get(
        uri,
        headers: {
          'apikey': apiKey.trim(),
        },
      ).timeout(const Duration(seconds: 8));

      if (res.statusCode == 401 || res.statusCode == 403) {
        return (
          success: false,
          message: '401 Unauthorized: Invalid API Key. Please verify the AUTHENTICATION_API_KEY set on your Evolution server.',
          instances: <String>[],
          instanceConnected: false,
        );
      }

      if (res.statusCode != 200) {
        return (
          success: false,
          message: 'Server responded with HTTP ${res.statusCode}: ${res.body}',
          instances: <String>[],
          instanceConnected: false,
        );
      }

      final decoded = jsonDecode(res.body);
      final List<String> instanceNames = [];
      bool targetConnected = false;

      if (decoded is List) {
        for (final item in decoded) {
          if (item is Map) {
            final name = item['name']?.toString() ?? item['instance']?['instanceName']?.toString();
            if (name != null && name.isNotEmpty) {
              instanceNames.add(name);
              if (instanceName != null && instanceName.trim().isNotEmpty && name.toLowerCase() == instanceName.trim().toLowerCase()) {
                final status = item['connectionStatus']?.toString() ?? item['status']?.toString() ?? item['instance']?['status']?.toString();
                if (status != null && (status.toLowerCase() == 'open' || status.toLowerCase() == 'connected')) {
                  targetConnected = true;
                }
              }
            }
          }
        }
      }

      if (instanceName != null && instanceName.trim().isNotEmpty) {
        final target = instanceName.trim();
        final found = instanceNames.any((n) => n.toLowerCase() == target.toLowerCase());
        if (!found) {
          return (
            success: true,
            message: 'Connected to Evolution API! However, instance "$target" was not found on this server. Available instances: ${instanceNames.isEmpty ? "None" : instanceNames.join(", ")}.',
            instances: instanceNames,
            instanceConnected: false,
          );
        } else if (!targetConnected) {
          return (
            success: true,
            message: 'Connected to Evolution API! Instance "$target" exists but WhatsApp is currently DISCONNECTED. Please open Manager to scan QR Code.',
            instances: instanceNames,
            instanceConnected: false,
          );
        }
      }

      return (
        success: true,
        message: 'Successfully connected! Instance "${instanceName ?? "found"}" is ONLINE and paired with WhatsApp.',
        instances: instanceNames,
        instanceConnected: targetConnected || (instanceNames.isNotEmpty && instanceName == null),
      );
    } catch (e) {
      return (
        success: false,
        message: 'Connection failed: $e. Ensure the server is running and accessible on this network.',
        instances: <String>[],
        instanceConnected: false,
      );
    }
  }

  /// Broadcast a campaign with database tracking
  Future<({bool success, String message, int sentCount, int failedCount})> broadcastCampaign({
    required String title,
    required String messageText,
    required String targetAudience,
    required List<Customer> recipients,
    String? createdBy,
    String gatewayProvider = 'evolution', // 'evolution' | 'meta'
    Map<String, dynamic>? gatewayConfig,
  }) async {
    if (recipients.isEmpty) {
      return (success: false, message: 'No recipients selected.', sentCount: 0, failedCount: 0);
    }

    // 1. Create campaign entry in Supabase promotions table
    final campaignPayload = <String, dynamic>{
      'title': title,
      'message_text': messageText,
      'target_audience': targetAudience,
      'total_recipients': recipients.length,
      'sent_count': 0,
      'failed_count': 0,
      'status': 'sending',
      'created_by': createdBy,
    };

    String campaignId;
    try {
      dynamic insertCampaignRes;
      try {
        insertCampaignRes = await _supabase
            .from('promotions')
            .insert(campaignPayload)
            .select()
            .single()
            .timeout(const Duration(seconds: 10));
      } catch (insertErr) {
        // Fallback in case of network or table structure issue
        final errStr = insertErr.toString();
        debugPrint('[PromotionService] Insert campaign note: $errStr');
        rethrow;
      }
      campaignId = insertCampaignRes['id'] as String;
    } catch (dbErr) {
      return (
        success: false,
        message: 'Database error creating campaign: $dbErr',
        sentCount: 0,
        failedCount: recipients.length,
      );
    }

    // 2. Dispatch based on Gateway
    if (gatewayProvider == 'evolution') {
      return await _broadcastViaEvolution(
        campaignId: campaignId,
        title: title,
        messageText: messageText,
        recipients: recipients,
        gatewayConfig: gatewayConfig ?? {},
      );
    } else {
      return await _broadcastViaEdgeFunction(
        campaignId: campaignId,
        title: title,
        messageText: messageText,
        recipients: recipients,
        gatewayProvider: gatewayProvider,
        gatewayConfig: gatewayConfig,
      );
    }
  }

  /// Direct Evolution API Dispatch (Self-Hosted on LAN or VPS)
  Future<({bool success, String message, int sentCount, int failedCount})> _broadcastViaEvolution({
    required String campaignId,
    required String title,
    required String messageText,
    required List<Customer> recipients,
    required Map<String, dynamic> gatewayConfig,
  }) async {
    final serverUrl = (gatewayConfig['evolution_api_url']?.toString() ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    final apiKey = (gatewayConfig['evolution_api_key']?.toString() ?? '').trim();
    final instanceName = (gatewayConfig['evolution_instance_name']?.toString() ?? '').trim();

    if (serverUrl.isEmpty || apiKey.isEmpty || instanceName.isEmpty) {
      const err = 'Evolution API is not properly configured. Please open Server Config and provide Server URL, API Key, and Instance Name.';
      await _recordCampaignFailure(campaignId, recipients, err);
      return (success: false, message: err, sentCount: 0, failedCount: recipients.length);
    }

    final restaurantName = RestaurantSettingsService().restaurantName.isNotEmpty
        ? RestaurantSettingsService().restaurantName
        : 'our restaurant';

    int sentCount = 0;
    int failedCount = 0;
    String? lastFailureReason;

    final recipientRows = <Map<String, dynamic>>[];

    for (int i = 0; i < recipients.length; i++) {
      final customer = recipients[i];
      final rawPhone = customer.phone.replaceAll(RegExp(r'\D'), '');
      final cleanPhone = rawPhone.length == 10 ? '91$rawPhone' : rawPhone;

      final personalizedMessage = messageText
          .replaceAll('{name}', customer.name.isNotEmpty ? customer.name : 'Valued Customer')
          .replaceAll('{restaurant}', restaurantName);

      bool sent = false;
      String? errorReason;

      try {
        final uri = Uri.parse('$serverUrl/message/sendText/$instanceName');
        final res = await http.post(
          uri,
          headers: {
            'Content-Type': 'application/json',
            'apikey': apiKey,
          },
          body: jsonEncode({
            'number': cleanPhone,
            'text': personalizedMessage,
          }),
        ).timeout(const Duration(seconds: 15));

        if (res.statusCode == 200 || res.statusCode == 201) {
          sent = true;
          sentCount++;
        } else {
          failedCount++;
          errorReason = 'HTTP ${res.statusCode}: ${res.body}';
          lastFailureReason = errorReason;
        }
      } catch (e) {
        failedCount++;
        errorReason = e.toString();
        lastFailureReason = errorReason;
      }

      recipientRows.add({
        'promotion_id': campaignId,
        'customer_phone': customer.phone,
        'customer_name': customer.name,
        'status': sent ? 'sent' : 'failed',
        'error_reason': errorReason,
        'sent_at': sent ? DateTime.now().toUtc().toIso8601String() : null,
      });

      // Anti-ban sequential delay (1.5s between messages if multiple recipients)
      if (i < recipients.length - 1) {
        await Future.delayed(const Duration(milliseconds: 1500));
      }
    }

    // 3. Persist recipient log and final campaign status to Supabase
    try {
      if (recipientRows.isNotEmpty) {
        await _supabase.from('promotion_recipients').insert(recipientRows);
      }
      await _supabase.from('promotions').update({
        'sent_count': sentCount,
        'failed_count': failedCount,
        'status': failedCount == recipients.length ? 'failed' : (failedCount > 0 ? 'partially_failed' : 'completed'),
        'error_message': lastFailureReason,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', campaignId);
    } catch (logErr) {
      debugPrint('[PromotionService] Error saving recipient logs: $logErr');
    }

    if (sentCount == 0 && failedCount > 0) {
      return (
        success: false,
        message: 'Dispatch failed ($failedCount/$failedCount): $lastFailureReason',
        sentCount: 0,
        failedCount: failedCount,
      );
    }

    return (
      success: true,
      message: 'Campaign completed: $sentCount sent, $failedCount failed.',
      sentCount: sentCount,
      failedCount: failedCount,
    );
  }

  /// Supabase Cloud Edge Function Dispatch (for Meta Cloud API)
  Future<({bool success, String message, int sentCount, int failedCount})> _broadcastViaEdgeFunction({
    required String campaignId,
    required String title,
    required String messageText,
    required List<Customer> recipients,
    required String gatewayProvider,
    Map<String, dynamic>? gatewayConfig,
  }) async {
    try {
      final functionRes = await _supabase.functions.invoke(
        'send-whatsapp-promotion',
        body: {
          'promotion_id': campaignId,
          'title': title,
          'message_template': messageText,
          'recipients': recipients.map((r) => {'phone': r.phone, 'name': r.name}).toList(),
          'gateway_provider': gatewayProvider,
          if (gatewayConfig != null) 'gateway_config': gatewayConfig,
        },
      ).timeout(const Duration(seconds: 60));

      if (functionRes.status == 200 && functionRes.data != null) {
        final data = functionRes.data is Map ? functionRes.data as Map<String, dynamic> : {};
        final sent = (data['sent_count'] as num?)?.toInt() ?? recipients.length;
        final failed = (data['failed_count'] as num?)?.toInt() ?? 0;
        return (
          success: true,
          message: 'Campaign broadcasted successfully to $sent recipients.',
          sentCount: sent,
          failedCount: failed,
        );
      } else {
        final errMsg = 'Edge Function returned status ${functionRes.status}: ${functionRes.data}';
        await _recordCampaignFailure(campaignId, recipients, errMsg);
        return (
          success: false,
          message: errMsg,
          sentCount: 0,
          failedCount: recipients.length,
        );
      }
    } catch (e) {
      final errMsg = 'Edge Function error: $e';
      await _recordCampaignFailure(campaignId, recipients, errMsg);
      return (
        success: false,
        message: errMsg,
        sentCount: 0,
        failedCount: recipients.length,
      );
    }
  }

  Future<void> _recordCampaignFailure(String campaignId, List<Customer> recipients, String reason) async {
    try {
      await _supabase.from('promotions').update({
        'status': 'failed',
        'failed_count': recipients.length,
        'error_message': reason,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }).eq('id', campaignId);

      final rows = recipients.map((c) => {
        'promotion_id': campaignId,
        'customer_phone': c.phone,
        'customer_name': c.name,
        'status': 'failed',
        'error_reason': reason,
      }).toList();

      if (rows.isNotEmpty) {
        await _supabase.from('promotion_recipients').insert(rows);
      }
    } catch (_) {}
  }
}
