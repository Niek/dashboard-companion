# Shelly Wall Display

Shelly [reviews apps for its store](https://github.com/ShellyGroup/Wall-Display-Changelog/blob/main/SECURITY_POSTURE.md). Dashboard Companion isn't listed. On a Wall Display X2i running firmware 2.8.6, the sideloaded app opened via ADB but had no icon on Shelly's home screen or Apps page, even with **Show Apps screen** enabled.

## Install and open the app

You'll need an X2i or XL with access to **Developer Options**. Shelly [documents access on older firmware](https://community.shelly.cloud/topic/16197-wall-display-recover-updates-after-uninstall-all-updates/). The original Wall Display and X2 [run Android 7](https://github.com/ShellyGroup/Wall-Display-Changelog#device-generations), which is too old for this app.

1. On a trusted network, open **Settings → Developer Options** on the panel. Turn on **Enable ADB** and **Over WiFi**.
2. Install [Android Platform-Tools](https://developer.android.com/tools/releases/platform-tools). Sign in to GitHub, open the latest successful [Android APK run on main](https://github.com/Niek/dashboard-companion/actions/workflows/android-apk.yml?query=branch%3Amain+event%3Apush) and unzip **dashboard-companion-arm** under **Artifacts**.
3. In the extracted folder, run these commands with your panel's IP address.

```sh
adb connect 192.168.1.50:5555
adb -s 192.168.1.50:5555 install -r app-arm64-v8a-release.apk
adb -s 192.168.1.50:5555 shell am start -n nl.niek.dashboardcompanion/.MainActivity
```

[Connect to Home Assistant](../README.md#get-started). For in-place updates, [use the same signing key](development.md#install-an-android-apk). GitHub builds can use different debug keys.

## Open after a reboot

Open the top-left **Dashboards** menu and turn on [**Open after restart**](guide.md#open-after-restart-on-android). This Android setting is off by default. You can now turn off wireless ADB. Startup runs locally without a Home Assistant automation or the official Companion app.

The panel loads Shelly first. On an X2i running firmware 2.8.6, **Display over other apps** was allowed by default. An offline test build opened about 46 seconds after reboot without a permission prompt. Other models and firmware may handle startup differently.

**Exit** closes the app without signing out. To open it again before the next reboot, re-enable wireless ADB, reconnect and repeat the last command above. Turn off **Open after restart** to stop future automatic launches.
