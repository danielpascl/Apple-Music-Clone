# LANJUTKAN DI PC LAIN — Aria (6 Pilar)

SSD portable ini sudah berisi **semua** yang dibutuhkan: kode, toolchain, dan cache.
Tidak perlu pindah file, tidak perlu git clone, tidak perlu download ulang apa pun.
Bahkan build APK sudah bisa **offline**.

Baca dokumen ini dari atas ke bawah. Butuh ~5 menit.

---

## 0. Ringkasan kondisi saat ini

| Hal | Status |
|---|---|
| Lokasi project | `E:\code\dev\aria` |
| Commit terakhir | lihat `git log -1` — Batch 6 sudah masuk |
| Analyze | bersih |
| Test suite | **480/480 lulus** |
| Cache Gradle | lengkap, build offline terbukti (95 detik) |
| SDK + emulator | lengkap di `E:`, AVD portabel, `flutter emulators` jalan |
| Pilar 1 — Synced lyrics + romanisasi + terjemahan + share card | ✅ selesai |
| Pilar 2 — Sleep timer + crossfade + speed | ✅ selesai |
| Pilar 3 — Listening stats / Aria Wrapped | ✅ selesai |
| Pilar 4 — Offline caching / downloads | ✅ selesai (Batch 1) |
| Batch 2 — Lyrics++ (romanisasi, terjemahan, blur focus, share card) | ✅ selesai |
| Batch 3 — Library & discovery (3A reorder/sort, 3B impor lokal, 3C moods/genre/podcast, 3D scrobbling) | ✅ selesai |
| Batch 4 — Video playback + subtitle | ✅ selesai |
| Batch 5 — Equalizer (band mengikuti device, preset, sheet fader) | ✅ selesai |
| Batch 6 — Native: widget home screen + Android Auto (Cast ditunda) | ✅ selesai |

Detail teknis tiap pilar ada di `E:\code\dev\aria\HANDOFF.md`.

---

## 1. WAJIB — jangan ubah huruf drive

Semua path di SSD ini hardcoded ke **`E:`**. Kalau di PC lain SSD-nya jadi `F:`
atau `G:`, semuanya rusak.

**Cek dulu:** buka Explorer, pastikan SSD muncul sebagai `E:`.

- Kalau muncul sebagai `E:` → lanjut ke bagian 2.
- Kalau bukan `E:` → lihat bagian 6 (cara memperbaiki).

---

## 2. Set environment variable (sekali saja per PC)

Buka **PowerShell** (tidak perlu admin), lalu copy-paste seluruh blok ini:

```powershell
setx PUB_CACHE         "E:\code\dev\pub-cache"
setx GRADLE_USER_HOME  "E:\code\dev\gradle-home"
setx ANDROID_HOME      "E:\code\dev\tooling\android-sdk"
setx ANDROID_SDK_ROOT  "E:\code\dev\tooling\android-sdk"
setx ANDROID_USER_HOME "E:\code\dev\android-home"
setx JAVA_HOME         "E:\code\dev\tooling\jdk\jdk-17.0.21+9"
```

Lalu **TUTUP jendela PowerShell dan buka yang baru**. Ini wajib —
`setx` tidak berlaku di jendela yang sudah terbuka.

Verifikasi di jendela baru:

```powershell
"PUB_CACHE         = $env:PUB_CACHE"
"GRADLE_USER_HOME  = $env:GRADLE_USER_HOME"
"ANDROID_HOME      = $env:ANDROID_HOME"
"ANDROID_SDK_ROOT  = $env:ANDROID_SDK_ROOT"
"ANDROID_USER_HOME = $env:ANDROID_USER_HOME"
"JAVA_HOME         = $env:JAVA_HOME"
```

Keenam baris di atas harus keluar dengan nilai yang benar. Kalau kosong,
ulangi dari awal bagian 2.

### 2b. WAJIB — arahkan `flutter config` ke SDK di `E:`

Env var saja **tidak cukup**. Flutter menyimpan path SDK dan JDK sendiri di
`%APPDATA%\.flutter_settings`, dan nilai itu **mengalahkan** `ANDROID_HOME`.
Di mesin ini isinya masih `C:\dev\tooling\android-sdk`, sehingga
`flutter doctor` melaporkan SDK di `C:`, dan `flutter emulators` berkata
"Unable to find any emulator sources" walaupun semua env var sudah benar.

