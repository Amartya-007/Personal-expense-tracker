import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/database/database_helper.dart';
import '../../../core/theme/app_theme.dart';

/// Shown instead of the app when the database cannot be opened safely. It
/// has no delete or reset action: the data is never touched from here.
class StartupErrorScreen extends StatelessWidget {
  final Object error;

  /// Tries to open the database again. Null when retrying cannot help (a
  /// database from a newer app version).
  final VoidCallback? onRetry;

  const StartupErrorScreen({super.key, required this.error, this.onRetry});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDowngrade = error is DatabaseDowngradeException;
    final isLocked = error is DatabaseLockedException;
    final title = isDowngrade
        ? 'Update ${AppConstants.appName}'
        : isLocked
        ? 'Your data is busy'
        : 'Unable to start ${AppConstants.appName}';
    final message = isDowngrade
        ? 'This data was created by a newer version of ${AppConstants.appName}. '
              'Update the app to open it. Your data was not changed.'
        : isLocked
        ? 'Another task is still using your data, so it could not be opened. '
              'Nothing was changed or deleted. Try again in a moment.'
        : 'MyKhata could not open its local data or settings. Your existing '
              'data was not changed. Try again in a moment.';

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  isDowngrade
                      ? Icons.system_update_outlined
                      : Icons.hourglass_empty_rounded,
                  size: 48,
                  color: theme.colorScheme.primary,
                ),
                const SizedBox(height: 16),
                Text(
                  title,
                  style: theme.textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  message,
                  style: theme.textTheme.bodyMedium,
                  textAlign: TextAlign.center,
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 24),
                  FilledButton(
                    onPressed: onRetry,
                    child: const Text('Try again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Minimal app shell for [StartupErrorScreen], used before the main app (and
/// its providers) can start.
class StartupErrorApp extends StatelessWidget {
  final Object error;
  final VoidCallback? onRetry;

  const StartupErrorApp({super.key, required this.error, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      home: StartupErrorScreen(error: error, onRetry: onRetry),
    );
  }
}
