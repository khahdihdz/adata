#!/data/data/com.termux/files/usr/bin/bash
# adata - Làm việc với Android/data/<package> trong Termux, KHÔNG dùng Shizuku/rish/root/máy tính.
# Backend: (1) truy cập trực tiếp nếu đọc thử thật được, (2) ADB không dây trên chính điện thoại,
# (3) báo lỗi rõ ràng + hướng dẫn dùng app Files thủ công. Không giả lập quyền shell.
APP_VERSION="1.4.1"
APP_NAME="adata"

# --- Đường dẫn / cấu hình (env override chỉ để test; mặc định đúng Android/Termux) ---
DOWNLOAD_ROOT="${ADATA_DOWNLOAD_ROOT:-$HOME/storage/downloads}"
ANDROID_DATA_ROOT="${ADATA_ANDROID_DATA_ROOT:-/sdcard/Android/data}"
BACKEND_MODE="${ADATA_BACKEND:-auto}"          # auto | direct | adb
ADB_BIN="${ADATA_ADB_BIN:-adb}"
STABLE_WAIT="${ADATA_STABLE_WAIT:-1}"
CONFIG_DIR="$HOME/.config/adata"
DATA_DIR="$HOME/.local/share/adata"
CACHE_DIR="$HOME/.cache/adata"
CONFIG_FILE="$CONFIG_DIR/config"
PACKAGES_FILE="$CONFIG_DIR/packages"
ADB_ADDR_FILE="$CONFIG_DIR/adb_address"
HISTORY_FILE="$DATA_DIR/history.tsv"
LOG_FILE="$CACHE_DIR/adata.log"
BACKEND=""            # direct | adb (sau khi ensure_backend)
CURRENT_PACKAGE=""
WATCH_INTERVAL_CFG="5"
ASSUME_YES=0
CONFLICT_MODE=""      # overwrite | rename | skip
USE_SHA256=1
FLAT=0
UPDATE_AVAILABLE=""   # phiên bản mới hơn APP_VERSION nếu kiểm tra thấy
UPDATE_DONE=0
REPO_RAW="${ADATA_REPO_RAW:-https://raw.githubusercontent.com/khahdihdz/adata/main}"

# --- Tiện ích cơ bản ---
say()  { printf '%s\n' "$*"; }
warn() { printf 'Cảnh báo: %s\n' "$*" >&2; }
err()  { printf 'Lỗi: %s\n' "$*" >&2; }
die()  { err "$*"; return 1; }

is_tty() { [ -t 0 ]; }

# --- Hiển thị menu: xóa nội dung cũ, chỉ hiện lựa chọn hiện tại ---
clear_screen() {
  [ -n "${ADATA_NO_CLEAR:-}" ] && return 0
  if [ -z "${ADATA_FORCE_CLEAR:-}" ]; then
    is_tty || return 0
    [ "$(config_get clear_screen)" = "0" ] && return 0
  fi
  printf '\033[H\033[2J\033[3J'
}

screen_header() { # screen_header "Tiêu đề màn hình hiện tại"
  clear_screen
  print_logo
  say "=== adata $APP_VERSION | $1 ==="
  if [ -n "$CURRENT_PACKAGE" ]; then say "Package: $CURRENT_PACKAGE"; fi
  say ""
}

pause_after_action() {
  is_tty || return 0
  [ -n "${ADATA_NO_CLEAR:-}" ] && return 0
  [ "$(config_get clear_screen)" = "0" ] && return 0
  printf '\nNhấn Enter để quay lại menu chính...'
  IFS= read -r _pause_dummy || true
}

menu_title() { # menu_title <số mục>
  case "$1" in
    1) printf 'Chọn / đổi package' ;;
    2) printf 'Kiểm tra trạng thái và chẩn đoán quyền truy cập' ;;
    3) printf 'Thiết lập ADB không dây (ghép nối + kết nối)' ;;
    4) printf 'Kết nối lại ADB không dây' ;;
    5) printf 'Liệt kê thư mục và file' ;;
    6) printf 'Tìm file theo tên hoặc đuôi file' ;;
    7) printf 'Copy file/thư mục ra thư mục con của Download' ;;
    8) printf 'Đẩy file/thư mục từ thư mục con của Download vào Android/data' ;;
    9) printf 'Sao lưu toàn bộ thư mục package' ;;
    10) printf 'Khôi phục từ bản sao lưu' ;;
    11) printf 'Theo dõi thư mục, tự copy file mới ra Download' ;;
    12) printf 'Đổi tên / di chuyển / xóa' ;;
    13) printf 'Cài đặt' ;;
    14) printf 'Lịch sử thao tác và log chẩn đoán' ;;
    15) printf 'Hướng dẫn sử dụng và xử lý lỗi thường gặp' ;;
    16) printf 'Kiểm tra / cập nhật bản mới' ;;
    *) printf 'Lựa chọn %s' "$1" ;;
  esac
}

print_logo() {
  local cols="${ADATA_COLUMNS:-${COLUMNS:-0}}"
  case "$cols" in ''|*[!0-9]*) cols=0 ;; esac
  if [ "$cols" -eq 0 ]; then cols="$(tput cols 2>/dev/null || printf 80)"; fi
  case "$cols" in ''|*[!0-9]*) cols=80 ;; esac
  local c_on="" c_off=""
  if is_tty && [ -z "${NO_COLOR:-}" ]; then
    c_on="$(printf '\033[1;36m')"; c_off="$(printf '\033[0m')"
  fi
  if [ "$cols" -ge 44 ]; then
    printf '%s' "$c_on"
    cat <<'LOGO'
  █████  ██████   █████  ████████  █████
 ██   ██ ██   ██ ██   ██    ██    ██   ██
 ███████ ██   ██ ███████    ██    ███████
 ██   ██ ██   ██ ██   ██    ██    ██   ██
 ██   ██ ██████  ██   ██    ██    ██   ██
LOGO
    printf '%s' "$c_off"
    say "  Android/data trong Termux - không Shizuku"
  else
    say "${c_on}=== ADATA ===${c_off}"
    say "Android/data - không Shizuku"
  fi
}

confirm() { # confirm "Câu hỏi" -> 0 nếu đồng ý
  local q="$1" ans=""
  if [ "$ASSUME_YES" = "1" ]; then return 0; fi
  if ! is_tty; then return 1; fi
  printf '%s [y/N]: ' "$q"
  IFS= read -r ans || return 1
  case "$ans" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

prompt_line() { # prompt_line "Nhãn: " varname [mặc định]
  local label="$1" __var="$2" def="${3:-}" val=""
  if [ -n "$def" ]; then printf '%s [%s]: ' "$label" "$def"; else printf '%s: ' "$label"; fi
  IFS= read -r val || val=""
  [ -z "$val" ] && val="$def"
  printf -v "$__var" '%s' "$val"
}

human_size() {
  local n="${1:-0}"
  case "$n" in ''|*[!0-9-]*) n=0 ;; esac
  if [ "$n" -lt 1024 ]; then printf '%s B' "$n"
  elif [ "$n" -lt 1048576 ]; then printf '%s KB' "$((n/1024))"
  elif [ "$n" -lt 1073741824 ]; then printf '%s MB' "$((n/1048576))"
  else printf '%s GB' "$((n/1073741824))"; fi
}

now_stamp() { date '+%Y%m%d-%H%M%S' 2>/dev/null || printf 'unknown-time'; }
now_iso()   { date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || printf 'unknown'; }

ensure_dirs() {
  mkdir -p "$CONFIG_DIR" "$DATA_DIR" "$CACHE_DIR" 2>/dev/null || return 1
}

sanitize_field() { printf '%s' "$1" | tr '\t\r\n' '   '; }

log_op() { # log_op action package detail result
  ensure_dirs || return 0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(now_iso)" "$(sanitize_field "$1")" \
    "$(sanitize_field "$2")" "${BACKEND:-none}" "$(sanitize_field "$3")" \
    "$(sanitize_field "$4")" >> "$HISTORY_FILE" 2>/dev/null || true
  printf '%s [%s] pkg=%s backend=%s %s -> %s\n' "$(now_iso)" "$1" "$2" \
    "${BACKEND:-none}" "$3" "$4" >> "$LOG_FILE" 2>/dev/null || true
}

# --- Config (parse thủ công, không source để tránh chèn lệnh) ---
config_get() { # config_get key
  local key="$1" line=""
  [ -f "$CONFIG_FILE" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$key="*) printf '%s' "${line#*=}"; return 0 ;; esac
  done < "$CONFIG_FILE"
  return 0
}

config_set() { # config_set key value
  local key="$1" val="$2" tmp="" line=""
  ensure_dirs || return 1
  tmp="$CACHE_DIR/config.tmp.$$"
  : > "$tmp" || return 1
  if [ -f "$CONFIG_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      case "$line" in "$key="*) ;; *) printf '%s\n' "$line" >> "$tmp" ;; esac
    done < "$CONFIG_FILE"
  fi
  printf '%s=%s\n' "$key" "$val" >> "$tmp"
  mv "$tmp" "$CONFIG_FILE" || return 1
  chmod 600 "$CONFIG_FILE" 2>/dev/null || true
  # Đọc lại xác nhận
  [ "$(config_get "$key")" = "$val" ]
}

config_unset() { # config_unset key
  local key="$1" tmp="" line=""
  ensure_dirs || return 1
  [ -f "$CONFIG_FILE" ] || return 0
  tmp="$CACHE_DIR/config.tmp.$$"
  : > "$tmp" || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in "$key="*) ;; *) printf '%s\n' "$line" >> "$tmp" ;; esac
  done < "$CONFIG_FILE"
  mv "$tmp" "$CONFIG_FILE" || return 1
  chmod 600 "$CONFIG_FILE" 2>/dev/null || true
  [ -z "$(config_get "$key")" ]
}

load_config() {
  ensure_dirs || true
  CURRENT_PACKAGE="$(config_get current_package)"
  local wi=""
  wi="$(config_get watch_interval)"
  [ -n "$wi" ] && WATCH_INTERVAL_CFG="$wi"
}

save_package_recent() {
  local pkg="$1" tmp="" line="" count=0
  ensure_dirs || return 0
  tmp="$CACHE_DIR/packages.tmp.$$"
  printf '%s\n' "$pkg" > "$tmp"
  if [ -f "$PACKAGES_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ -z "$line" ] && continue
      [ "$line" = "$pkg" ] && continue
      count=$((count+1)); [ "$count" -gt 19 ] && break
      printf '%s\n' "$line" >> "$tmp"
    done < "$PACKAGES_FILE"
  fi
  mv "$tmp" "$PACKAGES_FILE" 2>/dev/null || true
}

recent_file_for() { printf '%s/recent_%s' "$CONFIG_DIR" "$1"; }

save_recent_folder() { # purpose rel
  local purpose="$1" rel="$2" f="" tmp="" line="" count=0
  ensure_dirs || return 0
  f="$(recent_file_for "$purpose")"
  tmp="$CACHE_DIR/recent.tmp.$$"
  printf '%s\n' "$rel" > "$tmp"
  if [ -f "$f" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ "$line" = "$rel" ] && continue
      count=$((count+1)); [ "$count" -gt 9 ] && break
      printf '%s\n' "$line" >> "$tmp"
    done < "$f"
  fi
  mv "$tmp" "$f" 2>/dev/null || true
}

get_recent_folder() { # purpose -> dòng đầu (có thể rỗng = gốc Download)
  local f=""
  f="$(recent_file_for "$1")"
  if [ -f "$f" ]; then IFS= read -r line < "$f" || line=""; printf '%s' "${line:-}"; fi
}

# --- Thiết lập thư mục tùy chỉnh (thư mục con của Download cho từng thao tác) ---
# purpose: pull | push | backup | restore | watch | trash | log
# Giá trị lưu trong config folder_<purpose>, hỗ trợ {package} thay bằng package hiện tại.
# "." nghĩa là gốc Download. Chưa thiết lập thì dùng thư mục gần nhất/mặc định.
folder_label() {
  case "$1" in
    pull) printf 'Copy ra (đích)' ;;
    push) printf 'Đẩy vào (nguồn)' ;;
    backup) printf 'Sao lưu (đích)' ;;
    restore) printf 'Khôi phục (nguồn bản sao lưu)' ;;
    watch) printf 'Theo dõi (đích file mới)' ;;
    trash) printf 'Sao lưu trước ghi đè/xóa' ;;
    log) printf 'Xuất log chẩn đoán' ;;
    *) printf '%s' "$1" ;;
  esac
}

folder_default_template() { # purpose -> mẫu mặc định (có thể chứa {package})
  case "$1" in
    push) printf '.' ;;
    log) printf 'AndroidData/logs' ;;
    *) printf 'AndroidData/{package}' ;;
  esac
}

valid_folder_purpose() {
  case "$1" in pull|push|backup|restore|watch|trash|log) return 0 ;; *) return 1 ;; esac
}

get_custom_folder_template() { # purpose -> mẫu đang thiết lập (rỗng nếu chưa)
  config_get "folder_$1"
}

set_custom_folder() { # purpose rel-template (rỗng hoặc . = gốc Download)
  local purpose="$1" rel="$2"
  valid_folder_purpose "$purpose" || return 1
  [ -z "$rel" ] && rel="."
  config_set "folder_$purpose" "$rel" || return 1
  local resolved="${rel//\{package\}/$CURRENT_PACKAGE}"
  [ "$resolved" = "." ] && resolved=""
  save_recent_folder "$purpose" "$resolved"
}

reset_custom_folder() { # purpose (rỗng = tất cả)
  if [ -n "${1:-}" ]; then
    valid_folder_purpose "$1" || return 1
    config_unset "folder_$1"
  else
    local purpose=""
    for purpose in pull push backup restore watch trash log; do
      config_unset "folder_$purpose" || return 1
    done
  fi
}

# Thư mục sẽ dùng cho một thao tác: tùy chỉnh -> gần nhất -> mặc định.
custom_folder_for() { # purpose [package]
  local purpose="$1" pkg="${2:-$CURRENT_PACKAGE}" tpl=""
  tpl="$(get_custom_folder_template "$purpose")"
  if [ -z "$tpl" ]; then
    case "$purpose" in
      pull|push|backup) tpl="$(get_recent_folder "$purpose")" ;;
      restore) tpl="$(get_recent_folder backup)" ;;
      watch) tpl="$(get_recent_folder watch)"; [ -z "$tpl" ] && tpl="$(get_recent_folder pull)" ;;
    esac
  fi
  [ -z "$tpl" ] && tpl="$(folder_default_template "$purpose")"
  tpl="${tpl//\{package\}/$pkg}"
  [ "$tpl" = "." ] && tpl=""
  printf '%s' "$tpl"
}

show_custom_folders() {
  local purpose="" tpl="" resolved=""
  for purpose in pull push backup restore watch trash log; do
    tpl="$(get_custom_folder_template "$purpose")"
    resolved="$(custom_folder_for "$purpose" "$CURRENT_PACKAGE")"
    if [ -n "$tpl" ]; then
      say "  $(folder_label "$purpose"): $(download_display "$resolved") [tùy chỉnh: $tpl]"
    else
      say "  $(folder_label "$purpose"): $(download_display "$resolved") [mặc định/gần nhất]"
    fi
  done
}

cmd_config() { # [show] | set <purpose> <thư-mục-con> | reset [purpose]
  local action="${1:-show}"
  case "$action" in
    show|'')
      say "Thiết lập thư mục tùy chỉnh (thư mục con của Download):"
      show_custom_folders
      say "Đổi bằng: adata config set <pull|push|backup|restore|watch|trash|log> <thư-mục-con>"
      say "Ví dụ: adata config set pull Game/Save/{package}"
      say "Đặt lại mặc định: adata config reset [purpose]"
      ;;
    set)
      local purpose="${2:-}" rel_in="${3:-}" rel=""
      valid_folder_purpose "$purpose" || { err "Purpose không hợp lệ: '$purpose' (pull|push|backup|restore|watch|trash|log)."; return 1; }
      [ -n "$rel_in" ] || { err "Cách dùng: adata config set $purpose <thư-mục-con-của-Download> (dùng . cho gốc Download, {package} cho tên package)."; return 1; }
      rel="$(normalize_rel "$rel_in")" || { err "Thư mục tùy chỉnh không hợp lệ: '$rel_in' (đường dẫn tương đối so với Download, không dùng ..)."; return 1; }
      set_custom_folder "$purpose" "$rel" || { err "Không lưu được thiết lập thư mục."; return 1; }
      say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$(custom_folder_for "$purpose" "$CURRENT_PACKAGE")")"
      log_op config "" "folder_$purpose=$rel" ok
      ;;
    reset)
      local purpose="${2:-}"
      if [ -n "$purpose" ] && ! valid_folder_purpose "$purpose"; then
        err "Purpose không hợp lệ: '$purpose' (pull|push|backup|restore|watch|trash|log)."; return 1
      fi
      reset_custom_folder "$purpose" || { err "Không đặt lại được thiết lập thư mục."; return 1; }
      if [ -n "$purpose" ]; then say "Đã đặt lại thư mục $(folder_label "$purpose") về mặc định."
      else say "Đã đặt lại tất cả thư mục tùy chỉnh về mặc định."; fi
      ;;
    *) err "Cách dùng: adata config [show|set <purpose> <thư-mục-con>|reset [purpose]]"; return 1 ;;
  esac
}