Jalankan sekali per PC:

```powershell
& 'E:\code\dev\tools\flutter\bin\flutter.bat' config `
    --android-sdk 'E:\code\dev\tooling\android-sdk' `
    --jdk-dir     'E:\code\dev\tooling\jdk\jdk-17.0.21+9'
```

Verifikasi:

```powershell
& 'E:\code\dev\tools\flutter\bin\flutter.bat' config --list | Select-String 'android-sdk|jdk-dir'
```

Harus keluar path `E:\code\dev\...` untuk keduanya. Kalau masih `C:`, ulangi
perintah di atas. Tutup-buka VS Code setelahnya.

Catatan: `ANDROID_USER_HOME` mengarah ke folder kosong dan itu **normal** —
folder tersebut hanya dipakai untuk AVD baru. AVD portabel ada di
`E:\code\dev\android-home\avd`. Lihat bagian emulator di bagian 6.

---

## 3. WAJIB — perbaiki git `safe.directory`

**Jangan lewati langkah ini.** SSD ini exFAT, jadi Windows tidak mencatat
ownership file. Git menolak semua repo di sini, dan yang paling penting:
**Flutter SDK di `tools\flutter` juga repo git**, jadi tanpa langkah ini
`flutter --version` / `flutter test` langsung gagal dengan
`Error: Unable to determine engine version`.

Jalankan sekali per PC (tidak perlu admin):

```powershell
git config --global --add safe.directory E:/code/dev/aria
git config --global --add safe.directory E:/code/dev/tools/flutter
```

Cek hasilnya:

```powershell
git config --global --get-all safe.directory
```

Harus keluar dua baris persis seperti di atas, dengan **garis miring `/`**.

---

## 4. Verifikasi baseline

```powershell
cd E:\code\dev\aria
$flutter = 'E:\code\dev\tools\flutter\bin\flutter.bat'
& $flutter --version
& $flutter test --no-pub
```

Yang harus keluar:

- Versi **3.35.7** (Dart 3.9.2)
- **`All tests passed!`** dengan angka **418**

Kalau `--version` error `Unable to determine engine version` → bagian 3 belum
dijalankan.
Kalau angka test berbeda → jangan lanjut, ada file yang tidak ter-copy.
Kalau error `ProviderNotFoundException` atau path aneh → bagian 6.

---

## 5. Cache Gradle — SUDAH LENGKAP (tidak perlu apa-apa)

Pemanasan Gradle sudah diselesaikan di mesin ini dan diverifikasi **offline**:

| Hal | Nilai terukur |
|---|---|
| Ukuran `gradle-home` | **5.827 MB** (53.794 file) |
| Build APK pertama (butuh internet) | ~38 menit |
| Build ulang `--offline` | **95 detik, BUILD SUCCESSFUL** |
| APK hasil | `build\app\outputs\flutter-apk\app-debug.apk` — 172,0 MB (debug) |
| APK release | `app-release.apk` — **56,5 MB** (`flutter build apk --release`) |

Catatan: angka "~2.5 GB" di versi panduan sebelumnya **salah**. Engine artifact
Flutter, NDK 27, dan toolchain AGP membuat cache final jauh lebih besar. Jangan
panik kalau ukurannya 5+ GB.

APK debug naik dari 149,7 MB ke **172,0 MB** di Batch 6. Penyebabnya bukan
fitur baru: `libVkLayer_khronos_validation.so` (14,1 MB, hanya ada di build
debug), `kernel_blob.bin`, dan media3 yang di-dex jadi beberapa file. Build
release tidak terpengaruh — `app-release.apk` hanya **56,5 MB**.

Release masih ditandatangani dengan keystore debug (`signingConfigs.debug`),
jadi bisa dipasang manual tapi **belum layak Play Store**. Lihat aturan 14.

Verifikasi cepat bahwa cache memang utuh (tanpa internet):

```powershell
cd E:\code\dev\aria\android
.\gradlew.bat --offline --console=plain :app:assembleDebug
```

Harus keluar `BUILD SUCCESSFUL`. Kalau keluar error `No cached version of ...`,
baru jalankan `flutter build apk --debug` sekali dengan internet.

