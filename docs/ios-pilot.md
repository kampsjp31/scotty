# Scotty for iPhone and iPad — development pilot

The iOS app uses the same Flutter UI, Supabase project, verified accounts, invitations, director roles, music catalog, and performance state as Android and the director website. No separate database or Google OAuth client is needed for the existing browser-based sign-in: iOS registers the existing exact callback URI, com.scottyapp.scotty://login-callback.

## Build status and scope

The iOS workflow builds a simulator app and an unsigned physical-device app on macOS. Neither is an installable TestFlight distribution. A successful build does not prove Google sign-in, PDF rendering, local-network communication or screen wake behavior on a real device.

- Target iOS 15 or later (actual dependency minimum and device support must pass build and device testing).
- Internet-based following, downloaded parts, manual fallback, next-song queue, director tools, and appearance reuse shared Dart code.
- Local Wi-Fi uses the signed state protocol used by Android. First prepare a director's offline music online; then refresh player music so the public signing key is cached. iOS asks for local-network access when needed.
- iOS uses a device-only Keychain signing key and excludes cached music from iCloud/device backups.
- The existing Android-only extended BLE broadcast is **not enabled on iOS**. Internet and local Wi-Fi remain available; cross-platform Bluetooth is future work.
- The browser director portal remains the same. Use test accounts and authorized test music.

## Run on one iPhone or iPad using a Mac

1. Install an Xcode version compatible with the installed macOS and iPhone/iPad OS, and Flutter stable. Run `flutter doctor -v` and resolve iOS toolchain issues.
2. Clone the repository:
   ```sh
   git clone https://github.com/kampsjp31/scotty.git
   cd scotty
   bash scripts/prepare_ios.sh
   open ios/Runner.xcworkspace
   ```
3. In Xcode, select Runner > Signing & Capabilities; choose your Apple developer team and Automatically manage signing. The generated bundle identifier is `com.scottyapp.scotty`. If it is already taken, choose a unique identifier for local development. Do not change the OAuth URL scheme in Info.plist.
4. Connect your iPhone/iPad, trust the Mac, enable Developer Mode if prompted, choose the device and click Run. You can also use `flutter run` after signing is configured.
5. A free Apple account can provision personal devices for development, subject to Apple's provisioning limits and expiration.

## Distribute to musicians with TestFlight

Use an Apple Developer Program team (institutional or personal). Register a unique bundle identifier, create the Scotty App Store Connect record, configure distribution signing, then archive and upload a signed build. TestFlight external testing requires Apple's beta review. The current unsigned CI artifacts cannot be installed on an iPhone. Do not put certificates, provisioning profiles, App Store Connect API private keys or signing passwords in the public repository or chat.

Before institutional testing, complete the privacy/security and copyright review, App Store privacy disclosures and login-policy review. Google sign-in for general users may require an equivalent privacy-preserving login option such as Sign in with Apple under review guideline 4.8; do not assume an education exception applies. Plan account deletion, a privacy policy and support contact before public release.

## First real-device checks

- Google browser sign-in round trip, invitation redemption, correct member assignment and default part.
- Download music; restart app with internet disabled and open My Music.
- Android director -> iOS player and iOS director -> Android player using cloud; queue without interrupting current PDF; launch; switch parts; manual override and resume.
- Repeat on the same private Wi-Fi with internet unavailable; verify signatures, no stale commands and denied local-network permission fallback.
- Portrait/landscape, iPad display, light/dark settings, screen awake during performance and restored timeout afterward.
- Director rename dialogs and repeated save/cancel on iOS.
- Sign out and verify downloaded pack is cleared; test account switching.

The current Android APK remains available at https://beamschoice.com/scotty/download/.
