import 'package:flutter/material.dart';

import '../../../core/theme/app_motion.dart';
import '../../../core/theme/app_palette.dart';
import '../../../domain/tiffin/tiffin_types.dart';

/// Design tokens shared by every Tiffin screen.
///
/// Colours come from [AppPalette]. This file only adds what Tiffin needs on
/// top: layout constants, one radius family, status styling and motion
/// helpers. Spacing follows an 8-point grid (4 when needed).
class TiffinTokens {
  TiffinTokens._();

  /// Horizontal screen padding.
  static const double page = 20;

  /// Gap between major sections.
  static const double section = 24;

  /// Radii: controls, grouped surfaces, sheets.
  static const double rControl = 12;
  static const double rSurface = 20;
  static const double rSheet = 28;

  /// Minimum interactive size.
  static const double minTap = 48;

  /// Wide screens keep a readable column.
  static const double maxWidth = 640;

  /// Bottom padding for scrollables: system inset plus breathing room.
  static double bottomPad(BuildContext context) =>
      MediaQuery.paddingOf(context).bottom + 32;
}

/// Zero when the user asked the system to reduce motion.
Duration tiffinMotion(BuildContext context, [Duration d = AppMotion.fast]) =>
    MediaQuery.disableAnimationsOf(context) ? Duration.zero : d;

/// Hairline border colour used on every grouped surface.
Color tiffinHairline(AppPalette p) =>
    p.border.withValues(alpha: p.isDark ? 0.9 : 1);

/// Flat grouped surface: fill + 1px hairline, no shadow, no gradient.
BoxDecoration tiffinSurface(AppPalette p, {double? radius, Color? color}) =>
    BoxDecoration(
      color: color ?? p.surface,
      borderRadius: BorderRadius.circular(radius ?? TiffinTokens.rSurface),
      border: Border.all(color: tiffinHairline(p)),
    );

/// Status presentation. Each status has its own colour, icon and label so
/// colour is never the only signal.
extension TiffinStatusStyle on MealStatus {
  String get label => switch (this) {
    MealStatus.taken => 'Taken',
    MealStatus.skipped => 'Skipped',
    MealStatus.pending => 'Pending',
    MealStatus.cancelled => 'Cancelled',
  };

  IconData get icon => switch (this) {
    MealStatus.taken => Icons.check_circle_rounded,
    MealStatus.skipped => Icons.skip_next_rounded,
    MealStatus.pending => Icons.radio_button_unchecked_rounded,
    MealStatus.cancelled => Icons.block_rounded,
  };

  /// Foreground-safe colour (>= 4.5:1 on the surface in both themes).
  Color color(AppPalette p) => switch (this) {
    MealStatus.taken => p.income,
    // The brand gold is too light for text on white, so light mode uses a
    // darker amber.
    MealStatus.skipped => p.isDark ? p.secondary : const Color(0xFF8A5400),
    MealStatus.pending => p.muted,
    MealStatus.cancelled => p.expense,
  };

  Color tint(AppPalette p) =>
      color(p).withValues(alpha: p.isDark ? 0.20 : 0.12);
}

/// Section label used above grouped content (sentence case, quiet).
class TiffinSectionLabel extends StatelessWidget {
  const TiffinSectionLabel(this.text, {super.key, this.trailing});
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                text,
                style: TextStyle(
                  color: p.muted,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// Bottom-sheet scaffold for Tiffin: title row, scrollable body, and a footer
/// that stays above the keyboard and the system navigation bar.
Future<T?> showTiffinSheet<T>(
  BuildContext context, {
  required String title,
  required WidgetBuilder bodyBuilder,
  WidgetBuilder? footerBuilder,
  bool selfScrolling = false,
}) {
  FocusManager.instance.primaryFocus?.unfocus();
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final p = ctx.palette;
      final media = MediaQuery.of(ctx);
      return AnimatedPadding(
        duration: tiffinMotion(ctx),
        padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
        child: Container(
          constraints: BoxConstraints(maxHeight: media.size.height * 0.92),
          decoration: BoxDecoration(
            color: p.surface,
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(TiffinTokens.rSheet),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 8),
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: p.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(TiffinTokens.page, 16, 8, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: TextStyle(
                            color: p.ink,
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Close',
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: selfScrolling
                    ? bodyBuilder(ctx)
                    : SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(
                          TiffinTokens.page,
                          4,
                          TiffinTokens.page,
                          16,
                        ),
                        child: bodyBuilder(ctx),
                      ),
              ),
              if (footerBuilder != null)
                Container(
                  padding: EdgeInsets.fromLTRB(
                    TiffinTokens.page,
                    12,
                    TiffinTokens.page,
                    12 +
                        (media.viewInsets.bottom > 0
                            ? 0
                            : media.viewPadding.bottom),
                  ),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: tiffinHairline(p))),
                  ),
                  child: footerBuilder(ctx),
                ),
            ],
          ),
        ),
      );
    },
  );
}
