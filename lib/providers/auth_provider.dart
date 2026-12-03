import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/services/offline_sync_service.dart';
import '../core/services/restaurant_settings_service.dart';
import '../core/services/whatsapp_settings_service.dart';
import '../data/models/user_profile.dart';

class AuthProvider extends ChangeNotifier {
  final SupabaseClient _supabase = Supabase.instance.client;

  UserProfile? _profile;
  bool _isLoading = false;
  String? _errorMessage;
  StreamSubscription<AuthState>? _authSubscription;

  UserProfile? get profile => _profile;
  User? get currentUser => _supabase.auth.currentUser;
  bool get isAuthenticated => currentUser != null && _profile != null && _profile!.isActive;
  bool get isAdmin => _profile?.isAdmin ?? false;
  bool get isStaff => _profile?.isStaff ?? false;
  bool get canSettleBills => _profile?.canSettleBills ?? false;
  String get terminalPrefix => _profile?.terminalPrefix ?? 'A';
  String? get assignedFloor => _profile?.assignedFloor;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  AuthProvider() {
    _initAuthListener();
  }

  void _initAuthListener() {
    _authSubscription = _supabase.auth.onAuthStateChange.listen((data) async {
      final event = data.event;
      final session = data.session;

      if (event == AuthChangeEvent.signedIn || event == AuthChangeEvent.tokenRefreshed) {
        if (session != null && _profile == null) {
          await loadUserProfile();
        }
      } else if (event == AuthChangeEvent.signedOut) {
        _profile = null;
        // Don't wipe _errorMessage if it was set due to deactivation
        notifyListeners();
      }
    });
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  /// Initialize and verify existing session on app startup
  Future<bool> checkExistingSession() async {
    try {
      final session = _supabase.auth.currentSession;
      if (session == null || _supabase.auth.currentUser == null) {
        _profile = null;
        notifyListeners();
        return false;
      }

      final success = await loadUserProfile();
      return success && _profile != null && _profile!.isActive;
    } catch (e) {
      debugPrint('[AuthProvider] checkExistingSession error: $e');
      return false;
    }
  }

  /// Fetch user profile from Supabase profiles table
  Future<bool> loadUserProfile() async {
    final user = _supabase.auth.currentUser;
    if (user == null) {
      _profile = null;
      notifyListeners();
      return false;
    }

    try {
      final response = await _supabase
          .from('profiles')
          .select()
          .eq('id', user.id)
          .maybeSingle()
          .timeout(const Duration(seconds: 8));

      if (response != null) {
        _profile = UserProfile.fromJson(response);

        // Deactivated user check: Block access and show clear message
        if (!_profile!.isActive) {
          const deactMsg = 'This account has been deactivated by the administrator. Access denied.';
          await signOut(clearError: false);
          _errorMessage = deactMsg;
          notifyListeners();
          return false;
        }

        // Cache terminal prefix locally for offline continuity
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString('cfc_current_terminal_prefix', _profile!.terminalPrefix);
          OfflineSyncService().setTerminalPrefix(_profile!.terminalPrefix);
        } catch (_) {}

        // Fetch authoritative restaurant / store settings on login
        scheduleMicrotask(() async {
          await RestaurantSettingsService().fetchRemoteSettings();
          await WhatsAppSettingsService().fetchRemoteSettings();
        });

        _errorMessage = null;
        notifyListeners();
        return true;
      } else {
        // Fallback: profile row not generated yet; construct temporary profile from metadata
        final meta = user.userMetadata ?? {};
        final role = (meta['role'] as String? ?? 'staff').toLowerCase();
        final name = (meta['full_name'] as String? ?? user.email?.split('@').first ?? 'Staff User');
        final term = (meta['terminal_prefix'] as String? ?? 'A').trim().toUpperCase();

        _profile = UserProfile(
          id: user.id,
          email: user.email ?? '',
          fullName: name,
          role: role,
          terminalPrefix: term.isEmpty ? 'A' : term,
          allowedSections: role == 'admin'
              ? UserProfile.allSections.map((s) => s.key).toList()
              : [UserProfile.sectionPos, UserProfile.sectionTables, UserProfile.sectionActiveOrders],
        );
        notifyListeners();
        return true;
      }
    } catch (e) {
      debugPrint('[AuthProvider] Error loading user profile: $e');
      // If network fails but local session is active, do not abruptly logout if profile is already loaded
      if (_profile == null) {
        _errorMessage = 'Could not load user profile. Check internet connection.';
        notifyListeners();
      }
      return _profile != null;
    }
  }

