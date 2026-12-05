import 'package:hugeicons/hugeicons.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:localmind/core/services/gallery_service.dart';
import 'package:localmind/core/services/share_service.dart';
import 'package:localmind/core/utils/safe_file_picker.dart';
import 'package:path/path.dart' as p;

void showImagePreview(BuildContext context, String path) {
  showDialog<void>(
    context: context,
    useSafeArea: false,
    builder: (context) => _ImagePreviewDialog(path: path),
  );
}

/// Saves [path] to the gallery, or offers a file save where that isn't
/// possible; says how it went in a snackbar.
Future<void> saveImageToGallery(
  BuildContext context,
  String path, {
  Future<bool> Function(String path) saveToGallery = GalleryService.saveImage,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (await saveToGallery(path)) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('Saved to Pictures/LocalMind')),
    );
    return;
  }
  if (!context.mounted) return;
  final file = File(path);
  if (!await file.exists()) {
    messenger?.showSnackBar(
      const SnackBar(content: Text('The picture file is missing')),
    );
    return;
  }
  final saved = await SafeFilePicker.saveFile(
    fileName: GalleryService.galleryNameFor(path, DateTime.now()),
    bytes: await file.readAsBytes(),
    allowedExtensions: [p.extension(path).replaceFirst('.', '')],
  );
  if (saved != null) {
    messenger?.showSnackBar(const SnackBar(content: Text('Saved')));
  }
}

class _ImagePreviewDialog extends StatelessWidget {
  const _ImagePreviewDialog({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const HugeIcon(
            icon: HugeIcons.strokeRoundedCancel01,
            color: Colors.white,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            key: const ValueKey('image_preview_share'),
            tooltip: 'Share',
            icon: const HugeIcon(
              icon: HugeIcons.strokeRoundedShare08,
              color: Colors.white,
            ),
            onPressed: () {
              final box = context.findRenderObject() as RenderBox?;
              ShareService.shareFiles([
                path,
              ], origin: box == null ? null : Offset.zero & box.size);
            },
          ),
          IconButton(
            key: const ValueKey('image_preview_save'),
            tooltip: 'Save to gallery',
            icon: const HugeIcon(
              icon: HugeIcons.strokeRoundedDownload04,
              color: Colors.white,
            ),
            onPressed: () => saveImageToGallery(context, path),
          ),
        ],
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 8,
          child: Image.file(File(path)),
        ),
      ),
    );
  }
}