# Đổi một thư mục tùy chỉnh trong menu: chọn bằng bộ chọn hoặc nhập tay.
menu_set_custom_folder() { # purpose
  local purpose="$1" mode="" rel_in="" rel=""
  screen_header "Thiết lập thư mục: $(folder_label "$purpose")"
  say "Thư mục $(folder_label "$purpose") hiện tại: $(download_display "$(custom_folder_for "$purpose" "$CURRENT_PACKAGE")")"
  say "1. Chọn bằng bộ chọn thư mục con của Download"
  say "2. Nhập đường dẫn tùy chỉnh trực tiếp (nhiều cấp, hỗ trợ {package}, . = gốc Download)"
  say "0. Hủy"
  prompt_line "Chọn cách thiết lập" mode "0"
  case "$mode" in
    1)
      if choose_download_subfolder "$purpose" "$(custom_folder_for "$purpose" "$CURRENT_PACKAGE")"; then
        set_custom_folder "$purpose" "$PICKED_REL" && \
          say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$PICKED_REL")"
      else
        say "Đã hủy, giữ nguyên thiết lập cũ."
      fi ;;
    2)
      prompt_line "Đường dẫn tương đối so với Download (ví dụ Game/Save/{package})" rel_in ""
      rel="$(normalize_rel "$rel_in")" || { warn "Đường dẫn không hợp lệ: '$rel_in' (không dùng .., không dùng đường dẫn tuyệt đối). Giữ nguyên thiết lập cũ."; return 1; }
      set_custom_folder "$purpose" "$rel" && \
        say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$(custom_folder_for "$purpose" "$CURRENT_PACKAGE")") [mẫu: ${rel:-.}]"
      ;;
    0|'') say "Đã hủy, giữ nguyên thiết lập cũ." ;;
    *) warn "Lựa chọn không hợp lệ." ;;
  esac
}

# --- Validate ---
valid_package() {
  local pkg="$1"
  case "$pkg" in ''|*/*|*\\*|*' '*|*..*|.*|*.) return 1 ;; esac
  printf '%s' "$pkg" | grep -Eq '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'
}

require_package() {
  local pkg="$1"
  if ! valid_package "$pkg"; then
    err "Package không hợp lệ: '$pkg'. Ví dụ đúng: com.example.app (chỉ chữ, số, dấu chấm, gạch dưới; không chứa /, .., khoảng trắng)."
    return 1
  fi
}

# Chuẩn hóa đường dẫn tương đối: bỏ ./ đầu, / cuối; "." hoặc rỗng -> rỗng (gốc).
# Từ chối: tuyệt đối, thành phần .., thành phần rỗng (//), ký tự điều khiển.
normalize_rel() { # in ra kết quả, mã thoát !=0 nếu không hợp lệ
  local p="$1"
  case "$p" in
    /*) return 1 ;;
    *$'\n'*|*$'\r'*|*$'\t'*) return 1 ;;
  esac
  while [ "${p#./}" != "$p" ]; do p="${p#./}"; done
  while [ -n "$p" ] && [ "${p%/}" != "$p" ]; do p="${p%/}"; done
  [ "$p" = "." ] && p=""
  if [ -z "$p" ]; then printf ''; return 0; fi
  case "/$p/" in
    */../*) return 1 ;;
    *//*) return 1 ;;
  esac
  printf '%s' "$p"
}

valid_hostport() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._-]+:[0-9]{1,5}$'
}

shq() { # quote cho adb shell (single-quote)
  local s="$1"
  s=${s//\'/\'\\\'\'}
  printf "'%s'" "$s"
}

pkg_root() { printf '%s/%s' "$ANDROID_DATA_ROOT" "$1"; }

remote_path() { # pkg rel
  if [ -z "$2" ]; then pkg_root "$1"; else printf '%s/%s/%s' "$ANDROID_DATA_ROOT" "$1" "$2"; fi
}

download_display() { # rel -> các dạng đường dẫn dễ hiểu
  local rel="$1"
  if [ -z "$rel" ]; then
    printf 'Download/  (/sdcard/Download/  |  ~/storage/downloads/)'
  else
    printf 'Download/%s  (/sdcard/Download/%s  |  ~/storage/downloads/%s)' "$rel" "$rel" "$rel"
  fi
}

# --- Phía Download: resolve thư mục con ---
# resolve_download_dir <input> <create:0/1> -> đặt DL_REL, DL_ABS; 0 nếu ok
DL_REL=""; DL_ABS=""
resolve_download_dir() {
  local input="$1" create="${2:-0}" rel="" abs="" real_root="" real_abs=""
  DL_REL=""; DL_ABS=""
  case "$input" in
    /sdcard/Download) rel="" ;;
    /sdcard/Download/*) rel="${input#/sdcard/Download/}" ;;
    "$DOWNLOAD_ROOT") rel="" ;;
    "$DOWNLOAD_ROOT"/*) rel="${input#"$DOWNLOAD_ROOT"/}" ;;
    /*)
      err "Đường dẫn tuyệt đối ngoài Download bị từ chối: $input. Hãy dùng đường dẫn tương đối so với Download, ví dụ: Game/Save/2026"
      return 1 ;;
    *) rel="$input" ;;
  esac
  rel="$(normalize_rel "$rel")" || {
    err "Đường dẫn thư mục con của Download không hợp lệ: '$input' (không dùng .. để thoát khỏi Download, không dùng //)."
    return 1
  }
  if [ -z "$rel" ]; then abs="$DOWNLOAD_ROOT"; else abs="$DOWNLOAD_ROOT/$rel"; fi
  # Symlink thoát khỏi Download? Kiểm tra cả thư mục cha gần nhất đã tồn tại,
  # vì thư mục đích cuối có thể chưa được tạo (ví dụ Download/link/sub).
  local ancestor="$abs"
  while [ ! -e "$ancestor" ] && [ "$ancestor" != "/" ]; do ancestor="$(dirname "$ancestor")"; done
  if [ -e "$ancestor" ]; then
    real_root="$(cd "$DOWNLOAD_ROOT" 2>/dev/null && pwd -P)"
    real_abs="$(cd "$ancestor" 2>/dev/null && pwd -P)"
    if [ -n "$real_root" ] && [ -n "$real_abs" ]; then
      case "$real_abs" in
        "$real_root"|"$real_root"/*) ;;
        *)
          warn "Thư mục '$ancestor' là symlink trỏ ra ngoài Download: $real_abs"
          if ! confirm "Vẫn tiếp tục dùng thư mục ngoài Download này?"; then
            err "Đã hủy vì thư mục đích nằm ngoài Download."
            return 1
          fi
          ;;
      esac
    fi
  fi
  if [ -e "$abs" ]; then
    if [ ! -d "$abs" ]; then
      err "Đường dẫn đích tồn tại nhưng không phải thư mục: $abs"
      return 1
    fi
  else
    if [ "$create" = "1" ]; then
      if ! confirm "Thư mục $(download_display "$rel") chưa tồn tại. Tạo mới?"; then
        err "Đã hủy: thư mục đích chưa tồn tại và chưa được tạo."
        return 1
      fi
      mkdir -p "$abs" || { err "Không tạo được thư mục: $abs"; return 1; }
    else
      err "Thư mục con của Download không tồn tại: $(download_display "$rel")"
      return 1
    fi
  fi
  DL_REL="$rel"; DL_ABS="$abs"
  return 0
}

check_download_writable() {
  local dir="$1" need="${2:-0}" avail_kb=""
  if [ ! -w "$dir" ]; then
    err "Thư mục đích không ghi được: $dir. Hãy chạy termux-setup-storage và cấp quyền bộ nhớ cho Termux."
    return 1
  fi
  if [ "$need" -gt 0 ] 2>/dev/null; then
    avail_kb="$(df -k "$dir" 2>/dev/null | awk 'NR==2{print $4}')"
    case "$avail_kb" in ''|*[!0-9]*) ;;
      *) if [ $((avail_kb*1024)) -lt "$need" ]; then
           err "Dung lượng trống không đủ: cần khoảng $(human_size "$need"), còn khoảng $(human_size $((avail_kb*1024)))."
           return 1
         fi ;;
    esac
  fi
  return 0
}

# Bộ chọn thư mục con của Download dùng chung.
# choose_download_subfolder <purpose> <default_rel> -> PICKED_REL, PICKED_ABS
PICKED_REL=""; PICKED_ABS=""
choose_download_subfolder() {
  local purpose="$1" cur="" page=1 input="" name="" i=0 total=0 pages=1
  local -a dirs=()
  cur="$(normalize_rel "${2:-}")" || cur=""
  # Nếu mặc định chưa tồn tại, bắt đầu ở gốc nhưng vẫn gợi ý tạo ở mục nhập tay.
  if [ -n "$cur" ] && [ ! -d "$DOWNLOAD_ROOT/$cur" ]; then cur=""; fi
  while true; do
    dirs=()
    local base="$DOWNLOAD_ROOT"
    [ -n "$cur" ] && base="$DOWNLOAD_ROOT/$cur"
    if [ -d "$base" ]; then
      local entry=""
      for entry in "$base"/*; do
        [ -d "$entry" ] || continue
        dirs+=("$(basename "$entry")")
      done
    fi
    total=${#dirs[@]}
    pages=$(( (total + 19) / 20 )); [ "$pages" -lt 1 ] && pages=1
    [ "$page" -gt "$pages" ] && page=$pages
    screen_header "Chọn thư mục con của Download ($purpose)"
    say "Hiện tại: $(download_display "$cur")"
    [ "$DOWNLOAD_ROOT" != "$HOME/storage/downloads" ] && say "Đường dẫn thật: $base"
    if [ "$total" -eq 0 ]; then
      say "(Không có thư mục con nào ở cấp này)"
    else
      local start=$(( (page-1)*20 )) end=$(( page*20 ))
      [ "$end" -gt "$total" ] && end=$total
      i=$start
      while [ "$i" -lt "$end" ]; do
        printf '  %2d. %s/\n' "$((i+1))" "${dirs[$i]}"
        i=$((i+1))
      done
      say "Trang $page/$pages (n: trang sau, p: trang trước)"
    fi
    say "  0. Chọn thư mục hiện tại"
    say "  .. Lên thư mục cha (không lên trên Download)"
    say "  c. Tạo thư mục con mới (nhập tên hoặc đường dẫn nhiều cấp)"
    say "  i. Nhập đường dẫn tương đối so với Download (Enter = gốc Download)"
    say "  r. Chọn từ thư mục đã dùng gần đây"
    say "  q. Hủy"
    printf 'Lựa chọn: '
    IFS= read -r input || return 1
    case "$input" in
      0)
        PICKED_REL="$cur"
        if [ -z "$cur" ]; then PICKED_ABS="$DOWNLOAD_ROOT"; else PICKED_ABS="$DOWNLOAD_ROOT/$cur"; fi
        mkdir -p "$PICKED_ABS" 2>/dev/null || true
        save_recent_folder "$purpose" "$cur"
        return 0 ;;
      q|Q) return 1 ;;
      ..)
        if [ -z "$cur" ]; then warn "Đã ở gốc Download, không lên trên được nữa."
        else case "$cur" in */*) cur="${cur%/*}" ;; *) cur="" ;; esac; page=1; fi ;;
      n|N) [ "$page" -lt "$pages" ] && page=$((page+1)) ;;
      p|P) [ "$page" -gt 1 ] && page=$((page-1)) ;;
      c|C)
        prompt_line "Tên thư mục con mới (ví dụ Save hoặc Game/Save/2026)" name ""
        local newrel=""
        if [ -z "$cur" ]; then newrel="$name"; else newrel="$cur/$name"; fi
        newrel="$(normalize_rel "$newrel")" || { warn "Tên thư mục không hợp lệ (không dùng ..)."; continue; }
        if confirm "Tạo thư mục $(download_display "$newrel")?"; then
          if mkdir -p "$DOWNLOAD_ROOT/$newrel"; then cur="$newrel"; page=1; say "Đã tạo: $(download_display "$cur")"
          else warn "Không tạo được thư mục."; fi
        fi ;;
      i|I)
        prompt_line "Đường dẫn tương đối so với Download" name ""
        local rel2=""
        rel2="$(normalize_rel "$name")" || { warn "Đường dẫn không hợp lệ (không dùng .. để thoát Download)."; continue; }
        if [ -d "$DOWNLOAD_ROOT/$rel2" ] || { [ -z "$rel2" ] && [ -d "$DOWNLOAD_ROOT" ]; }; then
          cur="$rel2"; page=1
        elif confirm "Thư mục $(download_display "$rel2") chưa tồn tại. Tạo mới?"; then
          mkdir -p "$DOWNLOAD_ROOT/$rel2" && cur="$rel2" && page=1
        fi ;;
      r|R)
        local rf="" line="" idx=0
        local -a recents=()
        rf="$(recent_file_for "$purpose")"
        if [ -f "$rf" ]; then
          while IFS= read -r line || [ -n "$line" ]; do recents+=("$line"); done < "$rf"
        fi
        if [ "${#recents[@]}" -eq 0 ]; then warn "Chưa có thư mục gần đây cho thao tác này."; continue; fi
        idx=0
        while [ "$idx" -lt "${#recents[@]}" ]; do
          printf '  %2d. %s\n' "$((idx+1))" "$(download_display "${recents[$idx]}")"
          idx=$((idx+1))
        done
        prompt_line "Chọn số (0 để hủy)" name "0"
        case "$name" in ''|*[!0-9]*) warn "Số không hợp lệ." ;;
          *) if [ "$name" -ge 1 ] && [ "$name" -le "${#recents[@]}" ]; then
               cur="${recents[$((name-1))]}"; page=1
               [ -n "$cur" ] && [ ! -d "$DOWNLOAD_ROOT/$cur" ] && mkdir -p "$DOWNLOAD_ROOT/$cur"
             fi ;;
        esac ;;
      ''|*[!0-9]*) warn "Lựa chọn không hợp lệ." ;;
      *)
        if [ "$input" -ge 1 ] && [ "$input" -le "$total" ]; then
          name="${dirs[$((input-1))]}"
          if [ -z "$cur" ]; then cur="$name"; else cur="$cur/$name"; fi
          page=1
        else warn "Số ngoài phạm vi."; fi ;;
    esac
  done
}

# --- ADB ---
adb_available() { command -v "$ADB_BIN" >/dev/null 2>&1; }

ensure_adb_installed() {
  if adb_available; then return 0; fi
  err "Chưa cài adb (android-tools) trong Termux."
  say "Cài bằng lệnh: pkg install android-tools"
  if command -v pkg >/dev/null 2>&1 && is_tty; then
    if confirm "Cài android-tools ngay bây giờ?"; then
      pkg install -y android-tools || { err "Cài android-tools thất bại. Hãy chạy tay: pkg install android-tools"; return 1; }
      adb_available && return 0
    fi
  fi
  return 1
}

adb_state() {
  adb_available || { printf 'no-adb'; return 0; }
  local st=""
  st="$("$ADB_BIN" get-state 2>/dev/null | tr -d '\r' | head -n 1)"
  [ -z "$st" ] && st="offline"
  printf '%s' "$st"
}

adb_connected() { [ "$(adb_state)" = "device" ]; }

save_adb_address() {
  local addr="$1" back=""
  ensure_dirs || return 1
  printf '%s\n' "$addr" > "$ADB_ADDR_FILE" || return 1
  chmod 600 "$ADB_ADDR_FILE" 2>/dev/null || true
  IFS= read -r back < "$ADB_ADDR_FILE" || back=""
  [ "$back" = "$addr" ]
}

saved_adb_address() {
  local addr=""
  if [ -f "$ADB_ADDR_FILE" ]; then IFS= read -r addr < "$ADB_ADDR_FILE" || addr=""; fi
  printf '%s' "${addr:-}"
}

# Tìm địa chỉ kết nối qua mDNS, in IP:cổng hoặc rỗng.
adb_mdns_discover() {
  adb_available || return 0
  local out="" line="" addr=""
  out="$("$ADB_BIN" mdns services 2>/dev/null)"
  while IFS= read -r line; do
    case "$line" in
      *_adb-tls-connect._tcp*)
        addr="$(printf '%s' "$line" | awk '{print $NF}' | tr -d '\r')"
        if valid_hostport "$addr"; then printf '%s' "$addr"; return 0; fi
        ;;
    esac
  done <<EOF
$out
EOF
  return 0
}

adb_try_connect() { # addr -> 0 nếu kết nối + get-state device
  local addr="$1" out=""
  valid_hostport "$addr" || { err "Địa chỉ ADB không hợp lệ: '$addr' (dạng IP:cổng, ví dụ 192.168.1.5:37123)."; return 1; }
  out="$("$ADB_BIN" connect "$addr" 2>&1)"
  say "$out"
  if adb_connected; then return 0; fi
  # Một số bản adb cần chờ ngắn rồi mới báo device.
  sleep 1
  adb_connected
}

