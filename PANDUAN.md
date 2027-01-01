# USB Mirror untuk iPhone 16 + OBS

Aplikasi lokal untuk Mac Apple Silicon, macOS 14 atau lebih baru. Buka **USB Mirror.app**. Source dan build.command disertakan agar aplikasi bisa diperiksa dan dibangun ulang dengan Xcode.

## Menghubungkan
1. Gunakan kabel USB-C yang mendukung data; sambungkan iPhone langsung ke Mac.
2. Buka kunci iPhone dan pilih **Trust / Percayai** bila diminta.
3. Di USB Mirror, klik **Cari ulang**, pilih iPhone lalu **Mulai mirroring**.
4. Izinkan akses Kamera dan Mikrofon jika macOS meminta. Izin ini digunakan untuk perangkat tangkapan USB; aplikasi memilih sumber iPhone, bukan mikrofon Mac.
5. Tunggu status **Gambar iPhone masuk**. Suara awalnya mati; aktifkan sakelar **Suara iPhone** setelah gambar tampil. Volume awal 25%.
6. Jendela **USB Mirror — iPhone** menampilkan layar tanpa kontrol aplikasi. Ukuran jendela dapat diubah; rasio gambar dipertahankan dengan area hitam jika diperlukan.
7. Suara diputar ke output audio default Mac. Gunakan headphone. Volume aplikasi 0 membisukan output, termasuk yang ditangkap OBS.

## OBS
1. Tambahkan sumber **macOS Screen Capture**.
2. Pilih metode Window Capture, lalu jendela **USB Mirror — iPhone**. Jangan pilih jendela Kontrol.
3. Aktifkan capture audio jika tersedia dan periksa indikator mixer OBS sambil memutar suara di iPhone.
4. Jika audio belum masuk, tambahkan **macOS Audio Capture**, pilih capture aplikasi, lalu **USB Mirror**. Matikan audio pada sumber layar jika menggunakan sumber audio terpisah agar suara tidak dobel.
5. Pastikan OBS memiliki izin Screen & System Audio Recording di Pengaturan Sistem → Privasi & Keamanan.
6. Rekam percobaan 20–30 detik dengan gerakan dan suara. Periksa gambar, suara, dan sinkronisasi sebelum live.

Petunjuk OBS: https://obsproject.com/kb/macos-desktop-audio-capture-guide

## Aplikasi dan platform lain
Jendela **USB Mirror — iPhone** adalah jendela macOS biasa, sehingga aplikasi yang mendukung berbagi jendela (rapat, presentasi, kelas online, atau platform live lain) seharusnya bisa menampilkannya. Aplikasi lain ini belum diuji.

## Jika belum terdeteksi
- Pastikan kabel mendukung data, iPhone terbuka, dan sudah mempercayai Mac.
- Tutup sesi QuickTime atau aplikasi lain yang sedang memakai iPhone.
- Cabut dan sambungkan kembali, lalu klik Cari ulang. Klik Mulai setelah tersambung kembali.
- Bila izin ditolak, aktifkan Kamera dan Mikrofon untuk USB Mirror di Pengaturan Sistem, lalu tutup dan buka ulang aplikasi.
- Jika gambar muncul tanpa suara, sambungkan ulang perangkat dan mulai lagi. Audio harus diuji langsung pada perangkat.

## Batasan
Ini versi awal dengan jalur tangkapan USB AVFoundation/CoreMediaIO dan pemutaran suara native macOS. Merekam hanya saat Anda menekan Rekam, dan tidak mengunggah apa pun. Tidak memasang driver, tidak menyediakan virtual camera, dan tidak mengontrol sentuhan iPhone dari Mac.

Tidak ada jaminan delay nol, frame rate tertentu, atau sinkronisasi sempurna. Delay dipengaruhi iPhone, kabel, tangkapan macOS, dan pengaturan OBS. Aplikasi ini tidak mengukur delay. Konten yang dilindungi dapat tidak tampil atau tidak bersuara.

Build dan pembukaan aplikasi dapat diperiksa tanpa iPhone, tetapi mirroring, audio, orientasi, reconnect, dan hasil capture OBS memerlukan pengujian dengan iPhone tersambung. Aplikasi ditandatangani lokal, bukan distribusi Developer ID/notarized.

