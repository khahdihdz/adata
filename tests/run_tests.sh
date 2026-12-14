#!/usr/bin/env bash
# Test adata bằng môi trường giả lập: thư mục Android/data + Download tạm,
# adb stub tự tạo trong thư mục tạm. Không cần điện thoại thật.
set -u

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
ADATA="$ROOT_DIR/adata.sh"
PASS=0; FAIL=0; FAILED_NAMES=""

ok()   { PASS=$((PASS+1)); printf 'ok %d - %s\n' "$((PASS+FAIL))" "$1"; }
bad()  { FAIL=$((FAIL+1)); FAILED_NAMES="$FAILED_NAMES
  - $1"; printf 'FAIL %d - %s\n' "$((PASS+FAIL))" "$1"; }
check() { # check "tên" lệnh...
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$name"; else bad "$name"; fi
}
check_not() {
  local name="$1"; shift
  if "$@" >/dev/null 2>&1; then bad "$name"; else ok "$name"; fi
}
contains() { grep -Fq -- "$2" "$1"; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

# ---------- Môi trường giả lập ----------
export HOME="$TMP/home"
export ADATA_DOWNLOAD_ROOT="$TMP/Download"
export ADATA_ANDROID_DATA_ROOT="$TMP/Android/data"
export ADATA_STABLE_WAIT=0
export ADATA_NO_UPDATE_CHECK=1  # test không gọi mạng thật; mục update tự bật lại khi cần
PKG="com.example.app"
mkdir -p "$HOME" "$ADATA_DOWNLOAD_ROOT" "$ADATA_ANDROID_DATA_ROOT/$PKG/files/sub" \
         "$ADATA_ANDROID_DATA_ROOT/$PKG/empty dir"
printf 'save-data-v1' > "$ADATA_ANDROID_DATA_ROOT/$PKG/files/save.dat"
printf 'nested-data'  > "$ADATA_ANDROID_DATA_ROOT/$PKG/files/sub/nested.txt"
printf 'tieng viet'   > "$ADATA_ANDROID_DATA_ROOT/$PKG/files/sub/file có dấu.txt"
printf 'watch-me'     > "$ADATA_ANDROID_DATA_ROOT/$PKG/files/watch.txt"

# ---------- adb stub ----------
MOCKBIN="$TMP/mockbin"
export MOCK_ADB_STATE="$TMP/mock-adb-state"
mkdir -p "$MOCKBIN" "$MOCK_ADB_STATE"
cat > "$MOCKBIN/adb" <<'STUB'
#!/usr/bin/env bash
# adb giả lập: pair/connect/mdns/devices/get-state/shell/pull/push/version
STATE="${MOCK_ADB_STATE:?}"
mkdir -p "$STATE"
cmd="${1:-}"
case "$cmd" in
  version) echo "Android Debug Bridge version 1.0.41 (mock)" ;;
  pair)
    addr="${2:-}"; code="${3:-}"
    if [ "$code" = "123456" ]; then
      echo "Successfully paired to $addr"
      touch "$STATE/paired"
      exit 0
    fi
    echo "Failed: Unable to start pairing client" >&2
    exit 1 ;;
  connect)
    addr="${2:-}"
    if [ -n "${MOCK_ADB_CONNECT_FAIL:-}" ]; then
      echo "failed to connect to $addr" >&2; exit 1
    fi
    echo "connected to $addr"
    printf '%s' "$addr" > "$STATE/connected"
    exit 0 ;;
  disconnect) rm -f "$STATE/connected"; echo "disconnected" ;;
  mdns)
    if [ "${2:-}" = "services" ]; then
      echo "List of discovered mdns services"
      if [ -n "${MOCK_MDNS:-}" ]; then
        echo "adb-mock	_adb-tls-connect._tcp	192.168.1.5:42001"
      fi
    fi ;;
  devices)
    echo "List of devices attached"
    if [ -f "$STATE/connected" ]; then
      printf '%s\tdevice\n' "$(cat "$STATE/connected")"
    fi ;;
  get-state)
    if [ -n "${MOCK_ADB_OFFLINE:-}" ]; then echo "offline"; exit 1; fi
    if [ -f "$STATE/connected" ]; then echo "device"; exit 0; fi
    echo "error: no devices/emulators found" >&2; exit 1 ;;
  shell)
    shift
    # Ghép các tham số thành một lệnh shell như adb thật.
    joined="$*"
    bash -c "$joined" ;;
  pull)
    src="${2:-}"; dst="${3:-}"
    if [ -n "${MOCK_ADB_PULL_FAIL:-}" ]; then echo "adb: error: failed to copy" >&2; exit 1; fi
    cp -r "$src" "$dst" ;;
  push)
    src="${2:-}"; dst="${3:-}"
    if [ -n "${MOCK_ADB_PUSH_FAIL:-}" ]; then echo "adb: error: failed to copy" >&2; exit 1; fi
    cp -r "$src" "$dst" ;;
  *) echo "mock adb: unknown command $cmd" >&2; exit 1 ;;