cmd_adb_connect() {
  ensure_adb_installed || return 1
  if adb_connected; then
    say "ADB không dây đã kết nối sẵn (trạng thái: device)."
    return 0
  fi
  local addr=""
  addr="$(saved_adb_address)"
  if [ -n "$addr" ]; then
    say "Thử kết nối lại tới địa chỉ đã lưu: $addr"
    if adb_try_connect "$addr"; then
      say "Kết nối ADB thành công: $addr"
      log_op "adb-connect" "${CURRENT_PACKAGE:-}" "$addr" "ok"
      return 0
    fi
    warn "Địa chỉ đã lưu không kết nối được (cổng kết nối thường đổi sau khi khởi động lại hoặc tắt/bật Gỡ lỗi không dây)."
  fi
  say "Đang tìm thiết bị qua mDNS (adb mdns services)..."
  addr="$(adb_mdns_discover)"
  if [ -n "$addr" ]; then
    say "Tìm thấy địa chỉ kết nối: $addr"
    if adb_try_connect "$addr"; then
      save_adb_address "$addr" || warn "Kết nối được nhưng không lưu được địa chỉ."
      say "Kết nối ADB thành công: $addr (đã lưu địa chỉ kết nối, không lưu mã ghép nối)."
      log_op "adb-connect" "${CURRENT_PACKAGE:-}" "$addr" "ok-mdns"
      return 0
    fi
  fi
  err "Chưa kết nối được ADB không dây."
  say "Cách khắc phục: bật Wi-Fi (cùng mạng), bật Tùy chọn nhà phát triển > Gỡ lỗi không dây, rồi chạy mục 3 (Thiết lập ADB không dây) để ghép nối lại. Cổng ghép nối và cổng kết nối là hai cổng khác nhau."
  log_op "adb-connect" "${CURRENT_PACKAGE:-}" "${addr:-}" "fail"
  return 1
}

cmd_adb_setup() {
  ensure_adb_installed || return 1
  say ""
  say "=== Thiết lập ADB không dây (không Shizuku, không root, không máy tính) ==="
  say "1. Bật Wi-Fi trên điện thoại."
  say "2. Cài đặt > Tùy chọn nhà phát triển > bật Gỡ lỗi không dây (Wireless debugging)."
  say "3. Vào Gỡ lỗi không dây > Ghép nối thiết bị bằng mã ghép nối."
  say "   Màn hình sẽ hiện địa chỉ IP:cổng ghép nối và mã 6 số."
  say "   Mẹo: mở Termux dạng cửa sổ nổi/chia đôi màn hình để mã không đổi khi chuyển app."
  say "Mã ghép nối chỉ dùng một lần và KHÔNG được lưu ở bất cứ đâu."
  local pair_addr="" code="" connect_addr="" out=""
  prompt_line "Địa chỉ ghép nối IP:cổng (ở màn hình mã ghép nối)" pair_addr ""
  if ! valid_hostport "$pair_addr"; then
    err "Địa chỉ ghép nối không hợp lệ: '$pair_addr'. Hãy nhập dạng IP:cổng, ví dụ 192.168.1.5:37123."
    return 1
  fi
  if is_tty; then
    printf 'Mã ghép nối 6 số (không hiển thị, không lưu): '
    IFS= read -r -s code || code=""
    printf '\n'
  else
    IFS= read -r code || code=""
  fi
  case "$code" in ''|*[!0-9]*) err "Mã ghép nối phải là các chữ số (thường 6 số)."; code=""; return 1 ;; esac
  out="$("$ADB_BIN" pair "$pair_addr" "$code" 2>&1)"
  local pair_rc=$?
  code=""
  say "$out"
  if [ "$pair_rc" -ne 0 ]; then
    err "Ghép nối thất bại."
    say "Cách khắc phục: kiểm tra mã còn hạn không (mã đổi rất nhanh), địa chỉ phải là IP:cổng ở màn hình 'Ghép nối bằng mã' (khác cổng kết nối ở màn hình chính Gỡ lỗi không dây), điện thoại đang nối Wi-Fi. Hãy lấy mã mới rồi thử lại."
    log_op "adb-setup" "${CURRENT_PACKAGE:-}" "pair $pair_addr" "fail"
    return 1
  fi
  say "Ghép nối thành công. Đang tìm địa chỉ kết nối qua mDNS..."
  connect_addr="$(adb_mdns_discover)"
  if [ -n "$connect_addr" ]; then
    say "Tìm thấy địa chỉ kết nối: $connect_addr"
  else
    say "Không tự tìm thấy qua mDNS. Hãy xem IP:cổng ở màn hình chính Gỡ lỗi không dây (cổng này khác cổng ghép nối)."
    prompt_line "Địa chỉ kết nối IP:cổng" connect_addr ""
  fi
  if ! valid_hostport "$connect_addr"; then
    err "Địa chỉ kết nối không hợp lệ: '$connect_addr'."
    return 1
  fi
  if ! adb_try_connect "$connect_addr"; then
    err "Đã ghép nối nhưng chưa kết nối được tới $connect_addr."
    say "Cách khắc phục: kiểm tra lại IP:cổng kết nối ở màn hình Gỡ lỗi không dây, Wi-Fi còn bật không, rồi chạy mục 4 (Kết nối lại). Nếu cổng đã đổi, nhập cổng mới."
    log_op "adb-setup" "${CURRENT_PACKAGE:-}" "connect $connect_addr" "fail"
    return 1
  fi
  if save_adb_address "$connect_addr"; then
    say "Đã lưu địa chỉ kết nối $connect_addr vào $ADB_ADDR_FILE (chmod 600). Mã ghép nối không được lưu."
  else
    warn "Kết nối được nhưng lưu địa chỉ thất bại; lần sau có thể phải nhập lại."
  fi
  # Đọc thử vô hại
  local probe=""
  probe="$("$ADB_BIN" shell echo adata-ok 2>/dev/null | tr -d '\r')"
  if [ "$probe" = "adata-ok" ]; then
    say "Kiểm chứng ADB shell: OK."
  else
    warn "ADB báo đã kết nối nhưng lệnh đọc thử chưa trả về như mong đợi."
  fi
  log_op "adb-setup" "${CURRENT_PACKAGE:-}" "connect $connect_addr" "ok"
  return 0
}

# --- Backend + thao tác phía Android/data ---
# Trạng thái thư mục package qua trực tiếp: ok | blocked | missing | unknown
direct_pkg_state() {
  local root=""
  root="$(pkg_root "$1")"
  if ls "$root" >/dev/null 2>&1; then printf 'ok'; return 0; fi
  if [ -e "$root" ]; then printf 'blocked'; return 0; fi
  printf 'unknown'
}

adb_pkg_exists() {
  local root=""
  root="$(pkg_root "$1")"
  "$ADB_BIN" shell "test -d $(shq "$root")" >/dev/null 2>&1
}

# ensure_backend pkg -> đặt BACKEND, 0 nếu dùng được
ensure_backend() {
  local pkg="$1" state=""
  BACKEND=""
  require_package "$pkg" || return 1
  case "$BACKEND_MODE" in
    direct)
      state="$(direct_pkg_state "$pkg")"
      if [ "$state" = "ok" ]; then BACKEND="direct"; return 0; fi
      if [ "$state" = "blocked" ]; then
        err "Thư mục $(pkg_root "$pkg") tồn tại nhưng Android chặn Termux đọc trực tiếp (scoped storage)."
      else
        err "Không đọc trực tiếp được $(pkg_root "$pkg"): thư mục không tồn tại hoặc Android đang chặn quyền."
      fi
      say "Hãy dùng ADB không dây (mục 3) hoặc mở app Files của hệ thống để copy thủ công."
      return 1 ;;
    adb)
      ensure_adb_installed || return 1
      if ! adb_connected; then
        # Thử kết nối lại bằng địa chỉ đã lưu / mDNS trước khi bỏ cuộc.
        cmd_adb_connect >/dev/null 2>&1 || true
      fi
      if ! adb_connected; then
        err "ADB không dây chưa kết nối. Hãy chạy mục 3 (Thiết lập) hoặc mục 4 (Kết nối lại)."
        say "Nếu không dùng được ADB, hãy mở app Files của hệ thống để copy thủ công."
        return 1
      fi
      if adb_pkg_exists "$pkg"; then BACKEND="adb"; return 0; fi
      err "Qua ADB cũng không thấy thư mục $(pkg_root "$pkg"). Package có thể chưa được cài, chưa chạy lần nào, hoặc tên package sai."
      return 1 ;;
    auto)
      state="$(direct_pkg_state "$pkg")"
      if [ "$state" = "ok" ]; then BACKEND="direct"; return 0; fi
      if adb_available; then
        if ! adb_connected; then cmd_adb_connect >/dev/null 2>&1 || true; fi
        if adb_connected; then
          if adb_pkg_exists "$pkg"; then BACKEND="adb"; return 0; fi
          err "Không thấy thư mục $(pkg_root "$pkg") qua ADB. Package có thể chưa cài/chưa chạy lần nào hoặc tên package sai."
          return 1
        fi
      fi
      if [ "$state" = "blocked" ]; then
        err "Thư mục $(pkg_root "$pkg") tồn tại nhưng Android chặn Termux đọc trực tiếp, và ADB không dây chưa kết nối."
      else
        err "Chưa truy cập được $(pkg_root "$pkg"): thư mục không tồn tại hoặc Android đang chặn quyền, và ADB không dây chưa kết nối."
      fi
      say "Bước tiếp theo: chạy mục 3 để thiết lập ADB không dây trên điện thoại (không cần Shizuku/root/máy tính), hoặc mở app Files của hệ thống để copy thủ công."
      return 1 ;;
    *)
      err "ADATA_BACKEND không hợp lệ: $BACKEND_MODE (chỉ auto|direct|adb)."
      return 1 ;;
  esac
}

backend_label() {
  case "${BACKEND:-}" in
    direct) printf 'Trực tiếp' ;;
    adb) printf 'ADB không dây' ;;
    *) printf 'Chưa kết nối' ;;
  esac
}

remote_exists() { # pkg rel
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "test -e $(shq "$p")" >/dev/null 2>&1
  else
    [ -e "$p" ]
  fi
}

remote_is_dir() {
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "test -d $(shq "$p")" >/dev/null 2>&1
  else
    [ -d "$p" ]
  fi
}

# Liệt kê tên mục con (mỗi dòng một tên). Tên chứa ký tự xuống dòng không hỗ trợ.
remote_list_names() { # pkg rel
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "ls -1 $(shq "$p")" 2>/dev/null | tr -d '\r'
  else
    ls -1 "$p" 2>/dev/null
  fi
}

remote_size() { # pkg rel -> byte hoặc rỗng
  local p="" out=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    out="$("$ADB_BIN" shell "stat -c %s $(shq "$p") 2>/dev/null || wc -c < $(shq "$p")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
  else
    out="$(stat -c %s "$p" 2>/dev/null || wc -c < "$p" 2>/dev/null | awk '{print $1}')"
  fi
  case "$out" in ''|*[!0-9]*) printf '' ;; *) printf '%s' "$out" ;; esac
}

remote_mtime() { # pkg rel -> epoch hoặc rỗng
  local p="" out=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    out="$("$ADB_BIN" shell "stat -c %Y $(shq "$p")" 2>/dev/null | tr -d '\r' | head -n 1)"
  else
    out="$(stat -c %Y "$p" 2>/dev/null)"
  fi
  case "$out" in ''|*[!0-9]*) printf '' ;; *) printf '%s' "$out" ;; esac
}

remote_sha256() { # pkg rel -> hash hoặc rỗng
  local p="" out=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    out="$("$ADB_BIN" shell "sha256sum $(shq "$p")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
  else
    command -v sha256sum >/dev/null 2>&1 || { printf ''; return 0; }
    out="$(sha256sum "$p" 2>/dev/null | awk '{print $1}')"
  fi
  case "$out" in *[!0-9a-fA-F]*|'') printf '' ;; *) printf '%s' "$out" ;; esac
}

local_sha256() {
  command -v sha256sum >/dev/null 2>&1 || { printf ''; return 0; }
  sha256sum "$1" 2>/dev/null | awk '{print $1}'
}

# Liệt kê đệ quy: mỗi dòng "d<TAB>rel" hoặc "f<TAB>rel" tương đối so với pkg root,
# giới hạn độ sâu. rel gốc = "" (toàn bộ package) hoặc thư mục con.
remote_find_all() { # pkg rel maxdepth
  local pkg="$1" rel="$2" maxdepth="${3:-32}" p="" line="" r=""
  p="$(remote_path "$pkg" "$rel")"
  if [ "$BACKEND" = "adb" ]; then
    # find của toybox hỗ trợ -maxdepth; in kèm loại bằng test trong shell xa sẽ chậm,
    # nên lấy danh sách đường dẫn rồi phân loại bằng find -type d riêng.
    local dirs="" files=""
    dirs="$("$ADB_BIN" shell "find $(shq "$p") -maxdepth $maxdepth -type d" 2>/dev/null | tr -d '\r')"
    files="$("$ADB_BIN" shell "find $(shq "$p") -maxdepth $maxdepth -type f" 2>/dev/null | tr -d '\r')"
    printf '%s\n' "$dirs" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      r="${line#"$(pkg_root "$pkg")"/}"
      [ "$line" = "$(pkg_root "$pkg")" ] && continue
      printf 'd\t%s\n' "$r"
    done
    printf '%s\n' "$files" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      r="${line#"$(pkg_root "$pkg")"/}"
      printf 'f\t%s\n' "$r"
    done
  else
    find "$p" -maxdepth "$maxdepth" -type d 2>/dev/null | while IFS= read -r line; do
      [ "$line" = "$(pkg_root "$pkg")" ] && continue
      r="${line#"$(pkg_root "$pkg")"/}"
      printf 'd\t%s\n' "$r"
    done
    find "$p" -maxdepth "$maxdepth" -type f 2>/dev/null | while IFS= read -r line; do
      r="${line#"$(pkg_root "$pkg")"/}"
      printf 'f\t%s\n' "$r"
    done
  fi
}

remote_mkdir_p() { # pkg rel
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "mkdir -p $(shq "$p")" >/dev/null 2>&1
  else
    mkdir -p "$p" 2>/dev/null
  fi
}

remote_mv() { # pkg rel_src rel_dst
  local a="" b=""
  a="$(remote_path "$1" "$2")"; b="$(remote_path "$1" "$3")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "mv $(shq "$a") $(shq "$b")" >/dev/null 2>&1
  else
    mv "$a" "$b" 2>/dev/null
  fi
}

remote_rm() { # pkg rel (file hoặc thư mục)
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "rm -rf $(shq "$p")" >/dev/null 2>&1
  else
    rm -rf "$p" 2>/dev/null
  fi
}

# --- Copy một file từ package ra Download (có .part + đối chiếu) ---
# pull_one_file pkg rel dest_file conflict_mode -> 0 ok, 2 bỏ qua, 1 lỗi
pull_one_file() {
  local pkg="$1" rel="$2" dest="$3" mode="${4:-$CONFLICT_MODE}"
  local src="" size1="" size2="" part="" final_dest="$dest"
  src="$(remote_path "$pkg" "$rel")"
  if [ -e "$dest" ]; then
    if [ -z "$mode" ]; then
      if is_tty; then
        say "File đích đã tồn tại: $dest"
        printf 'Chọn: [o] ghi đè, [r] đổi tên tự động, [s] bỏ qua: '
        local ans=""; IFS= read -r ans || ans="s"
        case "$ans" in o|O) mode="overwrite" ;; r|R) mode="rename" ;; *) mode="skip" ;; esac
      else
        err "File đích đã tồn tại và chưa chọn cách xử lý (dùng --overwrite, --rename hoặc --skip): $dest"
        return 1
      fi
    fi
    case "$mode" in
      skip) say "Bỏ qua (đã tồn tại): $dest"; return 2 ;;
      rename)
        local base="" ext="" dir="" stem=""
        dir="$(dirname "$dest")"; base="$(basename "$dest")"
        case "$base" in *.*) stem="${base%.*}"; ext=".${base##*.}" ;; *) stem="$base"; ext="" ;; esac
        final_dest="$dir/${stem}-$(now_stamp)${ext}"
        local n=1
        while [ -e "$final_dest" ]; do final_dest="$dir/${stem}-$(now_stamp)-$n${ext}"; n=$((n+1)); done
        say "Đổi tên đích thành: $final_dest" ;;
      overwrite) ;;
      *) err "Chế độ xung đột không hợp lệ: $mode"; return 1 ;;
    esac
  fi
  mkdir -p "$(dirname "$final_dest")" || { err "Không tạo được thư mục đích: $(dirname "$final_dest")"; return 1; }
  size1="$(remote_size "$pkg" "$rel")"
  if [ -n "$size1" ]; then
    check_download_writable "$(dirname "$final_dest")" "$size1" || return 1
    # Kiểm tra dung lượng ổn định (file có thể đang được app ghi dở)
    case "$STABLE_WAIT" in ''|*[!0-9]*) ;;
      *) if [ "$STABLE_WAIT" -gt 0 ]; then
           sleep "$STABLE_WAIT"
           size2="$(remote_size "$pkg" "$rel")"
           if [ -n "$size2" ] && [ "$size2" != "$size1" ]; then
             err "File nguồn đang thay đổi dung lượng ($size1 -> $size2 byte): $rel. Hãy đóng app đích hoặc chờ ghi xong rồi copy lại."
             return 1
           fi
         fi ;;
    esac
  fi
  part="${final_dest}.part"
  rm -f "$part"
  if [ "$BACKEND" = "adb" ]; then
    if ! "$ADB_BIN" pull "$src" "$part" >/dev/null 2>&1; then
      rm -f "$part"
      err "adb pull thất bại: $src"
      return 1
    fi
  else
    if ! cp "$src" "$part" 2>/dev/null; then
      rm -f "$part"
      err "Copy trực tiếp thất bại: $src"
      return 1
    fi
  fi
  # Đối chiếu dung lượng
  local local_size=""
  local_size="$(stat -c %s "$part" 2>/dev/null || wc -c < "$part" | awk '{print $1}')"
  if [ -n "$size1" ] && [ "$local_size" != "$size1" ]; then
    rm -f "$part"
    err "Dung lượng không khớp sau khi copy: nguồn $size1 byte, đích $local_size byte ($rel). Đã xóa file .part."
    return 1
  fi
  # Đối chiếu SHA-256 khi khả thi
  if [ "$USE_SHA256" = "1" ]; then
    local rh="" lh=""
    rh="$(remote_sha256 "$pkg" "$rel")"
    lh="$(local_sha256 "$part")"
    if [ -n "$rh" ] && [ -n "$lh" ]; then
      if [ "$rh" != "$lh" ]; then
        rm -f "$part"
        err "SHA-256 không khớp sau khi copy: $rel. Đã xóa file .part."
        return 1
      fi
      say "Đã đối chiếu SHA-256 khớp: $rel"
    else
      warn "Không đối chiếu được SHA-256 cho $rel (thiếu sha256sum ở một phía); đã đối chiếu dung lượng."
    fi
  fi
  mv "$part" "$final_dest" || { err "Không đổi tên được file .part thành $final_dest"; return 1; }
  say "Đã copy: Android/data/$pkg/$rel -> $final_dest ($(human_size "${local_size:-0}"))"
  return 0
}

