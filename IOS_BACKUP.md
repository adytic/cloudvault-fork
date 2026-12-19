# Cadangan indeks iOS dan IPA unsigned

## Pulihkan tanpa mengetik kunci di iOS 1.16.0

Buka **Pengaturan → Pulihkan indeks → Pulihkan dari channel**. CloudVault
memeriksa hingga tujuh dokumen dari sematan dan riwayat unggahan yang tercatat
sejak versi ini untuk bot utama dan channel aktif. Aplikasi mencoba pesan
terbaru dahulu dan berhenti pada indeks valid pertama yang tidak kosong.
Unduhan dapat mencapai 20 MB per versi. Setelah instal ulang, riwayat lokal
bisa hilang. Telegram hanya memberikan sematan terbaru lewat getChat.

Koneksi bot utama dan tambahan dicoba otomatis. Bila diperlukan, verifikasi
iPhone satu kali agar aplikasi bisa menggunakan kunci CloudVault di Keychain.
Cadangan terenkripsi tetap memerlukan kunci yang cocok. Jika sudah tidak
tersedia, gunakan versi lain atau ekspor JSON tepercaya di **Pilih berkas
cadangan**. Pilih beberapa berkas sekaligus untuk melihat versi terbaca
dengan tanggal ekspor terbaru. Pastikan nama, tanggal dan jumlah item sesuai
sebelum mengonfirmasi. Untuk membuka versi lain, pilih berkas itu saja.

Ketika token diperbarui untuk bot dan channel yang sama, kunci otomatis lama
disimpan di Keychain iPhone sebelum kunci aktif diganti. Jika penyimpanan gagal,
pencadangan ditunda. Cadangan lama tetap menggunakan kunci aslinya. Perangkat
lain tidak menerima riwayat kunci ini. Jangan nonaktifkan cadangan atau
putuskan koneksi saat masih memerlukan kunci lokal.

## Paket thumbnail di versi 1.13.0

- **Sertakan thumbnail** aktif secara bawaan untuk cadangan indeks terenkripsi.
  Paket pertama berisi JPEG lokal dari foto dan video yang sudah selesai
  diunggah dan tidak berada di Baru Dihapus. Agar koleksi lama ikut lengkap,
  jalankan **Pengaturan → Penyimpanan lokal → Kelola penyimpanan → Pulihkan
  thumbnail yang hilang** lewat Wi-Fi sebelum memilih **Cadangkan sekarang**.
  Pencadangan paket tidak mengunduh media asli.
- Setiap paket memuat hingga 400 gambar atau 12 MB data JPEG, dikirim sebagai
  dokumen `.cvthumb` oleh bot pembuat indeks. CloudVault memakai AES-GCM dengan
  kunci turunan terpisah untuk paket dan katalog lokal per bot, channel, dan
  kunci indeks. Rujukan dan sidik gambar SHA-256 ada di dalam `.cvbackup`.
  Perubahan nama atau folder tidak memicu unggahan ulang JPEG yang sama.
  Perubahan bot, channel, atau kunci memerlukan paket baru.
- Jangan hapus pesan `#CloudVaultThumbs` yang masih digunakan. Rotasi tujuh
  versi hanya menghapus pesan indeks. Paket lama dapat memuat pratinjau
  yang sudah dihapus dari galeri dan tetap tersimpan terenkripsi di channel.
  Mematikan opsi ini tidak menghapus paket terdahulu.
- Sematkan pesan `#CloudVaultIndex` seperti biasa. Saat pratinjau, periksa jumlah
  gambar dan ukuran paket. **Pulihkan thumbnail** aktif otomatis di Wi-Fi.
  Bila dimatikan, indeks tetap dapat dipulihkan. Aktifkan kembali saat mengimpor
  ulang untuk melengkapi thumbnail yang kosong. Berkas indeks lama dan JSON
  tetap memakai alur lama.
- Paket diunduh melalui bot pembuat indeks, termasuk ketika bot itu kini bot
  tambahan. Gambar disiapkan sementara dan diverifikasi sebelum disimpan.
  Paket yang gagal tidak menghalangi impor indeks. Galeri masih bisa mengambil
  thumbnail yang kosong seperti biasa. Jika rujukan membuat indeks melampaui
  batas pemulihan channel atau ukuran unggahan, CloudVault dapat menyimpan
  indeks tanpa paket dan menampilkan pemberitahuan.

## Pilih metode pemulihan

Buka Pengaturan → Cadangan indeks terenkripsi. Cadangan baru selalu memakai
AES-GCM. Pilihan ini berlaku untuk indeks, bukan isi foto atau video di Telegram.

