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

## Hybrid performance in 0.6.3

See [setup and rehearsal checks](docs/v0.6.3.md). Prepare the director device first, then refresh the players. Open Hybrid performance on the native director device. Keep the app foregrounded. Nearby routes start automatically with permission. The website still needs internet.

Offline packs remain private and account-scoped, valid for 7 days, limited to 3,000 PDFs / 750 MiB per ensemble. Revocation cannot erase a cached pack or cached trust keys from an offline device. Refresh after changes, and don't distribute sensitive or unauthorized scores. New invitations, new files and roster changes require internet.

The Android Actions workflow analyzes, tests and builds the APK. A [publish-beta] commit publishes only after all steps succeed. Keep the prior release available while testing the new version.

Version 0.6.2.2 [release notes and rehearsal checks](docs/v0.6.2.2.md).

Version 0.6.2.1 release notes and acceptance checks: [docs/v0.6.2.1.md](docs/v0.6.2.1.md). Previous release: [v0.6.2](docs/v0.6.2.md).
