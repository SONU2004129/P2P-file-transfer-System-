import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:open_filex/open_filex.dart';
import 'package:video_player/video_player.dart';

class PeerFileItem {
  final String id;
  final String name;
  final int size;
  final String url;
  
  double progress = 0.0;
  bool isDownloading = false;
  bool isCompleted = false;
  String? localPath;
  String? error;

  PeerFileItem({
    required this.id,
    required this.name,
    required this.size,
    required this.url,
  });

  factory PeerFileItem.fromJson(Map<String, dynamic> json) {
    return PeerFileItem(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Unnamed',
      size: (json['size'] as num?)?.toInt() ?? 0,
      url: json['url']?.toString() ?? '',
    );
  }

  bool get isImage {
    final lower = name.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.bmp');
  }

  bool get isVideo {
    final lower = name.toLowerCase();
    return lower.endsWith('.mp4') ||
        lower.endsWith('.mkv') ||
        lower.endsWith('.webm') ||
        lower.endsWith('.mov') ||
        lower.endsWith('.avi') ||
        lower.endsWith('.3gp');
  }

  bool get isAudio {
    final lower = name.toLowerCase();
    return lower.endsWith('.mp3') ||
        lower.endsWith('.wav') ||
        lower.endsWith('.ogg') ||
        lower.endsWith('.m4a') ||
        lower.endsWith('.flac');
  }

  bool get isArchive {
    final lower = name.toLowerCase();
    return lower.endsWith('.cbz') ||
        lower.endsWith('.cbr') ||
        lower.endsWith('.zip') ||
        lower.endsWith('.rar') ||
        lower.endsWith('.7z') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz');
  }
}

class PeerDownloadsScreen extends StatefulWidget {
  final String serverUrl;

  const PeerDownloadsScreen({super.key, required this.serverUrl});

  @override
  State<PeerDownloadsScreen> createState() => _PeerDownloadsScreenState();
}

