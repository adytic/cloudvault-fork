# CloudVault Fork

[Panduan cadangan indeks terenkripsi iOS, pemulihan dan build IPA](IOS_BACKUP.md)

### Paket thumbnail terenkripsi di iOS 1.13.0

Buka **Pengaturan → Cadangan indeks terenkripsi**, periksa **Sertakan thumbnail**
dan pilih **Cadangkan sekarang**. Saat memulihkan, periksa **Pulihkan thumbnail**
di pratinjau. Simpan pesan `#CloudVaultThumbs` di channel karena beberapa versi
indeks bisa memakai paket yang sama. [Rincian dan batasan](IOS_BACKUP.md).

### Pulihkan dari channel di iOS 1.12.0

Sambungkan bot utama dan channel lama. Buka **Pengaturan → Pulihkan indeks →
Pulihkan dari channel** untuk membaca .cvbackup yang disematkan, memeriksa
pratinjau dan memulihkan indeks. Untuk pencadangan berikutnya, aktifkan
**Sematkan cadangan terbaru**. [Panduan pemulihan](IOS_BACKUP.md).

### Thumbnail dan penyimpanan lokal iOS 1.11.0

Buka **Pengaturan → Penyimpanan lokal → Kelola penyimpanan**. **Hapus cache**
membersihkan unduhan termasuk berkas manual dan bagian yang belum digabung.
Thumbnail dipertahankan. Foto dan video Live Photo dibersihkan bersama.
Untuk menghapus thumbnail, gunakan tombol terpisah dengan konfirmasi.
Buffer streaming dilepas saat video ditutup atau lewat menu … di pemutar.

Gunakan **Pulihkan thumbnail yang hilang** di Wi-Fi untuk memeriksa koleksi lama.
Galeri juga mencoba memulihkan pratinjau yang terlihat. Sumbernya meliputi
perangkat, unduhan, dan thumbnail Telegram. Jika tidak tersedia, aplikasi dapat
mengambil foto utama hingga 80 MiB atau membaca frame video lewat Wi-Fi.
Proses ini bisa memakai banyak data. Kendalikan lewat **Pulihkan otomatis lewat Wi-Fi**.
Menonaktifkan pemuatan foto otomatis juga mencegah pemulihan otomatis dari foto asli.
Item di Baru Dihapus tidak ikut dalam pemulihan massal.

Unggahan baru menyertakan pratinjau JPEG hingga 320 piksel pada dokumen utama
bagian pertama jika tersedia. Telegram dapat membuat pratinjau sendiri. ID yang
dikembalikan disimpan di indeks. Tidak ada pesan tambahan atau unggahan ulang
koleksi lama. Cadangan asli dan verifikasi SHA-256 tetap terpisah.

### Cadangan latar belakang dan streaming iOS 1.10.0

Aktifkan **Pengaturan → Upload otomatis** untuk memindai galeri. Unggahan
media manual dan otomatis memakai sesi latar belakang iOS. Bagian yang sudah
diserahkan ke sistem dapat terus dikirim saat aplikasi ditangguhkan. CloudVault
mencatat konfirmasi Telegram dan memeriksa bagian yang sudah diterima saat
dibuka kembali. Pemindaian dan persiapan bagian baru mengikuti waktu yang
diberikan iOS dan akses ke berkas terlindungi. Setelah menutup paksa aplikasi,
buka kembali untuk melanjutkan.

**Live Activity cadangan** dapat dimatikan di Pengaturan. Buka aplikasi saat
antrean berjalan untuk memulai tampilan di Layar Terkunci dan Dynamic Island
pada perangkat yang mendukung. Progres dihitung per item, termasuk bagian yang
sedang diproses. Angka terakhir bisa tertunda selama aplikasi ditangguhkan.
Nama file dan gambar tidak ditampilkan. Saat menandatangani IPA, pertahankan
dan tanda tangani kedua ekstensi, CloudVaultShare dan BackupWidget.

### Indikator pemuatan media di iOS 1.15.0

Di **Pengaturan → Tampilan media → Indikator pemuatan**, pilih **Ringkas**
(bawaan) atau **Legacy**. Ringkas menampilkan cincin kecil saat foto, Live
Photo, atau video dimuat. Cincin berputar saat progres belum tersedia dan
terisi saat persentase diketahui. Ketuk cincin unduhan di penampil untuk
melihat rincian dan **Batal unduh**. Legacy menampilkan panel lama langsung.
Galeri dan File mengikuti gaya unduhan ini. Tab Transfer tetap terperinci.

Saat streaming, ikon gelombang mengatur panel buffer secara terpisah.
Pilihan eksplisit yang tersimpan tetap berlaku. Tanpa pilihan sebelumnya,
Ringkas menyembunyikan panel dan Legacy menampilkannya.

### Pemutaran cepat di iOS 1.10.1

Ketuk ikon gelombang di sebelah Telegram atau buka **Pengaturan → Pemutaran video
→ Tampilkan info buffer**. Pilihan ini tersimpan. Panel menampilkan durasi siap
putar, kecepatan unduh dan ukuran cache. Data yang terpisah dari posisi putar
tidak menambah durasi siap putar.

Jika pemutar sudah siap tetapi masih menunggu, aplikasi mencoba mulai setelah
tersedia 0,75 detik video berurutan. Setelah mulai, sasaran buffer menjadi
5 detik. Pemuatan tambahan mengikuti progres bagian yang dibutuhkan. Durasi
tunggu tetap bergantung pada jaringan, bitrate, dan letak metadata video.

### Pemulihan Live Photo di iOS 1.9.1

Buka foto yang sudah dicadangkan. CloudVault memakai cache lokal yang diperiksa atau
mengambil berkas dari Telegram, termasuk video pasangan. Tekan dan tahan untuk
memutar. Jika metadata pasangan tidak cocok, gunakan **Putar video pasangan**.

Sebelum menghapus foto asli, pilih **LIVE → Periksa cadangan Telegram**. Ini
mengunduh ulang kedua berkas, memeriksa ukuran dan SHA-256 bila tersedia, lalu
mencoba membentuk Live Photo. Pemutaran video terpisah berarti pemulihan sebagai
Live Photo utuh belum berhasil. Video yang tidak pernah diunggah tidak dapat dibuat
kembali dari foto diam.

