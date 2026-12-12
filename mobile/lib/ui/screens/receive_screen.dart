import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../services/local_server_service.dart';
import 'peer_downloads_screen.dart';

class ReceiveScreen extends StatefulWidget {
  const ReceiveScreen({super.key});

  @override
  State<ReceiveScreen> createState() => _ReceiveScreenState();
}

class _ReceiveScreenState extends State<ReceiveScreen> {
  final LocalServerService _serverService = LocalServerService.instance;
  bool _isScannerActive = false;
  bool _isProcessingScan = false;

  @override
  void initState() {
    super.initState();
    _serverService.ensureStarted();
  }

  Future<void> _handleBarcode(BarcodeCapture capture) async {
    if (_isProcessingScan) return;

    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue?.trim();
      if (raw != null && (raw.startsWith('http://') || raw.startsWith('https://'))) {
        _isProcessingScan = true;
        setState(() => _isScannerActive = false);

        try {
          final Uri url = Uri.parse(raw);
          final baseUrl = '${url.scheme}://${url.host}${url.hasPort ? ':${url.port}' : ''}';

          if (mounted) {
            await Navigator.of(context).push(
              MaterialPageRoute(
                builder: (context) => PeerDownloadsScreen(serverUrl: baseUrl),
              ),
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('Invalid QR code format: $e')),
            );
          }
        } finally {
          _isProcessingScan = false;
        }
        break;
      }
    }
  }

  void _showManualIpDialog() {
    final textController = TextEditingController(text: 'http://');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Connect to Peer IP'),
        content: TextField(
          controller: textController,
          decoration: const InputDecoration(
            hintText: 'http://192.168.1.X:8080',
            labelText: 'Server URL',
            border: OutlineInputBorder(),
          ),
          keyboardType: TextInputType.url,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () {
              final raw = textController.text.trim();
              if (raw.isNotEmpty) {
                Navigator.of(ctx).pop();
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (context) => PeerDownloadsScreen(serverUrl: raw),
                  ),
                );
              }
            },
            child: const Text('Connect'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isScannerActive) {
      return Stack(
        children: [
          MobileScanner(
            onDetect: _handleBarcode,
          ),
          Positioned(
            top: 40,
            right: 20,
            child: IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 30),
              onPressed: () => setState(() {
                _isScannerActive = false;
                _isProcessingScan = false;
              }),
            ),
          ),
          const Positioned(
            bottom: 40,
            left: 0,
            right: 0,
            child: Center(
              child: Text(
                'Point camera at QR Code',
                style: TextStyle(color: Colors.white, backgroundColor: Colors.black54, fontSize: 18),
              ),
            ),
          )
        ],
      );
    }

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.download_rounded, size: 80, color: Colors.grey),
            const SizedBox(height: 20),
            Text(
              'Receive Files',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            const Text(
              'Scan a MeghP2P QR code to view, preview, and download files directly inside the app.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 28),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                ElevatedButton.icon(
                  onPressed: () => setState(() {
                    _isProcessingScan = false;
                    _isScannerActive = true;
                  }),
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('Scan QR Code'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.blueAccent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _showManualIpDialog,
                  icon: const Icon(Icons.link),
                  label: const Text('Connect via IP'),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 36),
            const Divider(),
            const SizedBox(height: 20),
            const Text(
              'This device is ready to receive at:',
              style: TextStyle(color: Colors.grey),
            ),
            const SizedBox(height: 8),
            ListenableBuilder(
              listenable: _serverService,
              builder: (context, _) {
                final localIp = _serverService.currentIp;
                if (localIp != null) {
                  return Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$localIp:8080',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 1.2,
                      ),
                    ),
                  );
                }
                return Column(
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(height: 12),
                    TextButton.icon(
                      onPressed: () => _serverService.ensureStarted(),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Retry Network'),
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
