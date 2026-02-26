# 🛡️ GeoNode VPN Proxy App

A production-ready **Flutter** application that routes Android traffic through [GeoNode](https://geonode.com) residential proxies using a custom native VPN tunnel — built with Kotlin and Flutter.

![Flutter](https://img.shields.io/badge/Flutter-3.x-blue?logo=flutter)
![Kotlin](https://img.shields.io/badge/Kotlin-JVM-orange?logo=kotlin)
![Android](https://img.shields.io/badge/Android-API%2021+-green?logo=android)
![License](https://img.shields.io/badge/License-MIT-lightgrey)

---

## 📋 Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [How it Works](#how-it-works)
- [Project Structure](#project-structure)
- [Prerequisites](#prerequisites)
- [Setup & Configuration](#setup--configuration)
- [How to Deploy to Mobile](#how-to-deploy-to-mobile)
- [App Usage Guide](#app-usage-guide)
- [Security Model](#security-model)
- [Troubleshooting](#troubleshooting)

---

## 🔍 Overview

GeoNode VPN Proxy App creates a **system-level VPN tunnel** on Android that intercepts all outgoing TCP traffic and routes it through a GeoNode residential or datacenter SOCKS5/HTTP proxy server. Unlike standard proxy apps that only work per-application, this app uses Android's `VpnService` API to capture traffic at the OS level, giving you true global proxy routing.

**Key differentiator:** You can selectively choose which apps go through the proxy (e.g. only Neon Banking, Chrome) while every other app continues using your normal internet connection — preserving expensive residential proxy bandwidth.

---

## ✨ Features

- ✅ **Full Android VPN Tunnel** — uses Android's `VpnService` to intercept OS-level traffic
- ✅ **SOCKS5 & HTTP Proxy Support** — connects to GeoNode proxies in both protocols
- ✅ **Per-App Targeting** — only route specific apps through the proxy; all others bypass it natively
- ✅ **Visual App Picker** — browse and select installed apps by name (no need to know package names)
- ✅ **Secure Credential Storage** — all proxy credentials encrypted via `flutter_secure_storage` (AES-256 + Android Keystore)
- ✅ **Real-time Connection Stats** — live bandwidth monitor showing bytes sent/received and latency
- ✅ **IP Address Verification** — shows the proxy server's exit IP to confirm routing is correct
- ✅ **Graceful Disconnect Handling** — VPN tears down cleanly whether stopped from the app OR Android system settings
- ✅ **Loading Indicators** — spinner animations on every async operation for great UX

---

## 🏗️ Architecture

The application is a **hybrid Flutter + Kotlin native** app operating across three logical layers:

```
┌─────────────────────────────────────────┐
│         Flutter UI Layer (Dart)         │
│  HomeScreen │ SettingsScreen │ Services │
└─────────────────┬───────────────────────┘
                  │  MethodChannel (Platform Bridge)
                  │  "com.example.vpn_proxy_app/vpn"
┌─────────────────▼───────────────────────┐
│      Android Native Layer (Kotlin)      │
│  MainActivity  │  VpnProxyService       │
└─────────────────┬───────────────────────┘
                  │  TCP Proxy (raw sockets)
┌─────────────────▼───────────────────────┐
│       GeoNode Proxy Server              │
│    SOCKS5 / HTTP – Residential IPs      │
└─────────────────────────────────────────┘
```

### Component Breakdown

| Component | Language | Responsibility |
|---|---|---|
| `HomeScreen` | Dart | VPN connect/disconnect UI, live stats display |
| `SettingsScreen` | Dart | Proxy config input, app targeting picker |
| `VpnService` (Dart) | Dart | MethodChannel bridge to Kotlin |
| `ProxyService` (Dart) | Dart | IP verification, proxy state management |
| `SecurityService` (Dart) | Dart | AES-256 credential encryption / decryption |
| `ProxyConfig` (Dart) | Dart | Data model for proxy settings |
| `MainActivity` | Kotlin | Android activity, MethodChannel handler, PackageManager |
| `VpnProxyService` | Kotlin | VPN tunnel engine, TCP proxy relay, app filtering |

---

## ⚙️ How It Works

### 1. VPN Tunnel Creation

When you tap **Connect**, the app:

1. Calls `VpnService.prepare()` to request Android VPN permission (shows system dialog on first use)
2. Starts `VpnProxyService` via an Android `Intent` with proxy credentials embedded
3. `VpnProxyService` creates a virtual network interface using `VpnService.Builder`:
   - Sets the device's VPN IP to `10.0.0.2/24`
   - Adds a `0.0.0.0/0` catch-all route (intercepts all traffic)
   - Calls `addAllowedApplication()` for **only** targeted apps — all other apps bypass the tunnel automatically

```kotlin
val builder = Builder()
    .setSession("GeoNode Secure Tunnel")
    .addAddress("10.0.0.2", 24)
    .addRoute("0.0.0.0", 0)
    .addDnsServer("8.8.8.8")

for (pkg in appsToAllow) {
    try { builder.addAllowedApplication(pkg) } catch (e: Exception) { }
}
val vpnInterface = builder.establish()
```

### 2. TCP Proxy Relay Engine

Once the VPN interface is up, a background thread reads raw IP packets from the tunnel file descriptor and for each connection:

1. Parses the destination IP and port from the raw packet
2. Opens an **authenticated connection to the GeoNode proxy** via SOCKS5 or HTTP `CONNECT`
3. Spawns two bi-directional relay threads (`t1` and `t2`) using a `CachedThreadPool` executor:
   - `t1`: reads from the app's virtual socket → writes to the proxy
   - `t2`: reads from the proxy → writes back to the app's virtual socket
4. Tracks all active sockets in a synchronized list (`activeSockets`)

```kotlin
// SOCKS5 handshake
outputStream.write(byteArrayOf(0x05, 0x02, 0x00, 0x02)) // auth methods
// ... negotiate auth, send CONNECT request ...
// Start bi-directional relay
executor.execute { pipe(localIn, remoteOut, socket, remoteSocket) }
executor.execute { pipe(remoteIn, localOut, remoteSocket, socket) }
```

### 3. Proxy Authentication

Both SOCKS5 and HTTP CONNECT proxies are supported:

**SOCKS5:**
- Negotiates username/password auth (RFC 1929)
- Sends `CONNECT` to target host:port
- All bytes flow over the established tunnel

**HTTP CONNECT:**
- Sends `CONNECT host:port HTTP/1.1` with `Proxy-Authorization: Basic base64(user:pass)`
- After `200 Connection established` response, raw TCP bytes are relayed

> **Note:** A custom `readExact()` extension avoids `BufferedReader` which was found to aggressively buffer incoming TLS ClientHello bytes, causing Chrome's `ERR_CONNECTION_RESET`.

### 4. Per-App Filtering

The app targeting system works in two stages:

**Stage 1 — User Selection (Dart/Flutter):**
- User opens the App Picker in Settings
- `MainActivity.kt` queries `PackageManager` on a background thread (non-blocking)
- Returns a sorted list of all user-installed apps with name + package ID
- User taps apps; package names are stored in `flutter_secure_storage`

**Stage 2 — VPN Enforcement (Kotlin):**
- On connect, the saved `allowedApps` list is passed via `MethodChannel` → `Intent` → `VpnProxyService`
- Combined with hardcoded priority apps (`com.neonmobile.app`, browsers)
- Only these packages get traffic routed through the tunnel

```kotlin
val baseBrowsers = listOf(
    "com.android.chrome", "org.mozilla.firefox",
    "com.brave.browser", "com.opera.browser",
    "com.neonmobile.app" // always prioritized
)
val appsToAllow = (baseBrowsers + customAllowedApps).toSet()
```

### 5. Graceful Teardown

When disconnected (from app OR Android system settings):

1. `onRevoke()` is called by Android → triggers `stopSelf()`
2. `onDestroy()` iterates through `activeSockets` and calls `.close()` on each
3. `executor.shutdownNow()` forcefully kills all relay threads
4. VPN interface file descriptor is closed

This prevents the "phone has no internet after disconnect" bug caused by stuck relay threads.

### 6. Credential Security

All credentials are stored using **`flutter_secure_storage`** which under Android:
- Uses the **Android Keystore System** to generate/store encryption keys
- Wraps values in **EncryptedSharedPreferences** (AES-256-GCM)
- Keys never leave the secure hardware enclave

---

## 📁 Project Structure

```
vpn_proxy_app/
├── lib/
│   ├── main.dart                    # App entry point, MaterialApp setup
│   ├── models/
│   │   └── proxy_config.dart        # ProxyConfig data model (host, port, auth, allowedApps)
│   ├── screens/
│   │   ├── home_screen.dart         # Main VPN connect/disconnect UI with live stats
│   │   └── settings_screen.dart     # Proxy config form + App Picker UI
│   ├── services/
│   │   ├── vpn_service.dart         # Dart MethodChannel bridge to Android VPN
│   │   ├── proxy_service.dart       # IP lookup, proxy state, Dio HTTP client
│   │   └── security_service.dart    # AES-256 encrypted credential storage
│   └── utils/
│       └── constants.dart           # API endpoints, default values
├── android/
│   └── app/src/main/
│       ├── AndroidManifest.xml      # Permissions, VPN service declaration, package queries
│       └── kotlin/com/example/vpn_proxy_app/
│           ├── MainActivity.kt      # MethodChannel handler, PackageManager queries
│           └── VpnService.kt        # Core VPN tunnel + SOCKS5/HTTP proxy relay engine
├── assets/
│   ├── images/                      # App icons and graphics
│   └── certificates/                # SSL certificates (if any)
└── pubspec.yaml                     # Flutter dependencies
```

---

## 📦 Prerequisites

### Development Machine

| Tool | Version | Notes |
|---|---|---|
| Flutter SDK | ≥ 3.0.0 | [Install Flutter](https://docs.flutter.dev/get-started/install) |
| Dart SDK | ≥ 3.0.0 | Bundled with Flutter |
| Android Studio | Latest | For Android SDK and emulator |
| Android SDK | API 21+ | Min SDK; targets API 34 |
| JDK | 17+ | Required for Kotlin/Gradle |
| Git | Any | For cloning the repo |

### GeoNode Account

You need a **GeoNode account** with residential or datacenter proxy access:
- Sign up at [geonode.com](https://geonode.com)
- Get your **proxy host**, **port**, **username**, and **password** from your dashboard
- Recommended: Use SOCKS5 protocol for best compatibility

---

## 🔧 Setup & Configuration

### 1. Clone the Repository

```bash
git clone https://github.com/YOUR_GITHUB_USERNAME/vpn_proxy_app.git
cd vpn_proxy_app
```

### 2. Install Flutter Dependencies

```bash
flutter pub get
```

### 3. (Optional) Review `pubspec.yaml`

Key dependencies:
```yaml
dependencies:
  flutter_secure_storage: ^10.0.0   # Encrypted credential storage
  local_auth: ^2.1.7                # Biometric authentication
  dio: ^5.4.0                       # HTTP client for IP checks
  connectivity_plus: ^5.0.2         # Network state detection
  loading_animation_widget: ^1.2.0  # Loading animations
  permission_handler: ^11.3.0       # Runtime Android permissions
```

### 4. Android Signing (Production Only)

For a release build, configure signing in `android/app/build.gradle.kts`:

```kotlin
signingConfigs {
    create("release") {
        storeFile = file("your-keystore.jks")
        storePassword = "your-store-password"
        keyAlias = "your-key-alias"
        keyPassword = "your-key-password"
    }
}
```

---

## 📱 How to Deploy to Mobile

### Option A — Debug Build (Fastest, for testing)

#### Step 1: Enable Developer Mode on your Android phone
1. Go to **Settings → About Phone**
2. Tap **Build Number** 7 times until you see "You are now a developer!"
3. Go to **Settings → Developer Options**
4. Enable **USB Debugging**

#### Step 2: Connect via USB
1. Connect your phone to your PC via USB cable
2. When prompted on your phone, tap **"Allow USB Debugging"** and check "Always allow"
3. Verify connection:
   ```bash
   adb devices
   # Should show: c209c5bc  device
   ```

#### Step 3: Build the Debug APK
```bash
flutter build apk --debug
```
Output: `build/app/outputs/flutter-apk/app-debug.apk`

#### Step 4: Install on Device
```bash
adb install -r build/app/outputs/flutter-apk/app-debug.apk
```

#### Alternative: Run directly with hot-reload
```bash
flutter run
```

---

### Option B — Release Build (for distribution)

#### Step 1: Generate a Signing Keystore (first time only)
```bash
keytool -genkey -v -keystore android/app/release.jks \
  -keyalg RSA -keysize 2048 -validity 10000 \
  -alias vpn-key
```

#### Step 2: Build the Release APK
```bash
flutter build apk --release
```
Output: `build/app/outputs/flutter-apk/app-release.apk`

#### Step 3: Install
```bash
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

---

### Option C — Install APK Directly (no USB debugging required)

1. Build the APK on your PC (Steps 1-3 above)
2. Transfer `app-debug.apk` to your phone (via email, WhatsApp, Google Drive, etc.)
3. On your phone:
   - Go to **Settings → Security → Install Unknown Apps**
   - Allow your file manager or browser to install APKs
4. Tap the APK file and install

---

## 📖 App Usage Guide

### First-Time Setup

1. **Open the app** → Tap the ⚙️ settings icon (top right)
2. **Enter your GeoNode credentials:**
   - `Proxy Host`: e.g. `rotating-residential.geonode.com`
   - `Proxy Port`: e.g. `9000`
   - `Username`: your GeoNode username
   - `Password`: your GeoNode password
   - `Location`: optional country code (e.g. `US`)
   - `Protocol`: `SOCKS5` (recommended) or `HTTP`
3. **Select Target Apps** (optional but recommended to save bandwidth):
   - Tap the 🔍 search icon next to "Target Apps"
   - Browse your installed apps and tap the ones you want through the VPN
   - Tapping an app adds its package name and closes the modal automatically
4. Tap **Save Configuration**

### Connecting

1. Return to the home screen
2. Tap the large circle VPN button in the center
3. On first use: accept the **"Connection request"** Android system dialog
4. Wait for the animated spinner to complete — status changes to **"Connected securely"**
5. Your selected apps now route through GeoNode residential IPs

### Verifying Your IP

- The home screen shows your **current exit IP address**
- If it shows the GeoNode server IP (not your real IP), the VPN is working correctly

### Disconnecting

- Tap the VPN button again → connection tears down cleanly
- Or go to **Android Settings → Network & Internet → VPN** → tap **Disconnect**

---

## 🔐 Security Model

| Layer | Protection |
|---|---|
| Credentials at rest | AES-256-GCM via Android Keystore + EncryptedSharedPreferences |
| Traffic in transit | TLS/SSL encrypted end-to-end through GeoNode proxy |
| Proxy authentication | SOCKS5 RFC 1929 username/password over encrypted channel |
| App isolation | Android `VpnService.Builder.addAllowedApplication()` — OS-enforced |

> ⚠️ **Note:** This app proxies traffic, not encrypts it beyond the proxy connection. For maximum privacy, use a SOCKS5 proxy that supports TLS tunneling.

---

## 🐛 Troubleshooting

### Phone not detected by adb
```bash
# Check if device is listed
adb devices

# Restart adb server
adb kill-server
adb start-server

# Re-accept USB debugging dialog on your phone
```

### Chrome/Browser no internet after connecting
- Ensure Chrome is in your **Target Apps** list (or leave the list empty to route all apps by default)
- Check GeoNode credentials are correct in Settings

### "VPN not prepared" error
- This means Android needs permission first — tap **Connect** again after granting the VPN permission popup

### App list only shows system apps
- Ensure your phone is running Android 11+
- Update to the latest version of the app (includes `QUERY_ALL_PACKAGES` permission fix)

### Connection times out
- Try switching from SOCKS5 to HTTP protocol in Settings
- Verify your GeoNode proxy plan is active and has bandwidth remaining

---

## 📄 License

MIT License — feel free to fork, modify, and distribute.

---

## 🙌 Built With

- [Flutter](https://flutter.dev) — cross-platform UI framework
- [GeoNode](https://geonode.com) — residential proxy infrastructure
- [Android VpnService API](https://developer.android.com/reference/android/net/VpnService) — OS-level traffic interception
- [flutter_secure_storage](https://pub.dev/packages/flutter_secure_storage) — Android Keystore encrypted storage