Di **Pengaturan → Foto dan Live Photo**, matikan pemuatan otomatis untuk menghemat
kuota. Secara bawaan foto hingga 80 MiB dimuat saat dibuka. Cache otomatis
menyimpan hingga 200 MiB, dengan pengecualian sementara untuk item yang sedang
dibuka atau diunduh. Unduhan manual dan video streaming dikelola terpisah.

### Streaming iOS 1.9.0

Buka video MOV, MP4, atau M4V di Galeri dan pilih **Putar streaming**.
Video yang sudah diunduh tetap diputar dari perangkat. Untuk unggahan lama,
indeks harus memuat ukuran dan urutan bagian yang lengkap serta bot pemilik
masih harus tersedia. Dokumen tunggal di atas batas unduh bot tetap tidak didukung.

Di **Pengaturan → Pemutaran video**, atur pemuatan awal (0–2 bagian), cache
sementara (80–250 MB), dan penyimpanan posisi putar lokal. Cache dilepas saat
meninggalkan video. Pemutar meminta data sesuai posisi putar, termasuk
permintaan rentang byte untuk metadata di akhir atau lompatan waktu. Jika
server mengabaikan rentang, bagian Telegram dibaca dari awal. Tidak ada kompresi atau perubahan
unggahan asli. Streaming memeriksa ukuran bagian. Pilih **Unduh dan putar**
untuk menyimpan salinan dan memeriksa SHA-256 lengkap jika tersedia.

Reimplementasi bersih dari perilaku CloudVault yang teramati lewat reverse
engineering IPA-nya, ditambah dua fitur baru: upload otomatis dari galeri dan
gallery seperti Apple Photos, chunking file besar, dan metadata lengkap ala panel info Apple Photos. Bukan salinan kode atau aset app asli; ikon
dibuat sendiri secara programatis.

- Bundle ID: `com.adit.cloudvaultfork` (bisa berdampingan dengan app asli)
- Deployment target: iOS 17.0
- SwiftUI, tanpa dependensi eksternal
- Indeks lokal: JSON Codable di Application Support, ditulis atomik
- Token bot disimpan di Keychain, bukan UserDefaults

## Cara setup bot dan channel

1. Buka @BotFather di Telegram, kirim `/newbot`, ikuti panduannya sampai
   dapat token bot.
2. Buat channel privat baru di Telegram untuk menyimpan cadangan.
3. Tambahkan bot sebagai admin channel, beri izin mengirim dan menghapus
   pesan.
4. Cari channel ID. Teruskan satu pesan dari channel ke bot pencari ID
   seperti @userinfobot, atau buka channel di Telegram Web dan lihat angka
   pada alamatnya. Channel ID biasanya diawali `-100`.
5. Buka app, masukkan token dan channel ID. App memvalidasi lewat `getMe`
   dan `getChat` sebelum menyimpan apa pun.

## Cara kerja

- Upload manual: pilih foto/video dari galeri atau file dari Files. File
  dikirim ke channel lewat `sendDocument` sebagai dokumen asli tanpa
  kompresi, dengan caption `#CloudVault`, nama file, dan tanggal ambil.
- Mulai iOS 1.15.1, unggahan WebP tunggal memakai akhiran tambahan
  `.bin` di Telegram agar tetap dikirim sebagai dokumen. Nama asli tetap
  ada di keterangan dan indeks. Isi berkas tidak dikonversi. Untuk membuka
  salinan yang diunduh langsung dari Telegram, hapus akhiran `.bin`.
  Jika versi lama gagal setelah semua byte terkirim, periksa channel dahulu,
  lalu gunakan **Transfer → Aksi lain → Coba lagi yang gagal**. Pesan lama
  tetap ada. Balasan berupa stiker tidak dianggap sebagai cadangan asli.
- Chunking file besar: file di atas 19 MB dipecah jadi potongan maksimal
  19 MB (di bawah batas unduh Bot API 20 MB), tiap potongan dokumen
  terpisah dengan caption berisi nama file, "bagian i/n", dan id item
  pendek. Upload yang gagal di tengah melanjutkan potongan yang belum
  terkirim saja. Saat diunduh, semua potongan digabung lagi jadi file asli
  dan diverifikasi ukuran plus sha256-nya. Jadi batas upload 50 MB dan
  unduh 20 MB per dokumen tidak lagi menghalangi file besar.
- Upload otomatis: aktifkan di tab Transfer atau Pengaturan. App meminta izin
  galeri, memindai foto dan video, lalu mengantrekan yang belum terbackup.
  Dedupe per `localIdentifier` foto, jadi item yang sudah sukses tidak
  diupload ulang. Antrean persisten dan bertahan saat app ditutup.
  - Di **Transfer → Otomatis** atau **Pengaturan → Upload otomatis**, aktifkan
    **Hanya setelah tanggal**, pilih tanggal dan ketuk **Terapkan**. Filter
    memakai tanggal pengambilan foto, Live Photo, dan video. Contohnya,
    memilih 10 Desember mencakup media mulai 11 Desember pukul 00.00 di zona
    waktu yang digunakan saat memilih. Kamu bisa mengatur tanggal sebelum
    mengaktifkan unggahan otomatis. Tanggal pengambilan yang kosong dilewati.
  - Filter berlaku untuk pemindaian biasa dan latar belakang. Item otomatis
    di luar rentang yang belum mulai ditahan tanpa menghapus bagiannya.
    Unggahan berjalan, pilihan manual, dan cadangan yang sudah selesai tetap
    utuh. Mematikan filter melepas batas antrean dan mengembalikan pilihan
    pemindaian sebelumnya, seluruh galeri atau sejak aktivasi pertama.
  - Transfer menampilkan jumlah media yang dilewati oleh filter tanggal
    atau video dari galeri yang dapat diakses. Satu media dihitung sekali,
    termasuk yang tertahan di antrean. Item selesai dan pilihan manual
    dikecualikan. Tanggal antrean otomatis diperbarui dari Apple Photos saat
    dipindai dan diperiksa kembali sebelum ekspor. Mematikan Sertakan video
    menahan video otomatis yang belum dimulai, tanpa memisahkan Live Photo.
  - Toggle Wi-Fi saja dan sertakan video.
  - File asli diekspor lewat `PHAssetResourceManager`, termasuk unduhan
    dari iCloud bila foto belum ada di perangkat.
  - Foto baru terdeteksi lewat `PHPhotoLibraryChangeObserver` saat app
    hidup, pemindaian ulang tiap app dibuka, dan tugas background
    terjadwal (`BGProcessingTask` dan `BGAppRefreshTask`).
  - Item gagal dicoba lagi otomatis dengan jeda bertingkat, dan ada tombol
    coba lagi manual.