esac
STUB
chmod +x "$MOCKBIN/adb"
export PATH="$MOCKBIN:$PATH"

run() { bash "$ADATA" "$@"; }
OUT="$TMP/out.txt"

# ---------- Cơ bản ----------
run --version > "$OUT" 2>&1; check "--version in 1.4.2" contains "$OUT" "adata 1.4.2"
run --help > "$OUT" 2>&1; check "--help có pull --to thư mục con" contains "$OUT" "--to Game/Save/2026"
check_not "package sai bị từ chối" run pull "../etc" files/save.dat --to X --yes
check_not "package có khoảng trắng bị từ chối" run list "com example.app"
run status "$PKG" > "$OUT" 2>&1
check "status direct: đọc được" contains "$OUT" "ĐỌC ĐƯỢC"
check "status kết luận backend trực tiếp" contains "$OUT" "backend Trực tiếp"
run list "$PKG" files > "$OUT" 2>&1
check "list thấy save.dat" contains "$OUT" "save.dat"
run list "$PKG" "empty dir" > "$OUT" 2>&1
check "list thư mục rỗng báo rõ" contains "$OUT" "Thư mục rỗng"
check_not "list package không tồn tại thất bại" env ADATA_BACKEND=direct bash "$ADATA" list com.not.exist.app
run find "$PKG" ".txt" > "$OUT" 2>&1
check "find theo đuôi .txt" contains "$OUT" "nested.txt"
run find "$PKG" "có dấu" > "$OUT" 2>&1
check "find tên tiếng Việt có dấu" contains "$OUT" "file có dấu.txt"

# ---------- Pull vào thư mục con lồng sâu ----------
run pull "$PKG" files/save.dat --to Game/Save/2026 --yes > "$OUT" 2>&1
check "pull --to Game/Save/2026 tạo đúng file" test -f "$ADATA_DOWNLOAD_ROOT/Game/Save/2026/save.dat"
check "pull nội dung khớp" contains "$ADATA_DOWNLOAD_ROOT/Game/Save/2026/save.dat" "save-data-v1"
check "pull đối chiếu SHA-256" contains "$OUT" "SHA-256 khớp"
run pull "$PKG" files --to Nested/Backup --yes --overwrite > "$OUT" 2>&1
check "pull thư mục giữ cấu trúc con" test -f "$ADATA_DOWNLOAD_ROOT/Nested/Backup/files/sub/nested.txt"
check "pull giữ file tiếng Việt" test -f "$ADATA_DOWNLOAD_ROOT/Nested/Backup/files/sub/file có dấu.txt"
# Xung đột file đích
printf 'old' > "$ADATA_DOWNLOAD_ROOT/Game/Save/2026/save.dat"
check_not "pull trùng file không cờ + không tty thì thất bại" run pull "$PKG" files/save.dat --to Game/Save/2026 --yes
run pull "$PKG" files/save.dat --to Game/Save/2026 --yes --skip > "$OUT" 2>&1
check "pull --skip giữ file cũ" contains "$ADATA_DOWNLOAD_ROOT/Game/Save/2026/save.dat" "old"
run pull "$PKG" files/save.dat --to Game/Save/2026 --yes --rename > "$OUT" 2>&1
check "pull --rename tạo file hậu tố thời gian" bash -c "ls '$ADATA_DOWNLOAD_ROOT/Game/Save/2026'/save-*.dat >/dev/null 2>&1"
run pull "$PKG" files/save.dat --to Game/Save/2026 --yes --overwrite > "$OUT" 2>&1
check "pull --overwrite ghi đè đúng nội dung" contains "$ADATA_DOWNLOAD_ROOT/Game/Save/2026/save.dat" "save-data-v1"
check_not "pull --to .. thoát Download bị chặn" run pull "$PKG" files/save.dat --to ../escape --yes
check_not "pull --to tuyệt đối ngoài Download bị chặn" run pull "$PKG" files/save.dat --to /etc --yes
check_not "pull đường dẫn .. trong package bị chặn" run pull "$PKG" ../save.dat --to X --yes
check "recent pull nhớ thư mục con" contains "$HOME/.config/adata/recent_pull" "Game/Save/2026"

