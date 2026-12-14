#!/data/data/com.termux/files/usr/bin/bash
# Cài adata vào $HOME/.local/bin/adata (xóa bản cũ trước, đọc lại APP_VERSION xác nhận).
set -u

SRC_DIR="$(cd "$(dirname "$0")" 2>/dev/null && pwd)"
SRC="$SRC_DIR/adata.sh"
DEST_DIR="$HOME/.local/bin"
DEST="$DEST_DIR/adata"
# Cài một dòng bằng curl: install.sh chạy qua pipe nên không có adata.sh cạnh nó,
# khi đó tải adata.sh từ repo GitHub (cache-busting để tránh bản stale).
REPO_RAW="${ADATA_REPO_RAW:-https://raw.githubusercontent.com/khahdihdz/adata/main}"
TMP_SRC=""

cleanup_tmp() { [ -n "$TMP_SRC" ] && rm -f "$TMP_SRC"; }
trap cleanup_tmp EXIT

if [ ! -f "$SRC" ]; then
  if ! command -v curl >/dev/null 2>&1; then
    printf 'Lỗi: không tìm thấy adata.sh cạnh install.sh và máy chưa có curl để tải từ GitHub.\n' >&2
    printf 'Chạy: pkg install curl, hoặc giải nén đầy đủ file zip rồi chạy install.sh trong thư mục đã giải nén.\n' >&2
    exit 1
  fi
  TMP_SRC="$(mktemp "${TMPDIR:-$HOME/.cache}/adata-download.XXXXXX" 2>/dev/null || mktemp)"
  URL="${ADATA_INSTALL_URL:-$REPO_RAW/adata.sh?v=$(date +%s)}"
  printf 'Đang tải adata.sh từ %s\n' "$REPO_RAW/adata.sh"
  if ! curl -fsSL -H 'Cache-Control: no-cache' "$URL" -o "$TMP_SRC"; then
    printf 'Lỗi: tải adata.sh từ GitHub thất bại. Kiểm tra mạng rồi chạy lại lệnh cài.\n' >&2
    exit 1
  fi
  if ! grep -q '^APP_VERSION=' "$TMP_SRC" || ! bash -n "$TMP_SRC" 2>/dev/null; then
    printf 'Lỗi: file tải về không phải adata.sh hợp lệ, đã hủy cài đặt.\n' >&2
    exit 1
  fi
  SRC="$TMP_SRC"
fi

mkdir -p "$DEST_DIR" || { printf 'Lỗi: không tạo được %s\n' "$DEST_DIR" >&2; exit 1; }

# Xóa bản cũ trước để không dính bản stale.
rm -f "$DEST"
cp "$SRC" "$DEST" || { printf 'Lỗi: không copy được adata.sh vào %s\n' "$DEST" >&2; exit 1; }
chmod +x "$DEST"

VER="$(grep -m1 '^APP_VERSION=' "$DEST" | cut -d'"' -f2)"
if [ -z "$VER" ]; then
  printf 'Lỗi: cài xong nhưng không đọc lại được APP_VERSION trong %s\n' "$DEST" >&2
  exit 1
fi

# Kiểm chứng chạy được (dùng bash tường minh vì shebang là đường dẫn Termux).
OUT="$(bash "$DEST" --version 2>/dev/null)"
printf 'Đã cài adata %s vào %s\n' "$VER" "$DEST"
printf 'Kiểm chứng: %s\n' "${OUT:-không chạy được --version}"

case ":$PATH:" in
  *":$DEST_DIR:"*)
    printf 'PATH đã chứa %s. Chạy lệnh: adata\n' "$DEST_DIR" ;;
  *)
    printf 'PATH chưa chứa %s.\n' "$DEST_DIR"
    printf 'Thêm dòng sau vào ~/.bashrc rồi mở cửa sổ Termux mới:\n'
    printf '  export PATH="$HOME/.local/bin:$PATH"\n'
    printf 'Hoặc chạy ngay bằng đường dẫn đầy đủ: %s\n' "$DEST" ;;
esac
printf 'Nếu shell cũ còn nhớ đường dẫn cũ, chạy: hash -r\n'
printf 'Bước tiếp theo: termux-setup-storage (nếu chưa), pkg install android-tools, rồi chạy adata và vào mục 3 để ghép nối ADB không dây.\n'
exit 0
