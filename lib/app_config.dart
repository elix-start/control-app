import 'dart:convert';
import 'package:flutter/services.dart' show rootBundle;

class AppConfig {
  final String backendUrl;
  AppConfig({required this.backendUrl});

  static AppConfig? _instance;
  static AppConfig get I => _instance!;

  static Future<void> load() async {
    final txt = await rootBundle.loadString('assets/app_config.json');
    final data = json.decode(txt) as Map<String, dynamic>;
    _instance = AppConfig(
      backendUrl: (data['backend_url'] as String?) ?? 'http://5.83.140.100:8000',
    );
  }
}
