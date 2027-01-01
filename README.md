<p align="center"><img src="assets/logo.svg" alt="adata - Android trong Termux, không Shizuku" width="640"></p>

# adata — Làm việc với thư mục `Android` trong Termux, không dùng Shizuku

`adata` là menu script Termux tiếng Việt để liệt kê, tìm, copy ra, đẩy vào, sao lưu, khôi phục, theo dõi và quản lý file trong toàn bộ thư mục:

```text
/sdcard/Android/
```

Menu mặc định mở ở gốc `Android`, không cố định vào `Android/data/<package>`. Bạn có thể làm việc với `Android/data/<package>`, `Android/obb/<package>`, `Android/media/<package>` hoặc bất kỳ thư mục con nào khác của `Android`.

**Không dùng Shizuku, không `rish`, không root, không cần máy tính.**

## Giới hạn thật của Android (đọc trước)

Từ Android 11 trở lên, Termux là app thường nên thường **không đọc/ghi trực tiếp được** `Android/data/<package>` hoặc `Android/obb/<package>` của app khác do scoped storage. Không có cách nào trong Termux tự biến mình thành quyền shell nếu không có Shizuku/root/ADB — script đặt tên `rish` cũng chỉ chạy bằng quyền của Termux.

Vì vậy `adata` dùng thứ tự backend sau:

1. **Trực tiếp** — chỉ khi đọc thử thật sự được (máy/Android cũ hoặc thư mục được phép). Nếu đã kết nối ADB, script ưu tiên ADB cho gốc `Android` và các nhánh `data`/`obb`/`media`, vì Termux có thể liệt kê được gốc nhưng vẫn bị chặn khi đi sâu vào dữ liệu app.
2. **ADB không dây trên chính điện thoại** — Termux cài `android-tools`, bạn bật Gỡ lỗi không dây và ghép nối bằng mã 6 số một lần, sau đó script dùng `adb connect` / `adb shell` / `adb pull` / `adb push`. Đây là cách chính.
3. Nếu cả hai đều không được, script **báo rõ lý do** và hướng dẫn mở app **Files** của hệ thống để copy thủ công. Không báo thành công giả.

Một số dữ liệu vẫn có thể bị Android/app chặn cả với shell ADB; khi đó `adata` báo đúng lỗi và dừng an toàn.

Mã ghép nối ADB **không bao giờ được lưu**. Script chỉ lưu địa chỉ kết nối `IP:cổng` trong `~/.config/adata/adb_address` với quyền `chmod 600`.

## Cài đặt

Yêu cầu: Termux (bản F-Droid), Android 11+ cho Gỡ lỗi không dây.

```bash
termux-setup-storage
pkg install android-tools
```

