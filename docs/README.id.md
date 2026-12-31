# Leafglide

Baca Markdown lokal di Mac. Tekan Spasi di Finder untuk melihat pratinjau.

[Situs web](https://leafglide.app/id/) · [Unduh untuk macOS dan periksa checksum](https://github.com/haoqiangyu/Leafglide/releases/latest) · [Panduan pengguna](../Resources/id.lproj/Guide.md) · [Bahasa lain](../README.md#languages)

## Instalasi

Leafglide adalah pembaca Markdown khusus macOS 14 atau lebih baru. Buka dokumen langsung dari Mac tanpa membuat akun atau mengimpor file.

**[Homebrew](https://github.com/haoqiangyu/homebrew-tap)**

```sh
brew install --cask haoqiangyu/tap/leafglide
```

**[DMG](https://github.com/haoqiangyu/Leafglide/releases/latest)** · Mac dengan Apple silicon dan Intel memakai DMG universal yang sama. Buka DMG, seret Leafglide ke Aplikasi, lalu jalankan sekali dari sana.

Di **Leafglide → App default & Lihat Cepat…**, pilih app untuk membuka file saat diklik dua kali. Untuk melihat pratinjau dengan Spasi di Finder, aktifkan ekstensi Lihat Cepat milik Leafglide di Pengaturan Sistem. Kedua pilihan ini terpisah.

## Membaca dan mencari

| Tindakan | Pintasan |
| --- | --- |
| Buka file | `⌘O` |
| Telusuri folder | `⇧⌘O` |
| Cari nama dan isi file dalam folder | `⇧⌘F` |

![Catatan pengamatan bintang di Leafglide dengan kerangka, tabel, dan kode Swift](reading.png)

[catatan berbahasa Mandarin](山间观星笔记.md)

Baca kode berwarna, catatan kaki, rumus, dan diagram Mermaid. Gulir tabel lebar ke samping dan salin satu sel atau seluruh tabel.

Dokumen di Leafglide hanya bisa dibaca. Tekan `⇧⌘E` untuk mengedit di app lain. Setelah file disimpan, Leafglide memuat ulang dokumen dan berusaha mengembalikan posisi baca. App keluar saat jendela terakhir ditutup.

Pilih Bahasa Indonesia di **⌘, → Umum → Bahasa**. Anda bisa membuka panduan kapan saja lewat **Bantuan → Panduan pengguna**.

> **[v1.1.3](https://github.com/haoqiangyu/Leafglide/releases/tag/v1.1.3)** App memuat file UTF-8 besar per bagian sesuai kebutuhan. Jumlah baris dan kedalaman struktur juga dibatasi. Lihat Cepat memuat file besar sesuai kebutuhan dan memperkirakan posisi gulir. Tata letak tabel atau kode bisa berbeda di batas antarbagian. Rumus dan diagram Mermaid dirender jika memungkinkan.

## Homebrew · Pembaruan

- **Pembaruan** · `brew update` → `brew upgrade --cask leafglide`
- **Kelola salinan identik dari DMG dengan Homebrew** · `brew install --cask --adopt haoqiangyu/tap/leafglide`

## Membangun dari sumber

Siapkan Xcode lengkap, Node.js, npm, dan Python 3. Proses pertama perlu internet untuk mengunduh dependensi [Swift](../Package.resolved) dan [npm](../package-lock.json).

```sh
git clone https://github.com/haoqiangyu/Leafglide.git
cd Leafglide
Scripts/build.sh
open dist/Leafglide.app
```

## Masukan dan lisensi

Saat [melaporkan masalah](https://github.com/haoqiangyu/Leafglide/issues), sertakan versi macOS, jenis chip, langkah untuk mengulangi masalah, dan contoh singkat yang aman dibagikan. Hapus lokasi file pribadi, data sensitif, dan kredensial.

Leafglide memakai [GNU GPL v3.0 only](../LICENSE). Lihat [keterangan sumber dan lisensi](../COPYING.md) serta [daftar komponen dan font pihak ketiga](../Resources/ThirdParty.json).
