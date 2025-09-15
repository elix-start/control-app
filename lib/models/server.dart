class ServerModel {
  final int id;
  final String code;
  final String? name;
  final bool online;
  final DateTime? lastSeen;

  ServerModel({
    required this.id,
    required this.code,
    required this.name,
    required this.online,
    required this.lastSeen,
  });

  factory ServerModel.fromJson(Map<String, dynamic> j) => ServerModel(
        id: j['id'] as int,
        code: j['code'] as String,
        name: j['name'] as String?,
        online: j['online'] as bool? ?? false,
        lastSeen: (j['last_seen'] as String?) != null
            ? DateTime.tryParse(j['last_seen'] as String)
            : null,
      );
}
