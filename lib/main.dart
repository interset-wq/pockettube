import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'api.dart';
import 'download_tab.dart';
import 'engine_tab.dart';
import 'library_tab.dart';
import 'palette.dart';

const MethodChannel _channel = MethodChannel(
  'dev.intersetwq.pockettube/native',
);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PocketTubeApp());
}

class PocketTubeApp extends StatelessWidget {
  const PocketTubeApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ColorScheme.fromSeed(
      seedColor: Palette.accent,
      brightness: Brightness.dark,
    );
    final scheme = base.copyWith(
      primary: Palette.accent,
      onPrimary: Colors.white,
      secondary: Palette.cyan,
      onSecondary: const Color(0xFF04252B),
      surface: Palette.surface,
      surfaceContainer: Palette.surfaceHigh,
      surfaceContainerHigh: Palette.surfaceTop,
      surfaceContainerHighest: const Color(0xFF232C3D),
      outline: Palette.outline,
      error: Palette.danger,
    );
    return MaterialApp(
      title: 'PocketTube',
      debugShowCheckedModeBanner: false,
      themeMode: ThemeMode.dark,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: scheme,
        scaffoldBackgroundColor: Palette.background,
        appBarTheme: const AppBarTheme(
          backgroundColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: Palette.surface,
          indicatorColor: Palette.accent.withValues(alpha: 0.18),
          height: 68,
          labelTextStyle: WidgetStateProperty.resolveWith(
            (states) => TextStyle(
              fontSize: 12,
              fontWeight: states.contains(WidgetState.selected)
                  ? FontWeight.w700
                  : FontWeight.w500,
              color: states.contains(WidgetState.selected)
                  ? Colors.white
                  : Colors.white60,
            ),
          ),
          iconTheme: WidgetStateProperty.resolveWith(
            (states) => IconThemeData(
              color: states.contains(WidgetState.selected)
                  ? Palette.accent
                  : Colors.white60,
            ),
          ),
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Palette.surfaceHigh,
          hintStyle: const TextStyle(color: Colors.white38),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 16,
            vertical: 16,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Palette.outline),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Palette.outline),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: const BorderSide(color: Palette.accent, width: 1.4),
          ),
        ),
        dialogTheme: const DialogThemeData(
          backgroundColor: Palette.surfaceTop,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(22)),
          ),
        ),
        bottomSheetTheme: const BottomSheetThemeData(
          backgroundColor: Palette.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
        ),
      ),
      home: const _BootstrapGate(),
    );
  }
}

class CoreSession {
  const CoreSession({required this.api, required this.health});

  final YtdlpApi api;
  final CoreHealth health;
}

class _BootstrapGate extends StatefulWidget {
  const _BootstrapGate();

  @override
  State<_BootstrapGate> createState() => _BootstrapGateState();
}

