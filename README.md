# Scotty 0.4 — Android director and offline pilot

Scotty is an invitation-only digital sheet music development pilot. Use test accounts and original or authorized test music. The cloud pilot, Google sign-in, named player rosters, personal defaults and online live calls remain available.

- Android installer: https://beamschoice.com/scotty/download/
- Director website: https://beamschoice.com/scotty/

## Director portal
Sign into your account in Ensembles, then tap the director shield in the main toolbar. Create/select an ensemble, call songs online, open the score, manage song details and PDFs, invite/edit/remove players and prepare an offline music pack. Changes use the same cloud database as the website. The full dashboard opens in the system's secure browser tab for CSV roster imports and smart bulk/folder imports (may require browser sign-in).

## Offline performance
1. While online, each player chooses their usual default part and taps **Prepare offline music** in Ensembles. The director prepares the entire ensemble catalog in the director portal. Download again after changes to music, roles, or defaults.
2. Everyone joins the same trusted private Wi-Fi network or hotspot. Internet access is not needed; make sure the network permits device-to-device traffic.
3. Open **Offline performances** (Wi-Fi-off icon). The director opens the ensemble and starts a local host. Keep Scotty open and share the generated local session code privately.
4. Players open their own downloaded ensemble pack, join offline performance and enter the code.
5. The director calls a song. Players open the corresponding local PDF; alternate authorized parts can be selected for the current piece. The next call returns to the default part when present. Browse offline music separately when there is no local network.

The host sends authenticated song IDs and command numbers over local TCP. It does not distribute PDFs, cloud session tokens, rosters or emails. A trusted private network is required; this is not an audited production transport. Offline and online performance modes are deliberately separate. No automatic cloud failover or offline editing/sync of the cloud roster/catalog is provided. Keep both host and player apps foregrounded.

Offline snapshots are account-scoped, stored privately, and limited to 7 days, 3,000 PDFs and 750 MiB per ensemble. They are removed on explicit sign-out or switching accounts. Previously downloaded files cannot be remotely revoked while the device is offline; refresh the pack online after any changes. No production data, sensitive student records, or copyrighted music without appropriate rights. Android 17 local-network permission may be required. Device-to-device behavior and scale need physical testing.

## Development
The Android Actions workflow analyzes, tests and builds the APK; a commit marked [publish-beta] or an explicitly requested publishing workflow publishes the raw APK only after success. Use the existing development backend, not a production environment. The schema migration history includes the original cloud setup and subsequent changes; the live development database is the current source of truth. Never expose server secrets.
