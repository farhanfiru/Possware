import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../core/config/supabase_config.dart';
import '../core/services/local_storage_service.dart';
import '../core/services/notification_service.dart';
import '../core/theme/app_theme.dart';
import '../providers/auth_provider.dart';
import '../ui/screens/login_screen.dart';
import 'providers/delivery_provider.dart';
import 'screens/delivery_home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Initialize Local Disk Cache
  try {
    await LocalStorageService().initialize();
  } catch (e) {
    debugPrint('[DeliveryApp] LocalStorageService init warning: $e');
  }

  // 2. Initialize Supabase Client with isolated delivery app session storage
  try {
    await Supabase.initialize(
      url: SupabaseConfig.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: SupabaseConfig.supabaseAnonKey,
      authOptions: FlutterAuthClientOptions(
        localStorage: SharedPreferencesLocalStorage(
          persistSessionKey: 'supabase.delivery_app.auth.token',
        ),
      ),
    ).timeout(const Duration(seconds: 4));
  } catch (e) {
    debugPrint('[DeliveryApp] Supabase initialize warning: $e');
  }

  // 3. Initialize Notification Service for Delivery alerts
  try {
    await NotificationService.instance.initialize();
  } catch (e) {
    debugPrint('[DeliveryApp] NotificationService init warning: $e');
  }

  runApp(const PoswareDeliveryApp());
}

class PoswareDeliveryApp extends StatelessWidget {
  const PoswareDeliveryApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => AuthProvider()),
        ChangeNotifierProvider(create: (_) => DeliveryProvider()),
      ],
      child: MaterialApp(
        title: 'POSWare Delivery',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          overscroll: false,
          physics: const ClampingScrollPhysics(),
        ),
        home: const DeliveryAuthGate(),
      ),
    );
  }
}

class DeliveryAuthGate extends StatefulWidget {
  const DeliveryAuthGate({super.key});

  @override
  State<DeliveryAuthGate> createState() => _DeliveryAuthGateState();
}

class _DeliveryAuthGateState extends State<DeliveryAuthGate> {
  bool _isChecking = true;

  @override
  void initState() {
    super.initState();
    _checkAuth();
  }

  Future<void> _checkAuth() async {
    final auth = context.read<AuthProvider>();
    await auth.checkExistingSession();
    if (mounted) {
      setState(() => _isChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isChecking) {
      return const Scaffold(
        backgroundColor: Colors.white,
        body: Center(
          child: CircularProgressIndicator(color: AppTheme.primary, strokeWidth: 2.5),
        ),
      );
    }

    final auth = context.watch<AuthProvider>();
    if (!auth.isAuthenticated || (auth.profile != null && !auth.profile!.canAccessDelivery)) {
      return const LoginScreen(destinationOnSuccess: DeliveryHomeScreen());
    }

    return const DeliveryHomeScreen();
  }
}
