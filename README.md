# SiteRoute — Flutter + Android mock location

Satu layar, satu pekerjaan: pilih satu koordinat, tahan di situ. Flutter untuk UI,
Kotlin untuk `LocationManager` test provider yang dijalankan lewat foreground service.

Tanpa root, tanpa Xposed. Butuh satu sakelar di Developer options. Jalur Play Services
fused ikut ditambal lewat `play-services-location`, tetapi kalau perangkat tidak punya
GMS, test provider `gps`/`network` tetap bekerja.

---

## 1. Prasyarat di HP (sekali saja)

Android menolak semua `setTestProviderLocation` kecuali aplikasi dipilih sebagai
**aplikasi lokasi tiruan**.

1. Setelan → Tentang ponsel → ketuk **Nomor build** 7×.
2. Setelan → Sistem → **Opsi pengembang**.
3. **"Pilih aplikasi lokasi tiruan"** → pilih **SiteRoute**.

Lalu, supaya service tidak dibekukan ROM:

4. Saat app dibuka, baris peringatan baterai muncul di bawah kartu kontrol — tap **Ubah**
   untuk membuka halaman pengecualian baterai, lalu izinkan. Di ColorOS/MIUI aktifkan
   juga *Auto-start*. Baris peringatan hilang sendiri begitu kedua gate lolos.

| Izin | Kenapa |
|---|---|
| `ACCESS_FINE_LOCATION` | Android 14+ mensyaratkan izin lokasi untuk FGS bertipe `location`; juga untuk tombol "lokasi asli" |
| `POST_NOTIFICATIONS` (13+) | Notifikasi foreground service |
| `FOREGROUND_SERVICE_LOCATION` | Tipe service `location` |

---

## 2. Build

```bash
flutter pub get
flutter run
flutter build apk --release    # build/app/outputs/flutter-apk/
```

Flutter 3.50 · AGP 9.3.1 · Gradle 9.5 · Kotlin 2.4.20 · compileSdk 36 ·
targetSdk 34 · minSdk 24 · JDK 17+ (JDK 21 is fine).

Release ditandatangani keystore tetap di `android/keystore/siteroute-release.jks`
(kredensial di `android/key.properties`). Keduanya git-ignored — **simpan salinannya**:
tanpa sertifikat yang sama, update tidak bisa dipasang di atas app yang sudah ada.

Tanpa `key.properties`, build jatuh ke debug key dan tidak bisa menimpa rilis.

---

## 3. Yang bisa dilakukan

- Tap peta, cari nama tempat (Nominatim), atau isi lat/lng lewat dialog koordinat.
- Simpan titik favorit ke salah satu dari 3 bagian: **Pickup Area**, **Return Area**,
  dan **Delivery Area**. Tombol bookmark di header membuka menu berisi 3 kartu kategori;
  tap salah satunya untuk membuka halaman khusus kategori itu — di sana titik bisa
  ditambah, dipilih untuk lompat ke peta, diubah nama/kategorinya, atau dihapus. Titik
  lama tanpa kategori otomatis masuk ke Pickup Area.
- Mulai / Stop mocking dari satu tombol.
- Ganti basemap saat berjalan: Google, Google Satelit, Esri, Esri Satelit, OSM.
- Semua setelan (basemap, titik terakhir, kamera) tersimpan antar-restart.

Tidak ada mode rute, kecepatan, arah gerak, atau jitter — posisi diam di satu titik.
Koordinat yang dikirim selalu tepat sama; hanya metadata akurasi yang berubah.

---

## 4. Struktur

