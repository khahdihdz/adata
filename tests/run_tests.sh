#!/usr/bin/env bash
# Test adata bằng môi trường giả lập: thư mục Android (data/obb/media/tùy chỉnh) + Download tạm,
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
export ADATA_ANDROID_ROOT="$TMP/Android"
export ADATA_STABLE_WAIT=0
export ADATA_NO_UPDATE_CHECK=1  # test không gọi mạng thật; mục update tự bật lại khi cần
PKG="com.example.app"
mkdir -p "$HOME" "$ADATA_DOWNLOAD_ROOT" "$ADATA_ANDROID_ROOT/data/$PKG/files/sub" \
         "$ADATA_ANDROID_ROOT/data/$PKG/empty dir" "$ADATA_ANDROID_ROOT/obb/$PKG" \
         "$ADATA_ANDROID_ROOT/media/$PKG" "$ADATA_ANDROID_ROOT/MyFolder" "$ADATA_ANDROID_ROOT/A&B" "$ADATA_ANDROID_ROOT/-dash"
printf 'save-data-v1' > "$ADATA_ANDROID_ROOT/data/$PKG/files/save.dat"
printf 'nested-data'  > "$ADATA_ANDROID_ROOT/data/$PKG/files/sub/nested.txt"
printf 'tieng viet'   > "$ADATA_ANDROID_ROOT/data/$PKG/files/sub/file có dấu.txt"
printf 'watch-me'     > "$ADATA_ANDROID_ROOT/data/$PKG/files/watch.txt"
printf 'obb-data'     > "$ADATA_ANDROID_ROOT/obb/$PKG/main.obb"
printf 'media-data'   > "$ADATA_ANDROID_ROOT/media/$PKG/pic.txt"
printf 'custom-data'  > "$ADATA_ANDROID_ROOT/MyFolder/a.txt"
printf 'amp-data'     > "$ADATA_ANDROID_ROOT/A&B/a.txt"
printf 'dash-data'    > "$ADATA_ANDROID_ROOT/-dash/a.txt"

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
    if [ "$joined" = "pm list packages -f" ]; then
      echo "package:/data/app/com.example.app/base.apk=com.example.app"
      echo "package:/system/app/Settings/Settings.apk=com.android.settings"
      exit 0
    fi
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
run --version > "$OUT" 2>&1; check "--version in 1.8.0" contains "$OUT" "adata 1.8.0"
run --help > "$OUT" 2>&1; check "--help có pull --to thư mục con" contains "$OUT" "--to Game/Save/2026"
check "--help có rm-apk xóa nhiều APK" contains "$OUT" "adata rm-apk"
check "--help có scan-apk quét toàn bộ" contains "$OUT" "adata scan-apk"
check_not "thư mục Android chứa .. bị từ chối" run pull "../etc" files/save.dat --to X --yes
check_not "đường dẫn tuyệt đối ngoài Android bị từ chối" run list "/etc"
run status "$PKG" > "$OUT" 2>&1
check "status direct: đọc được" contains "$OUT" "ĐỌC ĐƯỢC"
check "status kết luận backend trực tiếp" contains "$OUT" "backend Trực tiếp"
run list "$PKG" files > "$OUT" 2>&1
check "list thấy save.dat" contains "$OUT" "save.dat"
run list "$PKG" "empty dir" > "$OUT" 2>&1
check "list thư mục rỗng báo rõ" contains "$OUT" "Thư mục rỗng"
check_not "list data/<package> không tồn tại thất bại" env ADATA_BACKEND=direct bash "$ADATA" list com.not.exist.app
run find "$PKG" ".txt" > "$OUT" 2>&1
check "find theo đuôi .txt" contains "$OUT" "nested.txt"
run find "$PKG" "có dấu" > "$OUT" 2>&1
check "find tên tiếng Việt có dấu" contains "$OUT" "file có dấu.txt"

