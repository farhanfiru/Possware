import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../../data/models/restaurant_settings.dart';

class RestaurantSettingsService extends ChangeNotifier {
  static final RestaurantSettingsService _instance = RestaurantSettingsService._internal();
  factory RestaurantSettingsService() => _instance;
  RestaurantSettingsService._internal();

  static const String _prefKey = 'cfc_restaurant_settings_json';
  final SupabaseClient _supabase = Supabase.instance.client;

  RestaurantSettings _settings = const RestaurantSettings();
  bool _isLoading = false;
  String? _errorMessage;

  RestaurantSettings get settings => _settings;
  String get restaurantName => _settings.restaurantName;
  String get phone => _settings.phone;
  String get tagline => _settings.tagline;
  String get address => _settings.address;
  String get footerMessage => _settings.footerMessage;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  /// Load cached settings from local disk immediately on startup (zero latency)
  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        _settings = RestaurantSettings.fromJson(decoded);
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[RestaurantSettingsService] Init error: $e');
    }
  }

  /// Fetch authoritative settings from Supabase on login / sync
  Future<void> fetchRemoteSettings() async {
    try {
      _isLoading = true;
      final res = await _supabase
          .from('restaurant_settings')
          .select()
          .eq('id', 'default')
          .maybeSingle()
          .timeout(const Duration(seconds: 5));

      if (res != null) {
        _settings = RestaurantSettings.fromJson(Map<String, dynamic>.from(res));
        await _persistLocally();
        _errorMessage = null;
        notifyListeners();
      }
    } catch (e) {
      debugPrint('[RestaurantSettingsService] Remote fetch warning: $e');
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  /// Admin method: Update settings in Supabase and broadcast across tablets
  Future<({bool success, String? message})> updateSettings({
    required String name,
    required String phone,
    String tagline = '',
    String address = '',
    String footerMessage = '*** THANK YOU! VISIT AGAIN ***',
  }) async {
    final cleanName = name.trim();
    final cleanPhone = phone.trim();
    final cleanTagline = tagline.trim();
    final cleanAddress = address.trim();
    final cleanFooter = footerMessage.trim();

    if (cleanName.isEmpty) {
      return (success: false, message: 'Restaurant name cannot be empty.');
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _supabase.rpc('update_restaurant_settings', params: {
        'p_name': cleanName,
        'p_phone': cleanPhone,
        'p_tagline': cleanTagline,
        'p_address': cleanAddress,
        'p_footer': cleanFooter.isEmpty ? '*** THANK YOU! VISIT AGAIN ***' : cleanFooter,
      });

      _settings = RestaurantSettings(
        restaurantName: cleanName,
        phone: cleanPhone,
        tagline: cleanTagline,
        address: cleanAddress,
        footerMessage: cleanFooter.isEmpty ? '*** THANK YOU! VISIT AGAIN ***' : cleanFooter,
        updatedAt: DateTime.now(),
      );

      await _persistLocally();
      _isLoading = false;
      notifyListeners();

      if (res is Map && res['success'] == true) {
        return (success: true, message: 'Restaurant details saved successfully!');
      }
      return (success: true, message: 'Settings saved.');
    } catch (e) {
      // Fallback: direct table upsert if RPC is not loaded yet
      try {
        await _supabase.from('restaurant_settings').upsert({
          'id': 'default',
          'restaurant_name': cleanName,
          'phone': cleanPhone,
          'tagline': cleanTagline,
          'address': cleanAddress,
          'footer_message': cleanFooter.isEmpty ? '*** THANK YOU! VISIT AGAIN ***' : cleanFooter,
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        });

        _settings = RestaurantSettings(
          restaurantName: cleanName,
          phone: cleanPhone,
          tagline: cleanTagline,
          address: cleanAddress,
          footerMessage: cleanFooter.isEmpty ? '*** THANK YOU! VISIT AGAIN ***' : cleanFooter,
          updatedAt: DateTime.now(),
        );

        await _persistLocally();
        _isLoading = false;
        notifyListeners();
        return (success: true, message: 'Restaurant details saved successfully!');
      } catch (err) {
        _isLoading = false;
        _errorMessage = 'Failed to update settings: $err';
        notifyListeners();
        return (success: false, message: 'Failed to update: $err');
      }
    }
  }

  Future<void> _persistLocally() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, jsonEncode(_settings.toJson()));
    } catch (_) {}
  }
}