Cài một dòng từ GitHub (repo [khahdihdz/adata](https://github.com/khahdihdz/adata)):

```bash
curl -fsSL https://raw.githubusercontent.com/khahdihdz/adata/main/install.sh | bash
hash -r
adata --version
```

Chạy lại đúng lệnh trên để cập nhật lên bản mới nhất (`install.sh` xóa bản cũ trước và tải `adata.sh` với cache-busting để không dính bản stale). Hoặc cập nhật ngay trong script: menu mục **16** hoặc lệnh `adata update` (xem mục Cập nhật bên dưới).

Hoặc giải nén file zip vào một thư mục, ví dụ `Download/adata-termux`, rồi:

```bash
cd ~/storage/downloads/adata-termux
bash install.sh
hash -r
adata --version
```

`install.sh` cài lệnh vào `~/.local/bin/adata` (xóa bản cũ trước để không dính bản stale, đọc lại `APP_VERSION` để xác nhận). Nếu `PATH` chưa chứa `~/.local/bin`, thêm dòng sau vào `~/.bashrc` rồi mở cửa sổ Termux mới:

```bash
export PATH="$HOME/.local/bin:$PATH"
```


## Thư mục làm việc trong Android

Menu mục **1** chọn thư mục làm việc. Enter hoặc số `0` là gốc `Android`; các thư mục đã dùng gần đây được liệt kê để chọn nhanh. Package đã dùng ở bản cũ tự hiện thành `data/<package>` trong danh sách gần đây, nhưng menu không còn tự cố định vào package cũ.

Bạn có thể nhập mọi cách viết sau:

```text
.                              Android
data/com.example.app           Android/data/com.example.app
obb/com.example.app            Android/obb/com.example.app
media/com.example.app          Android/media/com.example.app
ThuMucKhac/ThuMucCon           Android/ThuMucKhac/ThuMucCon
Android/data/com.example.app   Android/data/com.example.app
/sdcard/Android/obb/com.example.app
com.example.app                tương thích bản cũ: data/com.example.app
```

Khi duyệt ở menu mục **5**, nhập `..` để lên thư mục cha (kể cả từ `data/<package>` lên `data`, rồi lên `Android`) và nhập `c` để đặt thư mục đang xem làm thư mục làm việc. Push/restore có thể tạo thư mục đích chưa tồn tại nếu backend ghi được.

Để tránh thao tác nhầm trên dữ liệu của nhiều app, script không cho xóa/đổi tên `Android`, `Android/data`, `Android/obb`, `Android/media`, cũng không sao lưu/khôi phục toàn bộ các thư mục hệ thống đó. Hãy chọn thư mục cụ thể như `data/<package>`, `obb/<package>` hoặc `media/<package>` cho sao lưu/khôi phục. Copy toàn bộ một thư mục hệ thống vẫn được nhưng script cảnh báo dung lượng và hỏi xác nhận trừ khi dùng `--yes`.

## Thiết lập thư mục tùy chỉnh

Menu **13 (Cài đặt)** hiển thị và cho đổi thư mục con của `Download` riêng cho từng thao tác: copy ra, đẩy vào, sao lưu, khôi phục, theo dõi, sao lưu trước ghi đè/xóa và xuất log. Mỗi thư mục đổi bằng bộ chọn thư mục con hoặc nhập trực tiếp đường dẫn tương đối nhiều cấp, ví dụ `Game/Save/2026`. Đường dẫn hỗ trợ `{android}` (ví dụ `Android/obb/com.example.app`), `{target}` (ví dụ `obb/com.example.app`) và `{package}` (ví dụ `com.example.app`), chẳng hạn `Game/Save/{package}`; nhập `.` nghĩa là gốc `Download`. Thiết lập lưu trong `~/.config/adata/config` (`folder_pull`, `folder_push`, ...) và được dùng làm thư mục mặc định cho cả menu lẫn CLI khi không truyền `--to`/`--from`. Menu 13 → 8 đặt lại tất cả về mặc định.

CLI tương đương:

```bash
adata config show
adata config set pull Game/Save/{package}
adata config set backup {android}/backup
adata config reset pull
adata config reset
```

## Hiển thị menu

Logo ADATA hiển thị ở đầu **tất cả các menu lựa chọn**: menu chính, màn hình từng mục, bộ chọn thư mục con của `Download`, duyệt thư mục trong Android, Cài đặt và màn hình thiết lập thư mục tùy chỉnh.

Menu hiển thị theo từng màn hình rõ ràng: khi bạn chọn một mục, nội dung menu trước đó được **xóa khỏi màn hình**, chỉ còn tiêu đề `=== adata <phiên-bản> | Mục <số>: <tên mục> ===` và nội dung thực thi của lựa chọn hiện tại. Thực thi xong, script dừng ở dòng “Nhấn Enter để quay lại menu chính...” để bạn đọc kết quả; nhấn Enter thì màn hình lại được xóa và chỉ hiện menu chính. Các màn hình con (chọn thư mục con của Download, liệt kê thư mục trong Android, Cài đặt) cũng xóa nội dung cũ mỗi lần vẽ lại.

Muốn giữ nội dung cũ để cuộn xem lại thì tắt ở menu **13 → 12**, hoặc đặt biến môi trường `ADATA_NO_CLEAR=1`. Khi chạy không tương tác (pipe/CLI) script không in mã xóa màn hình.

## Cập nhật

Khi mở menu, `adata` tự kiểm tra bản mới trên GitHub tối đa 1 lần/ngày (lỗi mạng thì bỏ qua, không làm chậm menu). Nếu có bản mới, đầu menu hiện dòng thông báo và mục 16 đổi thành **“Cập nhật lên bản mới x.y.z”**.

- Menu mục **16**: kiểm tra, hỏi xác nhận, tải bản mới, kiểm tra `APP_VERSION` khớp và `bash -n` đạt, sao lưu bản cũ vào `~/.cache/adata/adata-<phiên-bản-cũ>.bak`, thay file nguyên tử, kiểm chứng `--version` rồi mở lại menu bằng bản mới.
- CLI: `adata update --check` (chỉ kiểm tra; mã thoát 10 nếu có bản mới), `adata update` (hỏi xác nhận), `adata update --yes`, `adata update --force` (cài lại cùng phiên bản).
- Không bao giờ hạ cấp: bản trên GitHub cũ hơn hoặc bằng bản đang dùng thì không cập nhật (trừ `--force` cài lại đúng cùng phiên bản).
- Tắt tự kiểm tra: menu **13 → 11**, hoặc biến môi trường `ADATA_NO_UPDATE_CHECK=1`. Kiểm tra tay ở mục 16 vẫn hoạt động.

## Thiết lập ADB không dây lần đầu

1. Bật Wi-Fi trên điện thoại.
2. **Cài đặt > Tùy chọn nhà phát triển > Gỡ lỗi không dây** (Wireless debugging): bật lên.
3. Vào **Gỡ lỗi không dây > Ghép nối thiết bị bằng mã ghép nối**. Màn hình hiện địa chỉ `IP:cổng` ghép nối và mã 6 số.
   - Mẹo: mở Termux dạng cửa sổ nổi/chia đôi màn hình để mã không đổi khi chuyển app.
4. Trong Termux chạy `adata`, vào **mục 3**, nhập địa chỉ ghép nối và mã 6 số.
5. Script tự tìm địa chỉ kết nối qua `adb mdns services`; nếu không tìm thấy, nhập `IP:cổng` ở màn hình chính Gỡ lỗi không dây (cổng này **khác** cổng ghép nối).

Lần sau chỉ cần **mục 4 (Kết nối lại)**. Cổng kết nối thường đổi sau khi khởi động lại hoặc tắt/bật Gỡ lỗi không dây; script tự thử tìm lại qua mDNS, nếu vẫn không được thì ghép nối lại ở mục 3.

## Thư mục con của Download

Mọi thao tác phía `Download` đều làm việc với **bất kỳ thư mục con nhiều cấp nào**, không chỉ gốc `Download`:

- Copy ra: chọn thư mục đích như `Download/apkmod/`, `Download/Game/Save/2026/`.
- Đẩy vào: chọn thư mục nguồn rồi quét/chọn file trong đó, có tùy chọn quét đệ quy.
- Sao lưu/khôi phục, theo dõi file mới, sao lưu trước khi xóa/ghi đè, xuất log: đều chọn được thư mục con.

Bộ chọn thư mục con dùng chung cho phép: liệt kê theo số (phân trang 20 mục), đi sâu nhiều cấp, quay lại thư mục cha (không lên trên `Download`), tạo thư mục con mới (kể cả đường dẫn nhiều cấp như `Game/Save/2026`), nhập đường dẫn tương đối (Enter = gốc `Download`), chọn lại thư mục đã dùng gần đây. Script nhớ thư mục gần nhất **riêng cho từng thao tác** copy ra / đẩy vào / sao lưu.

Đường dẫn tương đối chứa `..` thoát khỏi `Download` bị từ chối. Thư mục con là symlink trỏ ra ngoài `Download` sẽ có cảnh báo và cần xác nhận. Tên thư mục/file có khoảng trắng và tiếng Việt có dấu được hỗ trợ.

## File/thư mục ẩn

Từ bản **1.8.0**, file/thư mục ẩn (tên bắt đầu bằng dấu chấm, ví dụ `.nomedia`, `.thumucan`) được **hiển thị và copy được** như mục thường:

- Menu duyệt (**mục 5**), menu copy ra (**mục 7**), menu đẩy vào (**mục 8** — cả khi chỉ quét cấp hiện tại), bộ chọn thư mục con của `Download`, `adata list` và `adata find` đều hiện mục ẩn kèm nhãn `[file ẩn]` / `[thư mục ẩn]`, chọn theo số/dải/`a` (tất cả) như thường. Chỉ hai mục `.` và `..` là không hiện.
- Copy cả thư mục, sao lưu, khôi phục và theo dõi file mới cũng gồm mục ẩn bên trong.
- CLI nhập thẳng đường dẫn ẩn được:

```bash
adata pull data/com.example.app files/.thumucan --to SaoLuuAn
adata pull data/com.example.app files/.nomedia --to SaoLuuAn
adata push data/com.example.app .thumucan files --from Game/Save
```

## Menu

```text
1. Chọn thư mục làm việc trong Android
2. Kiểm tra trạng thái và chẩn đoán quyền truy cập
3. Thiết lập ADB không dây (ghép nối + kết nối)
4. Kết nối lại ADB không dây
5. Liệt kê thư mục và file (chọn theo số, phân trang)
6. Tìm file theo tên hoặc đuôi file
7. Copy file/thư mục ra thư mục con của Download
8. Đẩy file/thư mục từ thư mục con của Download vào Android
9. Sao lưu toàn bộ thư mục làm việc
10. Khôi phục từ bản sao lưu
11. Theo dõi thư mục, tự copy file mới ra thư mục con của Download
12. Đổi tên / di chuyển / xóa / quét toàn bộ APK (có xác nhận, có sao lưu trước)
13. Cài đặt (thư mục con của Download cho từng thao tác, lịch sử)
14. Xem lịch sử thao tác và log chẩn đoán
15. Hướng dẫn sử dụng và xử lý lỗi thường gặp
16. Kiểm tra cập nhật / Cập nhật lên bản mới (khi có)
0. Thoát
```

## CLI

Tham số `<thư-mục-Android>` dùng cùng cách viết như menu mục 1: `.` là gốc `Android`, `data/<package>`, `obb/<package>`, `media/<package>`, thư mục con khác, hoặc package trần để tương thích bản cũ.

```bash
adata                      # mở menu, mặc định ở Android
adata status [thư-mục-Android]
adata adb-setup
adata adb-connect
adata list [thư-mục-Android] [thư-mục-con]
adata find <thư-mục-Android> <từ-khóa> [thư-mục-con]
adata pull <thư-mục-Android> <đường-dẫn-trong-thư-mục> [--to <thư-mục-con-của-Download>]
adata push <thư-mục-Android> <file-trong-Download> [thư-mục-con-đích] [--from <thư-mục-con-của-Download>]
adata backup <thư-mục-Android> [--to <thư-mục-con-của-Download>] [--compress]
adata restore <thư-mục-Android> [--from <thư-mục-con-của-Download>] [--backup <tên-backup>]
adata watch <thư-mục-Android> [thư-mục-con] [--to <thư-mục-con-của-Download>] [--interval <giây>] [--once]
adata mv <thư-mục-Android> <cũ> <mới>
adata rm <thư-mục-Android> <đường-dẫn-1> [đường-dẫn-2 ...]
adata rm-apk <thư-mục-Android> [thư-mục-con] [--recursive] [--select 1,3,5-7 | --all] [--dry-run]
adata scan-apk [--bundles] [--show-installed] [--delete [--select 1,3,5-7 | --all]]
adata install
adata --help
adata --version
```

Ví dụ:

```bash
# Liệt kê gốc Android: data, obb, media và các thư mục khác
adata list .

# Liệt kê Android/obb/com.example.app
adata list obb/com.example.app

# Copy từ Android/media/com.example.app vào Download/Anh/2026/
adata pull media/com.example.app anh.jpg --to Anh/2026 --yes

# Tương thích bản cũ: package trần nghĩa là data/com.example.app
adata pull com.example.app files/save.dat --to Game/Save/2026 --yes

# Đẩy từ Download/Game/Save/save.dat vào Android/data/com.example.app/files/
adata push data/com.example.app save.dat files --from Game/Save --yes

# Sao lưu Android/obb/com.example.app vào Download/MyBackups/2026/
adata backup obb/com.example.app --to MyBackups/2026 --yes

# Khôi phục bản backup mới nhất trong Download/MyBackups/2026/
adata restore obb/com.example.app --from MyBackups/2026 --yes

# Xóa nhiều đường dẫn trong một lần (xác nhận XOA một lần, sao lưu chung một thư mục)
adata rm data/com.example.app files/a.apk files/b.apk

# Chỉ liệt kê APK ở cấp thư mục files, chưa xóa
adata rm-apk data/com.example.app files --dry-run

# Xóa các APK số 1, 3 và 5-7 trong danh sách quét được
adata rm-apk data/com.example.app files --select 1,3,5-7

# Quét đệ quy và xóa tất cả APK trong Android/obb/com.example.app
adata rm-apk obb/com.example.app --recursive --all --yes

# Quét toàn bộ nơi chứa APK, gom theo thư mục và xuất báo cáo
adata scan-apk

# Quét toàn bộ, gồm cả gói .apks/.xapk/.apkm và liệt kê app đã cài
adata scan-apk --bundles --show-installed

# Quét toàn bộ rồi xóa các file số 1, 3 và 5-7 trong danh sách quét
adata scan-apk --delete --select 1,3,5-7
```

### Quét toàn bộ những nơi có chứa APK

Trong menu, vào **12 → 4**. Lệnh tương đương là `adata scan-apk`. Phạm vi quét gồm:

- Toàn bộ bộ nhớ dùng chung `/sdcard`: `Download`, `Documents`, `DCIM`, `Pictures`, `Movies`, `Music`, `Android/...` và các thư mục khác.
- `Android/data`, `Android/obb`, `Android/media` qua ADB không dây nếu đã kết nối. Nếu ADB chưa kết nối, báo cáo ghi rõ `Android/data`/`Android/obb` **chưa quét được** thay vì báo thiếu file; `Android/media` vẫn thử quét trực tiếp.
- Thư mục Termux `$HOME` và các volume/thẻ nhớ ngoài trong `/storage` (bỏ qua `emulated`/`self` để không trùng `/sdcard`).
- APK của app đã cài qua `pm list packages -f` khi có ADB: gom theo `/data/app`, `/system/app`, `/product/app`... và chỉ liệt kê nơi chứa, **không xóa** bằng `scan-apk`. Thêm `--show-installed` để xem từng package/đường dẫn trên màn hình.

Kết quả gom theo thư mục chứa file, mỗi thư mục có số file và tổng dung lượng; từng file được đánh số toàn cục để chọn xóa theo dạng `1,3,5-7` hoặc `a`/`--all`. Báo cáo tự xuất vào `Download/Android/logs/apk-scan-<ngày-giờ>.txt` (đổi bằng `--export-to <thư-mục-con>`, tắt bằng `--no-export`) và luôn kèm danh sách đầy đủ APK của app đã cài. File trong thư mục sao lưu `deleted-*` của chính `adata` được bỏ qua để tránh xóa nhầm bản sao lưu.

Giới hạn: độ sâu mặc định 32 cấp (`--max-depth 1-64`), tối đa **5000 file** một lần quét và xóa tối đa **1000 file** một lần; nếu chạm giới hạn quét, báo cáo cảnh báo danh sách chưa đầy đủ. Mặc định chỉ quét `.apk`; thêm `--bundles` để gồm `.apks/.xapk/.apkm`. Khi xóa từ danh sách quét, toàn bộ file đã chọn được sao lưu chung vào một thư mục `deleted-*` trong `Download`, giữ đường dẫn tương đối theo nơi chứa, đối chiếu dung lượng/SHA-256 rồi mới xóa, trừ khi dùng `--no-backup`.

### Xóa nhiều file APK cùng lúc

Trong menu, vào **12 → 3**, nhập thư mục con chứa APK (Enter = thư mục làm việc), chọn quét chỉ cấp hiện tại hoặc đệ quy thư mục con, rồi chọn APK theo số/dải như `1,3,5-7`, nhập `a` để chọn tất cả, hoặc `0` để hủy. Menu **12 → 2** cũng nhận nhiều đường dẫn file/thư mục, mỗi dòng một đường dẫn và dòng trống để kết thúc.

Giới hạn và cách bảo vệ dữ liệu:

- Mặc định `rm-apk` chỉ quét cấp thư mục đã chọn; thêm `--recursive` mới quét thư mục con, tối đa 32 cấp.
- Chỉ nhận file `.apk` (không phân biệt hoa/thường), không gồm gói `.apks`, `.xapk` hoặc `.apkm`.
- Tối đa **1000 file APK** trong một lần quét/xóa; vượt giới hạn thì script dừng và yêu cầu thu hẹp thư mục, không xóa một phần.
- Không quét đệ quy xóa APK từ `Android`, `Android/data`, `Android/obb` hoặc `Android/media`; hãy chọn thư mục cụ thể của app hoặc thư mục chứa APK.
- `--dry-run` chỉ liệt kê. Khi dùng `--yes`, bắt buộc chỉ rõ `--all` hoặc `--select ...` để tránh vô tình xóa toàn bộ.
- Toàn bộ danh sách được kiểm chứng trước: đường dẫn không tồn tại, trùng lặp hoặc chồng nhau (thư mục cha và mục con cùng lúc) sẽ dừng trước khi xóa bất kỳ mục nào.
- Trước khi xóa, tất cả file đã chọn được sao lưu vào **một** thư mục `deleted-<ngày-giờ>` trong `Download`, giữ nguyên cấu trúc đường dẫn tương đối để file trùng tên không đè nhau và vẫn đối chiếu dung lượng/SHA-256 từng file. Nếu sao lưu lỗi, script dừng và chưa xóa mục nào. Chỉ khi bạn chủ động thêm `--no-backup` mới bỏ qua sao lưu.
- Danh sách quét chỉ gồm những file backend hiện tại liệt kê được; nếu Android/ADB chặn một thư mục con, APK trong thư mục con đó sẽ không xuất hiện để chọn.

Cờ chung: `--yes` (đồng ý tạo thư mục đích/xác nhận khi chạy không tương tác), `--overwrite` / `--rename` / `--skip` (xử lý file đích đã tồn tại khi pull), `--flat` (copy trải phẳng thay vì giữ cấu trúc thư mục con), `--no-sha256` (chỉ đối chiếu dung lượng), `--no-backup` (không sao lưu trước ghi đè/xóa — nguy hiểm, có cảnh báo). Riêng `rm-apk` có `--recursive`, `--select 1,3,5-7`, `--all` và `--dry-run`; `scan-apk` có `--delete`, `--bundles`, `--show-installed`, `--export-to`, `--no-export` và `--max-depth`.

## An toàn dữ liệu

- Validate mọi đường dẫn; chặn `..` thoát khỏi thư mục làm việc trong `Android` và thoát khỏi `Download`; không xóa/đổi tên `Android`, `Android/data`, `Android/obb` hoặc `Android/media`.
- Copy ra qua file tạm `.part`, đối chiếu dung lượng và SHA-256 (khi khả thi) rồi mới đổi tên thành file thật. File đang được app ghi dở (dung lượng còn thay đổi) sẽ bị dừng và cảnh báo.
- File đích đã tồn tại không bao giờ bị ghi đè im lặng: hỏi ghi đè / đổi tên tự động / bỏ qua.
- Đẩy vào ghi đè thì sao lưu file cũ ra `Download/Android/<thư-mục-làm-việc>/pre-overwrite-<ngày-giờ>/` trước; xóa một hoặc nhiều mục thì sao lưu tất cả vào cùng một thư mục `Download/Android/<thư-mục-làm-việc>/deleted-<ngày-giờ>/`, giữ nguyên cấu trúc đường dẫn, rồi mới xóa sau khi gõ `XOA` (xóa một mục vẫn có thể gõ lại tên file/thư mục).
- Khôi phục sao lưu trạng thái hiện tại thành `pre-restore-<ngày-giờ>/` trước, không xóa file thừa trong thư mục đích.
- Hãy đóng app đích trước khi đẩy/khôi phục dữ liệu của nó, nếu không app có thể ghi đè ngược lại.

## Dữ liệu của adata

```text
~/.config/adata/config            cấu hình (thư mục làm việc, khoảng quét)
~/.config/adata/targets           thư mục Android đã dùng gần đây
~/.config/adata/packages          package bản cũ, chỉ để hiện thành data/<package>
~/.config/adata/recent_pull       thư mục con đích copy ra gần đây
~/.config/adata/recent_push       thư mục con nguồn đẩy vào gần đây
~/.config/adata/recent_backup     thư mục con sao lưu gần đây
~/.config/adata/adb_address       IP:cổng kết nối ADB (chmod 600, không có mã ghép nối)
~/.local/share/adata/history.tsv  lịch sử thao tác
~/.cache/adata/                   log và trạng thái theo dõi
```

## Lỗi thường gặp

- **Ghép nối thất bại:** mã hết hạn/đổi nhanh, hoặc nhập cổng kết nối thay vì cổng ghép nối. Lấy mã mới ở màn hình “Ghép nối bằng mã” rồi thử lại; giữ Termux dạng cửa sổ nổi/chia đôi.
- **Kết nối lại thất bại sau khởi động lại:** cổng kết nối đã đổi. Chạy mục 4 (tự tìm qua mDNS); nếu vẫn không được, ghép nối lại ở mục 3. Kiểm tra Wi-Fi còn bật và Gỡ lỗi không dây còn bật.
- **Không thấy thư mục của app:** app chưa cài, chưa chạy lần nào, hoặc sai tên package/nhánh `data`/`obb`/`media`. Mở app đó một lần rồi kiểm tra lại ở mục 2.
- **Android chặn đọc trực tiếp:** bình thường từ Android 11. Dùng ADB không dây (mục 3).
- **Chưa cài adb:** chạy `pkg install android-tools`.
- **Không ghi được Download:** chạy `termux-setup-storage` và cấp quyền bộ nhớ cho Termux.
- **File copy ra thiếu/hỏng:** app đích đang ghi file. Đóng app rồi copy lại.
- **Nén sao lưu không được:** cài `pkg install tar`; sao lưu dạng thư mục vẫn hoạt động bình thường.

## Gỡ cài đặt

```bash
rm -f ~/.local/bin/adata
hash -r
# Xóa luôn cấu hình/lịch sử nếu muốn:
rm -rf ~/.config/adata ~/.local/share/adata ~/.cache/adata
```

## Kiểm thử

```bash
bash tests/run_tests.sh
```

Bộ test tự tạo thư mục `Android` gồm `data`/`obb`/`media`/thư mục tùy chỉnh + `Download` giả lập và một `adb` stub (pair/connect/mdns/devices/get-state/shell/pull/push) trong thư mục tạm, kiểm tra cả backend trực tiếp lẫn ADB, thư mục con lồng sâu, tên tiếng Việt, file trùng, xóa nhiều đường dẫn, quét/chọn/xóa nhiều APK (dry-run, chọn số, đệ quy, giới hạn 1000, chặn quét đệ quy thư mục hệ thống, sao lưu giữ cấu trúc), quét toàn bộ nơi chứa APK (bộ nhớ dùng chung, Android/data|obb|media qua ADB, Termux, thẻ nhớ, app đã cài, xuất báo cáo, xóa từ danh sách quét), chặn `..`, chặn xóa/đổi tên/sao lưu/khôi phục thư mục hệ thống, watch, menu và `install.sh`. Đây là test giả lập trên máy tính, **chưa thay thế test trên điện thoại thật**.

Checklist test trên điện thoại thật, theo thứ tự:

1. `adata --version` đúng phiên bản đã cài; `grep APP_VERSION ~/.local/bin/adata` khớp.
2. Mục 2 chẩn đoán: Android, storage, adb, trạng thái kết nối, thư mục làm việc.
3. Mục 3 ghép nối ADB không dây bằng mã 6 số, kết nối thành công.
4. Mục 5 liệt kê gốc `Android`, rồi đi vào `data`, `obb`, `media` và một thư mục app thật.
5. Copy thử một file nhỏ ra thư mục con, ví dụ `Download/Game/Save/`, đối chiếu dung lượng/SHA-256 trong thông báo.
6. Đẩy thử một file nhỏ từ thư mục con đó vào thư mục app đã chọn, kiểm tra lại bằng mục 5.
7. Sao lưu vào một thư mục con tùy chọn và xem `backup-info.txt`.
8. Vào mục 12 → 3 với một thư mục chứa vài file `.apk` thử: kiểm tra danh sách/dung lượng, chọn một phần theo số, xác nhận `XOA`, rồi kiểm tra file đã xóa và bản sao lưu `deleted-*` trong `Download`.
9. Vào mục 12 → 4 để quét toàn bộ nơi chứa APK: kiểm tra các nguồn đã quét/chưa quét được, báo cáo trong `Download/Android/logs/`, rồi chọn `0` để không xóa hoặc chọn một vài file thử và xác nhận `XOA`.
