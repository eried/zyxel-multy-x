import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Friendly, compact failure state for every screen that talks to the
/// router. Replaces the old pattern of dropping a raw ZapiTransportError
/// into a SelectableText inside a big red errorContainer card, which
/// surfaced the Kotlin/Java stacktrace from the native XMPP bridge and
/// filled the whole screen with alarming red.
///
/// Keep it the only error presenter the app uses. If something new fails
/// in a new way, teach the headline map here, not the screen.
class RouterErrorView extends StatelessWidget {
  const RouterErrorView({
    super.key,
    required this.error,
    required this.onRetry,
    this.compact = false,
  });

  final String error;
  final VoidCallback onRetry;

  /// Inline variant: no icon, tighter padding. For small sections of a
  /// larger screen (e.g. the "Devices on your network" list when a
  /// read fails but the rest of the screen is still valid).
  final bool compact;

  String get _headline {
    final e = error.toLowerCase();
    if (e.contains('failed to connect') ||
        e.contains('sockettimeout') ||
        e.contains('connection refused') ||
        e.contains('unreachable')) {
      return "Can't reach the router.";
    }
    if (e.contains('authentication') ||
        e.contains('sasl') ||
        e.contains('not-authorized')) {
      return 'Router refused the login.';
    }
    if (e.contains('timeout')) {
      return 'Router took too long to answer.';
    }
    if (e.contains('empty data') || e.contains('malformed')) {
      return "Router sent an answer the app didn't understand.";
    }
    return 'Something went wrong talking to the router.';
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final child = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!compact) ...[
          Icon(Icons.cloud_off, size: 48, color: c.onSurfaceVariant),
          const SizedBox(height: 16),
        ],
        Text(_headline,
            style: compact
                ? Theme.of(context).textTheme.titleSmall
                : Theme.of(context).textTheme.titleMedium,
            textAlign: TextAlign.center),
        const SizedBox(height: 8),
        Text('Check the Wi-Fi and try again.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: c.onSurfaceVariant),
            textAlign: TextAlign.center),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () => _showDetailsDialog(context, error),
          icon: Icon(Icons.info_outline, size: 18, color: c.onSurfaceVariant),
          label: Text('View details',
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: c.onSurfaceVariant)),
        ),
      ],
    );

    return SingleChildScrollView(
      padding: compact
          ? const EdgeInsets.all(16)
          : const EdgeInsets.fromLTRB(24, 48, 24, 24),
      child: child,
    );
  }
}

/// Error-details dialog triggered from [RouterErrorView]. Shows the full
/// exception toString + stacktrace in a scrollable, monospaced block with
/// one "Copy" button that puts everything on the clipboard so the user
/// can paste into a bug report without squinting at the phone screen.
void _showDetailsDialog(BuildContext context, String error) {
  showDialog<void>(
    context: context,
    builder: (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return AlertDialog(
        title: const Text('Error details'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 420, maxWidth: 480),
          child: Scrollbar(
            child: SingleChildScrollView(
              child: SelectableText(
                error,
                style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  color: cs.onSurface,
                ),
              ),
            ),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: error));
              if (!ctx.mounted) return;
              ScaffoldMessenger.of(ctx).showSnackBar(
                const SnackBar(
                  content: Text('Error copied to clipboard'),
                  duration: Duration(seconds: 2),
                ),
              );
            },
            icon: const Icon(Icons.copy, size: 18),
            label: const Text('Copy'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Done'),
          ),
        ],
      );
    },
  );
}
