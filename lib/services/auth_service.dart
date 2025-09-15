import 'package:shared_preferences/shared_preferences.dart';
import '../models/auth.dart';
import 'api_client.dart';

class AuthService {
  static final AuthService I = AuthService._();
  AuthService._();

  Future<AuthResponse> register(String email, String password) async {
    final data = await ApiClient.I.post('/auth/register', {
      'email': email,
      'password': password,
    }, auth: false);
    final auth = AuthResponse.fromJson(data);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', auth.token.accessToken);
    await prefs.setString('user_email', auth.user.email);
    return auth;
  }

  Future<AuthResponse> login(String email, String password) async {
    final data = await ApiClient.I.post('/auth/login', {
      'email': email,
      'password': password,
    }, auth: false);
    final auth = AuthResponse.fromJson(data);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('jwt_token', auth.token.accessToken);
    await prefs.setString('user_email', auth.user.email);
    return auth;
  }

  Future<void> logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('jwt_token');
    await prefs.remove('user_email');
  }

  Future<bool> isLoggedIn() async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('jwt_token');
    return token != null && token.isNotEmpty;
  }

  Future<String?> token() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('jwt_token');
  }
}