Folder `build\` setelah build berukuran ~2.2 GB. Aman dihapus kapan saja
(`Remove-Item build -Recurse -Force`) — isinya artefak, bukan sumber.

---

## 6. Troubleshooting

### SSD tidak jadi drive E:

Buka **Disk Management** (`Win+X` → Disk Management) → klik kanan partisi SSD →
**Change Drive Letter and Paths** → **Change** → pilih `E` → OK.
Kalau `E:` sudah dipakai drive lain, ganti drive lain itu dulu.

Kalau terpaksa pakai huruf lain, ganti semua path di bagian 2 dan file
`E:\code\dev\aria\android\local.properties` sesuai huruf baru.

### `flutter test` error "No Android SDK found"

`ANDROID_HOME` belum terbaca. Tutup-buka ulang terminal, atau untuk sesi ini saja:

```powershell
$env:ANDROID_HOME = 'E:\code\dev\tooling\android-sdk'
$env:JAVA_HOME    = 'E:\code\dev\tooling\jdk\jdk-17.0.21+9'
```

### Error symlink `ERROR_INVALID_FUNCTION` saat `pub get`

Itu **bukan error fatal** — hanya soal pembuatan symlink plugin Windows.
Dependency tetap ter-resolve. Abaikan. (Kalau mau hilang total: aktifkan
Developer Mode di Windows Settings.)

### `local.properties` hilang

File ini gitignored, jadi kalau folder di-zip ulang bisa hilang. Buat manual:

```powershell
cd E:\code\dev\aria
@'
sdk.dir=E:/code/dev/tooling/android-sdk
flutter.sdk=E:/code/dev/tools/flutter
flutter.buildMode=debug
flutter.versionName=1.0.0
flutter.versionCode=1
'@ | Set-Content -Path android\local.properties -Encoding ascii
```

Pakai **garis miring `/`**, bukan `\\`. Itu wajib.

### Emulator tidak terdeteksi (`Unable to find any emulator sources`)

Ada dua sebab, cek berurutan:

**Sebab 1 (paling sering) — `flutter config` masih menunjuk `C:`.** Lihat bagian
2b. Ini penyebab yang sebenarnya terjadi di mesin ini: semua env var benar, tapi
`%APPDATA%\.flutter_settings` masih menyimpan `C:\dev\tooling\android-sdk`.

**Sebab 2 — folder `emulator\` tidak ada di SDK `E:`.** Sudah diperbaiki:
`emulator\` (1.078 MB) dan `system-images\` (2.710 MB) sekarang ada di
`E:\code\dev\tooling\android-sdk`. Kalau hilang lagi, salin dari SDK di `C:`:

```powershell
$src = "$env:LOCALAPPDATA\Android\Sdk"
$dst = 'E:\code\dev\tooling\android-sdk'
Copy-Item "$src\emulator"       "$dst\emulator"       -Recurse
Copy-Item "$src\system-images"  "$dst\system-images"  -Recurse
```

**AVD juga sudah portabel.** `Medium_Phone_API_37.0` sudah disalin ke
`E:\code\dev\android-home\avd` (512 MB) dengan `path=` di `.ini` sudah ditulis
ulang ke `E:`. Jadi di PC kedua tidak perlu buat emulator baru:

```powershell
& 'E:\code\dev\tools\flutter\bin\flutter.bat' emulators
```

Harus keluar satu baris `Medium_Phone_API_37.0`.

Kalau **tidak** butuh emulator (target device fisik, dan `flutter test` tidak
pakai emulator), semua ini boleh diabaikan.

### Test jalan tapi sangat lambat (>2 menit)

Cek `$env:PUB_CACHE` tidak kosong. Kalau kosong, Dart membaca cache lama di `C:`.

### Cache lama masih menumpuk di `C:`

Kalau SSD ini pernah dipakai di PC yang sama dengan Flutter di `C:`, sisa cache
lama masih ada dan makan tempat (bukan error, hanya boros):

```powershell
"{0:N0} MB  pub"     -f ((Get-ChildItem "$env:LOCALAPPDATA\Pub\Cache" -Recurse -File -EA 0 | Measure-Object Length -Sum).Sum/1MB)
"{0:N0} MB  gradle"  -f ((Get-ChildItem "$env:USERPROFILE\.gradle" -Recurse -File -EA 0 | Measure-Object Length -Sum).Sum/1MB)
"{0:N0} MB  android" -f ((Get-ChildItem "$env:USERPROFILE\.android" -Recurse -File -EA 0 | Measure-Object Length -Sum).Sum/1MB)
"{0:N0} MB  sdk"     -f ((Get-ChildItem "$env:LOCALAPPDATA\Android\Sdk" -Recurse -File -EA 0 | Measure-Object Length -Sum).Sum/1MB)
```

Kalau semuanya sudah terbaca dari `E:` dan test hijau, folder-folder itu aman
dihapus. Terukur di mesin ini: pub 501 MB, gradle 4.384 MB, android 515 MB,
sdk 4.273 MB. `C:\...\Android\Sdk` **sudah boleh dihapus** — emulator dan
system-images sudah lengkap di `E:` dan AVD sudah portabel.

---

## 7. Prompt untuk Copilot di PC kedua

Buka VS Code di `E:\code\dev\aria`, buka Copilot Chat, lalu tempel:

```text
Baca HANDOFF.md di root project, lalu baca lib/services/lyrics_extras.dart,
lib/services/lyrics_share.dart dan lib/ui/widgets/share_lyrics_sheet.dart
sebagai contoh pola terbaru yang sudah dipakai.

