// Small compiled-in OUI library for the common hardware you'd see on a
// home mesh. Just the first 3 bytes of the MAC → vendor + often a good
// guess at device kind. Keep this under 200 entries; if we need more,
// pull a fuller OUI database at build time.

class MacInfo {
  const MacInfo(this.vendor, {this.kind, this.icon});
  final String vendor;
  final String? kind; // e.g. 'phone', 'laptop', 'tv', 'iot', 'plug'
  final String? icon; // emoji for display
}

const Map<String, MacInfo> _ouiTable = {
  // Apple (laptops, phones, tablets, HomePods, AirPorts)
  'd8:eb:46': MacInfo('Apple', icon: ''),
  '98:e2:55': MacInfo('Apple', icon: ''),
  '14:98:77': MacInfo('Apple', icon: ''),
  '58:db:09': MacInfo('Apple', icon: ''),
  'a8:42:a1': MacInfo('Apple', icon: ''),
  'a4:83:e7': MacInfo('Apple', icon: ''),
  'bc:d0:74': MacInfo('Apple', icon: ''),

  // Espressif (ESP8266, ESP32, most Shelly, most smart plugs)
  '5c:a6:e6': MacInfo('Espressif', kind: 'iot', icon: ''),
  '6c:5a:b0': MacInfo('Espressif', kind: 'iot', icon: ''),
  '8c:aa:b5': MacInfo('Espressif', kind: 'iot', icon: ''),
  '7c:df:a1': MacInfo('Espressif', kind: 'iot', icon: ''),
  '24:6f:28': MacInfo('Espressif', kind: 'iot', icon: ''),
  '24:d7:eb': MacInfo('Espressif', kind: 'iot', icon: ''),
  '3c:71:bf': MacInfo('Espressif', kind: 'iot', icon: ''),
  '84:0d:8e': MacInfo('Espressif', kind: 'iot', icon: ''),
  '2c:f4:32': MacInfo('Espressif', kind: 'iot', icon: ''),
  'a0:b7:65': MacInfo('Espressif', kind: 'iot', icon: ''),
  '24:a1:60': MacInfo('Espressif', kind: 'iot', icon: ''),
  'cc:50:e3': MacInfo('Espressif', kind: 'iot', icon: ''),
  'ec:fa:bc': MacInfo('Espressif', kind: 'iot', icon: ''),

  // Google / Nest
  'f4:f5:d8': MacInfo('Google', icon: ''),
  '40:a3:6b': MacInfo('Google', icon: ''),
  '44:07:0b': MacInfo('Google', icon: ''),
  '6c:ad:f8': MacInfo('Google', icon: ''),
  '18:b4:30': MacInfo('Google Nest', kind: 'iot', icon: ''),
  '64:16:66': MacInfo('Google Nest', kind: 'iot', icon: ''),

  // Amazon (Echo, Fire TV, Ring)
  '44:65:0d': MacInfo('Amazon', icon: ''),
  '0c:47:c9': MacInfo('Amazon', icon: ''),
  '34:d2:70': MacInfo('Amazon', icon: ''),
  '38:f7:3d': MacInfo('Amazon', icon: ''),
  'fc:65:de': MacInfo('Amazon', icon: ''),

  // Samsung (phones, TVs, SmartThings)
  '00:12:fb': MacInfo('Samsung', icon: ''),
  'c8:19:f7': MacInfo('Samsung', icon: ''),
  '34:14:5f': MacInfo('Samsung', icon: ''),
  '78:1f:db': MacInfo('Samsung', icon: ''),
  '5c:2e:59': MacInfo('Samsung', icon: ''),
  'f4:7b:5e': MacInfo('Samsung', icon: ''),
  '38:25:6b': MacInfo('Samsung', icon: ''),
  'e4:7d:bd': MacInfo('Samsung', icon: ''),

  // Sony (PlayStation, Bravia)
  '00:19:c5': MacInfo('Sony', kind: 'tv', icon: ''),
  'fc:f1:52': MacInfo('Sony', icon: ''),
  '70:26:05': MacInfo('Sony', icon: ''),

  // Microsoft (Surface, Xbox)
  '00:15:5d': MacInfo('Microsoft', icon: ''),
  '50:1a:c5': MacInfo('Microsoft', icon: ''),
  '7c:1e:52': MacInfo('Microsoft', icon: ''),

  // Sonos
  '5c:aa:fd': MacInfo('Sonos', kind: 'speaker', icon: ''),
  '78:28:ca': MacInfo('Sonos', kind: 'speaker', icon: ''),

  // Philips Hue
  '00:17:88': MacInfo('Philips Hue', kind: 'iot', icon: ''),
  'ec:b5:fa': MacInfo('Philips Hue', kind: 'iot', icon: ''),

  // Xiaomi / Mi / Yeelight
  '28:6c:07': MacInfo('Xiaomi', kind: 'iot', icon: ''),
  '04:cf:8c': MacInfo('Xiaomi', kind: 'iot', icon: ''),
  '7c:1d:d9': MacInfo('Xiaomi', kind: 'iot', icon: ''),
  '04:4e:af': MacInfo('Xiaomi', kind: 'iot', icon: ''),
  'f0:b4:29': MacInfo('Xiaomi', kind: 'iot', icon: ''),
  '34:ce:00': MacInfo('Xiaomi', kind: 'iot', icon: ''),

  // Raspberry Pi
  'b8:27:eb': MacInfo('Raspberry Pi', kind: 'laptop', icon: ''),
  'dc:a6:32': MacInfo('Raspberry Pi', kind: 'laptop', icon: ''),
  'e4:5f:01': MacInfo('Raspberry Pi', kind: 'laptop', icon: ''),

  // Intel (laptops, many PCs)
  'ac:ed:5c': MacInfo('Intel', kind: 'laptop', icon: ''),
  '40:ec:99': MacInfo('Intel', kind: 'laptop', icon: ''),
  '7c:5c:f8': MacInfo('Intel', kind: 'laptop', icon: ''),

  // Zyxel (routers, extenders)
  '0c:29:8f': MacInfo('Zyxel', kind: 'router', icon: ''),
  'dc:4a:9e': MacInfo('Zyxel', kind: 'router', icon: ''),
  '38:35:fb': MacInfo('Zyxel', kind: 'router', icon: ''),

  // Shelly (very common EU smart devices)
  '98:cd:ac': MacInfo('Shelly', kind: 'iot', icon: ''),
  'f0:08:d1': MacInfo('Shelly', kind: 'iot', icon: ''),

  // Tuya / Smart Life devices
  'dc:4f:22': MacInfo('Tuya', kind: 'iot', icon: ''),

  // HTC
  'e6:73:66': MacInfo('HTC', icon: ''),

  // Pixel (private MAC seen on some, else Google)
  'da:a1:19': MacInfo('Google Pixel', icon: ''),
};

