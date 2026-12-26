# CallRecoderpro (TrollStore)

Ứng dụng ghi âm cuộc gọi & âm thanh cho iOS (cài đặt qua **TrollStore**, không cần chứng chỉ nhà phát triển, không cần ký lại).

## Tính năng chính
- **Lưu trữ theo thư mục Tháng-Năm (`MM-yyyy`)**: Tự động phân chia file `.m4a` và metadata `.json` vào từng thư mục như `12-2026`, `11-2026`... tránh dồn 1000+ file vào một chỗ.
- **Tải nhanh 50 file mới nhất khi mở app**: Chỉ đọc từ thư mục mới nhất trở về trước và dừng ngay khi đủ 50 file — khởi động tức thì, không treo máy.
- **Quét toàn bộ khi tìm kiếm hoặc lọc**: Chỉ khi người dùng gõ tìm kiếm hoặc chọn lọc (`Theo tên`, `Zalo`, `Số ĐT`, `Khác`) mới quét toàn bộ các thư mục Tháng-Năm.
- **Phân loại theo Danh bạ & mục Khác**: Tự động đối chiếu số điện thoại với Danh bạ iOS (`CNContactStore`); bản ghi nào không có tên sẽ tự động xếp vào mục **Khác**.
- **Build tự động ra `.ipa` trên GitHub Actions**: Sử dụng `xcodegen` + `xcodebuild` (`CODE_SIGNING_ALLOWED=NO`) + `ldid` gắn TrollStore entitlements.

## Tải file `.ipa`
Vào tab **Actions** trên GitHub -> chọn workflow **Build TrollStore IPA** -> tải artifact `CallRecoderpro-TrollStore-IPA`.
