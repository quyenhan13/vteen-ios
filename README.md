# VTEEN iOS — App xem phim native cho vteen.shop

App iOS **native 100% (SwiftUI + AVPlayer + CryptoKit)**, không phải WebView wrapper.
Dữ liệu được tải trực tiếp từ **Vault mã hóa AES-256-GCM** của `https://vteen.shop` và giải mã ngay trên máy bằng mật khẩu kho phim (khóa lưu trong Keychain).

## Tính năng chính

- **Mở khóa kho phim (Vault):** Giải mã `data/vault/catalog.enc` và `data/vault/series/<slug>.enc` bằng `PBKDF2-SHA256` (150.000 vòng) + `AES-256-GCM` (tương thích byte-for-byte với `vteen-core.js`). Lưu khóa vào Keychain, chống dò mật khẩu (khóa 5 phút sau 5 lần sai).
- **Trang chủ native:** Hero banner nổi bật, hàng **Tiếp tục xem** có thanh tiến độ, lọc theo thể loại (`Tất cả`, `Cổ trang`, `Hiện đại`), sắp xếp (`Phổ biến`, `Mới nhất`, `Đánh giá cao`, `Tên A–Z`), lưới poster cuộn mượt.
- **Tìm kiếm native:** Tìm kiếm không dấu/có dấu theo tên phim và slug, lọc thể loại.
- **Chi tiết phim:** Backdrop + poster, đánh giá, năm, thể loại, mô tả, nút **Yêu thích**, nút **Xem ngay / Tiếp tục tập X**, lưới tập phim có nhãn `TM` (Thuyết Minh) / `VS` (VietSub).
- **Player native (`AVPlayerViewController`):** Phát trực tiếp `.m3u8` (HLS) / `.mp4` bằng hardware decoding, hỗ trợ AirPlay, Picture-in-Picture, nghe nền khi khóa màn hình, xoay ngang tự do, tự lưu & tiếp tục vị trí xem, chuyển nhanh tập trước/sau, đổi Server (SV1/SV2), tự động fallback sang SV2 nếu SV1 lỗi.
- **Fallback embed:** Chỉ dùng `WKWebView` cho link YouTube hoặc host iframe bên thứ 3 (như `abysscdn.com`).
- **Thư viện & Cài đặt:** Danh sách Yêu thích, Lịch sử xem, làm mới danh mục, xóa cache, khóa kho phim (đăng xuất).
- **Widget màn hình chính:** Nút mở nhanh VTEEN qua `vteen://open`.

## Cấu trúc mã nguồn

```
ios/
├── VTeen.xcodeproj/            # Project Xcode (target iOS 15.0+, shared scheme cho CI)
├── VTeen/
│   ├── VTeenApp.swift          # @main + AVAudioSession (.playback) + deep link
│   ├── Models.swift            # MovieItem, SeriesDetail, Episode, VaultMeta, URLNormalizer
│   ├── VaultService.swift      # PBKDF2-SHA256 + AES-256-GCM + Keychain + API client
│   ├── AppStore.swift          # State trung tâm (catalog, favorites, history, playback)
│   ├── Theme.swift             # Màu sắc, gradient, PosterImageView, MoviePosterCard
│   ├── UnlockView.swift        # Màn hình mở khóa Vault
│   ├── HomeView.swift          # Trang chủ (hero, tiếp tục xem, filter, grid)
│   ├── SearchView.swift        # Tìm kiếm không dấu
│   ├── LibraryView.swift       # Yêu thích + Lịch sử xem
│   ├── MovieDetailView.swift   # Chi tiết phim & danh sách tập
│   ├── PlayerView.swift        # AVPlayer native + fallback embed
│   ├── SettingsView.swift      # Cài đặt, cache, khóa kho phim
│   └── RootView.swift          # Splash / Unlock / TabView 4 tab
├── VTeenWidgets/               # Widget "Mở phim"
└── scripts/
    ├── validate_project.py     # Kiểm tra project.pbxproj
    └── check_sources.py        # Kiểm tra cú pháp Swift & tương thích iOS 15
```

## Build IPA (unsigned)

- **GitHub Actions:** Push lên `main` hoặc vào **Actions → Build IPA (unsigned) → Run workflow** → tải artifact **`VTeen-unsigned-ipa`**.
- **Mac local:** `./ios/build-ipa.sh 1.0.0` → `ios/build/VTeen-unsigned.ipa`.

Cài bằng **Sideloadly / AltStore / SideStore / ESign / TrollStore**.
