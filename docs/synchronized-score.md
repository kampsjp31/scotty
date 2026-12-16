# Synchronized score (0.5.2)
Use this for handbells and any group that reads the same complete score.

1. In the library, upload the full score PDF using instrument **All**. This deliberately shares it with every authorized ensemble member. Instrument **Score** remains director-only. Each song must have exactly one All PDF.
2. Refresh downloaded music on every device. All devices must run the updated app.
3. In the native director portal, choose Live, start a named performance, queue a piece and enable **Synchronized score** before tapping Launch next tune. The shared PDF opens at page 1. For the existing hybrid screen the same option appears next to Launch.
4. Tap the right edge of the score to advance or the left edge to go back. The director and all following devices display the same PDF page; players cannot accidentally turn pages independently in follow mode. In manual mode a player can still browse local music and resume following.
5. Disable Synchronized score before launching a normal piece; independent part selection and scrolling return.

The app publishes an absolute page number with a version and command ID, rather than a relative page turn. Cloud Realtime, signed Android Bluetooth and signed local Wi-Fi carry the same state. Local Wi-Fi requires existing session setup; iOS Bluetooth is not implemented yet. Paging is one page at a time and fit-to-screen. The web dashboard shows the current synchronized page but page control is in the native app. Old apps must update to participate in shared paging.

## Acceptance checks
- Test a 3+ page PDF labeled All alongside a director-only Score and individual parts. The director and two different members must display All and page 1.
- Tap right, right, left, then try beyond the first/last page. Validate screen, portrait/landscape, full-screen and reconnection.
- Disconnect one member, turn two pages, reconnect; confirm the most recent absolute page is displayed. Test manual mode and then resume.
- Queue another tune without resetting the current page, launch it and confirm page 1; disable shared mode and launch a conventional piece.
- Confirm members/staff cannot publish a page, a missing All PDF cannot launch, and Score-only files remain private.
- Repeat on Android Bluetooth, Wi-Fi/LAN and cloud separately; iOS uses cloud or local Wi-Fi after a signed installation is available. Device timing and a large ensemble remain physical acceptance tests.
