# WiFiCam iOS (iPhone sebagai kamera RTSP untuk OBS)

Versi iOS dari WiFiCam: iPhone mengirim video H.264 atau HEVC lewat WiFi sebagai stream RTSP.
URL-nya sama seperti versi Android: `rtsp://IP-iPhone:8554/live`.

- iOS minimum: **26**
- Fitur: pilih kamera belakang/depan, resolusi 720p/1080p/4K, 24/30/60 fps, bitrate, codec H.264/HEVC,
  orientasi landscape/portrait, senter, nama perangkat (Cam 1, Cam 2, ...), port, log.
- Server RTSP: TCP interleaved, maksimal 2 client, frame dibuang bila client lambat, client yang macet > 5 detik ditutup.

> Catatan jujur: kode ini ditulis tanpa Xcode dan belum pernah dikompilasi atau dijalankan di iPhone.
> Build pertama kemungkinan masih ada error kecil. Salin log error dari tab Actions ke Claude, lalu diperbaiki bersama.

## 1. Build tanpa Mac (GitHub Actions)

1. Buat akun GitHub, lalu buat repository baru (publik = Actions gratis; privat = ada kuota menit,
   macOS dihitung 10x lebih mahal).
2. Upload semua isi folder ini ke repository (termasuk folder `.github`). Cara paling aman dari Windows:
   pasang Git, lalu di folder ini jalankan
   ```
   git init
   git add .
   git commit -m "WiFiCam iOS"
   git branch -M main
   git remote add origin https://github.com/NAMAKAMU/wificam-ios.git
   git push -u origin main
   ```
3. Buka tab **Actions** di repository, pilih **Build iOS (tanpa signing)**, klik **Run workflow**
   (atau cukup push; workflow jalan otomatis).
4. Tunggu hijau (sekitar 5-10 menit). Kalau merah, buka job-nya, salin bagian **"Tampilkan hanya baris error"**
   dan kirim ke Claude.
5. Kalau hijau, unduh artifact **WiFiCam-unsigned-ipa** (`WiFiCam-unsigned.ipa`).

## 2. Memasang ke iPhone

IPA dari langkah di atas **belum bertanda tangan**, jadi belum bisa langsung dipasang. Ada dua jalur:

### A. Akun Apple Developer berbayar ($99/tahun) - disarankan untuk 2-4 iPhone
- Ad Hoc: sampai 100 perangkat/tahun, profil berlaku sekitar 1 tahun.
- Daftarkan UDID tiap iPhone di developer.apple.com, buat provisioning profile Ad Hoc, lalu isi GitHub Secrets
  yang tercantum di bagian atas `.github/workflows/ios-signed.yml` dan jalankan workflow
  **Build iOS (bertanda tangan, Ad Hoc)**. (Workflow ini belum diuji.)
- Ganti `PRODUCT_BUNDLE_IDENTIFIER` di `project.yml` dengan bundle ID milikmu.

### B. Akun Apple ID gratis - cadangan
- Tanda tangani IPA yang belum bertanda tangan dengan alat sideload (mis. AltStore atau Sideloadly) memakai Apple ID gratis.
- Batas Apple untuk akun gratis: 3 perangkat, 3 app per perangkat, dan masa berlaku 7 hari (harus dipasang ulang tiap minggu).
- Status alat-alat sideload di 2026 belum dicek, jadi ini perlu diuji sendiri.

## 3. Memakai app

1. Buka app, izinkan **Kamera** dan **Jaringan Lokal**.
2. Beri nama tiap iPhone di Pengaturan (mis. Cam 1, Cam 2).
3. Tekan tombol merah. URL RTSP tampil di bagian atas (ketuk untuk menyalin).
4. OBS: Sources > Media Source, matikan **Local File**, isi Input `rtsp://IP:8554/live`,
   FFmpeg Options `rtsp_transport=tcp`. Satu Media Source per iPhone.
5. Pakai WiFi 5 GHz, colok charger, dan jangan keluar dari app (iOS menghentikan kamera di background).
   Layar otomatis tidak mati selama streaming.

## 4. Struktur

| File | Isi |
|---|---|
| `project.yml` | Definisi project untuk XcodeGen (project Xcode dibuat otomatis di GitHub Actions) |
| `Sources/WiFiCam/CameraManager.swift` | Kamera AVFoundation, pemilihan format/fps, rotasi, senter |
| `Sources/WiFiCam/VideoEncoder.swift` | Encoder hardware H.264/HEVC (VideoToolbox) |
| `Sources/WiFiCam/RtpPacketizer.swift` | Paket RTP H.264 (RFC 6184) dan H.265 (RFC 7798) |
| `Sources/WiFiCam/RtspServer.swift` | Server RTSP (Network.framework) |
| `Sources/WiFiCam/StreamPipeline.swift` | Rangkaian kamera - encoder - server |
| `Sources/WiFiCam/StreamController.swift` | State untuk UI |
| `Sources/WiFiCam/ContentView.swift`, `SettingsView.swift`, `CameraPreview.swift` | Tampilan SwiftUI |

## 5. Yang belum ada (fase berikutnya)

- Kamera Canon lewat USB (belum jelas apakah iOS mengizinkan perintah PTP; perlu dites di perangkat asli).
- Mode MJPEG, audio, kontrol fokus/exposure manual, autentikasi RTSP.
