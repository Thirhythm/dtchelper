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

/// 可直接展示给用户的下载错误（网络、代理、证书等）。
class DownloadException implements Exception {
  const DownloadException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Windows 系统代理（Internet 选项）设置。
class SystemProxy {
  const SystemProxy({
    this.enabled = false,
    this.servers = const {},
    this.bypass = const [],
  });

  static const SystemProxy direct = SystemProxy();

  final bool enabled;

  /// 按协议区分的代理地址（如 http / https），值为 host:port。
  final Map<String, String> servers;

  /// 代理例外列表，支持 `<local>`、`*` 通配。
  final List<String> bypass;

  /// 用于错误提示的代理地址。
  String get label =>
      servers.entries.map((e) => '${e.key}=${e.value}').join('; ');

  /// 读取当前用户的系统代理配置；读取失败按直连处理。
  static Future<SystemProxy> load() async {
    if (!Platform.isWindows) return direct;
    try {
      final result = await Process.run('reg', [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]);
      if (result.exitCode != 0) return direct;
      final values = _parseRegistry('${result.stdout}');
      if (!_isEnabled(values['ProxyEnable'])) return direct;
      final raw = values['ProxyServer'] ?? '';
      if (raw.isEmpty) return direct;
      return SystemProxy(
        enabled: true,
        servers: _parseServers(raw),
        bypass: (values['ProxyOverride'] ?? '')
            .split(';')
            .map((item) => item.trim())
            .where((item) => item.isNotEmpty)
            .toList(),
      );
    } catch (_) {
      return direct;
    }
  }

  /// 供 [HttpClient.findProxy] 使用。
  String findProxy(Uri url) {
    if (!enabled || _isBypassed(url.host)) return 'DIRECT';
    final server = servers[url.scheme] ?? servers['http'] ?? servers['https'];
    if (server == null || server.isEmpty) return 'DIRECT';
    return 'PROXY $server';
  }

  static bool _isEnabled(String? value) {
    if (value == null) return false;
    final text = value.trim().toLowerCase();
    return text == '0x1' || text == '1';
  }

  static Map<String, String> _parseRegistry(String output) {
    final values = <String, String>{};
    for (final line in const LineSplitter().convert(output)) {
      final match = RegExp(r'^\s{4}(\S+)\s+REG_\w+\s+(.*)$').firstMatch(line);
      if (match != null) values[match.group(1)!] = match.group(2)!.trim();
    }
    return values;
  }

  static Map<String, String> _parseServers(String raw) {
    final servers = <String, String>{};
    for (final part in raw.split(';')) {
      final item = part.trim();
      if (item.isEmpty) continue;
      final index = item.indexOf('=');
      if (index > 0) {
        servers[item.substring(0, index).toLowerCase()] =
            item.substring(index + 1);
      } else {
        servers['http'] = item;
      }
    }
    return servers;
  }

  bool _isBypassed(String host) {
    if (host.isEmpty) return true;
    final lower = host.toLowerCase();
    for (final entry in bypass) {
      final pattern = entry.toLowerCase();
      if (pattern == '<local>') {
        if (!lower.contains('.')) return true;
        continue;
      }
      if (pattern == '*') return true;
      if (_matchWildcard(pattern, lower)) return true;
    }
    return false;
  }

  static bool _matchWildcard(String pattern, String host) {
    final buffer = StringBuffer('^');
    for (final rune in pattern.runes) {
      final char = String.fromCharCode(rune);
      buffer.write(char == '*' ? '.*' : RegExp.escape(char));
    }
    buffer.write(r'$');
    return RegExp(buffer.toString()).hasMatch(host);
  }
}

class _Session {
  _Session(this.client, this.response);

  final HttpClient client;
  final HttpClientResponse response;

  void close() => client.close(force: true);
}

/// 基于 dart:io HttpClient 的下载器，支持进度回调、取消与文本请求。
///
/// 会跟随 Windows 系统代理；握手失败时自动重试一次，并把证书类错误
/// 转换为可直接展示给用户的提示。
class DownloadClient {
  const DownloadClient();