- Gallery: grid persegi rapat full-bleed seperti Apple Photos (default
  4 kolom, cubit atau menu untuk 2 sampai 6 kolom), dikelompokkan per bulan
  dan per tanggal dengan header Hari ini/Kemarin/tanggal, urut terbaru
  dulu. Thumbnail lokal disimpan saat upload; bila tidak ada, app memakai
  `thumbnailFileId` dari respons Telegram sebagai fallback, sama seperti app
  asli. Viewer layar penuh bisa digeser antar item, foto bisa di-zoom,
  video diunduh (digabung bila ter-chunk) lalu diputar. Pencarian mencakup
  nama file, perangkat, nama tempat, dan format, plus filter
  Semua/Foto/Video.
- Metadata lengkap seperti panel info Apple Photos: tanggal dan jam ambil,
  nama file, perangkat, badge format (HEIF/JPEG/HEVC dan lain-lain), lensa,
  megapiksel, dimensi, ukuran, ISO, focal length, exposure bias, aperture,
  shutter speed, flash, durasi dan fps video, serta peta lokasi dan nama
  tempat hasil reverse geocode. Sumbernya EXIF/TIFF/GPS lewat ImageIO,
  metadata video lewat AVFoundation, dan PHAsset untuk aset galeri. Item
  lama tanpa metadata diekstrak susulan saat panel info dibuka.
- Hapus item di app menghapus pesan file itu di channel Telegram sekaligus
  indeks lokalnya, setelah konfirmasi.
- Kategori file mengikuti app asli: Images, Videos, Audio, PDFs, Documents,
  Archives.

## Batasan jujur

- Bot API tidak bisa menghapus pesan yang sudah lebih dari 48 jam.
  Menghapus item lama di app hanya menghapusnya dari daftar, thumbnail,
  dan cache; pesannya tetap ada di channel dan harus dihapus manual
  dari Telegram. Dialog hapus menyebut ini sebelum konfirmasi, dan
  app tidak menampilkan error mentah untuk kasus ini.
- Bot API Telegram membatasi upload 50 MB dan unduh 20 MB per dokumen.
  File besar diakali dengan chunking per 19 MB seperti di atas. Pengecualian:
  item lama dari versi sebelumnya yang sudah terlanjur tersimpan sebagai
  satu dokumen di atas 20 MB tetap tidak bisa diunduh dari app; ambil
  langsung dari channel Telegram, atau upload ulang agar ter-chunk.
- iOS tidak menjamin upload berjalan real-time di background. Antrean
  dilanjutkan saat app dibuka, saat foto baru masuk selagi app hidup, atau
  saat iOS memberi waktu background lewat tugas terjadwal. App yang ditutup
  paksa (swipe kill) tidak akan menjalankan tugas background sampai dibuka
  lagi.
- Bot API tidak bisa membaca riwayat channel. Gallery hanya menampilkan
  item yang diupload dari app ini di perangkat ini. File yang dikirim
  manual ke channel tidak muncul, sama seperti CloudVault asli. Mengganti
  perangkat atau menghapus data lokal berarti indeks gallery mulai dari
  kosong, walaupun file di channel tetap ada.
- Bila izin galeri hanya terbatas (limited), upload otomatis hanya
  mencakup foto yang dipilih untuk app ini.
- Live Photo, foto hasil edit, dan aset RAW diupload sebagai file sumber
  utama dari Photos; komponen pendamping Live Photo tidak ikut.

## Install via SideStore

1. Salin `CloudVaultFork-unsigned.ipa` ke iPhone.
2. Buka SideStore, pilih IPA tersebut, lalu pasang dengan Apple ID kamu.
3. Buka app dan selesaikan setup bot dan channel di atas.
4. Ingat masa berlaku tanda tangan SideStore; segarkan sebelum kedaluwarsa
   agar app dan tugas background-nya tetap jalan.

## Build

Project memakai XcodeGen (`project.yml`). Di Mac:

```sh
xcodegen generate
open CloudVaultFork.xcodeproj
```

IPA unsigned yang disertakan dibangun lewat Run Cloud dengan SDK iphoneos,
konfigurasi Release, lalu `.app` hasil build dipaketkan sebagai
`Payload/CloudVaultFork.app` di dalam zip IPA.

## Versi 1.2.0

- Kartu Penyimpanan di Pengaturan: total file terbackup, total ukuran,
  rincian per kategori (Videos, Images, Audio, PDFs, Documents, Archives)
  dengan ikon berwarna, bar proporsi, jumlah dan ukuran per kategori, plus
  cache lokal dan antrean menunggu/gagal. Angka dihitung dari indeks nyata.
- Tab File, file manager ala Google Drive: semua item termasuk dokumen,
  audio, PDF, dan arsip. Folder virtual bisa dibuat, diganti nama, dan
  dihapus (isinya pindah ke Beranda, file tidak ikut terhapus), termasuk
  subfolder dengan breadcrumb. Tampilan daftar/grid, urut nama/tanggal/
  ukuran, cari, filter kategori dan Berbintang. Aksi per file: buka, unduh,
  bagikan, ganti nama, pindah folder, bintang, info, hapus. Tombol tambah
  untuk upload file, upload foto/video, dan buat folder, semua lewat
  chunking 19 MB yang sama.
- Keamanan: token bot di Keychain dengan aksesibilitas ThisDeviceOnly
  (tidak ikut backup/sinkron iCloud, token lama dinaikkan otomatis). Kunci
  app opsional dengan Face ID/Touch ID/kode sandi perangkat, layar privasi
  di app switcher. Token disanitasi dari semua pesan error. Indeks, folder,
  thumbnail, staging, dan unduhan memakai file protection lengkap.
  Peringatan bila channel terdeteksi publik. Caption Telegram hanya berisi
  nama file, tanggal, dan info bagian, tanpa lokasi GPS atau metadata
  sensitif. File yang isinya sama persis (sha256 sama) tidak diupload ulang.
- Ekspor dan impor indeks cadangan (JSON) di Pengaturan, dengan pilihan
  gabung atau ganti. Ekspor tidak berisi token bot, tetapi berisi ID pesan
  dan file Telegram, jadi simpan di tempat aman. Ini cara memindahkan
  daftar file ke perangkat lain karena Bot API tidak bisa membaca riwayat
  channel.

