import 'package:flutter/material.dart';
import 'services/auth_service.dart';
import 'app_config.dart';
import 'pages/auth_page.dart';
import 'pages/servers_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppConfig.load();
  final loggedIn = await AuthService.I.isLoggedIn();
  runApp(MyApp(startOnServers: loggedIn));
}

class MyApp extends StatelessWidget {
  final bool startOnServers;
  const MyApp({super.key, this.startOnServers = false});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Control App',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: Colors.blueAccent,
          brightness: Brightness.light,
        ),
        useMaterial3: true,
      ),
      initialRoute: startOnServers ? '/servers' : '/auth',
      routes: {
        '/auth': (_) => const AuthPage(),
        '/servers': (_) => const ServersPage(),
      },
    );
  }
}
