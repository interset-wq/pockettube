import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/native_channel.dart';
import '../../core/palette.dart';

class DownloadTab extends StatefulWidget {
  const DownloadTab({
    super.key,
    required this.api,
    required this.onDownloadStarted,
  });

  final YtdlpApi api;
  final ValueChanged<DownloadJob> onDownloadStarted;

  @override
  State<DownloadTab> createState() => _DownloadTabState();
}

class _DownloadTabState extends State<DownloadTab>
    with AutomaticKeepAliveClientMixin {
  final TextEditingController _urlController = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  MediaInfo? _info;
  String? _analyzedUrl;
  String? _error;
  bool _analyzing = false;
  String? _startingFormatId;
  Set<String>? _supportedMergeMimes;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadMergeCapabilities();
  }

  @override
  void dispose() {
    _urlController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  Future<void> _loadMergeCapabilities() async {
    try {
      final result = await nativeChannel.invokeMapMethod<String, dynamic>(
        'mergeCapabilities',
      );
      final raw = result?['supportedVideoMimes'];
      if (!mounted || raw is! List) return;
      setState(() {
        _supportedMergeMimes = raw.map((item) => item.toString()).toSet();
      });
    } on MissingPluginException {
      // Non-Android or host tests: show every format and let the native error surface.
    } catch (_) {
      // Capability probing is best-effort; keep the full list on failure.
    }
  }

  String? _videoMimeForCodec(String codec) {
    final value = codec.toLowerCase();
    if (value.startsWith('avc') || value.startsWith('h264')) {
      return 'video/avc';
    }
    if (value.startsWith('hev') ||
        value.startsWith('hvc') ||
        value.startsWith('h265')) {
      return 'video/hevc';
    }
    if (value.startsWith('av01') || value.startsWith('av1')) {
      return 'video/av01';
    }
    if (value.startsWith('vp09') || value.startsWith('vp9')) {
      return 'video/vp9';
    }
    return null;
  }

  bool _isMergeSupported(MediaFormat format) {
    if (!format.requiresMerge) return true;
    final supported = _supportedMergeMimes;
    if (supported == null) return true;
    final mime = _videoMimeForCodec(format.vcodec);
    if (mime == null) return true;
    return supported.contains(mime);
  }

  bool _looksLikeUrl(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _paste() async {
    String raw = '';
    try {
      // Read through the generated DroidpyClipboard platform extra.
      raw = await nativeChannel.invokeMethod<String>('readClipboard') ?? '';
    } on MissingPluginException {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      raw = data?.text ?? '';
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not read the clipboard.');
      return;
    }
    final text = raw.trim();
    if (text.isEmpty) {
      _snack('Clipboard is empty');
      return;
    }
    _urlController.text = text;
    _urlController.selection = TextSelection.collapsed(offset: text.length);
    if (mounted) setState(() => _error = null);
  }

  Future<void> _analyze() async {
    if (_analyzing) return;
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() => _error = 'Paste a video link first.');
      return;
    }
    if (!_looksLikeUrl(url)) {
      setState(() => _error = 'That does not look like an http(s) link.');
      return;
    }
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _analyzing = true;
      _error = null;
      _info = null;
      _analyzedUrl = null;
    });
    try {
      final info = await widget.api.analyze(url);
      if (!mounted) return;
      setState(() {
        _info = info;
        _analyzedUrl = url;
      });
    } on ApiException catch (error) {
      if (mounted) {
        setState(() => _error = error.message);
      }
    } catch (error) {
      if (mounted) {
        setState(() => _error = 'Could not reach the local service: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _analyzing = false);
      }
    }
  }

  Future<void> _download(MediaFormat format) async {
    final url = _analyzedUrl;
    if (url == null || _startingFormatId != null) return;
    setState(() => _startingFormatId = format.formatId);
    try {
      final job = await widget.api.startDownload(
        url: url,
        formatId: format.formatId,
      );
      if (!mounted) return;
      widget.onDownloadStarted(job);
    } on ApiException catch (error) {
      _snack(error.message);
    } catch (error) {
      _snack('Could not start the download: $error');
    } finally {
      if (mounted) setState(() => _startingFormatId = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final info = _info;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
      children: [
        const Text(
          'What are we grabbing today?',
          style: TextStyle(
            fontSize: 23,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.3,
          ),
        ),
        const SizedBox(height: 6),
        const Text(
          'Paste a link. yt-dlp runs right here on your phone — no server, no upload.',
          style: TextStyle(color: Colors.white60, fontSize: 13.5, height: 1.35),
        ),
        const SizedBox(height: 18),
        TextField(
          controller: _urlController,
          focusNode: _focusNode,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.go,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(fontSize: 14.5),
          onSubmitted: (_) => _analyze(),
          onChanged: (_) {
            if (_error != null) {
              setState(() => _error = null);
            }
          },
          decoration: InputDecoration(
            hintText: 'https://www.acfun.cn/v/ac...',
            prefixIcon: const Icon(Icons.link_rounded),
            suffixIcon: IconButton(
              tooltip: 'Paste',
              icon: const Icon(Icons.content_paste_rounded),
              onPressed: _paste,
            ),
          ),
        ),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: _analyzing ? null : _analyze,
          icon: _analyzing
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                )
              : const Icon(Icons.auto_awesome_rounded, size: 19),
          label: Text(_analyzing ? 'Analyzing…' : 'Analyze link'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          _ErrorCard(message: _error!),
        ],
        if (_analyzing) ...[const SizedBox(height: 18), const _AnalyzingCard()],
        if (info != null) ...[const SizedBox(height: 20), _buildInfo(info)],
      ],
    );
  }

  Widget _buildInfo(MediaInfo info) {
    final allVideos = info.videoFormats;
    final videos = allVideos.where(_isMergeSupported).toList(growable: false);
    final hiddenUnsupported = allVideos.length - videos.length;
    final mergeCount = videos.where((item) => item.requiresMerge).length;
    final audios = info.audioFormats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ThumbnailCard(info: info),
        const SizedBox(height: 14),
        Text(
          info.title,
          style: const TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.w700,
            height: 1.25,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 14,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (info.uploader.isNotEmpty)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.person_outline_rounded,
                    size: 16,
                    color: Colors.white54,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    info.uploader,
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            if (info.duration != null)
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.schedule_rounded,
                    size: 15,
                    color: Colors.white54,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    formatClock(info.duration),
                    style: const TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ],
              ),
            if (info.extractor.isNotEmpty)
              Text(
                info.extractor,
                style: const TextStyle(
                  color: Colors.white38,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
          ],
        ),
        if (info.mergeOnlyFormats > 0) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Palette.amber.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Palette.amber.withValues(alpha: 0.35)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.merge_type_rounded,
                  size: 18,
                  color: Palette.amber,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    '${mergeCount > 0 ? mergeCount : info.mergeOnlyFormats} video format'
                    '${(mergeCount > 0 ? mergeCount : info.mergeOnlyFormats) == 1 ? '' : 's'} use '
                    'separate video and audio streams. PocketTube downloads both and merges them into MP4 '
                    'on this device.'
                    '${hiddenUnsupported > 0 ? ' $hiddenUnsupported unsupported codec format'
                              '${hiddenUnsupported == 1 ? '' : 's'} hidden on this device.' : ''}',
                    style: const TextStyle(
                      color: Color(0xFFFFD9A0),
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 22),
        _SectionHeader(
          icon: Icons.movie_creation_outlined,
          title: 'Video + audio',
          count: videos.length,
        ),
        const SizedBox(height: 10),
        if (videos.isEmpty)
          const _EmptySection(
            text: 'No supported video formats found on this device.',
          )
        else ...[
          for (final format in videos)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _FormatRow(
                format: format,
                busy: _startingFormatId == format.formatId,
                enabled: _startingFormatId == null,
                onDownload: () => _download(format),
              ),
            ),
        ],
        const SizedBox(height: 18),
        _SectionHeader(
          icon: Icons.music_note_rounded,
          title: 'Audio only',
          count: audios.length,
        ),
        const SizedBox(height: 10),
        if (audios.isEmpty)
          const _EmptySection(text: 'No audio-only formats found.')
        else ...[
          for (final format in audios)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _FormatRow(
                format: format,
                busy: _startingFormatId == format.formatId,
                enabled: _startingFormatId == null,
                onDownload: () => _download(format),
              ),
            ),
        ],
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Palette.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Palette.danger.withValues(alpha: 0.35)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            size: 20,
            color: Palette.danger,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: Color(0xFFFFC4C4),
                fontSize: 13,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AnalyzingCard extends StatelessWidget {
  const _AnalyzingCard();

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Palette.surfaceHigh,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Palette.outline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Palette.accent,
                ),
              ),
              SizedBox(width: 12),
              Expanded(
                child: Text(
                  'Asking yt-dlp for available formats…',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              minHeight: 4,
              backgroundColor: Palette.outline,
              color: Palette.accent,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'This usually takes a few seconds. Playlists are limited to the first video.',
            style: TextStyle(color: Colors.white54, fontSize: 12, height: 1.35),
          ),
        ],
      ),
    );
  }
}

