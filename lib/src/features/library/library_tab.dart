import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/native_channel.dart';
import '../../core/palette.dart';
import '../player/player_screen.dart';

class LibraryTab extends StatefulWidget {
  const LibraryTab({super.key, required this.api});

  final YtdlpApi api;

  @override
  State<LibraryTab> createState() => LibraryTabState();
}

class LibraryTabState extends State<LibraryTab>
    with AutomaticKeepAliveClientMixin {
  List<DownloadJob> _jobs = const [];
  List<MediaFile> _files = const [];
  final Set<String> _dismissed = <String>{};
  bool _loading = true;
  bool _refreshing = false;
  bool _refreshQueued = false;
  String? _foregroundJobId;
  String? _error;
  Timer? _timer;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  /// Pulls jobs and files immediately (used when a download starts or the tab is shown).
  Future<void> refreshNow() => _refresh();

  bool get _hasActive => _jobs.any((job) => job.isActive);

  void _syncTimer() {
    if (_hasActive) {
      _timer ??= Timer.periodic(
        const Duration(milliseconds: 900),
        (_) => _refresh(silent: true),
      );
    } else {
      _timer?.cancel();
      _timer = null;
    }
  }

  Future<void> _refresh({bool silent = false}) async {
    if (_refreshing) {
      // Never drop an explicit refresh that raced with an in-flight poll.
      _refreshQueued = true;
      return;
    }
    _refreshing = true;
    try {
      final results = await Future.wait<dynamic>([
        widget.api.jobs(),
        widget.api.files(),
      ]);
      if (!mounted) return;
      final jobs = results[0] as List<DownloadJob>;
      setState(() {
        _jobs = jobs;
        _files = results[1] as List<MediaFile>;
        _error = null;
        _loading = false;
      });
      _syncForeground(jobs);
    } catch (error) {
      if (!mounted) return;
      if (!silent) {
        setState(() {
          _error = error is ApiException
              ? error.message
              : 'Could not reach the local service.';
          _loading = false;
        });
      }
    } finally {
      _refreshing = false;
      if (mounted) {
        _syncTimer();
        if (_refreshQueued) {
          _refreshQueued = false;
          unawaited(_refresh());
        }
      }
    }
  }

  Future<void> _syncForeground(List<DownloadJob> jobs) async {
    final active = jobs.where((job) => job.isActive).toList(growable: false);
    if (active.isEmpty) {
      if (_foregroundJobId != null) {
        _foregroundJobId = null;
        try {
          await nativeChannel.invokeMethod('stopForeground');
        } catch (_) {}
      }
      return;
    }
    final job = active.first;
    if (_foregroundJobId == job.id) return;
    _foregroundJobId = job.id;
    final title = job.title.isNotEmpty ? job.title : 'Downloading';
    final percent = job.progress == null
        ? 'starting'
        : '${(job.progress! * 100).clamp(0, 100).round()}%';
    final text = active.length > 1
        ? '${active.length} downloads active'
        : 'Downloading · $percent';
    try {
      await nativeChannel.invokeMethod('startForeground', {
        'jobId': job.id,
        'title': title,
        'text': text,
      });
    } catch (_) {}
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _cancel(DownloadJob job) async {
    try {
      await widget.api.cancelJob(job.id);
      await _refresh(silent: true);
    } catch (error) {
      _snack(
        error is ApiException
            ? error.message
            : 'Could not cancel the download.',
      );
    }
  }

  void _play(MediaFile file) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (_) => PlayerScreen(file: file)));
  }

  Future<void> _openExternal(MediaFile file) async {
    try {
      await nativeChannel.invokeMethod('openFile', {
        'name': file.name,
        'mime': file.mime,
      });
    } on PlatformException catch (error) {
      _snack(error.message ?? 'No app can open this file.');
    } on MissingPluginException {
      _snack('Opening files is only available on Android.');
    }
  }

  Future<void> _share(MediaFile file) async {
    try {
      await nativeChannel.invokeMethod('shareFile', {
        'name': file.name,
        'mime': file.mime,
        'title': file.title,
      });
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not share this file.');
    } on MissingPluginException {
      _snack('Sharing files is only available on Android.');
    }
  }

  Future<void> _copyLink(MediaFile file) async {
    if (file.sourceUrl.isEmpty) {
      _snack('This file has no source link recorded.');
      return;
    }
    try {
      final copied = await nativeChannel.invokeMethod<bool>('copyText', {
        'text': file.sourceUrl,
      });
      _snack(
        copied == true ? 'Source link copied' : 'Could not copy the link.',
      );
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not copy the link.');
    } on MissingPluginException {
      _snack('Copying is only available on Android.');
    }
  }

  Future<void> _export(MediaFile file) async {
    try {
      final result = await nativeChannel.invokeMapMethod<String, dynamic>(
        'exportFile',
        {'name': file.name, 'mime': file.mime},
      );
      if (result == null || result['cancelled'] == true) return;
      final location = result['location']?.toString() ?? '';
      final mode = result['mode']?.toString() ?? '';
      if (mode == 'media_store') {
        _snack(
          location.isEmpty ? 'Saved to device media.' : 'Saved to $location',
        );
      } else {
        _snack('Exported to the selected location.');
      }
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not export this file.');
    } on MissingPluginException {
      _snack('Export is only available on Android.');
    }
  }

  Future<void> _delete(MediaFile file) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete download?'),
        content: Text(
          '"${file.title}" (${formatBytes(file.size)}) will be removed from this device.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(88, 40)),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.api.deleteFile(file.id);
      await _refresh(silent: true);
    } catch (error) {
      _snack(
        error is ApiException ? error.message : 'Could not delete the file.',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final activeJobs = _jobs
        .where((job) => job.isActive)
        .toList(growable: false);
    final failedJobs = _jobs
        .where(
          (job) =>
              !job.isActive && !job.isFinished && !_dismissed.contains(job.id),
        )
        .toList(growable: false);
    final hasContent =
        activeJobs.isNotEmpty || failedJobs.isNotEmpty || _files.isNotEmpty;
    return RefreshIndicator(
      onRefresh: () => _refresh(),
      color: Palette.accent,
      backgroundColor: Palette.surfaceHigh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          if (_loading)
            const Padding(
              padding: EdgeInsets.only(top: 140),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            if (_error != null && !hasContent)
              _LibraryError(message: _error!, onRetry: _refresh),
            if (activeJobs.isNotEmpty) ...[
              _LibrarySectionHeader(
                icon: Icons.downloading_rounded,
                title: 'Downloading',
                count: activeJobs.length,
                tint: Palette.accent,
              ),
              const SizedBox(height: 10),
              for (final job in activeJobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _JobCard(job: job, onCancel: () => _cancel(job)),
                ),
              const SizedBox(height: 12),
            ],
            if (failedJobs.isNotEmpty) ...[
              const _LibrarySectionHeader(
                icon: Icons.error_outline_rounded,
                title: 'Needs attention',
                tint: Palette.amber,
              ),
              const SizedBox(height: 10),
              for (final job in failedJobs)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _FailedJobCard(
                    job: job,
                    onDismiss: () => setState(() => _dismissed.add(job.id)),
                  ),
                ),
              const SizedBox(height: 12),
            ],
            if (_files.isNotEmpty) ...[
              _LibrarySectionHeader(
                icon: Icons.folder_rounded,
                title: 'Saved files',
                count: _files.length,
                tint: Palette.cyan,
              ),
              const SizedBox(height: 10),
              for (final file in _files)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: _FileCard(
                    file: file,
                    onPlay: () => _play(file),
                    onOpenExternal: () => _openExternal(file),
                    onShare: () => _share(file),
                    onExport: () => _export(file),
                    onCopyLink: () => _copyLink(file),
                    onDelete: () => _delete(file),
                  ),
                ),
            ],
            if (!hasContent && _error == null) const _EmptyLibrary(),
          ],
        ],
      ),
    );
  }
}