/// Vendor + kind for a MAC. Returns null-info when nothing matched.
MacInfo lookupMac(String mac) {
  if (mac.isEmpty) return const MacInfo('');
  final prefix = mac.toLowerCase().substring(0, 8); // "d8:eb:46"
  return _ouiTable[prefix] ?? const MacInfo('');
}

/// Infer a device kind from the hostname / displayName as a fallback
/// when the OUI database doesn't carry one.
String? inferKindFromName(String name) {
  final s = name.toLowerCase();
  if (RegExp(r'esp|tasmota|shelly|wled|sonoff|plug|bulb|light|switch|tuya')
      .hasMatch(s)) return 'iot';
  if (RegExp(r'phone|iphone|pixel|galaxy|oneplus|xperia|htc').hasMatch(s)) {
    return 'phone';
  }
  if (RegExp(r'tv|roku|chromecast|appletv|firestick|shield').hasMatch(s)) {
    return 'tv';
  }
  if (RegExp(r'mac-mini|macbook|imac|surface|laptop|desktop|pc|pi\b|rpi')
      .hasMatch(s)) return 'laptop';
  if (RegExp(r'echo|homepod|sonos|nest|speaker').hasMatch(s)) return 'speaker';
  if (RegExp(r'printer|hp|canon|brother|epson').hasMatch(s)) return 'printer';
  if (RegExp(r'storage|nas|synology|qnap').hasMatch(s)) return 'nas';
  if (RegExp(r'camera|cam|hikvision|reolink|wyze').hasMatch(s)) return 'camera';
  return null;
}

String kindIcon(String? kind) {
  switch (kind) {
    case 'phone':
      return '';
    case 'laptop':
      return '';
    case 'tv':
      return '';
    case 'iot':
      return '';
    case 'speaker':
      return '';
    case 'printer':
      return '';
    case 'nas':
      return '';
    case 'camera':
      return '';
    case 'plug':
      return '';
    case 'router':
      return '';
    default:
      return '';
  }
}
