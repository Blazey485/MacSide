# MacSide for Android

Android-only companion app for MacSide. It does not replace the browser
panel: it reuses the real panel in a WebView and adds one native feature —
a background "ping listener" that vibrates and notifies when your Mac pings
this phone, even when the panel (or app) is closed.

- Kotlin + Jetpack Compose (Material 3, panel "standard" colors:
  background `#090d12`, accent `#6ee7b7`), minSdk 26, target/compileSdk 35.
- HTTP via `HttpURLConnection` only. No analytics, ads, accounts, cloud,
  push/FCM, or BLE.
- Auth is byte-compatible with `phone/panel.js`: `GET /crypto` supplies an
  RSA public key (hex n/e); every request sends
  `X-MacSide-Auth: base64(RSA-OAEP-SHA256("TOKEN\nUNIX_SECONDS\nNONCE"))`
  with `X-MacSide-Enc: rsa-oaep-sha256`. A 401 carrying fresh crypto is
  retried once with the new key, like the panel.
- The token is stored encrypted at rest with an Android Keystore AES/GCM
  key (`TokenVault`), inside the app's DataStore profile. It is never logged.
- `usesCleartextTraffic` is enabled app-wide **only** because this app
  exclusively talks to user-configured private-LAN MacSide servers over
  plain HTTP; the token itself is never sent in cleartext (see
  `AuthCrypto`). See the comment in `AndroidManifest.xml`.

## Build

Requires JDK 17 and Android SDK 35:

```sh
cd android
./gradlew :app:assembleDebug
cp app/build/outputs/apk/debug/app-debug.apk ../dist/MacSide-android.apk
./gradlew lint test
```

Debug signing is fine for this personal sideload APK. Never commit a
keystore: `android/.gitignore` and the root `.gitignore` exclude build
outputs, `local.properties`, and signing files. The APK in `dist/` is a
build artifact (gitignored) — sideload it directly, e.g.
`adb install dist/MacSide-android.apk`.

Regenerate launcher icons from `macos/Logo.png` (requires Pillow):

```sh
python3 android/tools/generate_launcher_icon.py
```

## Interop check against the real server

Starts the real `macos/server.py` on 127.0.0.1:47931 with a throwaway token,
then runs `InteropLiveTest`, which mints an auth header using the app's own
Kotlin `AuthCrypto` code and verifies `GET /status` returns 200 with it and
401 without / with a wrong token. (The live test is skipped in normal
`./gradlew test` runs unless `MACSIDE_INTEROP_BASE_URL` /
`MACSIDE_INTEROP_TOKEN` are set.)

```sh
android/interop-check.sh
```

## How it works, screen by screen

- **Config screen** (`MainActivity`): server name, base URL, and token
  (password field). **Save & Test** persists the profile and probes
  `GET /status`, reporting OK / 401 / unreachable distinctly.
  **Open Panel** saves and opens the panel. The **Ping listener** switch
  starts/stops the foreground service and shows the last-check status.
- **Panel** (`PanelActivity`): full-screen WebView (JavaScript + DOM
  storage, media without user gesture) loading `{baseUrl}/`. Token sync:
  (a) `shouldInterceptRequest` for `/panel.js` fetches the original JS and
  prepends `try{localStorage.setItem('macside.token',…)}catch(e){}` with the
  native token, so the panel opens signed in; (b) `onPageFinished` reads
  `localStorage["macside.token"]` and saves it back natively if it changed.
  Back button navigates WebView history first.
- **Ping listener** (`PingListenerService`): foreground service
  (`specialUse`) polling `/status` every 5 s (exponential backoff to 30 s
  on network errors; stops after 3 consecutive 401s with a "sign-in
  rejected" notification). New active `phone_ping` ids vibrate
  `[300,150,300,150,600]` and post a high-importance notification ("Ping
  from your Mac", channel `pings`, default sound). Inactive pings are
  silently remembered via the persisted `lastPingId`, exactly like the
  panel.

## Known limitations

- **Foreground-service starts:** Android 12+ forbids starting foreground
  services from the background, so the listener can only be started from
  this app while it is in the foreground. If Android kills the service,
  reopen the app to restart it (`START_NOT_STICKY` by design).
- **Battery optimization** may delay polls/pings. Set MacSide battery use
  to *Unrestricted* in Android Settings for timely alerts.
- **Token sync edge case:** direction (b) runs at page load
  (`onPageFinished`). If you change the token inside the panel while a
  panel session is open (e.g. re-entering it on the lock screen), the
  native profile is not updated until the page next loads; reopening the
  panel before a reload can therefore re-inject the previously saved
  native token. Reload the panel page after changing the token inside it,
  or change it on this config screen instead.
- The panel's service worker (`sw.js`) is not supported by Android WebView;
  the panel works without it.
