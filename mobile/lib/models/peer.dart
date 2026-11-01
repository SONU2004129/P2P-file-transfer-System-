class Peer {
  final String ip;
  final int port;
  final List<String> files;
  final DateTime lastSeen;

  Peer({
    required this.ip,
    required this.port,
    required this.files,
    required this.lastSeen,
  });

  factory Peer.fromJson(Map<String, dynamic> json) {
    return Peer(
      ip: json['ip'] as String,
      port: json['port'] as int,
      files: (json['files'] as List<dynamic>?)?.map((e) => e as String).toList() ?? [],
      lastSeen: DateTime.now(),
    );
  }
}