# Symlink thoát Download
mkdir -p "$TMP/outside"
ln -s "$TMP/outside" "$ADATA_DOWNLOAD_ROOT/linkout"
check_not "pull qua symlink thoát Download không xác nhận bị chặn" run pull "$PKG" files/save.dat --to linkout/sub --overwrite
run pull "$PKG" files/save.dat --to linkout/sub --yes --overwrite > "$OUT" 2>&1
check "pull qua symlink thoát Download có --yes (xác nhận tường minh) thì được" test -f "$TMP/outside/sub/save.dat"
check "pull qua symlink có cảnh báo rõ ràng" contains "$OUT" "symlink trỏ ra ngoài Download"

# ---------- Push từ thư mục con ----------
mkdir -p "$ADATA_DOWNLOAD_ROOT/Game/Save"
printf 'save-data-v2' > "$ADATA_DOWNLOAD_ROOT/Game/Save/save.dat"
run push "$PKG" save.dat files --from Game/Save --yes > "$OUT" 2>&1
check "push --from Game/Save vào files/" contains "$ADATA_ANDROID_DATA_ROOT/$PKG/files/save.dat" "save-data-v2"
check "push sao lưu file cũ trước ghi đè" bash -c "find '$ADATA_DOWNLOAD_ROOT/AndroidData/$PKG' -name 'save.dat' -path '*pre-overwrite*' | grep -q ."
check "recent push nhớ thư mục con nguồn" contains "$HOME/.config/adata/recent_push" "Game/Save"
check_not "push file không tồn tại thất bại" run push "$PKG" khong-co.dat files --from Game/Save --yes
check_not "push --from .. bị chặn" run push "$PKG" save.dat files --from ../outside --yes
# Push cả thư mục con
mkdir -p "$ADATA_DOWNLOAD_ROOT/ModPack/data"
printf 'modfile' > "$ADATA_DOWNLOAD_ROOT/ModPack/data/mod.txt"
run push "$PKG" ModPack files --yes > "$OUT" 2>&1
check "push thư mục giữ cấu trúc" contains "$ADATA_ANDROID_DATA_ROOT/$PKG/files/ModPack/data/mod.txt" "modfile"

# ---------- Backup / Restore trong thư mục con ----------
run backup "$PKG" --to MyBackups/2026 --yes > "$OUT" 2>&1
check "backup --to thư mục con lồng sâu" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/MyBackups/2026'/backup-* >/dev/null 2>&1"
BAK_DIR="$(ls -d "$ADATA_DOWNLOAD_ROOT/MyBackups/2026"/backup-* | head -n 1)"
check "backup có backup-info.txt" test -f "$BAK_DIR/backup-info.txt"
check "backup-info ghi package" contains "$BAK_DIR/backup-info.txt" "package=$PKG"
check "backup chứa file lồng sâu" test -f "$BAK_DIR/files/sub/nested.txt"
printf 'save-data-v3-sau-backup' > "$ADATA_ANDROID_DATA_ROOT/$PKG/files/save.dat"
run restore "$PKG" --from MyBackups/2026 --yes > "$OUT" 2>&1
check "restore từ thư mục con khôi phục nội dung" contains "$ADATA_ANDROID_DATA_ROOT/$PKG/files/save.dat" "save-data-v2"
check "restore sao lưu trạng thái hiện tại trước" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/MyBackups/2026'/pre-restore-* >/dev/null 2>&1"
check "recent backup nhớ thư mục con" contains "$HOME/.config/adata/recent_backup" "MyBackups/2026"
run backup "$PKG" --to MyBackups/2026 --yes --compress > "$OUT" 2>&1
check "backup --compress tạo tar.gz" bash -c "ls '$ADATA_DOWNLOAD_ROOT/MyBackups/2026'/*.tar.gz >/dev/null 2>&1"