## Perbaikan deteksi USB
Versi ini memantau perangkat setiap detik karena sumber layar iPhone dapat baru muncul setelah pencarian awal. Status berhasil menunggu frame gambar pertama. Jika dalam 12 detik tidak ada gambar, sesi dihentikan. Audio mulai dalam keadaan mati.

Jika kresek juga muncul ketika aplikasi ditutup, jangan anggap itu masalah yang sudah diselesaikan oleh sakelar mute. Cabut kabel untuk menghentikan gangguan, lalu periksa kabel data dan koneksi langsung tanpa hub. Penyebab dan audio akhir masih perlu diuji.

## Versi 1.1 — Rotasi dan tampilan baru
- Rotasi otomatis aktif secara default. Buka game landscape di iPhone; jendela mirror menyesuaikan rasio gambar secara otomatis. Kembali ke aplikasi portrait untuk mengembalikan bentuk jendela.
- Pengaturan ini mengikuti gambar yang dikirim iPhone, bukan memaksa aplikasi iPhone berputar.
- Gunakan **Putar 90°** jika gambar masih menyamping; **Reset** menghapus putaran manual.
- Saat fullscreen, video tetap menyesuaikan area layar tanpa mengubah ukuran desktop.
- Panduan OBS kini tersedia melalui tombol **Panduan OBS**.
- Setelah aplikasi dibuka ulang, aktifkan kembali **Suara iPhone** bila diperlukan.

Pergantian landscape dan portrait telah diuji langsung dan dikonfirmasi pengguna pada iPhone 16.

## Versi 1.2.0 — Bahasa, tema, dan logo
- Pilih Bahasa Indonesia, English, 日本語, atau 简体中文 melalui menu Bahasa.
- Tema tersedia dalam Terang, Gelap, dan Ikuti sistem.
- Bahasa dan tema langsung berubah tanpa menghentikan mirroring dan tersimpan setelah aplikasi ditutup.
- Logo putih digunakan untuk tema gelap, logo hitam untuk tema terang. Ikon Dock/Finder memakai ikon aplikasi khusus.
- Dialog izin macOS dan pesan kesalahan dari sistem mengikuti bahasa macOS.
- Unduh ZIP aplikasi Apple Silicon melalui GitHub Releases. Build ini ditandatangani lokal dan belum dinotarisasi Apple.

## Installer PKG
Unduh file `.pkg` dari GitHub Releases, tutup USB Mirror jika sedang berjalan, lalu buka installer dan ikuti langkahnya. Aplikasi dipasang di folder Applications. ZIP tetap tersedia sebagai alternatif. Installer belum menggunakan sertifikat Developer ID atau notarization Apple. Tidak ada layanan latar belakang atau updater otomatis yang ditambahkan.

## Versi 1.3.0 — Tampilan baru dan fitur live
- Tampilan kontrol bergaya iPhone dengan efek kaca (Liquid Glass di macOS 26).
- Kontrol dibagi dua halaman: **Mirror** dan **Pengaturan**.
- **Rekam** (⌘E) menyimpan video dan suara iPhone ke folder Film/USB Mirror, cocok untuk tutorial YouTube. Putaran manual tidak ikut terekam. Jika iPhone diputar saat merekam, rekaman otomatis berlanjut di file baru.
- **Narasi mikrofon** merekam suara Anda bersama suara iPhone dalam satu trek. Pakai headphone agar suara speaker tidak masuk mikrofon.
- Pilih kualitas **Tinggi** atau **Hemat**. Ada hitung mundur 3 detik, perlindungan disk penuh, dan tombol **Tampilkan di Finder**.
- Tersedia indikator level suara, ikon menu bar, jendela tanpa bingkai, dan pemberitahuan versi baru dari GitHub.
- **Screenshot** (⌘S) menyimpan gambar iPhone ke folder Gambar/USB Mirror.
- **Selalu di atas** (⌘T) menahan jendela mirror di atas jendela lain.
- **Mulai otomatis** memulai mirroring saat iPhone tersambung. Suara tetap mati di awal.
- Mac dan layar tidak tidur selama mirroring.
- Volume terakhir dan pengaturan rotasi otomatis disimpan. ⌘M suara, ⌘R putar.

## Laporan bug
Klik **Laporkan bug** di aplikasi untuk membuka Telegram **@noutq**: https://t.me/noutq. Tuliskan versi USB Mirror, model perangkat, versi macOS/iOS, dan langkah terjadinya masalah. Tombol hanya membuka chat; pesan tidak dikirim otomatis.