Catatan file protection lengkap: saat perangkat terkunci, indeks dan file
staging tidak bisa dibaca, jadi upload background yang jalan selagi terkunci
bisa tertunda sampai perangkat dibuka. Antrean tidak hilang dan indeks lama
tidak ditimpa indeks kosong.

## Ide berikutnya

Belum dipasang, butuh keputusan atau pertimbangan lebih lanjut:

- Enkripsi chunk end-to-end (AES-GCM) sebelum upload. Untung: isi file
  tidak terbaca siapa pun yang mengakses channel. Rugi: butuh keputusan
  soal kunci/password, dan kunci hilang berarti file tidak bisa dibuka lagi.
- Sinkron indeks antar perangkat lewat dokumen indeks di channel. Untung:
  ganti perangkat tanpa ekspor manual. Rugi: konflik versi antar perangkat
  harus ditangani, dan indeks ikut tersimpan di channel.
- Tong sampah dengan masa tenggang sebelum hapus permanen dari Telegram.
  Untung: hapus tidak sengaja bisa dibatalkan. Rugi: file yang dikira sudah
  terhapus masih ada di channel selama masa tenggang.
- Album pintar dan pencarian isi dokumen. Untung: menemukan file lebih
  cepat. Rugi: butuh indeks tambahan dan pemrosesan lokal yang berat.
- Tautan berbagi. Tidak bisa dibuat aman lewat channel privat Bot API,
  karena bot tidak bisa memberi akses terbatas per file ke orang lain.

## Versi 1.3.0

- Galeri dan File dipisahkan lewat field `origin`. Upload otomatis dan
  foto/video manual dari tab Upload masuk Galeri. Semua upload dari tab
  File, termasuk foto/video dan file ke folder mana pun, serta dokumen dari
  tab Upload, masuk File. Item lama dimigrasi: yang punya folder atau
  berasal dari Files dianggap File, selain itu Galeri. Galeri tidak lagi
  menampilkan upload-an folder, dan tab File tidak menampilkan isi Galeri.
  Kartu Penyimpanan tetap total keseluruhan dengan rincian Galeri vs File.
- Kartu status upload di tab Upload (ringkas juga di Galeri dan File saat
  ada antrean): judul dinamis, sisa item, ring progress berbasis byte
  terbackup terhadap total terbackup dan antrean aktif, statistik
  Terbackup, Folder, Dalam antrean, dan Gagal. Tombol Jeda, Berhenti, dan
  Lanjutkan. Jeda membatalkan potongan yang sedang terkirim tanpa menghapus
  progres potongan yang sudah sampai, dan tersimpan persisten sehingga
  antrean tidak jalan lagi setelah app dibuka ulang sampai Lanjutkan
  ditekan. Berhenti menghentikan sesi saat ini, item tetap di antrean.
- Per item di antrean dan menu file: Coba lagi untuk yang gagal (plus coba
  lagi semua yang gagal), Jeda dan Lanjutkan per item, dan Batal dengan
  konfirmasi. Batal menghapus item dari antrean dan pesan potongan yang
  sudah terkirim ke Telegram, file asli di perangkat tidak disentuh.
  Progress per item menampilkan bagian chunk saat ini, byte terkirim,
  kecepatan, dan perkiraan sisa waktu dari byte yang benar-benar terkirim.
- Batas rate bot Telegram: FAQ resmi Telegram menyarankan menghindari
  lebih dari sekitar 1 pesan per detik ke satu chat, 20 pesan per menit ke
  satu grup, dan sekitar 30 pesan per detik untuk pengiriman massal. Lewat
  dari itu Telegram membalas HTTP 429 dengan `retry_after`. Karena semua
  upload app ini adalah `sendDocument` ke channel yang sama, batas yang
  relevan adalah sekitar 1 pesan per detik ke channel itu. App memberi
  jeda minimum 1,1 detik antar awal pengiriman dan, bila tetap kena 429,
  menunggu selama `retry_after` sambil menampilkan hitung mundurnya, lalu
  mengirim potongan yang sama lagi tanpa menghitungnya sebagai kegagalan.
  Batas ukuran tetap 50 MB upload dan 20 MB unduh per dokumen, diakali
  chunk 19 MB.

## Versi 1.3.1

- Perbaikan pemilih file upload: SwiftUI `fileImporter` dengan `UTType.item`
  tidak andal untuk ekstensi yang tidak dikenal sistem seperti `.ipa`, file
  bisa dipilih dan tombol Buka aktif tetapi hasil pilihan tidak diteruskan
  ke app. Pemilih di tab File dan tab Upload kini memakai
  `UIDocumentPickerViewController` dengan `asCopy: true`, jadi iOS menyalin
  file terpilih ke container app sebelum dibaca. Ekstensi `.ipa`, `.dylib`,
  `.deb`, `.apk`, `.xapk`, `.aab`, `.shortcut`, `.tweak`, `.ipsw`, dan
  `.exe` dideklarasikan sebagai imported type yang conforms to
  `public.data` di Info.plist. File kosong atau gagal dibaca kini memberi
  pesan yang jelas, dan file besar tetap masuk antrean chunk seperti biasa.

## Versi 1.3.2

- Tanggal foto dan video kini mengikuti tanggal ambil dari metadata di
  semua jalur. Upload dari Files dan data manual membaca EXIF
  DateTimeOriginal (dengan OffsetTimeOriginal bila ada, cadangan
  DateTimeDigitized dan TIFF DateTime) untuk foto, serta tanggal pembuatan
  QuickTime/MP4 untuk video. Bila metadata tanggal tidak ada atau tidak
  masuk akal, tanggal upload yang dipakai. Tanggal ini dipakai untuk
  pengelompokan galeri dan file, panel info, dan caption upload baru.
  Item lama diperbarui saat metadata diekstrak susulan atau file diunduh,
  tanpa mengubah caption Telegram yang sudah terkirim. Panel info
  menampilkan tanggal unggah terpisah bila berbeda dari tanggal ambil.

## Versi 1.3.3

- Thumbnail video diperbaiki. Pembuatan thumbnail saat upload mencoba
  beberapa titik waktu video dengan toleransi longgar, bukan hanya 0,5
  detik. Saat ditampilkan, thumbnail dicari berurutan dari file lokal,
  poster Photo Library, thumbnail Telegram, lalu generate dari file lokal
  yang tersedia, dan hasil regenerasi disimpan ke indeks. Video lama yang
  sudah terbackup tanpa thumbnail ter-backfill otomatis saat selnya
  tampil, tanpa upload ulang. Cache gambar di memori mengurangi kedip
  saat scroll.
