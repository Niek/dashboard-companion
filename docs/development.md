# Developing Dashboard Companion

[Back to the README](../README.md)

## Build and test

Use Flutter 3.50.1 with Dart 3.14. For Android, install JDK 17 and the Android SDK. For iOS, use macOS with Xcode.

Start at the repository root. Run the remaining commands from `app/`.

```sh
cd app
flutter pub get --enforce-lockfile
flutter analyze
flutter test --no-pub
```

The [Android workflow](../.github/workflows/android-apk.yml) runs tests and builds both ARM APKs on Ubuntu. Screenshot tests use separate [Linux and macOS baselines](../app/test/goldens/). Review changes on both platforms when updating the dashboard UI.

### Build for Android

```sh
flutter build apk --release --no-pub --split-per-abi --target-platform android-arm,android-arm64
```

### Install an Android APK

Check which CPU architectures the device supports. Use the serial from the first command in place of `SERIAL`.

```sh
adb devices -l
adb -s SERIAL shell getprop ro.product.cpu.abilist
```

For a device that supports `arm64-v8a`, run the following command. For 32-bit ARM, use `app-armeabi-v7a-release.apk` instead.

```sh
adb -s SERIAL install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

CI and local builds without an upload key use a debug signing key. In-place upgrades require the same signing key as the installed app.

### Build a Google Play bundle

For publishing to Google Play and TestFlight, follow the [release guide](release.md) from the repository root.

Configure `android/key.properties` with `storeFile` (absolute or relative to `app/android/`), `storePassword`, `keyAlias` and `keyPassword`. Keep the keystore and properties private.

```sh
flutter build appbundle --release --no-pub
```

### Build for iOS without signing

```sh
flutter build ios --release --no-codesign
```

### Test scrolling without an account

On the sign-in screen, under **Offline replay**, choose **50 entities** or **2,000 entities**, then tap **Run scroll test**.

### Measure dashboard loading

Add `--dart-define=DASHBOARD_TIMINGS=true` to the release build command above. Install the matching APK and use a read-only account. Start logging before launching the app.

```sh
adb -s SERIAL logcat -v time -s flutter:I | grep DashboardTiming
```

`tMs` counts milliseconds from Dart startup. Compare `cachedFrame` with `lovelaceFrame` or `homeFrame`. For navigation, measure from `select` to the next dashboard frame. `cacheHit` means the app reused the layout on the current socket. Refresh always requests fresh data. Frame markers run after Flutter builds the frame. Android startup, display presentation and later template replies are separate.

`durationUs` gives individual command or decoding times in microseconds. Requests overlap and Home Assistant can batch replies, so don't add their durations. Timing logs omit paths, values and credentials and are disabled by default.

On 12 December 2026, a Poco F1 running ARM64 release builds against the same live server gave these medians. The baseline was `df44b27` with the same timing instrumentation. Each of five cold starts per build opened the saved Lovelace dashboard, switched to Home and back twice, then refreshed Lovelace.

| Time to Flutter frame | Baseline | Optimized |
|---|---:|---:|
| Cold start from Dart main to Lovelace | 2,656 ms | 2,081 ms |
| First switch to Home | 381 ms | 374 ms |
| Return to Home | 398 ms | 155 ms |
| Return to Lovelace (10 samples) | 528 ms | 74 ms |
| Refresh Lovelace | 485 ms | 327 ms |

The app caches up to five dashboards per connection. It requires successful panel and Lovelace event subscriptions before reuse. A targeted update evicts that dashboard, a panel change clears the cache, and reconnect starts empty. The encrypted preview on disk still contains only geometry.

## Inspect dashboards

### From JSON files

Run the inventory tool from `app/`. It accepts one or more JSON dashboard configs, Home Assistant storage wrappers or a JSON array on standard input.

```sh
dart tool/inventory.dart test/fixtures/lounge.json
# Structural counts only because required fields were redacted
dart tool/inventory.dart test/fixtures/lovelace-2026.12.2.json
```

The tool walks the dashboard the same way the app does. It counts configured cards in both branches of a condition, excludes generated children and reports only explicit actions.

### From a live server

Pipe a single-line token from a password manager or another secret source into `dart tool/probe.dart https://ha.example.org`. Replace the URL with your server address. Use `--allow-local-http` only for a trusted local IP. Never put tokens in command arguments or fixtures.

The probe reports aggregate counts for dashboards the account can access. It exits with status 2 if the inventory is incomplete.

### Before sharing an export

For storage dashboards, run `jq -sc -f ../tool/dashboard-structure.jq` followed by the storage file paths. The [filter](../tool/dashboard-structure.jq) keeps structural fields and simple type, condition and action labels. Check custom identifiers before sharing. Keep private exports outside the repository or in an ignored `private/` directory at the repository root or under `app/`.
