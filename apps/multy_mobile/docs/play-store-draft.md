# OpenMulty — Google Play Store listing draft

> Placeholder/draft only. Nothing here has been submitted to Play Console.
> You (the owner) still need to: pay the one-time $25 Google Play Developer
> registration fee, produce the visual assets, and host the privacy policy.

---

## 1. Basic metadata

| Field | Value |
|---|---|
| App name | **OpenMulty** |
| Package / Application ID | `cl.ried.multyx.multy_mobile` |
| Default language | English (United States) — `en-US` |
| Developer | (your registered Play Console account) |
| App or game | App |
| Free or paid | Free |
| Contains ads | No |
| In-app purchases | No |
| Primary category | **Tools** |
| Secondary category (optional) | Productivity |
| Tags (choose up to 5 in Console) | Utilities, Network, Router, Mesh Wi-Fi, Open source |
| Content rating | Everyone |
| Target audience | 18+ (networking utility; not directed at children) |

---

## 2. Short description (≤80 characters)

Use any one of these. The first is the recommended default.

- **`Open-source client for Zyxel Multy X & U mesh routers. No cloud, no lock-in.`** (77 chars)
- `Manage your Zyxel Multy mesh Wi-Fi. Open source. Works after EOL.` (65 chars)
- `Community client for Zyxel Multy X/U mesh routers. Open source.` (63 chars)

---

## 3. Full description (≤4000 characters)

```
OpenMulty is a free, open-source client for Zyxel Multy X (WSQ50) and
Multy U (WSQ20) mesh Wi-Fi routers.

Zyxel discontinued the official Multy app, leaving thousands of mesh
routers without a way to manage them. OpenMulty is a community-built
replacement that talks to your router directly — so you can keep
running the hardware you already own.

What it does
• Sign in with your existing Zyxel cloud account
• Discover every Multy node paired to your account
• See each node's online status, model, and connectivity
• Manage Wi-Fi: SSID, password, band (2.4 GHz / 5 GHz)
• Manage the guest network
• Reboot a node, or the whole mesh
• DHCP settings and reserved leases
• Port forwarding (TCP, UDP, TCP+UDP)
• LAN scan: find every device on your network in seconds, no login

What's different
• 100% open source. Source code and issue tracker on GitHub.
• No analytics, no ads, no telemetry, no account on our servers.
• Your credentials stay on your device. The app talks to Zyxel's
  cloud and to your router — never to us.
• Works whether or not Zyxel's cloud services keep running: the
  project is designed to keep going even after the vendor's
  servers go dark.

Supported hardware
• Zyxel Multy X (WSQ50)
• Zyxel Multy U (WSQ20)
Other Multy models may work partially. Report issues on GitHub.

Important
This is an INDEPENDENT project, not affiliated with, endorsed by, or
supported by Zyxel Communications Corporation. "Zyxel" and "Multy"
are trademarks of their respective owners and are used here only
to describe compatibility.

Because this app talks to Zyxel's own cloud, it depends on those
services being reachable. Features that need cloud connectivity will
stop working if Zyxel turns the servers off; local LAN features will
keep working.

Source code, bug reports, and contributions:
https://github.com/eried/zyxel-multy-x
```

(~1,700 characters — plenty of room to extend later.)

---

## 4. Keywords & discoverability

Play Console doesn't take a free-form keyword field, but these words should
appear naturally in the full description (they already do):

- `zyxel`, `multy`, `multy x`, `multy u`, `wsq50`, `wsq20`
- `mesh wifi`, `mesh router`, `wifi router`, `router admin`
- `open source`, `community`, `third-party`
- `port forwarding`, `guest network`, `lan scan`

---

## 5. Required visual assets — checklist

