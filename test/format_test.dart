import 'package:flutter_test/flutter_test.dart';
import 'package:pockettube/src/core/format.dart';

void main() {
  test('formatBytes scales units', () {
    expect(formatBytes(null), '0 B');
    expect(formatBytes(0), '0 B');
    expect(formatBytes(999), '999 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(12.3 * 1024 * 1024), '12.3 MB');
    expect(formatBytes(150 * 1024 * 1024), '150 MB');
    expect(formatBytes(2 * 1024 * 1024 * 1024), '2.0 GB');
  });

  test('formatSpeed returns empty for unknown or zero speed', () {
    expect(formatSpeed(null), '');
    expect(formatSpeed(0), '');
    expect(formatSpeed(1024), '1.0 KB/s');
  });

  test('formatClock formats durations', () {
    expect(formatClock(null), '');
    expect(formatClock(0), '0:00');
    expect(formatClock(174), '2:54');
    expect(formatClock(3661), '1:01:01');
  });

  test('formatEta switches at one minute', () {
    expect(formatEta(null), '');
    expect(formatEta(42), '42s left');
    expect(formatEta(90), '1:30 left');
  });

  test('relativeTime renders recent and old timestamps', () {
    final now = DateTime(2026, 12, 29, 12, 0, 0);
    int epoch(DateTime moment) => moment.millisecondsSinceEpoch ~/ 1000;
    expect(
      relativeTime(epoch(now.subtract(const Duration(seconds: 20))), now: now),
      'just now',
    );
    expect(
      relativeTime(epoch(now.subtract(const Duration(minutes: 5))), now: now),
      '5m ago',
    );
    expect(
      relativeTime(epoch(now.subtract(const Duration(hours: 3))), now: now),
      '3h ago',
    );
    expect(
      relativeTime(epoch(now.subtract(const Duration(days: 2))), now: now),
      '2d ago',
    );
    expect(relativeTime(epoch(DateTime(2026, 1, 5)), now: now), '2026-01-05');
    expect(relativeTime(0, now: now), '');
  });
}