```
lib/
  main.dart                     # tema + root
  core/geo.dart                 # format koordinat & jarak
  core/mock_bridge.dart         # MethodChannel, MockStatus, ProviderHealth, probe
  core/update_bridge.dart       # MethodChannel updater, UpdateInfo
  models/map_source.dart        # 5 tile provider
  models/mock_request.dart      # payload statis ke service
  models/spot.dart              # titik favorit
  services/settings_store.dart  # AppSettings
  services/spot_store.dart      # favorit
  services/geocoder.dart        # Nominatim search
  screens/map_screen.dart       # peta + kartu kontrol + popup updater
  widgets/map_source_sheet.dart
  widgets/splash_overlay.dart   # splash animasi
  widgets/update_gate.dart      # popup pembaruan

android/app/src/main/kotlin/com/ajiputra/fake_gps/
  MainActivity.kt               # izin, gate AppOps, probe, start/stop, bridge updater
  MockLocationService.kt        # foreground service, test provider, auto-heal
  FixSynthesizer.kt             # sintesis fix per-provider
  PlayServicesMock.kt           # mock mode GMS fused (reflection + dependency resmi)
  WatchdogReceiver.kt           # exact alarm untuk membangunkan proses
  DetectionSurface.kt           # audit permukaan deteksi
  UpdateChecker.kt              # manifest, unduh, verifikasi SHA-256, installer
  UpdateConfig.kt               # URL manifest
```

---

## 5. Cara kerjanya

**Provider.** Service mendaftarkan tiga test provider: `gps`, `network`, `fused`.
`fused` adalah nama yang dibaca konsumen Play Services. Selain itu, `PlayServicesMock`
memanggil `FusedLocationProviderClient.setMockMode(true)` + `setMockLocation()` lewat
reflection. Ini penting: test provider `fused` hanya mengganti proxy AOSP, sedangkan
aplikasi seperti Gojek/Grab/Google Maps memakai pipeline GMS sendiri. Tanpa langkah ini
GMS masih bisa menyelipkan posisi asli di antara fix mock — sumber utama titik
loncat-loncat. Dependency resmi `play-services-location` disertakan agar kelas client
GMS ikut terpaket; pemanggilannya tetap lewat reflection supaya mudah dilepas atau
diganti bila API GMS berubah.

**Tick.** `HandlerThread` + `Handler`, basis 250 ms (4 Hz). Interval tiap tick diambil
dari `nextInterval()`: ±8 % jitter, tanpa jeda panjang. Versi lama sesekali memberi jeda
sampai 1,5 detik; fused provider menganggap jeda sebesar itu sebagai "provider hilang"
lalu fallback ke sensor asli.

**Pembentukan fix.** `FixSynthesizer` membangun tiap `Location` per provider:

- **Posisi** — koordinat target yang dipilih operator, tepat sama di setiap fix dan di
  setiap provider. Drift acak 0,3–2,5 m dari versi lama dihapus karena di aplikasi
  target terlihat sebagai titik yang bergerak sendiri.
- **Speed & bearing** — `0`, karena titiknya memang diam.
- **Akurasi** — berubah tiap fix, bukan konstanta.
- **Metadata** — `satellites`, `meanCn0`, `fixType`, akurasi vertikal/kecepatan dipilih
  dari kelas lingkungan koordinat (urban / suburban / rural / lepas pantai). Koordinat
  di tengah laut tidak melaporkan 27 satelit.
- **Altitude** — hash deterministik koordinat: tempat sama selalu melaporkan ketinggian
  sama, seperti perangkat nyata.

**Batas jujurnya.** Flag `Location.isMock` **tidak** bisa dihapus tanpa root. Framework
mengklon `Location` kita, menyalakan flag pada klon itu, lalu mem-parcel-nya ke proses
lain — `mFieldsMask` tidak ikut di-parcel, jadi aplikasi konsumen membacanya `true`
apa pun yang terjadi di proses ini. Yang bisa dikendalikan tanpa root sudah dikendalikan:
nama paket netral (`com.ajiputra.telemetrykit`, tanpa kata *fake/mock/gps*), label netral,
dan semua inkonsistensi fix dihapus. Lihat bagian 7.

**Auto-heal.** Kalau `setTestProviderLocation` melempar (provider dicabut ROM, mock app
diganti, GMS restart), kegagalan dihitung dan provider didaftarkan ulang otomatis tiap
3 kegagalan. Tanpa ini service "hidup" tapi diam — dan pembacaan jatuh ke GPS asli.

