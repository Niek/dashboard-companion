# Dashboard & usage guide

[Back to the README](../README.md)

## Local and public addresses

With both a local and a public address saved, Dashboard Companion tries them in parallel whenever it starts or reconnects. The first connection to authenticate loads your dashboard. Away from home, the app connects over HTTPS without waiting for the local address to time out.

To enable both addresses, sign in at home using your public **HTTPS** address. If you already have a single address saved, sign out and sign in again. The app looks up the local address automatically — no Wi-Fi name or location permission is needed.

Use HTTPS whenever possible. HTTP requires explicit permission for a local IP address and exposes credentials and device states to anyone on the network. If the app finds a local HTTP address, check it before choosing **Allow HTTP**. The app checks the server's advertised public address and instance ID before sending credentials over HTTP, though discovery can be spoofed, so only allow HTTP on trusted networks. Choose **HTTPS only** to keep the connection encrypted.

## Using the dashboard

- **Wake the screen.** The app checks the connection when it returns to the foreground. It keeps a healthy connection and reconnects automatically if the feed is offline or unresponsive. Controls stay disabled while the dashboard is offline.
- **View or control a device.** Tap a tile for details or tap its icon to toggle a supported device. Lovelace cards can override these gestures.
- **Check a pending action.** Switches and play/pause buttons change immediately. The app ignores repeat taps on those controls while it waits for confirmation. An hourglass means an action is still pending. If a change remains unconfirmed after three seconds, the app shows the latest reported state and warns you. Check the device before trying again.
- **View an image.** Tap a picture or its full-screen icon, then pinch to zoom and drag to pan. A configured tap action takes precedence. Open a camera or image tile in Home to see its picture. Scrolling back can show the same camera snapshot from memory — use the refresh button to get a new still.
- **Check the weather.** The `weather-forecast` card shows current conditions and up to five forecast periods. Set `forecast_type` to `daily`, `hourly` or `twice_daily`. Use `show_current: false` or `show_forecast: false` to hide either section.
- **Adjust a blind.** On tiles with `cover-position`, drag the blind up to open or down to close. The percentage shows how much is open. Release to send the position, or use the open, stop and close buttons when supported.
- **Adjust temperature or humidity.** Tap − or + to change the target by one device step. Use the mode selector to choose heating, cooling or another supported mode. Tap the device icon to toggle power when supported, or tap the name for all available controls.
- **Control music.** Use the − and + buttons beside the playback controls to adjust volume. Tap the player name for a precise volume slider when supported. The card shows artwork, track and artist when available.
- **Browse an Areas dashboard.** Select it by its Home Assistant name, then tap a room to see its controls grouped by type. The native layout respects hidden areas, hidden entities and your saved ordering. Use Back to return to the floor overview.
- **Switch layouts.** In Home, tap the list or grid icon in the top bar to switch between rows and tiles.
- **Recover a missing or unsupported dashboard.** Choose **Open native Home** to save Home as your new default. Home may show more devices than a custom dashboard; your Home Assistant account determines what you can access.

## Lovelace cards and options

### Widget colours

Set `color` in Home Assistant to a Lovelace colour name such as `light-blue` or a quoted hex value such as `'#93c47d'`. Dashboard Companion uses the default Home Assistant palette for tiles, entity rows and cards, buttons, headings, shortcuts and badges. Shortcut badges need explicit text or an icon.

Active tiles also colour their switches, sliders and blind controls. Inactive entities such as lights that are off use a neutral colour. Custom themes, `card_mod` styles and colour templates are unsupported.

### Markdown headers and badges

Markdown cards support HTTPS links in both Markdown (`[Track](https://example.org)`) and HTML (`<a href="https://example.org">Track</a>`). Tap an underlined link to check its destination, then confirm to open it in an external app. Links work in the app’s read-only mode. Cards marked `read_only` or inside a read-only parent display plain text.

Set `header.layout` on the Lovelace view. The default is `center`. Use `start` for leading alignment or `responsive` to move badges beside the heading on screens at least 768 logical pixels wide. Markdown cards in the body keep their usual alignment.

Badges wrap below the heading by default. Set `badges_position: top` or `badges_wrap: scroll` under `header` to put them above the heading or in a horizontal scrolling row. Badges alongside a responsive heading always wrap.

### Thermostats and humidifiers

Dashboard Companion displays `thermostat` and `humidifier` cards as native tiles. For an existing climate tile, you can show the measured temperature below its name and put the target and mode controls underneath.

```yaml
type: tile
entity: climate.living_room
state_content: [state, current_temperature]
features:
  - type: target-temperature
  - type: climate-hvac-modes
    style: dropdown
```

For humidifiers and dehumidifiers, use `current_humidity`, `target-humidity` and `humidifier-toggle`. Both target controls also support `style: slider`. The app uses the device's limits and step size. Thermostats with separate upper and lower targets don't have a single temperature control.

### Picture and music cards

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

### `custom:auto-entities`

`custom:auto-entities` works for entity lists and grids or stacks of native cards (`card_param: cards`). For example, this list shows only lights that are on and disappears when you turn the last one off:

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

## Connection drops and account management

### When the connection drops

The last view stays visible and read-only while the app reconnects. If you restart the app, it may show a saved layout without device values until live data arrives. If the app couldn't confirm an action, check the live state before trying again.

### Remove an account

The app stores one account in Android Keystore-backed storage or the iOS Keychain. Choose **Sign out** in the top-right menu or dashboard picker, or **Forget account** on the recovery screen. This removes the account from the device. Revoke tokens separately in Home Assistant if needed.

### Open after restart on Android

Open the top-left **Dashboards** menu and turn on **Open after restart**. The switch is off by default. Android can wait until the first unlock to start the app. No Home Assistant automation or ongoing ADB connection is needed.

On Android 10 and later, you may need to grant **Display over other apps** so Android can open the dashboard from the background. If prompted, tap **Open settings**, select **Dashboard Companion**, allow access and return to the app. Cancelling leaves startup off. Dashboard Companion doesn't draw an overlay.

On a Poco F1 running LineageOS 22.2 (Android 15), the test dashboard appeared as soon as the phone was unlocked after a restart. Other devices may have additional startup restrictions.

To stop automatic launches, turn the switch off. To remove the permission too, go to **Settings → Apps → Special app access → Display over other apps → Dashboard Companion**. Menu names vary by device.

### Exit without signing out

On Android, choose **Exit** below **Sign out** in the top-right menu or dashboard picker. This returns you to the previous screen and keeps your account, dashboard selection and startup setting.
