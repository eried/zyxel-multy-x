// Public DNS services for the DNS editor, so choosing one is a tap
// instead of typing two addresses from memory.

class DnsPreset {
  const DnsPreset(this.name, this.note, this.servers);
  final String name;

  /// What sets it apart, in a few words.
  final String note;
  final List<String> servers;
}

const dnsPresets = <DnsPreset>[
  DnsPreset('Cloudflare', 'Fast, private', ['1.1.1.1', '1.0.0.1']),
  DnsPreset('Google', 'Fast, widely used', ['8.8.8.8', '8.8.4.4']),
  DnsPreset('Quad9', 'Blocks malware', ['9.9.9.9', '149.112.112.112']),
  DnsPreset('AdGuard', 'Blocks ads and trackers',
      ['94.140.14.14', '94.140.15.15']),
  DnsPreset('Cloudflare Family', 'Blocks malware and adult sites',
      ['1.1.1.3', '1.0.0.3']),
  DnsPreset('OpenDNS', 'Cisco, phishing protection',
      ['208.67.222.222', '208.67.220.220']),
];

/// The preset these servers are, in any order; null for a custom set.
DnsPreset? dnsPresetFor(Iterable<String> servers) {
  final got = {
    for (final s in servers)
      if (s.trim().isNotEmpty) s.trim()
  };
  if (got.isEmpty) return null;
  for (final p in dnsPresets) {
    if (got.length == p.servers.length && got.containsAll(p.servers)) {
      return p;
    }
  }
  return null;
}
