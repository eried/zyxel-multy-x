// ignore: deprecated_member_use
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
/// One plain sentence for a failed router request. Used by the full
/// error view and by snackbars, so a failed save never shows a raw
/// exception.
/// True when the connection went away after the request was sent, so
/// the router may have acted on it without the app hearing back. Common
/// after writes that make the router reload its network settings.
bool answerWasLost(Object error) {
  final e = error.toString().toLowerCase();
  return e.contains('no data_model in reply') ||
      e.contains('connection reset') ||
      e.contains('connection abort') ||
      e.contains('broken pipe') ||
      e.contains('socket closed') ||
      e.contains('socket is closed');
}

String routerErrorHeadline(Object error) {
  final raw = error.toString();
  final e = raw.toLowerCase();
  if (e.contains('failed host lookup') ||
      e.contains('unable to resolve host')) {
    return 'No internet connection.';
  }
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
  if (answerWasLost(error)) {
    return 'The connection dropped before the router answered.';
  }
  if (e.contains('timeout')) {
    return 'Router took too long to answer.';
  }
  final code = RegExp(r'router error (\d+)').firstMatch(raw)?.group(1);
  if (code != null) return 'The router refused it (error $code).';
  if (e.contains('empty data') || e.contains('malformed')) {
    return "Router sent an answer the app didn't understand.";
  }
  return 'Something went wrong talking to the router.';
}

/// "Couldn't save. The router refused it (error 4991)."
String failureMessage(String what, Object error) {
  // The snackbar stays short; the full text goes to the log for bug
  // reports.
  debugPrint('[error] $what: $error');
  final lost = answerWasLost(error)
      ? ' It may still have gone through, refresh to check.'
      : '';
  return '$what. ${routerErrorHeadline(error)}$lost';
}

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

  String get _headline => routerErrorHeadline(error);

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final titleStyle = compact
        ? Theme.of(context).textTheme.titleSmall
        : Theme.of(context).textTheme.titleMedium;

    // Headline + inline (i) info button on one baseline. The button
    // opens a dialog with the full exception text and a Copy action
    // for bug reports; keeping it beside the headline instead of as
    // a separate row below keeps the view compact and feels more
    // native to the "there's a thing you can tap for more" pattern.
    final headlineRow = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Flexible(
          child: Text(_headline,
              style: titleStyle, textAlign: TextAlign.center),
        ),
        const SizedBox(width: 4),
        InkResponse(
          onTap: () => _showDetailsDialog(context, error),
          radius: 20,
          child: Padding(
            padding: const EdgeInsets.all(4),
            child: Icon(Icons.info_outline,
                size: 18, color: c.onSurfaceVariant),
          ),
        ),
      ],
    );

    final content = Column(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (!compact) ...[
          Icon(Icons.cloud_off, size: 48, color: c.onSurfaceVariant),
          const SizedBox(height: 16),
        ],
        headlineRow,
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Retry'),
        ),
      ],
    );

    // Compact variant lives inside a card the parent provides, so a
    // plain centered column is enough. Full variant centers in the
    // parent's available space without any scroll ancestor: the whole
    // view is short now that Details is a dialog, so centering is the
    // right default.
    if (compact) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Center(child: content),
      );
    }
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(child: content),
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
