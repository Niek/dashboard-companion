# Dashboard Companion

A native Flutter client for Home Assistant on Android 8.1+ and iOS 15+. Browse entities by floor and area in Home or open an existing Lovelace dashboard.

<p align="center">
  <a href="https://play.google.com/apps/internaltest/4699089780327704641"><img src="docs/badges/google-play.svg" height="44" alt="Join the Google Play internal test for Android"></a><br>
  <sub>Sign in with an invited Google account.</sub>
</p>

## Try it

1. Tap **Find nearby servers** or enter your HTTPS server origin. Verify the address before connecting. HTTP requires explicit consent for a local IP and exposes credentials and states to the network.
2. Use a dedicated non-admin account on shared screens. Enable **Read-only mode** before connecting to disable service calls. Tap **Connect** to open the sign-in form. If the server offers multiple sign-in methods, choose one first. For manual setup, choose **Use a long-lived token**.
3. Use the top-left menu to choose a dashboard and the tabs to switch views. Home groups entities by floor and area. By default, tap a tile for details or its icon to toggle supported entities. Dashboard actions can override these gestures.
4. If the selected dashboard is missing or unsupported, choose **Open native Home** to explicitly change the saved destination. This can show more entities than a customized dashboard. Home Assistant account permissions determine access.

One account is saved in Android Keystore-backed storage or iOS Keychain. Use **Sign out** in the dashboard picker or top-right menu or **Forget account** on the recovery screen to remove it locally. Revoke tokens in Home Assistant if needed. No kiosk lock is available yet.

During a disconnect the last view stays read-only and reconnects automatically. A cold start can show an encrypted layout preview without entity values. If an action could not be confirmed, check the live state before trying it again.

For a self-contained benchmark, choose **50 entities** or **2,000 entities**, then **Run scroll test**. No account is needed.

## Build and test

Use Flutter 3.50.1, Dart 3.14, JDK 17 and the Android SDK. Run from the project root.

```sh
cd app
flutter pub get --enforce-lockfile
flutter analyze
flutter test
flutter build apk --release --split-per-abi --target-platform android-arm,android-arm64
# macOS with Xcode
flutter build ios --release --no-codesign
```

The [Android workflow](.github/workflows/android-apk.yml) runs tests and builds both ARM APKs on Ubuntu. Screenshot tests use separate Linux and macOS baselines in `app/test/goldens/`. Review changes on both platforms when updating the dashboard UI.

CI and local builds without an upload key use a debug signing key. Use the same key for in-place upgrades. Install the matching ABI from `app/build/app/outputs/flutter-apk/`.

```sh
adb devices -l
adb -s SERIAL shell getprop ro.product.cpu.abilist
adb -s SERIAL install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

For Google Play, configure `app/android/key.properties` with `storeFile` (absolute or relative to `app/android/`), `storePassword`, `keyAlias` and `keyPassword`. Keep the keystore and properties private. Run `flutter build appbundle --release` from `app/`.

## Inspect dashboards

From `app/`, pass one or more JSON configs, HA storage wrappers or an array on stdin. The inventory and app use the same traversal. It counts configured cards, including both alternative branches, and excludes generated children. It reports explicit actions only.

```sh
dart tool/inventory.dart test/fixtures/lounge.json
# Structural counts only, required fields were redacted
dart tool/inventory.dart test/fixtures/lovelace-2026.12.2.json
```

The optional live probe takes a single-line token on stdin from a password manager or other secret source. Run `dart tool/probe.dart https://ha.example.org` at the receiving end of that pipe. Use `--allow-local-http` only for a trusted local IP. The probe prints aggregate counts and exits with status 2 for a partial inventory. It uses the account's permitted panels. Never put tokens in command arguments or fixtures.

For storage dashboards, [dashboard-structure.jq](tool/dashboard-structure.jq) keeps only structural fields and simple type, condition and action labels. Run it with `jq -sc -f` against dashboard storage files. Check custom identifiers before sharing. Keep private exports outside the project or under `private/`.

Project code is [MIT licensed](LICENSE). The bundled Material Design Icons font includes the [Pictogrammers notice](app/assets/fonts/MDI-LICENSE) and [Apache 2.0 license](app/assets/fonts/Apache-2.0.txt).
