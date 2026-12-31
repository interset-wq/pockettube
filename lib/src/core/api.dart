import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// Error returned by the local ytdlp_core service.
class ApiException implements Exception {
  ApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num) return value.round();
  if (value is String) return int.tryParse(value);
  return null;
}

double? _asDouble(dynamic value) {
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value);
  return null;
}

String _asString(dynamic value, [String fallback = '']) {
  if (value == null) return fallback;
  return value.toString();
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _asMapList(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList(growable: false);
}

class MediaFormat {
  const MediaFormat({
    required this.formatId,
    required this.kind,
    required this.ext,
    required this.label,
    required this.detail,
    required this.sizeBytes,
    required this.height,
    required this.fps,
    required this.vcodec,
    required this.requiresMerge,
  });

  factory MediaFormat.fromJson(Map<String, dynamic> json) {
    return MediaFormat(
      formatId: _asString(json['format_id']),
      kind: _asString(json['kind'], 'video'),
      ext: _asString(json['ext']),
      label: _asString(json['label'], 'Format'),
      detail: _asString(json['detail']),
      sizeBytes: _asInt(json['size_bytes']),
      height: _asInt(json['height']),
      fps: _asDouble(json['fps']),
      vcodec: _asString(json['vcodec']),
      requiresMerge: json['requires_merge'] == true,
    );
  }

  final String formatId;
  final String kind;
  final String ext;
  final String label;
  final String detail;
  final int? sizeBytes;
  final int? height;
  final double? fps;
  final String vcodec;
  final bool requiresMerge;

  bool get isAudio => kind == 'audio';
}

class MediaInfo {
  const MediaInfo({
    required this.title,
    required this.uploader,
    required this.duration,
    required this.thumbnail,
    required this.webpageUrl,
    required this.extractor,
    required this.formats,
    required this.mergeOnlyFormats,
    required this.bestFormatId,
  });

  factory MediaInfo.fromJson(Map<String, dynamic> json) {
    return MediaInfo(
      title: _asString(json['title'], 'Untitled'),
      uploader: _asString(json['uploader']),
      duration: _asInt(json['duration']),
      thumbnail: json['thumbnail'] == null
          ? null
          : _asString(json['thumbnail']),
      webpageUrl: _asString(json['webpage_url']),
      extractor: _asString(json['extractor']),
      formats: _asMapList(json['formats'])
          .map(MediaFormat.fromJson)
          .toList(growable: false),
      mergeOnlyFormats: _asInt(json['merge_only_formats']) ?? 0,
      bestFormatId: json['best_format_id'] == null
          ? null
          : _asString(json['best_format_id']),
    );
  }

  final String title;
  final String uploader;
  final int? duration;
  final String? thumbnail;
  final String webpageUrl;
  final String extractor;
  final List<MediaFormat> formats;
  final int mergeOnlyFormats;
  final String? bestFormatId;

  List<MediaFormat> get videoFormats =>
      formats.where((format) => format.kind == 'video').toList(growable: false);

  List<MediaFormat> get audioFormats =>
      formats.where((format) => format.kind == 'audio').toList(growable: false);
}

class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.state,
    required this.url,
    required this.formatId,
    required this.title,
    required this.thumbnail,
    required this.kind,
    required this.progress,
    required this.downloadedBytes,
    required this.totalBytes,
    required this.speed,
    required this.eta,
    required this.filename,
    required this.fileId,
    required this.error,
    required this.createdAt,
    required this.updatedAt,
  });

  factory DownloadJob.fromJson(Map<String, dynamic> json) {
    return DownloadJob(
      id: _asString(json['id']),
      state: _asString(json['state'], 'queued'),
      url: _asString(json['url']),
      formatId: json['format_id'] == null ? null : _asString(json['format_id']),
      title: _asString(json['title']),
      thumbnail: json['thumbnail'] == null
          ? null
          : _asString(json['thumbnail']),
      kind: json['kind'] == null ? null : _asString(json['kind']),
      progress: _asDouble(json['progress']),
      downloadedBytes: _asInt(json['downloaded_bytes']) ?? 0,
      totalBytes: _asInt(json['total_bytes']),
      speed: _asDouble(json['speed']),
      eta: _asDouble(json['eta']),
      filename: json['filename'] == null ? null : _asString(json['filename']),
      fileId: json['file_id'] == null ? null : _asString(json['file_id']),
      error: json['error'] == null ? null : _asString(json['error']),
      createdAt: _asInt(json['created_at']) ?? 0,
      updatedAt: _asInt(json['updated_at']) ?? 0,
    );
  }

  static const Set<String> activeStates = {
    'queued',
    'extracting',
    'downloading',
    'processing',
  };

  final String id;
  final String state;
  final String url;
  final String? formatId;
  final String title;
  final String? thumbnail;
  final String? kind;
  final double? progress;
  final int downloadedBytes;
  final int? totalBytes;
  final double? speed;
  final double? eta;
  final String? filename;
  final String? fileId;
  final String? error;
  final int createdAt;
  final int updatedAt;

  bool get isActive => activeStates.contains(state);
  bool get isFinished => state == 'finished';
  bool get isCancelled => state == 'cancelled';
  bool get isInterrupted => state == 'interrupted';
  bool get isFailed => state == 'error' || state == 'interrupted';
  bool get isAudio => kind == 'audio';
}

class MediaFile {
  const MediaFile({
    required this.id,
    required this.name,
    required this.size,
    required this.ext,
    required this.mime,
    required this.title,
    required this.uploader,
    required this.sourceUrl,
    required this.formatId,
    required this.formatLabel,
    required this.kind,
    required this.duration,
    required this.createdAt,
  });