**Detail yang bikin gagal kalau dilewat:**

- `Location.isComplete()` wajib true sejak Android 12 — `time`, `elapsedRealtimeNanos`,
  `accuracy`, `provider`, dan **flag mock** (`Location.setMock(true)`, API 31+).
- `addTestProvider` sebelum `setTestProviderEnabled`.
- Partial wake lock ditahan selama sesi; `foregroundServiceType="location"`.
- Provider dibersihkan saat stop, jadi aplikasi lain langsung kembali ke GPS asli.

**Lokasi asli.** `LocationManager` langsung di `MainActivity`: cache dulu, kalau kosong
satu update dengan timeout 10 detik. Tanpa plugin lokasi pihak ketiga.

**Komunikasi.** Satu `MethodChannel` (`com.ajiputra.fake_gps/control`); Flutter
memanggil `start`/`update`/`stop`, state dibaca dengan polling `status` 1×/detik. Nilai
gate (`mockSelected`, `batteryUnrestricted`, `locationGranted`) di-cache dan disegarkan
saat `onResume` lewat `refreshGates`, bukan dibaca ulang tiap detik.

---

## 6a. Deteksi oleh aplikasi driver — apa yang benar-benar bisa dan tidak

Urutan pemeriksaan yang dipakai aplikasi dispatch, dan statusnya:

| pemeriksaan | bisa diakali tanpa root? | status |
|---|---|---|
| `Location.isMock` pada fix yang diterima | **tidak** — platform menandai ulang klon di proses lain | terdeteksi |
| nama paket / label terhadap wordlist | ya | netral: id tanpa token *fake/mock/gps*, label "SiteRoute" |
| probe "ada app yang jadi mock provider" (`addTestProvider` → `SecurityException`) | tidak, selama app ini memegang slot | terdeteksi |
| `Settings.Secure.ALLOW_MOCK_LOCATION` | hanya API < 23 | tidak berlaku |
| korelasi server (cell-ID, BSSID, kecepatan, bentuk rute) | terjadi di backend operator | tidak tersentuh |

Yang dihilangkan `FixSynthesizer` adalah semua pemeriksaan yang **lebih murah** dari
`isMock` — koordinat beku, cadence metronom, akurasi mustahil, jumlah satelit palsu,
speed nol. Itu yang dijalankan aplikasi dispatch pada fix yang sudah diterima.

Yang **tidak** bisa dijamin tanpa root: lolos dari pemeriksaan `isMock`. Solusi yang
benar-benar menutupinya adalah hook level framework (LSPosed) pada proses konsumen, atau
modul sistem yang mem-patch `LocationManagerService`. Keduanya di luar cakupan aplikasi
APK biasa.

Catatan praktis: sinkronkan juga posisi HP fisik — matikan GPS asli dan andalkan jaringan
seluler, karena banyak aplikasi driver membandingkan fix dengan BSSID Wi-Fi di sekitarnya.

---

## 6b. Kalau posisi balik ke lokasi asli

1. **Optimasi baterai** — service dibekukan, tick berhenti.
2. **Provider `fused`/GMS gagal** — aplikasi berbasis Play Services bisa tetap dapat
   posisi asli. Build ini menambal jalur GMS lewat `PlayServicesMock`, tetapi perangkat
   tanpa Play Services tetap hanya mengandalkan test provider.
3. **Mock app dicabut** setelah update APK — nama paket berubah, jadi pilih ulang di
   Opsi pengembang.
4. **Aplikasi target punya anti-mock** (`Location.isMock()`) — lihat 6a; bukan bug
   aplikasi ini.
5. **Interval fix terlalu besar** — versi lama bisa jeda 1,5 detik; build ini 4 Hz
   dengan gap maksimum di bawah 0,5 detik.

---

## 7. Batasan