| Asset | Spec | Status | Notes |
|---|---|---|---|
| App icon | 512 × 512 PNG, 32-bit, ≤1 MB, no alpha | **TODO (you)** | Use the same mark as the in-app launcher icon. Flat, high contrast, no text. |
| Feature graphic | 1024 × 500 PNG/JPG, ≤15 MB, no alpha | **TODO (you)** | App name + tagline. Do NOT embed critical info in the outer 50 px — Play crops it. |
| Phone screenshots | 2–8 images, 1080 × 1920 (or 9:16), PNG/JPG | **TODO (you)** | Suggested shots: (1) node list, (2) Wi-Fi settings, (3) guest network, (4) port forwarding list, (5) LAN scan results. |
| 7-inch tablet screenshots | Optional, 1024 × 1600 | Optional | Skip unless you test on tablet. |
| 10-inch tablet screenshots | Optional, 1280 × 1920 | Optional | Skip unless you test on tablet. |
| Promo video (YouTube link) | Optional | Optional | A 30-sec screen recording helps but is not required. |

**You need to produce yourself:** the icon render, the feature graphic, and
at least two phone screenshots. Everything else can wait.

---

## 6. Content rating questionnaire — draft answers

Play uses the IARC questionnaire. Draft answers:

| Question area | Draft answer |
|---|---|
| Violence | None |
| Sexuality / nudity | None |
| Profanity / crude humor | None |
| Controlled substances | None |
| Gambling | None |
| User-generated content | **No** — the app does not host, share, or display content submitted by other users |
| User-to-user communication | **No** |
| Shares user location | **No** |
| Allows users to purchase digital goods | **No** |
| Collects personal info | **Minimal** — Zyxel cloud credentials entered by the user, stored locally on-device only |
| Health / medical info | None |

Expected IARC result: **Everyone / 3+ / PEGI 3 / ESRB Everyone**.

---

## 7. Data safety section — draft answers

Fill this in Play Console → App content → Data safety.

### Data collection

**Does your app collect or share any of the required user data types?**
→ **Yes** (because Zyxel account credentials count, even though they stay on device)

