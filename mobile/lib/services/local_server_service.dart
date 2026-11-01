import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';

class LocalServerService {
  HttpServer? _server;
  final Map<String, PlatformFile> _hostedFiles = {};
  static const MethodChannel _appChannel = MethodChannel('com.example.mobile/app_info');

  /// Fetches the local path to this app's installed APK on Android.
  static Future<String?> getApkPath() async {
    try {
      final String? path = await _appChannel.invokeMethod<String>('getApkPath');
      return path;
    } catch (e) {
      print('Could not get APK path: $e');
      return null;
    }
  }

  /// Resolves the device's local IPv4 address across Wi-Fi, Mobile Hotspot, USB tethering, or Ethernet.
  static Future<String?> getLocalIp() async {
    // 1. Try standard Wi-Fi client IP first
    try {
      final info = NetworkInfo();
      String? wifiIP = await info.getWifiIP();
      if (wifiIP != null && wifiIP.isNotEmpty && wifiIP != '0.0.0.0') {
        return wifiIP;
      }
    } catch (_) {}

    // 2. Fallback: Check network interfaces for Hotspot (AP) mode, Tethering, or Ethernet
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLinkLocal: false,
        includeLoopback: false,
      );

      // Prioritize hotspot/AP and Wi-Fi interfaces (e.g., ap0, softap, wlan, swlan, rndis)
      for (var iface in interfaces) {
        final name = iface.name.toLowerCase();
        if (name.contains('ap') ||
            name.contains('wlan') ||
            name.contains('softap') ||
            name.contains('swlan') ||
            name.contains('rndis') ||
            name.contains('usb') ||
            name.contains('eth') ||
            name.contains('en')) {
          for (var addr in iface.addresses) {
            if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
              return addr.address;
            }
          }
        }
      }

      // Any remaining non-loopback IPv4 address
      for (var iface in interfaces) {
        for (var addr in iface.addresses) {
          if (!addr.isLoopback && addr.type == InternetAddressType.IPv4) {
            return addr.address;
          }
        }
      }
    } catch (e) {
      print('Error finding local IP: $e');
    }

    return null;
  }
  
  /// Starts the server and returns the local IP address
  Future<String?> startServer(List<PlatformFile> files) async {
    // Register files with unique IDs
    _hostedFiles.clear();
    for (int i = 0; i < files.length; i++) {
      _hostedFiles['file_$i'] = files[i];
    }

    try {
      // Get device IP (supports both Wi-Fi and Hotspot mode)
      String? localIp = await getLocalIp();
      
      if (localIp == null) {
        return null;
      }

      // Bind server to port 8080 on all network interfaces
      _server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      
      _server?.listen((HttpRequest request) {
        _handleRequest(request);
      });

      return localIp;
    } catch (e) {
      print('Failed to start local server: $e');
      return null;
    }
  }

  void _handleRequest(HttpRequest request) async {
    final response = request.response;
    
    // Serve JSON API of hosted files for peer mobile apps
    if (request.uri.path == '/api/files') {
      response.headers.contentType = ContentType.json;
      response.headers.add('Access-Control-Allow-Origin', '*');
      final list = _hostedFiles.entries.map((entry) => {
        'id': entry.key,
        'name': entry.value.name,
        'size': entry.value.size,
        'url': '/download/${entry.key}',
      }).toList();
      response.write(jsonEncode(list));
      await response.close();
      return;
    }

    // Serve HTML Directory
    if (request.uri.path == '/') {
      response.headers.contentType = ContentType.html;
      response.write(_generateHtml());
      await response.close();
      return;
    }

    // Serve Android App (.apk) Download
    if (request.uri.path == '/download/android') {
      try {
        final apkPath = await getApkPath();
        if (apkPath != null) {
          final file = File(apkPath);
          if (await file.exists()) {
            final length = await file.length();
            response.headers.contentType = ContentType('application', 'vnd.android.package-archive');
            response.headers.add('Content-Disposition', 'attachment; filename="MeghP2P.apk"');
            response.headers.add('Content-Length', length.toString());
            await response.addStream(file.openRead());
            await response.close();
            return;
          }
        }
      } catch (e) {
        print('Error serving APK: $e');
      }
      response.statusCode = HttpStatus.notFound;
      response.write('Android package (.apk) not found on device.');
      await response.close();
      return;
    }

    // Serve Windows App (.exe) Download
    if (request.uri.path == '/download/windows') {
      try {
        final data = await rootBundle.load('assets/bin/p2p.exe');
        response.headers.contentType = ContentType('application', 'octet-stream');
        response.headers.add('Content-Disposition', 'attachment; filename="MeghP2P.exe"');
        response.headers.add('Content-Length', data.lengthInBytes.toString());
        response.add(data.buffer.asUint8List());
        await response.close();
        return;
      } catch (e) {
        print('Error serving Windows binary: $e');
      }
      response.statusCode = HttpStatus.notFound;
      response.write('Windows package (.exe) not found in assets.');
      await response.close();
      return;
    }

    // Serve Individual File Downloads
    if (request.uri.path.startsWith('/download/')) {
      final fileId = request.uri.path.split('/').last;
      final platformFile = _hostedFiles[fileId];
      
      if (platformFile != null && platformFile.path != null) {
        final file = File(platformFile.path!);
        
        if (await file.exists()) {
          response.headers.contentType = ContentType.binary;
          response.headers.add('Content-Disposition', 'attachment; filename="${platformFile.name}"');
          response.headers.add('Content-Length', platformFile.size.toString());
          
          await response.addStream(file.openRead());
          await response.close();
          return;
        }
      }
    }

    // Accept Pushed Files
    if (request.method == 'POST' && request.uri.path == '/upload') {
      response.statusCode = HttpStatus.ok;
      response.write('Upload received (saving to be implemented)');
      await response.close();
      return;
    }

    // 404 Not Found
    response.statusCode = HttpStatus.notFound;
    response.write('Not found');
    await response.close();
  }

  String _generateHtml() {
    StringBuffer html = StringBuffer();
    html.writeln('<!DOCTYPE html>');
    html.writeln('<html lang="en">');
    html.writeln('<head>');
    html.writeln('  <meta charset="UTF-8">');
    html.writeln('  <meta name="viewport" content="width=device-width, initial-scale=1.0">');
    html.writeln('  <title>MeghP2P - Offline File Transfer</title>');
    html.writeln('  <style>');
    html.writeln('    * { box-sizing: border-box; }');
    html.writeln('    body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; max-width: 680px; margin: 30px auto; padding: 0 20px; background-color: #121212; color: #f0f0f0; line-height: 1.5; }');
    html.writeln('    .header { text-align: center; margin-bottom: 28px; }');
    html.writeln('    .title { font-size: 28px; font-weight: 800; color: #6C63FF; margin-bottom: 6px; }');
    html.writeln('    .subtitle { color: #888; font-size: 14px; margin: 0; }');
    html.writeln('    .card { background-color: #1e1e1e; border: 1px solid #2e2e2e; border-radius: 14px; padding: 20px; margin-bottom: 20px; box-shadow: 0 4px 14px rgba(0,0,0,0.3); }');
    html.writeln('    .card-title { font-size: 17px; font-weight: 700; color: #fff; margin-top: 0; margin-bottom: 8px; display: flex; align-items: center; gap: 8px; }');
    html.writeln('    .card-desc { font-size: 13px; color: #aaa; margin: 0 0 16px 0; }');
    html.writeln('    .btn-group { display: flex; gap: 12px; flex-wrap: wrap; }');
    html.writeln('    .btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px; padding: 12px 20px; border-radius: 10px; font-size: 14px; font-weight: 600; text-decoration: none; transition: transform 0.1s, opacity 0.2s; flex: 1; min-width: 200px; text-align: center; }');
    html.writeln('    .btn:hover { opacity: 0.9; transform: translateY(-1px); }');
    html.writeln('    .btn-android { background-color: #3DDC84; color: #000; }');
    html.writeln('    .btn-windows { background-color: #0078D4; color: #fff; }');
    html.writeln('    ul { padding: 0; list-style: none; margin: 0; }');
    html.writeln('    li { display: flex; justify-content: space-between; align-items: center; padding: 12px 16px; background-color: #272727; border-radius: 8px; margin-bottom: 10px; word-break: break-all; }');
    html.writeln('    li a { color: #6C63FF; text-decoration: none; font-weight: 600; font-size: 15px; }');
    html.writeln('    li a:hover { text-decoration: underline; }');
    html.writeln('    .badge { font-size: 12px; background-color: #383838; padding: 3px 8px; border-radius: 4px; color: #bbb; margin-left: 10px; white-space: nowrap; }');
    html.writeln('    .empty { color: #777; font-style: italic; margin: 0; }');
    html.writeln('  </style>');
    html.writeln('</head>');
    html.writeln('<body>');
    html.writeln('  <div class="header">');
    html.writeln('    <div class="title">⚡ MeghP2P</div>');
    html.writeln('    <p class="subtitle">Offline Local Network Transfer</p>');
    html.writeln('  </div>');
    html.writeln('  <div class="card">');
    html.writeln('    <div class="card-title">📲 Install MeghP2P</div>');
    html.writeln('    <p class="card-desc">Download and install MeghP2P on other devices completely offline without internet:</p>');
    html.writeln('    <div class="btn-group">');
    html.writeln('      <a href="/download/android" class="btn btn-android">📱 Download for Android (.apk)</a>');
    html.writeln('      <a href="/download/windows" class="btn btn-windows">💻 Download for Windows (.exe)</a>');
    html.writeln('    </div>');
    html.writeln('  </div>');
    html.writeln('  <div class="card">');
    html.writeln('    <div class="card-title">📁 Shared Files</div>');
    
    if (_hostedFiles.isEmpty) {
      html.writeln('    <p class="empty">No additional files are currently being hosted.</p>');
    } else {
      html.writeln('    <ul>');
      _hostedFiles.forEach((id, file) {
        String sizeStr = '';
        if (file.size > 0) {
          if (file.size > 1024 * 1024) {
            sizeStr = '${(file.size / (1024 * 1024)).toStringAsFixed(1)} MB';
          } else {
            sizeStr = '${(file.size / 1024).toStringAsFixed(1)} KB';
          }
        }
        html.writeln('      <li><a href="/download/$id">⬇️ ${file.name}</a><span class="badge">$sizeStr</span></li>');
      });
      html.writeln('    </ul>');
    }
    
    html.writeln('  </div>');
    html.writeln('</body>');
    html.writeln('</html>');
    return html.toString();
  }

  void stopServer() {
    _server?.close(force: true);
    _server = null;
    _hostedFiles.clear();
  }
}