| Hal | Kenyataan |
|---|---|
| Play Integrity / SafetyNet | Mendeteksi mock. Bukan alat lolos attestation. |
| ROM tertentu | Kadang tidak mengekspos "Select mock location app". |
| Provider `fused` | Sebagian perangkat memakai engine GMS sendiri. |
| Nominatim | Endpoint demo publik, ~1 request/detik. |
| Tile Google/Esri | Endpoint raster publik tanpa API key, tanpa kontrak. |
| Root / system app | Tidak didukung. |

---

## 7b. Pembaruan wajib

App membaca `update.json` di `main` repo ini pada setiap cold start, setiap resume, dan
setiap 15 menit selama terbuka. Kalau build terpasang lebih rendah dari yang diwajibkan,
**popup** muncul di atas peta:

- `force: true` — tidak ada tombol tutup, back tidak menembus, Start di bawah tidak bisa
  ditekan sampai update terpasang.
- `force: false` — ada tombol **Nanti** dan scrim bisa di-tap; tidak muncul lagi untuk
  versi yang sama.
- Manifest tidak terjangkau → popup tidak muncul (fail-open, supaya sinyal jelek tidak
  mengunci app kerja).

Panduan rilis lengkap: [`docs/UPDATE.md`](docs/UPDATE.md).

Rilis terbaru: https://github.com/ajiputra001/SiteRute/releases

---

## 7c. Promosi AUTO PETRIP

Kartu promo tampil di bawah tombol Mulai. Ketuk untuk detail dan tombol **Hubungi admin**
yang membuka WhatsApp dengan pesan sudah terisi.

**Masa sembunyi.** Menekan X menyembunyikan kartu selama **3 hari**, lalu muncul kembali
dengan sendirinya — tanpa perlu membuka ulang aplikasi. Yang disimpan adalah pasangan
`id` + waktu tutup:

| Kejadian | Muncul lagi? |
|---|---|
| Tutup X, tutup-buka app, restart HP | belum — tunggu 3 hari |
| Lewat 3 hari | ya, otomatis |
| `id` promo diganti di `update.json` | ya, seketika |
| Hapus data app / install ulang | ya |

Aturannya ada di `lib/services/promo_policy.dart` dan diuji di
`test/promo_policy_test.dart` (batas 3 hari, kampanye baru, dan kasus tanpa timestamp).

Nomor, teks, tombol, dan pesan otomatis bisa diubah dari `update.json` tanpa build ulang.

---

## 8. Verifikasi

```bash
flutter analyze   # 0 error (info deprecation Flutter 3.50 diabaikan)
flutter test      # 31 test
```

Uji manual:

1. Pilih mock app + kecualikan optimasi baterai.
2. Pilih titik → **Mulai mocking** → notifikasi muncul, status jadi `Mocking · 3/3`.
3. Buka Google Maps → titik biru ada di lokasi mock.
4. Diamkan 2–3 menit tanpa menyentuh peta. Titik harus tetap di koordinat yang sama,
   bukan bergerak sendiri atau kembali ke GPS asli.
5. Buka aplikasi berbasis Play Services (Gojek/Grab jika tersedia) → posisi harus
   mengikuti titik mock.
6. **Stop** → posisi kembali ke GPS asli.

---

## 9. Changelog

### v1.3.4

- **Titik tidak lagi drift.** `FixSynthesizer` mengirim koordinat target yang sama
  persis untuk `gps`, `network`, dan `fused`; speed/bearing `0`.
- **Play Services fused mock.** `PlayServicesMock` memanggil `setMockMode` +
  `setMockLocation` lewat reflection, menutup jalur GMS yang sering membuat posisi
  bergantian mock ↔ asli.
- **Tick 4 Hz tanpa gap panjang.** Gap maksimum di bawah 0,5 detik; versi lama bisa
  1,5 detik dan memicu fallback ke sensor asli.
- **Target atomik.** Lat/lng tidak lagi bisa terbaca campuran (lat baru + lng lama)
  saat pengguna memindahkan titik.
