# MeghP2P — Offline Local File Transfer System

Fast, completely **offline** peer-to-peer file and folder transfer between **Android** (Flutter) and **Windows** (Go). No internet connection, cloud servers, or cables required—works over your local Wi-Fi or Mobile Hotspot.

---

## 📲 Download Apps

### 📱 Android App (`MeghP2P.apk`)
- **Direct Download (APK, ~43.2 MB):** [**Download MeghP2P.apk**](https://github.com/SONU2004129/P2P-file-transfer-System-/raw/main/releases/MeghP2P.apk)
- **Repository File:** [`releases/MeghP2P.apk`](./releases/MeghP2P.apk)

> **How to install on Android:**
> 1. Tap **Download MeghP2P.apk** above on your Android phone.
> 2. Open the downloaded `.apk` file and allow **"Install unknown apps"** if prompted.
> 3. Already have MeghP2P on one phone? Tap **Share App Installer** inside the app to send both `MeghP2P.apk` and `MeghP2P.exe` offline over Wi-Fi or Hotspot.

### 💻 Windows Desktop App (`p2p_compact.exe`)
- **Direct Download (EXE, ~24.4 MB):** [**Download p2p_compact.exe**](https://github.com/SONU2004129/P2P-file-transfer-System-/raw/main/p2p_compact.exe)
- **Repository File:** [`p2p_compact.exe`](./p2p_compact.exe)

---

## ✨ Features

- **100% Offline:** Works on regular Wi-Fi or directly via Mobile Hotspot (`192.168.43.1`).
- **QR Code Pairing & In-App Explorer:** Scan any MeghP2P QR code inside the mobile app to browse shared files without switching to an external browser.
- **Built-in Media Previews:** Pinch-to-zoom image viewer and in-app video streaming preview (with HTTP range seeking) before downloading.
- **Recursive Folder Sharing:** Send and receive full folders (including `.cbz`, archives, media, and documents) while preserving directory structure.
- **Automatic Peer Discovery:** Devices on the same local network discover each other via UDP multicast (`239.0.0.250:9999`).
- **Browser Fallback:** Any laptop, macOS, or iOS device without the app can open the peer URL in Chrome/Safari/Edge to download or upload files.

---

## 🚀 Running from Source

### Windows Desktop (Go)
For instant startup (~2.7s), run the pre-built executable:
```powershell
.\p2p_compact.exe
```

Or build/run from source (note: `go run .` links Fyne + CGO/OpenGL on every run):
```powershell
go build -ldflags="-s -w" -o p2p_compact.exe .
.\p2p_compact.exe
```

Run desktop handler tests:
```powershell
go test -v ./handlers
```

### Android Mobile (Flutter)
```powershell
cd mobile
flutter pub get
flutter run
```

To build a release APK:
```powershell
cd mobile
flutter build apk --release
```