# ---------- Gốc Android: data / obb / media / thư mục tùy chỉnh ----------
run list . > "$OUT" 2>&1
check "list gốc Android thấy data" contains "$OUT" "data"
check "list gốc Android thấy obb" contains "$OUT" "obb"
check "list gốc Android thấy media" contains "$OUT" "media"
check "list gốc Android thấy thư mục tùy chỉnh" contains "$OUT" "MyFolder"
run status . > "$OUT" 2>&1
check "status gốc Android đọc được" contains "$OUT" "Thư mục làm việc: Android"
run list "Android/obb/$PKG" > "$OUT" 2>&1
check "list Android/obb/<package> thấy main.obb" contains "$OUT" "main.obb"
run list "/sdcard/Android/media/$PKG" > "$OUT" 2>&1
check "list /sdcard/Android/media/<package> thấy pic.txt" contains "$OUT" "pic.txt"
run list MyFolder > "$OUT" 2>&1
check "list thư mục tùy chỉnh trong Android" contains "$OUT" "a.txt"
check_not "list Android/../etc bị chặn" run list "Android/../etc"
run find . "main.obb" > "$OUT" 2>&1
check "find từ gốc Android thấy file trong obb" contains "$OUT" "obb/$PKG/main.obb"
run pull "obb/$PKG" main.obb --to ObbOut --yes --overwrite > "$OUT" 2>&1
check "pull từ Android/obb" contains "$ADATA_DOWNLOAD_ROOT/ObbOut/main.obb" "obb-data"
run pull . "media/$PKG/pic.txt" --to RootOut --yes --overwrite > "$OUT" 2>&1
check "pull từ gốc Android theo đường dẫn media" contains "$ADATA_DOWNLOAD_ROOT/RootOut/pic.txt" "media-data"
printf 'media-push' > "$ADATA_DOWNLOAD_ROOT/media-push.txt"
run push "media/$PKG" media-push.txt --yes > "$OUT" 2>&1
check "push vào Android/media" contains "$ADATA_ANDROID_ROOT/media/$PKG/media-push.txt" "media-push"
printf 'created-data' > "$ADATA_DOWNLOAD_ROOT/created.txt"
run push NewFolder created.txt --yes > "$OUT" 2>&1
check "push tạo thư mục tùy chỉnh mới trong Android" contains "$ADATA_ANDROID_ROOT/NewFolder/created.txt" "created-data"
run backup MyFolder --to CustomBackups --yes > "$OUT" 2>&1
CUSTOM_BAK_DIR="$(ls -d "$ADATA_DOWNLOAD_ROOT/CustomBackups"/backup-* | head -n 1)"
check "backup thư mục tùy chỉnh ghi target" contains "$CUSTOM_BAK_DIR/backup-info.txt" "target=Android/MyFolder"
printf 'custom-changed' > "$ADATA_ANDROID_ROOT/MyFolder/a.txt"
run restore MyFolder --from CustomBackups --yes > "$OUT" 2>&1
check "restore thư mục tùy chỉnh" contains "$ADATA_ANDROID_ROOT/MyFolder/a.txt" "custom-data"
check_not "backup toàn bộ Android bị chặn" run backup . --to BlockedBackups --yes
check_not "backup toàn bộ Android/data bị chặn" run backup data --to BlockedBackups --yes
check_not "restore vào gốc Android bị chặn" run restore . --from CustomBackups --yes
check_not "rm Android/data từ gốc bị chặn" run rm . data --yes
check_not "mv Android/obb từ gốc bị chặn" run mv . obb obb-old --yes
mkdir -p "$ADATA_DOWNLOAD_ROOT/data"
printf 'merge-block' > "$ADATA_DOWNLOAD_ROOT/data/merge.txt"
check_not "push thư mục data đè lên Android/data bị chặn" run push . data --yes
env -u ADATA_ANDROID_ROOT ADATA_ANDROID_DATA_ROOT="$ADATA_ANDROID_ROOT/data" bash "$ADATA" list "$PKG" files > "$OUT" 2>&1
check "biến môi trường cũ ADATA_ANDROID_DATA_ROOT vẫn dùng được" contains "$OUT" "save.dat"
run status ThuMucChuaCo > "$OUT" 2>&1
check "status thư mục chưa có vẫn báo backend sẵn sàng để push/restore tạo" contains "$OUT" "thư mục làm việc chưa tồn tại"
run list ./-dash > "$OUT" 2>&1
check "list thư mục bắt đầu bằng dấu gạch ngang" contains "$OUT" "a.txt"
printf '1\nA&B\n0\n' | run > "$OUT" 2>&1
run config set pull 'ByTarget/{target}' > "$OUT" 2>&1
run config show > "$OUT" 2>&1
check "config {target} giữ nguyên ký tự & trong tên thư mục" contains "$OUT" "Download/ByTarget/A&B"
run config reset pull > "$OUT" 2>&1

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
check_not "pull đường dẫn .. trong thư mục làm việc bị chặn" run pull "$PKG" ../save.dat --to X --yes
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
check "push --from Game/Save vào files/" contains "$ADATA_ANDROID_ROOT/data/$PKG/files/save.dat" "save-data-v2"
check "push sao lưu file cũ trước ghi đè" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -name 'save.dat' -path '*pre-overwrite*' | grep -q ."
check "recent push nhớ thư mục con nguồn" contains "$HOME/.config/adata/recent_push" "Game/Save"
check_not "push file không tồn tại thất bại" run push "$PKG" khong-co.dat files --from Game/Save --yes
check_not "push --from .. bị chặn" run push "$PKG" save.dat files --from ../outside --yes
# Push cả thư mục con
mkdir -p "$ADATA_DOWNLOAD_ROOT/ModPack/data"
printf 'modfile' > "$ADATA_DOWNLOAD_ROOT/ModPack/data/mod.txt"
run push "$PKG" ModPack files --yes > "$OUT" 2>&1
check "push thư mục giữ cấu trúc" contains "$ADATA_ANDROID_ROOT/data/$PKG/files/ModPack/data/mod.txt" "modfile"

