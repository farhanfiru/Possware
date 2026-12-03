import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/models/whatsapp_settings.dart';

class WhatsAppSettingsService extends ChangeNotifier {
  static final WhatsAppSettingsService _instance = WhatsAppSettingsService._internal();
  factory WhatsAppSettingsService() => _instance;
  WhatsAppSettingsService._internal();

  static const String _prefKey = 'cfc_whatsapp_settings_json';
  static const String _prefLegacyGateway = 'pref_wa_gateway';
  static const String _prefLegacyUrl = 'pref_wa_evolution_url';
  static const String _prefLegacyKey = 'pref_wa_evolution_key';
  static const String _prefLegacyInstance = 'pref_wa_evolution_instance';

  final SupabaseClient _supabase = Supabase.instance.client;

  WhatsAppSettings _settings = const WhatsAppSettings();
  bool _isLoading = false;
  String? _errorMessage;
  RealtimeChannel? _realtimeChannel;

  WhatsAppSettings get settings => _settings;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  bool get isBillingEnabled => _settings.enableBillingReceipts;
  bool get autoSendBilling => _settings.autoSendBillingReceipts;
  String get gatewayProvider => _settings.gatewayProvider;
  String get evolutionApiUrl => _settings.evolutionApiUrl;
  String get evolutionApiKey => _settings.evolutionApiKey;
  String get evolutionInstanceName => _settings.evolutionInstanceName;

  /// Load cached settings locally (zero latency) and trigger remote sync
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();

      // 1. Try modern JSON cache
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw) as Map<String, dynamic>;
          _settings = WhatsAppSettings.fromJson(decoded);
        } catch (_) {}
      } else {
        // 2. Fallback to legacy individual prefs
        final legacyUrl = prefs.getString(_prefLegacyUrl) ?? '';
        final legacyKey = prefs.getString(_prefLegacyKey) ?? '';
        final legacyInstance = prefs.getString(_prefLegacyInstance) ?? '';
        final legacyGateway = prefs.getString(_prefLegacyGateway) ?? 'evolution';

        if (legacyUrl.isNotEmpty || legacyKey.isNotEmpty) {
          _settings = WhatsAppSettings(
            gatewayProvider: legacyGateway,
            evolutionApiUrl: legacyUrl,
            evolutionApiKey: legacyKey,
            evolutionInstanceName: legacyInstance,
            enableBillingReceipts: false,
            autoSendBillingReceipts: false,
          );
          await _persistLocally();
        }
      }
      notifyListeners();

      // 3. Setup Supabase Realtime channel for live cross-terminal updates
      _setupRealtime();

      // 4. Fetch remote authoritative settings from Supabase in background
      await fetchRemoteSettings();
    } catch (e) {
      debugPrint('[WhatsAppSettingsService] Init warning: $e');
    }
  }

  /// Setup Realtime WebSocket to sync when Admin changes settings (e.g. disables billing)
  void _setupRealtime() {
    try {
      _realtimeChannel?.unsubscribe();
      _realtimeChannel = _supabase
          .channel('public:whatsapp_settings')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'whatsapp_settings',
            callback: (payload) {
              debugPrint('[WhatsAppSettingsService] Realtime update received: ${payload.eventType}');
              final newRecord = payload.newRecord;
              if (newRecord.isNotEmpty) {
                applyRemoteUpdate(newRecord);
              } else {
                fetchRemoteSettings();
              }
            },
          )
          .subscribe();
    } catch (e) {
      debugPrint('[WhatsAppSettingsService] Realtime setup warning: $e');
    }
  }

  /// Apply real-time change pushed from Supabase (e.g. admin toggled billing off)
  Future<void> applyRemoteUpdate(Map<String, dynamic> record) async {
    try {
      _settings = WhatsAppSettings.fromJson(record);
      await _persistLocally();
      notifyListeners();
      debugPrint('[WhatsAppSettingsService] Applied remote update: billingEnabled=${_settings.enableBillingReceipts}');
    } catch (e) {
      debugPrint('[WhatsAppSettingsService] applyRemoteUpdate error: $e');
    }
  }

  /// Fetch remote settings from Supabase
  Future<void> fetchRemoteSettings() async {
    try {
      _isLoading = true;
      notifyListeners();

      final res = await _supabase
          .from('whatsapp_settings')
          .select()
          .eq('id', 'default')
          .maybeSingle()
          .timeout(const Duration(seconds: 6));

      if (res != null) {
        _settings = WhatsAppSettings.fromJson(Map<String, dynamic>.from(res));
        await _persistLocally();
        _errorMessage = null;
      }
    } catch (e) {
      // Graceful error handling (e.g. table not created yet or network offline)
      debugPrint('[WhatsAppSettingsService] fetchRemoteSettings note: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Admin method: Save configuration to Supabase & sync across all staff terminals
  Future<({bool success, String message})> updateSettings(
    WhatsAppSettings newSettings, {
    String? updatedBy,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final payload = newSettings.copyWith(
      updatedBy: updatedBy,
      updatedAt: DateTime.now().toUtc(),
    ).toJson();

    bool remoteSaved = false;
    String? remoteError;

    try {
      await _supabase
          .from('whatsapp_settings')
          .upsert(payload, onConflict: 'id')
          .timeout(const Duration(seconds: 10));
      remoteSaved = true;
    } catch (e) {
      remoteError = e.toString();
      debugPrint('[WhatsAppSettingsService] Remote save warning: $e');
    }

    // Always update local cache so the current machine keeps working immediately
    _settings = newSettings.copyWith(
      updatedBy: updatedBy,
      updatedAt: DateTime.now().toUtc(),
    );
    await _persistLocally();

    _isLoading = false;
    notifyListeners();

    if (remoteSaved) {
      return (
        success: true,
        message: 'WhatsApp settings saved to Supabase and synced across all staff terminals.',
      );
    } else {
      return (
        success: true,
        message: 'Settings saved locally on this terminal. (Supabase cloud note: $remoteError)',
      );
    }
  }

  /// Test connection to Evolution API server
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
        message: 'API Key cannot be empty. Enter the AUTHENTICATION_API_KEY from your Evolution API .env file.',
        instances: <String>[],
        instanceConnected: false,
      );
    }

    try {
      final uri = Uri.parse('$cleanUrl/instance/fetchInstances');
      final res = await http.get(
        uri,
        headers: {'apikey': apiKey.trim()},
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
              if (instanceName != null &&
                  instanceName.trim().isNotEmpty &&
                  name.toLowerCase() == instanceName.trim().toLowerCase()) {
                final status = item['connectionStatus']?.toString() ??
                    item['status']?.toString() ??
                    item['instance']?['status']?.toString();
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

  Future<void> _persistLocally() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(_settings.toJson());
      await prefs.setString(_prefKey, encoded);

      // Also sync back to legacy individual keys for backward compatibility
      await prefs.setString(_prefLegacyGateway, _settings.gatewayProvider);
      await prefs.setString(_prefLegacyUrl, _settings.evolutionApiUrl);
      await prefs.setString(_prefLegacyKey, _settings.evolutionApiKey);
      await prefs.setString(_prefLegacyInstance, _settings.evolutionInstanceName);
    } catch (_) {}
  }

  @override
  void dispose() {
    _realtimeChannel?.unsubscribe();
    super.dispose();
  }
}
