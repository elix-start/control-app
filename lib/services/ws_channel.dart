import 'package:web_socket_channel/web_socket_channel.dart';

import 'ws_channel_io.dart' if (dart.library.html) 'ws_channel_html.dart';

WebSocketChannel connectWsChannel(Uri uri) => connectWsPlatform(uri);