# ---------- Backup / Restore trong thư mục con ----------
run backup "$PKG" --to MyBackups/2026 --yes > "$OUT" 2>&1
check "backup --to thư mục con lồng sâu" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/MyBackups/2026'/backup-* >/dev/null 2>&1"
BAK_DIR="$(ls -d "$ADATA_DOWNLOAD_ROOT/MyBackups/2026"/backup-* | head -n 1)"
check "backup có backup-info.txt" test -f "$BAK_DIR/backup-info.txt"
check "backup-info ghi target" contains "$BAK_DIR/backup-info.txt" "target=Android/data/$PKG"
check "backup-info ghi package" contains "$BAK_DIR/backup-info.txt" "package=$PKG"
check "backup chứa file lồng sâu" test -f "$BAK_DIR/files/sub/nested.txt"
printf 'save-data-v3-sau-backup' > "$ADATA_ANDROID_ROOT/data/$PKG/files/save.dat"
run restore "$PKG" --from MyBackups/2026 --yes > "$OUT" 2>&1
check "restore từ thư mục con khôi phục nội dung" contains "$ADATA_ANDROID_ROOT/data/$PKG/files/save.dat" "save-data-v2"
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
check "mv đổi tên trong thư mục làm việc" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/sub/renamed.txt"
check_not "mv chính thư mục làm việc bị chặn" run mv "$PKG" . files --yes
check_not "rm chính thư mục làm việc bị chặn" run rm "$PKG" . --yes
check_not "rm .. bị chặn" run rm "$PKG" ../files --yes
printf 'XOA\n' | run rm "$PKG" files/watch.txt > "$OUT" 2>&1
check "rm xác nhận XOA xóa được" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/watch.txt'"
check "rm sao lưu trước khi xóa" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -name 'watch.txt' -path '*deleted-*' | grep -q ."
printf 'sai\n' | run rm "$PKG" files/save.dat > "$OUT" 2>&1
check "rm xác nhận sai thì không xóa" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/save.dat"

# Xóa nhiều đường dẫn trong một lần + kiểm chứng toàn bộ trước khi xóa
printf 'multi-1' > "$ADATA_ANDROID_ROOT/data/$PKG/files/multi1.txt"
printf 'multi-2' > "$ADATA_ANDROID_ROOT/data/$PKG/files/multi2.txt"
printf 'XOA\n' | run rm "$PKG" files/multi1.txt files/multi2.txt > "$OUT" 2>&1
check "rm nhiều đường dẫn xóa file 1" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/multi1.txt'"
check "rm nhiều đường dẫn xóa file 2" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/multi2.txt'"
check "rm nhiều đường dẫn sao lưu chung giữ cấu trúc" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/multi1.txt' | grep -q . && find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/multi2.txt' | grep -q ."
printf 'keep-me' > "$ADATA_ANDROID_ROOT/data/$PKG/files/keep.txt"
check_not "rm nhiều đường dẫn có mục không tồn tại thì thất bại" run rm "$PKG" files/keep.txt files/khong-co.txt --yes
check "rm nhiều đường dẫn lỗi kiểm chứng thì chưa xóa mục nào" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/keep.txt"
check_not "rm danh sách chồng thư mục cha/con bị chặn" run rm "$PKG" files files/keep.txt --yes
check "rm chồng nhau không xóa file con" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/keep.txt"

# Xóa nhiều APK: dry-run, chọn theo số, đệ quy, sao lưu giữ cấu trúc/trùng tên
mkdir -p "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub" "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub2"
printf 'apk-a' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/a.apk"
printf 'apk-B' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/B.APK"
printf 'apk-c' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub/c.apk"
printf 'apk-a2' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub2/a.apk"
printf 'not-apk' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/note.txt"
printf 'bundle' > "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/bundle.apks"
run rm-apk "$PKG" files/apks --dry-run > "$OUT" 2>&1
check "rm-apk dry-run liệt kê APK cấp hiện tại" contains "$OUT" "files/apks/a.apk"
check "rm-apk dry-run nhận đuôi .APK hoa" contains "$OUT" "files/apks/B.APK"
check_not "rm-apk không đệ quy không liệt kê APK thư mục con" contains "$OUT" "files/apks/sub/c.apk"
check_not "rm-apk không nhận gói .apks" contains "$OUT" "bundle.apks"
check "rm-apk dry-run chưa xóa file" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/a.apk"
printf '1,2\nXOA\n' | run rm-apk "$PKG" files/apks > "$OUT" 2>&1
check "rm-apk chọn số xóa B.APK" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/apks/B.APK'"
check "rm-apk chọn số xóa a.apk" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/apks/a.apk'"
check "rm-apk không đệ quy giữ APK thư mục con" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub/c.apk"
check "rm-apk giữ file không phải APK" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/note.txt"
check "rm-apk sao lưu trước khi xóa giữ cấu trúc" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/apks/a.apk' | grep -q ."
check_not "rm-apk --yes thiếu --all/--select bị chặn" run rm-apk "$PKG" files/apks --recursive --yes
check "rm-apk --yes thiếu lựa chọn chưa xóa APK con" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub/c.apk"
run rm-apk "$PKG" files/apks --recursive --all --yes > "$OUT" 2>&1
check "rm-apk đệ quy --all xóa APK trong sub" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub/c.apk'"
check "rm-apk đệ quy --all xóa APK trùng tên trong sub2" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/apks/sub2/a.apk'"
check "rm-apk đệ quy vẫn giữ note.txt" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/apks/note.txt"
check "rm-apk sao lưu APK trùng tên không đè nhau" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/apks/sub/c.apk' | grep -q . && find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/apks/sub2/a.apk' | grep -q ."
check_not "rm-apk đệ quy từ Android/data bị chặn" run rm-apk . data --recursive --all --yes
check_not "rm-apk đệ quy từ gốc Android bị chặn" run rm-apk . --recursive --all --yes
mkdir -p "$ADATA_ANDROID_ROOT/data/$PKG/files/cap-apks"
i=1; while [ "$i" -le 1001 ]; do : > "$ADATA_ANDROID_ROOT/data/$PKG/files/cap-apks/$i.apk"; i=$((i+1)); done
check_not "rm-apk vượt 1000 APK bị chặn" run rm-apk "$PKG" files/cap-apks --all --yes
check "rm-apk vượt giới hạn chưa xóa file nào" test -f "$ADATA_ANDROID_ROOT/data/$PKG/files/cap-apks/1.apk"
rm -rf "$ADATA_ANDROID_ROOT/data/$PKG/files/cap-apks"  # tránh làm chậm các test backup/pull toàn bộ package phía sau

