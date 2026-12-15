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

For a single switch tap on a writable test dashboard, compare `actionStart` with `actionFrame` (first Flutter frame after dispatch), `actionState` (matching entity update) and `call_service` (command reply). The update and reply can arrive in either order. The frame timing excludes gesture recognition and physical display latency.

On 12 December 2026, a Poco F1 running ARM64 release builds against the same live server gave these medians. The baseline was `df44b27` with the same timing instrumentation. Each of five cold starts per build opened the saved Lovelace dashboard, switched to Home and back twice, then refreshed Lovelace.

| Time to Flutter frame | Baseline | Optimized |
|---|---:|---:|
| Cold start from Dart main to Lovelace | 2,656 ms | 2,081 ms |
| First switch to Home | 381 ms | 374 ms |
| Return to Home | 398 ms | 155 ms |
| Return to Lovelace (10 samples) | 528 ms | 74 ms |
| Refresh Lovelace | 485 ms | 327 ms |

The app caches up to five dashboards per connection. It requires successful panel and Lovelace event subscriptions before reuse. A targeted update evicts that dashboard, a panel change clears the cache, and reconnect starts empty. The encrypted preview on disk still contains only geometry.

### Filtered startup on Shelly

**Decision — keep the full entity feed.** We reverted the filtering prototype. It showed six tiles 253 ms sooner (10.4%), but increased total processing time and added 85 net lines of client code to discover dependencies and manage overlapping subscriptions. The startup gain did not justify the extra work and complexity.

The prototype used `subscribe_entities.entity_ids` to request entities referenced across all tabs of a saved Lovelace dashboard. Home, Areas and local `auto-entities` include rules used the full feed from the start. The first dynamic template result, dashboard switch or reload triggered a full subscription if needed. The prototype kept the filtered feed active until the replacement snapshot arrived. A separate Shelly replay verified that an initially empty template gained a row, received a state update and showed the updated value after switching back and refreshing.

On 15 December 2026 we compared ARM64 release builds on a Shelly Jenna (Android 11) with timings enabled. A private WebSocket replay through ADB used one recorded state per entity, a reconstructed registry, the same Lovelace configuration and simulated template and weather replies. We warmed the layout, then force-stopped the benchmark app before each of five cold starts per build. The baseline was `392d51b`. This comparison excludes live login, route selection and Home Assistant server load.

| Median time | Full feed | Filtered startup |
|---|---:|---:|
| Launch to six tiles with values | 2,424 ms | 2,171 ms |
| Launch to tiles with clock | 2,472 ms | 2,263 ms |
| Authentication complete to dashboard connected | 618 ms | 442 ms |
| First switch to Home | 619 ms | 640 ms |
| Cached return to Lovelace | 229 ms | 233 ms |
| Refresh Lovelace | 113 ms | 113 ms |

We sampled the display roughly every 50 ms for the first two rows. Navigation times run from selection to Flutter's frame callback. The first snapshot shrank from 3,648 states to 74. The template then triggered a full snapshot, which took another 243 ms of decoding and state application on the UI isolate. Total measured large-message decoding and snapshot work rose from 329 to 420 ms.

We also tested two other ways to time the full subscription. Fetching the full feed as soon as the template subscribed delayed the clock to 2,545 ms. Waiting for non-empty rows pushed the first switch to Home to 1,056 ms because the template stayed empty until the switch.

### Offline Mac release benchmark

Run [benchmark.dart](../app/tool/benchmark.dart) in a temporary macOS project. It uses the mobile app's widgets and synthetic data. It opens a local window, prints results and exits. It needs no Home Assistant credentials, network connection to a server or paired devices.

From the repository root on a Mac with the Flutter dependencies cached, run the following commands.

```sh
host="$(mktemp -d)/bench"
flutter create --platforms=macos --no-pub --project-name dashboard_companion "$host"
cp -R app/lib app/assets app/pubspec.yaml app/pubspec.lock "$host/"
cp app/tool/benchmark.dart "$host/lib/main.dart"
sed -i '' '/self.setFrame(windowFrame/a\
    self.setContentSize(NSSize(width: 480, height: 800))\
    self.center()
' "$host/macos/Runner/MainFlutterWindow.swift"
(
  cd "$host" &&
  flutter pub get --offline --enforce-lockfile &&
  flutter build macos --release --no-pub &&
  for run in 1 2 3; do
    build/macos/Build/Products/Release/dashboard_companion.app/Contents/MacOS/dashboard_companion
  done
)
```

For a baseline, use the same harness and substitute the earlier revision's `app/lib` before copying the benchmark entry point. Keep the window visible and the display scale unchanged. Times are median/p95 in microseconds. Grouping uses 10 warm-ups and 100 samples with 2,000 sensors in 25 rooms. Frame tests use 20 warm-up updates and 120 measured steps each, with a 150-tile sections view. The switch test alternates Home and Lovelace with both dashboards already available locally. Flutter reports build and raster durations separately. Neither includes network time or measures presentation on an Android display.

On 13 December 2026, the ARM64 macOS release ran with Impeller Metal at 480 × 800 logical pixels and 2× display scale. Each column shows the median of three runs for each statistic.

| Workload | Baseline `1b7296a` median / p95 (ms) | Optimised median / p95 (ms) |
|---|---:|---:|
| Group Home sensors | 3.277 / 3.496 | 0.890 / 1.013 |
| Visibility change, build | 2.469 / 2.712 | 1.178 / 1.575 |
| Visibility change, raster | 0.256 / 0.312 | 0.583 / 0.846 |
| Auto-entities change, build | 2.402 / 2.593 | 1.390 / 1.927 |
| Auto-entities change, raster | 0.265 / 0.330 | 0.528 / 0.872 |
| Scroll, build | 0.256 / 1.113 | 0.244 / 0.858 |
| Scroll, raster | 0.713 / 1.063 | 0.621 / 0.928 |
| Switch dashboards, build | 6.418 / 15.572 | 6.084 / 10.526 |
| Switch dashboards, raster | 0.346 / 0.431 | 0.316 / 0.394 |

Section changes took less time to build and more time to rasterise. Scrolling varied across runs. Measure frame delivery on the target panels before drawing conclusions about FPS.

Seven 220-point picture cards loaded a synthetic 1920 × 1080 PNG. Decoded pixel storage fell from 24.61 to 2.91 MiB, estimated from the actual image dimensions at four bytes per pixel. The test PNG was 18,844 bytes. The shared 24 MiB allowance covers estimated pixels and encoded originals retained for zoom. Large originals can reduce the savings. Near the limit the app reduces resolution and zoom can fall back to the preview of the same frame. Network buffers, temporary decoder allocations and GPU overhead are outside this estimate. Total process memory was not measured.

In the Mac widget test, scrolling a camera card out of the list and back four times took five image requests on build 11. With the cache, Sections and Masonry each made one request and restored the decoded picture on the first frame of all four returns. The test simulates a 500 ms response delay. Up to 32 off-screen pictures share the same 24 MiB allowance. The oldest go first when visible cards need space, and memory pressure clears all off-screen entries.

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
