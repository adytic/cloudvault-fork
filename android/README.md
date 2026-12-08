# CloudVault Fork Android

Port penuh CloudVault Fork iOS 1.8.0 ke Android, ditulis ulang di Kotlin
dengan Jetpack Compose dan Material 3. Bukan salinan kode Swift. Protokol
dan format indeksnya sama persis dengan versi iOS, jadi indeks yang
diekspor dari iOS bisa diimpor ke Android dan sebaliknya, dan file di
channel Telegram yang sama bisa diunduh dari kedua platform.

- Package: `com.adit.cloudvaultfork`
- Min SDK 26, target SDK 37
- Token bot disimpan terenkripsi AES/GCM dengan kunci di AndroidKeyStore,
  bukan di SharedPreferences polos.

## Cara setup bot dan channel

Sama seperti iOS: buat bot di @BotFather, buat channel privat, jadikan bot
admin channel, cari channel ID (biasanya diawali `-100`), lalu masukkan
token dan channel ID di app. App memvalidasi lewat `getMe`, `getChat`, dan
`getChatMember` sebelum menyimpan apa pun.

## Cara kerja

- Upload manual: pilih foto/video dari galeri atau file dari pemilih
  dokumen. File dikirim ke channel lewat `sendDocument` sebagai dokumen
  asli tanpa kompresi, caption `#CloudVault`, nama file, dan tanggal ambil.
- Chunking: file di atas 19 MB dipecah per 19 MB, tiap potongan dokumen
  terpisah dengan caption nama file, "bagian i/n", dan id item pendek.
  Upload gagal melanjutkan potongan yang belum terkirim. Saat diunduh,
  potongan digabung dan diverifikasi ukuran plus sha256.
- Multi bot: tambah bot di Pengaturan, bot harus admin channel yang sama.
  Pengiriman dirotasi antar bot, pacing adaptif per bot 1,1 detik sampai
  3 detik, bot yang kena 429 diistirahatkan sementara bot lain tetap jalan.
  Tiap potongan mencatat bot pemiliknya; unduh dan hapus memakai bot
  pemilik, karena `file_id` Telegram khusus per bot.
- Upload otomatis: pindai MediaStore, dedupe per ID aset, pilihan foto
  lama/baru saja, Wi-Fi saja, sertakan video, antrean persisten, dan
  WorkManager periodik 15 menit.
- Galeri seperti Google Photos: grup bulan dan tanggal, grid kolom
  2 sampai 6, thumbnail lokal plus fallback `thumbnailFileId` Telegram,
  viewer zoom dan putar video, simpan/bagikan/hapus, cari/filter.
- File manager seperti Google Drive: folder/subfolder, breadcrumb,
  list/grid, sort, cari, filter kategori/bintang, bintang, ubah nama,
  pindah folder, info metadata.
- Transfer terpusat: fase menunggu, menyiapkan, mengunduh dari cloud,
  mengupload, menunggu Telegram, mengunduh, menggabungkan, memverifikasi,
  dijeda, menunggu batas Telegram, gagal, selesai. Paralel 3, streaming
  multipart dari file, watchdog macet 45 detik tanpa byte atau 30 detik di
  100% tanpa respons dengan retry 3 kali, kecepatan jendela bergerak,
  jeda global/per item, lanjutkan, berhenti, batal, coba lagi, Hapus
  Antrean batch, dan Hapus yang gagal.
- Download terstruktur: potongan paralel, cache potongan agar retry
  melanjutkan, gabung dan verifikasi sha256. Item lama satu dokumen di atas
  20 MB tetap menampilkan pesan jujur.
- Storage card per kategori, metadata EXIF dan video lengkap dengan
  tanggal ambil dari EXIF/QuickTime didahulukan untuk file impor, nama
  tempat dari Geocoder tanpa API key bila tersedia.
- Keamanan: kunci app biometrik/kode sandi perangkat opsional, layar
  privasi (FLAG_SECURE) saat terkunci, token disensor dari error, ekspor
  dan impor indeks JSON tanpa token (gabung/ganti), deteksi duplikat
  SHA-256.
- Motion Photo: foto JPEG dari galeri yang berisi video pasangan
  (penanda GCamera Motion Photo) diupload sebagai satu item dengan badge,
  bisa diputar di viewer, dan kedua komponen dihapus bersama.
- Share sheet: bagikan gambar/video/file dari app lain, pilih Galeri/File
  dan folder, file masuk antrean yang sama. Receiver tidak memegang token.

## Batasan jujur

- Bot API Telegram membatasi upload 50 MB dan unduh 20 MB per dokumen;
  diakali chunking 19 MB. Item lama satu dokumen di atas 20 MB tidak bisa
  diunduh dari app.
- Bot API tidak bisa membaca riwayat channel. Gallery hanya menampilkan
  item yang diupload dari app ini di perangkat ini.
- Android tidak menjamin upload berjalan real-time di background. Antrean
  dilanjutkan saat app dibuka atau saat WorkManager memberi waktu.
- Panel info menampilkan koordinat dan nama tempat sebagai teks; tidak ada
  peta tersemat di build Android ini.
- Motion Photo yang diimpor dari pemilih file (bukan dari galeri) tidak
  dideteksi sebagai satu item; hanya jalur galeri MediaStore.
- Tombol Simpan di viewer menyimpan file utama (foto still) ke galeri
  atau folder unduhan perangkat; video pasangan Motion Photo tidak ikut
  tersimpan sebagai satu aset Motion Photo utuh, karena API MediaStore
  tidak menyediakan penulisan Motion Photo.

## Build

```sh
./gradlew assembleDebug
```

APK debug ada di `app/build/outputs/apk/debug/app-debug.apk`.
Untuk release unsigned:

```sh
./gradlew assembleRelease
```

Build terverifikasi dilakukan di saipul (InstaBox) dengan Gradle 9.8.2,
JDK 21, dan Android SDK 37.