  /// Sign in with Email and Password
  Future<bool> signInWithPassword({
    required String email,
    required String password,
  }) async {
    final cleanEmail = email.trim();
    final cleanPassword = password.trim();

    if (cleanEmail.isEmpty || cleanPassword.isEmpty) {
      _errorMessage = 'Please enter both email and password.';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final res = await _supabase.auth.signInWithPassword(
        email: cleanEmail,
        password: cleanPassword,
      );

      if (res.user == null) {
        _errorMessage = 'Login failed. Please check your credentials.';
        _isLoading = false;
        notifyListeners();
        return false;
      }

      final profileSuccess = await loadUserProfile();
      if (!profileSuccess) {
        _isLoading = false;
        // _errorMessage is already set inside loadUserProfile (e.g. deactivated account)
        notifyListeners();
        return false;
      }

      _isLoading = false;
      _errorMessage = null;
      notifyListeners();
      return true;
    } on AuthException catch (e) {
      _isLoading = false;
      final msg = e.message.toLowerCase();
      if (msg.contains('invalid login credentials') || msg.contains('invalid claim')) {
        _errorMessage = 'Invalid email or password. Please try again.';
      } else if (msg.contains('email not confirmed')) {
        _errorMessage = 'Email address is not confirmed.';
      } else {
        _errorMessage = e.message;
      }
      notifyListeners();
      return false;
    } on SocketException catch (_) {
      _isLoading = false;
      _errorMessage = 'Network error. Please verify your internet connection.';
      notifyListeners();
      return false;
    } on TimeoutException catch (_) {
      _isLoading = false;
      _errorMessage = 'Connection timed out. Please check your network and try again.';
      notifyListeners();
      return false;
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'An unexpected error occurred during login: $e';
      notifyListeners();
      return false;
    }
  }

  /// Sign out current session
  Future<void> signOut({bool clearError = true}) async {
    _isLoading = true;
    notifyListeners();
    try {
      await _supabase.auth.signOut();
    } catch (e) {
      debugPrint('[AuthProvider] signOut error: $e');
    } finally {
      _profile = null;
      if (clearError) {
        _errorMessage = null;
      }
      _isLoading = false;
      notifyListeners();
    }
  }

  // --------------------------------------------------------------------------
  // ADMIN STAFF MANAGEMENT METHODS
  // --------------------------------------------------------------------------

  /// Admin method: Load all staff profiles
  Future<List<UserProfile>> loadAllStaff() async {
    if (!isAdmin) return [];

    try {
      final response = await _supabase
          .from('profiles')
          .select()
          .order('created_at', ascending: false);

      final List<UserProfile> list = [];
      for (final row in (response as List)) {
        list.add(UserProfile.fromJson(row as Map<String, dynamic>));
      }
      return list;
    } catch (e) {
      debugPrint('[AuthProvider] loadAllStaff error: $e');
      _errorMessage = 'Failed to load staff list: $e';
      notifyListeners();
      return [];
    }
  }