# Quét toàn bộ nơi chứa APK: bộ nhớ dùng chung, media trực tiếp, Termux, thẻ nhớ;
# data/obb chưa quét được khi chưa có ADB; bỏ qua backup deleted-* và bundle mặc định.
SCAN_SD="$TMP/scan-sdcard"; SCAN_STORAGE="$TMP/scan-storage"
mkdir -p "$SCAN_SD/Download/Android/logs/deleted-old" "$SCAN_SD/Documents" \
  "$SCAN_SD/Android/data/$PKG/files" "$SCAN_SD/Android/obb/$PKG" \
  "$SCAN_SD/Android/media/$PKG" "$SCAN_SD/Android/Custom" \
  "$SCAN_STORAGE/1234-ABCD" "$SCAN_STORAGE/emulated/0"
printf 'scan-a' > "$SCAN_SD/Download/a.apk"
printf 'scan-b' > "$SCAN_SD/Documents/b.APK"
printf 'scan-c' > "$SCAN_SD/Android/data/$PKG/files/c.apk"
printf 'scan-d' > "$SCAN_SD/Android/obb/$PKG/d.apk"
printf 'scan-e' > "$SCAN_SD/Android/media/$PKG/e.apk"
printf 'scan-f' > "$SCAN_SD/Android/Custom/f.apk"
printf 'scan-old' > "$SCAN_SD/Download/Android/logs/deleted-old/old.apk"
printf 'scan-bundle' > "$SCAN_SD/Download/bundle.apks"
printf 'scan-home' > "$HOME/home-scan.apk"
printf 'scan-ext' > "$SCAN_STORAGE/1234-ABCD/ext.apk"
printf 'scan-dup' > "$SCAN_STORAGE/emulated/0/dup.apk"
env ADATA_BACKEND=direct ADATA_SDCARD_ROOT="$SCAN_SD" ADATA_ANDROID_ROOT="$SCAN_SD/Android" \
  ADATA_DOWNLOAD_ROOT="$SCAN_SD/Download" ADATA_STORAGE_ROOT="$SCAN_STORAGE" \
  bash "$ADATA" scan-apk > "$OUT" 2>&1
check "scan-apk thấy APK trong Download" contains "$OUT" "Download/a.apk"
check "scan-apk thấy APK trong Documents" contains "$OUT" "Documents/b.APK"
check "scan-apk thấy APK thư mục Android tùy chỉnh" contains "$OUT" "Android/Custom/f.apk"
check "scan-apk thấy APK Android/media trực tiếp" contains "$OUT" "Android/media/$PKG/e.apk"
check "scan-apk thấy APK trong Termux home" contains "$OUT" "~/home-scan.apk"
check "scan-apk thấy APK thẻ nhớ ngoài" contains "$OUT" "storage/1234-ABCD/ext.apk"
check_not "scan-apk không trùng volume emulated" contains "$OUT" "dup.apk"
check_not "scan-apk bỏ qua backup deleted-*" contains "$OUT" "old.apk"
check_not "scan-apk mặc định không gồm bundle .apks" contains "$OUT" "bundle.apks"
check "scan-apk báo Android/data chưa quét được khi chưa ADB" contains "$OUT" "Android/data: chưa quét được"
check "scan-apk báo Android/obb chưa quét được khi chưa ADB" contains "$OUT" "Android/obb: chưa quét được"
check "scan-apk xuất báo cáo ra Download/Android/logs" bash -c "ls '$SCAN_SD/Download/Android/logs'/apk-scan-*.txt >/dev/null 2>&1"
env ADATA_BACKEND=direct ADATA_SDCARD_ROOT="$SCAN_SD" ADATA_ANDROID_ROOT="$SCAN_SD/Android" \
  ADATA_DOWNLOAD_ROOT="$SCAN_SD/Download" ADATA_STORAGE_ROOT="$SCAN_STORAGE" \
  bash "$ADATA" scan-apk --bundles --no-export > "$OUT" 2>&1
