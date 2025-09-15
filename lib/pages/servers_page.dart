import 'package:flutter/material.dart';
import '../models/server.dart';
import '../services/auth_service.dart';
import '../services/server_service.dart';
import 'server_detail_page.dart';

class ServersPage extends StatefulWidget {
  const ServersPage({super.key});

  @override
  State<ServersPage> createState() => _ServersPageState();
}

class _ServersPageState extends State<ServersPage> {
  List<ServerModel> _servers = [];
  bool _loading = false;
  final _searchCtrl = TextEditingController();
  String _query = '';
  bool _onlineOnly = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final list = await ServerService.I.listServers();
      if (!mounted) return;
      setState(() => _servers = list);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Не удалось загрузить: $e')));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _showAddDialog() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Добавить сервер'),
        content: TextField(
          controller: ctrl,
          decoration: const InputDecoration(
            labelText: 'Код авторизации сервера',
            hintText: 'Например: ABCD-1234',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(null), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()), child: const Text('Добавить')),
        ],
      ),
    );
    if (code == null || code.isEmpty) return;
    try {
      final srv = await ServerService.I.addByCode(code);
      if (!mounted) return;
      setState(() {
        final idx = _servers.indexWhere((s) => s.id == srv.id);
        if (idx >= 0) {
          _servers[idx] = srv;
        } else {
          _servers = [srv, ..._servers];
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Ошибка добавления: $e')));
    }
  }

  Future<void> _logout() async {
    await AuthService.I.logout();
    if (!mounted) return;
    Navigator.of(context).pushReplacementNamed('/auth');
  }

  Future<void> _showDeleteDialog(ServerModel server) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Colors.orange.shade600),
            const SizedBox(width: 12),
            const Text('Удалить сервер'),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Вы уверены, что хотите удалить сервер?'),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                children: [
                  Icon(
                    server.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                    color: server.online ? Colors.green.shade600 : Colors.grey.shade600,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          server.name ?? 'Сервер ${server.code}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text(
                          server.code,
                          style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Это действие нельзя отменить. Сервер будет удален из вашего списка.',
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red.shade600,
            ),
            child: const Text('Удалить'),
          ),
        ],
      ),
    );
    
    if (confirmed == true) {
      try {
        await ServerService.I.removeServer(server.id);
        if (!mounted) return;
        setState(() {
          _servers.removeWhere((s) => s.id == server.id);
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Сервер "${server.name ?? server.code}" удален'),
            backgroundColor: Colors.green.shade600,
            behavior: SnackBarBehavior.floating,
          ),
        );
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Ошибка удаления: $e'),
            backgroundColor: Colors.red.shade600,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final q = _query.trim().toLowerCase();
    final items = _servers.where((s) {
      if (_onlineOnly && !s.online) return false;
      if (q.isEmpty) return true;
      final name = (s.name ?? '').toLowerCase();
      return name.contains(q) || s.code.toLowerCase().contains(q);
    }).toList();

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              theme.colorScheme.surface,
              theme.colorScheme.surfaceContainer,
            ],
          ),
        ),
        child: RefreshIndicator(
          onRefresh: _load,
          child: CustomScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              SliverAppBar(
                title: const Text('Мои сервера'),
                backgroundColor: Colors.transparent,
                elevation: 0,
                floating: true,
                snap: true,
                pinned: true,
                actions: [
                  IconButton(
                    tooltip: 'Выйти',
                    onPressed: _logout,
                    icon: const Icon(Icons.logout_rounded),
                  )
                ],
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          decoration: InputDecoration(
                            hintText: 'Поиск по имени или коду',
                            prefixIcon: const Icon(Icons.search, size: 20),
                            suffixIcon: _query.isEmpty
                                ? null
                                : IconButton(
                                    icon: const Icon(Icons.clear, size: 20),
                                    onPressed: () {
                                      _searchCtrl.clear();
                                      setState(() => _query = '');
                                    },
                                  ),
                            filled: true,
                            isDense: true,
                            fillColor: theme.colorScheme.surface,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(30.0),
                              borderSide: BorderSide.none,
                            ),
                          ),
                          onChanged: (v) => setState(() => _query = v),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilterChip(
                        label: const Text('Онлайн'),
                        selected: _onlineOnly,
                        onSelected: (v) => setState(() => _onlineOnly = v),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(color: theme.colorScheme.outlineVariant, width: _onlineOnly ? 0 : 1),
                        ),
                        showCheckmark: false,
                      ),
                    ],
                  ),
                ),
              ),
              _loading && _servers.isEmpty
                  ? const SliverFillRemaining(
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            if (index.isOdd) return const SizedBox(height: 10);
                            final i = index ~/ 2;
                            final s = items[i];
                            return Card(
                              elevation: 1.0,
                              margin: EdgeInsets.zero,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16.0),
                              ),
                              child: InkWell(
                                borderRadius: BorderRadius.circular(16.0),
                                onTap: () async {
                                  await Navigator.of(context).push(
                                    MaterialPageRoute(builder: (_) => ServerDetailPage(server: s)),
                                  );
                                  await _load();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(16.0),
                                  child: Row(
                                    children: [
                                      Hero(
                                        tag: 'srv_${s.id}_status',
                                        child: CircleAvatar(
                                          radius: 22,
                                          backgroundColor: s.online ? Colors.green.shade100 : Colors.grey.shade200,
                                          child: Icon(
                                            s.online ? Icons.cloud_done_rounded : Icons.cloud_off_rounded,
                                            color: s.online ? Colors.green.shade700 : Colors.grey.shade600,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 16),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              s.name ?? 'Сервер ${s.code}',
                                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                                            ),
                                            const SizedBox(height: 4),
                                            Text(
                                              s.online ? 'Онлайн' : 'Оффлайн',
                                              style: theme.textTheme.bodyMedium?.copyWith(
                                                color: s.online ? Colors.green.shade700 : Colors.grey.shade600,
                                              ),
                                            ),
                                            if (s.lastSeen != null) ...[
                                              const SizedBox(height: 2),
                                              Text(
                                                'Последний раз: ${s.lastSeen}',
                                                style: theme.textTheme.bodySmall?.copyWith(color: Colors.grey.shade500),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      PopupMenuButton<String>(
                                        onSelected: (value) async {
                                          if (value == 'delete') {
                                            await _showDeleteDialog(s);
                                          }
                                        },
                                        itemBuilder: (context) => [
                                          PopupMenuItem(
                                            value: 'delete',
                                            child: Row(
                                              children: [
                                                Icon(Icons.delete_outline, color: Colors.red.shade600, size: 20),
                                                const SizedBox(width: 8),
                                                Text('Удалить', style: TextStyle(color: Colors.red.shade600)),
                                              ],
                                            ),
                                          ),
                                        ],
                                        child: Container(
                                          padding: const EdgeInsets.all(8),
                                          child: Icon(Icons.more_vert_rounded, color: Colors.grey.shade400),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: items.isEmpty ? 0 : items.length * 2 - 1,
                        ),
                      ),
                    ),
            ],
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _showAddDialog,
        icon: const Icon(Icons.add),
        label: const Text('Добавить сервер'),
      ),
    );
  }
}
