# Dashboard Companion privacy policy

Effective 12 December 2026

Nivadema B.V. publishes Dashboard Companion, an independent app for viewing and controlling your Home Assistant installation. We operate no account service or relay for the app. We do not receive your sign-in details, dashboard contents or device commands. The app includes no advertising, analytics or tracking SDKs.

## Connections to Home Assistant

When you select **Find nearby servers**, the app looks for Home Assistant on your local network. When you connect, the app sends your sign-in details or token to the server you choose. It retrieves your dashboards, device names, rooms and live states from that server. When you operate a control, the app sends the command and the relevant device or entity identifiers to your server. Your Home Assistant administrator controls access, logging and retention there.

Use HTTPS to protect data in transit. If you explicitly allow HTTP for a local address, sign-in details, device states and commands can travel over your network without encryption. Opening a dashboard link in another app or browser is subject to the destination's privacy practices.

## Storage and deletion

The app remembers one account using Android Keystore-backed storage or the iOS Keychain. It saves the server address, user identifier, session or long-lived token, dashboard selection, read-only preference and a cached layout so it can reconnect. The app does not save your password.

Choose **Sign out** or **Forget account** to remove the saved account and layout from this device. Revoke tokens separately in Home Assistant. To remove an account or history on the server, contact your Home Assistant administrator. Offline replay uses sample data and requires no account.

## Contact

For privacy questions or requests concerning Dashboard Companion, email [info@nivadema.com](mailto:info@nivadema.com).
