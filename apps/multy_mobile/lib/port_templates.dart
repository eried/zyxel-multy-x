// Well-known services for the port forward form.
//
// Picking one fills in the name, protocol and port, so opening a port
// for a game server or a camera does not start with a web search. The
// router stores one port per rule (it drops port ranges), so each entry
// is the single port that service listens on by default.

class PortTemplate {
  const PortTemplate(this.name, this.protocol, this.port,
      [this.keywords = '']);

  final String name;

  /// "tcp", "udp" or "tcpandudp", as the router spells them.
  final String protocol;
  final int port;

  /// Extra words to find it by, lower-case.
  final String keywords;

  String get protocolLabel => switch (protocol) {
        'udp' => 'UDP',
        'tcpandudp' => 'TCP + UDP',
        _ => 'TCP',
      };
}

const portTemplates = <PortTemplate>[
  // Web and remote access
  PortTemplate('HTTPS', 'tcp', 443, 'web site server ssl tls'),
  PortTemplate('HTTP', 'tcp', 80, 'web site server'),
  PortTemplate('Web (8080)', 'tcp', 8080, 'http alt proxy'),
  PortTemplate('SSH', 'tcp', 22, 'sftp shell terminal linux'),
  PortTemplate('Remote Desktop', 'tcp', 3389, 'rdp windows'),
  PortTemplate('VNC', 'tcp', 5900, 'screen sharing remote'),
  PortTemplate('FTP', 'tcp', 21, 'file transfer'),
  // VPN
  PortTemplate('WireGuard', 'udp', 51820, 'vpn wg'),
  PortTemplate('OpenVPN', 'udp', 1194, 'vpn'),
  PortTemplate('Tailscale', 'udp', 41641, 'vpn'),
  // Home and media
  PortTemplate('Home Assistant', 'tcp', 8123, 'hass homeassistant smart'),
  PortTemplate('Plex', 'tcp', 32400, 'media movies tv'),
  PortTemplate('Jellyfin', 'tcp', 8096, 'media movies tv emby'),
  PortTemplate('Synology DSM', 'tcp', 5001, 'nas storage'),
  PortTemplate('Camera (RTSP)', 'tcp', 554, 'cam video stream ip camera'),
  PortTemplate('MQTT', 'tcp', 1883, 'iot broker mosquitto'),
  PortTemplate('MQTT (TLS)', 'tcp', 8883, 'iot broker mosquitto secure'),
  PortTemplate('Node-RED', 'tcp', 1880, 'automation flows'),
  PortTemplate('ESPHome', 'tcp', 6052, 'esp32 esp8266 dashboard'),
  PortTemplate('Syncthing', 'tcp', 22000, 'sync files'),
  // Game servers
  PortTemplate('Minecraft Java', 'tcp', 25565, 'game server'),
  PortTemplate('Minecraft Bedrock', 'udp', 19132, 'game server'),
  PortTemplate('Xbox Live', 'tcpandudp', 3074, 'game console nat'),
  PortTemplate('Valheim', 'udp', 2456, 'game server'),
  PortTemplate('Terraria', 'tcp', 7777, 'game server'),
  PortTemplate('Factorio', 'udp', 34197, 'game server'),
  PortTemplate('Palworld', 'udp', 8211, 'game server'),
  PortTemplate('Rust', 'udp', 28015, 'game server'),
  PortTemplate('Counter-Strike 2', 'tcpandudp', 27015,
      'cs2 csgo source steam game server'),
  PortTemplate('TeamSpeak', 'udp', 9987, 'voice chat ts3'),
  PortTemplate('Mumble', 'tcpandudp', 64738, 'voice chat'),
  // Downloads
  PortTemplate('qBittorrent', 'tcpandudp', 6881, 'torrent bittorrent'),
  PortTemplate('Transmission', 'tcpandudp', 51413, 'torrent bittorrent'),
  // Servers
  PortTemplate('DNS', 'tcpandudp', 53, 'pihole adguard resolver'),
  PortTemplate('Mail (SMTP)', 'tcp', 25, 'email server'),
  PortTemplate('Mail submission', 'tcp', 587, 'email smtp'),
  PortTemplate('Mail (IMAPS)', 'tcp', 993, 'email imap'),
  PortTemplate('PostgreSQL', 'tcp', 5432, 'database postgres sql'),
  PortTemplate('MySQL', 'tcp', 3306, 'database mariadb sql'),
  PortTemplate('MongoDB', 'tcp', 27017, 'database mongo'),
  PortTemplate('Redis', 'tcp', 6379, 'database cache'),
  PortTemplate('Grafana', 'tcp', 3000, 'dashboard metrics'),
  PortTemplate('Portainer', 'tcp', 9443, 'docker containers'),
  PortTemplate('Proxmox', 'tcp', 8006, 'pve virtual machines'),
];

/// Templates matching what was typed, best first: names that start
/// with it, then names containing it, then keyword hits. Everything,
/// in list order, when nothing was typed. A port number finds its
/// service too.
List<PortTemplate> matchPortTemplates(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return portTemplates;
  final starts = <PortTemplate>[];
  final contains = <PortTemplate>[];
  final other = <PortTemplate>[];
  for (final t in portTemplates) {
    final n = t.name.toLowerCase();
    if (n.startsWith(q)) {
      starts.add(t);
    } else if (n.contains(q)) {
      contains.add(t);
    } else if (t.keywords.contains(q) || '${t.port}' == q) {
      other.add(t);
    }
  }
  return [...starts, ...contains, ...other];
}