Konteks: app Flutter "Aria" — klien YouTube Music bergaya Apple Music (Cupertino).
Upgrade mengikuti metodologi Amati-Tiru-Modifikasi, referensi SimpMusic (Kotlin/Compose).
Pilar 1-5 (Batch 1: downloads & offline, Batch 2: lyrics extras & share card,
Batch 3: library & discovery + scrobbling, Batch 4: video playback + subtitles,
Batch 5: equalizer, Batch 6: widget + Android Auto) selesai, test suite hijau 418/418,
analyze bersih. Cast sengaja ditunda (butuh Google Cast app ID).
Batch berikutnya: lihat tabel "Roadmap batch" di HANDOFF.md.

Project ada di SSD portable. Sebelum mulai, konfirmasi:
  $env:PUB_CACHE, $env:GRADLE_USER_HOME, $env:ANDROID_HOME, $env:JAVA_HOME
sudah terisi dan flutter --version menunjukkan 3.35.7.
Kalau flutter --version error "Unable to determine engine version", jalankan dulu:
  git config --global --add safe.directory E:/code/dev/tools/flutter
Kalau flutter doctor membaca SDK dari C:, jalankan bagian 2b di LANJUTKAN.md:
  flutter config --android-sdk E:\code\dev\tooling\android-sdk --jdk-dir E:\code\dev\tooling\jdk\jdk-17.0.21+9

Cache Gradle sudah lengkap dan build offline sudah diverifikasi. Jangan jalankan
flutter build apk kecuali memang perlu; untuk cek cepat pakai:
  cd android; .\gradlew.bat --offline --console=plain :app:assembleDebug

Tugas: lanjutkan roadmap paritas SimpMusic di HANDOFF.md, mulai dari batch
yang belum selesai (lihat tabel "Roadmap batch").

Aturan yang harus diikuti:
- Store baru harus mengikuti pola ListenStats: ChangeNotifier murni, tanpa
  import player_controller; attach pakai Listenable + closure; persist JSON
  dengan debounce; flush di dispose.
- Desain tetap Cupertino / Apple Music. Pakai token dari apple_theme.dart.
- Tulis test di file test baru. Jangan ubah test lama kecuali perlu.
- Setiap akhir perubahan: flutter analyze --no-pub lib test harus bersih,
  flutter test --no-pub harus hijau semua.