| Data type | Collected? | Shared with third parties? | Purpose | Required or optional |
|---|---|---|---|---|
| Name | No | — | — | — |
| Email address | **Yes** (Zyxel account email) | No (sent only to Zyxel's own servers) | App functionality, account management | Required |
| User IDs | **Yes** (Zyxel account ID / JID) | No | App functionality | Required |
| Password | **Yes** | No (sent only to Zyxel's own servers) | App functionality, account management | Required |
| Device or other IDs | No | — | — | — |
| Precise / approximate location | No | — | — | — |
| Photos / videos / audio / files | No | — | — | — |
| Contacts | No | — | — | — |
| Calendar | No | — | — | — |
| App activity / analytics | No | — | — | — |
| Crash logs | No | — | — | — |
| Diagnostic info | No | — | — | — |
| Financial info | No | — | — | — |
| Health / fitness | No | — | — | — |

### Security practices

- Data is encrypted in transit: **Yes** (HTTPS / TLS to Zyxel endpoints; XMPP over TLS).
- Users can request data deletion: **Yes** — all app data is local and can be removed by signing out of the app or clearing app storage. There is no developer-side account to delete.
- Does the app follow Google Play's Families Policy? **No** (not directed at children).
- Has the app been independently security reviewed? **No**.

### Note for the reviewer (free-form)

```
OpenMulty is a third-party open-source client for Zyxel Multy mesh
routers. The app does not have a backend operated by the developer.
All credentials the user enters are sent only to Zyxel's own cloud
(mycloud.zyxel.com, the official XMPP service) and to the user's
own router on the local network. No data is sent to the developer.
No analytics, ads, or telemetry are included. Source code is public
at https://github.com/eried/zyxel-multy-x — the data-safety claims
above can be verified by audit.
```

---

## 8. Privacy policy — boilerplate

Play requires a public URL for the privacy policy. Recommended: host from
the repo via GitHub Pages at a stable URL like
`https://eried.github.io/zyxel-multy-x/privacy.html` (enable Pages in the
repo's Settings → Pages, source = `main` branch `/docs` folder; then put
the file at `/docs/privacy.html` or `/docs/privacy.md`).

```markdown
# OpenMulty — Privacy Policy

_Last updated: <YYYY-MM-DD>_

OpenMulty ("the app") is an open-source third-party client for Zyxel
Multy X and Multy U mesh routers. The app is published by Erwin Ried
as a free, non-commercial project. The source code is available at
https://github.com/eried/zyxel-multy-x.

## What data the app handles

To let you manage your router, the app asks you for the email address
and password of your existing Zyxel cloud account. These credentials
are:

- **Stored only on your device**, in the app's private storage.
- **Sent only to Zyxel's own servers** (the official Zyxel cloud and
  XMPP infrastructure) and to your router over your local network.
- **Never sent to the developer** or any third party.

The app also reads information about devices visible on your local
network (LAN scan) and about your router's configuration. This
information stays on your device.

## What the app does NOT do

- No analytics, telemetry, crash reporting, or usage tracking.
- No advertising, no advertising SDKs, no ad IDs.
- No in-app purchases.
- No developer-operated backend. The developer cannot see your
  router, your account, or anything you do in the app.

## Permissions

The app requests only the permissions it needs to find and talk to
your router:

- **Internet access** — to reach your router and Zyxel's cloud.
- **Local network access** — to discover and manage your mesh nodes.

## Third-party services

The app communicates with services operated by **Zyxel Communications
Corporation** (mycloud.zyxel.com and related endpoints). Those
services are covered by Zyxel's own privacy policy:
https://www.zyxel.com/global/en/about-zyxel/privacy-policy

The developer has no control over, and takes no responsibility for,
Zyxel's handling of your data.

## Data retention and deletion

All app data is stored locally on your device. To delete it, sign out
of the app, uninstall the app, or clear its storage in Android
Settings. There is no server-side account to delete because the
developer does not operate one.

To delete the Zyxel account itself, contact Zyxel directly.

## Children

The app is not directed at children under 13 (or the equivalent age
in your jurisdiction) and does not knowingly collect data from them.

## Changes

Updates to this policy will be posted at the same URL as this
document and announced in the GitHub repository.

## Contact

Open an issue at https://github.com/eried/zyxel-multy-x/issues or
email the address listed in the GitHub profile.
```

---

## 9. Trademark / attribution note

Play reviewers sometimes flag third-party apps that use another company's
brand name. The disclaimer already in the full description ("INDEPENDENT
project, not affiliated with…") is usually enough, but keep it visible in:

- The full description (already done above)
- An "About" screen in the app itself
- The privacy policy
- The repo README

If Play review pushes back, offer to prefix the store name with "OpenMulty
— unofficial client for…" — it is a well-worn fix.

---

## 10. Publishing checklist (owner-only tasks)

The remaining work is all stuff only you can do:

- [ ] Pay the one-time **$25 Google Play Developer registration fee**
      at https://play.google.com/console/signup — personal account is fine
      for a hobby project, no company needed.
- [ ] Complete Google Play Developer identity verification (ID + address;
      can take a few days).
- [ ] Produce the three must-have assets: **icon 512×512, feature graphic
      1024×500, and 2+ phone screenshots**.
- [ ] Enable **GitHub Pages** on the repo and publish the privacy policy
      above at a stable URL. Paste that URL into Play Console → App
      content → Privacy policy.
- [ ] Generate a signed **AAB (Android App Bundle)** from the Flutter
      project (`flutter build appbundle --release`) and upload it to the
      **Internal testing** track first, not Production.
- [ ] Add 1–2 internal testers (your own second Google account works) and
      verify install flow before promoting to Closed → Open → Production.
- [ ] Fill the **Target audience** declaration (18+).
- [ ] Fill the **Data safety** form using section 7 above.
- [ ] Run the **Content rating** questionnaire using section 6 above.
- [ ] Accept the Google Play Developer Distribution Agreement and the US
      export declaration. (Only you can do this — the agent cannot.)
- [ ] Submit for review. First review usually takes 1–7 days.

---

_Generated as a placeholder draft. Re-generate or edit freely before
submitting — nothing here is final._
