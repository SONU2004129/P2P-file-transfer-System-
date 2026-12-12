import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../services/discovery_service.dart';
import '../../services/transfer_service.dart';
import '../../services/local_server_service.dart';
import '../../models/peer.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:permission_handler/permission_handler.dart';

class SendScreen extends StatefulWidget {
  const SendScreen({super.key});

  @override
  State<SendScreen> createState() => _SendScreenState();
}

class _SendScreenState extends State<SendScreen> {
  final DiscoveryService _discoveryService = DiscoveryService.instance;
  final TransferService _transferService = TransferService();
  final LocalServerService _serverService = LocalServerService.instance;
  
  bool _isUploading = false;

  @override
  void initState() {
    super.initState();
    _discoveryService.startListening();
    _serverService.ensureStarted();
  }

  Future<void> _pickAndPushFolder(Peer targetPeer) async {
    print('DEBUG: Starting _pickAndPushFolder');
    
    // Request full storage access on Android 11+ to scan inside folders
    var status = await Permission.manageExternalStorage.request();
    if (!status.isGranted) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Storage permission is required to read folders.'), backgroundColor: Colors.red));
      }
      return;
    }

    String? directoryPath = await FilePicker.getDirectoryPath();
    print('DEBUG: getDirectoryPath returned: $directoryPath');
    if (directoryPath != null) {
      setState(() => _isUploading = true);
      String? errorMsg = await _transferService.sendFolder(targetPeer.ip, targetPeer.port, directoryPath);
      print('DEBUG: sendFolder returned errorMsg: $errorMsg');
      setState(() => _isUploading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMsg == null ? 'Folder sent successfully!' : 'Failed: $errorMsg'), 
            backgroundColor: errorMsg == null ? Colors.green : Colors.red
          ),
        );
      }
    }
  }

  Future<void> _pickAndPushFiles(Peer targetPeer) async {
    FilePickerResult? result = await FilePicker.pickFiles(allowMultiple: true);
    if (result != null) {
      setState(() => _isUploading = true);
      String? errorMsg = await _transferService.sendFiles(targetPeer.ip, targetPeer.port, result.files);
      setState(() => _isUploading = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(errorMsg == null ? 'Files sent successfully!' : 'Failed: $errorMsg'), 
            backgroundColor: errorMsg == null ? Colors.green : Colors.red
          ),
        );
      }
    }
  }

  Future<void> _startHosting() async {
    FilePickerResult? result = await FilePicker.pickFiles(allowMultiple: true);
    if (result != null && result.files.isNotEmpty) {
      String? ip = await _serverService.hostFiles(result.files);
      if (ip == null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to start server. Check Wi-Fi or Hotspot connection.'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  Future<void> _shareAppOnly() async {
    String? ip = await _serverService.hostFiles([]); // Updates hosted list for APK and Windows EXE endpoints
    if (ip == null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Failed to start server. Check Wi-Fi or Hotspot connection.'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void _stopHosting() {
    _serverService.clearHostedFiles();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // --- HOST FILES SECTION ---
        Card(
          margin: const EdgeInsets.all(16),
          color: Theme.of(context).colorScheme.surfaceVariant,
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              children: [
                const Row(
                  children: [
                    Icon(Icons.qr_code, color: Colors.blueAccent),
                    SizedBox(width: 8),
                    Text('Method 1: Host via QR Code', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                  ],
                ),
                const SizedBox(height: 8),
                const Text('Share files or send the MeghP2P app installer to phones & laptops.', style: TextStyle(color: Colors.grey)),
                const SizedBox(height: 16),
                ListenableBuilder(
                  listenable: _serverService,
                  builder: (context, _) {
                    final isHosting = _serverService.isHosting;
                    final serverUrl = _serverService.serverUrl;
                    final fileCount = _serverService.hostedFileCount;

                    if (!isHosting) {
                      return Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.center,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _startHosting,
                            icon: const Icon(Icons.folder_shared),
                            label: const Text('Host Files'),
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.blueAccent),
                          ),
                          ElevatedButton.icon(
                            onPressed: _shareAppOnly,
                            icon: const Icon(Icons.share),
                            label: const Text('Share App Installer'),
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.deepPurpleAccent),
                          ),
                        ],
                      );
                    }
                    if (serverUrl != null) {
                      return Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            color: Colors.white,
                            child: QrImageView(data: serverUrl, version: QrVersions.auto, size: 150.0),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            fileCount > 0
                                ? 'Hosting $fileCount files + Installers at $serverUrl'
                                : 'Sharing MeghP2P App at $serverUrl',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 4),
                          const Text(
                            'Open in any browser to download for Android (.apk) or Windows (.exe)',
                            style: TextStyle(color: Colors.grey, fontSize: 12),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 8),
                          TextButton.icon(
                            onPressed: _stopHosting,
                            icon: const Icon(Icons.stop, color: Colors.redAccent),
                            label: const Text('Stop Hosting', style: TextStyle(color: Colors.redAccent)),
                          ),
                        ],
                      );
                    }
                    return const SizedBox.shrink();
                  },
                ),
              ],
            ),
          ),
        ),

        // --- PUSH FILES SECTION ---
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 16.0, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.radar, color: Colors.greenAccent),
              SizedBox(width: 8),
              Text('Method 2: Push to Discovered Devices', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        
        Expanded(
          child: StreamBuilder<List<Peer>>(
            stream: _discoveryService.peerStream,
            initialData: _discoveryService.currentPeers,
            builder: (context, snapshot) {
              final peers = snapshot.data ?? [];
              if (peers.isEmpty) {
                return const Center(child: Text('Looking for Desktop on local network...', style: TextStyle(color: Colors.grey)));
              }
              return ListView.builder(
                itemCount: peers.length,
                itemBuilder: (context, index) {
                  final peer = peers[index];
                  return Card(
                    margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.computer)),
                      title: Text('${peer.ip}:${peer.port}'),
                      subtitle: Text('Found sharing ${peer.files.length} files'),
                      trailing: _isUploading 
                          ? const CircularProgressIndicator()
                          : Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.file_copy, color: Colors.blueAccent),
                                  tooltip: 'Push Files',
                                  onPressed: () => _pickAndPushFiles(peer),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.folder, color: Colors.orangeAccent),
                                  tooltip: 'Push Folder',
                                  onPressed: () => _pickAndPushFolder(peer),
                                ),
                              ],
                            ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
