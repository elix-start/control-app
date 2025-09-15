import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/server.dart';
import '../services/server_service.dart';

class ServerDetailPage extends StatefulWidget {
  final ServerModel server;
  const ServerDetailPage({super.key, required this.server});

  @override
  State<ServerDetailPage> createState() => _ServerDetailPageState();
}

class _ProcessesTab extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final VoidCallback onRefresh;
  final void Function(int pid) onKill;
  final bool loading;
  const _ProcessesTab({
    required this.items,
    required this.onRefresh,
    required this.onKill,
    required this.loading,
  });

  String _fmtBytes(int b) {
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    double v = b.toDouble();
    int i = 0;
    while (v > 1024 && i < units.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(1)} ${units[i]}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          final p = items[i];
          final pid = (p['pid'] as int?) ?? 0;
          final name = (p['name'] as String?) ?? '';
          final user = (p['user'] as String?) ?? '';
          final cpu = (p['cpu'] as num?)?.toDouble() ?? 0;
          final rss = (p['rss'] as num?)?.toInt() ?? 0;
          return Card(
            elevation: 0,
            color: theme.colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(
                        child: Text(
                          '$name (PID: $pid)',
                          style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Завершить',
                        icon: const Icon(Icons.close, size: 20),
                        onPressed: () => onKill(pid),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text('USER: $user  •  RSS: ${_fmtBytes(rss)}', style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Text('CPU:', style: theme.textTheme.bodySmall),
                      const SizedBox(width: 8),
                      Expanded(
                        child: LinearProgressIndicator(
                          value: cpu / 100,
                          backgroundColor: theme.colorScheme.surfaceContainerHighest,
                          color: Colors.orange,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text('${cpu.toStringAsFixed(1)}%', style: theme.textTheme.bodySmall),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: loading ? null : onRefresh,
        label: const Text('Обновить'),
        icon: loading ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.refresh),
      ),
    );
  }
}

class _FilesTab extends StatelessWidget {
  final String path;
  final List<Map<String, dynamic>> entries;
  final void Function(String path) onOpenDir;
  final void Function(String path) onOpenFile;
  final VoidCallback onRefresh;
  final String? previewPath;
  final String? previewText;
  final int? previewSize;
  const _FilesTab({
    required this.path,
    required this.entries,
    required this.onOpenDir,
    required this.onOpenFile,
    required this.onRefresh,
    this.previewPath,
    this.previewText,
    this.previewSize,
  });

  String _parentPath(String p) {
    if (p.isEmpty) return p;
    // Support both Windows and POSIX
    final sep = p.contains('\\') ? '\\' : '/';
    final parts = p.split(RegExp(r"[\\/]"));
    if (parts.isEmpty) return p;
    parts.removeLast();
    if (parts.isEmpty) return p;
    var parent = parts.join(sep);
    if (parent.isEmpty && sep == '/') parent = '/';
    return parent;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Card(
            elevation: 0,
            color: theme.colorScheme.surfaceContainer,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12.0),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      path.isEmpty ? '(корень)' : path,
                      style: theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Вверх',
                    icon: const Icon(Icons.arrow_upward_rounded),
                    onPressed: path.isEmpty ? null : () => onOpenDir(_parentPath(path)),
                  ),
                  IconButton(
                    tooltip: 'Обновить',
                    icon: const Icon(Icons.refresh_rounded),
                    onPressed: onRefresh,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  flex: 2,
                  child: Card(
                    elevation: 0,
                    color: theme.colorScheme.surfaceContainer,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: ListView.separated(
                      itemCount: entries.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final e = entries[i];
                        final name = (e['name'] as String?) ?? '';
                        final isDir = e['is_dir'] == true;
                        final fullPath = (e['path'] as String?) ?? name;
                        return ListTile(
                          leading: Icon(isDir ? Icons.folder_rounded : Icons.article_rounded, color: isDir ? Colors.amber.shade700 : null),
                          title: Text(name, style: theme.textTheme.bodyMedium),
                          onTap: () => isDir ? onOpenDir(fullPath) : onOpenFile(fullPath),
                          dense: true,
                        );
                      },
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  flex: 3,
                  child: Card(
                    elevation: 0,
                    color: theme.colorScheme.surfaceContainer,
                    margin: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    child: Padding(
                      padding: const EdgeInsets.all(12.0),
                      child: previewPath == null
                          ? Center(
                              child: Text('Предпросмотр файла', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(previewPath!, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: Text(
                                      previewText ?? '',
                                      style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                                    ),
                                  ),
                                ),
                                if (previewSize != null)
                                  Text(
                                    'Размер: $previewSize байт',
                                    textAlign: TextAlign.right,
                                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                                  ),
                              ],
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActionsTab extends StatelessWidget {
  final Map<String, dynamic>? sysInfo;
  final Uint8List? screenshot;
  final String? clipboardText;
  final VoidCallback onSysInfo;
  final VoidCallback onScreenshot;
  final VoidCallback onClipboardGet;
  final Future<void> Function() onClipboardSet;
  const _ActionsTab({
    required this.sysInfo,
    required this.screenshot,
    required this.clipboardText,
    required this.onSysInfo,
    required this.onScreenshot,
    required this.onClipboardGet,
    required this.onClipboardSet,
  });

  @override
  Widget build(BuildContext context) {
    final info = sysInfo ?? {};
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: 2.5,
            children: [
              _ActionButton(icon: Icons.info_outline_rounded, label: 'Сист. инфо', onPressed: onSysInfo),
              _ActionButton(icon: Icons.screenshot_monitor_rounded, label: 'Скриншот', onPressed: onScreenshot),
              _ActionButton(icon: Icons.content_paste_go_rounded, label: 'Буфер', onPressed: onClipboardGet),
              _ActionButton(icon: Icons.content_paste_off_rounded, label: 'Буфер (set)', onPressed: () => onClipboardSet()),
            ],
          ),
          const SizedBox(height: 16),
          if (info.isNotEmpty)
            _InfoCard(
              title: 'Система',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: info.entries.map((e) => Text('${e.key}: ${e.value}')).toList(),
              ),
            ),
          if (screenshot != null)
            _InfoCard(
              title: 'Скриншот',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(screenshot!, fit: BoxFit.contain),
              ),
            ),
          if (clipboardText != null)
            _InfoCard(
              title: 'Буфер обмена',
              child: Text(clipboardText!),
            ),
        ],
      ),
    );
  }
}

class _ActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  const _ActionButton({required this.icon, required this.label, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      color: theme.colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: theme.colorScheme.primary),
            const SizedBox(height: 8),
            Text(label, style: theme.textTheme.bodyMedium),
          ],
        ),
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  final String title;
  final Widget child;
  const _InfoCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      color: theme.colorScheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _ServerDetailPageState extends State<ServerDetailPage> with TickerProviderStateMixin {
  WebSocketChannel? _channel;
  bool _online = false;
  double _cpu = 0;
  double _memPercent = 0;
  double _diskPercent = 0;
  int _memUsed = 0;
  int _memTotal = 0;

  final _outCtrl = ScrollController();
  final List<String> _output = [];
  final _inputCtrl = TextEditingController();

  // New state for advanced features
  List<Map<String, dynamic>> _ps = [];
  bool _psLoading = false;

  List<Map<String, dynamic>> _files = [];
  String _currentPath = '';
  String? _filePreviewPath;
  String? _filePreviewText;
  int? _filePreviewSize;

  Map<String, dynamic>? _sysInfo;
  Uint8List? _screenshot;
  String? _clipboardText;

  late final TabController _tabController;

  @override
  void initState() {
    super.initState();
    _online = widget.server.online;
    _tabController = TabController(length: 5, vsync: this);
    _connect();
  }

  @override
  void dispose() {
    _tabController.dispose();
    _inputCtrl.dispose();
    _outCtrl.dispose();
    _channel?.sink.close();
    super.dispose();
  }

  Future<void> _connect() async {
    try {
      print('[DEBUG] Connecting to WebSocket for server ${widget.server.id}');
      final ch = await ServerService.I.connectWs(widget.server.id);
      setState(() => _channel = ch);
      print('[DEBUG] WebSocket connected successfully');
      
      // Request initial data for new tabs
      ch.sink.add(jsonEncode({'type': 'sys_info'}));
      ch.sink.add(jsonEncode({'type': 'ps_list'}));
      ch.sink.add(jsonEncode({'type': 'file_list', 'payload': {}}));
      print('[DEBUG] Initial requests sent');
      
      ch.stream.listen((event) {
        print('[DEBUG] Received WebSocket message: $event');
        try {
          final data = jsonDecode(event as String) as Map<String, dynamic>;
          final type = data['type'] as String?;
          final payload = data['payload'];
          if (type == 'status') {
            final online = (payload as Map<String, dynamic>)['online'] as bool? ?? false;
            setState(() => _online = online);
          } else if (type == 'metrics') {
            final p = payload as Map<String, dynamic>;
            setState(() {
              _cpu = (p['cpu'] as num?)?.toDouble() ?? 0;
              _memPercent = (p['mem_percent'] as num?)?.toDouble() ?? 0;
              _diskPercent = (p['disk_percent'] as num?)?.toDouble() ?? 0;
              _memUsed = (p['mem_used'] as num?)?.toInt() ?? 0;
              _memTotal = (p['mem_total'] as num?)?.toInt() ?? 0;
            });
          } else if (type == 'term_out') {
            final p = payload as Map<String, dynamic>;
            final line = (p['line'] as String?) ?? '';
            setState(() {
              _output.add(line);
            });
            _autoScroll();
          } else if (type == 'ps_list') {
            final p = payload as Map<String, dynamic>;
            final items = (p['items'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
            setState(() {
              _ps = items;
              _psLoading = false;
            });
          } else if (type == 'file_list') {
            final p = payload as Map<String, dynamic>;
            final entries = (p['entries'] as List<dynamic>? ?? []).cast<Map<String, dynamic>>();
            setState(() {
              _files = entries;
              _currentPath = (p['path'] as String?) ?? _currentPath;
            });
          } else if (type == 'file_read') {
            final p = payload as Map<String, dynamic>;
            final ok = p['ok'] == true;
            if (ok) {
              final b64 = p['b64'] as String?;
              String? txt;
              if (b64 != null) {
                try {
                  final bytes = base64Decode(b64);
                  // Use String.fromCharCodes instead of utf8.decode to avoid dart:io on web
                  txt = String.fromCharCodes(bytes);
                } catch (_) {}
              }
              setState(() {
                _filePreviewPath = p['path'] as String?;
                _filePreviewText = txt ?? '<binary data>'; 
                _filePreviewSize = (b64 != null) ? (base64Decode(b64).length) : null;
              });
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('file_read: ${p['error']}')));
            }
          } else if (type == 'sys_info') {
            setState(() => _sysInfo = (payload as Map<String, dynamic>));
          } else if (type == 'screenshot') {
            final p = payload as Map<String, dynamic>;
            if (p['ok'] == true && p['b64'] is String) {
              try {
                setState(() => _screenshot = base64Decode(p['b64'] as String));
              } catch (_) {}
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('screenshot: ${p['error']}')));
            }
          } else if (type == 'clipboard_get') {
            final p = payload as Map<String, dynamic>;
            if (p['ok'] == true) {
              setState(() => _clipboardText = p['text'] as String?);
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('clipboard_get: ${p['error']}')));
            }
          } else if (type == 'clipboard_set') {
            final p = payload as Map<String, dynamic>;
            if (p['ok'] == true) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Буфер обмена установлен')));
            } else {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('clipboard_set: ${p['error']}')));
            }
          }
        } catch (e) {
          print('[DEBUG] Error processing WebSocket message: $e');
        }
      }, onDone: () {
        print('[DEBUG] WebSocket connection closed');
        setState(() => _online = false);
      }, onError: (error) {
        print('[DEBUG] WebSocket error: $error');
        setState(() => _online = false);
      });
    } catch (e) {
      print('[DEBUG] WebSocket connection failed: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('WS ошибка: $e')));
      setState(() => _online = false);
      
      // Retry connection after 3 seconds
      Future.delayed(const Duration(seconds: 3), () {
        if (mounted) {
          print('[DEBUG] Retrying WebSocket connection...');
          _connect();
        }
      });
    }
  }

  void _autoScroll() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_outCtrl.hasClients) return;
      _outCtrl.animateTo(
        _outCtrl.position.maxScrollExtent + 60,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    });
  }

  void _sendCmd() {
    final cmd = _inputCtrl.text.trim();
    if (cmd.isEmpty) return;
    final ch = _channel;
    if (ch == null) return;
    ch.sink.add(jsonEncode({
      'type': 'term_in',
      'payload': {'cmd': cmd},
    }));
    _inputCtrl.clear();
  }

  // --- New actions ---
  void _requestPsList() {
    final ch = _channel; if (ch == null) return;
    setState(() => _psLoading = true);
    ch.sink.add(jsonEncode({'type': 'ps_list'}));
  }

  void _killProcess(int pid) {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'ps_kill', 'payload': {'pid': pid}}));
    // Refresh list after a short delay
    Future.delayed(const Duration(milliseconds: 400), _requestPsList);
  }

  void _listPath([String? path]) {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'file_list', 'payload': path != null ? {'path': path} : {}}));
  }

  void _readFile(String path) {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'file_read', 'payload': {'path': path, 'max_bytes': 200000}}));
  }

  void _requestSysInfo() {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'sys_info'}));
  }

  void _requestScreenshot() {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'screenshot'}));
  }

  void _getClipboard() {
    final ch = _channel; if (ch == null) return;
    ch.sink.add(jsonEncode({'type': 'clipboard_get'}));
  }

  Future<void> _setClipboardDialog() async {
    final ch = _channel; if (ch == null) return;
    final ctrl = TextEditingController(text: _clipboardText ?? '');
    final text = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Установить буфер обмена'),
        content: TextField(controller: ctrl, maxLines: 5),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text), child: const Text('ОК')),
        ],
      ),
    );
    if (text == null) return;
    ch.sink.add(jsonEncode({'type': 'clipboard_set', 'payload': {'text': text}}));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            Hero(
              tag: 'srv_${widget.server.id}_status',
              child: Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: _online ? Colors.green : Colors.grey,
                  shape: BoxShape.circle,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Flexible(child: Text(widget.server.name ?? 'Сервер ${widget.server.code}')),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(60),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(25),
            ),
            child: TabBar(
              controller: _tabController,
              indicator: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              dividerColor: Colors.transparent,
              labelColor: const Color(0xFF1E293B),
              unselectedLabelColor: const Color(0xFF64748B),
              labelStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
              tabs: const [
                Tab(text: 'Мониторинг'),
                Tab(text: 'Терминал'),
                Tab(text: 'Процессы'),
                Tab(text: 'Файлы'),
                Tab(text: 'Управление'),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          _MonitoringTab(metrics: {
            'cpu': _cpu,
            'mem_percent': _memPercent,
            'mem_used': _memUsed,
            'mem_total': _memTotal,
            'disk_percent': _diskPercent,
            'time': DateTime.now().millisecondsSinceEpoch / 1000,
          }),
          _TerminalTab(output: _output, inputCtrl: _inputCtrl, onSend: _sendCmd, outCtrl: _outCtrl, online: _online),
          _ProcessesTab(items: _ps, onRefresh: _requestPsList, onKill: _killProcess, loading: _psLoading),
          _FilesTab(
            path: _currentPath,
            entries: _files,
            onOpenDir: (p) => _listPath(p),
            onOpenFile: (p) => _readFile(p),
            onRefresh: () => _listPath(_currentPath.isEmpty ? null : _currentPath),
            previewPath: _filePreviewPath,
            previewText: _filePreviewText,
            previewSize: _filePreviewSize,
          ),
          _ActionsTab(
            sysInfo: _sysInfo,
            screenshot: _screenshot,
            clipboardText: _clipboardText,
            onSysInfo: _requestSysInfo,
            onScreenshot: _requestScreenshot,
            onClipboardGet: _getClipboard,
            onClipboardSet: _setClipboardDialog,
          ),
        ],
      ),
    );
  }
}

