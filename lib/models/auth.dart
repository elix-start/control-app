class User {
  final int id;
  final String email;
  User({required this.id, required this.email});

  factory User.fromJson(Map<String, dynamic> j) => User(
        id: j['id'] as int,
        email: j['email'] as String,
      );
}

class TokenResponse {
  final String accessToken;
  final String tokenType;
  TokenResponse({required this.accessToken, required this.tokenType});

  factory TokenResponse.fromJson(Map<String, dynamic> j) => TokenResponse(
        accessToken: j['access_token'] as String,
        tokenType: (j['token_type'] as String?) ?? 'bearer',
      );
}

class AuthResponse {
  final TokenResponse token;
  final User user;
  AuthResponse({required this.token, required this.user});

  factory AuthResponse.fromJson(Map<String, dynamic> j) => AuthResponse(
        token: TokenResponse.fromJson(j['token'] as Map<String, dynamic>),
        user: User.fromJson(j['user'] as Map<String, dynamic>),
      );
}
