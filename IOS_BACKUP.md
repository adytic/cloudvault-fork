# Cadangan indeks iOS dan IPA unsigned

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

## Pemulihan di iPhone baru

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
   dan masukkan kunci lama. Ketuk **Periksa kembali**. Pilih **Pulihkan indeks**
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
