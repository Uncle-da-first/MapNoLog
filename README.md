# 📍 MapNoLog

> A privacy layer for map apps — use any map, share nothing real.

[![License: MIT](https://img.shields.io/badge/License-MIT-teal.svg)](https://opensource.org/licenses/MIT)
![Platform: Flutter / Android](https://img.shields.io/badge/Platform-Flutter%20%2F%20Android-purple.svg)
![Privacy: High](https://img.shields.io/badge/Privacy-No%20Tracking-green.svg)

Every time you open Google Maps, Apple Maps, or any navigation app, your real GPS coordinates, device ID, and behavioral patterns are silently logged and profiled. **MapNoLog** intercepts that data before it leaves your device and substitutes it with randomized but plausible values — so you navigate normally, but the map provider learns nothing real about you.

---

## 👁️ The Problem
Map apps collect your precise location history, search queries, route patterns, and device fingerprint continuously — even when you're not actively navigating. This data is used for profiling, sold to advertisers, and retained indefinitely. Existing privacy-focused maps (OsmAnd, Organic Maps) require switching away from familiar apps and accepting lower map quality.

## 🛡️ Core Features
* **🎯 Non-Linear Location Fuzzing:** Your real location is shown to you accurately, but the map app receives a chaotic stream (250–900 m base offset, ±40 m jitter, drifting bearing, auto-rotation every 45 s). Unlike simple linear offsets, this moving cloud cannot be averaged back to your real home, work, or shop addresses — the mean error stays at hundreds of meters even after an hour of samples. Traffic/jam data stays real because it's requested for the fuzzed zone.
* **🧭 No Motion Leak:** Speed, heading and accuracy reported to the map are derived from the fuzzed track, never copied from the real GPS. Otherwise a map app would rebuild your true route from metadata while the coordinates look masked.
* **🅿️ Stationary Freeze:** When you stop moving, the offset stops drifting (sub-meter wander only). A parked phone must not appear to drive 900 m around the block — that is both a privacy tell and false traffic data.
* **📱 On-Device Only:** No server, no account, no `INTERNET` permission — the app is technically incapable of sending your coordinates anywhere.
* **🗺️ Works with Any Map App:** Seamlessly use Google Maps, Apple Maps, Waze, or any other navigation app that reads the system location provider.

---

## ⚠️ Known limitations / roadmap

* **Identity Rotation is not implemented yet.** Advertising-ID rotation requires a Google Play Services dependency; it is planned, not shipped. The README previously advertised it — that was premature.
* **Mock location permission** must be granted manually: Settings → Developer options → *Select mock location app* → MapNoLog. Android 6+ does not allow a normal app to become the location provider any other way.
* **No foreground service yet**, so background tracking on Android 12+ may be interrupted by the system.


---

## ⚡ Comparison

| Feature / App | Organic Maps / OsmAnd | MapNoLog |
| :--- | :---: | :---: |
| **Privacy Guaranteed** | ✅ | ✅ |
| **No App Switching Needed** | ❌ | ✅ |
| **High Map & Traffic Quality** | ❌ | ✅ |

---

## 🛠️ Tech Stack
* **Frontend Framework:** Flutter
* **Language:** Dart
* **Target OS:** Android (Primary), iOS (Planned)
* **Architecture:** Fully On-Device / Stateless

## 🔨 Building a release APK

A published APK must be signed with your own key — a debug-signed one is worse
than unsigned, because the debug certificate is publicly known (alias
`androiddebugkey`, password `android`), so anyone could ship a "MapNoLog
update" with the same package name.

```bash
keytool -genkeypair -v -keystore ~/mapnolog-release.jks \
  -keyalg RSA -keysize 4096 -validity 10000 -alias mapnolog
```

Then create `android/key.properties` (git-ignored) next to the Gradle files:

```properties
storeFile=/absolute/path/to/mapnolog-release.jks
storePassword=...
keyAlias=mapnolog
keyPassword=...
```

```bash
flutter build apk --release --split-per-abi
```

`--split-per-abi` produces ~15 MB APKs per architecture instead of one 43 MB
fat APK. Without `android/key.properties` the build still works locally but
stays debug-signed — never upload that artifact.

Keep the `.jks` **outside the repository** and back it up in two places: losing it
means you can never update the app again (Android only accepts updates signed with
the same key).

Quality gate: `flutter analyze && flutter test` (also run in CI on every push).

Release signatures must show this certificate:

```
Owner: CN=MapNoLog, O=MapNoLog, OU=Release, C=RU
SHA-256: 62:DF:AF:F3:84:27:76:23:21:11:37:15:95:33:31:81:55:BC:76:3E:3C:7E:84:4F:9C:4F:E3:4B:CC:5D:90:82
Valid until: 2054-04-23
```

Verify any APK before publishing:

```bash
apksigner verify --print-certs app-release.apk | grep -i sha-256
```

## 🚀 Project Status & Contribution
🛠️ **MVP is in active development.** We are building a Flutter-based Android app focusing on the core location fuzzing toggle. 

We welcome all skill levels! Check open issues on GitHub, join the discussions, or try the app and report bugs. Documentation, translations, and UI/UX design help are just as valuable as code.

---
*MIT License · No telemetry · No ads · No accounts · Built in public*