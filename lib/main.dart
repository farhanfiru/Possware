import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'core/config/supabase_config.dart';
import 'core/services/local_storage_service.dart';
import 'core/services/offline_sync_service.dart';
import 'core/services/printer_service.dart';
import 'core/theme/app_theme.dart';
import 'providers/pos_provider.dart';
import 'ui/screens/splash_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 1. Global crash protection: Never allow silent black screens
  FlutterError.onError = (FlutterErrorDetails details) {
    FlutterError.presentError(details);
    debugPrint('CFC FlutterError: ${details.exceptionAsString()}');
  };

  PlatformDispatcher.instance.onError = (error, stack) {
    debugPrint('CFC Uncaught async error: $error\n$stack');
    return true; // Prevents app crash
  };

  ErrorWidget.builder = (FlutterErrorDetails details) {
    return Material(
      color: const Color(0xFF0F172A),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.restaurant_rounded, color: Colors.white, size: 48),
              const SizedBox(height: 16),
              const Text(
                'CFC Food Court POS',
                style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              Text(
                details.exceptionAsString(),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 11),
              ),
            ],
          ),
        ),
      ),
    );
  };

  // 2. Initialize local offline cache first (instant menu & tables, even if offline)
  try {
    await LocalStorageService().initialize();
  } catch (e) {
    debugPrint('LocalStorageService init warning: $e');
  }

  // 3. Initialize Supabase client safely with timeout (prevents startup hanging when offline)
  bool isSupabaseReady = false;
  try {
    await Supabase.initialize(
      url: SupabaseConfig.supabaseUrl,
      // ignore: deprecated_member_use
      anonKey: SupabaseConfig.supabaseAnonKey,
    ).timeout(const Duration(seconds: 4));
    isSupabaseReady = true;
  } catch (e) {
    debugPrint('Supabase initialize warning (offline mode active): $e');
  }

  // 4. Launch UI immediately so the user never sees a black screen!
  runApp(const CfcPosApp());

  // 5. Initialize background services asynchronously (non-blocking)
  scheduleMicrotask(() async {
    if (isSupabaseReady) {
      try {
        await OfflineSyncService().initialize(Supabase.instance.client);
      } catch (e) {
        debugPrint('OfflineSyncService init warning: $e');
      }
    }
    try {
      await PrinterService().initialize();
    } catch (e) {
      debugPrint('PrinterService init warning: $e');
    }
  });
}

class CfcPosApp extends StatelessWidget {
  const CfcPosApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => PosProvider()),
        ChangeNotifierProvider.value(value: OfflineSyncService()),
        ChangeNotifierProvider.value(value: PrinterService()),
      ],
      child: MaterialApp(
        title: 'CFC Multi-Shop Restaurant POS',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        scrollBehavior: const MaterialScrollBehavior().copyWith(
          overscroll: false,
          physics: const ClampingScrollPhysics(),
        ),
        home: const SplashScreen(),
      ),
    );
  }
}