- Tombol kartu upload dan antrean dibuat compact dan konsisten: ikon dan
  teks eksplisit dengan jarak rapat, satu warna, padding vertikal 9pt,
  tinggi minimum 40pt. Ikon Jeda dan Berhenti kini selalu tampil dengan
  warna yang sama dengan teksnya di kartu Galeri, File, dan Upload.

## Versi 1.4.0

- Upload dioptimalkan. Sampai 3 transfer berjalan bersamaan, baik antar
  item maupun antar potongan file besar, dengan gerbang global yang tetap
  memberi jeda minimum 1,1 detik antar awal pengiriman ke channel agar
  tidak melanggar batas sekitar 1 pesan per detik per chat Telegram.
  Body multipart kini dibangun ke file sementara dan di-stream dari file,
  jadi potongan 19 MB tidak dimuat penuh ke memori. Semua transfer memakai
  satu sesi upload bersama yang dipakai ulang.
- Jeda, Berhenti, Batal per item, Coba lagi, dan retry otomatis tetap
  bekerja dengan paralelisme: jeda global membatalkan semua transfer
  berjalan tanpa menghapus progres potongan yang sudah sampai, batal per
  item hanya membatalkan transfer item itu. Angka kecepatan dan sisa
  waktu dihitung dari jendela bergerak byte yang benar-benar terkirim,
  tanpa waktu persiapan, pacing, dan tunggu batas Telegram.
- Kecepatan akhir tetap dibatasi jaringan dan server Bot API Telegram.
  Transfer paralel membantu bila batasnya per koneksi, tetapi tidak
  menjamin angka kecepatan tertentu.

## Versi 1.5.0

- Sistem transfer dirapikan jadi satu model terpusat di
  `Sources/Transfers.swift`. Setiap item punya status transfer dengan
  arah (upload atau download), fase yang jelas (menunggu, menyiapkan,
  mengunduh dari iCloud, mengupload, mengunduh dari Telegram,
  menggabungkan, memverifikasi, dijeda, menunggu batas Telegram,
  gagal, selesai, dibatalkan), progress, byte yang sudah berpindah,
  kecepatan, perkiraan sisa waktu, dan aksi yang tersedia pada fase
  itu. Galeri, File, viewer, dan tab Transfer membaca status yang sama,
  tidak ada lagi teks progress ad-hoc yang tersebar.
- Tab Upload menjadi tab Transfer: kartu ringkasan, bagian Sedang
  berjalan, Antrean, dan Gagal (masing-masing dengan empty state),
  lalu upload manual dan pengaturan upload otomatis. Baris upload dan
  download memakai tampilan yang sama: thumbnail, nama, fase, progress,
  byte, kecepatan, sisa waktu, dan tombol jeda, lanjutkan, batal, atau
  coba lagi sesuai fase.
- Download kini antrean terstruktur seperti upload. Maksimal 3 potongan
  berjalan bersamaan, baik antar item maupun antar potongan, dengan
  progress byte nyata dari delegate unduhan, kecepatan, dan sisa waktu.
  Fase menggabungkan potongan dan memverifikasi ukuran plus sha256
  ditampilkan. Potongan yang sudah selesai disimpan di cache potongan,
  jadi batal lalu coba lagi, atau unduhan gagal, melanjutkan potongan
  sisanya saja. Unduhan item yang sama dari viewer, File, simpan, dan
  bagikan berbagi satu tugas yang sama, tidak dobel. Item lama satu
  dokumen di atas 20 MB tetap menampilkan pesan jujur soal batas Bot
  API. Cache potongan ikut terhitung di kartu Penyimpanan dan ikut
  terhapus saat cache dibersihkan.
- Fase iCloud kini eksplisit. Saat ekspor file asli dari Photos memicu
  unduhan iCloud, status item berbunyi "Mengunduh dari iCloud" dengan
  persen, tampil di baris tab Transfer, kartu ringkasan, dan badge
  kecil di sel Galeri dan File. Viewer foto yang memuat aset dari
  iCloud menampilkan indikator yang sama dengan persen, bukan spinner
  kosong. Bila aset sudah lokal dan ekspor berjalan cepat, fase ini
  tidak berkedip: hanya tampil bila sistem melaporkan kemajuan unduhan
  iCloud atau ekspor berjalan cukup lama. Jeda dan batal juga
  menghentikan permintaan unduhan iCloud yang sedang berjalan.
- Perilaku upload sebelumnya dipertahankan: paralel 3, jeda minimum
  1,1 detik antar awal pengiriman, chunk 19 MB, penanganan 429
  `retry_after`, jeda global dan per item, berhenti, batal, coba lagi,
  dedupe, dan pemisahan Galeri dan File. Indeks lama tetap terbaca;
  status transfer adalah status runtime dan tidak mengubah format
  indeks.

## Versi 1.5.1

- Upload tidak lagi stuck di 100 persen. Penyebabnya: setelah semua
  byte terkirim, app menunggu respons Telegram dengan timeout request
  3600 detik dan tanpa watchdog, jadi respons yang hilang membuat
  status Mengupload menggantung tanpa batas, lengkap dengan angka
  kecepatan basi yang tidak pernah turun. Sekarang ada watchdog
  kemacetan di upload dan download: byte berhenti bergerak 45 detik,
  atau byte sudah 100 persen tetapi respons tidak datang dalam 30
  detik, tugas dibatalkan dan potongan itu dicoba lagi otomatis
  dengan backoff, maksimal 3 kali, lalu ditandai gagal dengan pesan
  jelas dan tombol coba lagi. Timeout sesi diturunkan ke nilai yang
  masuk akal untuk potongan 19 MB. Risiko jujurnya: bila server
  sebenarnya sudah menerima file tetapi responsnya hilang, percobaan
  ulang bisa menghasilkan pesan duplikat di channel. Itu dipilih
  daripada stuck selamanya, dan duplikatnya terlihat serta bisa
  dihapus manual di channel.
- Fase baru "Menunggu Telegram" tampil saat semua byte sudah terkirim
  dan app menunggu respons, tanpa angka kecepatan. Kecepatan kini
  dihitung terhadap waktu sekarang dan hilang sendiri bila tidak ada
  byte bergerak lebih dari 4 detik.
- Ekspor dari iCloud diberi watchdog: tidak ada data atau kemajuan
  selama 120 detik berarti macet dan dilaporkan gagal dengan pesan
  jelas, bukan menggantung. Pembatalan ekspor juga tidak lagi bisa
  menggantung bila completion handler Photos tidak dipanggil.