# pull_tree pkg rel dest_abs flat -> in số file ok qua biến PULL_OK/PULL_SKIP/PULL_FAIL
PULL_OK=0; PULL_SKIP=0; PULL_FAIL=0; PULL_BYTES=0
pull_tree() {
  local pkg="$1" rel="$2" dest_abs="$3" flat="${4:-0}"
  PULL_OK=0; PULL_SKIP=0; PULL_FAIL=0; PULL_BYTES=0
  local listing="" type="" r="" dest_file="" rc=0 sz=""
  listing="$(remote_find_all "$pkg" "$rel" 32)"
  if [ -z "$listing" ]; then
    # Thư mục rỗng: vẫn tạo thư mục đích tương ứng
    if [ -n "$rel" ] && [ "$flat" != "1" ]; then mkdir -p "$dest_abs/$rel"; else mkdir -p "$dest_abs"; fi
    say "Thư mục nguồn rỗng: Android/data/$pkg/$rel (đã tạo thư mục đích)."
    return 0
  fi
  while IFS="$(printf '\t')" read -r -u 3 type r; do
    [ -z "$r" ] && continue
    if [ "$type" = "d" ]; then
      if [ "$flat" = "1" ]; then mkdir -p "$dest_abs"; else mkdir -p "$dest_abs/$r"; fi
    else
      if [ "$flat" = "1" ]; then dest_file="$dest_abs/$(basename "$r")"; else dest_file="$dest_abs/$r"; fi
      pull_one_file "$pkg" "$r" "$dest_file" "$CONFLICT_MODE"
      rc=$?
      case "$rc" in
        0) PULL_OK=$((PULL_OK+1)); sz="$(remote_size "$pkg" "$r")"; case "$sz" in ''|*[!0-9]*) ;; *) PULL_BYTES=$((PULL_BYTES+sz)) ;; esac ;;
        2) PULL_SKIP=$((PULL_SKIP+1)) ;;
        *) PULL_FAIL=$((PULL_FAIL+1)) ;;
      esac
    fi
  done 3<<EOF
$listing
EOF
  [ "$PULL_FAIL" -eq 0 ]
}

# Phân tích cờ chung cho CLI: đặt OPT_TO, OPT_FROM, OPT_INTERVAL, OPT_ONCE, OPT_COMPRESS, OPT_BACKUP, OPT_NO_BACKUP, POS[]
OPT_TO=""; OPT_FROM=""; OPT_INTERVAL=""; OPT_ONCE=0; OPT_COMPRESS=0; OPT_BACKUP=""; OPT_NO_BACKUP=0
parse_opts() {
  OPT_TO=""; OPT_FROM=""; OPT_INTERVAL=""; OPT_ONCE=0; OPT_COMPRESS=0; OPT_BACKUP=""; OPT_NO_BACKUP=0
  POS=()
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --to) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --to"; return 1; }; OPT_TO="$1" ;;
      --to=*) OPT_TO="${1#--to=}" ;;
      --from) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --from"; return 1; }; OPT_FROM="$1" ;;
      --from=*) OPT_FROM="${1#--from=}" ;;
      --interval) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --interval"; return 1; }; OPT_INTERVAL="$1" ;;
      --interval=*) OPT_INTERVAL="${1#--interval=}" ;;
      --backup) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --backup"; return 1; }; OPT_BACKUP="$1" ;;
      --backup=*) OPT_BACKUP="${1#--backup=}" ;;
      --yes|-y) ASSUME_YES=1 ;;
      --overwrite) CONFLICT_MODE="overwrite" ;;
      --rename) CONFLICT_MODE="rename" ;;
      --skip) CONFLICT_MODE="skip" ;;
      --flat) FLAT=1 ;;
      --no-sha256) USE_SHA256=0 ;;
      --once) OPT_ONCE=1 ;;
      --compress) OPT_COMPRESS=1 ;;
      --no-backup) OPT_NO_BACKUP=1 ;;
      --) shift; while [ "$#" -gt 0 ]; do POS+=("$1"); shift; done; break ;;
      -*) err "Cờ không nhận diện được: $1 (xem adata --help)"; return 1 ;;
      *) POS+=("$1") ;;
    esac
    shift
  done
  return 0
}
POS=()

cmd_pull() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}" rel_in="${POS[1]:-}" rel=""
  [ -n "$pkg" ] && [ -n "$rel_in" ] || { err "Cách dùng: adata pull <package> <đường-dẫn-trong-package> [--to <thư-mục-con-của-Download>] [--yes] [--overwrite|--rename|--skip] [--flat]"; return 1; }
  require_package "$pkg" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Đường dẫn trong package không hợp lệ: '$rel_in' (không dùng .., không dùng đường dẫn tuyệt đối)."; return 1; }
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for pull "$pkg")"
  resolve_download_dir "$to_input" 1 || return 1
  ensure_backend "$pkg" || return 1
  if ! remote_exists "$pkg" "$rel"; then
    err "Không tồn tại trong package: Android/data/$pkg/$rel"
    log_op "pull" "$pkg" "$rel -> $DL_REL" "not-found"
    return 1
  fi
  say "Nguồn: Android/data/$pkg/$rel (backend: $(backend_label))"
  say "Đích: $(download_display "$DL_REL")"
  local rc=0
  if remote_is_dir "$pkg" "$rel"; then
    if [ -z "$rel" ] && [ "$FLAT" != "1" ]; then
      # Copy toàn bộ package: giữ cấu trúc dưới thư mục đích/<package>
      mkdir -p "$DL_ABS/$pkg"
      pull_tree "$pkg" "" "$DL_ABS/$pkg" 0; rc=$?
    else
      pull_tree "$pkg" "$rel" "$DL_ABS" "$FLAT"; rc=$?
    fi
    say "Kết quả copy thư mục: thành công $PULL_OK file, bỏ qua $PULL_SKIP, lỗi $PULL_FAIL."
    if [ "$rc" -ne 0 ]; then log_op "pull" "$pkg" "$rel -> $DL_REL" "fail"; return 1; fi
  else
    pull_one_file "$pkg" "$rel" "$DL_ABS/$(basename "$rel")" "$CONFLICT_MODE"
    rc=$?
    if [ "$rc" -eq 1 ]; then log_op "pull" "$pkg" "$rel -> $DL_REL" "fail"; return 1; fi
  fi
  save_recent_folder pull "$DL_REL"
  log_op "pull" "$pkg" "$rel -> $DL_REL" "ok"
  return 0
}

# Đẩy một file local vào package (backup trước ghi đè, .part phía xa, đối chiếu)
push_one_file() { # pkg local_file dest_rel no_backup
  local pkg="$1" local_file="$2" dest_rel="$3" no_backup="${4:-0}"
  local dest_path="" part_rel="" local_size="" remote_sz="" rh="" lh=""
  dest_path="$(remote_path "$pkg" "$dest_rel")"
  local_size="$(stat -c %s "$local_file" 2>/dev/null || wc -c < "$local_file" | awk '{print $1}')"
  # Thư mục cha phía xa
  local parent_rel=""
  case "$dest_rel" in */*) parent_rel="${dest_rel%/*}" ;; *) parent_rel="" ;; esac
  if [ -n "$parent_rel" ]; then
    remote_mkdir_p "$pkg" "$parent_rel" || { err "Không tạo được thư mục đích trong package: $parent_rel"; return 1; }
  fi
  if remote_exists "$pkg" "$dest_rel"; then
    if remote_is_dir "$pkg" "$dest_rel"; then
      err "Đích đã tồn tại và là thư mục, không ghi đè bằng file: Android/data/$pkg/$dest_rel"
      return 1
    fi
    if [ "$no_backup" = "1" ]; then
      warn "Ghi đè không sao lưu theo lựa chọn của bạn: Android/data/$pkg/$dest_rel"
    else
      local bak_rel="$(custom_folder_for trash "$pkg")/pre-overwrite-$(now_stamp)"; bak_rel="${bak_rel#/}"
      local saved_yes="$ASSUME_YES"; ASSUME_YES=1
      resolve_download_dir "$bak_rel" 1 >/dev/null || { ASSUME_YES="$saved_yes"; return 1; }
      ASSUME_YES="$saved_yes"
      say "Sao lưu file cũ trước khi ghi đè vào $(download_display "$DL_REL") ..."
      local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="rename"
      pull_one_file "$pkg" "$dest_rel" "$DL_ABS/$(basename "$dest_rel")" "rename" || {
        CONFLICT_MODE="$saved_conflict"
        err "Sao lưu file cũ thất bại, dừng ghi đè để an toàn."
        return 1
      }
      CONFLICT_MODE="$saved_conflict"
    fi
  fi
  part_rel="${dest_rel}.part-adata"
  if [ "$BACKEND" = "adb" ]; then
    if ! "$ADB_BIN" push "$local_file" "$(remote_path "$pkg" "$part_rel")" >/dev/null 2>&1; then
      remote_rm "$pkg" "$part_rel" || true
      err "adb push thất bại: $local_file -> Android/data/$pkg/$dest_rel"
      return 1
    fi
  else
    if ! cp "$local_file" "$(remote_path "$pkg" "$part_rel")" 2>/dev/null; then
      rm -f "$(remote_path "$pkg" "$part_rel")"
      err "Copy trực tiếp vào package thất bại: Android/data/$pkg/$dest_rel"
      return 1
    fi
  fi
  remote_sz="$(remote_size "$pkg" "$part_rel")"
  if [ -n "$remote_sz" ] && [ "$remote_sz" != "$local_size" ]; then
    remote_rm "$pkg" "$part_rel" || true
    err "Dung lượng không khớp sau khi đẩy: nguồn $local_size byte, đích $remote_sz byte. Đã xóa file tạm phía đích."
    return 1
  fi
  if [ "$USE_SHA256" = "1" ]; then
    rh="$(remote_sha256 "$pkg" "$part_rel")"
    lh="$(local_sha256 "$local_file")"
    if [ -n "$rh" ] && [ -n "$lh" ]; then
      if [ "$rh" != "$lh" ]; then
        remote_rm "$pkg" "$part_rel" || true
        err "SHA-256 không khớp sau khi đẩy: $dest_rel. Đã xóa file tạm phía đích."
        return 1
      fi
      say "Đã đối chiếu SHA-256 khớp: $dest_rel"
    else
      warn "Không đối chiếu được SHA-256 cho $dest_rel; đã đối chiếu dung lượng."
    fi
  fi
  remote_mv "$pkg" "$part_rel" "$dest_rel" || { err "Không đổi tên được file tạm thành $dest_rel trong package."; return 1; }
  say "Đã đẩy: $local_file -> Android/data/$pkg/$dest_rel ($(human_size "${local_size:-0}"))"
  return 0
}

cmd_push() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}" src_in="${POS[1]:-}" dest_in="${POS[2]:-}"
  [ -n "$pkg" ] && [ -n "$src_in" ] || { err "Cách dùng: adata push <package> <file-trong-Download> [thư-mục-con-đích] [--from <thư-mục-con-của-Download>] [--yes] [--no-backup]"; return 1; }
  require_package "$pkg" || return 1
  local dest_rel=""
  dest_rel="$(normalize_rel "$dest_in")" || { err "Thư mục đích trong package không hợp lệ: '$dest_in' (không dùng ..)."; return 1; }
  # Nguồn phía Download
  local src_abs="" src_rel_display=""
  if [ -n "$OPT_FROM" ]; then
    resolve_download_dir "$OPT_FROM" 0 || return 1
    local src_rel=""
    src_rel="$(normalize_rel "$src_in")" || { err "Tên file nguồn không hợp lệ: '$src_in' (không dùng ..)."; return 1; }
    [ -n "$src_rel" ] || { err "Thiếu tên file nguồn trong thư mục --from."; return 1; }
    src_abs="$DL_ABS/$src_rel"
    src_rel_display="$DL_REL/$src_rel"
  else
    case "$src_in" in
      /*)
        # Đường dẫn tuyệt đối phải nằm trong Download
        local parent_dir="" base_name=""
        parent_dir="$(dirname "$src_in")"; base_name="$(basename "$src_in")"
        resolve_download_dir "$parent_dir" 0 || return 1
        src_abs="$DL_ABS/$base_name"
        src_rel_display="$DL_REL/$base_name" ;;
      *)
        local src_rel2=""
        src_rel2="$(normalize_rel "$src_in")" || { err "Đường dẫn nguồn không hợp lệ: '$src_in' (không dùng .. để thoát Download)."; return 1; }
        src_abs="$DOWNLOAD_ROOT/$src_rel2"
        src_rel_display="$src_rel2"
        DL_REL="$(dirname "$src_rel2")"; [ "$DL_REL" = "." ] && DL_REL=""
        ;;
    esac
  fi
  if [ ! -e "$src_abs" ]; then
    err "Không tìm thấy file nguồn trong Download: $(download_display "$src_rel_display")"
    return 1
  fi
  ensure_backend "$pkg" || return 1
  say "Nguồn: $(download_display "$src_rel_display")"
  if [ -d "$src_abs" ]; then
    say "Đích: Android/data/$pkg/${dest_rel:+$dest_rel/}$(basename "$src_abs")/ (backend: $(backend_label))"
  else
    say "Đích: Android/data/$pkg/${dest_rel:+$dest_rel/}$(basename "$src_abs") (backend: $(backend_label))"
  fi
  warn "Hãy đóng app đích trước khi ghi đè dữ liệu của nó, nếu không app có thể ghi đè ngược lại."
  if ! confirm "Tiếp tục đẩy vào Android/data/$pkg?"; then
    err "Đã hủy (cần xác nhận, hoặc thêm --yes khi chạy không tương tác)."
    return 1
  fi
  local rc=0 ok=0 fail=0
  if [ -d "$src_abs" ]; then
    local base_dest="" f="" rel_from_src=""
    if [ -n "$dest_rel" ]; then base_dest="$dest_rel/$(basename "$src_abs")"; else base_dest="$(basename "$src_abs")"; fi
    remote_mkdir_p "$pkg" "$base_dest" || { err "Không tạo được thư mục đích trong package."; return 1; }
    while IFS= read -r f; do
      rel_from_src="${f#"$src_abs"/}"
      if [ -d "$f" ]; then
        remote_mkdir_p "$pkg" "$base_dest/$rel_from_src" || fail=$((fail+1))
      else
        if push_one_file "$pkg" "$f" "$base_dest/$rel_from_src" "$OPT_NO_BACKUP"; then ok=$((ok+1)); else fail=$((fail+1)); fi
      fi
    done <<EOF
$(find -L "$src_abs" -mindepth 1 2>/dev/null | sort)
EOF
    say "Kết quả đẩy thư mục: thành công $ok file, lỗi $fail."
    [ "$fail" -eq 0 ] || rc=1
  else
    local final_dest=""
    if [ -n "$dest_rel" ]; then final_dest="$dest_rel/$(basename "$src_abs")"; else final_dest="$(basename "$src_abs")"; fi
    push_one_file "$pkg" "$src_abs" "$final_dest" "$OPT_NO_BACKUP" || rc=1
  fi
  if [ "$rc" -ne 0 ]; then log_op "push" "$pkg" "$src_rel_display -> $dest_rel" "fail"; return 1; fi
  if [ -n "$OPT_FROM" ]; then save_recent_folder push "$OPT_FROM"; else save_recent_folder push "$DL_REL"; fi
  log_op "push" "$pkg" "$src_rel_display -> $dest_rel" "ok"
  return 0
}

cmd_backup() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}"
  [ -n "$pkg" ] || { err "Cách dùng: adata backup <package> [--to <thư-mục-con-của-Download>] [--yes] [--compress]"; return 1; }
  require_package "$pkg" || return 1
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for backup "$pkg")"
  resolve_download_dir "$to_input" 1 || return 1
  local base_abs="$DL_ABS" base_rel="$DL_REL"
  ensure_backend "$pkg" || return 1
  local bak_name="backup-$(now_stamp)" bak_abs="" n=1
  bak_abs="$base_abs/$bak_name"
  while [ -e "$bak_abs" ]; do bak_name="backup-$(now_stamp)-$n"; bak_abs="$base_abs/$bak_name"; n=$((n+1)); done
  mkdir -p "$bak_abs" || { err "Không tạo được thư mục sao lưu: $bak_abs"; return 1; }
  say "Sao lưu Android/data/$pkg -> $(download_display "${base_rel:+$base_rel/}$bak_name") (backend: $(backend_label))"
  local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="overwrite"
  pull_tree "$pkg" "" "$bak_abs" 0
  local rc=$?
  CONFLICT_MODE="$saved_conflict"
  {
    printf 'package=%s\n' "$pkg"
    printf 'time=%s\n' "$(now_iso)"
    printf 'backend=%s\n' "$BACKEND"
    printf 'files=%s\n' "$PULL_OK"
    printf 'bytes=%s\n' "$PULL_BYTES"
    printf 'skipped=%s\n' "$PULL_SKIP"
    printf 'failed=%s\n' "$PULL_FAIL"
  } > "$bak_abs/backup-info.txt"
  say "Sao lưu xong: $PULL_OK file, $(human_size "$PULL_BYTES"), bỏ qua $PULL_SKIP, lỗi $PULL_FAIL."
  say "Vị trí: $(download_display "${base_rel:+$base_rel/}$bak_name")"
  if [ "$OPT_COMPRESS" = "1" ]; then
    if command -v tar >/dev/null 2>&1; then
      if tar -czf "$base_abs/$bak_name.tar.gz" -C "$base_abs" "$bak_name" 2>/dev/null; then
        say "Đã nén thêm: $(download_display "${base_rel:+$base_rel/}$bak_name.tar.gz") (vẫn giữ thư mục sao lưu)."
      else
        warn "Nén tar.gz thất bại; thư mục sao lưu vẫn còn nguyên."
      fi
    else
      warn "Chưa có tar trong Termux nên không nén được. Cài bằng: pkg install tar"
    fi
  fi
  save_recent_folder backup "$base_rel"
  if [ "$rc" -ne 0 ] || [ "$PULL_FAIL" -ne 0 ]; then
    log_op "backup" "$pkg" "$base_rel/$bak_name" "partial-fail"
    err "Sao lưu chưa hoàn chỉnh (có $PULL_FAIL file lỗi). Xem log ở trên."
    return 1
  fi
  log_op "backup" "$pkg" "$base_rel/$bak_name" "ok"
  # In đường dẫn để menu/test dùng
  printf 'BACKUP_PATH=%s\n' "$bak_abs"
  return 0
}

cmd_restore() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}"
  [ -n "$pkg" ] || { err "Cách dùng: adata restore <package> [--from <thư-mục-con-của-Download>] [--backup <tên-backup>] [--yes]"; return 1; }
  require_package "$pkg" || return 1
  local from_input="$OPT_FROM"
  [ -z "$from_input" ] && from_input="$(custom_folder_for restore "$pkg")"
  resolve_download_dir "$from_input" 0 || return 1
  local from_abs="$DL_ABS" from_rel="$DL_REL" bak_abs="" bak_name=""
  if [ -n "$OPT_BACKUP" ]; then
    bak_name="$(normalize_rel "$OPT_BACKUP")" || { err "Tên bản sao lưu không hợp lệ: $OPT_BACKUP"; return 1; }
    case "$bak_name" in */*) err "Chỉ nhập tên thư mục backup, không nhập đường dẫn lồng nhau: $OPT_BACKUP"; return 1 ;; esac
    bak_abs="$from_abs/$bak_name"
  else
    # Chọn bản backup-* mới nhất trong thư mục con đã chọn
    local entry="" latest=""
    for entry in "$from_abs"/backup-*; do
      [ -d "$entry" ] || continue
      latest="$entry"
    done
    bak_abs="$latest"
    [ -n "$bak_abs" ] && bak_name="$(basename "$bak_abs")"
  fi
  if [ -z "$bak_abs" ] || [ ! -d "$bak_abs" ]; then
    err "Không tìm thấy bản sao lưu (thư mục backup-*) trong $(download_display "$from_rel")."
    return 1
  fi
  say "Bản sao lưu: $(download_display "${from_rel:+$from_rel/}$bak_name")"
  if [ -f "$bak_abs/backup-info.txt" ]; then
    say "Thông tin bản sao lưu:"
    sed 's/^/  /' "$bak_abs/backup-info.txt"
    local info_pkg=""
    info_pkg="$(grep '^package=' "$bak_abs/backup-info.txt" 2>/dev/null | head -n 1 | cut -d= -f2-)"
    if [ -n "$info_pkg" ] && [ "$info_pkg" != "$pkg" ]; then
      err "Bản sao lưu này của package $info_pkg, không khớp package đích $pkg. Đã dừng để an toàn."
      return 1
    fi
  fi
  ensure_backend "$pkg" || return 1
  warn "Khôi phục sẽ ghi đè các file trùng tên trong Android/data/$pkg (không xóa file thừa). Hãy đóng app đích trước."
  if ! confirm "Tiếp tục khôi phục vào Android/data/$pkg?"; then
    err "Đã hủy khôi phục (cần xác nhận, hoặc thêm --yes)."
    return 1
  fi
  # Sao lưu trạng thái hiện tại trước khi khôi phục
  say "Sao lưu trạng thái hiện tại trước khi khôi phục..."
  local pre_name="pre-restore-$(now_stamp)" pre_abs="$from_abs/$pre_name" n=1
  while [ -e "$pre_abs" ]; do pre_name="pre-restore-$(now_stamp)-$n"; pre_abs="$from_abs/$pre_name"; n=$((n+1)); done
  mkdir -p "$pre_abs" || { err "Không tạo được thư mục sao lưu trạng thái hiện tại."; return 1; }
  local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="overwrite"
  pull_tree "$pkg" "" "$pre_abs" 0
  local pre_rc=$?
  CONFLICT_MODE="$saved_conflict"
  printf 'package=%s\ntime=%s\nbackend=%s\nfiles=%s\nbytes=%s\nnote=pre-restore\n' \
    "$pkg" "$(now_iso)" "$BACKEND" "$PULL_OK" "$PULL_BYTES" > "$pre_abs/backup-info.txt"
  say "Đã sao lưu trạng thái hiện tại vào $(download_display "${from_rel:+$from_rel/}$pre_name") ($PULL_OK file)."
  [ "$pre_rc" -ne 0 ] && warn "Sao lưu trạng thái hiện tại có file lỗi; vẫn tiếp tục khôi phục theo xác nhận của bạn."
  # Đẩy toàn bộ file trong backup (trừ backup-info.txt) trở lại
  local ok=0 fail=0 f="" rel_from_bak=""
  while IFS= read -r f; do
    rel_from_bak="${f#"$bak_abs"/}"
    [ "$rel_from_bak" = "backup-info.txt" ] && continue
    if [ -d "$f" ]; then
      remote_mkdir_p "$pkg" "$rel_from_bak" || fail=$((fail+1))
    else
      if push_one_file "$pkg" "$f" "$rel_from_bak" 1; then ok=$((ok+1)); else fail=$((fail+1)); fi
    fi
  done <<EOF
