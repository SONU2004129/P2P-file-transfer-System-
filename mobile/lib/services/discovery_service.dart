import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../models/peer.dart';
import 'local_server_service.dart';

class DiscoveryService {
  static final DiscoveryService instance = DiscoveryService._internal();
  factory DiscoveryService() => instance;
  DiscoveryService._internal();

  static const String _multicastAddress = '239.0.0.250';
  static const int _port = 9999;

  RawDatagramSocket? _socket;
  Timer? _cleanupTimer;
  Future<void>? _startInFlight;
  bool _stopped = false;
  final Map<String, Peer> _peers = {};

  final StreamController<List<Peer>> _peerController = StreamController<List<Peer>>.broadcast();
  Stream<List<Peer>> get peerStream => _peerController.stream;
  List<Peer> get currentPeers => List.unmodifiable(_peers.values);

  Future<void> startListening() {
    if (_socket != null) {
      return Future.value();
    }
    if (_startInFlight != null) {
      return _startInFlight!;
    }
    final future = _doStartListening();
    _startInFlight = future;
    return future.whenComplete(() {
      if (identical(_startInFlight, future)) {
        _startInFlight = null;
      }
    });
  }

  Future<void> _doStartListening() async {
    _stopped = false;
    try {
      final address = InternetAddress(_multicastAddress);
      final socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        _port,
        reuseAddress: true,
      );
      if (_stopped) {
        socket.close();
        return;
      }
      _socket = socket;
      _socket?.joinMulticast(address);
      _socket?.multicastHops = 10;

      _socket?.listen((RawSocketEvent event) {
        if (event == RawSocketEvent.read) {
          Datagram? datagram = _socket?.receive();
          if (datagram != null) {
            try {
              final String jsonString = utf8.decode(datagram.data);
              final Map<String, dynamic> jsonData = json.decode(jsonString);
              final Peer peer = Peer.fromJson(jsonData);

              _peers[peer.ip] = peer;
              _broadcastUpdate();
            } catch (e) {
              // Ignore malformed packets
            }
          }
        }
      });

      _cleanupTimer?.cancel();
      // Cleanup stale peers (not seen in 15 seconds)
      _cleanupTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
        if (_stopped) return;
        final now = DateTime.now();
        bool changed = false;

        _peers.removeWhere((key, peer) {
          final isStale = now.difference(peer.lastSeen).inSeconds > 15;
          if (isStale) changed = true;
          return isStale;
        });

        if (changed) {
          _broadcastUpdate();
        }

        // Shout our own existence so other devices can discover us
        try {
          final localIp = await LocalServerService.getLocalIp();

          if (localIp != null) {
            final Map<String, dynamic> myAnnounce = {
              'ip': localIp,
              'port': 8080,
              'files': [],
            };
            final List<int> bytes = utf8.encode(json.encode(myAnnounce));
            _socket?.send(bytes, address, _port);
          }
        } catch (e) {
          // Silent fail for announcement
        }
      });
    } catch (e) {
      print('Discovery listen error: $e');
    }
  }

  void _broadcastUpdate() {
    if (!_peerController.isClosed) {
      _peerController.add(_peers.values.toList());
    }
  }

  void stop() {
    _stopped = true;
    _cleanupTimer?.cancel();
    _cleanupTimer = null;
    _socket?.close();
    _socket = null;
    _peers.clear();
  }
}