- **UI tidak lagi menimpa pin.** Service adalah follower; kalau koordinatnya berbeda,
  UI mengirim ulang target, bukan memindahkan pin ke nilai service yang basi.
- **Stop tidak nyangkut.** Tombol tidak balik ke "Stop" saat service sedang dibongkar.
- **Persistensi presisi penuh.** Target disimpan sebagai bit `double`, bukan `float`.
- **Upgrade toolchain.** Flutter 3.50, AGP 9.3.1, Gradle 9.5, Kotlin 2.4.20,
  compileSdk 36, `shared_preferences_android` 2.5.5.

### v1.3.5 — peta lebih cepat tampil

- **Tile provider baru (`ResilientTileProvider`).** Menggantikan default
  `NetworkTileProvider` yang memakai `RetryClient` + exponential backoff dan tanpa
  timeout. Setiap tile sekarang punya timeout jelas, fallback cepat, dan circuit
  breaker: setelah 3 kegagalan, host utama dilewati 60 detik lalu langsung ke mirror.
- **Hedged request.** Kalau host utama belum menjawab dalam 1,8 detik, mirror (OSM/Esri)
  langsung diambil paralel; tile pertama muncul tanpa menunggu timeout panjang.
- **Cache memori + disk.** Tile yang sudah pernah tampil disimpan di
  `cache/map_tiles` (MD5 URL) dan cache LRU memori, jadi buka ulang aplikasi atau
  kembali ke area yang sudah dilihat langsung tampil.
- **Image cache Flutter aktif lagi.** `fallbackUrl` bawaan flutter_map sebelumnya
  mematikan cache gambar; provider baru memakai key URL utama saja.
- **Auto-retry tile gagal.** Tile yang gagal total menampilkan placeholder transparan
  dan di-retry otomatis tiap 6 detik; tile yang sudah berhasil diambil dari cache.
- **Fallback untuk semua basemap.** OSM kini fallback ke Esri Street; Google/Esri
  fallback ke OSM. Google Satellite memakai `lyrs=y` (satelit + label jalan).
- **User-Agent diperbaiki** ke `com.ajiputra.telemetrykit` (sebelumnya masih
  `com.ajiputra.fake_gps`).

### v1.3.6 — update lebih responsif

- **Polling manifest tiap 2 menit** (sebelumnya 15 menit) selama app terbuka,
  supaya rilis baru yang dipublish di tengah shift cepat terdeteksi.
- **Tombol "Cek pembaruan"** di header (ikon panah update) untuk memeriksa manifest
  secara manual kapan saja; ada toast "Sudah versi terbaru" atau "Pembaruan tersedia".
- **Pesan Play Protect lebih jelas**: `INSTALL_FAILED_VERIFICATION_FAILURE`
  diterjemahkan menjadi ajakan menekan "Coba lagi" alih-alih kode mentah.

### v1.3.8 — lokasi tersimpan per area

- **Tiga kategori titik:** Pickup Area, Return Area, Delivery Area. Setiap titik
  menyimpan kategorinya; data lama tanpa kategori otomatis masuk Pickup Area.
- **Menu 3 kartu** di tombol bookmark, bukan satu daftar panjang yang tercampur.
- **Halaman khusus per area:** daftar titik kategori itu saja, tombol Simpan titik
  ini, ubah nama/pindah kategori, hapus, dan tap untuk lompat ke peta.
- Perubahan dari halaman langsung tersinkron ke peta dan tersimpan permanen.

### v1.3.7 — manifest benar-benar segar

- **GitHub Contents API jadi mirror pertama.** `raw.githubusercontent.com`
  memakai Fastly dengan `cache-control: max-age=300` dan ternyata mengabaikan
  query `?t=` saat cache, jadi rilis baru bisa tak terlihat sampai 5 menit.
  API GitHub (`/contents/update.json`) segar (60 detik) dan parser kini bisa
  membuka amplop base64-nya; kalau kena rate limit, fetch otomatis lanjut ke raw.
- **Cache-buster `&t=`** dipakai untuk URL yang sudah punya query string.
