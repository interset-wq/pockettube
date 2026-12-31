import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/api.dart';
import '../../core/format.dart';
import '../../core/native_channel.dart';
import '../../core/palette.dart';

class EngineTab extends StatefulWidget {
  const EngineTab({super.key, required this.api});

  final YtdlpApi api;

  @override
  State<EngineTab> createState() => _EngineTabState();
}

class _EngineTabState extends State<EngineTab>
    with AutomaticKeepAliveClientMixin {
  bool _loadingRuntime = true;
  String _report = '';
  String _coreJson = '';
  String _typedVersion = '';
  bool _typedInitialized = false;
  int? _openHandles;
  String? _runtimeError;

  Map<String, dynamic> _device = const {};
  bool _loadingDevice = true;

  CookiesStatus? _cookies;
  bool _loadingCookies = true;
  bool _cookiesBusy = false;

  final TextEditingController _catalogController = TextEditingController(
    text: 'youtube',
  );
  bool _catalogLoading = false;
  int? _extractorCount;
  List<Map<String, String>> _matches = const [];
  String? _catalogError;

  final TextEditingController _pingController = TextEditingController(
    text: 'hello from yt-dlp',
  );
  bool _pinging = false;
  String? _pingResult;
  String? _pingError;

  bool _sendingNotification = false;
  String? _notificationMessage;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _loadRuntime();
    _loadDevice();
    _loadCookies();
  }

  @override
  void dispose() {
    _catalogController.dispose();
    _pingController.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _refreshAll() async {
    await Future.wait([_loadRuntime(), _loadDevice(), _loadCookies()]);
  }

  Future<void> _loadRuntime() async {
    if (mounted) {
      setState(() {
        _loadingRuntime = true;
        _runtimeError = null;
      });
    }
    try {
      final data = await nativeChannel.invokeMapMethod<String, dynamic>(
        'runtimeInfo',
      );
      if (!mounted) return;
      setState(() {
        _report = data?['report']?.toString() ?? '';
        _coreJson = data?['coreJson']?.toString() ?? '';
        _typedVersion = data?['typedYtDlpVersion']?.toString() ?? '';
        _typedInitialized = data?['typedInitialized'] == true;
        _openHandles = (data?['openHandles'] as num?)?.toInt();
        _loadingRuntime = false;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _runtimeError = error.message ?? 'Could not read runtime diagnostics.';
        _loadingRuntime = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _runtimeError = 'Runtime diagnostics are only available on Android.';
        _loadingRuntime = false;
      });
    }
  }

  Future<void> _loadDevice() async {
    if (mounted) {
      setState(() => _loadingDevice = true);
    }
    try {
      final data = await nativeChannel.invokeMapMethod<String, dynamic>(
        'deviceInfo',
      );
      if (!mounted) return;
      setState(() {
        _device = data ?? const {};
        _loadingDevice = false;
      });
    } on PlatformException {
      if (mounted) setState(() => _loadingDevice = false);
    } on MissingPluginException {
      if (mounted) setState(() => _loadingDevice = false);
    }
  }

  Future<void> _loadCookies() async {
    if (mounted) {
      setState(() => _loadingCookies = true);
    }
    try {
      final status = await widget.api.cookies();
      if (!mounted) return;
      setState(() {
        _cookies = status;
        _loadingCookies = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _loadingCookies = false);
      _snack(error.message);
    } catch (_) {
      if (mounted) setState(() => _loadingCookies = false);
    }
  }

  Future<void> _importCookies() async {
    if (_cookiesBusy) return;
    setState(() => _cookiesBusy = true);
    try {
      final result = await nativeChannel.invokeMapMethod<String, dynamic>(
        'importCookies',
      );
      if (!mounted) return;
      if (result == null || result['cancelled'] == true) return;
      await _loadCookies();
      final name = result['name']?.toString() ?? 'cookies.txt';
      final bytes = (result['bytes'] as num?)?.toInt() ?? 0;
      _snack('Imported $name (${formatBytes(bytes)})');
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not import cookies.txt.');
    } on MissingPluginException {
      _snack('Cookie import is only available on Android.');
    } finally {
      if (mounted) setState(() => _cookiesBusy = false);
    }
  }

  Future<void> _removeCookies() async {
    if (_cookiesBusy) return;
    setState(() => _cookiesBusy = true);
    try {
      final deleted = await widget.api.deleteCookies();
      await _loadCookies();
      _snack(deleted ? 'Cookies removed' : 'No cookies file was present.');
    } on ApiException catch (error) {
      _snack(error.message);
    } catch (error) {
      _snack('Could not remove cookies: $error');
    } finally {
      if (mounted) setState(() => _cookiesBusy = false);
    }
  }

  Future<void> _loadCatalog() async {
    if (_catalogLoading) return;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    try {
      final result = await nativeChannel.invokeMapMethod<String, dynamic>(
        'extractorCatalog',
        {'query': _catalogController.text.trim(), 'limit': 12},
      );
      if (!mounted) return;
      final rawMatches = result?['matches'];
      final matches = <Map<String, String>>[];
      if (rawMatches is List) {
        for (final item in rawMatches) {
          if (item is Map) {
            matches.add({
              'name': item['name']?.toString() ?? '',
              'description': item['description']?.toString() ?? '',
            });
          }
        }
      }
      setState(() {
        _extractorCount = (result?['count'] as num?)?.toInt();
        _matches = matches;
        _catalogLoading = false;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _catalogError = error.message ?? 'Could not query yt-dlp extractors.';
        _catalogLoading = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _catalogError = 'Extractor catalog is only available on Android.';
        _catalogLoading = false;
      });
    }
  }

  Future<void> _pingHost() async {
    if (_pinging) return;
    setState(() {
      _pinging = true;
      _pingResult = null;
      _pingError = null;
    });
    try {
      final reply = await nativeChannel.invokeMethod<String>('hostPing', {
        'message': _pingController.text.trim(),
      });
      if (!mounted) return;
      setState(() {
        _pingResult = reply ?? '';
        _pinging = false;
      });
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(() {
        _pingError = error.message ?? 'Host callback failed.';
        _pinging = false;
      });
    } on MissingPluginException {
      if (!mounted) return;
      setState(() {
        _pingError = 'Host callbacks are only available on Android.';
        _pinging = false;
      });
    }
  }

  Future<void> _sendTestNotification() async {
    if (_sendingNotification) return;
    setState(() => _sendingNotification = true);
    try {
      final result = await nativeChannel.invokeMapMethod<String, dynamic>(
        'sendTestNotification',
        {
          'title': 'PocketTube engine is ready',
          'text': 'Python 3.14 + yt-dlp are running on-device.',
        },
      );
      if (!mounted) return;
      final allowed = result?['allowed'] == true;
      final sent = result?['sent'] == true;
      setState(() {
        _notificationMessage = sent
            ? 'Status notification posted.'
            : allowed
            ? 'Notification channel ready, but posting returned false.'
            : 'Notifications are blocked; allow POST_NOTIFICATIONS in system settings.';
      });
      await _loadDevice();
    } on PlatformException catch (error) {
      if (!mounted) return;
      setState(
        () => _notificationMessage = error.message ?? 'Notification failed.',
      );
    } on MissingPluginException {
      if (!mounted) return;
      setState(
        () => _notificationMessage =
            'Notifications are only available on Android.',
      );
    } finally {
      if (mounted) setState(() => _sendingNotification = false);
    }
  }

  Future<void> _copyText(String label, String text) async {
    if (text.isEmpty) return;
    try {
      final copied = await nativeChannel.invokeMethod<bool>('copyText', {
        'text': text,
      });
      _snack(copied == true ? '$label copied' : 'Could not copy $label.');
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not copy $label.');
    } on MissingPluginException {
      _snack('Copying is only available on Android.');
    }
  }

  Future<void> _shareText(String title, String text) async {
    if (text.isEmpty) return;
    try {
      final shared = await nativeChannel.invokeMethod<bool>('shareText', {
        'text': text,
        'title': title,
        'mime': 'text/plain',
      });
      if (shared != true) _snack('No app can share text on this device.');
    } on PlatformException catch (error) {
      _snack(error.message ?? 'Could not share diagnostics.');
    } on MissingPluginException {
      _snack('Sharing text is only available on Android.');
    }
  }

  String _value(String key) => _device[key]?.toString() ?? '—';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return RefreshIndicator(
      onRefresh: _refreshAll,
      color: Palette.accent,
      backgroundColor: Palette.surfaceHigh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          const Text(
            'Engine & droidpy',
            style: TextStyle(
              fontSize: 23,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.3,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'Peek under the hood: payload diagnostics, platform extras, SAF cookies, typed Kotlin bindings and controlled Python-to-Java callbacks.',
            style: TextStyle(
              color: Colors.white60,
              fontSize: 13.5,
              height: 1.35,
            ),
          ),
          const SizedBox(height: 18),
          _buildRuntimeCard(),
          const SizedBox(height: 14),
          _buildDeviceCard(),
          const SizedBox(height: 14),
          _buildCookiesCard(),
          const SizedBox(height: 14),
          _buildCatalogCard(),
          const SizedBox(height: 14),
          _buildHostCard(),
          const SizedBox(height: 14),
          _buildPlatformCard(),
        ],
      ),
    );
  }

  Widget _buildRuntimeCard() {
    return _SectionCard(
      icon: Icons.memory_rounded,
      title: 'Runtime diagnostics',
      subtitle: 'DroidpyDiagnostics + generated YtdlpCore.diagnostics()',
      children: [
        if (_loadingRuntime)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Center(child: CircularProgressIndicator(strokeWidth: 2.2)),
          )
        else if (_runtimeError != null)
          _ErrorNote(_runtimeError!)
        else ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Palette.background.withValues(alpha: 0.65),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Palette.outline),
            ),
            child: SelectableText(
              _report,
              style: const TextStyle(
                fontFamily: 'monospace',
                fontSize: 11.5,
                height: 1.45,
                color: Color(0xFFDCE6F5),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 6,
            children: [
              _Pill(
                icon: Icons.bolt_rounded,
                label:
                    'typed yt-dlp ${_typedVersion.isEmpty ? '…' : _typedVersion}',
              ),
              _Pill(
                icon: Icons.check_circle_outline_rounded,
                label: _typedInitialized
                    ? 'typed client ready'
                    : 'typed client idle',
              ),
              if (_openHandles != null)
                _Pill(
                  icon: Icons.link_rounded,
                  label: 'open handles $_openHandles',
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () => _copyText('Diagnostics', _report),
                icon: const Icon(Icons.copy_all_rounded, size: 17),
                label: const Text('Copy report'),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _shareText('PocketTube runtime report', _report),
                icon: const Icon(Icons.ios_share_rounded, size: 17),
                label: const Text('Share report'),
              ),
              OutlinedButton.icon(
                onPressed: () => _copyText('Diagnostics JSON', _coreJson),
                icon: const Icon(Icons.data_object_rounded, size: 17),
                label: const Text('Copy JSON'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildDeviceCard() {
    final charging = _device['charging'] == true;
    final battery = _device['battery'];
    return _SectionCard(
      icon: Icons.phone_android_rounded,
      title: 'Device & platform extras',
      subtitle: 'Generated DroidpyDevice + DroidpyPermissions helpers',
      children: [
        if (_loadingDevice)
          const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
        else ...[
          _InfoRow('Model', '${_value('manufacturer')} ${_value('model')}'),
          _InfoRow('Android', '${_value('android')} · API ${_value('sdkInt')}'),
          _InfoRow(
            'App',
            '${_value('appVersion')} (${_value('appVersionCode')})',
          ),
          _InfoRow('Network', _value('network')),
          _InfoRow(
            'Battery',
            battery == null || battery == -1
                ? 'unknown'
                : '$battery%${charging ? ' · charging' : ''}',
          ),
          _InfoRow(
            'Notifications',
            _device['notificationsAllowed'] == true
                ? 'allowed'
                : 'blocked / not granted',
          ),
        ],
      ],
    );
  }

  Widget _buildCookiesCard() {
    final status = _cookies;
    final present = status?.present == true;
    return _SectionCard(
      icon: Icons.cookie_outlined,
      title: 'Cookies for private sites',
      subtitle:
          'SAF picker -> DroidpyDocuments.copyToFile -> yt-dlp cookiefile',
      children: [
        if (_loadingCookies)
          const Center(child: CircularProgressIndicator(strokeWidth: 2.2))
        else
          Row(
            children: [
              Icon(
                present ? Icons.verified_rounded : Icons.cookie_outlined,
                size: 18,
                color: present ? Palette.accent : Colors.white38,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  present
                      ? 'cookies.txt · ${formatBytes(status?.bytes)}'
                            '${(status?.modifiedAt ?? 0) > 0 ? ' · ${relativeTime(status!.modifiedAt)}' : ''}'
                      : 'No cookies file imported.',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ],
          ),
        const SizedBox(height: 10),
        const Text(
          'Import a Netscape cookies.txt exported from a browser. It stays inside the app\'s private filesDir/ytdlp directory and is passed to yt-dlp through cookiefile for login-gated sites.',
          style: TextStyle(color: Colors.white54, fontSize: 12.2, height: 1.35),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            FilledButton.icon(
              onPressed: _cookiesBusy ? null : _importCookies,
              icon: const Icon(Icons.file_open_rounded, size: 17),
              label: const Text('Import cookies.txt'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
            ),
            OutlinedButton.icon(
              onPressed: (_cookiesBusy || !present) ? null : _removeCookies,
              icon: const Icon(Icons.delete_sweep_outlined, size: 17),
              label: const Text('Remove'),
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildCatalogCard() {
    return _SectionCard(
      icon: Icons.hub_outlined,
      title: 'yt-dlp extractor catalog',
      subtitle: 'Generated Kotlin YtdlpClient typed bindings (no HTTP)',
      children: [
        const Text(
          'Search the extractor classes shipped inside the embedded yt-dlp wheel. This is a direct JNI call through the generated Kotlin client, not the loopback service.',
          style: TextStyle(color: Colors.white54, fontSize: 12.2, height: 1.35),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _catalogController,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _loadCatalog(),
          decoration: const InputDecoration(
            hintText: 'youtube, bilibili, twitter…',
            prefixIcon: Icon(Icons.search_rounded),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _catalogLoading ? null : _loadCatalog,
              icon: _catalogLoading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.travel_explore_rounded, size: 18),
              label: Text(_catalogLoading ? 'Importing…' : 'Search catalog'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
            ),
            const SizedBox(width: 10),
            if (_extractorCount != null)
              _Pill(
                icon: Icons.extension_rounded,
                label: '$_extractorCount extractors',
              ),
          ],
        ),
        if (_catalogError != null) ...[
          const SizedBox(height: 10),
          _ErrorNote(_catalogError!),
        ],
        if (_matches.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final match in _matches)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 6),
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
              decoration: BoxDecoration(
                color: Palette.background.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: Palette.outline.withValues(alpha: 0.7),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    match['name'] ?? '',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 12.5,
                      color: Palette.cyan,
                    ),
                  ),
                  if ((match['description'] ?? '').isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        match['description']!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11.5,
                          height: 1.3,
                        ),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ],
    );
  }

  Widget _buildHostCard() {
    return _SectionCard(
      icon: Icons.compare_arrows_rounded,
      title: 'Python → Java host callback',
      subtitle: 'droidpy_android.call_host("pockettube", "ping", …)',
      children: [
        const Text(
          'droidpy keeps Java interop explicit: Python can only call the named host registered by the app. The host handler returns the Android device model through the generated YtdlpClient.hostPing binding.',
          style: TextStyle(color: Colors.white54, fontSize: 12.2, height: 1.35),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pingController,
          decoration: const InputDecoration(
            hintText: 'Message for the Java host',
            prefixIcon: Icon(Icons.chat_bubble_outline_rounded),
          ),
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: _pinging ? null : _pingHost,
          icon: _pinging
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.call_received_rounded, size: 18),
          label: Text(_pinging ? 'Calling Java…' : 'Call Java host'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
        ),
        if (_pingResult != null) ...[
          const SizedBox(height: 10),
          _ResultNote(icon: Icons.check_circle_rounded, text: _pingResult!),
        ],
        if (_pingError != null) ...[
          const SizedBox(height: 10),
          _ErrorNote(_pingError!),
        ],
      ],
    );
  }

  Widget _buildPlatformCard() {
    return _SectionCard(
      icon: Icons.notifications_active_outlined,
      title: 'Platform actions',
      subtitle: 'DroidpyNotifications channel-aware notification',
      children: [
        const Text(
          'Post a normal status notification through the generated notifications extra. The download foreground service keeps its own Cancel-action notification; Android 13+ requires POST_NOTIFICATIONS.',
          style: TextStyle(color: Colors.white54, fontSize: 12.2, height: 1.35),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          onPressed: _sendingNotification ? null : _sendTestNotification,
          icon: _sendingNotification
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.notifications_rounded, size: 18),
          label: const Text('Send status notification'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
        ),
        if (_notificationMessage != null) ...[
          const SizedBox(height: 10),
          _ResultNote(
            icon: Icons.info_outline_rounded,
            text: _notificationMessage!,
          ),
        ],
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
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
              Icon(icon, size: 19, color: Palette.accent),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 102,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 12.5),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Palette.accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: Palette.accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Palette.accent),
          const SizedBox(width: 5),
          Text(
            label,
            style: const TextStyle(
              color: Palette.accent,
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _ErrorNote extends StatelessWidget {
  const _ErrorNote(this.message);

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Palette.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Palette.danger.withValues(alpha: 0.3)),
      ),
      child: Text(
        message,
        style: const TextStyle(
          color: Color(0xFFFFC4C4),
          fontSize: 12,
          height: 1.35,
        ),
      ),
    );
  }
}

class _ResultNote extends StatelessWidget {
  const _ResultNote({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Palette.accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Palette.accent.withValues(alpha: 0.25)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: Palette.accent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Color(0xFFD8EFFF),
                fontSize: 12.2,
                height: 1.35,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