class _LibrarySectionHeader extends StatelessWidget {
  const _LibrarySectionHeader({
    required this.icon,
    required this.title,
    this.count,
    this.tint = Palette.accent,
  });

  final IconData icon;
  final String title;
  final int? count;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Colors.white70),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.1,
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              '$count',
              style: TextStyle(
                color: tint,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({required this.job, required this.onCancel});

  final DownloadJob job;
  final VoidCallback onCancel;

  String get _statusText {
    switch (job.state) {
      case 'extracting':
        return 'Reading link…';
      case 'queued':
        return 'Preparing download…';
      case 'processing':
        return 'Finishing file…';
      case 'downloading':
        final parts = <String>[];
        if (job.totalBytes != null && job.totalBytes! > 0) {
          parts.add(
            '${formatBytes(job.downloadedBytes)} of ${formatBytes(job.totalBytes)}',
          );
        } else if (job.downloadedBytes > 0) {
          parts.add(formatBytes(job.downloadedBytes));
        }
        final speed = formatSpeed(job.speed);
        if (speed.isNotEmpty) parts.add(speed);
        final eta = formatEta(job.eta);
        if (eta.isNotEmpty) parts.add(eta);
        return parts.isEmpty ? 'Starting download…' : parts.join(' · ');
      default:
        return job.state;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tint = job.isAudio ? Palette.cyan : Palette.accent;
    final title = job.title.isNotEmpty
        ? job.title
        : (job.url.isNotEmpty ? job.url : 'Preparing download…');
    final percent = job.progress != null
        ? (job.progress! * 100).clamp(0, 100).round()
        : null;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(
        color: Palette.surfaceHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  job.isAudio
                      ? Icons.music_note_rounded
                      : Icons.movie_creation_outlined,
                  color: tint,
                  size: 20,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (percent != null)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    '$percent%',
                    style: TextStyle(
                      color: tint,
                      fontWeight: FontWeight.w800,
                      fontSize: 13.5,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: job.progress,
              minHeight: 6,
              backgroundColor: Palette.outline,
              color: tint,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  _statusText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white60, fontSize: 12),
                ),
              ),
              TextButton.icon(
                onPressed: onCancel,
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('Cancel'),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 34),
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  foregroundColor: Colors.white54,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FailedJobCard extends StatelessWidget {
  const _FailedJobCard({required this.job, required this.onDismiss});

  final DownloadJob job;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final title = job.title.isNotEmpty
        ? job.title
        : (job.url.isNotEmpty ? job.url : 'Download');
    final detail = job.error != null && job.error!.isNotEmpty
        ? job.error!
        : 'Download cancelled.';
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
      decoration: BoxDecoration(
        color: Palette.amber.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Palette.amber.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 1),
                child: Icon(
                  Icons.error_outline_rounded,
                  size: 19,
                  color: Palette.amber,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      detail,
                      style: const TextStyle(
                        color: Color(0xFFFFD9A0),
                        fontSize: 12.5,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: onDismiss,
              style: TextButton.styleFrom(
                minimumSize: const Size(0, 34),
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: Colors.white60,
              ),
              child: const Text('Dismiss'),
            ),
          ),
        ],
      ),
    );
  }
}