$(find -L "$bak_abs" -mindepth 1 2>/dev/null | sort)
EOF
  say "Khôi phục xong: thành công $ok file, lỗi $fail."
  save_recent_folder backup "$from_rel"
  if [ "$fail" -ne 0 ]; then log_op "restore" "$pkg" "$from_rel/$bak_name" "fail"; return 1; fi
  log_op "restore" "$pkg" "$from_rel/$bak_name" "ok"
  return 0
}

# --- Watch ---
WATCH_COPIED=0; WATCH_SKIPPED=0; WATCH_FAILED=0
watch_snapshot() { # pkg rel -> dòng "rel<TAB>size<TAB>mtime" cho file
  local pkg="$1" rel="$2" listing="" type="" r=""
  listing="$(remote_find_all "$pkg" "$rel" 32)"
  [ -z "$listing" ] && return 0
  while IFS="$(printf '\t')" read -r type r; do
    [ "$type" = "f" ] || continue
    [ -z "$r" ] && continue
    printf '%s\t%s\t%s\n' "$r" "$(remote_size "$pkg" "$r")" "$(remote_mtime "$pkg" "$r")"
  done <<EOF
$listing
EOF
}

watch_once() { # pkg rel dest_abs state_file interval
  local pkg="$1" rel="$2" dest_abs="$3" state_file="$4" interval="$5"
  local snap1="" snap2="" line="" r="" sz="" mt="" key="" prev=""
  snap1="$(watch_snapshot "$pkg" "$rel")"
  case "$interval" in ''|*[!0-9]*) interval=0 ;; esac
  [ "$interval" -gt 0 ] && sleep "$interval"
  snap2="$(watch_snapshot "$pkg" "$rel")"
  ensure_dirs || return 1
  touch "$state_file" 2>/dev/null || true
  local new_state=""
  new_state="$CACHE_DIR/watch-state.tmp.$$"
  cp "$state_file" "$new_state" 2>/dev/null || : > "$new_state"
  if [ -z "$snap2" ]; then
    say "Theo dõi: chưa có file nào trong Android/data/$pkg/$rel."
    mv "$new_state" "$state_file" 2>/dev/null || true
    return 0
  fi
  while IFS="$(printf '\t')" read -r r sz mt; do
    [ -z "$r" ] && continue
    # Ổn định: xuất hiện ở cả 2 lần quét với cùng dung lượng
    if ! printf '%s\n' "$snap1" | grep -Fxq "$(printf '%s\t%s\t%s' "$r" "$sz" "$mt")"; then
      # mtime có thể rỗng/khác; kiểm tra riêng theo dung lượng
      local sz1=""
      sz1="$(printf '%s\n' "$snap1" | awk -F '\t' -v k="$r" '$1==k{print $2}' | head -n 1)"
      if [ -z "$sz1" ] || [ "$sz1" != "$sz" ]; then
        say "Theo dõi: file chưa ổn định, chờ lần quét sau: $r"
        WATCH_SKIPPED=$((WATCH_SKIPPED+1))
        continue
      fi
    fi
    key="$(printf '%s\t%s\t%s' "$r" "$sz" "$mt")"
    prev="$(grep -Fx "$key" "$state_file" 2>/dev/null | head -n 1)"
    if [ -n "$prev" ] && [ -e "$dest_abs/$r" ]; then
      WATCH_SKIPPED=$((WATCH_SKIPPED+1))
      continue
    fi
    local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="overwrite"
    if pull_one_file "$pkg" "$r" "$dest_abs/$r" "overwrite"; then
      WATCH_COPIED=$((WATCH_COPIED+1))
      grep -Fvx "$r" "$new_state" > "$new_state.2" 2>/dev/null || true
      # Xóa dòng cũ cùng rel (khác size/mtime) rồi ghi dòng mới
      awk -F '\t' -v k="$r" '$1!=k' "$new_state" > "$new_state.2" 2>/dev/null || cp "$new_state" "$new_state.2"
      mv "$new_state.2" "$new_state"
      printf '%s\n' "$key" >> "$new_state"
    else
      WATCH_FAILED=$((WATCH_FAILED+1))
    fi
    CONFLICT_MODE="$saved_conflict"
  done <<EOF
$snap2
EOF
  mv "$new_state" "$state_file" 2>/dev/null || true
  return 0
}

cmd_watch() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}" rel_in="${POS[1]:-}" rel=""
  [ -n "$pkg" ] || { err "Cách dùng: adata watch <package> [thư-mục-con] [--to <thư-mục-con-của-Download>] [--interval <giây>] [--once] [--yes]"; return 1; }
  require_package "$pkg" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục theo dõi không hợp lệ: '$rel_in' (không dùng ..)."; return 1; }
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for watch "$pkg")"
  resolve_download_dir "$to_input" 1 || return 1
  local dest_abs="$DL_ABS" dest_rel="$DL_REL"
  local interval="${OPT_INTERVAL:-$WATCH_INTERVAL_CFG}"
  case "$interval" in ''|*[!0-9]*) err "Khoảng quét phải là số giây nguyên: $interval"; return 1 ;; esac
  ensure_backend "$pkg" || return 1
  if ! remote_is_dir "$pkg" "$rel"; then
    err "Thư mục theo dõi không tồn tại: Android/data/$pkg/$rel"
    return 1
  fi
  ensure_dirs || return 1
  local state_file="$CACHE_DIR/watch-${pkg}.tsv"
  WATCH_COPIED=0; WATCH_SKIPPED=0; WATCH_FAILED=0
  say "Theo dõi Android/data/$pkg/$rel -> $(download_display "$dest_rel") (backend: $(backend_label), quét mỗi ${interval}s, cần dung lượng ổn định qua 2 lần quét)."
  if [ "$OPT_ONCE" = "1" ]; then
    watch_once "$pkg" "$rel" "$dest_abs" "$state_file" "$interval"
    say "Theo dõi (một lần): đã copy $WATCH_COPIED file, bỏ qua $WATCH_SKIPPED, lỗi $WATCH_FAILED."
    save_recent_folder watch "$dest_rel"
    log_op "watch-once" "$pkg" "$rel -> $dest_rel" "copied=$WATCH_COPIED skipped=$WATCH_SKIPPED failed=$WATCH_FAILED"
    [ "$WATCH_FAILED" -eq 0 ]
    return $?
  fi
  say "Nhấn Ctrl+C để dừng."
  trap 'say ""; say "Đã dừng theo dõi. Tổng kết: đã copy $WATCH_COPIED file, bỏ qua $WATCH_SKIPPED, lỗi $WATCH_FAILED."; log_op "watch" "'"$pkg"'" "'"$rel"' -> '"$dest_rel"'" "copied=$WATCH_COPIED skipped=$WATCH_SKIPPED failed=$WATCH_FAILED"; exit 0' INT
  while true; do
    watch_once "$pkg" "$rel" "$dest_abs" "$state_file" "$interval"
    sleep "$interval"
  done
}

# --- Liệt kê / tìm kiếm ---
print_entries() { # pkg rel -> in bảng, đặt ENTRIES[] (tên), ENTRY_TYPES[]
  local pkg="$1" rel="$2" names="" name="" i=0 sz="" mt="" datestr="" typ=""
  ENTRIES=(); ENTRY_TYPES=()
  names="$(remote_list_names "$pkg" "$rel")"
  if [ -z "$names" ]; then
    say "(Thư mục rỗng: Android/data/$pkg/$rel)"
    return 0
  fi
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    ENTRIES+=("$name")
    local child_rel="$name"
    [ -n "$rel" ] && child_rel="$rel/$name"
    if remote_is_dir "$pkg" "$child_rel"; then typ="thư mục"; else typ="file"; fi
    ENTRY_TYPES+=("$typ")
  done <<EOF
$names
EOF
  i=0
  while [ "$i" -lt "${#ENTRIES[@]}" ]; do
    name="${ENTRIES[$i]}"
    local child_rel2="$name"
    [ -n "$rel" ] && child_rel2="$rel/$name"
    sz="$(remote_size "$pkg" "$child_rel2")"
    mt="$(remote_mtime "$pkg" "$child_rel2")"
    datestr=""
    if [ -n "$mt" ]; then
      datestr="$(date -d "@$mt" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$mt")"
    fi
    printf '  %3d. [%s] %s' "$((i+1))" "${ENTRY_TYPES[$i]}" "$name"
    [ "${ENTRY_TYPES[$i]}" = "file" ] && printf ' (%s)' "$(human_size "${sz:-0}")"
    [ -n "$datestr" ] && printf ' - %s' "$datestr"
    printf '\n'
    i=$((i+1))
  done
}
ENTRIES=(); ENTRY_TYPES=()

cmd_list() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-$CURRENT_PACKAGE}" rel_in="${POS[1]:-}" rel=""
  [ -n "$pkg" ] || { err "Cách dùng: adata list [package] [thư-mục-con]"; return 1; }
  require_package "$pkg" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục con không hợp lệ: '$rel_in' (không dùng ..)."; return 1; }
  ensure_backend "$pkg" || return 1
  if ! remote_exists "$pkg" "$rel"; then
    err "Không tồn tại: Android/data/$pkg/$rel"
    return 1
  fi
  say "Android/data/$pkg/$rel (backend: $(backend_label))"
  if remote_is_dir "$pkg" "$rel"; then
    print_entries "$pkg" "$rel"
  else
    say "  [file] $rel ($(human_size "$(remote_size "$pkg" "$rel")"))"
  fi
  return 0
}