- Slot gerbang paralel diperiksa: jalur sukses yang gagal di
  pemeriksaan akhir sebelumnya bisa melepas slot yang sama dua kali.
  Sekarang setiap jalur selesai, gagal, batal, jeda, dan 429 melepas
  slotnya tepat sekali.
- UI Transfer jauh lebih minimalis. Kartu ringkasan jadi satu baris
  dengan cincin kecil, status singkat, tombol jeda atau lanjutkan
  ikon saja, dan menu untuk Berhenti serta coba lagi yang gagal.
  Statistik besar dan teks penjelasan progress dibuang. Bagian yang
  kosong tidak ditampilkan sama sekali. Baris transfer ringkas:
  thumbnail kecil, nama, fase dan persen, progress tipis, ukuran dan
  kecepatan, aksi sebagai tombol ikon 40pt di kanan. Label redundan
  yang membuat fase terpotong dibuang. Upload manual dan otomatis
  jadi baris daftar ringkas. Judul layar ringkas dan padding bawah
  cukup, jadi konten tidak tertutup navigation bar atau tab bar.
  Kartu ringkas di Galeri dan File memakai tampilan satu baris yang
  sama.

## Versi 1.6.1

- Hapus Antrean dalam jumlah besar kini batch: semua item target
  dihapus dari indeks dalam satu operasi dan indeks disimpan sekali,
  bukan per item. Sebelumnya tiap item menulis ulang seluruh indeks
  JSON dan memicu render ulang, jadi menghapus ribuan item membuat
  app membeku. Pembersihan file lokal dan pesan channel yang sudah
  terkirim berjalan di latar belakang dengan konkurensi terbatas;
  item antrean tanpa potongan terkirim tidak memanggil jaringan.
  Selama penghapusan kartu Transfer menampilkan "Menghapus antrean..."
  dan app tetap responsif.
- Statistik antrean dihitung sekali tiap indeks berubah, baris
  Transfer dibatasi 50 per bagian plus ringkasan "+N lainnya", dan
  seed status transfer saat app dibuka serta penambahan massal dari
  pemindaian galeri diterbitkan sebagai satu batch.

## Versi 1.6.0

- Pacing upload kini adaptif. Saat Telegram membalas 429, interval
  antar awal pengiriman naik bertahap dari 1,1 detik sampai maksimal
  3 detik, lalu turun perlahan setelah pengiriman sukses beruntun.
  Percobaan ulang setelah `retry_after` diberi jitter acak sampai
  3 detik dan tetap melewati gerbang pacing global, jadi tiga
  transfer yang kena batas bersamaan tidak berangkat lagi pada
  detik yang sama. Labelnya singkat: "Coba lagi 23 dtk".
- Progress saat kena 429 kini jujur. Sebelumnya laporan byte
  terakhir yang tertahan throttle publikasi membuat angka byte basi
  sementara fraksi sudah 100 persen, jadi bar terlihat penuh padahal
  baru sebagian kecil terkirim. Sekarang byte dan fraksi selalu
  diperbarui, dan byte potongan yang ditolak 429 dinolkan sebelum
  pengiriman ulang, jadi bar mencerminkan byte yang benar-benar
  tercatat.
- Teks persen di baris transfer diberi lebar tetap dan satu baris,
  tidak lagi membungkus vertikal satu karakter per baris.
- Multi bot. Di Pengaturan, bot tambahan bisa ditambahkan dengan
  tokennya, divalidasi ke Telegram dan harus jadi admin channel yang
  sama. Upload dirotasi antar bot yang sehat dengan pacing per bot,
  jadi batas rate per bot tidak cepat tercapai. Bot yang kena 429
  diistirahatkan selama `retry_after`, bot lain tetap jalan. Tiap
  potongan mencatat bot pemiliknya; unduh dan hapus pesan memakai bot
  pemilik itu. Menghapus bot yang masih memiliki file terbackup
  memberi peringatan jumlah file terdampak, dan file yang bot
  pemiliknya sudah dihapus menampilkan pesan jelas, bukan gagal
  diam-diam. Semua token di Keychain perangkat ini, ekspor indeks
  tetap tanpa token.
- Hapus Antrean di menu kartu Transfer: membatalkan semua item yang
  menunggu, berjalan, dijeda, dan gagal, atau hanya yang gagal.
  Item berjalan dihentikan dulu dengan aman, potongan yang sudah
  terkirim ikut dihapus dari channel, item terbackup dan file asli
  tidak disentuh. Item yang dihapus tidak langsung diantrekan ulang
  pada sesi yang sama; bila upload otomatis masih aktif, item yang
  belum terbackup bisa masuk lagi pada sesi berikutnya.

## Versi 1.7.0

- Share Extension: CloudVault Fork kini muncul di share sheet iOS
  untuk foto, video, dan file, sampai 50 lampiran sekaligus. Pilih
  tujuan Galeri atau File; untuk File bisa memilih folder yang
  terakhir diketahui app utama, bawaan Beranda. Galeri hanya aktif
  bila semua lampiran foto atau video.
- Extension tidak mengupload langsung dan tidak memegang token bot.
  Ia menyalin lampiran ke kotak masuk container App Group
  `group.com.adit.cloudvaultfork` beserta pilihan tujuan, lalu app
  utama mengimpornya ke antrean upload yang sama saat dibuka,
  kembali ke foreground, atau background task berjalan. Upload
  memakai chunk 19 MB, multi bot, pacing, dan watchdog yang sama.
  Jadi setelah berbagi, upload bisa mulai saat app berikutnya dibuka
  atau saat iOS menjalankan background task; iOS tidak menjamin
  waktunya.
- Indeks, thumbnail, dan token tetap di container app utama seperti
  sebelumnya; container bersama hanya berisi kotak masuk berbagi dan
  snapshot daftar folder.
- Catatan SideStore: Share Extension dan App Group adalah entitlement
  yang harus ikut tertandatangani. Bila penandatanganan ulang
  mencabut App Group atau extension tidak ikut terpasang, berbagi
  menampilkan pesan bahwa fitur belum bisa dipakai di perangkat itu,
  dan app utama tetap jalan normal. Bila itu terjadi, pasang ulang
  IPA versi ini dan periksa apakah CloudVault Fork muncul di share
  sheet.

## Versi 1.8.0

