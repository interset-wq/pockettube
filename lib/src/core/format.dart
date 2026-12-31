// Small pure-Dart formatting helpers shared by the UI and unit tests.

String _two(int value) => value.toString().padLeft(2, '0');

String formatBytes(num? bytes) {
  if (bytes == null || bytes <= 0) return '0 B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  if (index == 0) return '${value.round()} B';
  final digits = value >= 100 ? 0 : 1;
  return '${value.toStringAsFixed(digits)} ${units[index]}';
}

String formatSpeed(num? bytesPerSecond) {
  if (bytesPerSecond == null || bytesPerSecond <= 0) return '';
  return '${formatBytes(bytesPerSecond)}/s';
}

/// Formats seconds as `m:ss` or `h:mm:ss`.
String formatClock(num? seconds) {
  if (seconds == null || seconds < 0) return '';
  final total = seconds.round();
  final hours = total ~/ 3600;
  final minutes = (total % 3600) ~/ 60;
  final secs = total % 60;
  if (hours > 0) return '$hours:${_two(minutes)}:${_two(secs)}';
  return '$minutes:${_two(secs)}';
}

String formatEta(num? seconds) {
  if (seconds == null || seconds < 0) return '';
  if (seconds < 60) return '${seconds.round()}s left';
  return '${formatClock(seconds)} left';
}

String relativeTime(int epochSeconds, {DateTime? now}) {
  if (epochSeconds <= 0) return '';
  final moment = DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000);
  final current = now ?? DateTime.now();
  final diff = current.difference(moment);
  if (diff.inSeconds < 60) return 'just now';
  if (diff.inMinutes < 60) return '${diff.inMinutes}m ago';
  if (diff.inHours < 24) return '${diff.inHours}h ago';
  if (diff.inDays < 7) return '${diff.inDays}d ago';
  return '${moment.year}-${_two(moment.month)}-${_two(moment.day)}';
}
