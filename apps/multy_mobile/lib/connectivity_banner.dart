import 'dart:async';

import 'package:flutter/material.dart';

import 'zapi_service.dart';

/// Thin bar that appears above a page's body whenever the most recent
/// XMPP round-trip failed. Shows "Showing cached data (12s ago)" with
/// the age of the last-good snapshot, so a stale reading still reads
/// as stale instead of as current. Zero height when the service is
/// online — safe to wrap every page's body with it.
class ConnectivityBanner extends StatefulWidget {
  const ConnectivityBanner({super.key, required this.service});
  final ZapiService service;

  @override
  State<ConnectivityBanner> createState() => _ConnectivityBannerState();
}

class _ConnectivityBannerState extends State<ConnectivityBanner> {
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    // Re-render every 10s so the "N min ago" counter stays fresh
    // while the user is just reading without tapping refresh.
    _tick = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ConnectivityState>(
      valueListenable: widget.service.connectivity,
      builder: (ctx, s, _) {
        // AnimatedSize animates vertical growth so the Expanded content
        // below slides smoothly instead of jumping ~50 dp when the banner
        // flips between zero height and its filled state. The 180 ms curve
        // matches Material's standard "emphasized" expand duration.
        return AnimatedSize(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: !s.isOffline
              ? const SizedBox.shrink()
              : _buildBanner(ctx, s),
        );
      },
    );
  }

  Widget _buildBanner(BuildContext ctx, ConnectivityState s) {
    final age = _ageLabel(s.lastOkAt);
    final cs = Theme.of(ctx).colorScheme;
    return Material(
      color: cs.errorContainer,
      child: SafeArea(
        // The banner sits at the very top of the Scaffold body, above
        // every inner-screen AppBar, so it is the thing that owns the
        // status-bar strip. top:true pushes the row below the clock
        // and notification icons; without it the text ran under the
        // system bar and looked like part of it.
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              Icon(Icons.cloud_off_outlined,
                  size: 18, color: cs.onErrorContainer),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  age == null
                      ? "Can't reach the router. Nothing cached yet."
                      : 'Offline · showing cached data ($age)',
                  style: TextStyle(
                    color: cs.onErrorContainer,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String? _ageLabel(DateTime? lastOkAt) {
    if (lastOkAt == null) return null;
    final secs = DateTime.now().difference(lastOkAt).inSeconds;
    if (secs < 60) return '${secs}s ago';
    final mins = secs ~/ 60;
    if (mins < 60) return '${mins}m ago';
    final hours = mins ~/ 60;
    return '${hours}h ago';
  }
}
