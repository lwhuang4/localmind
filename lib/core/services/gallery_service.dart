import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Saves pictures to the phone's gallery (Pictures/LocalMind).
class GalleryService {
  GalleryService._();

  static const _channel = MethodChannel('localmind/gallery');

  static String mimeTypeFor(String path) =>
      switch (p.extension(path).toLowerCase()) {
        '.jpg' || '.jpeg' => 'image/jpeg',
        '.webp' => 'image/webp',
        '.gif' => 'image/gif',
        _ => 'image/png',
      };

  /// A gallery file name for [path], e.g. `LocalMind-20261204-182209.png`.
  static String galleryNameFor(String path, DateTime now) {
    final ext = p.extension(path).toLowerCase();
    String two(int v) => v.toString().padLeft(2, '0');
    final stamp =
        '${now.year}${two(now.month)}${two(now.day)}-'
        '${two(now.hour)}${two(now.minute)}${two(now.second)}';
    return 'LocalMind-$stamp${ext.isEmpty ? '.png' : ext}';
  }

  /// True when the picture is in the gallery; false when this device can't
  /// save there (the caller offers a file save instead).
  static Future<bool> saveImage(String path) async {
    if (!Platform.isAndroid || !await File(path).exists()) return false;
    try {
      return await _channel.invokeMethod<bool>('saveImage', {
            'path': path,
            'name': galleryNameFor(path, DateTime.now()),
            'mimeType': mimeTypeFor(path),
          }) ??
          false;
    } on PlatformException {
      return false;
    } on MissingPluginException {
      return false;
    }
  }
}