- **Otomatis** (bawaan untuk aktivasi baru). Biarkan **Gunakan kunci terpisah**
  mati dan ketuk **Aktifkan cadangan otomatis**. Kunci diturunkan dari token
  bot utama, ID numerik bot dan ID numerik channel dengan HKDF-SHA256. Gunakan
  token yang sama saat pindah perangkat. Pemegang token yang mengetahui ID
  channel dan memiliki berkas juga dapat membukanya. Jangan bagikan token.
- **Kunci terpisah**. Nyalakan opsi tersebut, buat dan salin kunci acak 256 bit,
  simpan di pengelola kata sandi, lalu centang konfirmasi. Token saja tidak
  dapat membuka indeks ini. Tidak ada cara memulihkan cadangan manual jika
  kunci aslinya hilang dan salinan di perangkat tidak tersedia.

Pengguna lama tetap memakai metode sebelumnya. Untuk berganti metode, gunakan
**Salin kunci pemulihan** saat backup masih aktif, simpan salinannya, nonaktifkan
backup dan aktifkan ulang dengan pilihan baru. Pastikan tanggal cadangan baru
sudah muncul. Berkas lama tidak diubah atau dienkripsi ulang.

### Sebelum mengganti token atau melepas perangkat

Setelah pencadangan pertama, ketuk **Salin kunci pemulihan**. Verifikasi diri
dengan Face ID, Touch ID atau kode sandi. Kunci disalin ke papan klip perangkat
selama dua menit. Simpan di luar Telegram. Jika token diganti, gunakan salinan
kunci untuk cadangan otomatis lama dan token baru dari bot utama yang sama untuk
menyambung. Jangan mengandalkan Keychain lokal setelah instalasi ulang.


Bot utama mengirim dokumen AES-GCM dengan tag #CloudVaultIndex ke channel
yang terhubung. Saat aplikasi berjalan, perubahan indeks atau folder diperiksa
setelah 30 detik dan kegagalan dicoba lagi setelah 5 menit. Pengaturan Wi-Fi
berlaku. iOS dapat menangguhkan aplikasi. Buka lagi aplikasi dan periksa waktu
terakhir sebelum menghapus aplikasi atau pindah perangkat. Gunakan Cadangkan
sekarang untuk memaksa unggahan. Batas berkas terenkripsi 48 MB.

Hanya item selesai dan folder yang masuk cadangan. Media Telegram, ekspor JSON
manual, dan indeks lokal tidak ikut dienkripsi oleh fitur ini. Token, file lokal,
dan antrean yang belum selesai tidak dipindahkan. Simpan akses ke bot utama
dan bot tambahan secara terpisah. Aplikasi melacak tujuh pesan terbaru per
aktivasi. Pesan lama bisa tetap ada karena batas waktu/izin Telegram. Menonaktifkan
fitur atau memutus koneksi menghapus kunci lokal dan riwayat rotasi.

## Pemulihan langsung dari channel (1.12.0)

1. Hubungkan kembali bot utama dan channel lama. Biarkan upload otomatis mati sampai indeks pulih.
2. Buka **Pengaturan → Pulihkan indeks → Pulihkan dari channel**. CloudVault memakai
   dokumen .cvbackup pada pesan sematan terbaru yang dilaporkan Telegram lewat getChat.
   Bot tidak memindai seluruh riwayat. Untuk cadangan lama, cari #CloudVaultIndex
   di Telegram dan sematkan pesan cadangan terbaru terlebih dahulu.
3. Periksa tanggal, jumlah item, dan folder. Untuk kunci manual atau token yang
   sudah diganti, gunakan salinan kunci lama dan pilih **Periksa kunci terpisah**.
4. Pilih **Pulihkan indeks** atau **Gabungkan tanpa menimpa**. Tambahkan kembali
   bot tambahan yang memiliki bagian media. Foto dan video dimuat sesuai kebutuhan.

Untuk cadangan berikutnya, aktifkan **Sematkan cadangan terbaru** pada pengaturan
cadangan indeks. Opsi ini awalnya mati. Bot memerlukan izin **Edit Pesan** di channel.
Jika cadangan sudah aktif, gunakan **Cadangkan sekarang**. Aplikasi melepas sematan
sebelumnya yang dicatatnya sendiri setelah sematan baru berhasil. Kegagalan menyematkan
tidak membatalkan unggahan. Indeks kosong tidak diunggah.

Telegram mengembalikan sematan dengan tanggal pengiriman paling baru, sehingga pesan
lain yang lebih baru bisa menutupi cadangan lama. Untuk kasus ini, dokumen di atas
20 MB, atau ekspor JSON, gunakan jalur File di bawah. Jangan unggah JSON tanpa
enkripsi ke channel untuk mencoba pemulihan otomatis.

