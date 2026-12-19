import 'dart:async';
import 'dart:io';

/// LAN-only device discovery. No Zyxel cloud, no router auth.
///
/// Strategy:
///   1. Find our own IPv4 and assume a /24 subnet.
///   2. Fire a parallel TCP-connect probe at every host on the subnet.
///      Hosts that answer (ACK or RST within [probeTimeout]) are alive.
///   3. Try a reverse-DNS lookup for each alive host to get a hostname.
///
/// Trade-offs vs the router's view:
///   - Phone sees only devices that respond to a TCP SYN. Silent IoT bulbs
///     and sleeping laptops can be missed.
///   - No RSSI / radio band / "which AP" — the router knows that, we don't.
///   - mDNS browse would add nicer names; skipped here to stay dep-free.
class LanHost {
  LanHost({required this.ipv4, this.mac, this.hostname, this.openPorts = const []});

  final String ipv4;
  final String? mac;
  final String? hostname;
  final List<int> openPorts;

  String get displayName => hostname?.isNotEmpty == true ? hostname! : ipv4;

  @override
  String toString() => 'LanHost($ipv4, ${hostname ?? '-'}, ports=$openPorts)';
}

class LanScanProgress {
  LanScanProgress(this.done, this.total, this.alive);
  final int done;
  final int total;
  final int alive;
}

class LanScanner {
  LanScanner({
    this.probeTimeout = const Duration(milliseconds: 400),
    this.reverseDnsTimeout = const Duration(milliseconds: 800),
    this.concurrency = 48,
    this.probePorts = const [80, 443, 22, 7, 53, 445, 5353, 1900],
  });

  final Duration probeTimeout;
  final Duration reverseDnsTimeout;
  final int concurrency;
  final List<int> probePorts;

  /// Pick the first non-loopback IPv4 address of a wlan/eth interface.
  Future<String?> localIpv4() async {
    final ifaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
      includeLinkLocal: false,
    );
    for (final i in ifaces) {
      for (final a in i.addresses) {
        final s = a.address;
        if (s.startsWith('10.') ||
            s.startsWith('172.') ||
            s.startsWith('192.168.')) {
          return s;
        }
      }
    }
    if (ifaces.isNotEmpty && ifaces.first.addresses.isNotEmpty) {
      return ifaces.first.addresses.first.address;
    }
    return null;
  }

  /// Scan the /24 containing [ourIp]. Emits progress on [onProgress].
  Future<List<LanHost>> scanSubnet(
    String ourIp, {
    void Function(LanScanProgress)? onProgress,
  }) async {
    final parts = ourIp.split('.');
    if (parts.length != 4) return const [];
    final base = '${parts[0]}.${parts[1]}.${parts[2]}';
    final targets = <String>[
      for (var n = 1; n < 255; n++)
        if ('$base.$n' != ourIp) '$base.$n',
    ];

    final alive = <String>[];
    var done = 0;

    // Bounded parallelism via a cheap semaphore (list of futures + take).
    final it = targets.iterator;
    final workers = <Future<void>>[];
    for (var w = 0; w < concurrency; w++) {
      workers.add(() async {
        while (true) {
          String? next;
          if (it.moveNext()) {
            next = it.current;
          } else {
            return;
          }
          if (await _probe(next)) {
            alive.add(next);
          }
          done++;
          onProgress?.call(LanScanProgress(done, targets.length, alive.length));
        }
      }());
    }
    await Future.wait(workers);

    // Reverse DNS in parallel.
    final hosts = await Future.wait(alive.map(_resolve).toList());
    hosts.sort((a, b) {
      final ai = _ipKey(a.ipv4);
      final bi = _ipKey(b.ipv4);
      return ai.compareTo(bi);
    });
    return hosts;
  }

  Future<bool> _probe(String ip) async {
    // Any port hitting back (RST counts via SocketException -> fast) proves
    // the host is alive. Loop ports in order, short per-port timeout, bail
    // on first signal either way.
    for (final port in probePorts) {
      try {
        final sock = await Socket.connect(ip, port, timeout: probeTimeout);
        sock.destroy();
        return true;
      } on SocketException catch (e) {
        // ECONNREFUSED -> host is up but closed port = alive.
        final msg = e.osError?.message.toLowerCase() ?? '';
        if (msg.contains('refused') || msg.contains('reset')) return true;
        // On network-unreachable or timeout, try next port.
      } catch (_) {
        // ignore
      }
    }
    return false;
  }

  Future<LanHost> _resolve(String ip) async {
    try {
      final addr = InternetAddress(ip);
      final rev = await addr.reverse().timeout(reverseDnsTimeout);
      if (rev.host != ip && rev.host.isNotEmpty) {
        return LanHost(ipv4: ip, hostname: rev.host);
      }
    } catch (_) {}
    return LanHost(ipv4: ip);
  }

  int _ipKey(String ip) {
    final p = ip.split('.').map(int.parse).toList();
    return (p[0] << 24) | (p[1] << 16) | (p[2] << 8) | p[3];
  }
}