# ---------- Watch ----------
run watch "$PKG" files --to Watched/Nested --interval 0 --once --yes > "$OUT" 2>&1
check "watch --once copy file vào thư mục con đích" test -f "$ADATA_DOWNLOAD_ROOT/Watched/Nested/files/watch.txt"
run watch "$PKG" files --to Watched/Nested --interval 0 --once --yes > "$OUT" 2>&1
check "watch lần 2 không copy trùng" contains "$OUT" "đã copy 0 file"

# ---------- mv / rm ----------
run mv "$PKG" files/sub/nested.txt files/sub/renamed.txt --yes > "$OUT" 2>&1
check "mv đổi tên trong package" test -f "$ADATA_ANDROID_DATA_ROOT/$PKG/files/sub/renamed.txt"
check_not "mv gốc package bị chặn" run mv "$PKG" . files --yes
check_not "rm gốc package bị chặn" run rm "$PKG" . --yes
check_not "rm .. bị chặn" run rm "$PKG" ../files --yes
printf 'XOA\n' | run rm "$PKG" files/watch.txt > "$OUT" 2>&1
check "rm xác nhận XOA xóa được" bash -c "test ! -e '$ADATA_ANDROID_DATA_ROOT/$PKG/files/watch.txt'"
check "rm sao lưu trước khi xóa" bash -c "find '$ADATA_DOWNLOAD_ROOT/AndroidData/$PKG' -name 'watch.txt' -path '*deleted-*' | grep -q ."
printf 'sai\n' | run rm "$PKG" files/save.dat > "$OUT" 2>&1
check "rm xác nhận sai thì không xóa" test -f "$ADATA_ANDROID_DATA_ROOT/$PKG/files/save.dat"

# ---------- Menu smoke test ----------
printf '15\n0\n' | run > "$OUT" 2>&1
check "menu hiển thị mục 7 thư mục con Download" contains "$OUT" "Copy file/thư mục ra thư mục con của Download"
check "menu mục 15 hướng dẫn" contains "$OUT" "Hướng dẫn nhanh"
printf '1\n%s\n2\nn\n0\n' "$PKG" | run > "$OUT" 2>&1
check "menu chọn package + trạng thái" contains "$OUT" "Package hiện tại: $PKG"
# Bộ chọn thư mục con: vào Game -> Save -> chọn hiện tại, qua menu cài đặt mục 1
printf '13\n1\n1\ni\nGame/Save/2026\n0\n0\n0\n' | run > "$OUT" 2>&1
check "bộ chọn thư mục con nhập đường dẫn tương đối" contains "$OUT" "Download/Game/Save/2026"

# Đường dẫn gốc package (rỗng / ".")
run list "$PKG" > "$OUT" 2>&1
check "list gốc package không cần thư mục con" contains "$OUT" "files"
run pull "$PKG" . --to WholePkg --yes --overwrite > "$OUT" 2>&1
check "pull toàn bộ package bằng dấu chấm" test -f "$ADATA_DOWNLOAD_ROOT/WholePkg/$PKG/files/save.dat"
printf 'root-push' > "$ADATA_DOWNLOAD_ROOT/root.txt"
run push "$PKG" root.txt --yes > "$OUT" 2>&1
check "push vào gốc package không cần thư mục đích" contains "$ADATA_ANDROID_DATA_ROOT/$PKG/root.txt" "root-push"

# ---------- install.sh ----------
FAKE_HOME="$TMP/fake-home"; mkdir -p "$FAKE_HOME"
HOME="$FAKE_HOME" bash "$ROOT_DIR/install.sh" > "$OUT" 2>&1
check "install.sh cài vào ~/.local/bin/adata" test -x "$FAKE_HOME/.local/bin/adata"
check "install.sh đọc lại APP_VERSION" contains "$OUT" "Đã cài adata 1.4.2"
check "install.sh nhắc hash -r" contains "$OUT" "hash -r"
HOME="$FAKE_HOME" bash "$FAKE_HOME/.local/bin/adata" --version > "$OUT" 2>&1
check "bản đã cài chạy --version" contains "$OUT" "adata 1.4.2"
# install.sh qua curl pipe: không có adata.sh cạnh nó thì tải từ URL (mock bằng file://)
FAKE_HOME2="$TMP/fake-home2"; mkdir -p "$FAKE_HOME2"
HOME="$FAKE_HOME2" ADATA_INSTALL_URL="file://$ROOT_DIR/adata.sh" bash -s < "$ROOT_DIR/install.sh" > "$OUT" 2>&1
check "install.sh qua pipe tải adata.sh từ URL rồi cài" test -x "$FAKE_HOME2/.local/bin/adata"
check "install.sh qua pipe đúng phiên bản" contains "$OUT" "Đã cài adata 1.4.2"
check "VERSION khớp APP_VERSION" contains "$ROOT_DIR/VERSION" "1.4.2"