class _BootstrapGateState extends State<_BootstrapGate> {
  CoreSession? _session;
  Object? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    YtdlpApi? api;
    try {
      final result = await _channel.invokeMapMethod<String, dynamic>(
        'startCore',
      );
      if (result == null) {
        throw StateError('The native bridge returned no data.');
      }
      final port = (result['port'] as num).toInt();
      final token = result['token'] as String;
      api = YtdlpApi(port: port, token: token);
      final health = await api.health();
      if (!mounted) {
        api.close();
        return;
      }
      setState(() {
        _session = CoreSession(api: api!, health: health);
        _loading = false;
      });
    } catch (error) {
      api?.close();
      if (!mounted) return;
      setState(() {
        _error = error;
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = _session;
    if (session != null) return HomeShell(session: session);
    if (_loading) return const _BootView();
    return _BootErrorView(error: _error, onRetry: _boot);
  }
}

class _BootView extends StatelessWidget {
  const _BootView();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF131824), Palette.background],
          ),
        ),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(32),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 86,
                  height: 86,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(26),
                    gradient: const LinearGradient(
                      colors: [Palette.accent, Palette.accentWarm],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Palette.accent.withValues(alpha: 0.35),
                        blurRadius: 32,
                        offset: const Offset(0, 12),
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    size: 54,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'PocketTube',
                  style: TextStyle(
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Waking up Python & yt-dlp on your device…',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60, fontSize: 14),
                ),
                const SizedBox(height: 28),
                const SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.6,
                    color: Palette.accent,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BootErrorView extends StatelessWidget {
  const _BootErrorView({required this.error, required this.onRetry});

  final Object? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  size: 56,
                  color: Palette.danger,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Could not start the engine',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 8),
                const Text(
                  'The embedded Python service did not come up. The details below help diagnose the build.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white60,
                    fontSize: 13.5,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Palette.surfaceHigh,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Palette.outline),
                  ),
                  child: SelectableText(
                    '$error',
                    style: const TextStyle(
                      fontFamily: 'monospace',
                      fontSize: 12,
                      color: Color(0xFFFFB4B4),
                      height: 1.4,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Try again'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.session});

  final CoreSession session;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  final GlobalKey<LibraryTabState> _libraryKey = GlobalKey<LibraryTabState>();
  int _index = 0;

  void _refreshLibrary() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _libraryKey.currentState?.refreshNow();
    });
  }

  void _handleDownloadStarted(DownloadJob job) {
    if (!mounted) return;
    setState(() => _index = 1);
    _refreshLibrary();
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      const SnackBar(
        content: Text(
          'Download started — follow its progress in your Library.',
        ),
      ),
    );
  }

  void _showAbout() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _AboutSheet(health: widget.session.health),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(11),
                gradient: const LinearGradient(
                  colors: [Palette.accent, Palette.accentWarm],
                ),
              ),
              child: const Icon(
                Icons.play_arrow_rounded,
                size: 25,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 10),
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'PocketTube',
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.2,
                  ),
                ),
                Text(
                  'yt-dlp in your pocket',
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white54,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'About',
            onPressed: _showAbout,
            icon: const Icon(Icons.info_outline_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Stack(
        children: [
          Positioned(
            top: -140,
            right: -90,
            child: IgnorePointer(
              child: Container(
                width: 300,
                height: 300,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Palette.accent.withValues(alpha: 0.16),
                      Palette.accent.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IndexedStack(
            index: _index,
            children: [
              DownloadTab(
                api: widget.session.api,
                onDownloadStarted: _handleDownloadStarted,
              ),
              LibraryTab(key: _libraryKey, api: widget.session.api),
              EngineTab(api: widget.session.api),
            ],
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (value) {
          setState(() => _index = value);
          if (value == 1) _refreshLibrary();
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.travel_explore_outlined),
            selectedIcon: Icon(Icons.travel_explore_rounded),
            label: 'Download',
          ),
          NavigationDestination(
            icon: Icon(Icons.video_library_outlined),
            selectedIcon: Icon(Icons.video_library_rounded),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.developer_board_outlined),
            selectedIcon: Icon(Icons.developer_board_rounded),
            label: 'Engine',
          ),
        ],
      ),
    );
  }
}

class _AboutSheet extends StatelessWidget {
  const _AboutSheet({required this.health});

  final CoreHealth health;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'About PocketTube',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 6),
            const Text(
              'A demo Android app whose whole download engine is Python: yt-dlp packaged into a self-contained AAR by droidpy.',
              style: TextStyle(
                color: Colors.white60,
                fontSize: 13.5,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 16),
            _AboutRow(
              label: 'yt-dlp',
              value: health.ytDlp.isEmpty ? 'unknown' : health.ytDlp,
            ),
            _AboutRow(label: 'Python', value: health.python),
            _AboutRow(label: 'Core version', value: health.version),
            _AboutRow(
              label: 'ffmpeg',
              value: health.ffmpeg ? 'available' : 'not bundled',
            ),
            const SizedBox(height: 16),
            const Text(
              'Good to know',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const _Note(
              Icons.lock_outline_rounded,
              'Everything runs on-device. No server, no upload, no account.',
            ),
            const _Note(
              Icons.merge_type_rounded,
              'No ffmpeg: only single-file video+audio or audio-only formats are downloadable. Sites that split streams (YouTube, Bilibili) hide those formats here.',
            ),
            const _Note(
              Icons.javascript_outlined,
              'No JavaScript runtime: some sites need one to unlock formats and may fail or expose fewer qualities.',
            ),
            const _Note(
              Icons.developer_board_outlined,
              'The Engine tab shows droidpy diagnostics, device extras, cookies import, typed Kotlin bindings and the Python-to-Java callback demo.',
            ),
            const _Note(
              Icons.gavel_rounded,
              'Download only what you have the right to save, and respect each site\'s terms of service.',
            ),
          ],
        ),
      ),
    );
  }
}

class _AboutRow extends StatelessWidget {
  const _AboutRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          SizedBox(
            width: 108,
            child: Text(
              label,
              style: const TextStyle(color: Colors.white54, fontSize: 13),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 13.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.icon, this.text);

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 17, color: Palette.cyan),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 12.5,
                height: 1.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