class _ThumbnailCard extends StatelessWidget {
  const _ThumbnailCard({required this.info});

  final MediaInfo info;

  @override
  Widget build(BuildContext context) {
    final thumbnail = info.thumbnail;
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: AspectRatio(
        aspectRatio: 16 / 9,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (thumbnail != null && thumbnail.isNotEmpty)
              Image.network(
                thumbnail,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) =>
                    const _ThumbnailFallback(),
                loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return const _ThumbnailFallback(loading: true);
                },
              )
            else
              const _ThumbnailFallback(),
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Colors.black26, Colors.transparent, Colors.black54],
                  stops: [0, 0.45, 1],
                ),
              ),
            ),
            if (info.extractor.isNotEmpty)
              Positioned(
                top: 10,
                left: 10,
                child: _Chip(label: info.extractor),
              ),
            if (info.duration != null)
              Positioned(
                bottom: 10,
                right: 10,
                child: _Chip(label: formatClock(info.duration)),
              ),
          ],
        ),
      ),
    );
  }
}

class _ThumbnailFallback extends StatelessWidget {
  const _ThumbnailFallback({this.loading = false});

  final bool loading;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Palette.surfaceTop, Palette.surfaceHigh],
        ),
      ),
      child: Center(
        child: loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Colors.white38,
                ),
              )
            : const Icon(
                Icons.movie_creation_outlined,
                size: 44,
                color: Colors.white24,
              ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.icon,
    required this.title,
    required this.count,
  });

  final IconData icon;
  final String title;
  final int count;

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
        const SizedBox(width: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: Palette.cyan.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(99),
          ),
          child: Text(
            '$count',
            style: const TextStyle(
              color: Palette.cyan,
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _EmptySection extends StatelessWidget {
  const _EmptySection({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Palette.surfaceHigh.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Palette.outline.withValues(alpha: 0.6)),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white54,
          fontSize: 12.5,
          height: 1.4,
        ),
      ),
    );
  }
}

class _FormatRow extends StatelessWidget {
  const _FormatRow({
    required this.format,
    required this.busy,
    required this.enabled,
    required this.onDownload,
  });

  final MediaFormat format;
  final bool busy;
  final bool enabled;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final tint = format.isAudio ? Palette.cyan : Palette.accent;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: Palette.surfaceHigh.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Palette.outline.withValues(alpha: 0.8)),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: tint.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              format.isAudio ? Icons.graphic_eq_rounded : Icons.hd_rounded,
              color: tint,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  format.label,
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                if (format.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      format.detail,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white54,
                        height: 1.3,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 44,
            height: 44,
            child: busy
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                : IconButton.filledTonal(
                    onPressed: enabled ? onDownload : null,
                    tooltip: 'Download ${format.label}',
                    icon: const Icon(Icons.download_rounded, size: 21),
                    style: IconButton.styleFrom(
                      backgroundColor: tint.withValues(alpha: 0.16),
                      foregroundColor: tint,
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}
