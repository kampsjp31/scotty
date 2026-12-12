# Scotty — 0.1.0 prototype
Independent digital music library for ensembles. Android first, Flutter foundation for future iOS.
## Try it
In GitHub Actions, open **Build Android prototype**, select the latest successful run and download **scotty-debug-apk**. Unzip and install the APK on a test Android device. Debug builds are not store releases.
## Development
Install current stable Flutter and Android SDK. Run `flutter create --platforms=android --org com.scottyapp --project-name scotty --no-pub .` if native files are absent (do not overwrite the existing Dart app or pubspec); or generate a separate shell and copy its android directory and .metadata as the workflow does. Then `flutter pub get`, `flutter analyze`, `flutter run`.
## Included
Original demo rhythm exercises, local PDF imports, search, offline storage, PDF zoom/scroll, and a local editable set list.
## Not yet included
Accounts, actual ensembles, instrument assignment, cloud sync, annotations, director dashboard, iOS build. Demo ensemble is just a label. This app is not ready for student use. No real student data, licensed music or secrets in this repository. Keep all backend access policies private by default. The application ID is a temporary development identifier; review before release.