cmd_find() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-$CURRENT_PACKAGE}" keyword="${POS[1]:-}" rel_in="${POS[2]:-}" rel=""
  [ -n "$pkg" ] && [ -n "$keyword" ] || { err "Cách dùng: adata find <package> <từ-khóa-hoặc-.đuôi> [thư-mục-con]"; return 1; }
  require_package "$pkg" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục con không hợp lệ: '$rel_in'."; return 1; }
  ensure_backend "$pkg" || return 1
  local listing="" type="" r="" count=0 lower_kw="" lower_r=""
  listing="$(remote_find_all "$pkg" "$rel" 16)"
  lower_kw="$(printf '%s' "$keyword" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
  say "Kết quả tìm '$keyword' trong Android/data/$pkg/$rel:"
  while IFS="$(printf '\t')" read -r type r; do
    [ -z "$r" ] && continue
    lower_r="$(printf '%s' "$r" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
    case "$lower_r" in *"$lower_kw"*)
      count=$((count+1))
      [ "$count" -gt 200 ] && { say "... (đã giới hạn 200 kết quả)"; break; }
      if [ "$type" = "d" ]; then printf '  %3d. [thư mục] %s/\n' "$count" "$r"
      else printf '  %3d. [file] %s (%s)\n' "$count" "$r" "$(human_size "$(remote_size "$pkg" "$r")")"; fi
      ;;
    esac
  done <<EOF
$listing
EOF
  [ "$count" -eq 0 ] && say "(Không tìm thấy mục nào khớp)"
  return 0
}

# --- Đổi tên / di chuyển / xóa ---
cmd_mv() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}" src_in="${POS[1]:-}" dst_in="${POS[2]:-}" src="" dst=""
  [ -n "$pkg" ] && [ -n "$src_in" ] && [ -n "$dst_in" ] || { err "Cách dùng: adata mv <package> <đường-dẫn-cũ> <đường-dẫn-mới> [--yes]"; return 1; }
  require_package "$pkg" || return 1
  src="$(normalize_rel "$src_in")" || { err "Đường dẫn cũ không hợp lệ: '$src_in' (không dùng ..)."; return 1; }
  dst="$(normalize_rel "$dst_in")" || { err "Đường dẫn mới không hợp lệ: '$dst_in' (không dùng ..)."; return 1; }
  if [ -z "$src" ] || [ -z "$dst" ]; then
    err "Không được đổi tên/di chuyển chính thư mục gốc của package Android/data/$pkg."
    return 1
  fi
  ensure_backend "$pkg" || return 1
  remote_exists "$pkg" "$src" || { err "Không tồn tại: Android/data/$pkg/$src"; return 1; }
  if remote_exists "$pkg" "$dst"; then
    err "Đích đã tồn tại, không ghi đè: Android/data/$pkg/$dst"
    return 1
  fi
  local parent_rel=""
  case "$dst" in */*) parent_rel="${dst%/*}" ;; esac
  [ -n "$parent_rel" ] && remote_mkdir_p "$pkg" "$parent_rel"
  say "Đổi tên/di chuyển: Android/data/$pkg/$src -> Android/data/$pkg/$dst (backend: $(backend_label))"
  confirm "Tiếp tục?" || { err "Đã hủy (cần xác nhận hoặc --yes)."; return 1; }
  if remote_mv "$pkg" "$src" "$dst" && remote_exists "$pkg" "$dst"; then
    say "Đã đổi tên/di chuyển thành công."
    log_op "mv" "$pkg" "$src -> $dst" "ok"
    return 0
  fi
  err "Đổi tên/di chuyển thất bại."
  log_op "mv" "$pkg" "$src -> $dst" "fail"
  return 1
}

cmd_rm() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-}" rel_in="${POS[1]:-}" rel=""
  [ -n "$pkg" ] && [ -n "$rel_in" ] || { err "Cách dùng: adata rm <package> <đường-dẫn> [--yes] [--no-backup] [--to <thư-mục-con-của-Download>]"; return 1; }
  require_package "$pkg" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Đường dẫn không hợp lệ: '$rel_in' (không dùng .. để thoát khỏi package)."; return 1; }
  if [ -z "$rel" ]; then
    err "Không được xóa chính thư mục gốc của package Android/data/$pkg."
    return 1
  fi
  ensure_backend "$pkg" || return 1
  remote_exists "$pkg" "$rel" || { err "Không tồn tại: Android/data/$pkg/$rel"; return 1; }
  say "Sắp xóa: Android/data/$pkg/$rel (backend: $(backend_label))"
  if [ "$ASSUME_YES" != "1" ]; then
    local ans=""
    printf 'Gõ XOA hoặc gõ lại tên "%s" để xác nhận xóa: ' "$(basename "$rel")"
    IFS= read -r ans || ans=""
    if [ "$ans" != "XOA" ] && [ "$ans" != "$(basename "$rel")" ]; then
      err "Xác nhận không khớp, đã hủy xóa."
      return 1
    fi
  fi
  if [ "$OPT_NO_BACKUP" = "1" ]; then
    warn "Xóa không sao lưu theo lựa chọn của bạn."
  else
    local to_input="$OPT_TO"
    [ -z "$to_input" ] && to_input="$(custom_folder_for trash "$pkg")/deleted-$(now_stamp)"; to_input="${to_input#/}"
    local saved_yes2="$ASSUME_YES"; ASSUME_YES=1
    resolve_download_dir "$to_input" 1 || { ASSUME_YES="$saved_yes2"; return 1; }
    ASSUME_YES="$saved_yes2"
    say "Sao lưu trước khi xóa vào $(download_display "$DL_REL") ..."
    local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="rename"
    if remote_is_dir "$pkg" "$rel"; then
      pull_tree "$pkg" "$rel" "$DL_ABS" 0
      local brc=$?
      CONFLICT_MODE="$saved_conflict"
      if [ "$brc" -ne 0 ]; then err "Sao lưu trước khi xóa có lỗi, dừng xóa để an toàn."; return 1; fi
    else
      pull_one_file "$pkg" "$rel" "$DL_ABS/$(basename "$rel")" "rename"
      local brc2=$?
      CONFLICT_MODE="$saved_conflict"
      if [ "$brc2" -eq 1 ]; then err "Sao lưu trước khi xóa thất bại, dừng xóa để an toàn."; return 1; fi
    fi
  fi
  if remote_rm "$pkg" "$rel" && ! remote_exists "$pkg" "$rel"; then
    say "Đã xóa: Android/data/$pkg/$rel"
    log_op "rm" "$pkg" "$rel" "ok"
    return 0
  fi
  err "Xóa thất bại: Android/data/$pkg/$rel"
  log_op "rm" "$pkg" "$rel" "fail"
  return 1
}

# --- Trạng thái / chẩn đoán ---
cmd_status() {
  parse_opts "$@" || return 1
  local pkg="${POS[0]:-$CURRENT_PACKAGE}"
  ensure_dirs || true
  say "=== adata $APP_VERSION - Chẩn đoán trạng thái ==="
  local rel_ver="" sdk=""
  if command -v getprop >/dev/null 2>&1; then
    rel_ver="$(getprop ro.build.version.release 2>/dev/null)"
    sdk="$(getprop ro.build.version.sdk 2>/dev/null)"
  fi
  if [ -n "$rel_ver" ]; then say "Android: $rel_ver (SDK ${sdk:-?})"
  else say "Android: không lấy được phiên bản (không có getprop hoặc không chạy trên Android)."; fi
  if [ -d "$HOME/storage/downloads" ] || [ -n "${ADATA_DOWNLOAD_ROOT:-}" ]; then
    say "Termux storage: đã có ~/storage/downloads."
  else
    say "Termux storage: CHƯA có ~/storage/downloads. Hãy chạy: termux-setup-storage rồi cấp quyền bộ nhớ."
  fi
  if [ -d "$DOWNLOAD_ROOT" ] && [ -w "$DOWNLOAD_ROOT" ]; then
    say "Download: ghi được ($(download_display ""), đường dẫn thật: $DOWNLOAD_ROOT)."
  else
    say "Download: KHÔNG ghi được hoặc chưa tồn tại ($DOWNLOAD_ROOT). Hãy chạy termux-setup-storage."
  fi
  if adb_available; then
    local ver=""
    ver="$("$ADB_BIN" version 2>/dev/null | head -n 1)"
    say "adb: đã cài (${ver:-không rõ phiên bản})."
  else
    say "adb: CHƯA cài. Cài bằng: pkg install android-tools"
  fi
  local addr="" state=""
  addr="$(saved_adb_address)"
  state="$(adb_state)"
  if [ "$state" = "device" ]; then
    say "ADB không dây: ĐÃ KẾT NỐI${addr:+ ($addr)}."
  elif [ -n "$addr" ]; then
    say "ADB không dây: đã lưu địa chỉ $addr nhưng chưa kết nối (trạng thái: $state). Chạy mục 4 để kết nối lại; cổng có thể đã đổi sau khởi động lại."
  else
    say "ADB không dây: chưa ghép nối/chưa lưu địa chỉ. Chạy mục 3 để thiết lập."
  fi
  command -v sha256sum >/dev/null 2>&1 && say "sha256sum: có." || say "sha256sum: không có (vẫn đối chiếu được dung lượng; cài bằng: pkg install coreutils)."
  command -v tar >/dev/null 2>&1 && say "tar: có (nén sao lưu được)." || say "tar: không có (sao lưu dạng thư mục vẫn được; nén cần: pkg install tar)."
  if [ -z "$pkg" ]; then
    say "Package: chưa chọn. Hãy chọn package ở mục 1 hoặc truyền vào: adata status <package>"
    say "Kết luận: chưa đủ thông tin để kiểm tra thư mục package."
    return 2
  fi
  if ! valid_package "$pkg"; then
    err "Package không hợp lệ: '$pkg'."
    return 1
  fi
  say "Package: $pkg"
  say "Thư mục đích: $(pkg_root "$pkg")"
  local dstate=""
  dstate="$(direct_pkg_state "$pkg")"
  case "$dstate" in
    ok) say "Truy cập trực tiếp: ĐỌC ĐƯỢC thư mục package." ;;
    blocked) say "Truy cập trực tiếp: thư mục TỒN TẠI nhưng Android CHẶN Termux đọc (scoped storage từ Android 11)." ;;
    *) say "Truy cập trực tiếp: không đọc được (thư mục không tồn tại hoặc Android đang chặn quyền ở thư mục cha)." ;;
  esac
  if [ "$state" = "device" ]; then
    if adb_pkg_exists "$pkg"; then
      say "Qua ADB: THẤY thư mục package, liệt kê thử được."
    else
      say "Qua ADB: KHÔNG thấy thư mục package (chưa cài/chưa chạy app lần nào, hoặc sai tên package)."
    fi
  fi
  # Kết luận backend
  local saved_backend="$BACKEND"
  if ensure_backend "$pkg" 2>/dev/null; then
    say "Kết luận: dùng được backend $(backend_label)."
    BACKEND="$saved_backend"
    return 0
  fi
  BACKEND="$saved_backend"
  say "Kết luận: CHƯA truy cập được thư mục package."
  say "Bước tiếp theo: mục 3 thiết lập ADB không dây trên điện thoại; nếu không được, mở app Files của hệ thống để copy thủ công. adata không dùng Shizuku/root nên không tự vượt qua scoped storage được."
  return 2
}


# --- Cập nhật bản mới từ GitHub (không bao giờ hạ cấp) ---
version_gt() { # version_gt a b -> 0 nếu a > b (so sánh số theo từng phần x.y.z)
  local a="$1" b="$2" i x y
  local -a pa pb
  IFS='.' read -r -a pa <<< "$a"
  IFS='.' read -r -a pb <<< "$b"
  for i in 0 1 2 3; do
    x="${pa[$i]:-0}"; y="${pb[$i]:-0}"
    case "$x" in ''|*[!0-9]*) x=0 ;; esac
    case "$y" in ''|*[!0-9]*) y=0 ;; esac
    if [ "$x" -gt "$y" ]; then return 0; fi
    if [ "$x" -lt "$y" ]; then return 1; fi
  done
  return 1
}

valid_version() {
  case "$1" in ''|*[!0-9.]*|.*|*.|*..*) return 1 ;; *) return 0 ;; esac
}

fetch_remote_version() { # in phiên bản mới nhất trên GitHub, rỗng nếu không lấy được
  command -v curl >/dev/null 2>&1 || return 1
  local url="${ADATA_UPDATE_VERSION_URL:-$REPO_RAW/VERSION?v=$(date +%s 2>/dev/null || printf 0)}"
  local v=""
  v="$(curl -fsSL --max-time 10 -H 'Cache-Control: no-cache' "$url" 2>/dev/null | tr -d ' \t\r\n')"
  valid_version "$v" || return 1
  printf '%s' "$v"
}

# Kiểm tra cập nhật thầm lặng khi mở menu: tối đa 1 lần/ngày, lỗi mạng thì bỏ qua.
check_update_cached() {
  UPDATE_AVAILABLE=""
  [ -n "${ADATA_NO_UPDATE_CHECK:-}" ] && return 0
  [ "$(config_get auto_update_check)" = "0" ] && return 0
  ensure_dirs || return 0
  local cache="$CACHE_DIR/update_check" now last_ts="" last_ver=""
  now="$(date +%s 2>/dev/null || printf 0)"
  if [ -f "$cache" ]; then
    read -r last_ts last_ver < "$cache" 2>/dev/null || true
    case "$last_ts" in ''|*[!0-9]*) last_ts=0 ;; esac
    if [ "$now" -gt 0 ] && [ $((now-last_ts)) -lt 86400 ] && valid_version "$last_ver"; then
      if version_gt "$last_ver" "$APP_VERSION"; then UPDATE_AVAILABLE="$last_ver"; fi
      return 0
    fi
  fi
  local v=""
  v="$(fetch_remote_version)" || return 0
  printf '%s %s\n' "$now" "$v" > "$cache" 2>/dev/null || true
  if version_gt "$v" "$APP_VERSION"; then UPDATE_AVAILABLE="$v"; fi
  return 0
}

self_path() {
  if [ -n "${ADATA_SELF_PATH:-}" ]; then printf '%s' "$ADATA_SELF_PATH"; return 0; fi
  case "$0" in
    */*) (cd "$(dirname "$0")" 2>/dev/null && printf '%s/%s' "$(pwd)" "$(basename "$0")") ;;
    *) command -v "$0" 2>/dev/null || printf '%s' "$0" ;;
  esac
}

cmd_update() { # [--check] [--yes] [--force]
  local check_only=0 force=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --check) check_only=1 ;;
      --yes) ASSUME_YES=1 ;;
      --force) force=1 ;;
      *) err "Cờ không nhận diện được: $1 (xem adata --help)"; return 1 ;;
    esac
    shift
  done
  UPDATE_DONE=0
  if ! command -v curl >/dev/null 2>&1; then
    err "Chưa có curl để kiểm tra cập nhật. Chạy: pkg install curl"
    return 1
  fi
  say "Đang kiểm tra bản mới trên GitHub (bản đang dùng: $APP_VERSION)..."
  local remote=""
  remote="$(fetch_remote_version)" || { err "Không lấy được thông tin phiên bản từ GitHub. Kiểm tra mạng rồi thử lại."; return 1; }
  ensure_dirs && printf '%s %s\n' "$(date +%s 2>/dev/null || printf 0)" "$remote" > "$CACHE_DIR/update_check" 2>/dev/null || true
  if ! version_gt "$remote" "$APP_VERSION"; then
    UPDATE_AVAILABLE=""
    if [ "$remote" = "$APP_VERSION" ] && [ "$force" = "1" ] && [ "$check_only" = "0" ]; then
      say "Đã là bản mới nhất ($APP_VERSION), --force nên cài lại bản này."
    else
      say "Đã là bản mới nhất: adata $APP_VERSION (GitHub: $remote). Không cập nhật, không hạ cấp."
      return 0
    fi
  else
    UPDATE_AVAILABLE="$remote"
    say "Có bản mới: adata $remote (đang dùng $APP_VERSION)."
    if [ "$check_only" = "1" ]; then
      say "Chạy 'adata update' hoặc vào menu mục 16 để cập nhật."
      return 10
    fi
  fi
  if ! confirm "Cập nhật lên adata $remote ngay?"; then
    say "Đã hủy cập nhật. Bản đang dùng vẫn là $APP_VERSION."
    return 0
  fi
  # Tải script mới (thử lại tối đa 3 lần phòng raw GitHub phục vụ bản stale).
  ensure_dirs || return 1
  local tmp="$CACHE_DIR/adata-update.tmp.$$" attempt=1 got_ver=""
  while [ "$attempt" -le 3 ]; do
    local url="${ADATA_UPDATE_SCRIPT_URL:-$REPO_RAW/adata.sh?v=$(date +%s 2>/dev/null || printf 0)-$attempt}"
    if curl -fsSL --max-time 60 -H 'Cache-Control: no-cache' "$url" -o "$tmp" 2>/dev/null; then
      got_ver="$(grep -m1 '^APP_VERSION=' "$tmp" 2>/dev/null | cut -d'"' -f2)"
      if [ "$got_ver" = "$remote" ] && bash -n "$tmp" 2>/dev/null; then break; fi
      warn "Bản tải về chưa khớp phiên bản $remote (nhận được: ${got_ver:-không rõ}), thử lại..."
    else
      warn "Tải bản mới thất bại, thử lại..."
    fi
    attempt=$((attempt+1))
    [ "$attempt" -le 3 ] && sleep 2
  done
  if [ "$got_ver" != "$remote" ] || ! bash -n "$tmp" 2>/dev/null; then
    rm -f "$tmp"
    err "Không tải được bản adata $remote hợp lệ. Bản đang dùng $APP_VERSION vẫn nguyên vẹn."
    return 1
  fi
  if ! version_gt "$got_ver" "$APP_VERSION" && [ "$force" != "1" ]; then
    rm -f "$tmp"
    err "Bản tải về ($got_ver) không mới hơn bản đang dùng ($APP_VERSION). Đã hủy để không hạ cấp."
    return 1
  fi
  local dest="" dest_dir="" staged="" backup=""
  dest="$(self_path)"
  dest_dir="$(dirname "$dest")"
  if [ ! -w "$dest_dir" ]; then
    rm -f "$tmp"
    err "Không ghi được vào $dest_dir để cập nhật. Chạy lại lệnh cài: curl -fsSL $REPO_RAW/install.sh | bash"
    return 1
  fi
  backup="$CACHE_DIR/adata-$APP_VERSION.bak"
  cp "$dest" "$backup" 2>/dev/null || backup="(không sao lưu được)"
  staged="$dest_dir/.adata-update.$$"
  if ! cp "$tmp" "$staged" || ! chmod +x "$staged" || ! mv "$staged" "$dest"; then
    rm -f "$tmp" "$staged"
    err "Thay file script thất bại. Bản cũ sao lưu tại: $backup"
    return 1
  fi
  rm -f "$tmp"
  local out=""
  out="$(bash "$dest" --version 2>/dev/null)"
  case "$out" in
    *"$remote"*) ;;
    *) err "Cập nhật xong nhưng kiểm chứng --version không khớp ($out). Bản cũ sao lưu tại: $backup"; return 1 ;;
  esac
  UPDATE_AVAILABLE=""
  UPDATE_DONE=1
  rm -f "$CACHE_DIR/update_check"
  log_op update "" "$APP_VERSION -> $remote" ok
  say "Đã cập nhật adata $APP_VERSION -> $remote tại $dest"
  say "Kiểm chứng: $out"
  say "Bản cũ sao lưu tại: $backup"
  return 0
}

