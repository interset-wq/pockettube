import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/palette.dart';
import 'player_controller.dart';

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({super.key, required this.file});

  final MediaFile file;

  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen> {
  late final PlayerController _controller;
  double? _scrubMs;

  bool get _isAudio =>
      widget.file.isAudio || widget.file.mime.startsWith('audio/');

  @override
  void initState() {
    super.initState();
    _controller = PlayerController();
    unawaited(_controller.open(name: widget.file.name, video: !_isAudio));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _seekTo(double positionMs) async {
    setState(() => _scrubMs = null);
    await _controller.seek(Duration(milliseconds: positionMs.round()));
  }

  Future<void> _seekBy(int seconds) async {
    final status = _controller.status;
    var target = status.position + Duration(seconds: seconds);
    if (target.isNegative) target = Duration.zero;
    final duration = status.duration;
    if (duration > Duration.zero && target > duration) target = duration;
    await _controller.seek(target);
  }

  @override
  Widget build(BuildContext context) {
    final file = widget.file;
    return Scaffold(
      backgroundColor: Palette.background,
      appBar: AppBar(
        backgroundColor: Palette.background,
        surfaceTintColor: Colors.transparent,
        titleSpacing: 0,
        title: Text(
          file.title.isNotEmpty ? file.title : file.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
        ),
      ),
      body: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final status = _controller.status;
          final error = _controller.error;
          return Column(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: _isAudio
                      ? _AudioStage(
                          file: file,
                          status: status,
                          opening: _controller.opening,
                          error: error,
                          onRetry: _controller.retry,
                        )
                      : _VideoStage(
                          status: status,
                          opening: _controller.opening,
                          error: error,
                          textureId: _controller.textureId,
                          onRetry: _controller.retry,
                        ),
                ),
              ),
              _PlaybackPanel(
                file: file,
                status: status,
                opening: _controller.opening,
                error: error,
                scrubMs: _scrubMs,
                onScrubStart: (value) => setState(() => _scrubMs = value),
                onScrubChanged: (value) => setState(() => _scrubMs = value),
                onScrubEnd: _seekTo,
                onTogglePlay: _controller.togglePlay,
                onSeekBy: _seekBy,
              ),
            ],
          );
        },
      ),
    );
  }
}

class _VideoStage extends StatelessWidget {
  const _VideoStage({
    required this.status,
    required this.opening,
    required this.error,
    required this.textureId,
    required this.onRetry,
  });

  final PlayerStatus status;
  final bool opening;
  final String? error;
  final int? textureId;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final ratio = status.aspectRatio ?? 16 / 9;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: ColoredBox(
        color: Colors.black,
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: AspectRatio(
                aspectRatio: ratio,
                child: textureId == null
                    ? const ColoredBox(color: Colors.black)
                    : Texture(
                        textureId: textureId!,
                        filterQuality: FilterQuality.medium,
                      ),
              ),
            ),
            if (opening || (status.showBuffering && !status.isPlaying))
              const Center(
                child: SizedBox(
                  width: 34,
                  height: 34,
                  child: CircularProgressIndicator(
                    strokeWidth: 3,
                    color: Palette.accent,
                  ),
                ),
              ),
            if (error != null)
              Positioned.fill(
                child: _PlaybackError(message: error!, onRetry: onRetry),
              ),
          ],
        ),
      ),
    );
  }
}

class _AudioStage extends StatelessWidget {
  const _AudioStage({
    required this.file,
    required this.status,
    required this.opening,
    required this.error,
    required this.onRetry,
  });

  final MediaFile file;
  final PlayerStatus status;
  final bool opening;
  final String? error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    final ext = file.ext.toUpperCase();
    final meta = <String>[
      if (ext.isNotEmpty) ext,
      if (file.formatLabel.isNotEmpty && file.formatLabel.toUpperCase() != ext)
        file.formatLabel,
      formatBytes(file.size),
    ].join(' · ');
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border.all(color: Palette.outline),
          borderRadius: BorderRadius.circular(20),
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF172838), Palette.surface],
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 156,
                      height: 156,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: const LinearGradient(
                          colors: [Palette.cyan, Color(0xFF2979FF)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Palette.cyan.withValues(alpha: 0.25),
                            blurRadius: 40,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.music_note_rounded,
                        size: 78,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 26),
                    Text(
                      file.title.isNotEmpty ? file.title : file.name,
                      textAlign: TextAlign.center,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        height: 1.25,
                      ),
                    ),
                    if (file.uploader.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        file.uploader,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13.5,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    Text(
                      meta,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 12.5,
                      ),
                    ),
                    if (status.showBuffering || opening) ...[
                      const SizedBox(height: 18),
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Palette.cyan,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (error != null)
              Positioned.fill(
                child: _PlaybackError(message: error!, onRetry: onRetry),
              ),
          ],
        ),
      ),
    );
  }
}

