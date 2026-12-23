# Product

## Register
product

## Users
Pengguna Pulau di macOS yang melihat notifikasi dan request agent melalui island, lalu menyesuaikan look dan geometri compact island.

## Product Purpose
Usage expanded memakai canvas Dynamic-notch: lebar fisik notch +196 pt (base notch +16 pt +180 pt). Tinggi expanded mengikuti konten terukur seperti DynamicNotch; usage punya fallback base +60 pt sebelum pengukuran, padding horizontal 55 pt, dan konten mulai 25 pt dari atas canvas. Corner expanded 23 pt atas / 37 pt bawah. Minimal adalah fisik notch +141 pt × 32 pt dengan inset konten 14/16 pt; hidden adalah fisik notch +16 pt × 32 pt. Agent request tetap tumbuh vertikal dari konten terukur, dan notifikasi tetap memakai tinggi banner 110 pt di canvas yang sama. Settings tetap menyimpan look dan hover preference, bukan padding atau tinggi expanded.

## Brand Personality
Native, tenang, jelas.

## Anti-references
Dashboard generik dan layout marketing; gunakan UI Pulau yang ada sebagai referensi, bukan template produk lain.

## Design Principles
- Actual Pulau notch is the island surface; controls stay secondary.
- Expanded canvas follows the Dynamic-notch reference: physical-notch width +196 pt. Expanded height follows measured content; usage falls back to base +60 pt before measurement, uses 55 pt horizontal padding, starts 25 pt from the top, and corners are 23/37 pt. Compact bridge is physical-notch width +16 pt at 32 pt tall; minimal is physical-notch width +141 pt at 32 pt tall, with 14/16 pt content insets. Pulau is not a floating pill on notched Macs.
- The notch uses one priority scheduler: Pi requests outrank quota alerts, quota alerts outrank alert notifications, and usage is lowest. Multiple Pi requests can render as a compact split strip; click-outside or swipe-down only hides a request from the notch, it does not delete or defer the pending state.
- No separate geometry preview, tuner, or geometry controls; Settings persists look and hover preference only. Island geometry is fixed in code.
- Compact bridge is physical-notch width +16 pt at 32 pt tall; minimal is physical-notch width +86 pt at 32 pt tall. Compact corners are 6.5 pt top / 10.5 pt bottom, with 14 pt leading / 16 pt trailing content insets. Pulau is not a floating pill on notched Macs.
- Pertahankan konten dan karakter UI Pulau.
- Nilai terlihat jelas dan mudah disalin; pengaturan geometri tersimpan di Settings.
- Lebar fit-content mengikuti kebutuhan konten; batas 3× lebar notch menjaga surface tetap proporsional, sementara batas tinggi menjaga konten agent panjang tetap terbaca tanpa pertumbuhan tak terbatas.
- Vault Bitwarden adalah halaman kedua di belakang usage (swipe left/right), bukan surface tersendiri: password tidak pernah ditampilkan, hanya disalin; kode TOTP dihitung lokal dengan countdown; session re-lock otomatis setelah idle.
- Kredensial untuk agent Pi selalu butuh approval eksplisit per request di notch/Session Center: pengguna memilih item dan field yang tepat sebelum nilai dikirim ke session; Pulau tidak menyimpan secret.

## Accessibility & Inclusion
Baseline: kontras WCAG AA, semua kontrol dapat dipakai via keyboard dengan focus terlihat, label dan nilai terbaca, zoom/reduced motion didukung.
