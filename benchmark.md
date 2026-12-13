# Dashboard Companion vs Home Assistant Companion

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

## Test setup

On 13 December 2026 (panel local time), we ran five rounds on a Shelly Jenna with Android 11. Both apps displayed the same seven-tab Lovelace dashboard over Wi-Fi. We alternated which app went first.

- **Dashboard Companion** ran in read-only mode under a separate app ID. The ARM64 release build (0.1.11+12) used Impeller and only the default Android library profiles. It tried both addresses in parallel and used local HTTP on three launches and public HTTPS on two.
- **Home Assistant Companion** used the installed Android Minimal 2026.5.4 (22212) with WebView 155.0.8059.39 and its existing settings. It selected the external HTTPS address on all five launches.

## How to read the results

Times are medians. We force-stopped each app before launch, keeping its data and caches. The first three rows start at the same launch command. Android reported its own startup time. For visible content, we sampled the display roughly every 50 ms and checked the frames. Empty tiles and cached placeholders did not count. Tab timings start at touch-down and end when the destination's first group of tiles shows values.

We timed four automatic clock updates per app from the server's minute boundary until the digits changed, correcting for the panel clock running about 1.08 s behind. The difference was smaller than one screen sample. For pull to refresh, we timed from finger release until the spinner disappeared. The gesture produced no visible reload in Home Assistant Companion in any round.
