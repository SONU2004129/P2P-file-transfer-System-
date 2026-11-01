import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:file_picker/file_picker.dart';

class TransferService {
  
  /// Sends the picked files to the target desktop peer.
  /// targetHost looks like "192.168.x.x:PORT"
  Future<String?> sendFiles(String targetIp, int targetPort, List<PlatformFile> files) async {
    final uri = Uri.parse('http://$targetIp:$targetPort/upload');
    
    try {
      var request = http.MultipartRequest('POST', uri);
      
      for (var file in files) {
        if (file.path != null) {
          request.files.add(
            await http.MultipartFile.fromPath(
              'files', 
              file.path!,
              filename: file.name
            ),
          );
        }
      }

      var response = await request.send();
      
      if (response.statusCode == 200 || response.statusCode == 201) {
        return null;
      } else {
        String respBody = await response.stream.bytesToString();
        return 'Server Error ${response.statusCode}: $respBody';
      }
    } catch (e) {
      return 'Network Exception: $e';
    }
  }

  /// Recursively scans a directory and sends all files while preserving the folder structure.
  /// Returns null on success, or an error message string on failure.
  Future<String?> sendFolder(String targetIp, int targetPort, String directoryPath) async {
    try {
      final dir = Directory(directoryPath);
      if (!await dir.exists()) {
        return 'Directory does not exist or permission denied: $directoryPath';
      }
      
      List<PlatformFile> platformFiles = [];
      final dirName = directoryPath.split(Platform.pathSeparator).last;
      
      await for (var entity in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          // Calculate relative path
          String relativePath = entity.path.substring(directoryPath.length);
          if (relativePath.startsWith(Platform.pathSeparator)) {
            relativePath = relativePath.substring(1);
          }
          // Normalize slashes for HTTP
          relativePath = relativePath.replaceAll('\\', '/');
          
          platformFiles.add(PlatformFile(
            name: '$dirName/$relativePath',
            path: entity.path,
            size: await entity.length(),
          ));
        }
      }
      
      if (platformFiles.isEmpty) {
        return 'Selected folder is empty.';
      }
      
      String? sendError = await sendFiles(targetIp, targetPort, platformFiles);
      return sendError;
    } catch (e) {
      return 'Error scanning folder: $e';
    }
  }
}