- Centang hijau pada foto dan video yang sudah terbackup dihapus.
  Sel yang sudah terbackup tampil bersih; status menunggu, gagal,
  dijeda, persen transfer, badge durasi, dan badge iCloud tetap ada.
  Label status selesai di daftar File juga tidak ditampilkan lagi.
- Live Photo dari Photo Library kini didukung penuh, baik upload
  otomatis maupun manual. Foto still dan video pasangannya diekspor
  (termasuk unduhan iCloud bila belum lokal) dan diupload sebagai
  dokumen Telegram terpisah dalam satu item galeri, dengan chunk
  19 MB, multi bot, pacing, dan watchdog yang sama. Selnya ber-badge
  LIVE, ukuran item adalah total kedua komponen, dan panel info
  menyebut Live Photo.
- Viewer memutar Live Photo dengan tombol Putar Live Photo atau
  tahan pada foto. Bila komponen belum terunduh, keduanya diunduh
  lewat antrean download terstruktur. Simpan ke Photos mengembalikan
  Live Photo utuh bila memungkinkan; bila gagal, foto stillnya yang
  disimpan dan app memberi tahu. Bagikan membagikan kedua file.
  Hapus item, batal upload, dan Hapus Antrean membersihkan pesan
  kedua komponen memakai bot pemiliknya.
- Batas: pasangan file still dan MOV yang diimpor dari Files atau
  share sheet tidak dideteksi sebagai Live Photo, hanya jalur Photo
  Library. Live Photo yang sudah terbackup sebelum versi ini hanya
  menyimpan foto stillnya; hapus lalu upload ulang bila video
  pasangannya juga ingin dicadangkan.

## Versi 1.8.1

- Menghapus item yang pesannya di channel sudah lebih dari 48 jam tidak
  lagi gagal dengan alert mentah "message can't be deleted". Bot API
  memang tidak bisa menghapus pesan seusia itu, dan tidak ada cara
  bypass lewat Bot API. Dialog hapus menyebutnya sebelum konfirmasi,
  item tetap terhapus dari daftar app, thumbnail, dan cache, dan
  potongan lain yang masih bisa dihapus tetap dicoba. Pesan singkat
  yang tampil: dihapus dari app, beberapa pesan di channel tidak bisa
  dihapus bot karena sudah lebih dari 48 jam.
- Hapus Antrean batch memperlakukan error usia pesan yang sama sebagai
  selesai secara lokal, bukan kegagalan batch, dan item tidak kembali
  ke antrean. Panel info menyebut batas 48 jam sekali, singkat.

## Versi 1.8.2

- Header tempat di viewer, seperti Apple Photos. Pil di atas tengah
  menampilkan nama tempat singkat dari metadata GPS (paling banyak dua
  bagian, misal daerah dan kecamatan atau kabupaten) dan di bawahnya
  tanggal dan jam foto. Bila tidak ada GPS atau nama tempat belum
  diketahui, pil hanya menampilkan tanggal dan jam, tanpa pil kosong.
  Pil memakai latar gelap tembus pandang agar terbaca di atas foto
  terang maupun gelap, berada di tengah sehingga tidak menutupi tombol
  tutup, dan tampil atau sembunyi bersama kontrol viewer saat media
  diketuk. Nama tempat yang belum ada dan ada GPS-nya dicari lewat
  reverse geocode sekali saat foto dibuka, lalu disimpan ke metadata
  agar tidak diulang tiap buka, termasuk bila hasilnya kosong.
- Peta layar penuh dari panel Info. Menekan peta kecil di panel Info
  membuka peta layar penuh yang berpusat di lokasi foto itu. Semua
  item Galeri dan File yang punya GPS, paling banyak 300 terdekat lalu
  terbaru, tampil sebagai pin thumbnail dari thumbnail yang sudah ada,
  tanpa mengunduh file asli. Item berdekatan dikelompokkan menjadi
  klaster thumbnail dengan angka jumlah; mengetuk klaster memperbesar
  peta ke area klaster dan menampilkan strip foto klaster untuk
  dipilih. Mengetuk pin atau foto di strip membuka foto itu di viewer.
  Ada tombol tutup, tombol Sembunyikan atau Tampilkan Foto Di Sekitar,
  dan tombol ganti jenis peta standar atau satelit. Item tanpa GPS
  tidak tampil di peta dan tidak membuat peta gagal.

## Versi 1.8.3

- Viewer disamakan dengan referensi Apple Photos. Bar atas: tombol
  kembali lingkaran di kiri, pil tengah berisi nama tempat singkat dan
  di bawahnya tanggal relatif (Hari ini, Kemarin, atau tanggal singkat)
  plus jam, dan tombol menu titik tiga lingkaran di kanan yang membuka
  menu aksi lengkap (Unduh asli, Simpan, Bagikan, Bintang, Info,
  Tampilkan di Peta, Hapus). Bila tidak ada nama tempat, pil
  menampilkan tanggal relatif dan jam, dengan nama file kecil di
  bawahnya.
- Pil LIVE di kiri bawah bar atas, hanya untuk Live Photo: mengetuknya
  memutar Live Photo, panah bawahnya membuka menu Putar Live Photo dan
  Tampilkan foto still saja. Video tetap memakai kontrol putarnya
  sendiri dan pil LIVE tidak tampil untuk foto biasa.
- Pil kanan bawah bar atas menampilkan atau menyembunyikan strip film
  thumbnail horizontal di atas toolbar bawah. Thumbnail item aktif
  diberi bingkai aksen, mengetuk thumbnail berpindah ke foto itu, dan
  strip ikut tampil atau sembunyi bersama semua kontrol saat media
  diketuk.
- Toolbar bawah: tombol Bagikan lingkaran di kiri, pil tengah berisi
  Bintang, Info, dan menu cepat (Tampilkan di Peta, Unduh asli,
  Simpan), serta tombol Hapus lingkaran di kanan dengan konfirmasi dan
  aturan hapus 48 jam yang sama. Semua kontrol berlatar gelap
  tembus pandang agar terbaca di atas foto terang maupun gelap.

## Versi 1.8.6

- Viewer video kini memakai AVPlayerLayer polos, tanpa chrome bawaan
  AVPlayerViewController yang menumpuk bar atas dan toolbar. Satu
  lapis kontrol kustom: tombol putar dan lompat 10 detik di tengah,
  scrubber dengan waktu di atas toolbar bawah, dan bar atas serta
  toolbar bawah (Bagikan, Bintang, Info, Hapus) yang tampil bersamaan
  saat kontrol ditampilkan. Ketuk video menyembunyikan semua kontrol.
