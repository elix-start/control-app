import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/server.dart';
import '../services/server_service.dart';
import '../services/api_client.dart';

class ServerDetailPage extends StatefulWidget {
  final ServerModel server;
  const ServerDetailPage({super.key, required this.server});

  @override
  State<ServerDetailPage> createState() => _ServerDetailPageState();
}

class _AITab extends StatefulWidget {
  final ServerModel server;

  const _AITab({required this.server});

  @override
  _AITabState createState() => _AITabState();
}

class _AITabState extends State<_AITab> {
  final TextEditingController _messageController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  List<ChatSession> _sessions = [];
  ChatSession? _currentSession;
  List<ChatMessage> _messages = [];
  bool _isTyping = false;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _loadSessions();
  }

  @override
  void dispose() {
    _messageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _loadSessions() async {
    setState(() => _isLoading = true);
    try {
      final response = await ApiClient.I.get('/client/ai/sessions/${widget.server.id}');
      final sessions = (response['sessions'] as List)
          .map((s) => ChatSession.fromJson(s))
          .toList();
      
      setState(() {
        _sessions = sessions;
        if (_sessions.isNotEmpty && _currentSession == null) {
          _currentSession = _sessions.first;
          _loadSessionMessages(_currentSession!.id);
        }
      });
    } catch (e) {
      print('Error loading sessions: $e');
    } finally {
      setState(() => _isLoading = false);
    }
  }

  Future<void> _loadSessionMessages(String sessionId) async {
    try {
      final response = await ApiClient.I.get('/client/ai/sessions/$sessionId/messages');
      final messages = (response['messages'] as List)
          .map((m) => ChatMessage(
                text: m['content'],
                isUser: m['role'] == 'user',
                timestamp: DateTime.parse(m['timestamp']),
              ))
          .toList();
      
      setState(() {
        _messages = messages;
      });
      _scrollToBottom();
    } catch (e) {
      print('Error loading messages: $e');
    }
  }

  Future<void> _createNewSession() async {
    try {
      final response = await ApiClient.I.post('/client/ai/sessions/${widget.server.id}/new', {});
      final newSession = ChatSession(
        id: response['session_id'],
        name: response['name'],
        messageCount: 0,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      
      setState(() {
        _sessions.insert(0, newSession);
        _currentSession = newSession;
        _messages = [
          ChatMessage(
            text: 'Привет! Я ваш ИИ-ассистент для управления сервером. У меня есть собственная терминальная сессия для выполнения команд. Чем могу помочь?',
            isUser: false,
            timestamp: DateTime.now(),
          )
        ];
      });
      _scrollToBottom();
    } catch (e) {
      print('Error creating session: $e');
    }
  }

  Future<void> _deleteSession(String sessionId) async {
    try {
      await ApiClient.I.delete('/client/ai/sessions/$sessionId');
      setState(() {
        _sessions.removeWhere((s) => s.id == sessionId);
        if (_currentSession?.id == sessionId) {
          _currentSession = _sessions.isNotEmpty ? _sessions.first : null;
          if (_currentSession != null) {
            _loadSessionMessages(_currentSession!.id);
          } else {
            _messages.clear();
          }
        }
      });
    } catch (e) {
      print('Error deleting session: $e');
    }
  }

  void _switchSession(ChatSession session) {
    if (_currentSession?.id != session.id) {
      setState(() {
        _currentSession = session;
      });
      _loadSessionMessages(session.id);
    }
  }

  void _sendMessage() async {
    final text = _messageController.text.trim();
    if (text.isEmpty || _currentSession == null) return;

    setState(() {
      _messages.add(ChatMessage(
        text: text,
        isUser: true,
        timestamp: DateTime.now(),
      ));
      _isTyping = true;
    });

    _messageController.clear();
    _scrollToBottom();

    try {
      // Отправляем запрос к реальному ИИ через backend с session_id
      final response = await ApiClient.I.post('/client/ai/chat', {
        'message': text,
        'server_id': widget.server.id,
        'session_id': _currentSession!.id,
      });

      if (mounted) {
        final aiResponse = response['response'] as String;
        
        // Проверяем, содержит ли ответ команды для выполнения
        if (aiResponse.contains('🔧 Выполнена команда:') || 
            aiResponse.contains('💻 Системная информация:') ||
            aiResponse.contains('⚙️ Активные процессы:') ||
            aiResponse.contains('📁 Содержимое папки') ||
            aiResponse.contains('📸 Скриншот сделан') ||
            aiResponse.contains('📋 Содержимое буфера обмена:')) {
          // Это результат выполнения команды - показываем с особым форматированием
          setState(() {
            _messages.add(ChatMessage(
              text: aiResponse,
              isUser: false,
              timestamp: DateTime.now(),
              isCommandResult: true,
            ));
            _isTyping = false;
          });
        } else {
          // Обычный ответ ИИ
          setState(() {
            _messages.add(ChatMessage(
              text: aiResponse,
              isUser: false,
              timestamp: DateTime.now(),
            ));
            _isTyping = false;
          });
        }
        _scrollToBottom();
        
        // Обновляем счетчик сообщений в сессии
        final sessionIndex = _sessions.indexWhere((s) => s.id == _currentSession!.id);
        if (sessionIndex != -1) {
          _sessions[sessionIndex] = ChatSession(
            id: _currentSession!.id,
            name: _currentSession!.name,
            messageCount: _messages.length,
            createdAt: _currentSession!.createdAt,
            updatedAt: DateTime.now(),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _messages.add(ChatMessage(
            text: 'Извините, произошла ошибка при обращении к ИИ. Попробуйте еще раз.',
            isUser: false,
            timestamp: DateTime.now(),
          ));
          _isTyping = false;
        });
        _scrollToBottom();
      }
    }
  }


  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      body: Row(
        children: [
          // Боковая панель с чатами
          Container(
            width: 280,
            decoration: BoxDecoration(
              color: Colors.grey.shade50,
              border: Border(
                right: BorderSide(
                  color: Colors.grey.shade200,
                  width: 1,
                ),
              ),
            ),
            child: Column(
              children: [
                // Заголовок панели чатов
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    border: Border(
                      bottom: BorderSide(
                        color: Colors.grey.shade200,
                        width: 1,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.chat_bubble_outline,
                        color: Colors.grey.shade600,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'ИИ Чаты',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: Colors.grey.shade800,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        onPressed: _createNewSession,
                        icon: Icon(
                          Icons.add,
                          color: Colors.blue.shade600,
                          size: 20,
                        ),
                        tooltip: 'Новый чат',
                      ),
                    ],
                  ),
                ),
                
                // Список чатов
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _sessions.isEmpty
                          ? Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(
                                    Icons.chat_bubble_outline,
                                    size: 48,
                                    color: Colors.grey.shade400,
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    'Нет чатов',
                                    style: TextStyle(
                                      fontSize: 16,
                                      color: Colors.grey.shade600,
                                    ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    'Создайте новый чат для начала',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade500,
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  ElevatedButton.icon(
                                    onPressed: _createNewSession,
                                    icon: const Icon(Icons.add, size: 16),
                                    label: const Text('Новый чат'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: Colors.blue.shade600,
                                      foregroundColor: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            )
                          : ListView.builder(
                              itemCount: _sessions.length,
                              itemBuilder: (context, index) {
                                final session = _sessions[index];
                                final isSelected = _currentSession?.id == session.id;
                                
                                return Container(
                                  margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: isSelected ? Colors.blue.shade50 : Colors.transparent,
                                    borderRadius: BorderRadius.circular(8),
                                    border: isSelected
                                        ? Border.all(color: Colors.blue.shade200)
                                        : null,
                                  ),
                                  child: ListTile(
                                    onTap: () => _switchSession(session),
                                    leading: Container(
                                      padding: const EdgeInsets.all(6),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? Colors.blue.shade100
                                            : Colors.grey.shade200,
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Icon(
                                        Icons.smart_toy_rounded,
                                        size: 16,
                                        color: isSelected
                                            ? Colors.blue.shade700
                                            : Colors.grey.shade600,
                                      ),
                                    ),
                                    title: Text(
                                      session.name,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                        color: isSelected
                                            ? Colors.blue.shade700
                                            : Colors.grey.shade800,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    subtitle: Text(
                                      '${session.messageCount} сообщений',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                    trailing: PopupMenuButton<String>(
                                      onSelected: (value) {
                                        if (value == 'delete') {
                                          _deleteSession(session.id);
                                        }
                                      },
                                      itemBuilder: (context) => [
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Row(
                                            children: [
                                              Icon(Icons.delete_outline, size: 16),
                                              SizedBox(width: 8),
                                              Text('Удалить'),
                                            ],
                                          ),
                                        ),
                                      ],
                                      child: Icon(
                                        Icons.more_vert,
                                        size: 16,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                ),
              ],
            ),
          ),
          
          // Основная область чата
          Expanded(
            child: _currentSession == null
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.smart_toy_rounded,
                          size: 64,
                          color: Colors.grey.shade400,
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'Выберите чат или создайте новый',
                          style: TextStyle(
                            fontSize: 18,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      // Заголовок текущего чата
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border(
                            bottom: BorderSide(
                              color: Colors.grey.shade200,
                              width: 1,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: Colors.blue.shade50,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(
                                Icons.smart_toy_rounded,
                                color: Colors.blue.shade600,
                                size: 20,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _currentSession!.name,
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w600,
                                      color: Colors.grey.shade800,
                                    ),
                                  ),
                                  Text(
                                    'Сервер: ${widget.server.name ?? widget.server.code}',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey.shade500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      
                      // Область сообщений
                      Expanded(
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.all(16),
                          itemCount: _messages.length + (_isTyping ? 1 : 0),
                          itemBuilder: (context, index) {
                            if (index == _messages.length && _isTyping) {
                              return _buildTypingIndicator();
                            }
                            return _buildMessageBubble(_messages[index]);
                          },
                        ),
                      ),
                      
                      // Поле ввода
                      _buildInputField(),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(ChatMessage message) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!message.isUser) ...[
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Colors.blue.shade100,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.smart_toy_rounded,
                size: 18,
                color: Colors.blue.shade600,
              ),
            ),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: message.isUser 
                  ? CrossAxisAlignment.end 
                  : CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: message.isUser 
                        ? Colors.blue.shade600
                        : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(18).copyWith(
                      bottomRight: message.isUser 
                          ? const Radius.circular(4)
                          : const Radius.circular(18),
                      bottomLeft: !message.isUser 
                          ? const Radius.circular(4)
                          : const Radius.circular(18),
                    ),
                  ),
                  child: Text(
                    message.text,
                    style: TextStyle(
                      color: message.isUser 
                          ? Colors.white
                          : Colors.grey.shade800,
                      fontSize: 15,
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  _formatTime(message.timestamp),
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade500,
                  ),
                ),
              ],
            ),
          ),
          if (message.isUser) ...[
            const SizedBox(width: 12),
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: Colors.green.shade100,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(
                Icons.person_rounded,
                size: 18,
                color: Colors.green.shade600,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildTypingIndicator() {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Colors.blue.shade100,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              Icons.smart_toy_rounded,
              size: 18,
              color: Colors.blue.shade600,
            ),
          ),
          const SizedBox(width: 12),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(18).copyWith(
                bottomLeft: const Radius.circular(4),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildTypingDot(0),
                const SizedBox(width: 4),
                _buildTypingDot(200),
                const SizedBox(width: 4),
                _buildTypingDot(400),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTypingDot(int delay) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0.4, end: 1.0),
      duration: const Duration(milliseconds: 600),
      builder: (context, value, child) {
        return Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: Colors.grey.shade400.withOpacity(value),
            shape: BoxShape.circle,
          ),
        );
      },
    );
  }

  Widget _buildInputField() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(
            color: Colors.grey.shade200,
            width: 1,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: Colors.grey.shade200,
                  width: 1,
                ),
              ),
              child: TextField(
                controller: _messageController,
                decoration: const InputDecoration(
                  hintText: 'Напишите сообщение...',
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                ),
                maxLines: null,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendMessage(),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Container(
            decoration: BoxDecoration(
              color: Colors.blue.shade600,
              borderRadius: BorderRadius.circular(24),
            ),
            child: IconButton(
              onPressed: _sendMessage,
              icon: const Icon(
                Icons.send_rounded,
                color: Colors.white,
                size: 20,
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _formatTime(DateTime time) {
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';
  }
}

class ChatMessage {
  final String text;
  final bool isUser;
  final DateTime timestamp;
  final bool isCommandResult;

  ChatMessage({
    required this.text,
    required this.isUser,
    required this.timestamp,
    this.isCommandResult = false,
  });
}

class ChatSession {
  final String id;
  final String name;
  final int messageCount;
  final DateTime createdAt;
  final DateTime updatedAt;

  ChatSession({
    required this.id,
    required this.name,
    required this.messageCount,
    required this.createdAt,
    required this.updatedAt,
  });

  factory ChatSession.fromJson(Map<String, dynamic> json) {
    return ChatSession(
      id: json['id'],
      name: json['name'],
      messageCount: json['message_count'],
      createdAt: DateTime.parse(json['created_at']),
      updatedAt: DateTime.parse(json['updated_at']),
    );
  }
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

class _FilesTab extends StatefulWidget {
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

  @override
  State<_FilesTab> createState() => _FilesTabState();
}

class _FilesTabState extends State<_FilesTab> {
  late TextEditingController _pathController;
  bool _isEditingPath = false;

  @override
  void initState() {
    super.initState();
    _pathController = TextEditingController();
  }

  @override
  void didUpdateWidget(_FilesTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isEditingPath) {
      _pathController.text = widget.path;
    }
  }

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  String _parentPath(String p) {
    if (p.isEmpty) return '';
    // Support both Windows and POSIX
    final sep = p.contains('\\') ? '\\' : '/';
    final parts = p.split(RegExp(r"[\\/]"));
    if (parts.isEmpty) return '';
    parts.removeLast();
    if (parts.isEmpty) return '';
    var parent = parts.join(sep);
    if (parent.isEmpty && sep == '/') parent = '/';
    return parent;
  }

  void _navigateToPath() {
    final path = _pathController.text.trim();
    setState(() => _isEditingPath = false);
    widget.onOpenDir(path);
  }

  void _goToMyComputer() {
    // Специальный путь для "Мой компьютер" с дисками
    widget.onOpenDir('__drives__');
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
              padding: const EdgeInsets.symmetric(horizontal: 12.0, vertical: 8.0),
              child: Column(
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _isEditingPath
                          ? TextField(
                              controller: _pathController,
                              decoration: const InputDecoration(
                                hintText: 'Введите путь (например: C:\\ или /home)',
                                border: OutlineInputBorder(),
                                isDense: true,
                              ),
                              style: const TextStyle(fontFamily: 'monospace'),
                              autofocus: true,
                              onSubmitted: (_) => _navigateToPath(),
                            )
                          : GestureDetector(
                              onTap: () {
                                setState(() {
                                  _isEditingPath = true;
                                  _pathController.text = widget.path;
                                });
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                child: Row(
                                  children: [
                                    Icon(Icons.folder_open_rounded, size: 16, color: Colors.amber.shade700),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        widget.path.isEmpty ? 'Мой компьютер' : widget.path,
                                        style: theme.textTheme.bodyMedium?.copyWith(fontFamily: 'monospace'),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    Icon(Icons.edit_outlined, size: 16, color: Colors.grey.shade600),
                                  ],
                                ),
                              ),
                            ),
                      ),
                      if (_isEditingPath) ...[
                        IconButton(
                          tooltip: 'Перейти',
                          icon: const Icon(Icons.check_rounded, color: Colors.green),
                          onPressed: _navigateToPath,
                        ),
                        IconButton(
                          tooltip: 'Отмена',
                          icon: const Icon(Icons.close_rounded, color: Colors.red),
                          onPressed: () => setState(() => _isEditingPath = false),
                        ),
                      ] else ...[
                        IconButton(
                          tooltip: 'Мой компьютер',
                          icon: const Icon(Icons.computer_rounded),
                          onPressed: _goToMyComputer,
                        ),
                        IconButton(
                          tooltip: 'Вверх',
                          icon: const Icon(Icons.arrow_upward_rounded),
                          onPressed: widget.path.isEmpty ? null : () => widget.onOpenDir(_parentPath(widget.path)),
                        ),
                        IconButton(
                          tooltip: 'Обновить',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: widget.onRefresh,
                        ),
                      ],
                    ],
                  ),
                  // Быстрые ссылки
                  if (!_isEditingPath && widget.path.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Row(
                        children: [
                          _QuickLink(
                            icon: Icons.computer_rounded,
                            label: 'Диски',
                            onTap: () => widget.onOpenDir('__drives__'),
                          ),
                          const SizedBox(width: 8),
                          _QuickLink(
                            icon: Icons.home_rounded,
                            label: 'Домашняя папка',
                            onTap: () => widget.onOpenDir('~'),
                          ),
                          const SizedBox(width: 8),
                          _QuickLink(
                            icon: Icons.folder_special_rounded,
                            label: 'Документы',
                            onTap: () => widget.onOpenDir('~/Documents'),
                          ),
                        ],
                      ),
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
                      itemCount: widget.entries.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final e = widget.entries[i];
                        final name = (e['name'] as String?) ?? '';
                        final isDir = e['is_dir'] == true;
                        final fullPath = (e['path'] as String?) ?? name;
                        return ListTile(
                          leading: Icon(isDir ? Icons.folder_rounded : Icons.article_rounded, color: isDir ? Colors.amber.shade700 : null),
                          title: Text(name, style: theme.textTheme.bodyMedium),
                          onTap: () => isDir ? widget.onOpenDir(fullPath) : widget.onOpenFile(fullPath),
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
                      child: widget.previewPath == null
                          ? Center(
                              child: Text('Предпросмотр файла', style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                            )
                          : Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Text(widget.previewPath!, style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace')),
                                const SizedBox(height: 8),
                                Expanded(
                                  child: SingleChildScrollView(
                                    child: Text(
                                      widget.previewText ?? '',
                                      style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                                    ),
                                  ),
                                ),
                                if (widget.previewSize != null)
                                  Text(
                                    'Размер: ${widget.previewSize} байт',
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

class _QuickLink extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  
  const _QuickLink({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(0.1),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: theme.colorScheme.primary.withOpacity(0.2)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: theme.colorScheme.primary),
              const SizedBox(height: 4),
              Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.primary,
                  fontWeight: FontWeight.w500,
                ),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsTab extends StatefulWidget {
  final ServerModel server;
  final String? currentServerName;
  final Map<String, dynamic>? sysInfo;
  final Uint8List? screenshot;
  final String? clipboardText;
  final VoidCallback onSysInfo;
  final VoidCallback onScreenshot;
  final VoidCallback onClipboardGet;
  final Future<void> Function() onClipboardSet;
  final Function(String) onServerNameChanged;
  
  const _SettingsTab({
    required this.server,
    required this.currentServerName,
    required this.sysInfo,
    required this.screenshot,
    required this.clipboardText,
    required this.onSysInfo,
    required this.onScreenshot,
    required this.onClipboardGet,
    required this.onClipboardSet,
    required this.onServerNameChanged,
  });

  @override
  State<_SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<_SettingsTab> {
  late TextEditingController _nameController;
  bool _isEditingName = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.currentServerName ?? '');
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _saveServerName() async {
    final newName = _nameController.text.trim();
    if (newName.isEmpty) return;
    
    try {
      // Здесь должен быть вызов API для сохранения имени сервера
      widget.onServerNameChanged(newName);
      setState(() => _isEditingName = false);
      
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Имя сервера изменено на "$newName"'),
            backgroundColor: Colors.green.shade600,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка сохранения: $e'),
            backgroundColor: Colors.red.shade600,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = widget.sysInfo ?? {};
    
    return Container(
      color: const Color(0xFFF8FAFC),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Настройки сервера
            _SettingsSection(
              title: 'Настройки сервера',
              icon: Icons.dns_rounded,
              children: [
                _SettingItem(
                  icon: Icons.edit_rounded,
                  title: 'Имя сервера',
                  subtitle: (widget.currentServerName?.isEmpty == true) ? 'Не задано' : widget.currentServerName,
                  trailing: _isEditingName 
                    ? Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.check_rounded, color: Colors.green),
                            onPressed: _saveServerName,
                          ),
                          IconButton(
                            icon: const Icon(Icons.close_rounded, color: Colors.red),
                            onPressed: () {
                              setState(() {
                                _isEditingName = false;
                                _nameController.text = widget.currentServerName ?? '';
                              });
                            },
                          ),
                        ],
                      )
                    : IconButton(
                        icon: const Icon(Icons.edit_outlined),
                        onPressed: () => setState(() => _isEditingName = true),
                      ),
                  child: _isEditingName 
                    ? TextField(
                        controller: _nameController,
                        decoration: const InputDecoration(
                          hintText: 'Введите имя сервера',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        autofocus: true,
                        onSubmitted: (_) => _saveServerName(),
                      )
                    : null,
                ),
                _SettingItem(
                  icon: Icons.code_rounded,
                  title: 'Код сервера',
                  subtitle: widget.server.code,
                  trailing: const Icon(Icons.content_copy_rounded),
                  onTap: () {
                    // Копировать код в буфер обмена
                  },
                ),
                _SettingItem(
                  icon: Icons.circle,
                  iconColor: widget.server.online ? Colors.green : Colors.grey,
                  title: 'Статус',
                  subtitle: widget.server.online ? 'Онлайн' : 'Оффлайн',
                ),
              ],
            ),
            
            const SizedBox(height: 20),
            
            // Управление
            _SettingsSection(
              title: 'Управление',
              icon: Icons.build_rounded,
              children: [
                _SettingItem(
                  icon: Icons.info_outline_rounded,
                  title: 'Системная информация',
                  subtitle: 'Получить данные о системе',
                  onTap: widget.onSysInfo,
                ),
                _SettingItem(
                  icon: Icons.screenshot_monitor_rounded,
                  title: 'Скриншот экрана',
                  subtitle: 'Сделать снимок экрана',
                  onTap: widget.onScreenshot,
                ),
                _SettingItem(
                  icon: Icons.content_paste_go_rounded,
                  title: 'Получить буфер обмена',
                  subtitle: 'Скопировать содержимое буфера',
                  onTap: widget.onClipboardGet,
                ),
                _SettingItem(
                  icon: Icons.content_paste_off_rounded,
                  title: 'Установить буфер обмена',
                  subtitle: 'Изменить содержимое буфера',
                  onTap: () => widget.onClipboardSet(),
                ),
              ],
            ),
            
            const SizedBox(height: 20),
            
            // Информация
            if (info.isNotEmpty || widget.screenshot != null || widget.clipboardText != null)
              _SettingsSection(
                title: 'Информация',
                icon: Icons.info_rounded,
                children: [
                  if (info.isNotEmpty)
                    _InfoCard(
                      title: 'Система',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: info.entries.map((e) => 
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                SizedBox(
                                  width: 120,
                                  child: Text(
                                    '${e.key}:',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w500,
                                      color: Colors.grey.shade700,
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Text(
                                    '${e.value}',
                                    style: const TextStyle(fontFamily: 'monospace'),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ).toList(),
                      ),
                    ),
                  if (widget.screenshot != null)
                    _InfoCard(
                      title: 'Скриншот',
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.memory(widget.screenshot!, fit: BoxFit.contain),
                      ),
                    ),
                  if (widget.clipboardText != null)
                    _InfoCard(
                      title: 'Буфер обмена',
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.grey.shade200),
                        ),
                        child: Text(
                          widget.clipboardText!,
                          style: const TextStyle(fontFamily: 'monospace'),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  
  const _SettingsSection({
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 12),
          child: Row(
            children: [
              Icon(icon, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Text(
                title,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ],
          ),
        ),
        Card(
          elevation: 0,
          color: Colors.white,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: Column(
            children: children.map((child) {
              final isLast = children.indexOf(child) == children.length - 1;
              return Column(
                children: [
                  child,
                  if (!isLast) const Divider(height: 1, indent: 16, endIndent: 16),
                ],
              );
            }).toList(),
          ),
        ),
      ],
    );
  }
}

class _SettingItem extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget? child;
  final VoidCallback? onTap;
  
  const _SettingItem({
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle,
    this.trailing,
    this.child,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: (iconColor ?? theme.colorScheme.primary).withOpacity(0.1),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Icon(
                    icon,
                    size: 20,
                    color: iconColor ?? theme.colorScheme.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
            if (child != null) ...[
              const SizedBox(height: 12),
              child!,
            ],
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
  Timer? _heartbeatTimer;
  Timer? _reconnectTimer;
  bool _isReconnecting = false;
  String? _currentServerName;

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
    _currentServerName = widget.server.name;
    _tabController = TabController(length: 6, vsync: this);
    _connect();
  }

  @override
  void dispose() {
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    _tabController.dispose();
    _inputCtrl.dispose();
    _outCtrl.dispose();
    _channel?.sink.close();
    super.dispose();
  }

  Future<void> _connect() async {
    if (_isReconnecting) return;
    _isReconnecting = true;
    
    try {
      print('[DEBUG] Connecting to WebSocket for server ${widget.server.id}');
      final ch = await ServerService.I.connectWs(widget.server.id);
      setState(() {
        _channel = ch;
        _online = true;
      });
      _isReconnecting = false;
      print('[DEBUG] WebSocket connected successfully');
      
      // Start heartbeat
      _startHeartbeat();
      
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
          
          // Reset reconnect timer on any message
          _resetReconnectTimer();
          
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
                  txt = String.fromCharCodes(bytes);
                } catch (_) {}
              }
              setState(() {
                _filePreviewPath = p['path'] as String?;
                _filePreviewText = txt ?? '<binary data>'; 
                _filePreviewSize = (b64 != null) ? (base64Decode(b64).length) : null;
              });
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('file_read: ${p['error']}')));
              }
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
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('screenshot: ${p['error']}')));
              }
            }
          } else if (type == 'clipboard_get') {
            final p = payload as Map<String, dynamic>;
            if (p['ok'] == true) {
              setState(() => _clipboardText = p['text'] as String?);
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('clipboard_get: ${p['error']}')));
              }
            }
          } else if (type == 'clipboard_set') {
            final p = payload as Map<String, dynamic>;
            if (p['ok'] == true) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Буфер обмена установлен')));
              }
            } else {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('clipboard_set: ${p['error']}')));
              }
            }
          } else if (type == 'pong') {
            // Heartbeat response received
            print('[DEBUG] Heartbeat pong received');
          }
        } catch (e) {
          print('[DEBUG] Error processing WebSocket message: $e');
        }
      }, onDone: () {
        print('[DEBUG] WebSocket connection closed');
        _handleDisconnection();
      }, onError: (error) {
        print('[DEBUG] WebSocket error: $error');
        _handleDisconnection();
      });
    } catch (e) {
      print('[DEBUG] WebSocket connection failed: $e');
      _isReconnecting = false;
      if (mounted) {
        setState(() => _online = false);
        _scheduleReconnect();
      }
    }
  }

  void _startHeartbeat() {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 30), (timer) {
      final ch = _channel;
      if (ch != null && mounted) {
        try {
          ch.sink.add(jsonEncode({'type': 'ping'}));
          print('[DEBUG] Heartbeat ping sent');
        } catch (e) {
          print('[DEBUG] Failed to send heartbeat: $e');
          _handleDisconnection();
        }
      }
    });
  }

  void _resetReconnectTimer() {
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(const Duration(seconds: 45), () {
      if (mounted) {
        print('[DEBUG] No messages received for 45 seconds, reconnecting...');
        _handleDisconnection();
      }
    });
  }

  void _handleDisconnection() {
    _heartbeatTimer?.cancel();
    _reconnectTimer?.cancel();
    if (mounted) {
      setState(() => _online = false);
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_isReconnecting) return;
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted && !_online) {
        print('[DEBUG] Attempting to reconnect...');
        _connect();
      }
    });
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

  Future<void> _updateServerName(String newName) async {
    try {
      await ApiClient.I.put('/client/servers/${widget.server.id}/name', {'name': newName});
      
      setState(() {
        // Обновляем локальную переменную имени сервера
        _currentServerName = newName;
      });
    } catch (e) {
      // Показываем ошибку при исключении
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка сохранения имени: $e'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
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
            Flexible(child: Text(_currentServerName ?? 'Сервер ${widget.server.code}')),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(56),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(28),
            ),
            child: TabBar(
              controller: _tabController,
              indicator: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(22),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.08),
                    blurRadius: 6,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              indicatorPadding: const EdgeInsets.all(4),
              dividerColor: Colors.transparent,
              labelColor: const Color(0xFF1E293B),
              unselectedLabelColor: const Color(0xFF64748B),
              splashFactory: NoSplash.splashFactory,
              overlayColor: WidgetStateProperty.all(Colors.transparent),
              tabs: const [
                Tab(icon: Icon(Icons.analytics_rounded, size: 22)),
                Tab(icon: Icon(Icons.terminal_rounded, size: 22)),
                Tab(icon: Icon(Icons.smart_toy_rounded, size: 22)),
                Tab(icon: Icon(Icons.memory_rounded, size: 22)),
                Tab(icon: Icon(Icons.folder_rounded, size: 22)),
                Tab(icon: Icon(Icons.settings_rounded, size: 22)),
              ],
            ),
          ),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        physics: const BouncingScrollPhysics(),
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
          _AITab(server: widget.server),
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
          _SettingsTab(
            server: widget.server,
            currentServerName: _currentServerName,
            sysInfo: _sysInfo,
            screenshot: _screenshot,
            clipboardText: _clipboardText,
            onSysInfo: _requestSysInfo,
            onScreenshot: _requestScreenshot,
            onClipboardGet: _getClipboard,
            onClipboardSet: _setClipboardDialog,
            onServerNameChanged: _updateServerName,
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
