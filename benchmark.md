# Shelly Wall Display benchmarks

## Three apps on the same dashboard

Dashboard Companion showed all six tile values in **2.00 seconds** at the median. That saved **14.4 seconds** per cold launch compared with Panel Assistant and **15.3 seconds** compared with Home Assistant Companion.

| Six cold starts per app | Dashboard Companion | Panel Assistant | Home Assistant Companion |
|:--|--:|--:|--:|
| Median Android startup (`TotalTime`) | 1.36 s | **1.08 s** | 5.39 s |
| Median launch to six visible values | **2.00 s** | 16.42 s | 17.32 s |
| Range for six visible values | 1.91–2.04 s | 15.80–16.72 s | 17.12–17.86 s |

Panel Assistant opened its window first. Its WebView was still loading when Android reported startup complete. The time to visible values includes the time to open the window.

<details>
<summary>All cold starts, in milliseconds from launch to six visible values</summary>

| Round | Launch order | Dashboard Companion | Panel Assistant | Home Assistant Companion |
|--:|:--|--:|--:|--:|
| 1 | DC → HA → PA | 1,911 | 16,311 | 17,864 |
| 2 | HA → PA → DC | 2,044 | 15,803 | 17,275 |
| 3 | PA → DC → HA | 2,037 | 16,520 | 17,673 |
| 4 | HA → DC → PA | 1,927 | 16,723 | 17,117 |
| 5 | DC → PA → HA | 2,010 | 16,010 | 17,372 |
| 6 | PA → HA → DC | 1,982 | 16,644 | 17,150 |

DC = Dashboard Companion, PA = Panel Assistant, HA = Home Assistant Companion.

</details>

### Switching tabs

After a separate launch of each app, we switched between Lights and Fans six times in each direction. We timed each switch from touch-down to the first sample showing all six names and values on the destination tab.

| Direction | Dashboard Companion | Panel Assistant | Home Assistant Companion |
|:--|--:|--:|--:|
| Lights → Fans, median | **149 ms** | 451 ms | 376 ms |
| Fans → Lights, median | **148 ms** | 452 ms | 369 ms |

<details>
<summary>All tab switches, in milliseconds</summary>

| App | Lights → Fans | Fans → Lights |
|:--|:--|:--|
| Dashboard Companion | 612, 147, 130, 151, 151, 144 | 145, 147, 130, 156, 156, 148 |
| Panel Assistant | 869, 458, 444, 503, 433, 437 | 503, 416, 417, 495, 467, 437 |
| Home Assistant Companion | 657, 364, 357, 423, 344, 388 | 463, 415, 372, 337, 290, 365 |

</details>

We sampled about every 50 ms during tab switches. The first switch in each app had a longer gap between samples (376–436 ms), so its recorded time is an upper bound. We included these first switches in the medians.

### Panel and app versions

On 15 December 2026 we tested a Shelly Wall Display (`Jenna`, Android 11, 720 × 1440) with WebView 155.0.8059.39. All three apps used the same account and HTTP address on an isolated Home Assistant Core 2026.12.2 server. We forwarded the connection over wireless ADB to a local Docker container.

The server had 2,000 test helpers (`input_boolean`) plus Home Assistant's own entities. A two-tab Lovelace dashboard used 12 of the helpers. **Lights** and **Fans** each had one section with six standard tile cards in two columns. The three left tiles were on and the three right tiles were off.

- **Dashboard Companion 0.1.17+18** ran in read-only mode. We built the ARM64 release from [85e090d](https://github.com/Niek/dashboard-companion/commit/85e090d) with a separate application ID. It subscribed to the full state feed.
- **[Panel Assistant 1.0.9](https://github.com/panel-assistant/android/releases/tag/v1.0.9)** used its [built-in renderer](https://panel-assistant.io/manage/built-in-renderer/) without a privileged helper. We launched `DashboardActivity` directly to skip the setup screen. Its runtime counters confirmed a filtered subscription with 12 entity updates and no fallback on every launch.
- **[Home Assistant Companion 2026.11.1](https://github.com/home-assistant/android/releases/tag/2026.11.1)** used the full Android release. This kept the panel's existing Minimal installation separate. The panel lacked Google Play services and the full app displayed a warning during startup.

### How we timed it

We signed in and loaded the dashboard in each app before timing. Each round used a different launch order. Before each launch we force-stopped all three test apps, keeping their data and caches. Android reported `COLD` for each launch.

We started the timer on the panel immediately before `am start -W` and sampled the screen about every 60 ms at 144 × 288 pixels. We stopped at the first frame where all six tile names and on/off values matched the fully loaded view. Empty cards didn't count. The states stayed fixed, so this measures when the values became visible. It doesn't measure how quickly the app reflects a later state change.

## Earlier test on a seven-tab household dashboard

This test used different app versions, a different dashboard and different connection paths. Compare the apps within each test.

On the same Shelly wall panel, Dashboard Companion showed six live lighting tiles in **3.15 seconds**. Home Assistant Companion took **17.86 seconds**. That saved **14.7 seconds per cold launch** at the median.

| Measurement | Dashboard Companion | Home Assistant Companion | Less time |
|:--|--:|--:|--:|
| Android cold start | 1.33 s | 3.03 s | 56% |
| First six tiles with live values | **3.15 s** | **17.86 s** | **82%** |
| Live tiles, title and clock | 3.35 s | 19.68 s | 83% |
| First tab → covers | 315 ms | 1,364 ms | 77% |
| Covers → first tab | 214 ms | 974 ms | 78% |
| Automatic clock update | ≈410 ms | ≈420 ms | — |
| Pull to refresh | 523 ms | No visible reload | — |

The slowest Dashboard Companion launch showed live tiles in 3.52 s. The fastest Home Assistant Companion launch took 17.50 s.

### Test setup

On 13 December 2026 (panel local time), we ran five rounds on a Shelly Jenna with Android 11. Both apps displayed the same seven-tab Lovelace dashboard over Wi-Fi. We alternated which app went first.

- **Dashboard Companion** ran in read-only mode under a separate app ID. The ARM64 release build (0.1.11+12) used Impeller and only the default Android library profiles. It tried both addresses in parallel and used local HTTP on three launches and public HTTPS on two.
- **Home Assistant Companion** used the installed Android Minimal 2026.5.4 (22212) with WebView 155.0.8059.39 and its existing settings. It selected the external HTTPS address on all five launches.

### How to read the results

Times are medians. We force-stopped each app before launch, keeping its data and caches. The first three rows start at the same launch command. Android reported its own startup time. For visible content, we sampled the display roughly every 50 ms and checked the frames. Empty tiles and cached placeholders did not count. Tab timings start at touch-down and end when the destination's first group of tiles shows values.

We timed four automatic clock updates per app from the server's minute boundary until the digits changed, correcting for the panel clock running about 1.08 s behind. The difference was smaller than one screen sample. For pull to refresh, we timed from finger release until the spinner disappeared. The gesture produced no visible reload in Home Assistant Companion in any round.