- Grid galeri bisa dikustom dan compact: jumlah kolom 2 sampai 6
  (tetap bisa pinch), jarak antar foto 1, 2, atau 4 pt, dan tata letak
  Mosaik yang membuat foto landscape selebar 2 kolom dan foto
  portrait tinggi setinggi 2 baris. Pilihan tersimpan di Pengaturan
  dan di menu grid galeri, pengelompokan tanggal tetap, kualitas
  thumbnail tidak diturunkan.
- Opsi baru di Pengaturan, default mati: "Upload foto burst/menumpuk".
  Saat aktif, foto burst Photo Library tampil sebagai satu tumpukan
  dengan badge jumlah; mengetuknya membuka isi tumpukan. Upload tetap
  mengirim tiap foto terpisah dengan urutan terjaga, item yang sudah
  terbackup tidak berubah, dan opsi tidak berlaku untuk foto dari
  Files atau share sheet tanpa penanda burst.

## Versi 1.8.5

- Klaster peta layar penuh kini berbasis jarak geografis 100 meter,
  bukan span layar: foto yang berjarak lebih dari 100 meter tetap
  tampil sebagai pin atau klaster terpisah saat zoom out, dan klaster
  100 meter dipecah menjadi pin individual saat zoom cukup dekat.
- Peta lebih cepat: hanya wilayah yang terlihat yang dihitung
  ulang setelah kamera berhenti, thumbnail pin dimuat malas secara
  asinkron dalam ukuran 96 px dari file lokal yang sudah ada, dan
  pemuatan pin yang keluar dari layar dibatalkan.
- Susunan tombol, peta standar atau satelit, dan strip foto klaster
  tetap seperti sebelumnya.

## Versi 1.8.4

- Strip film di viewer dihapus total, termasuk pil tumpukan fotonya,
  agar geser antar foto dan video tidak lagi memuat puluhan thumbnail
  strip di setiap halaman. Susunan tombol viewer 1.8.3 lainnya tetap.
- Geser lebih ringan: metadata berat dan reverse geocode ditunda
  350 ms sampai halaman berhenti, jadi geser cepat membatalkannya;
  halaman yang jauh dari halaman aktif tidak memuat gambar penuh
  sampai menjadi tetangga; gambar didecode di luar main thread.
  Kualitas gambar tidak diturunkan.
- Bar viewer menjadi liquid glass: bar atas, pil LIVE, dan toolbar
  bawah memakai glassEffect di iOS 26, dengan fallback material tipis
  bergelap tembus pandang di iOS 17 sampai 25 agar tetap terbaca.

## Versi 1.8.7

- Grid Mosaik kini memakai tata letak Hero ala Google Photos: satu hero
  per blok (kira-kira satu per 8 sampai 10 item), dipilih dari komposisi
  bukan acak, yaitu video portrait diutamakan lalu foto portrait dengan
  rasio tinggi minimal 1,2 dari metadata. Hero menempati 2 kolom x 2
  baris, atau 2x3 bila rasionya di atas 1,8. Tangkapan layar, tumpukan
  burst, item landscape, dan item tanpa dimensi tetap sel kotak 1x1.
  Packing greedy dengan backfill menjaga grid selalu rapat tanpa sel
  kosong, urutan tanggal dan header tanggal tidak berubah, dan pilihan
  Kotak, jumlah kolom, serta jarak tetap tersimpan seperti sebelumnya.

## iOS 1.8.9 (24)

- Perpustakaan memakai grid persegi 5 kolom dengan jarak 1 pt pada instalasi baru. Pilihan tersimpan tetap dipakai. Gunakan menu di sebelah Pilih untuk mengganti tata letak atau membuka File, Transfer, dan Pengaturan.
- Koleksi menampilkan memori per hari, favorit, 100 item terbaru, peta, album dan Baru Dihapus. Ketuk kartu untuk melihat isinya. Pencarian mencakup nama, perangkat, tempat, format dan kategori.
- Ketuk Pilih lalu tandai unggahan selesai. Pindahkan menyembunyikan item dari galeri, peta dan File. Penghapusan unggahan yang belum selesai tetap merupakan pembatalan langsung.
- Koleksi → Baru Dihapus menyediakan pilihan satu atau banyak item, pemulihan dan hapus permanen. Setelah 30 hari, entri dan cache lokal dibersihkan saat aplikasi dibuka atau aktif lagi. Tindakan ini tidak menghapus foto di perangkat atau pesan Telegram. Hapus Permanen juga meminta bot menghapus pesan, yang bisa gagal untuk pesan lama. Versi indeks terdahulu tetap dapat memuat referensi lama. Status sampah hanya dikenali oleh iOS 1.8.9 atau lebih baru.
- Validasi perangkat: uji pemulihan setelah buka ulang, Live Photo, berkas di folder, scrolling, pinch, mode Mosaik dan navigasi kembali dari Transfer. Pengujian otomatis memeriksa batas retensi dan penempatan 5.000 sel pada 2–6 kolom.

## iOS 1.8.10 (25)

- Galeri, Koleksi, File, Transfer dan Cari memakai bilah tab sistem yang sama. Pengaturan tersedia dari profil Koleksi, menu galeri atau File dan ikon roda gigi Transfer. Saat memilih foto, bilah tindakan sementara menggantikan tab.
- Di iOS 26, judul Perpustakaan dan Koleksi memakai tepi gulir lembut. Versi sebelumnya memakai material bergradasi. Di iOS 18 ke atas, gulir Perpustakaan untuk melihat rentang tanggal foto yang tampak.
- Animasi zoom dari sel foto, umpan balik pilihan, perpindahan album dengan tombol kembali dan pengelompokan pin peta yang saling menutupi. Opsi Kurangi Gerakan menonaktifkan animasi tambahan.
- Pengujian navigasi berjalan di simulator iPhone dengan data contoh dalam memori, tanpa token Telegram. Data contoh hanya dikompilasi untuk simulator Debug.

## iOS 1.8.11 (26)

Kunci pemulihan terpisah kini opsional untuk cadangan indeks baru. Mode otomatis
memerlukan token bot utama dan channel yang sama. Simpan salinan kunci sebelum
mengganti token. Cadangan manual dan versi lama tetap memerlukan kunci asli.
Lihat [panduan pemulihan](IOS_BACKUP.md) untuk beralih mode.