menu_update() {
  if cmd_update; then
    if [ "$UPDATE_DONE" = "1" ]; then
      say "Đang mở lại menu bằng bản mới..."
      exec bash "$(self_path)"
    fi
  fi
}

# --- Trợ giúp / cài đặt ---
print_help() {
  print_logo
  cat <<EOF
adata $APP_VERSION - Làm việc với Android/data/<package> trong Termux
KHÔNG dùng Shizuku, không rish, không root, không máy tính.
Backend: trực tiếp nếu đọc thử thật được -> ADB không dây trên điện thoại -> báo lỗi + hướng dẫn Files thủ công.

Cách dùng:
  adata                      Mở menu tiếng Việt
  adata status [package]     Chẩn đoán trạng thái và quyền truy cập
  adata adb-setup            Thiết lập ADB không dây (ghép nối + kết nối)
  adata adb-connect          Kết nối lại ADB không dây
  adata list [package] [thư-mục-con]
  adata find <package> <từ-khóa> [thư-mục-con]
  adata pull <package> <đường-dẫn-trong-package> [--to <thư-mục-con-của-Download>]
  adata push <package> <file-trong-Download> [thư-mục-con-đích] [--from <thư-mục-con-của-Download>]
  adata backup <package> [--to <thư-mục-con-của-Download>] [--compress]
  adata restore <package> [--from <thư-mục-con-của-Download>] [--backup <tên-backup>]
  adata watch <package> [thư-mục-con] [--to <thư-mục-con-của-Download>] [--interval <giây>] [--once]
  adata mv <package> <cũ> <mới>
  adata rm <package> <đường-dẫn> [--to <thư-mục-con-sao-lưu-trước-khi-xóa>]
  adata update [--check] [--yes] [--force]
                             Kiểm tra/cập nhật bản mới từ GitHub (không hạ cấp)
  adata config [show]        Xem thiết lập thư mục tùy chỉnh
  adata config set <pull|push|backup|restore|watch|trash|log> <thư-mục-con>
  adata config reset [purpose]
  adata install              Cài lệnh adata vào ~/.local/bin
  adata --help | --version

Thư mục con của Download:
  --to/--from nhận đường dẫn tương đối so với Download, nhiều cấp được:
    adata pull com.example.app files/save.dat --to Game/Save/2026
    adata push com.example.app save.dat files --from Game/Save
  Đường dẫn tương đối chứa .. thoát khỏi Download sẽ bị từ chối.

Cờ chung:
  --yes            Đồng ý tạo thư mục đích/xác nhận khi chạy không tương tác
  --overwrite      File đích đã có thì ghi đè (pull)
  --rename         File đích đã có thì đổi tên tự động thêm dấu thời gian (pull)
  --skip           File đích đã có thì bỏ qua (pull)
  --flat           Copy trải phẳng, không giữ cấu trúc thư mục con (pull)
  --no-sha256      Chỉ đối chiếu dung lượng, bỏ qua SHA-256
  --no-backup      Không sao lưu trước ghi đè/xóa (nguy hiểm, có cảnh báo)

Giới hạn thật: từ Android 11, Termux thường không đọc trực tiếp được
Android/data/<package> của app khác. adata dùng ADB không dây tự kết nối
trên điện thoại để làm việc; một số dữ liệu vẫn có thể bị Android chặn cả
với shell, khi đó adata báo đúng lỗi và dừng an toàn.
Mã ghép nối ADB không bao giờ được lưu; chỉ lưu IP:cổng kết nối (chmod 600).
EOF
}

print_guide() {
  cat <<'EOF'
=== Hướng dẫn nhanh ===
1. Chạy termux-setup-storage một lần và cấp quyền bộ nhớ cho Termux.
2. Cài adb: pkg install android-tools
3. Bật Tùy chọn nhà phát triển > Gỡ lỗi không dây trên điện thoại.
4. Vào mục 3, ghép nối bằng mã 6 số (mã không được lưu), script tự kết nối.
   Mẹo: mở Termux dạng cửa sổ nổi/chia đôi để mã ghép nối không đổi.
5. Chọn package ở mục 1, kiểm tra ở mục 2, rồi liệt kê/copy ở mục 5-8.
Mọi thao tác phía Download đều chọn được thư mục con nhiều cấp, ví dụ
Download/Game/Save/2026, không chỉ gốc Download.

Lỗi thường gặp:
- Ghép nối thất bại: mã hết hạn/đổi nhanh, hoặc nhập cổng kết nối thay vì
  cổng ghép nối. Lấy mã mới ở màn hình "Ghép nối bằng mã" rồi thử lại.
- Kết nối lại thất bại sau khởi động lại: cổng kết nối đã đổi. Chạy mục 4
  (tự tìm qua mDNS), nếu vẫn không được thì ghép nối lại ở mục 3.
- Không thấy thư mục package: app chưa cài, chưa chạy lần nào, hoặc sai
  tên package. Mở app đó một lần rồi kiểm tra lại.
- Android chặn đọc trực tiếp: bình thường từ Android 11. Dùng ADB không dây.
- File copy ra bị thiếu: app đích đang ghi file. Đóng app rồi copy lại;
  adata đã kiểm tra dung lượng ổn định và đối chiếu dung lượng/SHA-256.
- Không ghi được Download: chạy termux-setup-storage và cấp quyền lại.
Nếu ADB không dùng được, mở app Files của hệ thống để copy thủ công.
EOF
}

cmd_install_self() {
  local dest_dir="$HOME/.local/bin" dest="$HOME/.local/bin/adata" src="$0"
  mkdir -p "$dest_dir" || { err "Không tạo được $dest_dir"; return 1; }
  rm -f "$dest"
  cp "$src" "$dest" || { err "Không copy được script vào $dest"; return 1; }
  chmod +x "$dest"
  local ver=""
  ver="$(grep -m1 '^APP_VERSION=' "$dest" | cut -d'"' -f2)"
  say "Đã cài adata $ver vào $dest"
  case ":$PATH:" in
    *":$dest_dir:"*) say "PATH đã chứa $dest_dir, chạy: adata" ;;
    *) say "PATH chưa chứa $dest_dir. Thêm dòng sau vào ~/.bashrc rồi mở Termux mới:"
       say "  export PATH=\"\$HOME/.local/bin:\$PATH\"" ;;
  esac
  say "Nếu shell cũ còn nhớ đường dẫn cũ, chạy: hash -r"
  [ "$ver" = "$APP_VERSION" ]
}

# --- Menu ---
require_current_package() {
  if [ -z "$CURRENT_PACKAGE" ]; then
    warn "Chưa chọn package. Hãy chọn ở mục 1 trước."
    return 1
  fi
  return 0
}

menu_choose_package() {
  local -a recents=()
  local line="" input="" idx=0
  if [ -f "$PACKAGES_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ -n "$line" ] && recents+=("$line")
    done < "$PACKAGES_FILE"
  fi
  if [ "${#recents[@]}" -gt 0 ]; then
    say "Package đã dùng gần đây:"
    idx=0
    while [ "$idx" -lt "${#recents[@]}" ]; do
      printf '  %2d. %s\n' "$((idx+1))" "${recents[$idx]}"
      idx=$((idx+1))
    done
    say "  0. Nhập package mới"
    prompt_line "Chọn số hoặc nhập package" input "0"
  else
    prompt_line "Nhập package (ví dụ com.example.app)" input ""
  fi
  local pkg=""
  case "$input" in
    ''|0)
      prompt_line "Nhập package (ví dụ com.example.app)" pkg "" ;;
    *[!0-9]*)
      pkg="$input" ;;
    *)
      if [ "$input" -ge 1 ] && [ "$input" -le "${#recents[@]}" ]; then
        pkg="${recents[$((input-1))]}"
      else
        warn "Số ngoài phạm vi."
        return 1
      fi ;;
  esac
  require_package "$pkg" || return 1
  CURRENT_PACKAGE="$pkg"
  config_set current_package "$pkg" || warn "Không lưu được package hiện tại vào config."
  save_package_recent "$pkg"
  say "Package hiện tại: $pkg"
  say "Thư mục đích: $(pkg_root "$pkg")"
  if ensure_backend "$pkg"; then
    say "Truy cập được qua backend: $(backend_label)."
  else
    warn "Chưa truy cập được thư mục package (xem hướng dẫn ở trên). Package vẫn đã được lưu để dùng sau khi kết nối ADB."
  fi
  return 0
}

