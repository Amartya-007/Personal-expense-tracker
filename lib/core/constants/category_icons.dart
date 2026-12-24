import 'package:flutter/material.dart';

/// Maps persisted category icon keys (stored in `categories.icon`) to Material
/// icons, and exposes the selectable catalog for the category editor.
class CategoryIcons {
  CategoryIcons._();

  static const Map<String, IconData> _icons = {
    'restaurant': Icons.restaurant_rounded,
    'shopping_cart': Icons.shopping_cart_rounded,
    'directions_bus': Icons.directions_bus_rounded,
    'shopping_bag': Icons.shopping_bag_rounded,
    'receipt_long': Icons.receipt_long_rounded,
    'movie': Icons.movie_rounded,
    'local_hospital': Icons.local_hospital_rounded,
    'school': Icons.school_rounded,
    'devices': Icons.devices_rounded,
    'more_horiz': Icons.more_horiz_rounded,
    'payments': Icons.payments_rounded,
    'work': Icons.work_rounded,
    'trending_up': Icons.trending_up_rounded,
    'account_balance_wallet': Icons.account_balance_wallet_rounded,
    'category': Icons.category_rounded,
    'local_cafe': Icons.local_cafe_rounded,
    'fastfood': Icons.fastfood_rounded,
    'home': Icons.home_rounded,
    'bolt': Icons.bolt_rounded,
    'wifi': Icons.wifi_rounded,
    'phone_android': Icons.phone_android_rounded,
    'local_gas_station': Icons.local_gas_station_rounded,
    'flight': Icons.flight_rounded,
    'directions_car': Icons.directions_car_rounded,
    'fitness_center': Icons.fitness_center_rounded,
    'pets': Icons.pets_rounded,
    'card_giftcard': Icons.card_giftcard_rounded,
    'checkroom': Icons.checkroom_rounded,
    'sports_esports': Icons.sports_esports_rounded,
    'music_note': Icons.music_note_rounded,
    'menu_book': Icons.menu_book_rounded,
    'savings': Icons.savings_rounded,
    'account_balance': Icons.account_balance_rounded,
    'storefront': Icons.storefront_rounded,
    'volunteer_activism': Icons.volunteer_activism_rounded,
    'child_care': Icons.child_care_rounded,
    'build': Icons.build_rounded,
    'spa': Icons.spa_rounded,
  };

  static const List<String> selectableKeys = [
    'restaurant',
    'local_cafe',
    'fastfood',
    'shopping_cart',
    'shopping_bag',
    'checkroom',
    'directions_bus',
    'directions_car',
    'local_gas_station',
    'flight',
    'home',
    'bolt',
    'wifi',
    'phone_android',
    'receipt_long',
    'movie',
    'music_note',
    'sports_esports',
    'local_hospital',
    'fitness_center',
    'spa',
    'school',
    'menu_book',
    'devices',
    'pets',
    'child_care',
    'card_giftcard',
    'volunteer_activism',
    'build',
    'payments',
    'work',
    'storefront',
    'trending_up',
    'savings',
    'account_balance',
    'account_balance_wallet',
    'category',
    'more_horiz',
  ];

  static const List<Color> selectableColors = [
    Color(0xFFEF4444), // Red
    Color(0xFFF97316), // Orange
    Color(0xFFF59E0B), // Amber
    Color(0xFF16A34A), // Green
    Color(0xFF10B981), // Emerald
    Color(0xFF0D9488), // Teal
    Color(0xFF06B6D4), // Cyan
    Color(0xFF38BDF8), // Sky
    Color(0xFF3B82F6), // Blue
    Color(0xFF6366F1), // Indigo
    Color(0xFF8B5CF6), // Violet
    Color(0xFFC77DFF), // Purple
    Color(0xFFEC4899), // Pink
    Color(0xFF64748B), // Slate
  ];

  static IconData iconFor(String key) =>
      _icons[key] ?? Icons.category_rounded;
}