# ---------- Backend ADB (mock) ----------
export ADATA_BACKEND=adb
rm -rf "$MOCK_ADB_STATE"; mkdir -p "$MOCK_ADB_STATE"
# Ghép nối sai mã
printf '192.168.1.5:37001\n999999\n' | run adb-setup > "$OUT" 2>&1
check "adb-setup sai mã báo lỗi + cách khắc phục" contains "$OUT" "Ghép nối thất bại"
# Ghép nối đúng, không mDNS -> nhập địa chỉ kết nối tay
printf '192.168.1.5:37001\n123456\n192.168.1.5:42001\n' | run adb-setup > "$OUT" 2>&1
check "adb-setup ghép nối + kết nối thành công" contains "$OUT" "Kiểm chứng ADB shell: OK"
check "lưu địa chỉ kết nối" contains "$HOME/.config/adata/adb_address" "192.168.1.5:42001"
PERM="$(stat -c %a "$HOME/.config/adata/adb_address")"
check "adb_address chmod 600" test "$PERM" = "600"
check_not "mã ghép nối không nằm trong config/history/log" grep -R "123456" "$HOME/.config/adata" "$HOME/.local/share/adata" "$HOME/.cache/adata"
run adb-connect > "$OUT" 2>&1
check "adb-connect khi đã kết nối" contains "$OUT" "đã kết nối sẵn"
run list "$PKG" files > "$OUT" 2>&1
check "list qua ADB" contains "$OUT" "save.dat"
run pull "$PKG" files/save.dat --to Adb/Nested --yes --overwrite > "$OUT" 2>&1
check "pull qua ADB vào thư mục con" test -f "$ADATA_DOWNLOAD_ROOT/Adb/Nested/save.dat"
mkdir -p "$ADATA_DOWNLOAD_ROOT/AdbUp"
printf 'adb-push-data' > "$ADATA_DOWNLOAD_ROOT/AdbUp/up.txt"
run push "$PKG" up.txt files --from AdbUp --yes > "$OUT" 2>&1
check "push qua ADB từ thư mục con" contains "$ADATA_ANDROID_DATA_ROOT/$PKG/files/up.txt" "adb-push-data"
run backup "$PKG" --to AdbBackups --yes > "$OUT" 2>&1
check "backup qua ADB vào thư mục con" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/AdbBackups'/backup-* >/dev/null 2>&1"
# mDNS discovery: xóa trạng thái kết nối + địa chỉ đã lưu, bật MOCK_MDNS
rm -f "$MOCK_ADB_STATE/connected" "$HOME/.config/adata/adb_address"
MOCK_MDNS=1 run adb-connect > "$OUT" 2>&1
check "adb-connect tự tìm qua mDNS" contains "$OUT" "Kết nối ADB thành công: 192.168.1.5:42001"
# Pull thất bại qua ADB không báo thành công giả
check_not "adb pull thất bại thì mã thoát khác 0" env MOCK_ADB_PULL_FAIL=1 bash "$ADATA" pull "$PKG" files/save.dat --to Adb/Fail --yes --overwrite
check "adb pull thất bại không để file đích giả" bash -c "test ! -e '$ADATA_DOWNLOAD_ROOT/Adb/Fail/save.dat'"
unset ADATA_BACKEND

# ---------- Thiếu adb ----------
check_not "thiếu adb + backend adb thì thất bại rõ ràng" env ADATA_BACKEND=adb ADATA_ADB_BIN=/nonexistent/adb bash "$ADATA" list "$PKG"
env ADATA_BACKEND=adb ADATA_ADB_BIN=/nonexistent/adb bash "$ADATA" list "$PKG" > "$OUT" 2>&1 || true
check "thiếu adb gợi ý pkg install android-tools" contains "$OUT" "pkg install android-tools"

