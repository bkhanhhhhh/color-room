# ColorRoom for iOS (iPhone 12 Pro Max)

Ứng dụng chỉnh màu ảnh RAW & AI chạy native trên iOS (lấy cảm hứng từ **DarkRoom**), xây dựng hoàn toàn bằng **SwiftUI + Metal GPU Shaders + Apple `CIRAWFilter` + Vision Neural Engine + LAN Wi-Fi Sync** — chạy mượt trên chip A14 Bionic của **iPhone 12 Pro Max**, không cần tài khoản, mọi xử lý diễn ra 100% trên máy.

## Tính năng chính

- **Chỉnh màu chuyên sâu (GPU Metal 16-bit half-float)**:
  - Ánh sáng: Exposure (EV), Contrast, Highlights, Shadows, Whites, Blacks
  - Màu sắc: Temperature, Tint, Vibrance, Saturation
  - **HSL 8 kênh màu** (Đỏ, Cam, Vàng, Lục, Cyan, Lam, Tím, Hồng)
  - **Tone Curve** tương tác kéo thả (RGB, R, G, B)
  - **3-Way Color Grading Wheels** (Shadows, Midtones, Highlights + Luminance & Balance)
  - **Chi tiết & Hiệu ứng**: Clarity, Sharpening, Dehaze, Vignette, Film Grain, Fade
  - **Preset & 3D LUT (`.cube`)**: 8 bộ màu film/darkroom tích hợp sẵn (Portra 400, Kodak Gold, Classic Chrome, CineStill 800T, Moody Dark, Teal & Orange, Tri-X B&W, Clean Editorial), lưu Preset cá nhân, nhập tệp `.cube` 3D LUT
  - **Crop & Straighten**, Histogram RGB trực tiếp, so sánh Trước/Sau, Undo/Redo, xem & giữ nguyên EXIF khi xuất (JPEG, HEIC, PNG, TIFF 16-bit)
- **Mở & chỉnh ảnh RAW / ProRAW**:
  - Hỗ trợ `DNG`, `Apple ProRAW`, `CR2`, `CR3`, `ARW`, `NEF`, `RAF`, `ORF`, `RW2` qua Apple `CIRAWFilter` với RAW Boost, Shadow Bias, Luminance & Color Denoise
- **AI trên máy (Apple Neural Engine)**:
  - **Tách chủ thể / Hậu cảnh AI** (`VNGenerateForegroundInstanceMaskRequest` / `VNGeneratePersonSegmentationRequest`) để chỉnh sáng/màu riêng từng vùng
  - **Chân dung AI** (`VNDetectFaceLandmarksRequest`): làm mịn da, sáng khuôn mặt, sáng mắt, trắng răng
  - **Khử nhiễu AI Edge-Preserving** bằng Metal Bilateral Kernel
  - **Xóa vật thể (Object Removal)**: tô trực tiếp lên ảnh bằng cọ, GPU Metal tự tái tạo vùng nền
- **Đồng bộ LAN iPhone ↔ Windows PC**:
  - Mở tab **Đồng bộ PC** trên iPhone để bật server Wi-Fi nội bộ + mã PIN 6 số + QR code
  - Mở trình duyệt trên Windows PC (`http://<IP-iPhone>:8787`) để kéo thả ảnh RAW, tệp `.cube` LUT sang iPhone hoặc tải ảnh về PC mà không cần cáp hay đám mây

---

## Cách build file `.ipa` từ Windows và cài lên iPhone 12 Pro Max

Vì máy hiện tại là Windows (không có macOS/Xcode), repo đã tích hợp sẵn **GitHub Actions** (`.github/workflows/build-ios-ipa.yml`) để tự động build file `.ipa` miễn phí trên máy chủ macOS của GitHub.

### Bước 1: Đẩy code lên GitHub
```powershell
git init
git add .
git commit -m "Initial ColorRoom iOS app"
git branch -M main
git remote add origin https://github.com/<ten-github-cua-ban>/color-room.git
git push -u origin main
```

### Bước 2: Tải file `ColorRoom-iOS-unsigned.ipa`
1. Vào repo GitHub của bạn → mở tab **Actions**.
2. Chờ workflow **Build iOS Unsigned IPA** chạy xong (khoảng 2–4 phút).
3. Bấm vào bản build thành công → tải Artifact **ColorRoom-iOS-IPA** về máy Windows và giải nén ra file `ColorRoom-iOS-unsigned.ipa`.

### Bước 3: Cài lên iPhone 12 Pro Max từ Windows (Sideloadly / SideStore / AltStore)
1. Tải **Sideloadly** (https://sideloadly.io/) hoặc **SideStore** trên Windows.
2. Cắm cáp USB nối **iPhone 12 Pro Max** vào máy tính Windows (bấm *Tin cậy máy tính này* trên iPhone).
3. Kéo file `ColorRoom-iOS-unsigned.ipa` vào Sideloadly → nhập Apple ID của bạn → bấm **Start**.
4. Trên iPhone, vào **Cài đặt → Cài đặt chung → Quản lý VPN & Thiết bị** → bấm **Tin cậy** chứng chỉ Apple ID của bạn.
5. (Nếu iOS 16+) Bật **Chế độ nhà phát triển** (*Cài đặt → Quyền riêng tư & Bảo mật → Chế độ nhà phát triển*).
6. Mở **ColorRoom** trên iPhone 12 Pro Max và sử dụng!
