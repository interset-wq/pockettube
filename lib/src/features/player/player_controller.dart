import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/native_channel.dart';

/// Snapshot of the native ExoPlayer state.
class PlayerStatus {
  const PlayerStatus({
    required this.active,
    required this.isPlaying,
    required this.playWhenReady,
    required this.buffering,
    required this.ended,
    required this.idle,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.videoWidth,
    required this.videoHeight,
    required this.error,
  });

  static const empty = PlayerStatus(
    active: false,
    isPlaying: false,
    playWhenReady: false,
    buffering: false,
    ended: false,
    idle: true,
    position: Duration.zero,
    duration: Duration.zero,
    buffered: Duration.zero,
    videoWidth: 0,
    videoHeight: 0,
    error: null,
  );

  factory PlayerStatus.fromMap(Map<String, dynamic>? map) {
    if (map == null) return empty;
    int asInt(String key) {
      final value = map[key];
      if (value is num) return value.round();
      if (value is String) return int.tryParse(value) ?? 0;
      return 0;
    }

    int asMs(String key) => asInt(key).clamp(0, 1 << 53).toInt();

    final errorValue = map['error'];
    return PlayerStatus(
      active: map['active'] == true,
      isPlaying: map['isPlaying'] == true,
      playWhenReady: map['playWhenReady'] == true,
      buffering: map['buffering'] == true,
      ended: map['ended'] == true,
      idle: map['idle'] == true,
      position: Duration(milliseconds: asMs('positionMs')),
      duration: Duration(milliseconds: asMs('durationMs')),
      buffered: Duration(milliseconds: asMs('bufferedMs')),
      videoWidth: asInt('videoWidth').clamp(0, 1 << 20).toInt(),
      videoHeight: asInt('videoHeight').clamp(0, 1 << 20).toInt(),
      error: errorValue is String && errorValue.isNotEmpty ? errorValue : null,
    );
  }

  final bool active;
  final bool isPlaying;
  final bool playWhenReady;
  final bool buffering;
  final bool ended;
  final bool idle;
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final int videoWidth;
  final int videoHeight;
  final String? error;

  bool get hasVideo => videoWidth > 0 && videoHeight > 0;

  double? get aspectRatio => hasVideo ? videoWidth / videoHeight : null;

  bool get showBuffering => active && buffering && playWhenReady && !ended;
}

/// Dart side of the native Playback bridge.
class PlayerController extends ChangeNotifier {
  PlayerController({MethodChannel? channel})
    : _channel = channel ?? nativeChannel;

  final MethodChannel _channel;
  Timer? _timer;
  bool _polling = false;
  bool _disposed = false;
  bool _opening = false;
  String? _openError;
  String? _name;
  bool _autoplay = true;
  bool _video = true;
  int? _textureId;
  PlayerStatus _status = PlayerStatus.empty;

  PlayerStatus get status => _status;
  int? get textureId => _textureId;
  bool get opening => _opening;
  String? get error => _openError ?? _status.error;

  Future<void> open({
    required String name,
    bool autoplay = true,
    bool video = true,
  }) async {
    _name = name;
    _autoplay = autoplay;
    _video = video;
    _opening = true;
    _openError = null;
    _textureId = null;
    _status = PlayerStatus.empty;
    _safeNotify();
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'playerOpen',
        {'name': name, 'autoplay': autoplay, 'video': video},
      );
      if (_disposed) {
        await _closeNative();
        return;
      }
      _textureId = (result?['textureId'] as num?)?.toInt();
      _opening = false;
      _timer?.cancel();
      _timer = Timer.periodic(
        const Duration(milliseconds: 200),
        (_) => unawaited(_poll()),
      );
      _safeNotify();
      unawaited(_poll());
    } on PlatformException catch (error) {
      if (_disposed) return;
      _opening = false;
      _openError = error.message ?? 'Could not open this file.';
      _safeNotify();
    } on MissingPluginException {
      if (_disposed) return;
      _opening = false;
      _openError = 'In-app playback is only available on Android.';
      _safeNotify();
    } catch (error) {
      if (_disposed) return;
      _opening = false;
      _openError = 'Could not open this file: $error';
      _safeNotify();
    }
  }

  Future<void> retry() async {
    final name = _name;
    if (name == null) return;
    await open(name: name, autoplay: _autoplay, video: _video);
  }

  Future<void> _poll() async {
    if (_disposed || _polling) return;
    _polling = true;
    try {
      final map = await _channel.invokeMapMethod<String, dynamic>(
        'playerState',
      );
      if (_disposed) return;
      _status = PlayerStatus.fromMap(map);
      _safeNotify();
    } on MissingPluginException {
      // The screen shows the open error already; polling can stop.
    } catch (_) {
      // Ignore transient channel errors while the route is closing.
    } finally {
      _polling = false;
    }
  }

  Future<void> togglePlay() async {
    if (_opening || error != null) return;
    if (_status.ended) {
      await seek(Duration.zero);
      await play();
      return;
    }
    if (_status.isPlaying || _status.playWhenReady) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() => _invokeControl('playerPlay');

  Future<void> pause() => _invokeControl('playerPause');

  Future<void> seek(Duration position) async {
    try {
      await _channel.invokeMethod('playerSeek', {
        'positionMs': position.inMilliseconds,
      });
    } catch (_) {}
  }

  Future<void> _invokeControl(String method) async {
    try {
      await _channel.invokeMethod(method);
    } catch (_) {}
  }

  Future<void> _closeNative() async {
    try {
      await _channel.invokeMethod('playerClose');
    } catch (_) {}
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    unawaited(_closeNative());
    super.dispose();
  }
}