- Jangan pakai pumpAndSettle pada screen dengan Timer.periodic.
- find.byType harus match generic persis (showAriaDialog<bool> → AriaDialog<bool>).
```

---

## 8. Daftar file penting

| File | Isi |
|---|---|
| `aria\HANDOFF.md` | Detail teknis semua pilar + setup portable |
| `aria\lib\services\listen_stats.dart` | Contoh pola store — tiru untuk store baru |
| `aria\lib\services\download_store.dart` | Indeks unduhan persisten (pola store + persist) |
| `aria\lib\services\download_manager.dart` | Fetch byte serial, probe panjang, refresh URL, cancel kooperatif |
| `aria\lib\ui\widgets\download_button.dart` | `DownloadButton`, `DownloadBadge`, `downloadActions` |
| `aria\lib\ui\screens\downloads_screen.dart` | Halaman kelola unduhan |
| `aria\lib\services\lyrics_extras.dart` | `LyricsExtras` + `LyricsTranslator` (gtx, batch 12 baris) |
| `aria\lib\services\lyrics_share.dart` | `LyricsShareSelection` — model pilih baris (maks 3, harus berurutan) |
| `aria\lib\ui\widgets\share_lyrics_sheet.dart` | Sheet pilih baris → preview kartu → share |
| `aria\lib\ui\screens\listening_screen.dart` | Contoh pola screen |
| `aria\lib\models\subtitle.dart` | Parser SRT + WebVTT (deteksi format dari isi, bukan ekstensi) |
| `aria\lib\ui\widgets\video_stage.dart` | Slot artwork yang bisa jadi video; audio tetap dari player asli |
| `aria\lib\services\equalizer_service.dart` | `EqualizerService`, preset dari posisi log-frekuensi, persist gain |
| `aria\lib\ui\widgets\equalizer_sheet.dart` | Sheet EQ: switch, preset, fader vertikal per band device |
| `aria\lib\services\aria_audio_handler.dart` | `AriaAudioHandler` — mirror media session + browse tree Android Auto |
| `aria\lib\services\aria_media_library.dart` | `AriaStoreLibrary` (LibraryStore + DownloadStore + YtMusicApi) |
| `aria\lib\services\widget_bridge.dart` | `AriaWidgetBridge` — push judul/artis/status ke widget native |
| `aria\android\app\src\main\kotlin\com\aria\player\AriaWidgetProvider.kt` | Provider widget + state persisten + dispatch media key |
| `aria\lib\main.dart` | Urutan provider + cara store di-attach |
| `aria\lib\ui\apple_theme.dart` | Semua token warna & tipografi |
| `aria\lib\services\player_controller.dart` | Ownership crossfade/speed/sleep |

---

## 9. Aturan kerja yang terbukti penting

1. **Jangan `git clone` dari GitHub** — repo ini tidak punya remote.
2. **Selalu pakai `curl.exe`**, bukan `curl` (di PowerShell `curl` = `Invoke-WebRequest`).
3. `flutter pub get` keluar dengan kode 1 karena warning symlink — itu normal.
4. Analyze non-zero exit muncul sebagai `NativeCommandError` di PowerShell —
   pipe dengan `| Select-Object -Last 40` biar kelihatan pesan aslinya.
5. `flutter analyze --no-pub lib test` dan `flutter test --no-pub` adalah
   loop cepat. Tanpa `--no-pub` jauh lebih lambat.
6. Tool create-file menolak path yang sudah ada — pakai edit, atau
   `Remove-Item` lalu tulis ulang.
7. Commit setiap selesai satu pilar, jangan menumpuk.
8. SSD ini **exFAT** — tidak ada ownership, tidak ada permission POSIX, dan
   symlink butuh Developer Mode. Jangan mengandalkan `chmod` atau file mode git.
9. Setiap kali SSD pindah PC, `safe.directory` harus di-set ulang (bagian 3).
   Itu bukan opsional — tanpa itu Flutter SDK tidak bisa dipakai sama sekali.
10. Build APK pertama butuh ~38 menit dan internet. Itu sudah selesai di sini.
    Jangan jalankan `flutter build apk` tanpa alasan — pakai
    `gradlew --offline :app:assembleDebug` (95 detik) untuk verifikasi cepat.
11. `flutter config` menyimpan path SDK/JDK sendiri di
    `%APPDATA%\.flutter_settings` dan **mengalahkan** `ANDROID_HOME`. Setiap
    PC baru harus menjalankan blok di bagian 2b, kalau tidak `flutter doctor`
    membaca SDK dari `C:` dan emulator tidak terdeteksi.
12. `flutter build web` keluar dengan kode 1 karena warning "Wasm dry run
    succeeded", padahal build-nya sukses. Lihat baris `√ Built build\web`.
13. Widget dan Android Auto **tidak bisa** diverifikasi lewat web preview atau
    emulator tanpa Google Play — butuh device fisik.
14. `app-release.apk` (56,5 MB) masih ditandatangani keystore **debug**
    (`signingConfigs.debug` di `android/app/build.gradle.kts`). Cukup untuk
    dipasang manual dan dites di HP, tapi Play Store menolaknya. Untuk rilis
    sungguhan: buat keystore (`keytool -genkey`), tambahkan `signingConfigs`,
    lalu ganti baris `signingConfig = signingConfigs.getByName("debug")`.
    Simpan keystore itu — kalau hilang, update aplikasi tidak bisa lagi.
