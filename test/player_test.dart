import 'package:flutter_test/flutter_test.dart';
import 'package:pockettube/src/features/player/player_controller.dart';

void main() {
  test('PlayerStatus parses native state and computes video helpers', () {
    final status = PlayerStatus.fromMap({
      'active': true,
      'isPlaying': true,
      'playWhenReady': true,
      'buffering': false,
      'ended': false,
      'idle': false,
      'positionMs': 12500,
      'durationMs': 60000,
      'bufferedMs': 30000,
      'videoWidth': 1920,
      'videoHeight': 1080,
      'error': null,
    });
    expect(status.active, isTrue);
    expect(status.isPlaying, isTrue);
    expect(status.position, const Duration(milliseconds: 12500));
    expect(status.duration, const Duration(seconds: 60));
    expect(status.hasVideo, isTrue);
    expect(status.aspectRatio, closeTo(16 / 9, 0.001));
    expect(status.error, isNull);
  });

  test('PlayerStatus tolerates missing fields and reports errors', () {
    final empty = PlayerStatus.fromMap(null);
    expect(empty.active, isFalse);
    expect(empty.idle, isTrue);
    expect(empty.hasVideo, isFalse);

    final failed = PlayerStatus.fromMap({
      'active': true,
      'buffering': true,
      'playWhenReady': true,
      'ended': false,
      'idle': false,
      'isPlaying': false,
      'positionMs': -5,
      'durationMs': -1,
      'videoWidth': 0,
      'videoHeight': 0,
      'error': 'decoder failed',
    });
    expect(failed.position, Duration.zero);
    expect(failed.duration, Duration.zero);
    expect(failed.showBuffering, isTrue);
    expect(failed.error, 'decoder failed');
  });
}
