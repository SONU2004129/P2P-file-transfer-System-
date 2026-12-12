import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:path_provider/path_provider.dart';

class LocalServerService extends ChangeNotifier {
  static final LocalServerService instance = LocalServerService._internal();
  factory LocalServerService() => instance;
  LocalServerService._internal();

  HttpServer? _server;
  final Map<String, PlatformFile> _hostedFiles = {};
  Future<void> _destLock = Future.value();
  int _tempCounter = 0;
  String? _currentIp;
  bool _isHosting = false;
  Future<String?>? _startInFlight;
  Timer? _networkMonitorTimer;
  static const MethodChannel _appChannel = MethodChannel('com.example.mobile/app_info');

  String? get currentIp => _currentIp;
  bool get isRunning => _server != null;
  bool get isHosting => _isHosting;
  int get hostedFileCount => _hostedFiles.length;
  String? get serverUrl => (_server != null && _currentIp != null) ? 'http://$_currentIp:${_server!.port}' : null;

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

  void _startNetworkMonitor() {
    _networkMonitorTimer ??= Timer.periodic(const Duration(seconds: 5), (_) async {
      if (_server == null) {
        await ensureStarted();
      } else {
        final ip = await getLocalIp();
        if (ip != null && ip != _currentIp) {
          _currentIp = ip;
          notifyListeners();
        }
      }
    });
  }

  /// Ensures the shared HTTP server is bound once on port 8080 and returns the local IP.
  /// Safe to call multiple times from any screen or lifecycle callback.
  Future<String?> ensureStarted() {
    _startNetworkMonitor();
    if (_startInFlight != null) {
      return _startInFlight!;
    }
    final future = _doEnsureStarted();
    _startInFlight = future;
    return future.whenComplete(() {
      if (identical(_startInFlight, future)) {
        _startInFlight = null;
      }
    });
  }

  Future<String?> _doEnsureStarted() async {
    try {
      final localIp = await getLocalIp();
      if (_server != null) {
        if (localIp != null && localIp != _currentIp) {
          _currentIp = localIp;
          notifyListeners();
        }
        return _currentIp ?? localIp;
      }

      if (localIp == null) {
        return null;
      }

      _server = await HttpServer.bind(InternetAddress.anyIPv4, 8080);
      _currentIp = localIp;

      _server?.listen((HttpRequest request) {
        _handleRequest(request);
      });

      notifyListeners();
      return localIp;
    } catch (e) {
      print('Failed to start local server: $e');
      return null;
    }
  }

  /// Updates the hosted files list on the shared server (starting it if needed).
  Future<String?> hostFiles(List<PlatformFile> files) async {
    final ip = await ensureStarted();
    if (ip == null) {
      return null;
    }
    _hostedFiles.clear();
    for (int i = 0; i < files.length; i++) {
      _hostedFiles['file_$i'] = files[i];
    }
    _isHosting = true;
    notifyListeners();
    return ip;
  }

  /// Clears only the hosted files list while keeping the server running for uploads.
  void clearHostedFiles() {
    _hostedFiles.clear();
    _isHosting = false;
    notifyListeners();
  }

  /// Starts the server (if not already running) and optionally hosts [files].
  Future<String?> startServer(List<PlatformFile> files) async {
    if (files.isNotEmpty) {
      return hostFiles(files);
    }
    return ensureStarted();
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

    // Accept Pushed Files (multipart/form-data streamed to Download/MeghP2P without overwriting)
    if (request.method == 'POST' && request.uri.path == '/upload') {
      await _handleUpload(request);
      return;
    }

    // 404 Not Found
    response.statusCode = HttpStatus.notFound;
    response.write('Not found');
    await response.close();
  }

  Future<T> _synchronizedDest<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _destLock = _destLock.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  String? _extractBoundary(String? contentType) {
    if (contentType == null) return null;
    final match = RegExp(
      r'boundary=(?:"([^"]+)"|([^;\s]+))',
      caseSensitive: false,
    ).firstMatch(contentType);
    if (match == null) return null;
    return match.group(1) ?? match.group(2);
  }

