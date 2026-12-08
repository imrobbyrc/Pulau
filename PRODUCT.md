# Product

## Register
product

## Users
Pengguna Pulau di macOS yang melihat notifikasi dan request agent melalui island, lalu menyesuaikan geometri island.

## Product Purpose
Usage dan agent memakai lebar expanded fit-content (content terukur termasuk padding +40 pt inset shoulder shape; outer frame minimal notch +40 pt, maksimal layar yang tersedia), sedangkan push notification memakai satu ukuran fixed (body 340 pt / outer 380 pt × tinggi 110 pt). Seluruh surface expanded memakai clearance notch 40 pt ditambah padding seimbang (top 8 pt = 16 pt di bawah notch 32 pt, bottom 16 pt, leading/trailing 20 pt) agar tidak mepet sudut radius 20 pt. Tuner Pulau menampilkan preview langsung untuk expanded request, minimal strip, dan hidden pill. Padding atas/bawah/horizontal, radius atas/bawah, dan ukuran icon preview hanya berlaku sementara di tuner; Settings tetap menyimpan look dan geometri compact, bukan padding atau tinggi expanded.

## Brand Personality
Native, tenang, jelas.

## Anti-references
Dashboard generik dan layout marketing; gunakan UI Pulau yang ada sebagai referensi, bukan template produk lain.

## Design Principles
- Actual Pulau notch is the preview surface; controls stay secondary.
- Usage and agent requests fit measured padded content (+40 pt shoulder inset, outer minimum notch+40 pt, capped to visible screen); push notifications use one fixed geometry (340 pt body / 380 pt outer × 110 pt height, capped to visible screen). All expanded island surfaces reserve 40 pt notch clearance plus balanced inner padding (top 8 pt, bottom 16 pt, leading/trailing 20 pt).
- Expanded preview follows content width with a maximum-height cap, Agent session/Push notification looks, and transient top/bottom/horizontal padding, separate top/bottom radii, and identity-icon sizing.
- Minimal preview defaults to 332×33 pt, radius 10 pt, inset 30 pt; Hidden defaults to 185×32 pt, radius 18 pt. Both expose separate temporary controls.
- Pertahankan konten dan karakter UI Pulau.
- Nilai terlihat jelas dan mudah disalin; preview geometry tidak persisten.
- Lebar fit-content mengikuti kebutuhan konten; batas layar menjaga panel tetap terlihat, sementara batas tinggi menjaga konten agent panjang tetap terbaca tanpa pertumbuhan tak terbatas.

## Accessibility & Inclusion
Baseline: kontras WCAG AA, semua kontrol dapat dipakai via keyboard dengan focus terlihat, label dan nilai terbaca, zoom/reduced motion didukung.
