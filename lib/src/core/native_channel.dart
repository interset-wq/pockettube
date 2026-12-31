import 'package:flutter/services.dart';

/// Method channel exposed by `MainActivity` for droidpy extras and playback.
const MethodChannel nativeChannel = MethodChannel(
  'dev.intersetwq.pockettube/native',
);
