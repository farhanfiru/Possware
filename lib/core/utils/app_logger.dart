import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class AppLogger {
  static Directory? _logDir;
  static File? _logFile;
  static bool _initialized = false;
  static final List<String> _pendingLogs = [];
  static bool _isWriting = false;

  static Future<void> initialize() async {
    if (_initialized) return;
    try {
      _logDir = await getApplicationDocumentsDirectory();
      _logFile = File('${_logDir!.path}${Platform.pathSeparator}cfc_sync_debug.log');
      _initialized = true;

      // Flush any early pending logs
      if (_pendingLogs.isNotEmpty) {
        final toWrite = List<String>.from(_pendingLogs);
        _pendingLogs.clear();
        for (final msg in toWrite) {
          _appendToFile(msg);
        }
      }
    } catch (e) {
      debugPrint('[AppLogger] Failed to init log file: $e');
    }
  }

  static void info(String message) {
    final line = '[${DateTime.now().toIso8601String()}] [INFO] $message';
    debugPrint(line);
    _queueLog(line);
  }

  static void error(String message, [dynamic error, StackTrace? stackTrace]) {
    final errDetail = error != null ? ' | Error: $error' : '';
    final stackDetail = stackTrace != null ? '\nStackTrace: $stackTrace' : '';
    final line = '[${DateTime.now().toIso8601String()}] [ERROR] $message$errDetail$stackDetail';
    debugPrint(line);
    _queueLog(line);
  }

  static void _queueLog(String line) {
    if (!_initialized || _logFile == null) {
      if (_pendingLogs.length < 500) {
        _pendingLogs.add(line);
      }
      initialize();
      return;
    }
    _appendToFile(line);
  }

  static Future<void> _appendToFile(String line) async {
    if (_logFile == null) return;
    _pendingLogs.add(line);
    if (_isWriting) return;
    _isWriting = true;

    try {
      while (_pendingLogs.isNotEmpty) {
        final batch = '${_pendingLogs.join('\n')}\n';
        _pendingLogs.clear();
        await _logFile!.writeAsString(batch, mode: FileMode.append, flush: true);
      }
    } catch (_) {
      // Ignore disk logging errors to never disrupt business logic
    } finally {
      _isWriting = false;
    }
  }
}
