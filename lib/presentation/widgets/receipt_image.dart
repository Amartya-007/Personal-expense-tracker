import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme/app_palette.dart';
import '../../core/utils/receipt_paths.dart';

/// A receipt picture from a stored receipt path (relative, or a legacy
/// absolute one). Resolves the path, shows an elegant loading placeholder,
/// and decodes at drawing size ([decodeWidth] in logical pixels).
class ReceiptImage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final p = context.palette;
    final cacheWidth = decodeWidth == null
        ? null
        : (decodeWidth! * MediaQuery.devicePixelRatioOf(context)).round();

    final placeholder = Container(
      width: width,
      height: height,
      color: p.surface2,
      alignment: Alignment.center,
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(strokeWidth: 2, color: p.primary),
      ),
    );

    final broken = Container(
      width: width,
      height: height,
      color: p.surface2,
      alignment: Alignment.center,
      child: Icon(Icons.broken_image_outlined, color: iconColor ?? p.muted),
    );

    return FutureBuilder<String>(
      future: ReceiptPaths.resolve(storedPath),
      builder: (context, snap) {
        if (!snap.hasData) {
          return placeholder;
        }
        final filePath = snap.data!;
        final file = File(filePath);

        return FutureBuilder<bool>(
          future: file.exists(),
          builder: (context, existsSnap) {
            if (!existsSnap.hasData) {
              return placeholder;
            }
            if (existsSnap.data != true) {
              return broken;
            }
            return Image.file(
              file,
              width: width,
              height: height,
              fit: fit,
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
      },
    );
  }
}
