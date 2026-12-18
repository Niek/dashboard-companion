<h1 align="center">
  <img src="design/icon.svg" width="88" alt=""><br>
  Dashboard Companion
</h1>

<p align="center">
  <strong>A fast, native Home Assistant dashboard for phones, tablets and wall panels.</strong><br>
  Open your existing Lovelace dashboards or browse your home by room.
</p>

<p align="center">
  <a href="https://play.google.com/store/apps/details?id=nl.niek.dashboardcompanion"><img src="docs/badges/google-play.svg" height="44" alt="Join the Dashboard Companion open beta on Google Play"></a>
  <a href="https://testflight.apple.com/join/vUaSdnbe"><img src="docs/badges/testflight.svg" height="44" alt="Join the public TestFlight beta for iPhone and iPad"></a><br>
  <sub>Android 8.1+ · iOS 15+ · <a href="https://play.google.com/apps/testing/nl.niek.dashboardcompanion">Join Android beta on the web</a> · <a href="docs/shelly.md">Shelly Wall Display guide</a></sub>
</p>

<p align="center">
  <a href="docs/screenshots/lovelace.png"><img src="docs/screenshots/lovelace.png" width="69%" alt="Wall panel in dark mode with weather, music, lighting and blind controls"></a>
  <a href="docs/screenshots/home.png"><img src="docs/screenshots/home.png" width="26%" alt="Home on a phone in light mode with devices grouped by room and floor"></a>
</p>

## Why Dashboard Companion?

Dashboard Companion renders your dashboards natively, so you can start using them without waiting for a WebView to load. On a Shelly Wall Display, [six tile values appeared in **2.00 seconds**](benchmark.md) from a cold start.

- **Works with the dashboards you already have.** Open your existing Lovelace dashboards, browse an Areas dashboard room by room, or use the built-in **Home** view that groups devices and sensors by floor and area automatically.
- **Fast at home and away.** Sign in at home over HTTPS to discover your local address. With both addresses saved, the app tries both in parallel and uses the first to authenticate. No Wi-Fi name or location permission is required.
- **Built for wall panels and shared screens.** Keep the last view visible while reconnecting, use **Read-only mode** for display-only panels and [open the dashboard automatically after an Android restart](docs/guide.md#open-after-restart-on-android).
- **Private and open source.** Connects directly to your Home Assistant server with Keychain/Keystore-backed storage. No cloud relay, no analytics, no ads.

## How fast is it?

On a Shelly Wall Display (`Jenna`, Android 11), Dashboard Companion showed all six tile values **14.4 seconds sooner than Panel Assistant** and **15.3 seconds sooner than Home Assistant Companion** on a cold start.

| Median time | Dashboard Companion | Panel Assistant | Home Assistant Companion |
|:--|--:|--:|--:|
| Cold start to six visible values | **2.00 s** | 16.42 s | 17.32 s |
| Lights → Fans | **149 ms** | 451 ms | 376 ms |
| Fans → Lights | **148 ms** | 452 ms | 369 ms |

Each app loaded the same two-tab Lovelace dashboard over the same connection. The server had 2,000 test entities. Panel Assistant's built-in renderer filtered the feed to the 12 entities used across both tabs. We measured six cold starts and six switches in each direction per app. [See all runs, app versions and test setup](benchmark.md).

## What's supported

- **Views & layouts:** Lovelace sections, grids, stacks, headings, badges, view headers and conditional visibility rules, plus Areas dashboards and the native **Home** floor/area view (grid or list).
- **Cards & controls:** Tiles (toggle, brightness sliders, draggable blind position, playback and volume), [thermostats and humidifiers](docs/guide.md#thermostats-and-humidifiers), buttons, entities, Markdown, weather forecasts, still picture/camera cards with pinch-to-zoom, media players (including `custom:mini-media-player` as a standard player) and `custom:auto-entities`.
- **Good to know:** Custom themes, `card_mod`, live video streams and most third-party custom cards aren't supported. Unsupported cards degrade cleanly instead of breaking the rest of your dashboard.

See the [dashboard & usage guide](docs/guide.md) for supported YAML options, colours, local/public connection details and account management.

## Get started

1. **Install the app** from [Google Play](https://play.google.com/store/apps/details?id=nl.niek.dashboardcompanion) or [TestFlight](https://testflight.apple.com/join/vUaSdnbe), or [sideload it onto a Shelly Wall Display](docs/shelly.md).
2. **Connect to Home Assistant.** Tap **Find nearby servers** or enter your server address (HTTPS recommended), then sign in with your account or a long-lived token.
3. **Pick a dashboard.** Open the top-left menu to switch between your Lovelace dashboards, Areas dashboards and **Home**.

To try the app without a server, select **50 entities** or **2,000 entities** under **Offline replay** on the sign-in screen.

> **Setting up a shared screen?** Use a dedicated non-admin Home Assistant account. For a display-only panel, turn on **Read-only mode** before connecting. The app has no kiosk lock.

## Documentation

- [Dashboard & usage guide](docs/guide.md) — card support, YAML examples, local/public addresses and [automatic startup on Android](docs/guide.md#open-after-restart-on-android)
- [Shelly Wall Display setup](docs/shelly.md) — install the APK and open it automatically after a reboot
- [Wall panel benchmarks](benchmark.md) — full timings and test methodology
- [Development guide](docs/development.md) — building, testing and inspecting dashboards (Flutter · Android 8.1+ · iOS 15+)
- [Privacy policy](PRIVACY.md)

## License

[MIT](LICENSE). The bundled Material Design Icons font includes the [Pictogrammers notice](app/assets/fonts/MDI-LICENSE) and [Apache 2.0 license](app/assets/fonts/Apache-2.0.txt).
