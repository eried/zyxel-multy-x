# OpenMulty (`multy_mobile`)

Flutter app at `apps/multy_mobile/`. Signs into MyZyxel, picks a
paired WSQ50, reaches it through Zyxel's XMPP cloud relay, and
exposes site, mesh, devices, WiFi, parental control, DHCP
reservations, port-forward, firewall, firmware and an All-settings
probe. See the root [README](../../README.md) for project context
and the [architecture notes](../../docs/flutter-app-architecture.md)
for how the pieces fit together.

## Running

```
cd apps/multy_mobile
flutter pub get
flutter run
```

Live router (default): the app talks to `xmpp.zyxel.com` over its
MyZyxel-rotated password. Needs a working MyZyxel sign-in.

Local `mock_zyxel`: run the mock first
(`cd tools/mock_zyxel && dart run bin/mock_zyxel.dart --port 5222`),
then launch the app with the mock pointed at your machine:

```
flutter run \
  --dart-define=MOCK_HOST=192.168.1.10 \
  --dart-define=MOCK_PORT=5222
```

The mock accepts any credentials and seeds fixtures from
`tools/mock_zyxel/fixtures/`. See
[tools/mock_zyxel/README.md](../../tools/mock_zyxel/README.md).

## Checks

```
flutter analyze    # expect "No issues found!"
flutter test       # ~1 s, 95 cases + 1 skipped tool
```

To regenerate the launcher icon:
`flutter test --tags tool test/export_icon_test.dart`.

See [CHANGELOG.md](CHANGELOG.md) for per-release notes.
