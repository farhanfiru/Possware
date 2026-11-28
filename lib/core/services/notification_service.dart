import 'dart:async';
import 'dart:io' show Platform, Process;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NewOrderEvent {
  final String orderId;
  final String orderNumber;
  final String customerName;
  final double totalAmount;

  NewOrderEvent({
    required this.orderId,
    required this.orderNumber,
    required this.customerName,
    required this.totalAmount,
  });

  String get displayIdentifier {
    final parts = orderNumber.split('-');
    if (parts.length >= 3) {
      return '#${parts.last}';
    }
    return '#$orderNumber';
  }
}

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _notificationsPlugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  final StreamController<NewOrderEvent> _newOrderController = StreamController<NewOrderEvent>.broadcast();
  Stream<NewOrderEvent> get onNewOrder => _newOrderController.stream;

  Future<void> initialize() async {
    if (_initialized) return;

    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const darwinInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );

      const initSettings = InitializationSettings(
        android: androidInit,
        iOS: darwinInit,
        macOS: darwinInit,
      );

      await _notificationsPlugin.initialize(
        settings: initSettings,
        onDidReceiveNotificationResponse: (details) {
          // Handle tap on notification
        },
      );

      // Create notification channel for Android
      final androidPlatform = _notificationsPlugin.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
      if (androidPlatform != null) {
        await androidPlatform.requestNotificationsPermission();
        const channel = AndroidNotificationChannel(
          'cfc_delivery_channel',
          'Delivery Orders',
          description: 'Notifications for new delivery orders',
          importance: Importance.max,
          enableVibration: true,
          playSound: true,
        );
        await androidPlatform.createNotificationChannel(channel);
      }

      _initialized = true;
    } catch (e) {
      // Don't crash app if notification initialization fails
    }
  }

  Future<void> showNewOrderNotification({
    required String orderId,
    required String orderNumber,
    required String customerName,
    required double totalAmount,
  }) async {
    // 1. Trigger haptic and audio feedback
    try {
      HapticFeedback.heavyImpact();
      SystemSound.play(SystemSoundType.alert);
    } catch (_) {}

    // 2. Broadcast to in-app listeners
    final event = NewOrderEvent(
      orderId: orderId,
      orderNumber: orderNumber,
      customerName: customerName,
      totalAmount: totalAmount,
    );
    _newOrderController.add(event);

    // 3. Trigger native Windows toast notification
    if (!kIsWeb && Platform.isWindows) {
      try {
        final cleanCust = customerName.replaceAll("'", " ").replaceAll('"', ' ');
        final cleanNum = orderNumber.replaceAll("'", " ").replaceAll('"', ' ');
        final psCode = '''
[Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime] | Out-Null
[Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime] | Out-Null
\$template = [Windows.UI.Notifications.ToastNotificationManager]::GetTemplateContent([Windows.UI.Notifications.ToastTemplateType]::ToastText02)
\$textNodes = \$template.GetElementsByTagName('text')
\$textNodes.Item(0).AppendChild(\$template.CreateTextNode('POSWare Delivery - New Order')) | Out-Null
\$textNodes.Item(1).AppendChild(\$template.CreateTextNode('Order #$cleanNum • ${cleanCust.isNotEmpty ? cleanCust : "Customer"} • Rs. ${totalAmount.toInt()}')) | Out-Null
\$toast = [Windows.UI.Notifications.ToastNotification]::new(\$template)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\\WindowsPowerShell\\v1.0\\powershell.exe').Show(\$toast)
''';
        Process.run('powershell', ['-NoProfile', '-WindowStyle', 'Hidden', '-Command', psCode]);
      } catch (e) {
        debugPrint('Windows native toast notification error: $e');
      }
    }

    // 4. Trigger system status bar notification for mobile (Android heads-up banner & iOS)
    try {
      const androidDetails = AndroidNotificationDetails(
        'cfc_delivery_channel',
        'Delivery Orders',
        channelDescription: 'Notifications for new delivery orders',
        importance: Importance.max,
        priority: Priority.high,
        ticker: 'New Order',
        playSound: true,
        enableVibration: true,
        icon: '@mipmap/ic_launcher',
      );

      const notificationDetails = NotificationDetails(
        android: androidDetails,
        iOS: DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
        ),
      );

      final notifId = orderId.hashCode & 0x7FFFFFFF;
      final bodyText = 'Order #$orderNumber • ${customerName.isNotEmpty ? customerName : "Customer"} • ₹${totalAmount.toInt()}';

      await _notificationsPlugin.show(
        id: notifId,
        title: 'New Order',
        body: bodyText,
        notificationDetails: notificationDetails,
        payload: orderId,
      );
    } catch (_) {}
  }
}
