<h1 align="center">
  <img src="design/icon.svg" width="88" alt=""><br>
  Dashboard Companion
</h1>

<p align="center">
  Fast, native Home Assistant dashboards for phones, tablets and wall panels.<br>
  Open your existing Lovelace dashboard or browse your home by floor and area.
</p>

<p align="center">
  <strong>Live tiles in 3.15 seconds</strong> on a Shelly wall panel, compared with 17.86 seconds in Home Assistant Companion.<br>
  <a href="benchmark.md">See the wall panel benchmarks</a>
</p>

<p align="center">
  <a href="https://play.google.com/store/apps/details?id=nl.niek.dashboardcompanion"><img src="docs/badges/google-play.svg" height="44" alt="Join the Dashboard Companion open beta on Google Play"></a>
  <a href="https://testflight.apple.com/join/vUaSdnbe"><img src="docs/badges/testflight.svg" height="44" alt="Join the public TestFlight beta for iPhone and iPad"></a><br>
  <sub>Android 8.1+ · iOS 15+<br>Each public beta opens after store approval. You can also <a href="https://play.google.com/apps/testing/nl.niek.dashboardcompanion">join the Android beta on the web</a>.</sub>
</p>

<p align="center">
  <img src="docs/screenshots/home.png" width="320" alt="Home in light mode with kitchen, living room and bedroom tiles grouped by floor">
  <img src="docs/screenshots/lovelace.png" width="320" alt="Living room dashboard in dark mode with sliders for ceiling light brightness and garden blinds">
</p>

## How fast is it on a wall panel?

On a Shelly Jenna running Android 11, Dashboard Companion took **82% less time** to show six lighting tiles with live values after a cold start. The median wait was **14.7 seconds shorter**.

| Switching tabs | Dashboard Companion | Home Assistant Companion |
|:--|--:|--:|
| Lights → covers | **315 ms** | 1,364 ms |
| Covers → lights | **214 ms** | 974 ms |

These are medians from five rounds on the same seven-tab dashboard. Dashboard Companion used a mix of local and public connections. Home Assistant Companion used public HTTPS throughout. [See the full results and test setup](benchmark.md).

## Get started

**Setting up a shared screen?** Use a dedicated non-admin account. For a display-only panel, turn on **Read-only mode** before connecting. The app has no kiosk lock.

1. **Find your server.** Tap **Find nearby servers** or enter your Home Assistant address, such as `https://home.example.org`. Check the address before connecting.
2. **Sign in.** Tap **Connect** and choose a sign-in method if prompted. To sign in with a token, select **Use a long-lived token** first.
3. **Pick a dashboard.** Open the top-left menu. **Home** automatically groups devices and sensors by floor and area. On a Lovelace dashboard, use the tabs to switch views.

Use HTTPS whenever possible. HTTP requires explicit permission for a local IP address and exposes credentials and device states to anyone on the network.

### Use local and public addresses together

With both addresses saved, the app tries them in parallel whenever it starts or reconnects. The first connection to authenticate loads your dashboard. Away from home, you can connect over HTTPS without waiting for the local address to time out.

Sign in at home using your public **HTTPS** address. If you already have a single address saved, sign out and sign in again. The app looks up the local address automatically. No Wi-Fi name or location permission is needed.

If the app finds a local HTTP address, check it before choosing **Allow HTTP**. The app checks the server's advertised public address and instance ID before sending credentials over HTTP. Discovery can be spoofed, so only allow HTTP on trusted networks. Choose **HTTPS only** to keep the connection encrypted.

## Using the dashboard

