import 'package:material_ui/material_ui.dart';

import '../core/api.dart';
import '../core/palette.dart';

class AboutSheet extends StatelessWidget {
  const AboutSheet({super.key, required this.health});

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
