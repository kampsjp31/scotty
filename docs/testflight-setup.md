# Scotty — private iPhone and iPad TestFlight

This is the same native Flutter app and production Supabase backend used by Android. The TestFlight marketing version comes from pubspec.yaml (currently 0.6.1). The Apple build number is separate. The release workflow uploads a signed binary directly to App Store Connect: it never publishes an IPA or signing credentials as a public release or GitHub artifact.

## One-time setup by the Apple account holder

1. Confirm that the paid Apple Developer Program membership is active in [Membership details](https://developer.apple.com/account). Note your ten-character Team ID.
2. At [Identifiers](https://developer.apple.com/account/resources/identifiers/list), create an explicit App ID named Scotty using `com.scottyapp.scotty`. If Apple says that ID is already taken, choose a unique reverse-DNS identifier instead, and use the exact same value throughout. The sign-in callback URL scheme remains `com.scottyapp.scotty` regardless of bundle ID. No extra capabilities are needed by the current pilot.
3. In [App Store Connect](https://appstoreconnect.apple.com/apps), create a new app: iOS, Scotty, primary language English (U.S.), the bundle ID you registered, SKU `scotty-ios`, and appropriate user access. Creating this record does not publish an App Store listing.
4. On your Mac, make a certificate signing request using [Apple's Keychain Access instructions](https://developer.apple.com/help/account/certificates/create-a-certificate-signing-request). In [Certificates](https://developer.apple.com/account/resources/certificates/list), create an **Apple Distribution** certificate from that CSR. Download and open the certificate to install it in the same Mac's login keychain. In Keychain Access > My Certificates, expand the new Apple Distribution certificate to verify it has its private key, then export the certificate and private key as a password-protected `.p12`. Do not send the file or password in chat.
5. In [Profiles](https://developer.apple.com/account/resources/profiles/list), create an [App Store Connect provisioning profile](https://developer.apple.com/help/account/provisioning-profiles/create-an-app-store-provisioning-profile) under Distribution. Select the exact App ID and the distribution certificate from step 4. Name it Scotty TestFlight and download the `.mobileprovision` file.
6. In [App Store Connect Users and Access](https://appstoreconnect.apple.com/access/integrations/api), open Integrations > App Store Connect API. The Account Holder may need to request and wait for API access. Create a dedicated Team Key named Scotty Upload with Developer role (the upload role). Download the `.p8` once, and note the key ID and issuer ID. Team keys are not limited to a single app; this key should be kept in a restricted GitHub environment, and revoked if no longer needed. See [Apple's API key instructions](https://developer.apple.com/help/app-store-connect/get-started/app-store-connect-api/).

## Configure GitHub secrets (never share in chat)

Go to the Scotty repo's [Settings > Environments](https://github.com/kampsjp31/scotty/settings/environments), create the environment `ios-testflight`, restrict its deployment branch to `main`, and add the following **environment secrets**. If available, require approval from the account holder. Keep your Apple account password, verification codes and signing material private.

| Secret name | Value |
| --- | --- |
| `IOS_DISTRIBUTION_P12_B64` | Base64 text of the exported distribution .p12 |
| `IOS_DISTRIBUTION_P12_PASSWORD` | Password you chose when exporting the .p12 |
| `IOS_APPSTORE_PROFILE_B64` | Base64 text of the App Store Connect .mobileprovision |
| `ASC_API_KEY_ID` | App Store Connect team API key ID |
| `ASC_API_ISSUER_ID` | App Store Connect issuer ID |
| `ASC_API_PRIVATE_KEY` | Raw text of the downloaded .p8 including BEGIN/END lines |

To copy a local file to your Mac's clipboard in the needed format, open Terminal and use (replace each quoted path with your actual file path):

```sh
base64 -i "/path/to/ScottyDistribution.p12" | tr -d '\n' | pbcopy
base64 -i "/path/to/ScottyTestFlight.mobileprovision" | tr -d '\n' | pbcopy
pbcopy < "/path/to/AuthKey_XXXXXXXXXX.p8"
```

Run one line at a time, then paste its clipboard value only into the corresponding GitHub secret input. Delete any unnecessary copies of sensitive files, but keep a secure backup of the signing identity. Never commit these files. The workflow imports the signing identity into an ephemeral keychain, validates profile and bundle ID, verifies the exported app, uploads it directly to Apple, and cleans up the temporary signing files. Credentials can be revoked in Apple Developer/App Store Connect.

## Build and privately distribute

1. Open [Scotty iOS — private TestFlight](https://github.com/kampsjp31/scotty/actions/workflows/ios-testflight.yml), choose **Run workflow** on main, enter the Apple Team ID, registered bundle ID and a new build number (12 for the first build unless already used). Run.
2. The workflow requires iOS SDK 26 or later, runs the shared Flutter tests, archives and signs for both iPhone and iPad, and uploads directly to App Store Connect. Do not assume that the unsigned simulator/physical-device CI build is installable.
3. Wait for Apple's build processing. In the Scotty app record, open TestFlight, complete any export-compliance questions accurately for the app's encryption use, and create a tester group. First test on your own device using an internal tester group. Invite musicians by email as external testers after Apple beta review, rather than using a public link. TestFlight builds expire after 90 days and must be renewed; this does not publish an app in the public App Store.
4. Test using authorized scores and test accounts. Before inviting students or submitting to Apple, complete privacy, music-rights, login-policy, and account-deletion review. Do not assume that the existing Google login qualifies for an exception to Apple's login requirements.

## Acceptance requirements

- Sign in and join an existing ensemble using the production pilot backend, including paired ensemble-owned devices; restart to verify persistence.
- Confirm iPhone and iPad layouts, thumbnail/list views, one-page reading, PDF zoom, screen wake, admin directory, help, and native performance controls.
- Test real mixed Android/iOS ensembles in both director directions, including setlist order, next-piece launch, and synchronized page turns.
- Test downloaded music and the signed local Wi-Fi fallback in both directions; deny and retry local network permission.
- Existing Android extended Bluetooth advertising uses a service-data payload that iOS cannot advertise with CoreBluetooth's peripheral API. The iOS pilot therefore uses cloud and local Wi-Fi; **Bluetooth-only parity requires a redesigned, physically tested cross-platform transport**. Do not expand to v0.6 UI work or describe complete transport parity until that work has passed real-device tests.

## Coordinated releases (0.6.1 and later)
A trusted main-branch commit containing `[publish-ios]` automatically triggers the signed upload after shared tests; manually running the workflow still works. Team and bundle IDs are prefilled, and a blank build number is generated from the workflow run and attempt. Add the processed build to the existing TestFlight groups and submit for beta review if required. No TestFlight invitation or signing setup must be recreated.
