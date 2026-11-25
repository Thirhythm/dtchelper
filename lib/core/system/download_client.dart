import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// 下载取消异常。
class DownloadCanceledException implements Exception {
  const DownloadCanceledException();
  @override
  String toString() => '下载已取消';
}

/// 基于 dart:io HttpClient 的下载器，支持进度回调、取消与文本请求。
class DownloadClient {
  const DownloadClient();

  static const String _userAgent = 'DTC-Helper/0.1 (Windows)';

  HttpClient _createClient() {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 30)
      ..userAgent = _userAgent;
    return client;
  }

  /// 获取文本内容（自动跟随重定向、去除 BOM）。
  Future<String> getString(
    String url, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final client = _createClient();
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(timeout);
      final bytes = await response.fold<BytesBuilder>(
        BytesBuilder(copy: false),
        (builder, chunk) {
          builder.add(chunk);
          return builder;
        },
      ).timeout(const Duration(minutes: 8));
      if (response.statusCode >= 400) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }
      var text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
        text = text.substring(1);
      }
      return text;
    } finally {
      client.close(force: true);
    }
  }

  /// 判断远程文件是否存在（HEAD 请求，跟随重定向）。
  Future<bool> exists(
    String url, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final client = _createClient();
    try {
      final request = await client.headUrl(Uri.parse(url)).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(timeout);
      final code = response.statusCode;
      await response.drain<void>();
      return code >= 200 && code < 400;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// 下载文件到 [destination]，先写入 .part 再重命名。
  Future<File> download(
    String url,
    File destination, {
    void Function(int received, int? total)? onProgress,
    bool Function()? isCanceled,
    Duration timeout = const Duration(minutes: 30),
  }) async {
    await destination.parent.create(recursive: true);
    final part = File('${destination.path}.part');
    if (await part.exists()) {
      await part.delete();
    }

    final client = _createClient();
    IOSink? sink;
    try {
      final request = await client.getUrl(Uri.parse(url)).timeout(timeout);
      request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      final response = await request.close().timeout(timeout);
      if (response.statusCode >= 400) {
        throw HttpException('下载失败 HTTP ${response.statusCode}', uri: Uri.parse(url));
      }

      final total = response.contentLength > 0 ? response.contentLength : null;
      sink = part.openWrite();
      var received = 0;
      await for (final chunk in response.timeout(timeout)) {
        if (isCanceled?.call() ?? false) {
          throw const DownloadCanceledException();
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
      await sink.close();
      sink = null;

      if (await destination.exists()) {
        await destination.delete();
      }
      await part.rename(destination.path);
      return destination;
    } catch (error) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (await part.exists()) {
          await part.delete();
        }
      } catch (_) {}
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  /// 依据文件名推断本地缓存路径。
  static File defaultDestination(String url, String directoryPath) {
    var name = Uri.tryParse(url)?.pathSegments.isNotEmpty == true
        ? Uri.parse(url).pathSegments.last
        : 'download.bin';
    if (name.isEmpty) name = 'download.bin';
    return File(p.join(directoryPath, name));
  }
}