class _FileCard extends StatelessWidget {
  const _FileCard({
    required this.file,
    required this.onPlay,
    required this.onOpenExternal,
    required this.onShare,
    required this.onExport,
    required this.onCopyLink,
    required this.onDelete,
  });

  final MediaFile file;
  final VoidCallback onPlay;
  final VoidCallback onOpenExternal;
  final VoidCallback onShare;
  final VoidCallback onExport;
  final VoidCallback onCopyLink;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final tint = file.isAudio ? Palette.cyan : Palette.accent;
    final extLabel = file.ext.toUpperCase();
    final showFormatLabel =
        file.formatLabel.isNotEmpty &&
        file.formatLabel.toUpperCase() != extLabel;
    final meta = <String>[
      if (extLabel.isNotEmpty) extLabel,
      if (showFormatLabel) file.formatLabel,
      formatBytes(file.size),
      if (file.createdAt > 0) relativeTime(file.createdAt),
    ].join(' · ');
    return Material(
      color: Palette.surfaceHigh,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onPlay,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 12, 6, 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Palette.outline),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  file.isAudio
                      ? Icons.audiotrack_rounded
                      : Icons.play_circle_fill_rounded,
                  color: tint,
                  size: 25,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      file.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white54,
                      ),
                    ),
                    if (file.uploader.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(
                          file.uploader,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Colors.white38,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Share',
                onPressed: onShare,
                icon: const Icon(Icons.ios_share_rounded, size: 20),
                color: Colors.white60,
              ),
              PopupMenuButton<String>(
                tooltip: 'More actions',
                color: Palette.surfaceTop,
                icon: const Icon(Icons.more_vert_rounded, size: 20),
                onSelected: (value) {
                  switch (value) {
                    case 'open_external':
                      onOpenExternal();
                      break;
                    case 'export':
                      onExport();
                      break;
                    case 'copy_link':
                      onCopyLink();
                      break;
                    case 'delete':
                      onDelete();
                      break;
                  }
                },
                itemBuilder: (context) => const [
                  PopupMenuItem(
                    value: 'open_external',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.open_in_new_rounded, size: 20),
                      title: Text('Open with another app'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'export',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.save_alt_rounded, size: 20),
                      title: Text('Export'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'copy_link',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.link_rounded, size: 20),
                      title: Text('Copy source link'),
                    ),
                  ),
                  PopupMenuItem(
                    value: 'delete',
                    child: ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(Icons.delete_outline_rounded, size: 20),
                      title: Text('Delete'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 84, left: 24, right: 24),
      child: Column(
        children: [
          Container(
            width: 88,
            height: 88,
            decoration: BoxDecoration(
              color: Palette.surfaceHigh,
              shape: BoxShape.circle,
              border: Border.all(color: Palette.outline),
            ),
            child: const Icon(
              Icons.video_library_outlined,
              size: 38,
              color: Colors.white38,
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'Your library is empty',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 8),
          const Text(
            'Paste a link in the Download tab. Finished files and live progress will show up here.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white54,
              fontSize: 13.5,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }
}

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 60),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Palette.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Palette.danger.withValues(alpha: 0.35)),
      ),
      child: Column(
        children: [
          const Icon(Icons.cloud_off_rounded, size: 34, color: Palette.danger),
          const SizedBox(height: 10),
          const Text(
            'Could not load your library',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
          ),
          const SizedBox(height: 6),
          Text(
            message,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Color(0xFFFFC4C4),
              fontSize: 12.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            style: FilledButton.styleFrom(minimumSize: const Size(140, 42)),
            onPressed: onRetry,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: const Text('Retry'),
          ),
        ],
      ),
    );
  }
}
