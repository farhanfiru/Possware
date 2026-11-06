import 'package:flutter/material.dart';

/// CFC Centralized Shop Registry for Resolving Shop Names across Receipts, Dialogs, and Prints
class ShopRegistry {
  static final Map<String, String> _lookup = {
    '11111111-1111-1111-1111-111111111101': 'Thejaj',
    '11111111-1111-1111-1111-111111111102': 'Fruvia',
    '11111111-1111-1111-1111-111111111103': 'Chai Latte',
    '11111111-1111-1111-1111-111111111104': 'Smoochos',
  };

  static void registerShop(String id, String name) {
    if (id.isNotEmpty && name.isNotEmpty) {
      _lookup[id] = name;
      _lookup[id.toLowerCase()] = name;
    }
  }

  static String resolve(String? shopId, [String? currentName]) {
    if (currentName != null &&
        currentName.trim().isNotEmpty &&
        currentName.trim().toLowerCase() != 'shop' &&
        currentName.trim().toLowerCase() != 'null') {
      return currentName.trim();
    }
    if (shopId != null && shopId.isNotEmpty) {
      final found = _lookup[shopId] ?? _lookup[shopId.toLowerCase()];
      if (found != null) return found;
      final s = shopId.toLowerCase();
      if (s.contains('1101') || s.contains('thejaj')) return 'Thejaj';
      if (s.contains('1102') || s.contains('fruv')) return 'Fruvia';
      if (s.contains('1103') || s.contains('chai')) return 'Chai Latte';
      if (s.contains('1104') || s.contains('smoo')) return 'Smoochos';
    }
    return 'Food Court';
  }

  /// Themed color palette for each shop in CFC Food Court
  static ({Color bg, Color border, Color text}) getShopColors(String shopName) {
    final s = shopName.toLowerCase();
    if (s.contains('thejaj')) {
      return (
        bg: const Color(0xFFFFF7ED),     // Warm Orange/Amber tint
        border: const Color(0xFFFDBA74),
        text: const Color(0xFFC2410C),
      );
    } else if (s.contains('fruv')) {
      return (
        bg: const Color(0xFFECFDF5),     // Fresh Emerald/Green tint
        border: const Color(0xFFA7F3D0),
        text: const Color(0xFF047857),
      );
    } else if (s.contains('chai')) {
      return (
        bg: const Color(0xFFFEF3C7),     // Warm Tea/Brown tint
        border: const Color(0xFFFDE68A),
        text: const Color(0xFFB45309),
      );
    } else if (s.contains('smoo')) {
      return (
        bg: const Color(0xFFFAF5FF),     // Rich Berry/Purple tint
        border: const Color(0xFFE9D5FF),
        text: const Color(0xFF7E22CE),
      );
    }
    return (
      bg: const Color(0xFFF8FAFC),
      border: const Color(0xFFCBD5E1),
      text: const Color(0xFF475569),
    );
  }
}