check "scan-apk --bundles gồm .apks" contains "$OUT" "Download/bundle.apks"
rm -f "$HOME/home-scan.apk"
# Xóa từ danh sách quét toàn bộ, sao lưu giữ nơi chứa
SCAN_DEL_SD="$TMP/scan-delete-sdcard"; SCAN_DEL_HOME="$TMP/scan-delete-home"
mkdir -p "$SCAN_DEL_SD/Download" "$SCAN_DEL_SD/Documents" "$SCAN_DEL_SD/Android" "$SCAN_DEL_HOME"
printf 'del-x' > "$SCAN_DEL_SD/Download/x.apk"
printf 'del-y' > "$SCAN_DEL_SD/Documents/y.apk"
printf 'XOA\n' | env HOME="$SCAN_DEL_HOME" ADATA_BACKEND=direct ADATA_SDCARD_ROOT="$SCAN_DEL_SD" \
  ADATA_ANDROID_ROOT="$SCAN_DEL_SD/Android" ADATA_DOWNLOAD_ROOT="$SCAN_DEL_SD/Download" \
  ADATA_STORAGE_ROOT="$TMP/khong-co-storage" bash "$ADATA" scan-apk --delete --select 1,2 --no-export > "$OUT" 2>&1
check "scan-apk --delete xóa APK ở Documents" bash -c "test ! -e '$SCAN_DEL_SD/Documents/y.apk'"
check "scan-apk --delete xóa APK ở Download" bash -c "test ! -e '$SCAN_DEL_SD/Download/x.apk'"
check "scan-apk --delete sao lưu giữ nơi chứa" bash -c "find '$SCAN_DEL_SD/Download' -path '*deleted-*/Documents/y.apk' | grep -q . && find '$SCAN_DEL_SD/Download' -path '*deleted-*/Download/x.apk' | grep -q ."

# ---------- Menu smoke test ----------
printf '15\n0\n' | run > "$OUT" 2>&1
check "menu hiển thị mục 7 thư mục con Download" contains "$OUT" "Copy file/thư mục ra thư mục con của Download"
check "menu mục 15 hướng dẫn" contains "$OUT" "Hướng dẫn nhanh"
printf '1\nobb/%s\n2\n0\n' "$PKG" | run > "$OUT" 2>&1
check "menu chọn thư mục obb + trạng thái" contains "$OUT" "Thư mục làm việc hiện tại: Android/obb/$PKG"
mkdir -p "$ADATA_ANDROID_ROOT/data/$PKG/files/menu-apk"
printf 'menu-a' > "$ADATA_ANDROID_ROOT/data/$PKG/files/menu-apk/a.apk"
printf 'menu-b' > "$ADATA_ANDROID_ROOT/data/$PKG/files/menu-apk/b.apk"
printf 'menu-1' > "$ADATA_ANDROID_ROOT/data/$PKG/files/menu-multi1.txt"
printf 'menu-2' > "$ADATA_ANDROID_ROOT/data/$PKG/files/menu-multi2.txt"
printf '1\n%s\n12\n3\nfiles/menu-apk\n\na\nXOA\n12\n2\nfiles/menu-multi1.txt\nfiles/menu-multi2.txt\n\nXOA\n0\n' "$PKG" | run > "$OUT" 2>&1
check "menu 12->3 xóa nhiều APK cùng lúc" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/menu-apk/a.apk' && test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/menu-apk/b.apk'"
check "menu 12->2 xóa nhiều đường dẫn cùng lúc" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/menu-multi1.txt' && test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/menu-multi2.txt'"
SCAN_MENU_SD="$TMP/scan-menu-sdcard"; SCAN_MENU_HOME="$TMP/scan-menu-home"
mkdir -p "$SCAN_MENU_SD/Download" "$SCAN_MENU_SD/Android" "$SCAN_MENU_HOME"
printf 'menu-scan' > "$SCAN_MENU_SD/Download/menu-scan.apk"
printf '12\n4\n\n0\n0\n' | env HOME="$SCAN_MENU_HOME" ADATA_BACKEND=direct ADATA_SDCARD_ROOT="$SCAN_MENU_SD" \
  ADATA_ANDROID_ROOT="$SCAN_MENU_SD/Android" ADATA_DOWNLOAD_ROOT="$SCAN_MENU_SD/Download" \
  ADATA_STORAGE_ROOT="$TMP/khong-co-storage" bash "$ADATA" > "$OUT" 2>&1
check "menu 12->4 quét toàn bộ nơi chứa APK" contains "$OUT" "Download/menu-scan.apk"
check "menu 12->4 chọn 0 thì không xóa" test -f "$SCAN_MENU_SD/Download/menu-scan.apk"
printf '5\n..\nc\n..\nc\n0\n9\n0\n' | run > "$OUT" 2>&1
check "menu duyệt lên thư mục cha và đặt gốc Android làm thư mục làm việc" contains "$HOME/.config/adata/config" "current_target="
check "menu sao lưu ở gốc Android bị chặn rõ ràng" contains "$OUT" "Không sao lưu toàn bộ Android"
printf '1\nobb/%s\n0\n' "$PKG" | run > "$OUT" 2>&1
check "menu chọn lại thư mục obb sau khi về gốc Android" contains "$HOME/.config/adata/config" "current_target=obb/$PKG"
LEGACY_HOME="$TMP/legacy-home"; mkdir -p "$LEGACY_HOME/.config/adata"
printf 'current_package=%s\n' "$PKG" > "$LEGACY_HOME/.config/adata/config"
printf '%s\n' "$PKG" > "$LEGACY_HOME/.config/adata/packages"
printf '1\n0\n0\n' | env HOME="$LEGACY_HOME" bash "$ADATA" > "$OUT" 2>&1
check "menu bản mới mặc định ở Android, không cố định package cũ" contains "$OUT" "Thư mục làm việc: Android"
check "package cũ hiện thành data/<package> trong danh sách gần đây" contains "$OUT" "Android/data/$PKG"
# Bộ chọn thư mục con: vào Game -> Save -> chọn hiện tại, qua menu cài đặt mục 1
printf '13\n1\n1\ni\nGame/Save/2026\n0\n0\n0\n' | run > "$OUT" 2>&1
check "bộ chọn thư mục con nhập đường dẫn tương đối" contains "$OUT" "Download/Game/Save/2026"

