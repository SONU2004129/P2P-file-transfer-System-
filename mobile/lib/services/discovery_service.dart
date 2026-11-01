import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../models/peer.dart';
import 'local_server_service.dart';

class DiscoveryService {
  static const String _multicastAddress = '239.0.0.250';
  static const int _port = 9999;
  
  RawDatagramSocket? _socket;
  Timer? _cleanupTimer;
  final Map<String, Peer> _peers = {};
  
  final StreamController<List<Peer>> _peerController = StreamController<List<Peer>>.broadcast();
  Stream<List<Peer>> get peerStream => _peerController.stream;

  Future<void> startListening() async {
    try {
      final address = InternetAddress(_multicastAddress);
      _socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, _port);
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

      // Cleanup stale peers (not seen in 15 seconds)
      _cleanupTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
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
    _peerController.add(_peers.values.toList());
  }

  void stop() {
    _cleanupTimer?.cancel();
    _socket?.close();
    _peerController.close();
  }
}
