# VTEEN iOS — IPA cho vteen.shop

App iOS native (SwiftUI + WKWebView) mở thẳng `https://vteen.shop`, build ra `.ipa` **unsigned** để ký bằng tài khoản Apple của người cài. Cùng dạng với BapPhim nhưng là app của mình, không phụ thuộc profile lạ.

## Cây file

```
ios/
├── VTeen.xcodeproj/            # mở được trực tiếp bằng Xcode, có shared scheme cho CI
├── VTeen/
│   ├── VTeenApp.swift          # @main + AVAudioSession .playback (nghe khi khoá máy)
│   ├── BrowserModel.swift      # state: progress, lỗi, back/forward, deep link vteen://
│   ├── WebKitView.swift        # WKWebView + chính sách điều hướng + pull-to-refresh
│   ├── RootView.swift          # progress bar, thanh điều hướng nổi, overlay mất mạng
│   ├── Info.plist              # ATS web content, fullscreen, xoay ngang, scheme vteen://
│   ├── PrivacyInfo.xcprivacy   # privacy manifest (bắt buộc từ iOS 17)
│   └── Assets.xcassets/        # AppIcon 1024 (opaque), AccentColor, LaunchBackground
├── VTeenWidgets/               # widget "Mở phim" (target phụ, xoá được nếu không cần)
├── build-ipa.sh                # build local trên Mac → ios/build/VTeen-unsigned.ipa
└── scripts/
    ├── validate_project.py     # kiểm tra project.pbxproj: id, isa, thứ tự, file tồn tại
    └── check_sources.py        # kiểm tra Swift/asset/plist/workflow khớp nhau
```

## Những chỗ một WebView trần hay hỏng, và cách app xử lý

| Triệu chứng | Nguyên nhân | Xử lý trong app |
|---|---|---|
| Bấm play không chạy | autoplay bị chặn | `mediaTypesRequiringUserActionForPlayback = []` + `allowsInlineMediaPlayback` |
| Phim trong `<iframe>` không fullscreen | element fullscreen tắt mặc định | `preferences.isElementFullscreenEnabled = true` (iOS 15.4+) |
| Trang trắng khi bấm link `target=_blank` | WebKit trả `nil` cho new window | `createWebViewWith` + `targetFrame == nil` → load tại chỗ |
| Bấm link Facebook/Zalo bị kẹt | link ngoài load trong app | `linkActivated` + host lạ → mở Safari, app ở lại vteen.shop |
| `magnet:` / `tel:` / `intent://` bị nuốt | scheme ngoài http | `UIApplication.open` |
| Mất mạng = màn hình trắng | không có handler lỗi | overlay phân biệt mất mạng / timeout / DNS + nút THỬ LẠI |
| Không có nút back | WebView không có UI | thanh nổi 4 nút (back, forward, reload/stop, home) + vuốt cạnh |
| Tắt màn hình là tắt tiếng | thiếu background mode | `UIBackgroundModes: audio` + `AVAudioSession .playback` |
| `alert()` của web bị bỏ qua | thiếu `WKUIDelegate` | implement alert + confirm |
| Xoay ngang bị khoá | Info.plist thiếu orientation | portrait + 2 landscape (iPhone), đủ 4 (iPad) |
| App bị Apple trả vì thiếu privacy manifest | iOS 17 bắt buộc | `PrivacyInfo.xcprivacy` khai báo UserDefaults + FileTimestamp |

## Build

### Cách 1 — GitHub Actions (không cần Mac)

Push `ios/**` lên repo → tab **Actions** → **Build IPA (unsigned)** → **Run workflow** (nhập version nếu muốn).
Xong tải artifact `VTeen-unsigned-ipa` (giữ 30 ngày).

### Cách 2 — Mac local

```bash
chmod +x ios/build-ipa.sh
./ios/build-ipa.sh 1.0.0
# → ios/build/VTeen-unsigned.ipa
```

Cả hai đường đều dùng chung bộ cờ: `CODE_SIGNING_ALLOWED=NO`, `ARCHS=arm64`, `CURRENT_PROJECT_VERSION` tăng theo build number.

## Cài lên iPhone

`.ipa` chưa ký — chọn một trong:

1. **Sideloadly** (Windows/Mac): cắm máy, kéo `.ipa`, nhập Apple ID → Sign. Free = 7 ngày, tài khoản dev = 1 năm.
2. **AltStore / SideStore**: thêm `.ipa` vào Apps, refresh tự động.
3. **ESign / TrollStore** (iOS ≤ 17.0): import thẳng trên máy.
4. **Xcode**: mở `ios/VTeen.xcodeproj`, chọn Team, Run vào máy — không cần IPA.

Cài xong phải vào **Cài đặt → Cài đặt chung → VPN & Quản lý thiết bị** để tin cậy certificate, không thì app báo "Nhà phát triển không đáng tin cậy".

## Tuỳ chỉnh

- Đổi domain: `BrowserModel.homeURL` + `allowedHosts` (một chỗ duy nhất).
- Đổi Bundle ID: `PRODUCT_BUNDLE_IDENTIFIER` của cả 2 target (`shop.vteen.app`, `shop.vteen.app.widget`).
- Deep link có sẵn: `vteen://open`, `vteen://xem/<slug>`, `vteen://phim?…` → map sang path tương ứng trên web.
- Bỏ widget: xoá target `VTeenWidgets` và `Embed App Extensions` trong Xcode, hoặc xoá mục trong `dependencies`.
- Entitlements để trống: không cần capability trả phí, nên ký bằng Apple ID free vẫn chạy.

## Kiểm tra trước khi build

```bash
python ios/scripts/validate_project.py   # project.pbxproj: id trùng/thiếu, file không tồn tại
python ios/scripts/check_sources.py      # Swift cân bằng, browser.* tồn tại, asset/plist khớp
```

Hai script chạy được trên Windows, không cần Xcode — dùng để bắt lỗi project trước khi đẩy CI.
