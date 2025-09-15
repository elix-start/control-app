import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../app_config.dart';
import '../models/server.dart';
import 'api_client.dart';
import 'ws_channel.dart';

class ServerService {
  static final ServerService I = ServerService._();
  ServerService._();

  Future<List<ServerModel>> listServers() async {
    final list = await ApiClient.I.getList('/client/servers');
    return list.map((e) => ServerModel.fromJson(e as Map<String, dynamic>)).toList();
  }

  Future<ServerModel> addByCode(String code) async {
    final res = await ApiClient.I.post('/client/servers/add', {'code': code});
    return ServerModel.fromJson(res);
  }

  Future<void> removeServer(int serverId) async {
    await ApiClient.I.delete('/client/servers/$serverId');
  }

  String _httpToWs(String url) {
    if (url.startsWith('https://')) return 'wss://' + url.substring('https://'.length);
    if (url.startsWith('http://')) return 'ws://' + url.substring('http://'.length);
    return url;
  }

  Future<WebSocketChannel> connectWs(int serverId) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token');
    final base = AppConfig.I.backendUrl;
    final wsBase = _httpToWs(base);
    final uri = Uri.parse('$wsBase/client/ws/$serverId?token=$token');
    
    print('[DEBUG] Connecting to WebSocket:');
    print('[DEBUG] - Server ID: $serverId');
    print('[DEBUG] - Backend URL: $base');
    print('[DEBUG] - WebSocket URL: $wsBase');
    print('[DEBUG] - Full URI: $uri');
    print('[DEBUG] - Token present: ${token != null}');
    
    try {
      final channel = connectWsChannel(uri);
      print('[DEBUG] WebSocket channel created successfully');
      return channel;
    } catch (e) {
      print('[DEBUG] Failed to create WebSocket channel: $e');
      rethrow;
    }
  }
}
