import 'package:web_socket_channel/html.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

WebSocketChannel connectWsPlatform(Uri uri) => HtmlWebSocketChannel.connect(uri.toString());
