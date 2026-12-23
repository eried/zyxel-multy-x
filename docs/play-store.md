# Publishing Open Multy on Google Play

A draft of everything the Play Console asks for, and the steps to get a
signed bundle. Nothing here has been submitted.

## 1. Upload key (once)

Run this from `apps/multy_mobile/android`. It asks for a password that
you choose; keep the file and the password somewhere safe, because
updates must be signed with the same key.

```
keytool -genkey -v -keystore upload-keystore.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

Then copy `key.properties.example` to `key.properties` and fill in the
two passwords. Both files are ignored by git.

## 2. Build the bundle

```
cd apps/multy_mobile
flutter build appbundle --release
```

The file to upload is `build/app/outputs/bundle/release/app-release.aab`.
The version comes from `version:` in `pubspec.yaml` (name before the
`+`, code after it); the code must go up with every upload.

A build signed with the upload key cannot update a copy that was
installed from a desk build: uninstall that copy first, then sign in
again.

## 3. Store listing

**App name** (30 characters max)

> Open Multy

**Short description** (80 max)

> Unofficial open-source app for the Zyxel Multy X mesh WiFi system.

**Full description**

> Open Multy is an independent, open-source app for managing a Zyxel
> Multy X (WSQ50 with WSQ20) mesh WiFi system. It is not made by,
> endorsed by, or affiliated with Zyxel.
>
> Sign in with your existing MyZyxel account and manage the routers
> already paired to it:
>
> • See every connected device and which mesh unit it is on
> • A live map of your mesh, with signal strength
> • Change WiFi names and passwords, main and guest
> • Share WiFi with a QR code that guests scan to join
> • Keep a device on the same address (DHCP reservation)
> • Open ports, with ready-made settings for about 45 games and services
> • Block a device from the internet
> • DNS presets, UPnP, firewall and LED switches
> • Works with several routers on one account
>
> The app has no ads, no analytics and no tracking. The source code is
> at github.com/eried/zyxel-multy-x.
>
> "Zyxel" and "Multy" are trademarks of Zyxel Communications Corp.,
> used here only to say which products the app works with.

**Category:** Tools. **Tags:** networking, WiFi.

**Graphics still needed:** a 512x512 icon, a 1024x500 feature graphic,
and at least two phone screenshots. Blur or replace network names,
addresses and MAC addresses in the screenshots.

## 4. Things Google may question

- **The name and the sign-in.** An app named after another company's
  product that signs in to that company's accounts can be flagged as
  impersonation. The first line of the description says it is
  unofficial; if the review still objects, a neutral name is the
  fallback.
- **The sign-in uses the official app's identity.** Open Multy signs
  in with the OAuth client id, secret and return address
  (`multyauth://`) that ship in Zyxel's own app, because Zyxel offers
  no way to register another. To Zyxel's servers it looks like their
  app. Zyxel could object to that or switch it off at any time, and a
  complaint from them is the likeliest way for the listing to be taken
  down. With both apps installed, Android may also ask which one
  should finish the sign-in.
- **Reviewers cannot sign in.** The app is useless without a paired
  router. In "App access", say that it needs the user's own MyZyxel
  account and router, and that no test account can be provided.
- **New personal developer accounts** must run a closed test with at
  least 12 testers for 14 days before a production release.

## 5. Data safety form

| Question | Answer |
| --- | --- |
| Does the app collect or share user data? | No data is collected by the developer. |
| Is data encrypted in transit? | Yes. |
| Can users ask for data to be deleted? | Nothing is held by the developer; signing out removes what is on the phone. |

What actually happens, for the notes field: sign-in is done in the
browser on Zyxel's own page, so the app never sees the password. Zyxel
returns an access token, which the app keeps on the phone and uses to
talk to Zyxel's cloud and, through it, to the user's router. Device
names, addresses and WiFi settings are read from the router and shown;
a copy is kept on the phone so screens open quickly. None of it is sent
to the developer or to anyone other than Zyxel. The app's files are
excluded from Android backups and phone-to-phone transfers.

## 6. Privacy policy

Play requires a public web address for this. The text below can be
published as a page in the GitHub repository.

> **Open Multy privacy policy**
>
> Open Multy is an independent open-source app. It is not affiliated
> with Zyxel.
>
> **What the app does with your data.** You sign in on Zyxel's own
> sign-in page; the app never sees your password. Zyxel gives the app
> an access token, which is stored on your phone. The app uses it to
> reach Zyxel's cloud service and, through it, your router.
>
> The app reads information from your router, such as WiFi names and
> passwords, connected devices and their addresses, and router
> settings, in order to show it to you and to make the changes you ask
> for. A copy is kept on your phone so screens open quickly; you can
> turn this off under All settings, Saved copies.
>
> **What the developer receives.** Nothing. The app has no analytics,
> no advertising and no tracking, and it sends your data to no server
> other than Zyxel's, whose own privacy policy applies to that
> service.
>
> **Removing your data.** Sign out, or uninstall the app, and the token
> and saved copies are removed from your phone.
>
> **Contact.** Open an issue at github.com/eried/zyxel-multy-x.
