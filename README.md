# Scotty 0.6 — ensemble performance pilot

Scotty is an invitation-only digital sheet music development pilot. Use test accounts and authorized original/test music until institutional privacy, rights and security review is complete.

Android installer: https://scottyup.com/download/
Home: https://scottyup.com/
Director website: https://scottyup.com/director/
Help guides: https://scottyup.com/help/

## Accounts and roles
An administrator approves director accounts. An ensemble owner is its director; a director can designate independently approved co-directors, staff, section leaders and members. Only authorized directors call/queue tunes, start/end performance and change member types. Staff may manage music and ordinary player records, not privileged roles. Section leaders can see reported readiness for their assigned section, not other members' private details.

## Director workflow
Create/select an ensemble, prepare offline director music in the Android app, start a named performance, queue the next song, then launch when ready. The current score stays separate from the repertoire picker. The web and app share cloud performance state, including queue and name. Both offer roster, library and readiness tools; advanced bulk and CSV import in the app opens the full browser dashboard. For Bluetooth/LAN redundancy with the web portal, open the native hybrid performance on a prepared director device and keep it foregrounded as a relay.

## Offline-first and hybrid testing
1. On the director Android device, sign in online and prepare the offline director pack. This registers its Android Keystore signing public key. If the director switches devices, prepare the new device before players refresh.
2. Players join the ensemble online, choose a default part, and refresh/download music AFTER the director device is registered. The app reuses unchanged PDFs and caches trusted public keys. The My Music tab displays downloaded ensemble parts; personal import and set list controls are removed, but old personal PDFs are not deleted.
3. Open the hybrid performance in the native director portal and tap Follow live performance on players' devices. Bluetooth asks for nearby-device permission on compatible phones; both cloud and BLE are active in the hybrid view. Optionally use local private Wi-Fi session codes as another transport.
4. Call a tune, queue another, verify the queue notification leaves current music alone, launch it, switch parts and resume the default on the next call. Try internet off with Bluetooth on, then Bluetooth off with internet on, then both off and choose a downloaded song manually. Test portrait, landscape, light/dark/system appearance and screen wake behavior.
5. The browser portal does not broadcast Bluetooth directly. A foreground native director relay can mirror cloud calls; if internet is unavailable, call from the native hybrid screen.
6. Test on two real Android devices before larger groups. Extended BLE advertising requires compatible Android hardware (Android 8+); reception, Android permission prompts, range and 100-device reliability need physical testing. Signed state uses a device-specific non-exportable ECDSA key and a bounded freshness window. Version ordering rejects older commands; clocks need to be reasonably synchronized. If another director publishes a newer state while the first is offline, the newer state wins rather than silently overwriting it.
7. The readiness dashboard reports downloaded packs and recent online following only; Bluetooth-only receipt cannot be confirmed from a one-way broadcast.

Offline packs remain private and account-scoped, valid for 7 days, limited to 3,000 PDFs / 750 MiB per ensemble. Revocation cannot erase a cached pack or cached trust keys from an offline device. Refresh after changes, and don't distribute sensitive or unauthorized scores. New invitations, new files and roster changes require internet.

The Android Actions workflow analyzes, tests and builds the APK. A [publish-beta] commit publishes only after all steps succeed. Keep the prior release available while testing the new version.

Version 0.6.2.2 [release notes and rehearsal checks](docs/v0.6.2.2.md).

Version 0.6.2.1 release notes and acceptance checks: [docs/v0.6.2.1.md](docs/v0.6.2.1.md). Previous release: [v0.6.2](docs/v0.6.2.md).