# ---------- Cập nhật bản mới (mock GitHub bằng file://) ----------
UPD_DIR="$TMP/update-mock"; mkdir -p "$UPD_DIR"
printf '1.5.0\n' > "$UPD_DIR/VERSION"
sed 's/^APP_VERSION="1.4.2"/APP_VERSION="1.5.0"/' "$ADATA" > "$UPD_DIR/adata.sh"
cp "$ADATA" "$UPD_DIR/adata-installed"
export ADATA_UPDATE_VERSION_URL="file://$UPD_DIR/VERSION"
export ADATA_UPDATE_SCRIPT_URL="file://$UPD_DIR/adata.sh"
export ADATA_SELF_PATH="$UPD_DIR/adata-installed"
run update --check > "$OUT" 2>&1; UPD_RC=$?
check "update --check báo có bản mới (mã thoát 10)" test "$UPD_RC" = "10"
check "update --check hiện phiên bản mới" contains "$OUT" "Có bản mới: adata 1.5.0"
run update --yes > "$OUT" 2>&1
check "update --yes cập nhật thành công" contains "$OUT" "Đã cập nhật adata 1.4.2 -> 1.5.0"
check "file đã cập nhật đúng APP_VERSION mới" contains "$UPD_DIR/adata-installed" 'APP_VERSION="1.5.0"'
check "bản cũ được sao lưu" test -f "$HOME/.cache/adata/adata-1.4.2.bak"
printf '1.0.0\n' > "$UPD_DIR/VERSION"
run update --yes > "$OUT" 2>&1
check "không hạ cấp khi GitHub cũ hơn" contains "$OUT" "Không cập nhật, không hạ cấp"
check "file giữ nguyên sau khi từ chối hạ cấp" contains "$UPD_DIR/adata-installed" 'APP_VERSION="1.5.0"'
printf '1.4.0\n' > "$UPD_DIR/VERSION"
run update --check > "$OUT" 2>&1; UPD_RC=$?
check "update --check khi đã mới nhất (mã thoát 0)" test "$UPD_RC" = "0"
# Menu hiện mục 16 + thông báo bản mới từ cache
printf '%s 9.9.9\n' "$(date +%s)" > "$HOME/.cache/adata/update_check"
printf '0\n' | env -u ADATA_NO_UPDATE_CHECK bash "$ADATA" > "$OUT" 2>&1
check "menu hiện thông báo có bản mới" contains "$OUT" "Có bản mới: adata 9.9.9"
check "menu mục 16 là cập nhật lên bản mới" contains "$OUT" "16. Cập nhật lên bản mới 9.9.9"
unset ADATA_UPDATE_VERSION_URL ADATA_UPDATE_SCRIPT_URL ADATA_SELF_PATH

# ---------- Hiển thị menu: xóa nội dung cũ, chỉ hiện lựa chọn hiện tại ----------
printf '15\n0\n' | env ADATA_FORCE_CLEAR=1 bash "$ADATA" > "$OUT" 2>&1
check "chọn mục menu thì xóa màn hình (mã ESC[2J)" grep -Fq "$(printf '\033[2J')" "$OUT"
check "chỉ hiện tiêu đề lựa chọn hiện tại" contains "$OUT" "Mục 15: Hướng dẫn sử dụng"
printf '15\n0\n' | env ADATA_FORCE_CLEAR=1 ADATA_NO_CLEAR=1 bash "$ADATA" > "$OUT" 2>&1
check_not "ADATA_NO_CLEAR=1 thì không xóa màn hình" grep -Fq "$(printf '\033[2J')" "$OUT"
printf '99\n0\n' | env ADATA_FORCE_CLEAR=1 bash "$ADATA" > "$OUT" 2>&1
check "mục không hợp lệ báo rõ phạm vi 0-16" contains "$OUT" "Chọn số từ 0 đến 16"
printf '13\n12\n0\n0\n' | run > "$OUT" 2>&1
check "menu 13->12 tắt xóa màn hình" contains "$HOME/.config/adata/config" "clear_screen=0"
printf '13\n12\n0\n0\n' | run > "$OUT" 2>&1
check "menu 13->12 bật lại xóa màn hình" contains "$HOME/.config/adata/config" "clear_screen=1"