# Đường dẫn gốc thư mục làm việc (rỗng / ".")
run list "$PKG" > "$OUT" 2>&1
check "list gốc thư mục làm việc không cần thư mục con" contains "$OUT" "files"
run pull "$PKG" . --to WholePkg --yes --overwrite > "$OUT" 2>&1
check "pull toàn bộ thư mục làm việc bằng dấu chấm" test -f "$ADATA_DOWNLOAD_ROOT/WholePkg/$PKG/files/save.dat"
printf 'root-push' > "$ADATA_DOWNLOAD_ROOT/root.txt"
run push "$PKG" root.txt --yes > "$OUT" 2>&1
check "push vào gốc thư mục làm việc không cần thư mục đích" contains "$ADATA_ANDROID_ROOT/data/$PKG/root.txt" "root-push"

# ---------- File/thư mục ẩn: hiển thị + copy được ----------
mkdir -p "$ADATA_ANDROID_ROOT/HiddenTest/.thumucan" "$ADATA_DOWNLOAD_ROOT/.dichan" \
         "$ADATA_DOWNLOAD_ROOT/HiddenSrc/.nguon" "$ADATA_DOWNLOAD_ROOT/.dichan-menu"
printf 'hidden-file' > "$ADATA_ANDROID_ROOT/HiddenTest/.nomedia"
printf 'trong-an'    > "$ADATA_ANDROID_ROOT/HiddenTest/.thumucan/trong.txt"
printf 'thuong'      > "$ADATA_ANDROID_ROOT/HiddenTest/thuong.txt"
printf 'push-an'     > "$ADATA_DOWNLOAD_ROOT/HiddenSrc/.nguon/.filean"
printf 'file-le-an'  > "$ADATA_DOWNLOAD_ROOT/HiddenSrc/.filele"
run list HiddenTest > "$OUT" 2>&1
check "list hiện file ẩn kèm nhãn" contains "$OUT" "[file ẩn] .nomedia"
check "list hiện thư mục ẩn kèm nhãn" contains "$OUT" "[thư mục ẩn] .thumucan"
check_not "list không hiện mục . và .." grep -Eq '^\s+[0-9]+\. \[[^]]+\] \.\.?$' "$OUT"
run find HiddenTest "nomedia" > "$OUT" 2>&1
check "find thấy file ẩn kèm nhãn" contains "$OUT" "[file ẩn] .nomedia"
run pull HiddenTest .thumucan --to .dichan --yes --overwrite > "$OUT" 2>&1
check "pull thư mục ẩn vào thư mục đích ẩn" contains "$ADATA_DOWNLOAD_ROOT/.dichan/.thumucan/trong.txt" "trong-an"
run pull HiddenTest .nomedia --to .dichan --yes > "$OUT" 2>&1
check "pull file ẩn giữ nguyên tên" contains "$ADATA_DOWNLOAD_ROOT/.dichan/.nomedia" "hidden-file"
run pull HiddenTest .nomedia --to .dichan --yes --rename > "$OUT" 2>&1
check "pull --rename file ẩn không cắt mất tên" bash -c "ls -a '$ADATA_DOWNLOAD_ROOT/.dichan' | grep -Eq '^\.nomedia-[0-9]'"
run push HiddenTest .nguon sub --from HiddenSrc --yes > "$OUT" 2>&1
check "push thư mục ẩn từ Download" contains "$ADATA_ANDROID_ROOT/HiddenTest/sub/.nguon/.filean" "push-an"
run push HiddenTest .filele --from HiddenSrc --yes > "$OUT" 2>&1
check "push file ẩn từ Download" contains "$ADATA_ANDROID_ROOT/HiddenTest/.filele" "file-le-an"
# Menu duyệt (5) hiện mục ẩn; menu copy ra (7) chọn a = tất cả gồm mục ẩn,
# đích là thư mục ẩn .dichan-menu trong Download qua bộ chọn thư mục con.
run config set pull '.dichan-menu' > "$OUT" 2>&1
printf '1\nHiddenTest\n5\n0\n7\n\na\n0\n\n0\n' | run > "$OUT" 2>&1
check "menu duyệt hiện thư mục ẩn" contains "$OUT" "[thư mục ẩn] .thumucan"
check "menu copy tất cả gồm file ẩn" contains "$ADATA_DOWNLOAD_ROOT/.dichan-menu/.nomedia" "hidden-file"
check "menu copy tất cả gồm thư mục ẩn" contains "$ADATA_DOWNLOAD_ROOT/.dichan-menu/.thumucan/trong.txt" "trong-an"
run config reset pull > "$OUT" 2>&1
# Menu đẩy vào (8) chỉ cấp hiện tại vẫn hiện mục ẩn trong Download để chọn.
run config set push 'HiddenSrc' > "$OUT" 2>&1
printf '1\nHiddenTest\n8\n0\nn\n0\n0\n' | run > "$OUT" 2>&1
check "menu đẩy vào hiện file ẩn" contains "$OUT" "[file ẩn] .filele"
check "menu đẩy vào hiện thư mục ẩn" contains "$OUT" "[thư mục ẩn] .nguon"
run config reset push > "$OUT" 2>&1
# Bộ chọn thư mục con của Download hiện thư mục ẩn (qua menu 8 rồi hủy).
run config set push '.' > "$OUT" 2>&1
printf '8\nq\n0\n' | run > "$OUT" 2>&1
check "bộ chọn thư mục Download hiện thư mục ẩn" contains "$OUT" "[thư mục ẩn] .dichan"
run config reset push > "$OUT" 2>&1
# Trả thư mục làm việc về obb/<package> cho các test config phía sau.
printf '1\nobb/%s\n0\n' "$PKG" | run > "$OUT" 2>&1