  /// Admin method: Create a new staff account via atomic Supabase RPC
  Future<({bool success, String? message})> createStaffAccount({
    required String email,
    required String password,
    required String fullName,
    required List<String> allowedSections,
    String terminalPrefix = 'A',
    String? assignedFloor,
    String role = 'staff',
  }) async {
    if (!isAdmin) {
      return (success: false, message: 'Only administrators can create staff accounts.');
    }

    try {
      final cleanEmail = email.trim().toLowerCase();
      final cleanPassword = password.trim();
      final cleanName = fullName.trim();
      final cleanTerm = terminalPrefix.trim().toUpperCase();
      final cleanFloor = assignedFloor?.trim().isEmpty == true ? null : assignedFloor?.trim();

      if (cleanEmail.isEmpty || cleanPassword.isEmpty || cleanName.isEmpty) {
        return (success: false, message: 'All fields are required.');
      }
      if (cleanPassword.length < 6) {
        return (success: false, message: 'Password must be at least 6 characters.');
      }

      dynamic res;
      try {
        res = await _supabase.rpc('create_staff_user', params: {
          'p_email': cleanEmail,
          'p_password': cleanPassword,
          'p_full_name': cleanName,
          'p_role': role,
          'p_allowed_sections': allowedSections,
          'p_terminal_prefix': cleanTerm.isEmpty ? 'A' : cleanTerm,
          'p_assigned_floor': cleanFloor,
        });
      } catch (_) {
        // Backward compatibility if p_assigned_floor parameter not yet deployed to RPC
        res = await _supabase.rpc('create_staff_user', params: {
          'p_email': cleanEmail,
          'p_password': cleanPassword,
          'p_full_name': cleanName,
          'p_role': role,
          'p_allowed_sections': allowedSections,
          'p_terminal_prefix': cleanTerm.isEmpty ? 'A' : cleanTerm,
        });
        if (cleanFloor != null && res is Map && res['admin_id'] != null) {
          try {
            await _supabase.from('profiles').update({'assigned_floor': cleanFloor}).eq('id', res['admin_id']);
          } catch (_) {}
        }
      }

      if (res is Map && res['success'] == true) {
        return (success: true, message: 'Staff account created successfully.');
      }
      return (success: false, message: res?['message']?.toString() ?? 'Failed to create staff account.');
    } catch (e) {
      return (success: false, message: 'Failed to create staff: $e');
    }
  }

  /// Admin method: Update staff permissions and active status
  Future<({bool success, String? message})> updateStaffProfile({
    required String targetUserId,
    required String fullName,
    required List<String> allowedSections,
    required bool isActive,
    String terminalPrefix = 'A',
    String? assignedFloor,
    String? role,
  }) async {
    if (!isAdmin) {
      return (success: false, message: 'Only administrators can update staff.');
    }

    try {
      final cleanTerm = terminalPrefix.trim().toUpperCase();
      final cleanFloor = assignedFloor?.trim().isEmpty == true ? null : assignedFloor?.trim();
      final cleanRole = role?.trim().toLowerCase();

      dynamic res;
      try {
        res = await _supabase.rpc('update_staff_profile', params: {
          'p_target_user_id': targetUserId,
          'p_full_name': fullName.trim(),
          'p_allowed_sections': allowedSections,
          'p_is_active': isActive,
          'p_terminal_prefix': cleanTerm.isEmpty ? 'A' : cleanTerm,
          'p_assigned_floor': cleanFloor,
          'p_role': cleanRole,
        });
      } catch (_) {
        // Fallback: direct update if RPC does not yet take p_role
        try {
          res = await _supabase.rpc('update_staff_profile', params: {
            'p_target_user_id': targetUserId,
            'p_full_name': fullName.trim(),
            'p_allowed_sections': allowedSections,
            'p_is_active': isActive,
            'p_terminal_prefix': cleanTerm.isEmpty ? 'A' : cleanTerm,
            'p_assigned_floor': cleanFloor,
          });
        } catch (_) {}

        final updateData = <String, dynamic>{
          'full_name': fullName.trim(),
          'allowed_sections': allowedSections,
          'is_active': isActive,
          'terminal_prefix': cleanTerm.isEmpty ? 'A' : cleanTerm,
          'assigned_floor': cleanFloor,
        };
        if (cleanRole != null) {
          updateData['role'] = cleanRole;
        }

        await _supabase.from('profiles').update(updateData).eq('id', targetUserId);

        return (success: true, message: 'Staff updated successfully.');
      }

      if (res is Map && res['success'] == true) {
        return (success: true, message: 'Staff updated successfully.');
      }
      return (success: false, message: res?['message']?.toString() ?? 'Failed to update staff.');
    } catch (e) {
      return (success: false, message: 'Failed to update staff: $e');
    }
  }

  /// Admin method: Permanently delete a staff account via atomic Supabase RPC
  Future<({bool success, String? message})> deleteStaffAccount(String targetUserId) async {
    if (!isAdmin) {
      return (success: false, message: 'Only administrators can delete staff.');
    }

    try {
      final res = await _supabase.rpc('delete_staff_user', params: {
        'p_target_user_id': targetUserId,
      });

      if (res is Map && res['success'] == true) {
        return (success: true, message: 'Staff account deleted successfully.');
      }
      return (success: false, message: res?['message']?.toString() ?? 'Failed to delete staff.');
    } catch (e) {
      return (success: false, message: 'Failed to delete staff: $e');
    }
  }
}