### Bot utama berubah setelah reset (1.12.2)

Gunakan **Pulihkan dari channel**. Aplikasi juga mencoba kunci otomatis
dari bot tambahan yang sudah terhubung. Jika perlu, pilih **Coba kunci di
iPhone ini**. Jangan putuskan koneksi karena kunci lokal bisa terhapus.

Jika channel cocok dan bot pembuat cadangan belum terhubung, cocokkan
**ID bot asal** dengan bot yang kamu kelola. Masukkan token bot itu hanya
di kolom **Token bot asal** dalam aplikasi lalu pilih **Tambahkan bot asal
dan periksa**. Bot harus menjadi admin channel yang sama. Penambahan ini
menyimpan bot di Keychain dan mengikutsertakannya dalam rotasi unggahan,
tanpa mengganti bot utama. Periksa pratinjau lalu konfirmasikan pemulihan.

CloudVault memeriksa ulang identitas bot dan channel sebelum menulis indeks.
Jika ID channel berbeda, impor dihentikan. ID pemilik file Telegram tetap
mengacu ke bot asal, termasuk bagian video dan pasangan Live Photo. Untuk
media milik bot lain, tambahkan kembali bot tersebut lewat Pengaturan.

### Jika cadangan gagal dibuka (1.12.1)

Jangan hapus aplikasi atau cadangan lama. Periksa ID bot utama dan channel.
Pilih **Coba kunci di iPhone ini** dan verifikasi identitas untuk mencoba kunci
CloudVault yang masih bisa diakses di Keychain. Aplikasi tidak menyimpan kunci
baru saat memeriksa, dan memverifikasi bot pembuat cadangan serta channel asal sebelum pratinjau.
Jika pemutusan koneksi menghapus kunci atau akses Keychain berubah, kunci lama
mungkin tidak tersedia.

Jika pesan **Kunci cocok** muncul, catat nama kolom yang tidak terbaca.
Jangan bagikan isi indeks, token atau kunci. Untuk mencoba versi lain, lepaskan
sematan cadangan terbaru tanpa menghapus pesannya, sematkan versi sebelumnya,
lalu pilih **Pulihkan dari channel** lagi. Periksa nama berkas dan tanggalnya.

## Pemulihan di iPhone baru melalui File

1. Di channel Telegram yang sama cari #CloudVaultIndex, pilih versi sesuai
   tanggal dan simpan .cvbackup ke File. Unduh melalui aplikasi Telegram.
2. Hubungkan bot utama dan channel yang sama. Tambahkan kembali bot tambahan
   pemilik potongan. Jangan aktifkan unggah otomatis dahulu.
3. Buka **Pengaturan → Pulihkan indeks → Pilih berkas cadangan**. Pilih
   ekspor JSON atau .cvbackup dari File. Jika penyedia berkas tidak memberi
   akses, unduh berkas dan salin ke Di iPhone Saya terlebih dahulu.
4. Periksa jumlah item, tanggal, dan folder. Untuk .cvbackup, CloudVault
   memeriksa bot dan channel asli. Jika memakai kunci manual, versi 1.8.10
   atau sebelumnya, atau token yang diganti, pilih **Gunakan kunci terpisah**
   dan masukkan kunci lama. Ketuk **Periksa kunci terpisah**. Pilih **Pulihkan indeks**
   atau **Gabungkan tanpa menimpa**. JSON juga menawarkan penggantian setelah
   konfirmasi. Unggahan lama yang tertunda dijeda setelah impor.
5. Periksa jumlah item dan coba unduh contoh foto, video, serta Live Photo.
   Setelah selesai, aktifkan kembali pencadangan bila diperlukan.

## GitHub Actions

Workflow iOS unsigned IPA membangun aplikasi dan Share Extension dengan
XcodeGen pada macOS. Tidak perlu sertifikat atau token Telegram. Push perubahan
iOS di cabang yang terdaftar pada workflow menghasilkan artefak. Setelah workflow
ada di cabang utama, pilih Actions → iOS unsigned IPA → Run workflow untuk
build manual. Ekstrak artefak untuk mendapatkan IPA dan SHA256SUMS.txt.

Untuk rilis, buat dan push tag baru berawalan ios-v pada commit yang sudah
diuji, misalnya git tag ios-v1.8.7-1 lalu git push origin ios-v1.8.7-1.
Workflow membuat Release publik beserta IPA dan checksum setelah build lulus.
Jangan buat Release dengan tag tersebut lebih dahulu. IPA unsigned perlu
ditandatangani bersama ekstensi dan App Groups yang sesuai sebelum instalasi.