  String? _sanitizeRelativePath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    if (trimmed.startsWith('/') ||
        trimmed.startsWith('\\') ||
        RegExp(r'^[a-zA-Z]:').hasMatch(trimmed)) {
      return null;
    }
    final normalized = trimmed.replaceAll('\\', '/');
    final safeSegments = <String>[];
    for (final seg in normalized.split('/')) {
      if (seg.isEmpty || seg == '.') continue;
      if (seg == '..' || seg.contains('\x00') || seg.contains(':')) {
        return null;
      }
      safeSegments.add(seg);
    }
    if (safeSegments.isEmpty) return null;
    return safeSegments.join('/');
  }

  Future<Directory> _getSaveDirectory() async {
    if (Platform.isAndroid) {
      try {
        final publicDownload = Directory('/storage/emulated/0/Download/MeghP2P');
        if (!await publicDownload.exists()) {
          await publicDownload.create(recursive: true);
        }
        final probe = File('${publicDownload.path}/.megh_probe_${DateTime.now().microsecondsSinceEpoch}');
        await probe.writeAsBytes(const [], flush: true);
        await probe.delete();
        return publicDownload;
      } catch (_) {
        try {
          final ext = await getExternalStorageDirectory();
          if (ext != null) {
            final fallback = Directory('${ext.path}/MeghP2P');
            if (!await fallback.exists()) {
              await fallback.create(recursive: true);
            }
            return fallback;
          }
        } catch (_) {}
      }
    }
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory('${docs.path}${Platform.pathSeparator}MeghP2P');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _resolveUniqueFile(Directory baseDir, String safeRelPath) async {
    final osRel = safeRelPath.split('/').join(Platform.pathSeparator);
    final desired = File('${baseDir.path}${Platform.pathSeparator}$osRel');
    await desired.parent.create(recursive: true);
    if (!await desired.exists()) {
      return desired;
    }

    final fileName = desired.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final dotIdx = fileName.lastIndexOf('.');
    final hasExt = dotIdx > 0;
    final stem = hasExt ? fileName.substring(0, dotIdx) : fileName;
    final ext = hasExt ? fileName.substring(dotIdx) : '';

    var index = 1;
    while (true) {
      final candidate = File('${desired.parent.path}${Platform.pathSeparator}$stem ($index)$ext');
      if (!await candidate.exists()) {
        return candidate;
      }
      index++;
    }
  }

  int _indexOfBytes(List<int> haystack, List<int> needle, int start) {
    final limit = haystack.length - needle.length;
    if (limit < start) return -1;
    final first = needle[0];
    for (var i = start; i <= limit; i++) {
      if (haystack[i] != first) continue;
      var matched = true;
      for (var j = 1; j < needle.length; j++) {
        if (haystack[i + j] != needle[j]) {
          matched = false;
          break;
        }
      }
      if (matched) return i;
    }
    return -1;
  }

  Future<void> _handleUpload(HttpRequest request) async {
    final response = request.response;
    final boundary = _extractBoundary(request.headers.contentType?.toString());
    if (boundary == null || boundary.isEmpty) {
      response.statusCode = HttpStatus.badRequest;
      response.write('Invalid or missing multipart/form-data boundary.');
      await response.close();
      return;
    }

    Directory saveDir;
    try {
      saveDir = await _getSaveDirectory();
    } catch (e) {
      response.statusCode = HttpStatus.forbidden;
      response.write('Storage permission denied or unavailable: $e');
      await response.close();
      return;
    }

    final firstDelimiter = utf8.encode('--$boundary');
    final partDelimiter = utf8.encode('\r\n--$boundary');
    const headerSep = <int>[13, 10, 13, 10];

    var buffer = <int>[];
    var pos = 0;
    var state = 0; // 0=preamble, 1=headers, 2=body, 3=done
    File? activeTmp;
    IOSink? activeSink;
    String? activeSafeRel;
    final saved = <String>[];

    void compact() {
      if (pos > 0) {
        if (pos >= buffer.length) {
          buffer = <int>[];
          pos = 0;
        } else if (pos > 65536) {
          buffer = buffer.sublist(pos);
          pos = 0;
        }
      }
    }

    Future<void> abortActive() async {
      try {
        await activeSink?.close();
      } catch (_) {}
      activeSink = null;
      try {
        if (activeTmp != null && await activeTmp!.exists()) {
          await activeTmp!.delete();
        }
      } catch (_) {}
      activeTmp = null;
      activeSafeRel = null;
    }

    Future<void> commitActive() async {
      if (activeSink == null || activeTmp == null || activeSafeRel == null) {
        await abortActive();
        return;
      }
      final sink = activeSink!;
      final tmp = activeTmp!;
      final rel = activeSafeRel!;
      activeSink = null;
      activeTmp = null;
      activeSafeRel = null;

      await sink.flush();
      await sink.close();

      final savedRel = await _synchronizedDest(() async {
        final target = await _resolveUniqueFile(saveDir, rel);
        await tmp.rename(target.path);
        final prefix = saveDir.path.endsWith(Platform.pathSeparator)
            ? saveDir.path
            : '${saveDir.path}${Platform.pathSeparator}';
        return target.path.startsWith(prefix)
            ? target.path.substring(prefix.length).replaceAll('\\', '/')
            : rel;
      });
      saved.add(savedRel);
    }

    try {
      await for (final chunk in request) {
        if (state == 3 || chunk.isEmpty) continue;
        buffer.addAll(chunk);

        var progress = true;
        while (progress && state != 3) {
          progress = false;

          if (state == 0) {
            final idx = _indexOfBytes(buffer, firstDelimiter, pos);
            if (idx == -1) {
              final safeEnd = buffer.length - firstDelimiter.length;
              if (safeEnd > pos) {
                pos = safeEnd;
                compact();
              }
              break;
            }
            final after = idx + firstDelimiter.length;
            if (after + 2 > buffer.length) {
              pos = idx;
              compact();
              break;
            }
            if (buffer[after] == 45 && buffer[after + 1] == 45) {
              pos = after + 2;
              state = 3;
              break;
            }
            if (buffer[after] == 13 && buffer[after + 1] == 10) {
              pos = after + 2;
              state = 1;
              progress = true;
              continue;
            }
            pos = after;
            progress = true;
            continue;
          }

          if (state == 1) {
            final sepIdx = _indexOfBytes(buffer, headerSep, pos);
            if (sepIdx == -1) {
              if (buffer.length - pos > 65536) {
                throw const FormatException('Multipart headers exceed 64 KB limit');
              }
              break;
            }
            final rawHeaders = utf8.decode(buffer.sublist(pos, sepIdx), allowMalformed: true);
            pos = sepIdx + 4;

            var cd = '';
            for (final line in rawHeaders.split('\r\n')) {
              final colon = line.indexOf(':');
              if (colon > 0 && line.substring(0, colon).trim().toLowerCase() == 'content-disposition') {
                cd = line.substring(colon + 1).trim();
                break;
              }
            }
            final fieldName = RegExp(r'\bname="([^"]*)"', caseSensitive: false).firstMatch(cd)?.group(1) ?? '';
            final rawFile = RegExp(r'\bfilename="([^"]*)"', caseSensitive: false).firstMatch(cd)?.group(1);

            if (fieldName == 'files' && rawFile != null && rawFile.isNotEmpty) {
              final safeRel = _sanitizeRelativePath(rawFile);
              if (safeRel == null) {
                throw FormatException('Unsafe file path rejected: $rawFile');
              }
              final osRel = safeRel.split('/').join(Platform.pathSeparator);
              final desired = File('${saveDir.path}${Platform.pathSeparator}$osRel');
              await desired.parent.create(recursive: true);
              _tempCounter++;
              final tmp = File('${desired.parent.path}${Platform.pathSeparator}.upload_${DateTime.now().microsecondsSinceEpoch}_$_tempCounter.tmp');
              activeTmp = tmp;
              activeSafeRel = safeRel;
              activeSink = tmp.openWrite();
            }

            state = 2;
            progress = true;
            continue;
          }

          if (state == 2) {
            final idx = _indexOfBytes(buffer, partDelimiter, pos);
            if (idx == -1) {
              final safeEnd = buffer.length - partDelimiter.length;
              if (safeEnd > pos) {
                activeSink?.add(buffer.sublist(pos, safeEnd));
                pos = safeEnd;
                compact();
              }
              break;
            }

            final after = idx + partDelimiter.length;
            if (after + 2 > buffer.length) {
              if (idx > pos) {
                activeSink?.add(buffer.sublist(pos, idx));
              }
              pos = idx;
              compact();
              break;
            }

            final n1 = buffer[after];
            final n2 = buffer[after + 1];
            final isEnd = n1 == 45 && n2 == 45;
            final isNext = n1 == 13 && n2 == 10;
            if (!isEnd && !isNext) {
              activeSink?.add(buffer.sublist(pos, after));
              pos = after;
              progress = true;
              continue;
            }

            if (idx > pos) {
              activeSink?.add(buffer.sublist(pos, idx));
            }
            await commitActive();

            pos = after + 2;
            if (isEnd) {
              state = 3;
            } else {
              state = 1;
              progress = true;
            }
            compact();
          }
        }
      }

      if (state != 3) {
        await abortActive();
        throw const FormatException('Unexpected end of multipart upload stream');
      }

      if (saved.isEmpty) {
        response.statusCode = HttpStatus.badRequest;
        response.write("no files uploaded in 'files' field");
        await response.close();
        return;
      }

      response.statusCode = HttpStatus.ok;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'ok': true, 'files': saved}));
      await response.close();
    } on FormatException catch (e) {
      await abortActive();
      response.statusCode = HttpStatus.badRequest;
      response.write(e.message);
      await response.close();
    } catch (e) {
      await abortActive();
      response.statusCode = HttpStatus.internalServerError;
      response.write('Failed to save uploaded files: $e');
      await response.close();
    }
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
    html.writeln('    .btn { display: inline-flex; align-items: center; justify-content: center; gap: 8px; padding: 12px 20px; border-radius: 10px; font-size: 14px; font-weight: 600; text-decoration: none; transition: transform 0.1s, opacity 0.2s; flex: 1; min-width: 200px; text-align: center; cursor: pointer; }');
    html.writeln('    .btn:hover { opacity: 0.9; transform: translateY(-1px); }');
    html.writeln('    .btn-android { background-color: #3DDC84; color: #000; }');
    html.writeln('    .btn-windows { background-color: #0078D4; color: #fff; }');
    html.writeln('    .btn-upload { background-color: #6C63FF; color: #fff; }');
    html.writeln('    .upload-list { margin-top: 14px; display: flex; flex-direction: column; gap: 10px; }');
    html.writeln('    .upload-item { background-color: #272727; border-radius: 8px; padding: 12px 14px; }');
    html.writeln('    .upload-row { display: flex; justify-content: space-between; align-items: center; gap: 10px; }');
    html.writeln('    .upload-name { font-weight: 600; font-size: 14px; word-break: break-all; }');
    html.writeln('    .upload-size { font-size: 12px; color: #aaa; white-space: nowrap; }');
    html.writeln('    .progress-track { margin-top: 8px; background-color: #141414; border-radius: 4px; overflow: hidden; height: 7px; }');
    html.writeln('    .progress-fill { width: 0%; height: 100%; background-color: #6C63FF; transition: width 0.1s linear; }');
    html.writeln('    .upload-status { margin-top: 6px; font-size: 12px; color: #aaa; }');
    html.writeln('    .upload-status.ok { color: #81c784; }');
    html.writeln('    .upload-status.err { color: #ff6b6b; }');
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
    html.writeln('    <div class="card-title">📤 Send files to this phone</div>');
    html.writeln('    <p class="card-desc">Choose one or more files from this device to send directly into Download/MeghP2P:</p>');
    html.writeln('    <div class="btn-group">');
    html.writeln('      <label for="fileInput" id="chooseBtn" class="btn btn-upload">Choose files</label>');
    html.writeln('    </div>');
    html.writeln('    <input type="file" id="fileInput" multiple style="display: none" />');
    html.writeln('    <div id="uploadList" class="upload-list"></div>');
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
        final safeName = htmlEscape.convert(file.name);
        final safeId = Uri.encodeComponent(id);
        html.writeln('      <li><a href="/download/$safeId">⬇️ $safeName</a><span class="badge">$sizeStr</span></li>');
      });
      html.writeln('    </ul>');
    }

    html.writeln('  </div>');
    html.writeln('  <script>');
    html.writeln('    const fileInput = document.getElementById("fileInput");');
    html.writeln('    const chooseBtn = document.getElementById("chooseBtn");');
    html.writeln('    const uploadList = document.getElementById("uploadList");');
    html.writeln('    function formatSize(bytes) {');
    html.writeln('      if (bytes >= 1048576) return (bytes / 1048576).toFixed(2) + " MB";');
    html.writeln('      if (bytes >= 1024) return (bytes / 1024).toFixed(1) + " KB";');
    html.writeln('      return bytes + " B";');
    html.writeln('    }');
    html.writeln('    function createUploadRow(file) {');
    html.writeln('      const item = document.createElement("div");');
    html.writeln('      item.className = "upload-item";');
    html.writeln('      const row = document.createElement("div");');
    html.writeln('      row.className = "upload-row";');
    html.writeln('      const nameEl = document.createElement("div");');
    html.writeln('      nameEl.className = "upload-name";');
    html.writeln('      nameEl.textContent = file.name;');
    html.writeln('      const sizeEl = document.createElement("div");');
    html.writeln('      sizeEl.className = "upload-size";');
    html.writeln('      sizeEl.textContent = formatSize(file.size);');
    html.writeln('      row.appendChild(nameEl);');
    html.writeln('      row.appendChild(sizeEl);');
    html.writeln('      const track = document.createElement("div");');
    html.writeln('      track.className = "progress-track";');
    html.writeln('      const fill = document.createElement("div");');
    html.writeln('      fill.className = "progress-fill";');
    html.writeln('      track.appendChild(fill);');
    html.writeln('      const status = document.createElement("div");');
    html.writeln('      status.className = "upload-status";');
    html.writeln('      status.textContent = "Waiting...";');
    html.writeln('      item.appendChild(row);');
    html.writeln('      item.appendChild(track);');
    html.writeln('      item.appendChild(status);');
    html.writeln('      uploadList.appendChild(item);');
    html.writeln('      return { fill, status };');
    html.writeln('    }');
    html.writeln('    fileInput.addEventListener("change", async (e) => {');
    html.writeln('      const files = e.target.files;');
    html.writeln('      if (!files || files.length === 0) return;');
    html.writeln('      chooseBtn.style.pointerEvents = "none";');
    html.writeln('      chooseBtn.textContent = "Uploading...";');
    html.writeln('      uploadList.innerHTML = "";');
    html.writeln('      const uiRows = [];');
    html.writeln('      for (let i = 0; i < files.length; i++) {');
    html.writeln('        uiRows.push(createUploadRow(files[i]));');
    html.writeln('      }');
    html.writeln('      for (let i = 0; i < files.length; i++) {');
    html.writeln('        const file = files[i];');
    html.writeln('        const ui = uiRows[i];');
    html.writeln('        ui.status.textContent = "Uploading 0%";');
    html.writeln('        const form = new FormData();');
    html.writeln('        form.append("files", file);');
    html.writeln('        await new Promise((resolve) => {');
    html.writeln('          const xhr = new XMLHttpRequest();');
    html.writeln('          xhr.open("POST", "/upload", true);');
    html.writeln('          xhr.upload.onprogress = (ev) => {');
    html.writeln('            if (ev.lengthComputable && ev.total > 0) {');
    html.writeln('              const pct = Math.round((ev.loaded / ev.total) * 100);');
    html.writeln('              ui.fill.style.width = pct + "%";');
    html.writeln('              ui.status.textContent = "Uploading " + pct + "%";');
    html.writeln('            }');
    html.writeln('          };');
    html.writeln('          xhr.onload = () => {');
    html.writeln('            if (xhr.status === 200 || xhr.status === 201) {');
    html.writeln('              ui.fill.style.width = "100%";');
    html.writeln('              ui.fill.style.backgroundColor = "#3DDC84";');
    html.writeln('              ui.status.className = "upload-status ok";');
    html.writeln('              ui.status.textContent = "Saved to phone";');
    html.writeln('            } else {');
    html.writeln('              ui.fill.style.backgroundColor = "#ff6b6b";');
    html.writeln('              ui.status.className = "upload-status err";');
    html.writeln('              ui.status.textContent = "Error (" + xhr.status + "): " + (xhr.responseText || "Upload failed").trim();');
    html.writeln('            }');
    html.writeln('            resolve();');
    html.writeln('          };');
    html.writeln('          xhr.onerror = () => {');
    html.writeln('            ui.fill.style.backgroundColor = "#ff6b6b";');
    html.writeln('            ui.status.className = "upload-status err";');
    html.writeln('            ui.status.textContent = "Network error during upload";');
    html.writeln('            resolve();');
    html.writeln('          };');
    html.writeln('          xhr.send(form);');
    html.writeln('        });');
    html.writeln('      }');
    html.writeln('      chooseBtn.textContent = "Choose files";');
    html.writeln('      chooseBtn.style.pointerEvents = "auto";');
    html.writeln('      fileInput.value = "";');
    html.writeln('    });');
    html.writeln('  </script>');
    html.writeln('</body>');
    html.writeln('</html>');
    return html.toString();
  }

  void stopServer() {
    _networkMonitorTimer?.cancel();
    _networkMonitorTimer = null;
    _server?.close(force: true);
    _server = null;
    _currentIp = null;
    _isHosting = false;
    _hostedFiles.clear();
    notifyListeners();
  }
}
