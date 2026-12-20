import 'package:flutter/material.dart';

/// What we know about one client. Fields come from the router's own
/// classifier first (host-type, manufacturer, os-type), then the OUI
/// table, then a hostname regex, in that order. Each level is a nudge,
/// not a veto - the next can refine.
class DeviceInfo {
  const DeviceInfo({
    required this.vendor,
    required this.kind,
  });
  final String vendor;
  final DeviceKind kind;
}

enum DeviceKind {
  phone,
  tablet,
  laptop,
  desktop,
  tv,
  speaker,
  console,
  printer,
  camera,
  nas,
  iot,
  watch,
  router,
  unknown,
}

IconData iconForKind(DeviceKind k) {
  switch (k) {
    case DeviceKind.phone:   return Icons.phone_iphone;
    case DeviceKind.tablet:  return Icons.tablet_mac;
    case DeviceKind.laptop:  return Icons.laptop_mac;
    case DeviceKind.desktop: return Icons.desktop_windows;
    case DeviceKind.tv:      return Icons.tv;
    case DeviceKind.speaker: return Icons.speaker;
    case DeviceKind.console: return Icons.sports_esports;
    case DeviceKind.printer: return Icons.print;
    case DeviceKind.camera:  return Icons.videocam;
    case DeviceKind.nas:     return Icons.storage;
    case DeviceKind.iot:     return Icons.memory;
    case DeviceKind.watch:   return Icons.watch;
    case DeviceKind.router:  return Icons.router;
    case DeviceKind.unknown: return Icons.devices_other;
  }
}

String labelForKind(DeviceKind k) {
  switch (k) {
    case DeviceKind.phone:   return 'Phone';
    case DeviceKind.tablet:  return 'Tablet';
    case DeviceKind.laptop:  return 'Laptop';
    case DeviceKind.desktop: return 'Desktop';
    case DeviceKind.tv:      return 'TV';
    case DeviceKind.speaker: return 'Speaker';
    case DeviceKind.console: return 'Console';
    case DeviceKind.printer: return 'Printer';
    case DeviceKind.camera:  return 'Camera';
    case DeviceKind.nas:     return 'Storage';
    case DeviceKind.iot:     return 'IoT';
    case DeviceKind.watch:   return 'Watch';
    case DeviceKind.router:  return 'Router';
    case DeviceKind.unknown: return 'Device';
  }
}

/// Classify a client. All strings are optional, pass '' for what is
/// not known. The function layers:
///  1. host-type from the router (most authoritative)
///  2. os-type (nails down iPad vs iPhone, Xbox vs PC)
///  3. manufacturer (router-side detection)
///  4. OUI vendor lookup
///  5. hostname regex
DeviceInfo classifyDevice({
  required String hostType,
  required String osType,
  required String manufacturer,
  required String mac,
  required String hostName,
  required String displayName,
}) {
  final hints = [hostName, displayName].map((s) => s.toLowerCase()).join(' ');
  final ht = hostType.toLowerCase();
  final os = osType.toLowerCase();

  DeviceKind? kind;
  String vendor = '';

  // 1. Router-reported host-type is the most reliable.
  if (ht.contains('phone')) kind = DeviceKind.phone;
  else if (ht.contains('tablet') || ht.contains('ipad')) kind = DeviceKind.tablet;
  else if (ht.contains('computer') || ht.contains('laptop')) kind = DeviceKind.laptop;
  else if (ht.contains('tv') || ht.contains('stb')) kind = DeviceKind.tv;
  else if (ht.contains('printer')) kind = DeviceKind.printer;
  else if (ht.contains('camera')) kind = DeviceKind.camera;
  else if (ht.contains('speaker') || ht.contains('audio')) kind = DeviceKind.speaker;
  else if (ht.contains('console') || ht.contains('game')) kind = DeviceKind.console;
  else if (ht.contains('nas') || ht.contains('storage')) kind = DeviceKind.nas;
  else if (ht.contains('iot') || ht.contains('sensor')) kind = DeviceKind.iot;
  else if (ht.contains('watch') || ht.contains('wearable')) kind = DeviceKind.watch;
  else if (ht.contains('router') || ht.contains('ap')) kind = DeviceKind.router;

  // 2. OS cross-checks (fixes iPad vs iPhone)
  if (os.contains('ipad')) kind = DeviceKind.tablet;
  else if (os.contains('ios') && kind == null) kind = DeviceKind.phone;
  else if (os.contains('android') && kind == null) kind = DeviceKind.phone;
  else if (os.contains('mac') && kind == null) kind = DeviceKind.laptop;
  else if ((os.contains('windows') || os.contains('win')) && kind == null) {
    kind = DeviceKind.laptop;
  }
  else if (os.contains('tvos') || os.contains('androidtv')) kind = DeviceKind.tv;
  else if (os.contains('xbox') || os.contains('playstation')) {
    kind = DeviceKind.console;
  }

  // 3. Router-reported manufacturer wins over OUI
  if (manufacturer.isNotEmpty) vendor = manufacturer;

  // 4. OUI lookup
  if (vendor.isEmpty || kind == null) {
    final oui = _ouiLookup(mac);
    if (vendor.isEmpty) vendor = oui.vendor;
    if (kind == null && oui.kind != null) kind = oui.kind;
  }

  // 5. Hostname regex as last resort
  kind ??= _kindFromName(hints);
  kind ??= DeviceKind.unknown;

  return DeviceInfo(vendor: vendor, kind: kind);
}