class _MonitoringTab extends StatefulWidget {
  final Map<String, dynamic> metrics;
  _MonitoringTab({required this.metrics});

  @override
  State<_MonitoringTab> createState() => _MonitoringTabState();
}

class _MonitoringTabState extends State<_MonitoringTab> {
  final List<double> _cpuHistory = [];
  final List<double> _memHistory = [];
  final List<double> _diskHistory = [];
  final int _maxHistoryLength = 30;

  @override
  void didUpdateWidget(_MonitoringTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.metrics != widget.metrics) {
      _updateHistory();
    }
  }

  void _updateHistory() {
    final cpu = (widget.metrics['cpu'] as num?)?.toDouble() ?? 0.0;
    final mem = (widget.metrics['mem_percent'] as num?)?.toDouble() ?? 0.0;
    final disk = (widget.metrics['disk_percent'] as num?)?.toDouble() ?? 0.0;

    setState(() {
      _cpuHistory.add(cpu);
      _memHistory.add(mem);
      _diskHistory.add(disk);

      if (_cpuHistory.length > _maxHistoryLength) {
        _cpuHistory.removeAt(0);
        _memHistory.removeAt(0);
        _diskHistory.removeAt(0);
      }
    });
  }

  String _fmtBytes(int bytes) {
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}GB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cpu = (widget.metrics['cpu'] as num?)?.toDouble() ?? 0.0;
    final memPercent = (widget.metrics['mem_percent'] as num?)?.toDouble() ?? 0.0;
    final memUsed = (widget.metrics['mem_used'] as num?)?.toInt() ?? 0;
    final memTotal = (widget.metrics['mem_total'] as num?)?.toInt() ?? 0;
    final diskPercent = (widget.metrics['disk_percent'] as num?)?.toDouble() ?? 0.0;

    return Container(
      color: const Color(0xFFF8FAFC),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GridView.count(
              crossAxisCount: 2,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 12,
              mainAxisSpacing: 12,
              childAspectRatio: 1.0,
              children: [
                _buildGradientMetricCard(
                  title: 'CPU',
                  value: cpu.toStringAsFixed(1),
                  unit: '%',
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF8B5CF6), Color(0xFFBB6BD9)],
                  ),
                  icon: Icons.speed_rounded,
                  percentage: cpu,
                ),
                _buildGradientMetricCard(
                  title: 'Memory',
                  value: memPercent.toStringAsFixed(1),
                  unit: '%',
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF06B6D4), Color(0xFF0891B2)],
                  ),
                  icon: Icons.memory_rounded,
                  percentage: memPercent,
                  subtitle: '${_fmtBytes(memUsed)} / ${_fmtBytes(memTotal)}',
                ),
                _buildGradientMetricCard(
                  title: 'Storage',
                  value: diskPercent.toStringAsFixed(1),
                  unit: '%',
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF8B5CF6), Color(0xFFBB6BD9)],
                  ),
                  icon: Icons.storage_rounded,
                  percentage: diskPercent,
                ),
                _buildGradientMetricCard(
                  title: 'Network',
                  value: '0.0',
                  unit: 'MB/s',
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF10B981), Color(0xFF059669)],
                  ),
                  icon: Icons.wifi_rounded,
                  percentage: 0.0,
                ),
              ],
            ),
            const SizedBox(height: 20),
            
            AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.grey.shade200),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          Icons.lightbulb_outline,
                          color: Colors.orange.shade600,
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Советы',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF1E293B),
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'Откройте вкладку Терминал, чтобы отправлять команды на сервер. Метрики обновляются каждые 2 секунды.',
                    style: TextStyle(
                      color: const Color(0xFF64748B),
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildGradientMetricCard({
    required String title,
    required String value,
    required String unit,
    required LinearGradient gradient,
    required IconData icon,
    required double percentage,
    String? subtitle,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
      decoration: BoxDecoration(
        gradient: gradient,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: gradient.colors.first.withOpacity(0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    icon,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                Text(
                  '$value$unit',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
            const Spacer(),
            Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 32,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 4),
            if (subtitle != null)
              Text(
                subtitle,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.8),
                  fontSize: 12,
                ),
              )
            else
              Text(
                title,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.9),
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                ),
              ),
            const SizedBox(height: 12),
            Container(
              height: 4,
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.3),
                borderRadius: BorderRadius.circular(2),
              ),
              child: FractionallySizedBox(
                alignment: Alignment.centerLeft,
                widthFactor: (percentage / 100).clamp(0.0, 1.0),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 800),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSystemInfoGrid() {
    final items = <String, String>{};
    widget.metrics.forEach((key, value) {
      if (!['cpu', 'mem_percent', 'mem_used', 'mem_total', 'disk_percent', 'time'].contains(key)) {
        items[key] = value.toString();
      }
    });

    return Column(
      children: items.entries.map((entry) {
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: Colors.grey.shade200),
          ),
          child: Row(
            children: [
              Expanded(
                flex: 2,
                child: Text(
                  entry.key,
                  style: const TextStyle(
                    fontWeight: FontWeight.w500,
                    color: Color(0xFF475569),
                  ),
                ),
              ),
              Expanded(
                flex: 3,
                child: Text(
                  entry.value,
                  style: const TextStyle(
                    color: Color(0xFF64748B),
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildPerformanceChart() {
    return Container(
      height: 200,
      padding: const EdgeInsets.all(16),
      child: CustomPaint(
        painter: _PerformanceChartPainter(
          cpuData: _cpuHistory,
          memData: _memHistory,
          diskData: _diskHistory,
        ),
        child: Container(),
      ),
    );
  }
}

class _MiniChartPainter extends CustomPainter {
  final List<double> data;
  final Color color;

  _MiniChartPainter(this.data, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (data.isEmpty) return;

    final paint = Paint()
      ..color = color.withOpacity(0.6)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final path = Path();
    final maxValue = data.reduce((a, b) => a > b ? a : b);
    final minValue = data.reduce((a, b) => a < b ? a : b);
    final range = maxValue - minValue;

    for (int i = 0; i < data.length; i++) {
      final x = (i / (data.length - 1)) * size.width;
      final y = range > 0 
          ? size.height - ((data[i] - minValue) / range) * size.height
          : size.height / 2;

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _PerformanceChartPainter extends CustomPainter {
  final List<double> cpuData;
  final List<double> memData;
  final List<double> diskData;

  _PerformanceChartPainter({
    required this.cpuData,
    required this.memData,
    required this.diskData,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (cpuData.isEmpty) return;

    final cpuPaint = Paint()
      ..color = const Color(0xFF3B82F6)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final memPaint = Paint()
      ..color = const Color(0xFF8B5CF6)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final diskPaint = Paint()
      ..color = const Color(0xFF06B6D4)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final gridPaint = Paint()
      ..color = Colors.grey.shade300
      ..strokeWidth = 0.5;

    // Draw grid
    for (int i = 0; i <= 4; i++) {
      final y = (i / 4) * size.height;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Draw CPU line
    _drawLine(canvas, size, cpuData, cpuPaint);
    
    // Draw Memory line
    _drawLine(canvas, size, memData, memPaint);
    
    // Draw Disk line
    _drawLine(canvas, size, diskData, diskPaint);
  }

  void _drawLine(Canvas canvas, Size size, List<double> data, Paint paint) {
    if (data.isEmpty) return;

    final path = Path();
    for (int i = 0; i < data.length; i++) {
      final x = (i / (data.length - 1)) * size.width;
      final y = size.height - (data[i] / 100) * size.height;

      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class _TerminalTab extends StatefulWidget {
  final List<String> output;
  final TextEditingController inputCtrl;
  final VoidCallback onSend;
  final ScrollController outCtrl;
  final bool online;
  const _TerminalTab({
    required this.output,
    required this.inputCtrl,
    required this.onSend,
    required this.outCtrl,
    required this.online,
  });

  @override
  State<_TerminalTab> createState() => _TerminalTabState();
}

class _TerminalTabState extends State<_TerminalTab> with TickerProviderStateMixin {
  late AnimationController _blinkController;
  late Animation<double> _blinkAnimation;
  
  @override
  void initState() {
    super.initState();
    _blinkController = AnimationController(
      duration: const Duration(milliseconds: 1000),
      vsync: this,
    );
    _blinkAnimation = Tween<double>(begin: 0.0, end: 1.0).animate(_blinkController);
    _blinkController.repeat(reverse: true);
  }

  @override
  void dispose() {
    _blinkController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            const Color(0xFF0F172A),
            const Color(0xFF1E293B),
          ],
        ),
      ),
      child: Column(
        children: [
          // Terminal Header
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF334155),
              border: Border(
                bottom: BorderSide(
                  color: const Color(0xFF475569),
                  width: 1,
                ),
              ),
            ),
            child: Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: Color(0xFFEF4444),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: Color(0xFFF59E0B),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  width: 12,
                  height: 12,
                  decoration: const BoxDecoration(
                    color: Color(0xFF10B981),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 16),
                Text(
                  'Terminal',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.8),
                    fontWeight: FontWeight.w500,
                    fontSize: 14,
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: widget.online ? const Color(0xFF10B981) : const Color(0xFF6B7280),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        widget.online ? 'Online' : 'Offline',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // Terminal Output
          Expanded(
            child: Container(
              padding: const EdgeInsets.all(16),
              child: ListView.builder(
                controller: widget.outCtrl,
                itemCount: widget.output.length + 1,
                itemBuilder: (_, i) {
                  if (i == widget.output.length) {
                    // Cursor line
                    return AnimatedBuilder(
                      animation: _blinkAnimation,
                      builder: (context, child) {
                        return Row(
                          children: [
                            Text(
                              '❯ ',
                              style: TextStyle(
                                fontFamily: 'Courier New',
                                color: const Color(0xFF10B981),
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Opacity(
                              opacity: _blinkAnimation.value,
                              child: Container(
                                width: 8,
                                height: 16,
                                color: const Color(0xFF10B981),
                              ),
                            ),
                          ],
                        );
                      },
                    );
                  }
                  
                  final line = widget.output[i].replaceAll('\r', '');
                  return TweenAnimationBuilder<double>(
                    duration: const Duration(milliseconds: 300),
                    tween: Tween(begin: 0.0, end: 1.0),
                    builder: (context, value, child) {
                      return Transform.translate(
                        offset: Offset(0, 20 * (1 - value)),
                        child: Opacity(
                          opacity: value,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 1),
                            child: SelectableText(
                              line,
                              style: TextStyle(
                                fontFamily: 'Courier New',
                                color: _getLineColor(line),
                                fontSize: 13,
                                height: 1.4,
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          // Terminal Input
          Container(
            decoration: BoxDecoration(
              color: const Color(0xFF334155),
              border: Border(
                top: BorderSide(
                  color: const Color(0xFF475569),
                  width: 1,
                ),
              ),
            ),
            padding: const EdgeInsets.all(12),
            child: Row(
              children: [
                Text(
                  '❯ ',
                  style: TextStyle(
                    fontFamily: 'Courier New',
                    color: const Color(0xFF10B981),
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: widget.inputCtrl,
                    enabled: widget.online,
                    onSubmitted: (_) => widget.onSend(),
                    style: TextStyle(
                      fontFamily: 'Courier New',
                      color: Colors.white,
                      fontSize: 14,
                    ),
                    decoration: InputDecoration(
                      hintText: widget.online ? 'Type a command...' : 'Server offline',
                      hintStyle: TextStyle(
                        color: Colors.white.withOpacity(0.5),
                        fontFamily: 'Courier New',
                      ),
                      border: InputBorder.none,
                      contentPadding: EdgeInsets.zero,
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    color: widget.online ? const Color(0xFF10B981) : const Color(0xFF6B7280),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: IconButton(
                    onPressed: widget.online ? widget.onSend : null,
                    icon: const Icon(Icons.send_rounded, color: Colors.white, size: 18),
                    padding: const EdgeInsets.all(8),
                    constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _getLineColor(String line) {
    if (line.startsWith('Error') || line.contains('error')) {
      return const Color(0xFFEF4444);
    } else if (line.startsWith('Warning') || line.contains('warning')) {
      return const Color(0xFFF59E0B);
    } else if (line.startsWith('Success') || line.contains('success')) {
      return const Color(0xFF10B981);
    } else if (line.startsWith('❯')) {
      return const Color(0xFF06B6D4);
    }
    return const Color(0xFFE2E8F0);
  }
}

class _MetricCard extends StatefulWidget {
  final String title;
  final String value;
  final Color color;
  final String? subtitle;
  final IconData icon;
  final double? percentage;

  const _MetricCard({
    required this.title,
    required this.value,
    required this.color,
    this.subtitle,
    required this.icon,
    this.percentage,
  });

  @override
  State<_MetricCard> createState() => _MetricCardState();
}

class _MetricCardState extends State<_MetricCard> with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _scaleAnimation;
  late Animation<double> _progressAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: const Duration(milliseconds: 800),
      vsync: this,
    );
    _scaleAnimation = Tween<double>(begin: 0.8, end: 1.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.elasticOut),
    );
    _progressAnimation = Tween<double>(begin: 0.0, end: widget.percentage ?? 0.0).animate(
      CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic),
    );
    _controller.forward();
  }

  @override
  void didUpdateWidget(_MetricCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.percentage != widget.percentage) {
      _progressAnimation = Tween<double>(
        begin: _progressAnimation.value,
        end: widget.percentage ?? 0.0,
      ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
      _controller.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.scale(
          scale: _scaleAnimation.value,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(20),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  widget.color.withOpacity(0.1),
                  widget.color.withOpacity(0.05),
                ],
              ),
              border: Border.all(
                color: widget.color.withOpacity(0.2),
                width: 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: widget.color.withOpacity(0.1),
                  blurRadius: 20,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Padding(
              padding: const EdgeInsets.all(20.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: widget.color.withOpacity(0.15),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(widget.icon, color: widget.color, size: 24),
                      ),
                      if (widget.percentage != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: widget.color.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${_progressAnimation.value.toStringAsFixed(1)}%',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: widget.color,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    widget.title,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurface.withOpacity(0.7),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    widget.value,
                    style: theme.textTheme.headlineLarge?.copyWith(
                      color: widget.color,
                      fontWeight: FontWeight.bold,
                      fontSize: 28,
                    ),
                  ),
                  if (widget.subtitle != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      widget.subtitle!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurface.withOpacity(0.6),
                      ),
                    ),
                  ],
                  if (widget.percentage != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      height: 6,
                      decoration: BoxDecoration(
                        color: widget.color.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(3),
                      ),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: _progressAnimation.value / 100,
                        child: Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [widget.color, widget.color.withOpacity(0.7)],
                            ),
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