  factory MediaFile.fromJson(Map<String, dynamic> json) {
    return MediaFile(
      id: _asString(json['id']),
      name: _asString(json['name']),
      size: _asInt(json['size']) ?? 0,
      ext: _asString(json['ext']),
      mime: _asString(json['mime'], 'application/octet-stream'),
      title: _asString(json['title'], 'Untitled'),
      uploader: _asString(json['uploader']),
      sourceUrl: _asString(json['source_url']),
      formatId: _asString(json['format_id']),
      formatLabel: _asString(json['format_label']),
      kind: _asString(json['kind'], 'video'),
      duration: _asInt(json['duration']),
      createdAt: _asInt(json['created_at']) ?? 0,
    );
  }

  final String id;
  final String name;
  final int size;
  final String ext;
  final String mime;
  final String title;
  final String uploader;
  final String sourceUrl;
  final String formatId;
  final String formatLabel;
  final String kind;
  final int? duration;
  final int createdAt;

  bool get isAudio => kind == 'audio';
}

class CoreHealth {
  const CoreHealth({
    required this.status,
    required this.version,
    required this.python,
    required this.ytDlp,
    required this.files,
    required this.cookies,
    required this.cookiesBytes,
    required this.ffmpeg,
  });

  factory CoreHealth.fromJson(Map<String, dynamic> json) {
    return CoreHealth(
      status: _asString(json['status']),
      version: _asString(json['version']),
      python: _asString(json['python']),
      ytDlp: _asString(json['yt_dlp']),
      files: _asInt(json['files']) ?? 0,
      cookies: json['cookies'] == true,
      cookiesBytes: _asInt(json['cookies_bytes']) ?? 0,
      ffmpeg: json['ffmpeg'] == true,
    );
  }

  final String status;
  final String version;
  final String python;
  final String ytDlp;
  final int files;
  final bool cookies;
  final int cookiesBytes;
  final bool ffmpeg;
}

class CookiesStatus {
  const CookiesStatus({
    required this.present,
    required this.bytes,
    required this.modifiedAt,
  });

  factory CookiesStatus.fromJson(Map<String, dynamic> json) {
    return CookiesStatus(
      present: json['present'] == true,
      bytes: _asInt(json['bytes']) ?? 0,
      modifiedAt: _asInt(json['modified_at']) ?? 0,
    );
  }

  final bool present;
  final int bytes;
  final int modifiedAt;
}

/// HTTP client for the loopback ytdlp_core service started by the bridge.
class YtdlpApi {
  YtdlpApi({required this.port, required this.token});

  final int port;
  final String token;
  final HttpClient _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 20);

  Uri _uri(String path) => Uri.parse('http://127.0.0.1:$port$path');

  Future<Map<String, dynamic>> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Duration timeout = const Duration(seconds: 30),
    bool authenticated = true,
  }) async {
    final request = await _client
        .openUrl(method, _uri(path))
        .timeout(const Duration(seconds: 10));
    if (authenticated) {
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    }
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    if (body != null) {
      final encoded = utf8.encode(jsonEncode(body));
      request.headers.contentType = ContentType.json;
      // The local Python server reads Content-Length rather than chunked bodies.
      request.contentLength = encoded.length;
      request.add(encoded);
    }
    final response = await request.close().timeout(timeout);
    final text = await utf8.decoder.bind(response).join().timeout(timeout);
    Map<String, dynamic> data;
    try {
      data = text.isEmpty
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(text) as Map);
    } catch (_) {
      throw ApiException(
        response.statusCode,
        'The local service returned an unexpected response.',
      );
    }
    if (response.statusCode >= 400) {
      throw ApiException(
        response.statusCode,
        _asString(data['error'], 'Request failed (${response.statusCode})'),
      );
    }
    return data;
  }

  Future<CoreHealth> health() async {
    final data = await _request(
      'GET',
      '/health',
      authenticated: false,
      // First launch on a cold or emulated device can spend >60 s unpacking
      // the Python runtime and importing yt-dlp before the server answers.
      timeout: const Duration(seconds: 180),
    );
    return CoreHealth.fromJson(data);
  }

  Future<MediaInfo> analyze(String url) async {
    final data = await _request(
      'POST',
      '/api/v1/info',
      body: {'url': url},
      timeout: const Duration(seconds: 150),
    );
    return MediaInfo.fromJson(data);
  }

  Future<DownloadJob> startDownload({
    required String url,
    String? formatId,
  }) async {
    final data = await _request(
      'POST',
      '/api/v1/download',
      body: {'url': url, 'format_id': ?formatId},
    );
    return DownloadJob.fromJson(_asMap(data['job']));
  }

  Future<List<DownloadJob>> jobs() async {
    final data = await _request('GET', '/api/v1/jobs');
    return _asMapList(data['jobs'])
        .map(DownloadJob.fromJson)
        .toList(growable: false);
  }

  Future<void> cancelJob(String id) async {
    await _request('POST', '/api/v1/jobs/$id/cancel');
  }

  Future<List<MediaFile>> files() async {
    final data = await _request('GET', '/api/v1/files');
    return _asMapList(data['files'])
        .map(MediaFile.fromJson)
        .toList(growable: false);
  }

  Future<void> deleteFile(String id) async {
    await _request('DELETE', '/api/v1/files/$id');
  }

  Future<CookiesStatus> cookies() async {
    final data = await _request('GET', '/api/v1/cookies');
    return CookiesStatus.fromJson(data);
  }

  Future<bool> deleteCookies() async {
    final data = await _request('DELETE', '/api/v1/cookies');
    return data['deleted'] == true;
  }

  void close() {
    _client.close(force: true);
  }
}