# ---------- install.sh ----------
FAKE_HOME="$TMP/fake-home"; mkdir -p "$FAKE_HOME"
HOME="$FAKE_HOME" bash "$ROOT_DIR/install.sh" > "$OUT" 2>&1
check "install.sh cài vào ~/.local/bin/adata" test -x "$FAKE_HOME/.local/bin/adata"
check "install.sh đọc lại APP_VERSION" contains "$OUT" "Đã cài adata 1.8.0"
check "install.sh nhắc hash -r" contains "$OUT" "hash -r"
HOME="$FAKE_HOME" bash "$FAKE_HOME/.local/bin/adata" --version > "$OUT" 2>&1
check "bản đã cài chạy --version" contains "$OUT" "adata 1.8.0"
# install.sh qua curl pipe: không có adata.sh cạnh nó thì tải từ URL (mock bằng file://)
FAKE_HOME2="$TMP/fake-home2"; mkdir -p "$FAKE_HOME2"
HOME="$FAKE_HOME2" ADATA_INSTALL_URL="file://$ROOT_DIR/adata.sh" bash -s < "$ROOT_DIR/install.sh" > "$OUT" 2>&1
check "install.sh qua pipe tải adata.sh từ URL rồi cài" test -x "$FAKE_HOME2/.local/bin/adata"
check "install.sh qua pipe đúng phiên bản" contains "$OUT" "Đã cài adata 1.8.0"
check "VERSION khớp APP_VERSION" contains "$ROOT_DIR/VERSION" "1.8.0"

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
run list HiddenTest > "$OUT" 2>&1
check "list qua ADB hiện file ẩn" contains "$OUT" "[file ẩn] .nomedia"
check "list qua ADB hiện thư mục ẩn" contains "$OUT" "[thư mục ẩn] .thumucan"
run pull HiddenTest .nomedia --to AdbHidden --yes --overwrite > "$OUT" 2>&1
check "pull file ẩn qua ADB" contains "$ADATA_DOWNLOAD_ROOT/AdbHidden/.nomedia" "hidden-file"
run pull "$PKG" files/save.dat --to Adb/Nested --yes --overwrite > "$OUT" 2>&1
check "pull qua ADB vào thư mục con" test -f "$ADATA_DOWNLOAD_ROOT/Adb/Nested/save.dat"
mkdir -p "$ADATA_DOWNLOAD_ROOT/AdbUp"
printf 'adb-push-data' > "$ADATA_DOWNLOAD_ROOT/AdbUp/up.txt"
run push "$PKG" up.txt files --from AdbUp --yes > "$OUT" 2>&1
check "push qua ADB từ thư mục con" contains "$ADATA_ANDROID_ROOT/data/$PKG/files/up.txt" "adb-push-data"
run list "obb/$PKG" > "$OUT" 2>&1
check "list Android/obb qua ADB" contains "$OUT" "main.obb"
run pull "media/$PKG" pic.txt --to AdbMedia --yes --overwrite > "$OUT" 2>&1
check "pull Android/media qua ADB" contains "$ADATA_DOWNLOAD_ROOT/AdbMedia/pic.txt" "media-data"
printf 'adb-custom' > "$ADATA_DOWNLOAD_ROOT/AdbUp/custom.txt"
run push MyFolder custom.txt --from AdbUp --yes > "$OUT" 2>&1
check "push thư mục tùy chỉnh qua ADB" contains "$ADATA_ANDROID_ROOT/MyFolder/custom.txt" "adb-custom"
run backup "$PKG" --to AdbBackups --yes > "$OUT" 2>&1
check "backup qua ADB vào thư mục con" bash -c "ls -d '$ADATA_DOWNLOAD_ROOT/AdbBackups'/backup-* >/dev/null 2>&1"
mkdir -p "$ADATA_ANDROID_ROOT/data/$PKG/files/adb-apk"
printf 'adb-apk-x' > "$ADATA_ANDROID_ROOT/data/$PKG/files/adb-apk/x.apk"
printf 'adb-apk-y' > "$ADATA_ANDROID_ROOT/data/$PKG/files/adb-apk/y.apk"
run rm-apk "$PKG" files/adb-apk --all --yes > "$OUT" 2>&1
check "rm-apk nhiều file qua ADB" bash -c "test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/adb-apk/x.apk' && test ! -e '$ADATA_ANDROID_ROOT/data/$PKG/files/adb-apk/y.apk'"
check "rm-apk qua ADB sao lưu trước khi xóa" bash -c "find '$ADATA_DOWNLOAD_ROOT/Android/data/$PKG' -path '*deleted-*/files/adb-apk/x.apk' | grep -q ."
SCAN_ADB_SD="$TMP/scan-adb-sdcard"
mkdir -p "$SCAN_ADB_SD/Download" "$SCAN_ADB_SD/Android/data/$PKG/files" \
  "$SCAN_ADB_SD/Android/obb/$PKG" "$SCAN_ADB_SD/Android/media/$PKG"