# ---------- Logo ----------
printf '0\n' | env ADATA_COLUMNS=80 bash "$ADATA" > "$OUT" 2>&1
check "menu hiện logo ADATA khối lớn" contains "$OUT" "███████ ██   ██ ███████"
check "logo kèm dòng giới thiệu rõ ràng" contains "$OUT" "Android/data trong Termux"
printf '0\n' | env ADATA_COLUMNS=30 bash "$ADATA" > "$OUT" 2>&1
check "màn hình hẹp hiện logo gọn không vỡ dòng" contains "$OUT" "=== ADATA ==="
run --help > "$OUT" 2>&1
check "--help cũng hiện logo" contains "$OUT" "███████ ██   ██ ███████"
check "README gắn logo SVG" contains "$ROOT_DIR/README.md" "assets/logo.svg"
check "file logo SVG tồn tại và có chữ ADATA" contains "$ROOT_DIR/assets/logo.svg" "ADATA"

# ---------- Thiết lập thư mục tùy chỉnh ----------
run config set pull 'Custom/{package}/Save' > "$OUT" 2>&1
check "config set pull lưu mẫu {package}" contains "$HOME/.config/adata/config" "folder_pull=Custom/{package}/Save"
run config show > "$OUT" 2>&1
check "config show hiện thư mục tùy chỉnh đã thay package" contains "$OUT" "Download/Custom/$PKG/Save"
run pull "$PKG" files/save.dat --yes --overwrite > "$OUT" 2>&1
check "pull không --to dùng thư mục tùy chỉnh" test -f "$ADATA_DOWNLOAD_ROOT/Custom/$PKG/Save/save.dat"
check_not "config set chặn .. thoát Download" run config set pull ../outside
check_not "config set purpose sai bị từ chối" run config set khong-co Game
run config set backup MyBackups > "$OUT" 2>&1
run backup "$PKG" --yes > "$OUT" 2>&1
check "backup không --to dùng thư mục tùy chỉnh" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/MyBackups'/backup-* >/dev/null 2>&1"
printf '13\n1\n2\nNhap/Tay/{package}\n0\n0\n' | run > "$OUT" 2>&1
check "menu 13 nhập tay thư mục tùy chỉnh" contains "$HOME/.config/adata/config" "folder_pull=Nhap/Tay/{package}"
run config reset pull > "$OUT" 2>&1
check_not "config reset pull xóa thiết lập" grep -q "^folder_pull=" "$HOME/.config/adata/config"
printf '13\n8\ny\n0\n0\n' | run > "$OUT" 2>&1
check_not "menu 13->8 đặt lại tất cả thư mục" grep -q "^folder_backup=" "$HOME/.config/adata/config"

# ---------- Logo ở tất cả menu lựa chọn ----------
printf '13\n0\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở menu chính + Cài đặt + quay lại menu chính" bash -c "[ \"\$(grep -c 'Android/data trong Termux' '$OUT')\" -ge 3 ]"
printf '13\n1\n0\n0\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở màn hình thiết lập thư mục tùy chỉnh" contains "$OUT" "Thiết lập thư mục: Copy ra (đích)"
printf '13\n1\n1\n0\n0\n0\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở bộ chọn thư mục con" bash -c "[ \"\$(grep -c 'Android/data trong Termux' '$OUT')\" -ge 4 ]"
printf '2\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở màn hình từng mục menu" bash -c "[ \"\$(grep -c 'Android/data trong Termux' '$OUT')\" -ge 2 ]"

printf '0\n' | run > "$OUT" 2>&1
check_not "menu chính không còn dòng Shizuku" grep -qi "shizuku" "$OUT"
printf '13\n0\n0\n' | run > "$OUT" 2>&1
check_not "menu Cài đặt không còn dòng Shizuku" grep -qi "shizuku" "$OUT"

# ---------- Tổng kết ----------
printf '\n=== Kết quả test: %d pass, %d fail (tổng %d) ===\n' "$PASS" "$FAIL" "$((PASS+FAIL))"
if [ "$FAIL" -ne 0 ]; then
  printf 'Test thất bại:%s\n' "$FAILED_NAMES"
  exit 1
fi
exit 0