  static const String _userAgent = 'DTC-Helper/0.1 (Windows)';
  static const Duration _proxyCacheTtl = Duration(seconds: 30);

  static SystemProxy? _cachedProxy;
  static DateTime? _cachedProxyAt;

  static Future<SystemProxy> _systemProxy() async {
    final cached = _cachedProxy;
    final cachedAt = _cachedProxyAt;
    if (cached != null &&
        cachedAt != null &&
        DateTime.now().difference(cachedAt) < _proxyCacheTtl) {
      return cached;
    }
    final proxy = await SystemProxy.load();
    _cachedProxy = proxy;
    _cachedProxyAt = DateTime.now();
    return proxy;
  }

  Future<HttpClient> _createClient(SystemProxy proxy) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 30)
      ..idleTimeout = const Duration(seconds: 30)
      ..userAgent = _userAgent;
    if (proxy.enabled) {
      client.findProxy = proxy.findProxy;
    }
    return client;
  }

  /// 建立连接（自动跟随重定向）；证书握手失败时重试一次。
  Future<_Session> _open(
    String url, {
    bool head = false,
    required Duration timeout,
  }) async {
    final uri = Uri.parse(url);
    Object? lastHandshakeError;
    for (var attempt = 0; attempt < 2; attempt++) {
      final proxy = await _systemProxy();
      final client = await _createClient(proxy);
      try {
        final request = head
            ? await client.headUrl(uri).timeout(timeout)
            : await client.getUrl(uri).timeout(timeout);
        request.headers.set(HttpHeaders.userAgentHeader, _userAgent);
        final response = await request.close().timeout(timeout);
        return _Session(client, response);
      } on HandshakeException catch (error) {
        client.close(force: true);
        lastHandshakeError = error;
      } on SocketException catch (error) {
        client.close(force: true);
        if (proxy.enabled) {
          throw DownloadException(
            '无法通过系统代理 ${proxy.label} 访问 ${uri.host}：'
            '${error.osError?.message ?? error.message}。'
            '请确认代理正在运行，或关闭系统代理后重试',
          );
        }
        rethrow;
      } catch (_) {
        client.close(force: true);
        rethrow;
      }
      if (attempt == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    final detail =
        lastHandshakeError is HandshakeException
            ? (lastHandshakeError.osError?.message ?? '无法验证证书链')
            : '无法验证证书链';
    throw DownloadException(
      '与 ${uri.host} 建立 HTTPS 连接时证书校验失败（$detail）。'
      '常见原因是代理、VPN 或安全软件扫描 HTTPS，请关闭后重试；也请确认系统时间准确',
    );
  }

  /// 获取文本内容（自动跟随重定向、去除 BOM）。
  Future<String> getString(
    String url, {
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final session = await _open(url, timeout: timeout);
    try {
      final response = session.response;
      final bytes = await response
          .fold<BytesBuilder>(BytesBuilder(copy: false), (builder, chunk) {
            builder.add(chunk);
            return builder;
          })
          .timeout(const Duration(minutes: 8));
      if (response.statusCode >= 400) {
        throw HttpException('HTTP ${response.statusCode}', uri: Uri.parse(url));
      }
      var text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      if (text.isNotEmpty && text.codeUnitAt(0) == 0xFEFF) {
        text = text.substring(1);
      }
      return text;
    } finally {
      session.close();
    }
  }

  /// 判断远程文件是否存在（HEAD 请求，跟随重定向）。
  Future<bool> exists(
    String url, {
    Duration timeout = const Duration(seconds: 20),
  }) async {
    _Session? session;
    try {
      session = await _open(url, head: true, timeout: timeout);
      final code = session.response.statusCode;
      await session.response.drain<void>();
      return code >= 200 && code < 400;
    } catch (_) {
      return false;
    } finally {
      session?.close();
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

    _Session? session;
    IOSink? sink;
    try {
      session = await _open(url, timeout: timeout);
      final response = session.response;
      if (response.statusCode >= 400) {
        throw HttpException(
          '下载失败 HTTP ${response.statusCode}',
          uri: Uri.parse(url),
        );
      }
      if (await part.exists()) {
        await part.delete();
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
      session?.close();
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
