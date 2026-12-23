<p align="center"><img src="icon.png" width="104" alt=""></p>
<h1 align="center">Leafglide</h1>
<p align="center">Baca Markdown lokal di Mac. Tekan Spasi di Finder untuk melihat pratinjau.</p>
<p align="center">
  <a href="https://github.com/haoqiangyu/Leafglide/releases/latest"><strong>Unduh untuk macOS dan periksa checksum</strong></a> ·
  <a href="../Resources/id.lproj/Guide.md">Panduan pengguna</a> ·
  <a href="../README.md">Bahasa lain</a>
</p>

![Catatan pengamatan bintang di Leafglide dengan kerangka, tabel, dan kode Swift](reading.png)

Leafglide adalah pembaca Markdown khusus macOS 14 atau lebih baru. Buka dokumen langsung dari Mac tanpa membuat akun atau mengimpor file.

## Mulai membaca

1. Mac dengan Apple silicon dan Intel memakai DMG universal yang sama. Buka DMG, seret Leafglide ke Aplikasi, lalu jalankan sekali dari sana.
2. Tekan **⌘O** untuk membuka file atau **⇧⌘O** untuk membuka folder. Coba [catatan berbahasa Mandarin](山间观星笔记.md) pada gambar di atas.
3. Pilih Bahasa Indonesia di **⌘, → Umum → Bahasa**. Anda bisa membuka panduan kapan saja lewat **Bantuan → Panduan pengguna**.
4. Di **Leafglide → App default & Lihat Cepat…**, pilih app untuk membuka file saat diklik dua kali. Untuk melihat pratinjau dengan Spasi di Finder, aktifkan ekstensi Lihat Cepat milik Leafglide di Pengaturan Sistem. Kedua pilihan ini terpisah.

## Membaca dan mencari

- Gunakan kerangka di bar samping untuk berpindah bagian. **File** menampilkan dokumen yang terbuka di jendela ini atau isi folder yang dipilih.
- Cari teks dengan **⌘F**, buka judul dengan **⌘J**, dan kembali dengan **⌘[**. Tekan **⌘/** untuk melihat sumber Markdown.
- Baca kode berwarna, catatan kaki, rumus, dan diagram Mermaid. Gulir tabel lebar ke samping dan salin satu sel atau seluruh tabel.
- Dokumen di Leafglide hanya bisa dibaca. Tekan **⇧⌘E** untuk mengedit di app lain. Setelah file disimpan, Leafglide memuat ulang dokumen dan berusaha mengembalikan posisi baca. App keluar saat dokumen terakhir ditutup.

App utama membaca file UTF-8 hingga 32 MiB. Jumlah baris dan kedalaman struktur juga dibatasi. Lihat Cepat memuat file besar sesuai kebutuhan dan memperkirakan posisi gulir. Tata letak tabel atau kode bisa berbeda di batas antarbagian. Rumus dan diagram tampil sebagai kode sumber.

## Membangun dari sumber

Siapkan Xcode lengkap, Node.js, npm, dan Python 3. Proses pertama perlu internet untuk mengunduh dependensi [Swift](../Package.resolved) dan [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

Secara default, skrip menghasilkan app bertanda tangan lokal untuk Mac ini. Gunakan perintah berikut untuk membuat versi universal, memverifikasi app, dan menjalankan pengujian.

```sh
LEAF_UNIVERSAL=1 Scripts/build.sh
python3 -B Scripts/verify_bundle.py dist/Leafglide.app
Scripts/test.sh
python3 -B Benchmarks/release_staging.py --check
```

## Masukan dan lisensi

Saat [melaporkan masalah](https://github.com/haoqiangyu/Leafglide/issues), sertakan versi macOS, jenis chip, langkah untuk mengulangi masalah, dan contoh singkat yang aman dibagikan. Hapus lokasi file pribadi, data sensitif, dan kredensial.

Leafglide memakai [GNU GPL v3.0 only](../LICENSE). Lihat [keterangan sumber dan lisensi](../COPYING.md) serta [daftar komponen dan font pihak ketiga](../Resources/ThirdParty.json).