printf 'adb-scan-data' > "$SCAN_ADB_SD/Android/data/$PKG/files/adb-scan.apk"
printf 'adb-scan-obb' > "$SCAN_ADB_SD/Android/obb/$PKG/adb-scan.apk"
printf 'adb-scan-media' > "$SCAN_ADB_SD/Android/media/$PKG/adb-scan.apk"
env ADATA_SDCARD_ROOT="$SCAN_ADB_SD" ADATA_ANDROID_ROOT="$SCAN_ADB_SD/Android" \
  ADATA_DOWNLOAD_ROOT="$SCAN_ADB_SD/Download" ADATA_STORAGE_ROOT="$TMP/khong-co-storage" \
  bash "$ADATA" scan-apk --show-installed --no-export > "$OUT" 2>&1
check "scan-apk qua ADB thấy Android/data" contains "$OUT" "Android/data/$PKG/files/adb-scan.apk"
check "scan-apk qua ADB thấy Android/obb" contains "$OUT" "Android/obb/$PKG/adb-scan.apk"
check "scan-apk qua ADB thấy Android/media" contains "$OUT" "Android/media/$PKG/adb-scan.apk"
check "scan-apk liệt kê APK app đã cài qua pm" contains "$OUT" "com.example.app: /data/app/com.example.app/base.apk"
check "scan-apk gom app hệ thống đã cài" contains "$OUT" "/system/app (app hệ thống): 1 package"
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
printf '1.9.0\n' > "$UPD_DIR/VERSION"
sed 's/^APP_VERSION="1.8.0"/APP_VERSION="1.9.0"/' "$ADATA" > "$UPD_DIR/adata.sh"
cp "$ADATA" "$UPD_DIR/adata-installed"
export ADATA_UPDATE_VERSION_URL="file://$UPD_DIR/VERSION"
export ADATA_UPDATE_SCRIPT_URL="file://$UPD_DIR/adata.sh"
export ADATA_SELF_PATH="$UPD_DIR/adata-installed"
run update --check > "$OUT" 2>&1; UPD_RC=$?
check "update --check báo có bản mới (mã thoát 10)" test "$UPD_RC" = "10"
check "update --check hiện phiên bản mới" contains "$OUT" "Có bản mới: adata 1.9.0"
run update --yes > "$OUT" 2>&1
check "update --yes cập nhật thành công" contains "$OUT" "Đã cập nhật adata 1.8.0 -> 1.9.0"
check "file đã cập nhật đúng APP_VERSION mới" contains "$UPD_DIR/adata-installed" 'APP_VERSION="1.9.0"'
check "bản cũ được sao lưu" test -f "$HOME/.cache/adata/adata-1.8.0.bak"
printf '1.0.0\n' > "$UPD_DIR/VERSION"
run update --yes > "$OUT" 2>&1
check "không hạ cấp khi GitHub cũ hơn" contains "$OUT" "Không cập nhật, không hạ cấp"
check "file giữ nguyên sau khi từ chối hạ cấp" contains "$UPD_DIR/adata-installed" 'APP_VERSION="1.9.0"'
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
check "logo kèm dòng giới thiệu rõ ràng" contains "$OUT" "Android trong Termux"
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
run config set pull '{android}/Save' > "$OUT" 2>&1
run config show > "$OUT" 2>&1
check "config {android} thay bằng Android/obb/<package>" contains "$OUT" "Download/Android/obb/$PKG/Save"
run config set pull 'ByTarget/{target}' > "$OUT" 2>&1
run config show > "$OUT" 2>&1
check "config {target} thay bằng obb/<package>" contains "$OUT" "Download/ByTarget/obb/$PKG"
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
check "logo hiện ở menu chính + Cài đặt + quay lại menu chính" bash -c "[ \"\$(grep -c 'Android trong Termux' '$OUT')\" -ge 3 ]"
printf '13\n1\n0\n0\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở màn hình thiết lập thư mục tùy chỉnh" contains "$OUT" "Thiết lập thư mục: Copy ra (đích)"
printf '13\n1\n1\n0\n0\n0\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở bộ chọn thư mục con" bash -c "[ \"\$(grep -c 'Android trong Termux' '$OUT')\" -ge 4 ]"
printf '2\n0\n' | run > "$OUT" 2>&1
check "logo hiện ở màn hình từng mục menu" bash -c "[ \"\$(grep -c 'Android trong Termux' '$OUT')\" -ge 2 ]"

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
