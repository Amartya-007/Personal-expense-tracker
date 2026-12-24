import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';
import '../../core/utils/receipt_paths.dart';

/// A receipt picture from a stored receipt path (relative, or a legacy
/// absolute one). Caches path resolution and existence check so parent
/// rebuilds do not flicker or repeat disk I/O. Decodes at drawing size
/// ([decodeWidth] in logical pixels).
class ReceiptImage extends StatefulWidget {
  final String storedPath;
  final double? width;
  final double? height;
  final double? decodeWidth;
  final BoxFit fit;
  final Color? iconColor;

  const ReceiptImage({
    super.key,
    required this.storedPath,
    this.width,
    this.height,
    this.decodeWidth,
    this.fit = BoxFit.cover,
    this.iconColor,
  });

  @override
  State<ReceiptImage> createState() => _ReceiptImageState();
}

class _ReceiptImageState extends State<ReceiptImage> {
  late Future<File?> _fileFuture;

  @override
  void initState() {
    super.initState();
    _fileFuture = _resolveFile(widget.storedPath);
  }

  @override
  void didUpdateWidget(covariant ReceiptImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.storedPath != widget.storedPath) {
      _fileFuture = _resolveFile(widget.storedPath);
    }
  }

  Future<File?> _resolveFile(String storedPath) async {
    try {
      final path = await ReceiptPaths.resolve(storedPath);
      final file = File(path);
      return await file.exists() ? file : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final cacheWidth = widget.decodeWidth == null
        ? null
        : (widget.decodeWidth! * MediaQuery.devicePixelRatioOf(context))
              .round();

    final placeholder = Container(
      width: widget.width,
      height: widget.height,
      color: p.surface2,
      alignment: Alignment.center,
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: p.primary),
      ),
    );

    final broken = Container(
      width: widget.width,
      height: widget.height,
      color: p.surface2,
      alignment: Alignment.center,
      child: Icon(
        Icons.broken_image_outlined,
        color: widget.iconColor ?? p.muted,
      ),
    );

    return FutureBuilder<File?>(
      future: _fileFuture,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return placeholder;
        }
        final file = snap.data;
        if (file == null) {
          return broken;
        }
        return Image.file(
          file,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: cacheWidth,
          frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
            if (wasSynchronouslyLoaded || frame != null) {
              return child;
            }
            return placeholder;
          },
          errorBuilder: (_, __, ___) => broken,
        );
      },
    );
  }
}
