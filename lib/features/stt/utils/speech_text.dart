/// Recognized speech without punctuation in front of the first word. The
/// recognizer can open with a comma, e.g. ", what's my morning briefing"
/// when the words before it (an assistant hotword) were cut off.
String cleanRecognizedSpeech(String words) =>
    words.replaceFirst(RegExp(r'^[\s,.;:!?，。、；：！？]+'), '');