class _PlaybackError extends StatelessWidget {
  const _PlaybackError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black.withValues(alpha: 0.72),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.error_outline_rounded,
                size: 38,
                color: Palette.danger,
              ),
              const SizedBox(height: 10),
              const Text(
                'Could not play this file',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: Text(
                  message,
                  textAlign: TextAlign.center,
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFFFFC4C4),
                    fontSize: 12.5,
                    height: 1.4,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              FilledButton.icon(
                style: FilledButton.styleFrom(minimumSize: const Size(132, 42)),
                onPressed: () => unawaited(onRetry()),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlaybackPanel extends StatelessWidget {
  const _PlaybackPanel({
    required this.file,
    required this.status,
    required this.opening,
    required this.error,
    required this.scrubMs,
    required this.onScrubStart,
    required this.onScrubChanged,
    required this.onScrubEnd,
    required this.onTogglePlay,
    required this.onSeekBy,
  });

  final MediaFile file;
  final PlayerStatus status;
  final bool opening;
  final String? error;
  final double? scrubMs;
  final ValueChanged<double> onScrubStart;
  final ValueChanged<double> onScrubChanged;
  final Future<void> Function(double) onScrubEnd;
  final Future<void> Function() onTogglePlay;
  final Future<void> Function(int) onSeekBy;

  @override
  Widget build(BuildContext context) {
    final durationMs = status.duration.inMilliseconds;
    final maxMs = durationMs > 0 ? durationMs.toDouble() : 1.0;
    final liveMs = status.position.inMilliseconds.toDouble();
    final shownMs = (scrubMs ?? liveMs).clamp(0.0, maxMs).toDouble();
    final displayPosition = Duration(milliseconds: shownMs.round());
    final canSeek = !opening && error == null && durationMs > 0;
    final canControl = !opening && error == null;

    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: (file.isAudio ? Palette.cyan : Palette.accent)
                        .withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    file.isAudio
                        ? Icons.audiotrack_rounded
                        : Icons.movie_creation_outlined,
                    size: 21,
                    color: file.isAudio ? Palette.cyan : Palette.accent,
                  ),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        file.isAudio ? 'Audio playback' : 'Video playback',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _stateLabel(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 12,
                        ),
                      ),
                    ],
                  ),
                ),
                if (status.isPlaying) const _LiveDot(),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                SizedBox(
                  width: 46,
                  child: Text(
                    formatClock(displayPosition.inSeconds),
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                Expanded(
                  child: SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 4,
                      activeTrackColor: Palette.accent,
                      inactiveTrackColor: Palette.outline,
                      thumbColor: Colors.white,
                      overlayColor: Palette.accent.withValues(alpha: 0.18),
                      thumbShape: const RoundSliderThumbShape(
                        enabledThumbRadius: 6,
                      ),
                      overlayShape: const RoundSliderOverlayShape(
                        overlayRadius: 15,
                      ),
                    ),
                    child: Slider(
                      value: shownMs,
                      max: maxMs,
                      onChangeStart: canSeek ? onScrubStart : null,
                      onChanged: canSeek ? onScrubChanged : null,
                      onChangeEnd: canSeek
                          ? (value) => unawaited(onScrubEnd(value))
                          : null,
                    ),
                  ),
                ),
                SizedBox(
                  width: 46,
                  child: Text(
                    formatClock(
                      status.duration.inMilliseconds > 0
                          ? status.duration.inSeconds
                          : 0,
                    ),
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                IconButton(
                  tooltip: 'Back 10 seconds',
                  iconSize: 30,
                  onPressed: canControl ? () => unawaited(onSeekBy(-10)) : null,
                  icon: const Icon(Icons.replay_10_rounded),
                ),
                const SizedBox(width: 18),
                _PlayPauseButton(
                  status: status,
                  enabled: canControl,
                  onPressed: () => unawaited(onTogglePlay()),
                ),
                const SizedBox(width: 18),
                IconButton(
                  tooltip: 'Forward 10 seconds',
                  iconSize: 30,
                  onPressed: canControl ? () => unawaited(onSeekBy(10)) : null,
                  icon: const Icon(Icons.forward_10_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _stateLabel() {
    if (opening) return 'Opening…';
    if (error != null) return 'Playback unavailable';
    if (status.buffering && status.playWhenReady) return 'Buffering…';
    if (status.ended) return 'Finished';
    if (status.isPlaying) return 'Playing';
    if (status.playWhenReady) return 'Starting…';
    return 'Paused';
  }
}

class _PlayPauseButton extends StatelessWidget {
  const _PlayPauseButton({
    required this.status,
    required this.enabled,
    required this.onPressed,
  });

  final PlayerStatus status;
  final bool enabled;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final buffering = status.showBuffering;
    final icon = status.ended
        ? Icons.replay_rounded
        : (status.isPlaying || status.playWhenReady
              ? Icons.pause_rounded
              : Icons.play_arrow_rounded);
    return Container(
      width: 68,
      height: 68,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: const LinearGradient(
          colors: [Palette.accent, Palette.accentWarm],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        boxShadow: [
          BoxShadow(
            color: Palette.accent.withValues(alpha: 0.3),
            blurRadius: 22,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: IconButton(
        tooltip: icon == Icons.pause_rounded ? 'Pause' : 'Play',
        onPressed: enabled ? onPressed : null,
        iconSize: 38,
        color: Colors.white,
        disabledColor: Colors.white70,
        icon: buffering
            ? const SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2.6,
                  color: Colors.white,
                ),
              )
            : Icon(icon),
      ),
    );
  }
}

class _LiveDot extends StatelessWidget {
  const _LiveDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 9,
      height: 9,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Palette.accent,
        boxShadow: [
          BoxShadow(
            color: Palette.accent.withValues(alpha: 0.55),
            blurRadius: 8,
          ),
        ],
      ),
    );
  }
}
