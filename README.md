# QUANMUSEAI

Trình cập nhật Windows chạy riêng cho bản đóng gói MG MUSE. Mở MG MUSE bằng trình cập nhật để tự kiểm tra GitHub Releases. Nếu ứng dụng đang mở, trình cập nhật sẽ hỏi trước khi đóng để bạn có thời gian hoàn tất video đang chạy.

## Mở MG MUSE

Chạy bằng Windows PowerShell 5.1. Thay đường dẫn bằng thư mục có tệp `MG MUSE.exe`.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Update-MG-Muse.ps1 -InstallDir 'D:\duong-dan\MG_MUSE'
```

## Phát hành bản mới

1. Chuẩn bị thư mục bản MG MUSE mới có `MG MUSE.exe`, `bin` và `runtime`.
2. Đóng gói bằng lệnh dưới đây. Kiểm tra gói đóng gói và quyền phát hành trước khi đăng lên repo công khai.
3. Tạo GitHub Release công khai, dùng thẻ tăng dần dạng `v1.0.0`, `v1.0.1`. Đính kèm `MG-MUSE-win.zip` rồi phát hành thành bản ổn định mới nhất.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Update-MG-Muse.ps1 -InstallDir 'D:\duong-dan\MG_MUSE' -PackTo "$PWD\MG-MUSE-win.zip"
```

Updater đọc phiên bản từ thẻ release, kiểm tra SHA-256 do GitHub cung cấp, giải nén vào thư mục tạm rồi thay ba mục của ứng dụng. Thư mục `data` và `output` nằm ngoài gói cập nhật. Khi tải thất bại, updater mở bản đang cài. Khi thay tệp thất bại, updater thử khôi phục các tệp đã di chuyển.