- **Wake the screen.** The app checks the connection when it returns to the foreground. It keeps a healthy connection and reconnects automatically if the feed is offline or unresponsive. Controls stay disabled while the dashboard is offline.
- **View or control a device.** Tap a tile for details or tap its icon to toggle a supported device. Lovelace cards can override these gestures.
- **View an image.** Tap a picture or its full-screen icon, then pinch to zoom and drag to pan. A configured tap action takes precedence. Open a camera or image tile in Home to see its picture. Scrolling back can show the same camera snapshot from memory. Use the refresh button to get a new still.
- **Check the weather.** The `weather-forecast` card shows current conditions and up to five forecast periods. Set `forecast_type` to `daily`, `hourly` or `twice_daily`. Use `show_current: false` or `show_forecast: false` to hide either section.
- **Adjust a blind.** On tiles with `cover-position`, drag the blind up to open or down to close. The percentage shows how much is open. Release to send the position, or use the open, stop and close buttons when supported.
- **Control music.** Use the − and + buttons beside the playback controls to adjust volume. Tap the player name for a precise volume slider when supported. The card shows artwork, track and artist when available.
- **Browse an Areas dashboard.** Select it by its Home Assistant name, then tap a room to see its controls grouped by type. The native layout respects hidden areas, hidden entities and your saved ordering. Use Back to return to the floor overview.
- **Switch layouts.** In Home, tap the list or grid icon in the top bar to switch between rows and tiles.
- **Recover a missing or unsupported dashboard.** Choose **Open native Home** to save Home as your new default. Home may show more devices than a custom dashboard. Your Home Assistant account determines what you can access.

### Which widget colours are supported?

Set `color` in Home Assistant to a Lovelace colour name such as `light-blue` or a quoted hex value such as `'#93c47d'`. Dashboard Companion uses the default Home Assistant palette for tiles, entity rows and cards, buttons, headings, shortcuts and badges. Shortcut badges need explicit text or an icon.

Active tiles also colour their switches, sliders and blind controls. Inactive entities such as lights that are off use a neutral colour. Custom themes, `card_mod` styles and colour templates are unsupported.

### How do I align a Markdown header?

Set `header.layout` on the Lovelace view. The default is `center`. Use `start` for leading alignment or `responsive` to move badges beside the heading on screens at least 768 logical pixels wide. Markdown cards in the body keep their usual alignment.

Badges wrap below the heading by default. Set `badges_position: top` or `badges_wrap: scroll` under `header` to put them above the heading or in a horizontal scrolling row. Badges alongside a responsive heading always wrap.

### Which picture and music cards work?

Lovelace supports `picture`, `picture-entity` and `picture-glance` with still images. Glance entities appear as read-only rows. Images must come from the connected Home Assistant server, such as `/local/`, uploaded images, local media or Home Assistant image proxies. External image hosts, redirects and live camera streams are unsupported.

Use `media-control` for the music player. The app displays `custom:mini-media-player` as a standard player and ignores its custom options. Tiles also support `media-player-playback`, `media-player-volume-slider` and `media-player-volume-buttons`.

```yaml
type: vertical-stack
cards:
  - type: picture
    image: /local/kitchen.jpg
  - type: media-control
    entity: media_player.kitchen
```

### Can I use `custom:auto-entities`?

Yes, for entity lists and grids or stacks of native cards (`card_param: cards`). For example, this list shows only lights that are on and disappears when you turn the last one off.

```yaml
type: custom:auto-entities
card:
  type: entities
  title: Lights on
filter:
  include:
    - domain: light
      state: "on"
sort:
  method: name
show_empty: false
```

You can include or exclude entities by domain, entity ID, name, state, attributes or area. The app supports `*` wildcards, numeric comparisons, `and`, `or`, `not`, sorting, limits, `unique` and an `else` card. Unsupported filters, including regular expressions and labels, show **Unavailable** to avoid displaying unintended entities.

Home Assistant renders `filter.template` on the server. It can return entity IDs or a list of supported rows or cards. Template results are read-only. Template-generated picture cards need a visible `more-info` target.

### What happens if the connection drops?

The last view stays visible and read-only while the app reconnects. If you restart the app, it may show a saved layout without device values until live data arrives. If the app couldn't confirm an action, check the live state before trying again.

### How do I remove an account?

The app stores one account in Android Keystore-backed storage or the iOS Keychain. Choose **Sign out** in the top-right menu or dashboard picker, or **Forget account** on the recovery screen. This removes the account from the device. Revoke tokens separately in Home Assistant if needed.

## Development

Dashboard Companion uses Flutter and targets Android 8.1+ and iOS 15+.

[Build and test](docs/development.md#build-and-test) · [Install an APK](docs/development.md#install-an-android-apk) · [Inspect dashboards](docs/development.md#inspect-dashboards) · [Privacy policy](PRIVACY.md)

## License

[MIT](LICENSE). The bundled Material Design Icons font includes the [Pictogrammers notice](app/assets/fonts/MDI-LICENSE) and [Apache 2.0 license](app/assets/fonts/Apache-2.0.txt).
