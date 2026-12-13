# Cadangan indeks iOS dan IPA unsigned

## Pencadangan

Di Pengaturan → Cadangan indeks terenkripsi, buat kunci, segera tempel dan simpan
di pengelola kata sandi di luar iPhone, lalu centang konfirmasi dan aktifkan.
Kunci acak 256 bit disalin ke papan klip lokal selama dua menit dan, saat
diaktifkan, disimpan di Keychain perangkat. Kehilangan kunci membuat cadangan
tidak dapat dibuka. Jangan kirim kunci ke channel atau GitHub.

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
3. Saat indeks dan folder masih kosong dan pencadangan belum aktif, tempel
   kunci lama di Pengaturan → Cadangan indeks terenkripsi. Ketuk Pulihkan
   dan pilih berkas. Kunci, isi, ID channel dan ID bot utama akan diperiksa.
4. Periksa jumlah item dan unduh contoh foto, video, serta Live Photo.
   Aktifkan ulang pencadangan dengan kunci yang disimpan. Jika memakai kunci
   baru, simpan juga kunci lama untuk membuka versi sebelumnya.

## GitHub Actions

Workflow iOS unsigned IPA membangun aplikasi dan Share Extension dengan
XcodeGen pada macOS. Tidak perlu sertifikat atau token Telegram. Push perubahan
iOS di main atau ios/index-backup-ipa menghasilkan artefak. Setelah workflow
ada di cabang utama, pilih Actions → iOS unsigned IPA → Run workflow untuk
build manual. Ekstrak artefak untuk mendapatkan IPA dan SHA256SUMS.txt.

Untuk rilis, buat dan push tag baru berawalan ios-v pada commit yang sudah
diuji, misalnya git tag ios-v1.8.7-1 lalu git push origin ios-v1.8.7-1.
Workflow membuat Release publik beserta IPA dan checksum setelah build lulus.
Jangan buat Release dengan tag tersebut lebih dahulu. IPA unsigned perlu
ditandatangani bersama ekstensi dan App Groups yang sesuai sebelum instalasi.
