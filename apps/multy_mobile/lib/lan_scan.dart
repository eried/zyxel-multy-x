import 'dart:async';
import 'dart:io';

import 'package:multicast_dns/multicast_dns.dart';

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
    this.mdnsTimeout = const Duration(seconds: 3),
    this.concurrency = 64,
    this.probePorts = const [
      // Common services that answer anything, open or RST=alive.
      80, 443, 22, 53, 445, 5353, 1900,
      // IoT/smart-home default ports — catches more silent devices.
      8008, 8009, // Chromecast / Google Cast
      8080, 8443, 8081, // HTTP alt (cameras, wled, esphome, etc.)
      554, 1935, // RTSP, RTMP (IP cameras)
      1883, 8883, // MQTT, MQTT-TLS
      9999, 9100, // smart plugs (Kasa, HP printers)
      23, 2323, // Telnet (IoT)
      5000, 5001, // UPnP / various
    ],
    this.mdnsServices = const [
      '_googlecast._tcp.local',
      '_hap._tcp.local', // HomeKit
      '_airplay._tcp.local',
      '_raop._tcp.local', // AirPlay audio
      '_ipp._tcp.local', // printers
      '_printer._tcp.local',
      '_workstation._tcp.local',
      '_hue._tcp.local',
      '_tapo._tcp.local',
      '_matter._tcp.local',
      '_matterc._udp.local', // Matter commissioning
      '_esphomelib._tcp.local',
      '_homekit._tcp.local',
    ],
  });

  final Duration probeTimeout;
  final Duration reverseDnsTimeout;
  final Duration mdnsTimeout;
  final int concurrency;
  final List<int> probePorts;
  final List<String> mdnsServices;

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

    final alive = <String>{};
    var done = 0;

    // TCP probe + mDNS browse run in parallel. mDNS catches silent IoT
    // (Chromecasts, Hue bridges, HomeKit cameras) that ignore TCP SYNs.
    final mdnsFuture = _mdnsBrowse();

    final it = targets.iterator;
    final workers = <Future<void>>[];
    for (var w = 0; w < concurrency; w++) {
      workers.add(() async {
        while (true) {
          final String next;
          if (it.moveNext()) {
            next = it.current;
          } else {
            return;
          }
          if (await _probe(next)) {
            alive.add(next);
            done++;
            onProgress?.call(
                LanScanProgress(done, targets.length, alive.length));
          } else {
            done++;
            onProgress?.call(
                LanScanProgress(done, targets.length, alive.length));
          }
        }
      }());
    }
    await Future.wait(workers);

    final mdnsHits = await mdnsFuture;
    for (final m in mdnsHits) {
      alive.add(m.ipv4);
    }

    // Reverse DNS in parallel; prefer mDNS names when present.
    final hosts =
        await Future.wait(alive.map((ip) => _resolve(ip, mdnsHits)).toList());
    hosts.sort((a, b) {
      final ai = _ipKey(a.ipv4);
      final bi = _ipKey(b.ipv4);
      return ai.compareTo(bi);
    });
    return hosts;
  }

  Future<List<_MdnsHit>> _mdnsBrowse() async {
    final client = MDnsClient();
    final out = <String, _MdnsHit>{};
    try {
      await client.start();
      final deadline = DateTime.now().add(mdnsTimeout);
      final jobs = <Future<void>>[];
      for (final svc in mdnsServices) {
        jobs.add(() async {
          try {
            final ptrs = client
                .lookup<PtrResourceRecord>(ResourceRecordQuery.serverPointer(svc))
                .timeout(mdnsTimeout, onTimeout: (_) {});
            await for (final ptr in ptrs) {
              if (DateTime.now().isAfter(deadline)) break;
              final srvs = client
                  .lookup<SrvResourceRecord>(
                      ResourceRecordQuery.service(ptr.domainName))
                  .timeout(const Duration(seconds: 1), onTimeout: (_) {});
              await for (final srv in srvs) {
                final ips = client
                    .lookup<IPAddressResourceRecord>(
                        ResourceRecordQuery.addressIPv4(srv.target))
                    .timeout(const Duration(seconds: 1), onTimeout: (_) {});
                await for (final ip in ips) {
                  final ipv4 = ip.address.address;
                  out[ipv4] ??= _MdnsHit(ipv4: ipv4, name: _cleanName(srv.target));
                }
              }
            }
          } catch (_) {/* best-effort */}
        }());
      }
      await Future.wait(jobs);
    } catch (_) {
      // No mDNS available (rare): return nothing, TCP probe still works.
    } finally {
      client.stop();
    }
    return out.values.toList();
  }

  String _cleanName(String s) {
    // Strip ".local." and anything from the first dot — "my-chromecast.local." → "my-chromecast".
    var t = s.replaceAll(RegExp(r'\.local\.?$'), '');
    final dot = t.indexOf('.');
    if (dot > 0) t = t.substring(0, dot);
    return t;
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

  Future<LanHost> _resolve(String ip, List<_MdnsHit> mdns) async {
    // Prefer mDNS name — richer than reverse-DNS.
    final m = mdns.where((h) => h.ipv4 == ip).firstOrNull;
    if (m != null) return LanHost(ipv4: ip, hostname: m.name);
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

class _MdnsHit {
  _MdnsHit({required this.ipv4, required this.name});
  final String ipv4;
  final String name;
}

extension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
}