class _Oui {
  const _Oui(this.vendor, {this.kind});
  final String vendor;
  final DeviceKind? kind;
}

_Oui _ouiLookup(String mac) {
  if (mac.length < 8) return const _Oui('');
  return _ouiTable[mac.toLowerCase().substring(0, 8)] ?? const _Oui('');
}

DeviceKind? _kindFromName(String s) {
  if (RegExp(r'\biphone|\bpixel\b|\bgalaxy\b|\boneplus\b|\bxperia\b|\bphone\b')
      .hasMatch(s)) return DeviceKind.phone;
  if (RegExp(r'\bipad\b|\btablet\b').hasMatch(s)) return DeviceKind.tablet;
  if (RegExp(r'\bmacbook|\bimac\b|\bmac-mini|\bsurface|\blaptop\b|\bpi\b|\brpi')
      .hasMatch(s)) return DeviceKind.laptop;
  if (RegExp(r'\bdesktop\b|\bpc\b|\bworkstation|\bwinpc\b').hasMatch(s)) {
    return DeviceKind.desktop;
  }
  if (RegExp(r'\btv\b|\broku\b|\bchromecast|\bappletv|\bfirestick|\bshield|bravia')
      .hasMatch(s)) return DeviceKind.tv;
  if (RegExp(r'\becho\b|\bhomepod|\bsonos|\bnest\b|\bspeaker\b|wled')
      .hasMatch(s)) return DeviceKind.speaker;
  if (RegExp(r'\bxbox\b|\bplaystation|\bps[345]\b|\bswitch\b|\bnintendo')
      .hasMatch(s)) return DeviceKind.console;
  if (RegExp(r'\bprinter\b|\bhp[-_]|\bcanon\b|\bbrother\b|\bepson\b')
      .hasMatch(s)) return DeviceKind.printer;
  if (RegExp(r'\bcamera\b|\bcam[-_]\b|hikvision|reolink|wyze|\bdoorbell\b')
      .hasMatch(s)) return DeviceKind.camera;
  if (RegExp(r'\bstorage\b|\bnas\b|\bsynology|\bqnap|\btruenas|\bunraid')
      .hasMatch(s)) return DeviceKind.nas;
  if (RegExp(r'esp|tasmota|shelly|sonoff|tuya|smart.?plug|bulb|light|switch|'
             r'sensor|zigbee|hub|homeassistant|home.?assistant|homekit|bot|'
             r'thermo|valve|lock')
      .hasMatch(s)) return DeviceKind.iot;
  if (RegExp(r'\bwatch\b|\bgarmin\b|\bfitbit\b').hasMatch(s)) {
    return DeviceKind.watch;
  }
  return null;
}

