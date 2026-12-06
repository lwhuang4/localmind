import 'package:flutter_tts/flutter_tts.dart';

FlutterTts? _shared;

/// The app's one FlutterTts. Each `FlutterTts()` re-registers the plugin's
/// channel handler, so the newest instance gets every start / progress /
/// completion event: a second one (a voice list, a preview) would leave the
/// reader's handlers deaf and a reading that never ends in the app.
FlutterTts get sharedFlutterTts => _shared ??= FlutterTts();
