import 'package:flutter_test/flutter_test.dart';
import 'package:pockettube/src/core/api.dart';

void main() {
  test('MediaInfo parses formats and splits video/audio', () {
    final info = MediaInfo.fromJson({
      'id': 'demo',
      'title': 'Demo clip',
      'uploader': 'Tester',
      'duration': 174.2,
      'thumbnail': 'https://example.invalid/thumb.jpg',
      'webpage_url': 'https://example.invalid/watch',
      'extractor': 'AcFunVideo',
      'merge_only_formats': 3,
      'best_format_id': '2',
      'formats': [
        {
          'format_id': '2',
          'kind': 'video',
          'ext': 'mp4',
          'label': '1280p',
          'detail': 'MP4 · ~45.5 MB · merges audio',
          'size_bytes': 47754768,
          'height': 1280,
          'fps': 29.99,
          'vcodec': 'avc1.640028',
          'requires_merge': true,
        },
        {
          'format_id': '30280',
          'kind': 'audio',
          'ext': 'm4a',
          'label': '192 kbps',
          'detail': 'M4A · AAC · 4.2 MB',
          'size_bytes': 4404019,
        },
      ],
    });
    expect(info.title, 'Demo clip');
    expect(info.duration, 174);
    expect(info.mergeOnlyFormats, 3);
    expect(info.bestFormatId, '2');
    expect(info.videoFormats.single.formatId, '2');
    expect(info.videoFormats.single.height, 1280);
    expect(info.videoFormats.single.requiresMerge, isTrue);
    expect(info.audioFormats.single.isAudio, isTrue);
    expect(info.audioFormats.single.label, '192 kbps');
  });

  test('DownloadJob exposes state helpers and tolerates missing fields', () {
    final active = DownloadJob.fromJson({
      'id': 'job1',
      'state': 'downloading',
      'url': 'https://example.invalid/watch',
      'progress': 0.5,
      'downloaded_bytes': 50,
      'total_bytes': 100,
      'speed': 2048.5,
      'eta': 12.0,
    });
    expect(active.isActive, isTrue);
    expect(active.isFinished, isFalse);
    expect(active.isFailed, isFalse);
    expect(active.progress, 0.5);
    expect(active.totalBytes, 100);

    final finished = DownloadJob.fromJson({
      'id': 'job2',
      'state': 'finished',
      'format_id': '18',
      'title': 'Demo clip',
      'kind': 'video',
      'progress': 1.0,
      'file_id': 'abc',
      'filename': 'Demo clip [demo].mp4',
    });
    expect(finished.isActive, isFalse);
    expect(finished.isFinished, isTrue);
    expect(finished.title, 'Demo clip');
    expect(finished.fileId, 'abc');

    final failed = DownloadJob.fromJson({
      'id': 'job3',
      'state': 'error',
      'error': 'boom',
    });
    expect(failed.isFailed, isTrue);
    expect(failed.error, 'boom');
  });

  test('MediaFile and CoreHealth parse service payloads', () {
    final file = MediaFile.fromJson({
      'id': 'f1',
      'name': 'Demo clip [demo].mp4',
      'size': 12947270,
      'ext': 'mp4',
      'mime': 'video/mp4',
      'title': 'Demo clip',
      'uploader': 'Tester',
      'source_url': 'https://example.invalid/watch',
      'format_id': '0',
      'format_label': '640p',
      'kind': 'video',
      'duration': 174,
      'created_at': 1798600000,
    });
    expect(file.name, 'Demo clip [demo].mp4');
    expect(file.formatLabel, '640p');
    expect(file.isAudio, isFalse);
    expect(file.mime, 'video/mp4');

    final health = CoreHealth.fromJson({
      'status': 'ok',
      'version': '0.1.0',
      'python': '3.14.8',
      'yt_dlp': '2026.12.12',
      'files': 2,
      'cookies': true,
      'cookies_bytes': 512,
      'ffmpeg': false,
    });
    expect(health.status, 'ok');
    expect(health.ytDlp, '2026.12.12');
    expect(health.ffmpeg, isFalse);
    expect(health.files, 2);
    expect(health.cookies, isTrue);
    expect(health.cookiesBytes, 512);

    final cookies = CookiesStatus.fromJson({
      'present': true,
      'bytes': 512,
      'modified_at': 1798600000,
    });
    expect(cookies.present, isTrue);
    expect(cookies.bytes, 512);
    expect(cookies.modifiedAt, 1798600000);
    final empty = CookiesStatus.fromJson(const {});
    expect(empty.present, isFalse);
    expect(empty.bytes, 0);
  });
}