const Map<String, _Oui> _ouiTable = {
  // Apple
  'd8:eb:46': _Oui('Apple'),
  '98:e2:55': _Oui('Apple'),
  '14:98:77': _Oui('Apple'),
  '58:db:09': _Oui('Apple'),
  'a8:42:a1': _Oui('Apple'),
  'a4:83:e7': _Oui('Apple'),
  'bc:d0:74': _Oui('Apple'),
  'f0:db:e2': _Oui('Apple'),
  '14:7d:da': _Oui('Apple'),
  '8c:85:90': _Oui('Apple'),

  // Espressif - ESP8266/ESP32 covers almost every DIY smart gizmo
  '5c:a6:e6': _Oui('Espressif', kind: DeviceKind.iot),
  '6c:5a:b0': _Oui('Espressif', kind: DeviceKind.iot),
  '8c:aa:b5': _Oui('Espressif', kind: DeviceKind.iot),
  '7c:df:a1': _Oui('Espressif', kind: DeviceKind.iot),
  '24:6f:28': _Oui('Espressif', kind: DeviceKind.iot),
  '24:d7:eb': _Oui('Espressif', kind: DeviceKind.iot),
  '3c:71:bf': _Oui('Espressif', kind: DeviceKind.iot),
  '84:0d:8e': _Oui('Espressif', kind: DeviceKind.iot),
  '2c:f4:32': _Oui('Espressif', kind: DeviceKind.iot),
  'a0:b7:65': _Oui('Espressif', kind: DeviceKind.iot),
  '24:a1:60': _Oui('Espressif', kind: DeviceKind.iot),
  'cc:50:e3': _Oui('Espressif', kind: DeviceKind.iot),
  'ec:fa:bc': _Oui('Espressif', kind: DeviceKind.iot),
  '3c:dc:75': _Oui('Espressif', kind: DeviceKind.iot),
  '3c:dc:ff': _Oui('Espressif', kind: DeviceKind.iot),
  '08:92:72': _Oui('Espressif', kind: DeviceKind.iot),
  '3c:dc:0c': _Oui('Espressif', kind: DeviceKind.iot),

  // Google / Nest
  'f4:f5:d8': _Oui('Google'),
  '40:a3:6b': _Oui('Google'),
  '44:07:0b': _Oui('Google'),
  '6c:ad:f8': _Oui('Google'),
  '18:b4:30': _Oui('Google Nest', kind: DeviceKind.iot),
  '64:16:66': _Oui('Google Nest', kind: DeviceKind.iot),
  '1c:f2:9a': _Oui('Google'),
  'da:a1:19': _Oui('Google Pixel', kind: DeviceKind.phone),

  // Amazon
  '44:65:0d': _Oui('Amazon'),
  '0c:47:c9': _Oui('Amazon'),
  '34:d2:70': _Oui('Amazon'),
  '38:f7:3d': _Oui('Amazon'),
  'fc:65:de': _Oui('Amazon'),
  '68:37:e9': _Oui('Amazon'),

  // Samsung
  '00:12:fb': _Oui('Samsung'),
  'c8:19:f7': _Oui('Samsung'),
  '34:14:5f': _Oui('Samsung'),
  '78:1f:db': _Oui('Samsung'),
  '5c:2e:59': _Oui('Samsung'),
  'f4:7b:5e': _Oui('Samsung'),
  '38:25:6b': _Oui('Samsung'),
  'e4:7d:bd': _Oui('Samsung'),

  // Sony
  '00:19:c5': _Oui('Sony', kind: DeviceKind.tv),
  'fc:f1:52': _Oui('Sony'),
  '70:26:05': _Oui('Sony'),
  '28:0d:fc': _Oui('Sony PlayStation', kind: DeviceKind.console),

  // Microsoft
  '00:15:5d': _Oui('Microsoft'),
  '50:1a:c5': _Oui('Microsoft'),
  '7c:1e:52': _Oui('Microsoft'),
  '94:9a:a9': _Oui('Microsoft Xbox', kind: DeviceKind.console),

  // Sonos
  '5c:aa:fd': _Oui('Sonos', kind: DeviceKind.speaker),
  '78:28:ca': _Oui('Sonos', kind: DeviceKind.speaker),
  'b8:e9:37': _Oui('Sonos', kind: DeviceKind.speaker),

  // Philips Hue
  '00:17:88': _Oui('Philips Hue', kind: DeviceKind.iot),
  'ec:b5:fa': _Oui('Philips Hue', kind: DeviceKind.iot),

  // Xiaomi
  '28:6c:07': _Oui('Xiaomi', kind: DeviceKind.iot),
  '04:cf:8c': _Oui('Xiaomi', kind: DeviceKind.iot),
  '7c:1d:d9': _Oui('Xiaomi', kind: DeviceKind.iot),
  '04:4e:af': _Oui('Xiaomi', kind: DeviceKind.iot),
  'f0:b4:29': _Oui('Xiaomi', kind: DeviceKind.iot),
  '34:ce:00': _Oui('Xiaomi', kind: DeviceKind.iot),

  // Raspberry Pi
  'b8:27:eb': _Oui('Raspberry Pi', kind: DeviceKind.laptop),
  'dc:a6:32': _Oui('Raspberry Pi', kind: DeviceKind.laptop),
  'e4:5f:01': _Oui('Raspberry Pi', kind: DeviceKind.laptop),
  '2c:cf:67': _Oui('Raspberry Pi', kind: DeviceKind.laptop),

  // Intel
  'ac:ed:5c': _Oui('Intel', kind: DeviceKind.laptop),
  '40:ec:99': _Oui('Intel', kind: DeviceKind.laptop),
  '7c:5c:f8': _Oui('Intel', kind: DeviceKind.laptop),

  // Zyxel
  '0c:29:8f': _Oui('Zyxel', kind: DeviceKind.router),
  'dc:4a:9e': _Oui('Zyxel', kind: DeviceKind.router),
  '38:35:fb': _Oui('Zyxel', kind: DeviceKind.router),

  // Shelly
  '98:cd:ac': _Oui('Shelly', kind: DeviceKind.iot),
  'f0:08:d1': _Oui('Shelly', kind: DeviceKind.iot),

  // Tuya
  'dc:4f:22': _Oui('Tuya', kind: DeviceKind.iot),

  // HTC
  'e6:73:66': _Oui('HTC', kind: DeviceKind.phone),

  // Hewlett-Packard printers
  '00:1b:78': _Oui('HP', kind: DeviceKind.printer),
  '70:5a:0f': _Oui('HP', kind: DeviceKind.printer),

  // Synology
  '00:11:32': _Oui('Synology', kind: DeviceKind.nas),
};