class _PeerDownloadsScreenState extends State<PeerDownloadsScreen> {
  List<PeerFileItem> _files = [];
  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _fetchFiles();
  }

  String _cleanUrl(String base, String path) {
    if (path.startsWith('http://') || path.startsWith('https://')) {
      return path;
    }
    final cleanBase = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final cleanPath = path.startsWith('/') ? path : '/$path';
    return '$cleanBase$cleanPath';
  }

  Future<void> _fetchFiles() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final apiUrl = _cleanUrl(widget.serverUrl, '/api/files');
      final res = await http.get(Uri.parse(apiUrl)).timeout(const Duration(seconds: 4));

      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is List) {
          setState(() {
            _files = decoded.map((f) => PeerFileItem.fromJson(f as Map<String, dynamic>)).toList();
            _isLoading = false;
          });
          return;
        }
      }
    } catch (_) {
      // Fallback: Parse HTML root if /api/files is not available
    }

    // HTML fallback
    try {
      final rootUrl = widget.serverUrl;
      final res = await http.get(Uri.parse(rootUrl)).timeout(const Duration(seconds: 4));

      if (res.statusCode == 200) {
        final List<PeerFileItem> parsed = [];
        // Regex matches href="/download/id">filename</a>
        final regex = RegExp(r'href="(/download/[^"]+)"[^>]*>([^<]+)</a>');
        final matches = regex.allMatches(res.body);

        int counter = 0;
        for (final m in matches) {
          final url = m.group(1) ?? '';
          final name = m.group(2)?.replaceAll('⬇️', '').trim() ?? 'File $counter';
          parsed.add(PeerFileItem(
            id: 'file_$counter',
            name: name,
            size: 0,
            url: url,
          ));
          counter++;
        }

        setState(() {
          _files = parsed;
          _isLoading = false;
        });
        return;
      }
    } catch (e) {
      setState(() {
        _errorMessage = 'Could not connect to peer: $e';
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isLoading = false;
    });
  }

  Future<Directory> _getSaveDirectory() async {
    if (Platform.isAndroid) {
      // Try public Download directory
      final publicDownload = Directory('/storage/emulated/0/Download/MeghP2P');
      if (await publicDownload.exists() || (await publicDownload.create(recursive: true).then((_) => true).catchError((_) => false))) {
        return publicDownload;
      }
      final ext = await getExternalStorageDirectory();
      if (ext != null) return ext;
    }
    return await getApplicationDocumentsDirectory();
  }

  Future<void> _downloadFile(PeerFileItem item) async {
    if (item.isDownloading) return;

    setState(() {
      item.isDownloading = true;
      item.progress = 0.0;
      item.error = null;
    });

    try {
      final fileUrl = _cleanUrl(widget.serverUrl, item.url);
      final request = http.Request('GET', Uri.parse(fileUrl));
      final response = await http.Client().send(request);

      if (response.statusCode != 200) {
        throw Exception('Server returned ${response.statusCode}');
      }

      final totalBytes = response.contentLength ?? item.size;
      final saveDir = await _getSaveDirectory();
      final saveFile = File('${saveDir.path}/${item.name}');

      int receivedBytes = 0;
      final sink = saveFile.openWrite();

      await for (final chunk in response.stream) {
        sink.add(chunk);
        receivedBytes += chunk.length;
        if (totalBytes > 0) {
          setState(() {
            item.progress = receivedBytes / totalBytes;
          });
        }
      }

      await sink.flush();
      await sink.close();

      setState(() {
        item.isDownloading = false;
        item.isCompleted = true;
        item.localPath = saveFile.path;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Downloaded: ${item.name}'),
            backgroundColor: Colors.green,
            action: SnackBarAction(
              label: 'Open',
              textColor: Colors.white,
              onPressed: () => _openDownloadedFile(item),
            ),
          ),
        );
      }
    } catch (e) {
      setState(() {
        item.isDownloading = false;
        item.error = e.toString();
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Download failed: $e'), backgroundColor: Colors.red),
        );
      }
    }
  }

  Future<void> _downloadAll() async {
    for (var file in _files) {
      if (!file.isCompleted) {
        await _downloadFile(file);
      }
    }
  }

  Future<void> _openDownloadedFile(PeerFileItem item) async {
    if (item.localPath != null) {
      final result = await OpenFilex.open(item.localPath!);
      if (result.type != ResultType.done && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open file: ${result.message}')),
        );
      }
    }
  }

  void _previewImage(PeerFileItem item) {
    final imageUrl = _cleanUrl(widget.serverUrl, item.url);
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black87,
        insetPadding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppBar(
              backgroundColor: Colors.transparent,
              elevation: 0,
              title: Text(item.name, style: const TextStyle(fontSize: 16)),
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              actions: [
                IconButton(
                  icon: const Icon(Icons.download),
                  tooltip: 'Download',
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _downloadFile(item);
                  },
                )
              ],
            ),
            Flexible(
              child: InteractiveViewer(
                minScale: 0.5,
                maxScale: 4.0,
                child: Image.network(
                  imageUrl,
                  fit: BoxFit.contain,
                  loadingBuilder: (context, child, loadingProgress) {
                    if (loadingProgress == null) return child;
                    return Container(
                      height: 250,
                      alignment: Alignment.center,
                      child: CircularProgressIndicator(
                        value: loadingProgress.expectedTotalBytes != null
                            ? loadingProgress.cumulativeBytesLoaded / loadingProgress.expectedTotalBytes!
                            : null,
                      ),
                    );
                  },
                  errorBuilder: (context, error, stackTrace) => Container(
                    padding: const EdgeInsets.all(24),
                    child: const Text('Failed to load image preview', style: TextStyle(color: Colors.redAccent)),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _previewVideo(PeerFileItem item) {
    final videoUrl = _cleanUrl(widget.serverUrl, item.url);
    showDialog(
      context: context,
      builder: (ctx) => _VideoPreviewDialog(
        videoUrl: videoUrl,
        title: item.name,
        onDownloadRequested: () => _downloadFile(item),
      ),
    );
  }

  String _formatSize(int bytes) {
    if (bytes <= 0) return '';
    if (bytes > 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
    } else if (bytes > 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    } else if (bytes > 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  IconData _getFileIcon(PeerFileItem item) {
    if (item.isImage) return Icons.image;
    if (item.isVideo) return Icons.movie;
    if (item.isAudio) return Icons.audiotrack;
    if (item.isArchive) return Icons.archive;
    return Icons.insert_drive_file;
  }

  Color _getIconColor(PeerFileItem item) {
    if (item.isImage) return Colors.tealAccent;
    if (item.isVideo) return Colors.purpleAccent;
    if (item.isAudio) return Colors.orangeAccent;
    if (item.isArchive) return Colors.amberAccent;
    return Colors.blueAccent;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Peer Shared Files', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            Text(widget.serverUrl, style: const TextStyle(fontSize: 12, color: Colors.grey)),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
            onPressed: _fetchFiles,
          ),
          if (_files.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.download_for_offline),
              tooltip: 'Download All',
              onPressed: _downloadAll,
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : _errorMessage != null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24.0),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Icon(Icons.error_outline, size: 64, color: Colors.redAccent),
                        const SizedBox(height: 16),
                        Text(_errorMessage!, textAlign: TextAlign.center),
                        const SizedBox(height: 24),
                        ElevatedButton.icon(
                          onPressed: _fetchFiles,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Retry'),
                        )
                      ],
                    ),
                  ),
                )
              : _files.isEmpty
                  ? const Center(
                      child: Text(
                        'No files available from this peer.',
                        style: TextStyle(color: Colors.grey, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: _files.length,
                      itemBuilder: (context, index) {
                        final file = _files[index];
                        final sizeText = _formatSize(file.size);

                        return Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                          child: Padding(
                            padding: const EdgeInsets.all(12.0),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      backgroundColor: _getIconColor(file).withValues(alpha: 0.15),
                                      child: Icon(_getFileIcon(file), color: _getIconColor(file)),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            file.name,
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          if (sizeText.isNotEmpty)
                                            Text(sizeText, style: const TextStyle(color: Colors.grey, fontSize: 13)),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                if (file.isDownloading) ...[
                                  const SizedBox(height: 12),
                                  LinearProgressIndicator(value: file.progress > 0 ? file.progress : null),
                                  const SizedBox(height: 4),
                                  Text(
                                    file.progress > 0
                                        ? '${(file.progress * 100).toStringAsFixed(0)}%'
                                        : 'Connecting...',
                                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (file.isImage)
                                      TextButton.icon(
                                        onPressed: () => _previewImage(file),
                                        icon: const Icon(Icons.remove_red_eye_outlined, size: 18),
                                        label: const Text('Preview'),
                                      ),
                                    if (file.isVideo)
                                      TextButton.icon(
                                        onPressed: () => _previewVideo(file),
                                        icon: const Icon(Icons.play_circle_outline, size: 18),
                                        label: const Text('Preview'),
                                      ),
                                    const SizedBox(width: 8),
                                    if (file.isCompleted)
                                      ElevatedButton.icon(
                                        onPressed: () => _openDownloadedFile(file),
                                        icon: const Icon(Icons.file_open, size: 18),
                                        label: const Text('Open'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.green,
                                          foregroundColor: Colors.white,
                                        ),
                                      )
                                    else
                                      ElevatedButton.icon(
                                        onPressed: file.isDownloading ? null : () => _downloadFile(file),
                                        icon: const Icon(Icons.download, size: 18),
                                        label: const Text('Download'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: Colors.blueAccent,
                                          foregroundColor: Colors.white,
                                        ),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
    );
  }
}

class _VideoPreviewDialog extends StatefulWidget {
  final String videoUrl;
  final String title;
  final VoidCallback onDownloadRequested;

  const _VideoPreviewDialog({
    required this.videoUrl,
    required this.title,
    required this.onDownloadRequested,
  });

  @override
  State<_VideoPreviewDialog> createState() => _VideoPreviewDialogState();
}

class _VideoPreviewDialogState extends State<_VideoPreviewDialog> {
  late VideoPlayerController _controller;
  bool _isInitialized = false;
  bool _hasError = false;

  @override
  void initState() {
    super.initState();
    _controller = VideoPlayerController.networkUrl(Uri.parse(widget.videoUrl))
      ..initialize().then((_) {
        if (mounted) {
          setState(() {
            _isInitialized = true;
          });
          _controller.play();
        }
      }).catchError((error) {
        if (mounted) {
          setState(() {
            _hasError = true;
          });
        }
      });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.black87,
      insetPadding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            title: Text(widget.title, style: const TextStyle(fontSize: 16)),
            leading: IconButton(
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
            actions: [
              IconButton(
                icon: const Icon(Icons.download),
                tooltip: 'Download',
                onPressed: () {
                  Navigator.of(context).pop();
                  widget.onDownloadRequested();
                },
              )
            ],
          ),
          if (_hasError)
            Container(
              padding: const EdgeInsets.all(32),
              child: const Text('Failed to load video stream', style: TextStyle(color: Colors.redAccent)),
            )
          else if (!_isInitialized)
            Container(
              height: 200,
              alignment: Alignment.center,
              child: const CircularProgressIndicator(),
            )
          else
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AspectRatio(
                    aspectRatio: _controller.value.aspectRatio,
                    child: Stack(
                      alignment: Alignment.bottomCenter,
                      children: [
                        VideoPlayer(_controller),
                        Center(
                          child: IconButton(
                            iconSize: 48,
                            icon: Icon(
                              _controller.value.isPlaying ? Icons.pause_circle : Icons.play_circle,
                              color: Colors.white70,
                            ),
                            onPressed: () {
                              setState(() {
                                _controller.value.isPlaying ? _controller.pause() : _controller.play();
                              });
                            },
                          ),
                        ),
                        VideoProgressIndicator(_controller, allowScrubbing: true),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}
