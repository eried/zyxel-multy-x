# Live router test run

A template for checking Open Multy against a real Multy X before a
release. Copy the "Run record" section at the bottom for each run and
fill it in. Every test here is harmless: it changes one setting and
puts it back.

## Rules

- Get the owner's go-ahead for each kind of write before you start.
- Never test firmware upload, the admin password, or reboot here.
- Change one thing at a time and restore it before the next test.
- Trust the router, not the screen: after each write, refresh or
  reopen the screen and read the value again.
- A lost answer is not a failure. Port-forward and DNS writes make the
  router reload its network, which often cuts the app's connection.
  Check whether the change landed before calling it broken.
- When driving the phone by script, confirm which screen is showing
  before every tap. The Site tab has a reboot button.

## Setup

| Item | Value for this run |
|---|---|
| App build (commit) | |
| Phone | |
| Router model and firmware | |
| Router WAN address | |
| Test PC (name, LAN address) | |
| Test ports | 47811, 47812 |

For the port tests, run a small TCP and UDP echo listener on the test
PC for both test ports, and probe from a second device on the LAN.
If the router sits behind another router (private WAN address), probe
the router's WAN address from the LAN; hairpin NAT works for TCP and
UDP.

Write down the starting state so you can prove it was restored:

- Port-forward rules:
- DHCP reservations:
- DNS servers:
- UPnP:
- Firewall:
- LEDs per unit:

## Tests

Expected timings are from firmware V2.20(ABKJ.8)C0.

| # | Test | Steps | Pass when |
|---|---|---|---|
| 1 | Read screens | Open Site, Mesh, Devices, WiFi, All settings | Each loads with no error card |
| 2 | Port forward: add | Add TCP rule, test port to the test PC | Row appears at once; TCP answers, UDP silent |
| 3 | Port forward: rename | Change only the name | New name in the list after a refresh |
| 4 | Port forward: protocol | TCP to UDP, then to TCP+UDP | Probe matches the protocol each time |
| 5 | Port forward: WAN port | Change WAN port, keep LAN port | New port answers, old port closed |
| 6 | Port forward: LAN port | Change LAN port | Answer comes from the new listener |
| 7 | Port forward: target | Point the rule at another device | That device answers, the PC gets nothing |
| 8 | Port forward: delete | Delete the test rule | Row gone at once; port closed; original rules intact |
| 9 | Permanent IP: add | Reserve the test PC's current address | Listed within about 15 s |
| 10 | Permanent IP: remove | Remove that reservation | List back to the starting state |
| 11 | UPnP off and on | Use the switch, confirm the dialog | Refresh shows Off, then On (about 20 s each) |
| 12 | LEDs per unit | Off and on, for the main unit and each extender | Row shows "Applying", then the new state, no refresh needed |
| 13 | DNS secondary | Change only Server 2, then restore | "DNS servers saved" in about a minute; other internet settings unchanged; names still resolve |
| 14 | Firewall on and off | Use the switch, confirm the dialog, restore the starting state | Row shows "Applying", then the new state after about half a minute; internet still works |

Things worth knowing while you watch:

- The router's port-forward list lags one to two minutes behind a
  change. The app shows the change at once and swaps in the router's
  list when it agrees.
- An extender reports an LED change several seconds after the main
  unit does.
- Saving DNS restarts the router's internet connection: expect a blip
  of a few seconds.

## Run record (copy from here)

Date:
Tester:

| # | Result (pass / fail / skipped) | Notes |
|---|---|---|
| 1 | | |
| 2 | | |
| 3 | | |
| 4 | | |
| 5 | | |
| 6 | | |
| 7 | | |
| 8 | | |
| 9 | | |
| 10 | | |
| 11 | | |
| 12 | | |
| 13 | | |
| 14 | | |

Restored to the starting state (yes / no, and what differs):

Problems found:

Fixes made because of this run:

Not tested and why:
