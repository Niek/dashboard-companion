# Built for wall panels

[Preview the banner and five galleries](preview.jpg) · [Google Play](../../metadata/en-GB) · [App Store](../../app-store/en-GB)

The artwork shows the app’s Flutter widgets with a fictional Home Assistant server. The captures use platform-specific fonts, a sample registry and original album covers. The Android menu reads a simulated enabled startup setting. These are widget renders, without system status bars or private household data.

The first Google Play screenshot illustrates the [Shelly Wall Display benchmark](../../benchmark.md). The median of six cold starts was 1,996 ms, rounded to 2 seconds. Timing ended when all six names and on/off values were visible. The test used read-only mode and a server with 2,000 helpers. Hardware and software details are recorded in the benchmark. The current Flutter renderer recreates the two-tab Lights and Fans layout with sample room names in a compact viewport. The frame is illustrative. The other screenshots show a different dashboard. There are no Apple timings.

## Regenerate on macOS

From the repository root with Flutter dependencies installed, run the commands below. The artwork uses the system Helvetica Neue font. The captures stay in `app/build/store`.

```sh
uv run --with pillow design/store/albums.py
(cd app && flutter test --no-pub tool/store_screens.dart)
uv run --with pillow python design/store/layout.py
cp app/build/store/android-wide-1.png docs/screenshots/lovelace.png
cp app/build/store/ios-phone-6.png docs/screenshots/home.png
```

Check the preview after changing the app. Each viewport is sized to show whole cards. The 7-inch and 10-inch sets use the same wide Android renders at different output resolutions. The portrait sets and iPad have their own captures. The Play feature graphic is exported at 1024 × 500 from the [double-size master](../featureGraphic.png).

Validate text and images locally, then preview Google Play changes with the release account. Image sync is additive by default. Check for older screenshots before publishing. The eight new phone images fill the gallery. Keeping the two original screenshots would exceed the limit. Review a replacement dry run and confirm the exact old images before removing any.

## Screenshot alt text

| Android | Apple | Description |
| --- | --- | --- |
| 1 | — | 2-second startup. Built for wall panels. The dashboard shows which lights are on in each room. |
| 2 | 1 | Wall panel with the weather forecast, light and blind controls, and a music player. |
| 3 | 2 | Lights view with downstairs light levels and an upstairs bedroom dimmer. |
| 4 | 3 | Read-only panel showing the forecast, indoor temperature, humidity, power and speaker status. |
| 5 | — | Dashboard menu with Open after restart switched on. |
| 6 | 4 | Living room and bedroom heating controls alongside a bathroom dehumidifier. |
| 7 | 5 | Music players with album artwork, playback and volume controls. |
| 8 | 6 | Home groups devices into rooms on the ground and first floors. |

## Background source

The built-in image generator produced [the empty wall](wall.png) with the following prompt. The layout script adds the typography, device frames and app captures.

> Generate a premium photorealistic architectural product-photography BACKGROUND PLATE for a panoramic smart home wall control advert, extra wide 2.05:1 landscape. It is an EMPTY wall, a typesetter will place a wall-mounted touchscreen and words over this photograph later. No screen, no text, no graphics. Camera square-on, 50mm lens, close-up: total width of shot represents about 70cm in real life. A perfectly flat, smooth, continuous matte midnight petrol-blue plaster wall dominates the entire frame from left edge to 88% of width. Deep, dark ink navy on the left, gently lit toward right with a warm raking band of sunlight from a window barely out of shot, elegant natural shadow of a few leaves at top. At 89% horizontal position there is a narrow honey oak doorway jamb, and through the opening at the extreme right edge we glimpse an inviting softly blurred modern warm Scandinavian kitchen glowing in golden-hour light, pendant lamp, bokeh and foliage. A tiny suggestion of an out-of-focus plant may enter from bottom right ONLY. Keep ALL the left and centre wall empty, uninterrupted, beautiful and quiet for product and typography. Dramatic high contrast. Rich warm amber versus deep ink blue. Tactile premium architectural photography for a discerning industrial design brand. No furniture against the wall, no frames, no people, no devices, no controls, no lettering or marks.