menu_browse() {
  require_current_package || return 1
  ensure_backend "$CURRENT_PACKAGE" || return 1
  local rel="" input="" page=1
  while true; do
    screen_header "Android/data/$CURRENT_PACKAGE/$rel (backend: $(backend_label))"
    print_entries "$CURRENT_PACKAGE" "$rel"
    local total=${#ENTRIES[@]} pages=1
    pages=$(( (total + 19) / 20 )); [ "$pages" -lt 1 ] && pages=1
    [ "$total" -gt 20 ] && say "Trang $page/$pages (n/p để chuyển trang; danh sách đầy đủ vẫn chọn theo số được)"
    say "Nhập số để vào thư mục con, .. để lên thư mục cha, 0 để quay lại menu."
    printf 'Lựa chọn: '
    IFS= read -r input || return 0
    case "$input" in
      0) return 0 ;;
      ..) case "$rel" in */*) rel="${rel%/*}" ;; *) rel="" ;; esac; page=1 ;;
      n|N) [ "$page" -lt "$pages" ] && page=$((page+1)) ;;
      p|P) [ "$page" -gt 1 ] && page=$((page-1)) ;;
      ''|*[!0-9]*) warn "Lựa chọn không hợp lệ." ;;
      *)
        if [ "$input" -ge 1 ] && [ "$input" -le "$total" ]; then
          local name="${ENTRIES[$((input-1))]}" typ="${ENTRY_TYPES[$((input-1))]}"
          if [ "$typ" = "thư mục" ]; then
            if [ -z "$rel" ]; then rel="$name"; else rel="$rel/$name"; fi
            page=1
          else
            local child="$name"; [ -n "$rel" ] && child="$rel/$name"
            say "File: Android/data/$CURRENT_PACKAGE/$child ($(human_size "$(remote_size "$CURRENT_PACKAGE" "$child")"))"
            if confirm "Copy file này ra thư mục con của Download?"; then
              if choose_download_subfolder pull "$(custom_folder_for pull "$CURRENT_PACKAGE")"; then
                ASSUME_YES=0 CONFLICT_MODE="" cmd_pull "$CURRENT_PACKAGE" "$child" --to "$PICKED_REL"
              fi
            fi
          fi
        else warn "Số ngoài phạm vi."; fi ;;
    esac
  done
}

# parse_selection "1,3,5-7" total -> in các chỉ số (1-based) mỗi dòng một số
parse_selection() {
  local spec="$1" total="$2" part="" a="" b="" i=0
  local old_ifs="$IFS"
  IFS=','
  # shellcheck disable=SC2086
  set -- $spec
  IFS="$old_ifs"
  for part in "$@"; do
    case "$part" in
      *-*)
        a="${part%-*}"; b="${part#*-}"
        case "$a$b" in *[!0-9]*|'') return 1 ;; esac
        [ "$a" -lt 1 ] && a=1
        [ "$b" -gt "$total" ] && b=$total
        i=$a
        while [ "$i" -le "$b" ]; do printf '%s\n' "$i"; i=$((i+1)); done
        ;;
      ''|*[!0-9]*) return 1 ;;
      *)
        if [ "$part" -ge 1 ] && [ "$part" -le "$total" ]; then printf '%s\n' "$part"; else return 1; fi
        ;;
    esac
  done
}

menu_pull() {
  require_current_package || return 1
  ensure_backend "$CURRENT_PACKAGE" || return 1
  local rel_in="" rel=""
  prompt_line "Thư mục con trong package để liệt kê (Enter = gốc package)" rel_in ""
  rel="$(normalize_rel "$rel_in")" || { warn "Thư mục con không hợp lệ."; return 1; }
  remote_is_dir "$CURRENT_PACKAGE" "$rel" || { warn "Không phải thư mục hoặc không tồn tại: $rel"; return 1; }
  print_entries "$CURRENT_PACKAGE" "$rel"
  local total=${#ENTRIES[@]}
  [ "$total" -eq 0 ] && return 0
  local spec=""
  prompt_line "Chọn mục để copy (ví dụ 1,3,5 hoặc 1-4; a = tất cả)" spec ""
  local -a chosen=()
  if [ "$spec" = "a" ] || [ "$spec" = "A" ]; then
    local i=1
    while [ "$i" -le "$total" ]; do chosen+=("$i"); i=$((i+1)); done
  else
    local idx=""
    while IFS= read -r idx; do [ -n "$idx" ] && chosen+=("$idx"); done <<EOF
$(parse_selection "$spec" "$total")
EOF
  fi
  [ "${#chosen[@]}" -eq 0 ] && { warn "Chưa chọn mục nào hợp lệ."; return 1; }
  choose_download_subfolder pull "$(custom_folder_for pull "$CURRENT_PACKAGE")" || { say "Đã hủy chọn thư mục đích."; return 1; }
  local flat_ans=""
  prompt_line "Giữ cấu trúc thư mục con? (Enter = giữ, f = trải phẳng)" flat_ans ""
  local idx2="" name="" child="" ok=0 fail=0
  for idx2 in "${chosen[@]}"; do
    name="${ENTRIES[$((idx2-1))]}"
    child="$name"; [ -n "$rel" ] && child="$rel/$name"
    if [ "$flat_ans" = "f" ] || [ "$flat_ans" = "F" ]; then
      ASSUME_YES=1 CONFLICT_MODE="" cmd_pull "$CURRENT_PACKAGE" "$child" --to "$PICKED_REL" --flat --yes && ok=$((ok+1)) || fail=$((fail+1))
    else
      ASSUME_YES=1 CONFLICT_MODE="" cmd_pull "$CURRENT_PACKAGE" "$child" --to "$PICKED_REL" --yes && ok=$((ok+1)) || fail=$((fail+1))
    fi
  done
  say "Copy xong: $ok mục thành công, $fail mục lỗi."
  [ "$fail" -eq 0 ]
}

menu_push() {
  require_current_package || return 1
  choose_download_subfolder push "$(custom_folder_for push "$CURRENT_PACKAGE")" || { say "Đã hủy chọn thư mục nguồn."; return 1; }
  local src_rel="$PICKED_REL" src_abs="$PICKED_ABS"
  local recursive=""
  prompt_line "Quét đệ quy thư mục con sâu hơn? (Enter = có, n = chỉ cấp này)" recursive ""
  local -a items=()
  local f=""
  if [ "$recursive" = "n" ] || [ "$recursive" = "N" ]; then
    for f in "$src_abs"/*; do [ -e "$f" ] && items+=("$(basename "$f")"); done
  else
    while IFS= read -r f; do
      [ -n "$f" ] && items+=("${f#"$src_abs"/}")
    done <<EOF
$(find -L "$src_abs" -mindepth 1 -maxdepth 4 2>/dev/null | sort | head -n 200)
EOF
  fi
  if [ "${#items[@]}" -eq 0 ]; then
    warn "Thư mục nguồn trống: $(download_display "$src_rel")"
    return 1
  fi
  say "File/thư mục trong $(download_display "$src_rel"):"
  local i=0
  while [ "$i" -lt "${#items[@]}" ]; do
    if [ -d "$src_abs/${items[$i]}" ]; then printf '  %3d. [thư mục] %s/\n' "$((i+1))" "${items[$i]}"
    else printf '  %3d. [file] %s (%s)\n' "$((i+1))" "${items[$i]}" "$(human_size "$(stat -c %s "$src_abs/${items[$i]}" 2>/dev/null || echo 0)")"; fi
    i=$((i+1))
  done
  local spec=""
  prompt_line "Chọn mục để đẩy vào (ví dụ 1,3 hoặc 1-4)" spec ""
  local -a chosen=()
  local idx=""
  while IFS= read -r idx; do [ -n "$idx" ] && chosen+=("$idx"); done <<EOF
$(parse_selection "$spec" "${#items[@]}")
EOF
  [ "${#chosen[@]}" -eq 0 ] && { warn "Chưa chọn mục nào hợp lệ."; return 1; }
  local dest_in=""
  prompt_line "Thư mục con đích trong package (Enter = gốc package)" dest_in ""
  local idx2="" ok=0 fail=0
  for idx2 in "${chosen[@]}"; do
    ASSUME_YES=0 cmd_push "$CURRENT_PACKAGE" "${items[$((idx2-1))]}" "$dest_in" --from "$src_rel" && ok=$((ok+1)) || fail=$((fail+1))
  done
  say "Đẩy xong: $ok mục thành công, $fail mục lỗi."
  [ "$fail" -eq 0 ]
}

menu_backup() {
  require_current_package || return 1
  choose_download_subfolder backup "$(custom_folder_for backup "$CURRENT_PACKAGE")" || { say "Đã hủy."; return 1; }
  local comp=""
  prompt_line "Nén thêm thành .tar.gz? (y/N)" comp "N"
  if [ "$comp" = "y" ] || [ "$comp" = "Y" ]; then
    ASSUME_YES=1 cmd_backup "$CURRENT_PACKAGE" --to "$PICKED_REL" --yes --compress
  else
    ASSUME_YES=1 cmd_backup "$CURRENT_PACKAGE" --to "$PICKED_REL" --yes
  fi
}

menu_restore() {
  require_current_package || return 1
  choose_download_subfolder restore "$(custom_folder_for restore "$CURRENT_PACKAGE")" || { say "Đã hủy."; return 1; }
  local from_rel="$PICKED_REL" from_abs="$PICKED_ABS"
  local -a backups=()
  local entry=""
  for entry in "$from_abs"/backup-*; do
    [ -d "$entry" ] && backups+=("$(basename "$entry")")
  done
  if [ "${#backups[@]}" -eq 0 ]; then
    warn "Không có bản sao lưu backup-* nào trong $(download_display "$from_rel")."
    return 1
  fi
  say "Bản sao lưu trong $(download_display "$from_rel"):"
  local i=0
  while [ "$i" -lt "${#backups[@]}" ]; do
    printf '  %2d. %s\n' "$((i+1))" "${backups[$i]}"
    [ -f "$from_abs/${backups[$i]}/backup-info.txt" ] && sed 's/^/       /' "$from_abs/${backups[$i]}/backup-info.txt"
    i=$((i+1))
  done
  local choice=""
  prompt_line "Chọn bản sao lưu (0 để hủy)" choice "0"
  case "$choice" in ''|*[!0-9]*|0) say "Đã hủy khôi phục."; return 1 ;; esac
  if [ "$choice" -lt 1 ] || [ "$choice" -gt "${#backups[@]}" ]; then warn "Số ngoài phạm vi."; return 1; fi
  warn "Khôi phục sẽ ghi đè file trùng tên trong Android/data/$CURRENT_PACKAGE. Trạng thái hiện tại sẽ được sao lưu trước."
  confirm "Xác nhận lần 1: tiếp tục khôi phục?" || { say "Đã hủy."; return 1; }
  local ans=""
  printf 'Xác nhận lần 2: gõ lại tên package "%s": ' "$CURRENT_PACKAGE"
  IFS= read -r ans || ans=""
  [ "$ans" = "$CURRENT_PACKAGE" ] || { warn "Tên package không khớp, đã hủy khôi phục."; return 1; }
  ASSUME_YES=1 cmd_restore "$CURRENT_PACKAGE" --from "$from_rel" --backup "${backups[$((choice-1))]}" --yes
}

menu_watch() {
  require_current_package || return 1
  local rel_in=""
  prompt_line "Thư mục con trong package để theo dõi (Enter = gốc package)" rel_in ""
  choose_download_subfolder pull "$(custom_folder_for pull "$CURRENT_PACKAGE")" || { say "Đã hủy."; return 1; }
  local interval=""
  prompt_line "Khoảng quét (giây)" interval "$WATCH_INTERVAL_CFG"
  ASSUME_YES=1 cmd_watch "$CURRENT_PACKAGE" "$rel_in" --to "$PICKED_REL" --interval "$interval" --yes
}

menu_modify() {
  require_current_package || return 1
  say "1. Đổi tên / di chuyển"
  say "2. Xóa (có sao lưu trước, xác nhận gõ XOA)"
  say "0. Quay lại"
  local choice=""
  prompt_line "Chọn" choice "0"
  case "$choice" in
    1)
      local src="" dst=""
      prompt_line "Đường dẫn cũ trong package" src ""
      prompt_line "Đường dẫn mới trong package" dst ""
      ASSUME_YES=0 cmd_mv "$CURRENT_PACKAGE" "$src" "$dst" ;;
    2)
      local rel=""
      prompt_line "Đường dẫn cần xóa trong package" rel ""
      ASSUME_YES=0 cmd_rm "$CURRENT_PACKAGE" "$rel" ;;
    *) return 0 ;;
  esac
}

menu_settings() {
  while true; do
    screen_header "Cài đặt - thư mục tùy chỉnh"
    say "Package hiện tại: ${CURRENT_PACKAGE:-chưa chọn}"
    say "Thư mục tùy chỉnh hiện tại (thư mục con của Download):"
    show_custom_folders
    say "Khoảng quét theo dõi: ${WATCH_INTERVAL_CFG}s"
    say "1. Đổi thư mục copy ra (đích)"
    say "2. Đổi thư mục đẩy vào (nguồn)"
    say "3. Đổi thư mục sao lưu (đích)"
    say "4. Đổi thư mục khôi phục (nguồn bản sao lưu)"
    say "5. Đổi thư mục theo dõi (đích file mới)"
    say "6. Đổi thư mục sao lưu trước ghi đè/xóa"
    say "7. Đổi thư mục xuất log chẩn đoán"
    say "8. Đặt lại tất cả thư mục tùy chỉnh về mặc định"
    say "9. Đổi khoảng quét theo dõi"
    say "10. Xóa lịch sử thao tác"
    say "11. Bật/tắt tự kiểm tra cập nhật khi mở menu (hiện: $([ "$(config_get auto_update_check)" = "0" ] && printf tắt || printf bật))"
    say "12. Bật/tắt xóa màn hình khi chọn mục menu (hiện: $([ "$(config_get clear_screen)" = "0" ] && printf tắt || printf bật))"
    say "0. Quay lại"
    local choice=""
    prompt_line "Chọn" choice "0"
    case "$choice" in
      1) menu_set_custom_folder pull ;;
      2) menu_set_custom_folder push ;;
      3) menu_set_custom_folder backup ;;
      4) menu_set_custom_folder restore ;;
      5) menu_set_custom_folder watch ;;
      6) menu_set_custom_folder trash ;;
      7) menu_set_custom_folder log ;;
      8)
        local ans8=""
        prompt_line "Đặt lại tất cả thư mục tùy chỉnh về mặc định? (y/N)" ans8 "N"
        case "$ans8" in y|Y|yes|YES)
          reset_custom_folder "" && say "Đã đặt lại tất cả thư mục tùy chỉnh về mặc định." ;;
          *) say "Đã hủy đặt lại thư mục." ;;
        esac ;;
      9)
        local v=""
        prompt_line "Khoảng quét mới (giây)" v "$WATCH_INTERVAL_CFG"
        case "$v" in ''|*[!0-9]*) warn "Phải là số giây nguyên." ;;
          *) WATCH_INTERVAL_CFG="$v"; config_set watch_interval "$v" && say "Đã lưu khoảng quét: ${v}s" ;;
        esac ;;
      10)
        if confirm "Xóa toàn bộ lịch sử thao tác?"; then
          : > "$HISTORY_FILE" 2>/dev/null && say "Đã xóa lịch sử."
        fi ;;
      11)
        if [ "$(config_get auto_update_check)" = "0" ]; then
          config_set auto_update_check 1 && say "Đã bật tự kiểm tra cập nhật khi mở menu (tối đa 1 lần/ngày)."
        else
          config_set auto_update_check 0 && say "Đã tắt tự kiểm tra cập nhật. Vẫn kiểm tra tay được ở menu mục 16."
        fi ;;
      12)
        if [ "$(config_get clear_screen)" = "0" ]; then
          config_set clear_screen 1 && say "Đã bật xóa màn hình: chọn mục nào chỉ hiện nội dung mục đó."
        else
          config_set clear_screen 0 && say "Đã tắt xóa màn hình: nội dung cũ giữ nguyên khi cuộn."
        fi ;;
      0) return 0 ;;
      *) warn "Lựa chọn không hợp lệ." ;;
    esac
  done
}

menu_history() {
  say "--- Lịch sử thao tác gần nhất ---"
  if [ -s "$HISTORY_FILE" ]; then
    tail -n 30 "$HISTORY_FILE"
  else
    say "(Chưa có lịch sử)"
  fi
  if confirm "Xuất log chẩn đoán ra thư mục con của Download?"; then
    choose_download_subfolder log "$(custom_folder_for log "$CURRENT_PACKAGE")" || { say "Đã hủy xuất log."; return 1; }
    local out="$PICKED_ABS/adata-log-$(now_stamp).txt"
    mkdir -p "$PICKED_ABS"
    {
      say "adata $APP_VERSION - log chẩn đoán $(now_iso)"
      say "Package hiện tại: ${CURRENT_PACKAGE:-chưa chọn}"
      say "Backend gần nhất: ${BACKEND:-chưa xác định}"
      say "--- Lịch sử ---"
      [ -f "$HISTORY_FILE" ] && cat "$HISTORY_FILE"
      say "--- Log ---"
      [ -f "$LOG_FILE" ] && tail -n 100 "$LOG_FILE"
    } > "$out"
    say "Đã xuất log: $(download_display "${PICKED_REL:+$PICKED_REL/}$(basename "$out")")"
    say "Log không chứa mã ghép nối ADB."
  fi
}

menu_main() {
  load_config
  check_update_cached
  trap 'say ""; say "Đã thoát adata."; exit 0' INT
  while true; do
    # Xác định backend hiển thị (không ép kết nối)
    local backend_disp="Chưa kết nối"
    if [ -n "$CURRENT_PACKAGE" ]; then
      if [ "$(direct_pkg_state "$CURRENT_PACKAGE")" = "ok" ]; then backend_disp="Trực tiếp"
      elif adb_connected; then backend_disp="ADB không dây"; fi
    elif adb_connected; then
      backend_disp="ADB không dây"
    fi
    clear_screen
    print_logo
    say "=== adata $APP_VERSION - Làm việc với Android/data/<package> (không Shizuku) ==="
    say "Package hiện tại: ${CURRENT_PACKAGE:-chưa chọn}"
    say "Backend đang dùng: $backend_disp"
    if [ -n "$CURRENT_PACKAGE" ]; then say "Thư mục đích: $(pkg_root "$CURRENT_PACKAGE")"; fi
    if [ -n "$UPDATE_AVAILABLE" ]; then say "Có bản mới: adata $UPDATE_AVAILABLE (đang dùng $APP_VERSION) - chọn mục 16 để cập nhật."; fi
    say "1. Chọn / đổi package"
    say "2. Kiểm tra trạng thái và chẩn đoán quyền truy cập"
    say "3. Thiết lập ADB không dây (ghép nối + kết nối)"
    say "4. Kết nối lại ADB không dây"
    say "5. Liệt kê thư mục và file (chọn theo số, phân trang)"
    say "6. Tìm file theo tên hoặc đuôi file"
    say "7. Copy file/thư mục ra thư mục con của Download"
    say "8. Đẩy file/thư mục từ thư mục con của Download vào Android/data/<package>"
    say "9. Sao lưu toàn bộ thư mục package"
    say "10. Khôi phục từ bản sao lưu"
    say "11. Theo dõi thư mục, tự copy file mới ra thư mục con của Download"
    say "12. Đổi tên / di chuyển / xóa (có xác nhận, có sao lưu trước)"
    say "13. Cài đặt (thư mục con của Download cho từng thao tác, package yêu thích, lịch sử)"
    say "14. Xem lịch sử thao tác và log chẩn đoán"
    say "15. Hướng dẫn sử dụng và xử lý lỗi thường gặp"
    if [ -n "$UPDATE_AVAILABLE" ]; then say "16. Cập nhật lên bản mới $UPDATE_AVAILABLE"; else say "16. Kiểm tra cập nhật"; fi
    say "0. Thoát"
    local choice=""
    printf 'Chọn mục: '
    if ! IFS= read -r choice; then say ""; return 0; fi
    case "$choice" in
      1|2|3|4|5|6|7|8|9|10|11|12|13|14|15|16)
        screen_header "Mục $choice: $(menu_title "$choice")" ;;
      0|'') ;;
      *) screen_header "Lựa chọn không hợp lệ" ;;
    esac
    case "$choice" in
      1) menu_choose_package ;;
      2)
        if require_current_package; then
          cmd_status "$CURRENT_PACKAGE"
          if confirm "Kiểm tra ghi thử vào thư mục package (tạo rồi xóa file thử ngay)?"; then
            if ensure_backend "$CURRENT_PACKAGE"; then
              local probe_rel=".adata-write-test-$$"
              if [ "$BACKEND" = "adb" ]; then
                if "$ADB_BIN" shell "touch $(shq "$(remote_path "$CURRENT_PACKAGE" "$probe_rel")")" >/dev/null 2>&1; then
                  say "Ghi thử qua ADB: OK."
                  remote_rm "$CURRENT_PACKAGE" "$probe_rel" || true
                else warn "Ghi thử qua ADB: THẤT BẠI (Android/app có thể chặn ghi)."; fi
              else
                if touch "$(remote_path "$CURRENT_PACKAGE" "$probe_rel")" 2>/dev/null; then
                  say "Ghi thử trực tiếp: OK."
                  rm -f "$(remote_path "$CURRENT_PACKAGE" "$probe_rel")"
                else warn "Ghi thử trực tiếp: THẤT BẠI."; fi
              fi
            fi
          fi
        else
          cmd_status
        fi ;;
      3) cmd_adb_setup ;;
      4) cmd_adb_connect ;;
      5) menu_browse ;;
      6)
        if require_current_package; then
          local kw="" sub=""
          prompt_line "Từ khóa hoặc đuôi file (ví dụ save hoặc .sav)" kw ""
          prompt_line "Thư mục con để tìm (Enter = toàn bộ package)" sub ""
          [ -n "$kw" ] && cmd_find "$CURRENT_PACKAGE" "$kw" "$sub"
        fi ;;
      7) menu_pull ;;
      8) menu_push ;;
      9) menu_backup ;;
      10) menu_restore ;;
      11) menu_watch ;;
      12) menu_modify ;;
      13) menu_settings ;;
      14) menu_history ;;
      15) print_guide ;;
      16) menu_update ;;
      0) say "Đã thoát adata."; return 0 ;;
      '') ;;
      *) warn "Mục không hợp lệ: $choice. Chọn số từ 0 đến 16." ;;
    esac
    case "$choice" in
      0|'') ;;
      *) pause_after_action ;;
    esac
    ASSUME_YES=0; CONFLICT_MODE=""; FLAT=0
  done
}

main() {
  load_config
  local cmd="${1:-}"
  case "$cmd" in
    '') menu_main ;;
    --help|-h|help) print_help ;;
    --version|-V|version) say "adata $APP_VERSION" ;;
    status) shift; cmd_status "$@" ;;
    adb-setup) shift; cmd_adb_setup "$@" ;;
    adb-connect) shift; cmd_adb_connect "$@" ;;
    list|ls) shift; cmd_list "$@" ;;
    find|search) shift; cmd_find "$@" ;;
    pull) shift; cmd_pull "$@" ;;
    push) shift; cmd_push "$@" ;;
    backup) shift; cmd_backup "$@" ;;
    restore) shift; cmd_restore "$@" ;;
    watch) shift; cmd_watch "$@" ;;
    mv|rename) shift; cmd_mv "$@" ;;
    rm|delete) shift; cmd_rm "$@" ;;
    install) cmd_install_self ;;
    update|check-update) shift; cmd_update "$@" ;;
    config) shift; cmd_config "$@" ;;
    *)
      err "Lệnh không nhận diện được: $cmd"
      print_help >&2
      return 1 ;;
  esac
}

main "$@"
