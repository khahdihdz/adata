#!/data/data/com.termux/files/usr/bin/bash
# adata - Làm việc với thư mục Android trong Termux, KHÔNG dùng Shizuku/rish/root/máy tính.
# Backend: (1) truy cập trực tiếp nếu đọc thử thật được, (2) ADB không dây trên chính điện thoại,
# (3) báo lỗi rõ ràng + hướng dẫn dùng app Files thủ công. Không giả lập quyền shell.
APP_VERSION="1.8.0"
APP_NAME="adata"

# --- Đường dẫn / cấu hình (env override chỉ để test; mặc định đúng Android/Termux) ---
DOWNLOAD_ROOT="${ADATA_DOWNLOAD_ROOT:-$HOME/storage/downloads}"
ANDROID_ROOT="${ADATA_ANDROID_ROOT:-}"
# Tương thích biến môi trường cũ: ADATA_ANDROID_DATA_ROOT trỏ tới .../Android/data,
# còn bản mới lấy thư mục cha .../Android làm gốc làm việc.
if [ -z "$ANDROID_ROOT" ] && [ -n "${ADATA_ANDROID_DATA_ROOT:-}" ]; then
  case "$ADATA_ANDROID_DATA_ROOT" in
    */data) ANDROID_ROOT="${ADATA_ANDROID_DATA_ROOT%/data}" ;;
    *) ANDROID_ROOT="$(dirname "$ADATA_ANDROID_DATA_ROOT")" ;;
  esac
fi
[ -n "$ANDROID_ROOT" ] || ANDROID_ROOT="/sdcard/Android"
ANDROID_ROOT="${ANDROID_ROOT%/}"
# Gốc quét toàn bộ APK: bộ nhớ dùng chung /sdcard và các volume trong /storage.
# Env override chỉ để test; nếu Android root tùy chỉnh mà chưa đặt SDCARD root,
# lấy thư mục cha của Android root làm gốc bộ nhớ dùng chung.
if [ -n "${ADATA_SDCARD_ROOT:-}" ]; then
  SDCARD_ROOT="$ADATA_SDCARD_ROOT"
elif [ -n "${ADATA_ANDROID_ROOT:-}" ] || [ -n "${ADATA_ANDROID_DATA_ROOT:-}" ]; then
  SDCARD_ROOT="$(dirname "$ANDROID_ROOT")"
else
  SDCARD_ROOT="/sdcard"
fi
SDCARD_ROOT="${SDCARD_ROOT%/}"; [ -n "$SDCARD_ROOT" ] || SDCARD_ROOT="/"
STORAGE_ROOT="${ADATA_STORAGE_ROOT:-/storage}"
STORAGE_ROOT="${STORAGE_ROOT%/}"; [ -n "$STORAGE_ROOT" ] || STORAGE_ROOT="/"
BACKEND_MODE="${ADATA_BACKEND:-auto}"          # auto | direct | adb
ADB_BIN="${ADATA_ADB_BIN:-adb}"
STABLE_WAIT="${ADATA_STABLE_WAIT:-1}"
CONFIG_DIR="$HOME/.config/adata"
DATA_DIR="$HOME/.local/share/adata"
CACHE_DIR="$HOME/.cache/adata"
CONFIG_FILE="$CONFIG_DIR/config"
PACKAGES_FILE="$CONFIG_DIR/packages"  # danh sách package cũ, chỉ để chuyển thành data/<package>
TARGETS_FILE="$CONFIG_DIR/targets"
ADB_ADDR_FILE="$CONFIG_DIR/adb_address"
HISTORY_FILE="$DATA_DIR/history.tsv"
LOG_FILE="$CACHE_DIR/adata.log"
BACKEND=""            # direct | adb (sau khi ensure_backend)
CURRENT_TARGET=""  # rỗng = gốc Android; ví dụ data/com.example.app, obb/com.example.app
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
  say "Thư mục làm việc: $(android_display "$CURRENT_TARGET")"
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
    1) printf 'Chọn thư mục làm việc trong Android' ;;
    2) printf 'Kiểm tra trạng thái và chẩn đoán quyền truy cập' ;;
    3) printf 'Thiết lập ADB không dây (ghép nối + kết nối)' ;;
    4) printf 'Kết nối lại ADB không dây' ;;
    5) printf 'Liệt kê thư mục và file' ;;
    6) printf 'Tìm file theo tên hoặc đuôi file' ;;
    7) printf 'Copy file/thư mục ra thư mục con của Download' ;;
    8) printf 'Đẩy file/thư mục từ thư mục con của Download vào Android' ;;
    9) printf 'Sao lưu toàn bộ thư mục làm việc' ;;
    10) printf 'Khôi phục từ bản sao lưu' ;;
    11) printf 'Theo dõi thư mục, tự copy file mới ra Download' ;;
    12) printf 'Đổi tên / di chuyển / xóa / quét APK' ;;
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
    say "  Android trong Termux"
  else
    say "${c_on}=== ADATA ===${c_off}"
    say "Android trong Termux"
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

log_op() { # log_op action target detail result
  ensure_dirs || return 0
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$(now_iso)" "$(sanitize_field "$1")" \
    "$(sanitize_field "$2")" "${BACKEND:-none}" "$(sanitize_field "$3")" \
    "$(sanitize_field "$4")" >> "$HISTORY_FILE" 2>/dev/null || true
  printf '%s [%s] target=%s backend=%s %s -> %s\n' "$(now_iso)" "$1" "$2" \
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
  CURRENT_TARGET="$(resolve_target_input "$(config_get current_target)" 2>/dev/null || printf '')"
  local wi=""
  wi="$(config_get watch_interval)"
  [ -n "$wi" ] && WATCH_INTERVAL_CFG="$wi"
}

save_target_recent() {
  local target="$1" tmp="" line="" count=0
  ensure_dirs || return 0
  tmp="$CACHE_DIR/targets.tmp.$$"
  printf '%s\n' "$target" > "$tmp"
  if [ -f "$TARGETS_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ "$line" = "$target" ] && continue
      count=$((count+1)); [ "$count" -gt 19 ] && break
      printf '%s\n' "$line" >> "$tmp"
    done < "$TARGETS_FILE"
  fi
  mv "$tmp" "$TARGETS_FILE" 2>/dev/null || true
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
# Giá trị lưu trong config folder_<purpose>, hỗ trợ {android}, {target}, {package}.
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

folder_default_template() { # purpose -> mẫu mặc định (có thể chứa {android}/{target}/{package})
  case "$1" in
    push) printf '.' ;;
    log) printf 'Android/logs' ;;
    *) printf '{android}' ;;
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
  local resolved="$(expand_folder_template "$rel" "$CURRENT_TARGET")"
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
custom_folder_for() { # purpose [target]
  local purpose="$1" target="${2-$CURRENT_TARGET}" tpl=""
  tpl="$(get_custom_folder_template "$purpose")"
  if [ -z "$tpl" ]; then
    case "$purpose" in
      pull|push|backup) tpl="$(get_recent_folder "$purpose")" ;;
      restore) tpl="$(get_recent_folder backup)" ;;
      watch) tpl="$(get_recent_folder watch)"; [ -z "$tpl" ] && tpl="$(get_recent_folder pull)" ;;
    esac
  fi
  [ -z "$tpl" ] && tpl="$(folder_default_template "$purpose")"
  tpl="$(expand_folder_template "$tpl" "$target")"
  [ "$tpl" = "." ] && tpl=""
  printf '%s' "$tpl"
}

show_custom_folders() {
  local purpose="" tpl="" resolved=""
  for purpose in pull push backup restore watch trash log; do
    tpl="$(get_custom_folder_template "$purpose")"
    resolved="$(custom_folder_for "$purpose" "$CURRENT_TARGET")"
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
      say "Ví dụ: adata config set pull Game/Save/{package}  ({android}=Android/<thư-mục-làm-việc>, {target}=đường dẫn trong Android)"
      say "Đặt lại mặc định: adata config reset [purpose]"
      ;;
    set)
      local purpose="${2:-}" rel_in="${3:-}" rel=""
      valid_folder_purpose "$purpose" || { err "Purpose không hợp lệ: '$purpose' (pull|push|backup|restore|watch|trash|log)."; return 1; }
      [ -n "$rel_in" ] || { err "Cách dùng: adata config set $purpose <thư-mục-con-của-Download> (dùng . cho gốc Download; {android}, {target}, {package} là các biến thay thế)."; return 1; }
      rel="$(normalize_rel "$rel_in")" || { err "Thư mục tùy chỉnh không hợp lệ: '$rel_in' (đường dẫn tương đối so với Download, không dùng ..)."; return 1; }
      set_custom_folder "$purpose" "$rel" || { err "Không lưu được thiết lập thư mục."; return 1; }
      say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$(custom_folder_for "$purpose" "$CURRENT_TARGET")")"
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
  say "Thư mục $(folder_label "$purpose") hiện tại: $(download_display "$(custom_folder_for "$purpose" "$CURRENT_TARGET")")"
  say "1. Chọn bằng bộ chọn thư mục con của Download"
  say "2. Nhập đường dẫn tùy chỉnh trực tiếp (nhiều cấp, hỗ trợ {android}/{target}/{package}, . = gốc Download)"
  say "0. Hủy"
  prompt_line "Chọn cách thiết lập" mode "0"
  case "$mode" in
    1)
      if choose_download_subfolder "$purpose" "$(custom_folder_for "$purpose" "$CURRENT_TARGET")"; then
        set_custom_folder "$purpose" "$PICKED_REL" && \
          say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$PICKED_REL")"
      else
        say "Đã hủy, giữ nguyên thiết lập cũ."
      fi ;;
    2)
      prompt_line "Đường dẫn tương đối so với Download (ví dụ Game/Save/{package})" rel_in ""
      rel="$(normalize_rel "$rel_in")" || { warn "Đường dẫn không hợp lệ: '$rel_in' (không dùng .., không dùng đường dẫn tuyệt đối). Giữ nguyên thiết lập cũ."; return 1; }
      set_custom_folder "$purpose" "$rel" && \
        say "Đã lưu thư mục $(folder_label "$purpose"): $(download_display "$(custom_folder_for "$purpose" "$CURRENT_TARGET")") [mẫu: ${rel:-.}]"
      ;;
    0|'') say "Đã hủy, giữ nguyên thiết lập cũ." ;;
    *) warn "Lựa chọn không hợp lệ." ;;
  esac
}

# --- Validate + thư mục làm việc trong Android ---
# Target là đường dẫn tương đối so với /sdcard/Android; rỗng nghĩa là chính Android.
# Ví dụ: "" (Android), data/com.example.app, obb/com.example.app,
# media/com.example.app hoặc bất kỳ thư mục con nào khác của Android.
valid_package() {
  local pkg="$1"
  case "$pkg" in ''|*/*|*\\*|*' '*|*..*|.*|*.) return 1 ;; esac
  printf '%s' "$pkg" | grep -Eq '^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+$'
}

android_display() { # [target] [rel] -> Android[/target][/rel]
  local target="${1:-}" rel="${2:-}" out="Android"
  [ -n "$target" ] && out="$out/$target"
  [ -n "$rel" ] && out="$out/$rel"
  printf '%s' "$out"
}

target_arg() {
  # ./-ten-thu-muc tránh bị parse_opts hiểu là cờ CLI; resolve_target_input bỏ ./.
  case "$CURRENT_TARGET" in
    '') printf '.' ;;
    -*) printf './%s' "$CURRENT_TARGET" ;;
    *) printf '%s' "$CURRENT_TARGET" ;;
  esac
}

join_rel() { # a b -> a/b, bỏ qua phần rỗng
  if [ -z "$1" ]; then printf '%s' "$2"
  elif [ -z "$2" ]; then printf '%s' "$1"
  else printf '%s/%s' "$1" "$2"; fi
}

target_package() { # target -> package nếu target là data|obb|media/<package>[/...]
  local target="$1" rest="" first=""
  case "$target" in
    data/*|obb/*|media/*) rest="${target#*/}" ;;
    *) printf ''; return 0 ;;
  esac
  first="${rest%%/*}"
  if valid_package "$first"; then printf '%s' "$first"; else printf ''; fi
}

replace_literal() { # chuỗi cần-thay thay-bằng
  local rest="$1" needle="$2" repl="$3" out=""
  while true; do
    case "$rest" in
      *"$needle"*)
        out="$out${rest%%"$needle"*}$repl"
        rest="${rest#*"$needle"}" ;;
      *) break ;;
    esac
  done
  printf '%s%s' "$out" "$rest"
}

expand_folder_template() { # template target -> thư mục con của Download
  local tpl="$1" target="${2:-}" package="" target_value=""
  package="$(target_package "$target")"
  if [ -z "$package" ]; then
    if [ -n "$target" ]; then package="$(basename "$target")"; else package="Android"; fi
  fi
  target_value="${target:-Android}"
  tpl="$(replace_literal "$tpl" '{android}' "$(android_display "$target")")"
  tpl="$(replace_literal "$tpl" '{target}' "$target_value")"
  tpl="$(replace_literal "$tpl" '{package}' "$package")"
  while [ -n "$tpl" ] && [ "${tpl%/}" != "$tpl" ]; do tpl="${tpl%/}"; done
  [ "$tpl" = "." ] && tpl=""
  printf '%s' "$tpl"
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
    */./*) return 1 ;;
  esac
  printf '%s' "$p"
}

# Nhận mọi cách viết thư mục làm việc và trả về target tương đối so với Android:
#   . | Android | /sdcard/Android                 -> "" (gốc Android)
#   data/com.example.app | obb/... | media/...    -> giữ nguyên
#   Android/data/com.example.app                  -> data/com.example.app
#   /sdcard/Android/obb/com.example.app           -> obb/com.example.app
#   com.example.app                               -> data/com.example.app (tương thích bản cũ)
#   ThuMucKhac/Con                                -> ThuMucKhac/Con
resolve_target_input() { # input -> target, mã thoát !=0 nếu ngoài Android/không hợp lệ
  local input="$1" rel=""
  case "$input" in
    ''|.|Android|Android/|/sdcard/Android|/sdcard/Android/) printf ''; return 0 ;;
    Android/*) rel="${input#Android/}" ;;
    /sdcard/Android/*) rel="${input#/sdcard/Android/}" ;;
    /*) return 1 ;;
    *)
      if valid_package "$input"; then printf 'data/%s' "$input"; return 0; fi
      rel="$input" ;;
  esac
  normalize_rel "$rel"
}

parse_target_arg() { # input -> target; in lỗi rõ ràng nếu không hợp lệ
  local input="$1" target=""
  target="$(resolve_target_input "$input")" || {
    err "Thư mục làm việc không hợp lệ: '$input'. Hãy dùng . (Android), data/<package>, obb/<package>, media/<package>, một thư mục con khác của Android, hoặc package trần như com.example.app (hiểu là data/com.example.app). Không dùng .. hoặc đường dẫn tuyệt đối ngoài /sdcard/Android."
    return 1
  }
  printf '%s' "$target"
}

protected_android_path() { # đường dẫn tương đối so với Android có phải gốc/cấp hệ thống không
  case "$1" in ''|data|obb|media) return 0 ;; *) return 1 ;; esac
}

valid_hostport() {
  printf '%s' "$1" | grep -Eq '^[A-Za-z0-9._-]+:[0-9]{1,5}$'
}

shq() { # quote cho adb shell (single-quote)
  local s="$1"
  s=${s//\'/\'\\\'\'}
  printf "'%s'" "$s"
}

target_root() { # target -> đường dẫn thật của thư mục làm việc
  if [ -z "$1" ]; then printf '%s' "$ANDROID_ROOT"; else printf '%s/%s' "$ANDROID_ROOT" "$1"; fi
}

remote_path() { # target rel
  if [ -z "$2" ]; then target_root "$1"; else printf '%s/%s' "$(target_root "$1")" "$2"; fi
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
      # Gồm cả thư mục ẩn (.tên) trong Download để chọn làm đích/nguồn copy.
      local entry=""
      while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        [ -d "$base/$entry" ] || continue
        dirs+=("$entry")
      done <<EOF
$(local_list_names "$base")
EOF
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
        if is_hidden_name "${dirs[$i]}"; then
          printf '  %2d. [thư mục ẩn] %s/\n' "$((i+1))" "${dirs[$i]}"
        else
          printf '  %2d. %s/\n' "$((i+1))" "${dirs[$i]}"
        fi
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
      log_op "adb-connect" "$(android_display "$CURRENT_TARGET")" "$addr" "ok"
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
      log_op "adb-connect" "$(android_display "$CURRENT_TARGET")" "$addr" "ok-mdns"
      return 0
    fi
  fi
  err "Chưa kết nối được ADB không dây."
  say "Cách khắc phục: bật Wi-Fi (cùng mạng), bật Tùy chọn nhà phát triển > Gỡ lỗi không dây, rồi chạy mục 3 (Thiết lập ADB không dây) để ghép nối lại. Cổng ghép nối và cổng kết nối là hai cổng khác nhau."
  log_op "adb-connect" "$(android_display "$CURRENT_TARGET")" "${addr:-}" "fail"
  return 1
}

cmd_adb_setup() {
  ensure_adb_installed || return 1
  say ""
  say "=== Thiết lập ADB không dây ==="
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
    log_op "adb-setup" "$(android_display "$CURRENT_TARGET")" "pair $pair_addr" "fail"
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
    log_op "adb-setup" "$(android_display "$CURRENT_TARGET")" "connect $connect_addr" "fail"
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
  log_op "adb-setup" "$(android_display "$CURRENT_TARGET")" "connect $connect_addr" "ok"
  return 0
}

# --- Backend + thao tác phía Android ---
# Trạng thái thư mục làm việc qua trực tiếp: ok | blocked | unknown
direct_target_state() {
  local root=""
  root="$(target_root "$1")"
  if ls "$root" >/dev/null 2>&1; then printf 'ok'; return 0; fi
  if [ -e "$root" ]; then printf 'blocked'; return 0; fi
  printf 'unknown'
}

# Khi target chưa tồn tại (push/restore tạo mới), trực tiếp chỉ dùng được nếu
# một thư mục cha trong Android liệt kê được; ghi thật vẫn được kiểm chứng khi chạy.
direct_parent_state() {
  local target="$1" parent=""
  parent="$target"
  while [ -n "$parent" ]; do
    case "$parent" in */*) parent="${parent%/*}" ;; *) parent="" ;; esac
    if ls "$(target_root "$parent")" >/dev/null 2>&1; then printf 'ok'; return 0; fi
  done
  printf 'unknown'
}

adb_target_exists() {
  local root=""
  root="$(target_root "$1")"
  "$ADB_BIN" shell "test -d $(shq "$root")" >/dev/null 2>&1
}

target_needs_adb_preference() { # gốc Android và data/obb/media thường bị scoped storage chặn từng phần
  case "$1" in ''|data|data/*|obb|obb/*|media|media/*) return 0 ;; *) return 1 ;; esac
}

target_missing_hint() { # target
  case "$1" in
    data/*|obb/*|media/*)
      say "Gợi ý: nếu đây là thư mục của app, app có thể chưa cài, chưa chạy lần nào, hoặc tên package sai. Mở app đó một lần rồi kiểm tra lại; push/restore vẫn có thể tạo thư mục đích nếu backend ghi được." ;;
    *)
      say "Gợi ý: kiểm tra lại đường dẫn trong Android; push/restore vẫn có thể tạo thư mục đích nếu backend ghi được." ;;
  esac
}

# ensure_backend target [require_exists=1] -> đặt BACKEND, 0 nếu dùng được.
# require_exists=0 dùng cho push/restore: thư mục đích chưa có thì sẽ tạo khi ghi.
ensure_backend() {
  local target="$1" require_exists="${2:-1}" state=""
  BACKEND=""
  case "$BACKEND_MODE" in
    direct)
      state="$(direct_target_state "$target")"
      if [ "$state" = "ok" ]; then BACKEND="direct"; return 0; fi
      if [ "$require_exists" = "0" ] && [ "$(direct_parent_state "$target")" = "ok" ]; then
        BACKEND="direct"; return 0
      fi
      if [ "$state" = "blocked" ]; then
        err "Thư mục $(target_root "$target") tồn tại nhưng Android chặn Termux đọc trực tiếp (scoped storage)."
      else
        err "Không đọc trực tiếp được $(target_root "$target"): thư mục không tồn tại hoặc Android đang chặn quyền."
      fi
      say "Hãy dùng ADB không dây (mục 3) hoặc mở app Files của hệ thống để copy thủ công."
      return 1 ;;
    adb)
      ensure_adb_installed || return 1
      if ! adb_connected; then
        cmd_adb_connect >/dev/null 2>&1 || true
      fi
      if ! adb_connected; then
        err "ADB không dây chưa kết nối. Hãy chạy mục 3 (Thiết lập) hoặc mục 4 (Kết nối lại)."
        say "Nếu không dùng được ADB, hãy mở app Files của hệ thống để copy thủ công."
        return 1
      fi
      if adb_target_exists "$target" || [ "$require_exists" = "0" ]; then BACKEND="adb"; return 0; fi
      err "Qua ADB cũng không thấy thư mục $(target_root "$target")."
      target_missing_hint "$target"
      return 1 ;;
    auto)
      state="$(direct_target_state "$target")"
      # Đã kết nối ADB thì ưu tiên ADB cho Android/data/obb/media: Termux có thể
      # liệt kê được gốc Android nhưng vẫn bị chặn khi đi sâu vào data/obb.
      # Cũng ưu tiên ADB khi cần tạo thư mục đích chưa tồn tại, vì liệt kê được
      # thư mục cha trực tiếp không bảo đảm ghi được do scoped storage.
      if { target_needs_adb_preference "$target" || { [ "$require_exists" = "0" ] && [ "$state" != "ok" ]; }; } && adb_available && adb_connected; then
        if adb_target_exists "$target" || [ "$require_exists" = "0" ]; then BACKEND="adb"; return 0; fi
      fi
      if [ "$state" = "ok" ]; then BACKEND="direct"; return 0; fi
      if [ "$require_exists" = "0" ] && [ "$(direct_parent_state "$target")" = "ok" ]; then
        BACKEND="direct"; return 0
      fi
      if adb_available; then
        if ! adb_connected; then cmd_adb_connect >/dev/null 2>&1 || true; fi
        if adb_connected; then
          if adb_target_exists "$target" || [ "$require_exists" = "0" ]; then BACKEND="adb"; return 0; fi
          err "Không thấy thư mục $(target_root "$target") qua ADB."
          target_missing_hint "$target"
          return 1
        fi
      fi
      if [ "$state" = "blocked" ]; then
        err "Thư mục $(target_root "$target") tồn tại nhưng Android chặn Termux đọc trực tiếp, và ADB không dây chưa kết nối."
      else
        err "Chưa truy cập được $(target_root "$target"): thư mục không tồn tại hoặc Android đang chặn quyền, và ADB không dây chưa kết nối."
      fi
      say "Bước tiếp theo: chạy mục 3 để thiết lập ADB không dây trên điện thoại, hoặc mở app Files của hệ thống để copy thủ công."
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

remote_exists() { # target rel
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

# Tên ẩn kiểu Unix/Android: bắt đầu bằng dấu chấm (.nomedia, .thumucan, ...).
is_hidden_name() { # tên một cấp
  case "$1" in .?*) return 0 ;; *) return 1 ;; esac
}

# Đường dẫn tương đối có thành phần ẩn nào không (ví dụ files/.cache/a.txt).
has_hidden_component() { # rel
  case "/$1" in */.*) return 0 ;; *) return 1 ;; esac
}

# Liệt kê tên mục con (mỗi dòng một tên), GỒM file/thư mục ẩn (.tên) để
# hiển thị và chọn copy được; chỉ loại "." và "..". Tên chứa ký tự xuống
# dòng không hỗ trợ.
remote_list_names() { # target rel
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "ls -1a $(shq "$p")" 2>/dev/null | tr -d '\r' | grep -Fvx -e . -e ..
  else
    ls -1a "$p" 2>/dev/null | grep -Fvx -e . -e ..
  fi
}

# Như remote_list_names nhưng cho thư mục local phía Download/Termux.
local_list_names() { # thư-mục-local
  ls -1a "$1" 2>/dev/null | grep -Fvx -e . -e ..
}

remote_size() { # target rel -> byte hoặc rỗng
  local p="" out=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    out="$("$ADB_BIN" shell "stat -c %s $(shq "$p") 2>/dev/null || wc -c < $(shq "$p")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
  else
    out="$(stat -c %s "$p" 2>/dev/null || wc -c < "$p" 2>/dev/null | awk '{print $1}')"
  fi
  case "$out" in ''|*[!0-9]*) printf '' ;; *) printf '%s' "$out" ;; esac
}

remote_mtime() { # target rel -> epoch hoặc rỗng
  local p="" out=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    out="$("$ADB_BIN" shell "stat -c %Y $(shq "$p")" 2>/dev/null | tr -d '\r' | head -n 1)"
  else
    out="$(stat -c %Y "$p" 2>/dev/null)"
  fi
  case "$out" in ''|*[!0-9]*) printf '' ;; *) printf '%s' "$out" ;; esac
}

remote_sha256() { # target rel -> hash hoặc rỗng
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

# Liệt kê đệ quy: mỗi dòng "d<TAB>rel" hoặc "f<TAB>rel" tương đối so với thư mục làm việc,
# giới hạn độ sâu. rel gốc = "" (toàn bộ thư mục làm việc) hoặc thư mục con.
remote_find_all() { # target rel maxdepth
  local target="$1" rel="$2" maxdepth="${3:-32}" p="" line="" r=""
  p="$(remote_path "$target" "$rel")"
  if [ "$BACKEND" = "adb" ]; then
    # find của toybox hỗ trợ -maxdepth; in kèm loại bằng test trong shell xa sẽ chậm,
    # nên lấy danh sách đường dẫn rồi phân loại bằng find -type d riêng.
    local dirs="" files=""
    dirs="$("$ADB_BIN" shell "find $(shq "$p") -maxdepth $maxdepth -type d" 2>/dev/null | tr -d '\r')"
    files="$("$ADB_BIN" shell "find $(shq "$p") -maxdepth $maxdepth -type f" 2>/dev/null | tr -d '\r')"
    printf '%s\n' "$dirs" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      r="${line#"$(target_root "$target")"/}"
      [ "$line" = "$(target_root "$target")" ] && continue
      printf 'd\t%s\n' "$r"
    done
    printf '%s\n' "$files" | while IFS= read -r line; do
      [ -z "$line" ] && continue
      r="${line#"$(target_root "$target")"/}"
      printf 'f\t%s\n' "$r"
    done
  else
    find "$p" -maxdepth "$maxdepth" -type d 2>/dev/null | while IFS= read -r line; do
      [ "$line" = "$(target_root "$target")" ] && continue
      r="${line#"$(target_root "$target")"/}"
      printf 'd\t%s\n' "$r"
    done
    find "$p" -maxdepth "$maxdepth" -type f 2>/dev/null | while IFS= read -r line; do
      r="${line#"$(target_root "$target")"/}"
      printf 'f\t%s\n' "$r"
    done
  fi
}

remote_mkdir_p() { # target rel
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "mkdir -p $(shq "$p")" >/dev/null 2>&1
  else
    mkdir -p "$p" 2>/dev/null
  fi
}

remote_mv() { # target rel_src rel_dst
  local a="" b=""
  a="$(remote_path "$1" "$2")"; b="$(remote_path "$1" "$3")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "mv $(shq "$a") $(shq "$b")" >/dev/null 2>&1
  else
    mv "$a" "$b" 2>/dev/null
  fi
}

remote_rm() { # target rel (file hoặc thư mục)
  local p=""
  p="$(remote_path "$1" "$2")"
  if [ "$BACKEND" = "adb" ]; then
    "$ADB_BIN" shell "rm -rf $(shq "$p")" >/dev/null 2>&1
  else
    rm -rf "$p" 2>/dev/null
  fi
}

# --- Copy một file từ Android ra Download (có .part + đối chiếu) ---
# pull_one_file target rel dest_file conflict_mode -> 0 ok, 2 bỏ qua, 1 lỗi
pull_one_file() {
  local target="$1" rel="$2" dest="$3" mode="${4:-$CONFLICT_MODE}"
  local src="" size1="" size2="" part="" final_dest="$dest"
  src="$(remote_path "$target" "$rel")"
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
        # File ẩn không đuôi (.nomedia) giữ nguyên tên làm stem, không cắt mất.
        case "$base" in
          .?*.*) stem="${base%.*}"; ext=".${base##*.}" ;;
          .?*) stem="$base"; ext="" ;;
          *.*) stem="${base%.*}"; ext=".${base##*.}" ;;
          *) stem="$base"; ext="" ;;
        esac
        final_dest="$dir/${stem}-$(now_stamp)${ext}"
        local n=1
        while [ -e "$final_dest" ]; do final_dest="$dir/${stem}-$(now_stamp)-$n${ext}"; n=$((n+1)); done
        say "Đổi tên đích thành: $final_dest" ;;
      overwrite) ;;
      *) err "Chế độ xung đột không hợp lệ: $mode"; return 1 ;;
    esac
  fi
  mkdir -p "$(dirname "$final_dest")" || { err "Không tạo được thư mục đích: $(dirname "$final_dest")"; return 1; }
  size1="$(remote_size "$target" "$rel")"
  if [ -n "$size1" ]; then
    check_download_writable "$(dirname "$final_dest")" "$size1" || return 1
    # Kiểm tra dung lượng ổn định (file có thể đang được app ghi dở)
    case "$STABLE_WAIT" in ''|*[!0-9]*) ;;
      *) if [ "$STABLE_WAIT" -gt 0 ]; then
           sleep "$STABLE_WAIT"
           size2="$(remote_size "$target" "$rel")"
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
    rh="$(remote_sha256 "$target" "$rel")"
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
  say "Đã copy: $(android_display "$target" "$rel") -> $final_dest ($(human_size "${local_size:-0}"))"
  return 0
}

# pull_tree target rel dest_abs flat -> in số file ok qua biến PULL_OK/PULL_SKIP/PULL_FAIL
PULL_OK=0; PULL_SKIP=0; PULL_FAIL=0; PULL_BYTES=0
pull_tree() {
  local target="$1" rel="$2" dest_abs="$3" flat="${4:-0}"
  PULL_OK=0; PULL_SKIP=0; PULL_FAIL=0; PULL_BYTES=0
  local listing="" type="" r="" dest_file="" rc=0 sz=""
  listing="$(remote_find_all "$target" "$rel" 32)"
  if [ -z "$listing" ]; then
    # Thư mục rỗng: vẫn tạo thư mục đích tương ứng
    if [ -n "$rel" ] && [ "$flat" != "1" ]; then mkdir -p "$dest_abs/$rel"; else mkdir -p "$dest_abs"; fi
    say "Thư mục nguồn rỗng: $(android_display "$target" "$rel") (đã tạo thư mục đích)."
    return 0
  fi
  while IFS="$(printf '\t')" read -r -u 3 type r; do
    [ -z "$r" ] && continue
    if [ "$type" = "d" ]; then
      if [ "$flat" = "1" ]; then mkdir -p "$dest_abs"; else mkdir -p "$dest_abs/$r"; fi
    else
      if [ "$flat" = "1" ]; then dest_file="$dest_abs/$(basename "$r")"; else dest_file="$dest_abs/$r"; fi
      pull_one_file "$target" "$r" "$dest_file" "$CONFLICT_MODE"
      rc=$?
      case "$rc" in
        0) PULL_OK=$((PULL_OK+1)); sz="$(remote_size "$target" "$r")"; case "$sz" in ''|*[!0-9]*) ;; *) PULL_BYTES=$((PULL_BYTES+sz)) ;; esac ;;
        2) PULL_SKIP=$((PULL_SKIP+1)) ;;
        *) PULL_FAIL=$((PULL_FAIL+1)) ;;
      esac
    fi
  done 3<<EOF
$listing
EOF
  [ "$PULL_FAIL" -eq 0 ]
}

# Phân tích cờ chung cho CLI: đặt OPT_TO, OPT_FROM, OPT_INTERVAL, OPT_ONCE, OPT_COMPRESS,
# OPT_BACKUP, OPT_NO_BACKUP, OPT_RECURSIVE, OPT_ALL, OPT_DRY_RUN, OPT_SELECT,
# OPT_DELETE, OPT_BUNDLES, OPT_NO_EXPORT, OPT_EXPORT_TO, OPT_SHOW_INSTALLED, OPT_MAX_DEPTH, POS[]
OPT_TO=""; OPT_FROM=""; OPT_INTERVAL=""; OPT_ONCE=0; OPT_COMPRESS=0; OPT_BACKUP=""; OPT_NO_BACKUP=0
OPT_RECURSIVE=0; OPT_ALL=0; OPT_DRY_RUN=0; OPT_SELECT=""
OPT_DELETE=0; OPT_BUNDLES=0; OPT_NO_EXPORT=0; OPT_EXPORT_TO=""; OPT_SHOW_INSTALLED=0; OPT_MAX_DEPTH=""
parse_opts() {
  OPT_TO=""; OPT_FROM=""; OPT_INTERVAL=""; OPT_ONCE=0; OPT_COMPRESS=0; OPT_BACKUP=""; OPT_NO_BACKUP=0
  OPT_RECURSIVE=0; OPT_ALL=0; OPT_DRY_RUN=0; OPT_SELECT=""
  OPT_DELETE=0; OPT_BUNDLES=0; OPT_NO_EXPORT=0; OPT_EXPORT_TO=""; OPT_SHOW_INSTALLED=0; OPT_MAX_DEPTH=""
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
      --recursive) OPT_RECURSIVE=1 ;;
      --all) OPT_ALL=1 ;;
      --dry-run) OPT_DRY_RUN=1 ;;
      --select) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --select"; return 1; }; OPT_SELECT="$1" ;;
      --select=*) OPT_SELECT="${1#--select=}" ;;
      --delete) OPT_DELETE=1 ;;
      --bundles) OPT_BUNDLES=1 ;;
      --no-export) OPT_NO_EXPORT=1 ;;
      --export-to) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --export-to"; return 1; }; OPT_EXPORT_TO="$1" ;;
      --export-to=*) OPT_EXPORT_TO="${1#--export-to=}" ;;
      --show-installed) OPT_SHOW_INSTALLED=1 ;;
      --max-depth) shift; [ "$#" -gt 0 ] || { err "Thiếu giá trị sau --max-depth"; return 1; }; OPT_MAX_DEPTH="$1" ;;
      --max-depth=*) OPT_MAX_DEPTH="${1#--max-depth=}" ;;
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
  local target_in="${POS[0]:-}" target="" rel_in="${POS[1]:-}" rel=""
  [ "${#POS[@]}" -ge 2 ] && [ -n "$rel_in" ] || { err "Cách dùng: adata pull <thư-mục-Android> <đường-dẫn-trong-thư-mục> [--to <thư-mục-con-của-Download>] [--yes] [--overwrite|--rename|--skip] [--flat]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Đường dẫn trong thư mục làm việc không hợp lệ: '$rel_in' (không dùng .., không dùng đường dẫn tuyệt đối)."; return 1; }
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for pull "$target")"
  resolve_download_dir "$to_input" 1 || return 1
  ensure_backend "$target" || return 1
  if ! remote_exists "$target" "$rel"; then
    err "Không tồn tại: $(android_display "$target" "$rel")"
    log_op "pull" "$(android_display "$target")" "$rel -> $DL_REL" "not-found"
    return 1
  fi
  say "Nguồn: $(android_display "$target" "$rel") (backend: $(backend_label))"
  say "Đích: $(download_display "$DL_REL")"
  if remote_is_dir "$target" "$rel" && protected_android_path "$(join_rel "$target" "$rel")"; then
    warn "Bạn sắp copy toàn bộ $(android_display "$target" "$rel"), dữ liệu có thể rất lớn."
    confirm "Tiếp tục copy toàn bộ thư mục này?" || { err "Đã hủy (thêm --yes nếu chắc chắn muốn copy toàn bộ)."; return 1; }
  fi
  local rc=0
  if remote_is_dir "$target" "$rel"; then
    if [ -z "$rel" ] && [ "$FLAT" != "1" ]; then
      # Copy toàn bộ thư mục làm việc: giữ cấu trúc dưới thư mục đích/<tên-thư-mục>
      local whole_name="Android"
      [ -n "$target" ] && whole_name="$(basename "$target")"
      mkdir -p "$DL_ABS/$whole_name"
      pull_tree "$target" "" "$DL_ABS/$whole_name" 0; rc=$?
    else
      pull_tree "$target" "$rel" "$DL_ABS" "$FLAT"; rc=$?
    fi
    say "Kết quả copy thư mục: thành công $PULL_OK file, bỏ qua $PULL_SKIP, lỗi $PULL_FAIL."
    if [ "$rc" -ne 0 ]; then log_op "pull" "$(android_display "$target")" "$rel -> $DL_REL" "fail"; return 1; fi
  else
    pull_one_file "$target" "$rel" "$DL_ABS/$(basename "$rel")" "$CONFLICT_MODE"
    rc=$?
    if [ "$rc" -eq 1 ]; then log_op "pull" "$(android_display "$target")" "$rel -> $DL_REL" "fail"; return 1; fi
  fi
  save_recent_folder pull "$DL_REL"
  log_op "pull" "$(android_display "$target")" "$rel -> $DL_REL" "ok"
  return 0
}

# Đẩy một file local vào thư mục làm việc trong Android (backup trước ghi đè, .part phía xa, đối chiếu)
push_one_file() { # target local_file dest_rel no_backup
  local target="$1" local_file="$2" dest_rel="$3" no_backup="${4:-0}"
  local dest_path="" part_rel="" local_size="" remote_sz="" rh="" lh=""
  dest_path="$(remote_path "$target" "$dest_rel")"
  local_size="$(stat -c %s "$local_file" 2>/dev/null || wc -c < "$local_file" | awk '{print $1}')"
  # Thư mục cha phía xa
  local parent_rel=""
  case "$dest_rel" in */*) parent_rel="${dest_rel%/*}" ;; *) parent_rel="" ;; esac
  if [ -n "$parent_rel" ]; then
    remote_mkdir_p "$target" "$parent_rel" || { err "Không tạo được thư mục đích trong Android: $(android_display "$target" "$parent_rel")"; return 1; }
  else
    remote_mkdir_p "$target" "" || { err "Không tạo được thư mục đích: $(android_display "$target")"; return 1; }
  fi
  if remote_exists "$target" "$dest_rel"; then
    if remote_is_dir "$target" "$dest_rel"; then
      err "Đích đã tồn tại và là thư mục, không ghi đè bằng file: $(android_display "$target" "$dest_rel")"
      return 1
    fi
    if [ "$no_backup" = "1" ]; then
      warn "Ghi đè không sao lưu theo lựa chọn của bạn: $(android_display "$target" "$dest_rel")"
    else
      local bak_rel="$(custom_folder_for trash "$target")/pre-overwrite-$(now_stamp)"; bak_rel="${bak_rel#/}"
      local saved_yes="$ASSUME_YES"; ASSUME_YES=1
      resolve_download_dir "$bak_rel" 1 >/dev/null || { ASSUME_YES="$saved_yes"; return 1; }
      ASSUME_YES="$saved_yes"
      say "Sao lưu file cũ trước khi ghi đè vào $(download_display "$DL_REL") ..."
      local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="rename"
      pull_one_file "$target" "$dest_rel" "$DL_ABS/$(basename "$dest_rel")" "rename" || {
        CONFLICT_MODE="$saved_conflict"
        err "Sao lưu file cũ thất bại, dừng ghi đè để an toàn."
        return 1
      }
      CONFLICT_MODE="$saved_conflict"
    fi
  fi
  part_rel="${dest_rel}.part-adata"
  if [ "$BACKEND" = "adb" ]; then
    if ! "$ADB_BIN" push "$local_file" "$(remote_path "$target" "$part_rel")" >/dev/null 2>&1; then
      remote_rm "$target" "$part_rel" || true
      err "adb push thất bại: $local_file -> $(android_display "$target" "$dest_rel")"
      return 1
    fi
  else
    if ! cp "$local_file" "$(remote_path "$target" "$part_rel")" 2>/dev/null; then
      rm -f "$(remote_path "$target" "$part_rel")"
      err "Copy trực tiếp vào Android thất bại: $(android_display "$target" "$dest_rel")"
      return 1
    fi
  fi
  remote_sz="$(remote_size "$target" "$part_rel")"
  if [ -n "$remote_sz" ] && [ "$remote_sz" != "$local_size" ]; then
    remote_rm "$target" "$part_rel" || true
    err "Dung lượng không khớp sau khi đẩy: nguồn $local_size byte, đích $remote_sz byte. Đã xóa file tạm phía đích."
    return 1
  fi
  if [ "$USE_SHA256" = "1" ]; then
    rh="$(remote_sha256 "$target" "$part_rel")"
    lh="$(local_sha256 "$local_file")"
    if [ -n "$rh" ] && [ -n "$lh" ]; then
      if [ "$rh" != "$lh" ]; then
        remote_rm "$target" "$part_rel" || true
        err "SHA-256 không khớp sau khi đẩy: $dest_rel. Đã xóa file tạm phía đích."
        return 1
      fi
      say "Đã đối chiếu SHA-256 khớp: $dest_rel"
    else
      warn "Không đối chiếu được SHA-256 cho $dest_rel; đã đối chiếu dung lượng."
    fi
  fi
  remote_mv "$target" "$part_rel" "$dest_rel" || { err "Không đổi tên được file tạm thành $dest_rel trong thư mục làm việc."; return 1; }
  say "Đã đẩy: $local_file -> $(android_display "$target" "$dest_rel") ($(human_size "${local_size:-0}"))"
  return 0
}

cmd_push() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target="" src_in="${POS[1]:-}" dest_in="${POS[2]:-}"
  [ "${#POS[@]}" -ge 2 ] && [ -n "$src_in" ] || { err "Cách dùng: adata push <thư-mục-Android> <file-trong-Download> [thư-mục-con-đích] [--from <thư-mục-con-của-Download>] [--yes] [--no-backup]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  local dest_rel=""
  dest_rel="$(normalize_rel "$dest_in")" || { err "Thư mục đích trong thư mục làm việc không hợp lệ: '$dest_in' (không dùng ..)."; return 1; }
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
  local final_rel=""
  final_rel="$(join_rel "$dest_rel" "$(basename "$src_abs")")"
  if protected_android_path "$(join_rel "$target" "$final_rel")"; then
    err "Không đẩy trực tiếp lên $(android_display "$target" "$final_rel") vì đây là thư mục hệ thống của Android. Hãy chọn thư mục đích cụ thể bên trong, ví dụ data/<package>."
    return 1
  fi
  ensure_backend "$target" 0 || return 1
  say "Nguồn: $(download_display "$src_rel_display")"
  if [ -d "$src_abs" ]; then
    say "Đích: $(android_display "$target" "$final_rel")/ (backend: $(backend_label))"
  else
    say "Đích: $(android_display "$target" "$final_rel") (backend: $(backend_label))"
  fi
  if [ -n "$(target_package "$target")" ]; then
    warn "Hãy đóng app đích trước khi ghi đè dữ liệu của nó, nếu không app có thể ghi đè ngược lại."
  fi
  if ! confirm "Tiếp tục đẩy vào $(android_display "$target")?"; then
    err "Đã hủy (cần xác nhận, hoặc thêm --yes khi chạy không tương tác)."
    return 1
  fi
  remote_mkdir_p "$target" "$dest_rel" || { err "Không tạo được thư mục đích: $(android_display "$target" "$dest_rel")"; return 1; }
  local rc=0 ok=0 fail=0
  if [ -d "$src_abs" ]; then
    local base_dest="" f="" rel_from_src=""
    if [ -n "$dest_rel" ]; then base_dest="$dest_rel/$(basename "$src_abs")"; else base_dest="$(basename "$src_abs")"; fi
    remote_mkdir_p "$target" "$base_dest" || { err "Không tạo được thư mục đích trong Android."; return 1; }
    while IFS= read -r f; do
      rel_from_src="${f#"$src_abs"/}"
      if [ -d "$f" ]; then
        remote_mkdir_p "$target" "$base_dest/$rel_from_src" || fail=$((fail+1))
      else
        if push_one_file "$target" "$f" "$base_dest/$rel_from_src" "$OPT_NO_BACKUP"; then ok=$((ok+1)); else fail=$((fail+1)); fi
      fi
    done <<EOF
$(find -L "$src_abs" -mindepth 1 2>/dev/null | sort)
EOF
    say "Kết quả đẩy thư mục: thành công $ok file, lỗi $fail."
    [ "$fail" -eq 0 ] || rc=1
  else
    local final_dest=""
    if [ -n "$dest_rel" ]; then final_dest="$dest_rel/$(basename "$src_abs")"; else final_dest="$(basename "$src_abs")"; fi
    push_one_file "$target" "$src_abs" "$final_dest" "$OPT_NO_BACKUP" || rc=1
  fi
  if [ "$rc" -ne 0 ]; then log_op "push" "$(android_display "$target")" "$src_rel_display -> $dest_rel" "fail"; return 1; fi
  if [ -n "$OPT_FROM" ]; then save_recent_folder push "$OPT_FROM"; else save_recent_folder push "$DL_REL"; fi
  log_op "push" "$(android_display "$target")" "$src_rel_display -> $dest_rel" "ok"
  return 0
}

cmd_backup() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target=""
  [ "${#POS[@]}" -ge 1 ] || { err "Cách dùng: adata backup <thư-mục-Android> [--to <thư-mục-con-của-Download>] [--yes] [--compress]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  if protected_android_path "$target"; then
    err "Không sao lưu toàn bộ $(android_display "$target") vì quá lớn và chứa dữ liệu của nhiều app. Hãy chọn thư mục cụ thể, ví dụ data/<package>, obb/<package> hoặc media/<package>."
    return 1
  fi
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for backup "$target")"
  resolve_download_dir "$to_input" 1 || return 1
  local base_abs="$DL_ABS" base_rel="$DL_REL"
  ensure_backend "$target" || return 1
  local bak_name="backup-$(now_stamp)" bak_abs="" n=1
  bak_abs="$base_abs/$bak_name"
  while [ -e "$bak_abs" ]; do bak_name="backup-$(now_stamp)-$n"; bak_abs="$base_abs/$bak_name"; n=$((n+1)); done
  mkdir -p "$bak_abs" || { err "Không tạo được thư mục sao lưu: $bak_abs"; return 1; }
  say "Sao lưu $(android_display "$target") -> $(download_display "${base_rel:+$base_rel/}$bak_name") (backend: $(backend_label))"
  local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="overwrite"
  pull_tree "$target" "" "$bak_abs" 0
  local rc=$?
  CONFLICT_MODE="$saved_conflict"
  {
    printf 'target=%s\n' "$(android_display "$target")"
    printf 'package=%s\n' "$(target_package "$target")"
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
    log_op "backup" "$(android_display "$target")" "$base_rel/$bak_name" "partial-fail"
    err "Sao lưu chưa hoàn chỉnh (có $PULL_FAIL file lỗi). Xem log ở trên."
    return 1
  fi
  log_op "backup" "$(android_display "$target")" "$base_rel/$bak_name" "ok"
  # In đường dẫn để menu/test dùng
  printf 'BACKUP_PATH=%s\n' "$bak_abs"
  return 0
}

cmd_restore() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target=""
  [ "${#POS[@]}" -ge 1 ] || { err "Cách dùng: adata restore <thư-mục-Android> [--from <thư-mục-con-của-Download>] [--backup <tên-backup>] [--yes]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  if protected_android_path "$target"; then
    err "Không khôi phục trực tiếp vào $(android_display "$target") vì đây là thư mục hệ thống chứa dữ liệu của nhiều app. Hãy chọn thư mục cụ thể, ví dụ data/<package>, obb/<package> hoặc media/<package>."
    return 1
  fi
  local from_input="$OPT_FROM"
  [ -z "$from_input" ] && from_input="$(custom_folder_for restore "$target")"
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
    local info_target="" info_pkg="" info_target_rel=""
    info_target="$(grep '^target=' "$bak_abs/backup-info.txt" 2>/dev/null | head -n 1 | cut -d= -f2-)"
    info_pkg="$(grep '^package=' "$bak_abs/backup-info.txt" 2>/dev/null | head -n 1 | cut -d= -f2-)"
    if [ -n "$info_target" ]; then
      info_target_rel="$(resolve_target_input "$info_target" 2>/dev/null || printf '__invalid__')"
      if [ "$info_target_rel" != "$target" ]; then
        err "Bản sao lưu này của $info_target, không khớp thư mục đích $(android_display "$target"). Đã dừng để an toàn."
        return 1
      fi
    elif [ -n "$info_pkg" ] && [ "$target" != "data/$info_pkg" ]; then
      # Bản sao lưu cũ chỉ ghi package= và luôn thuộc Android/data/<package>.
      err "Bản sao lưu cũ này của Android/data/$info_pkg, không khớp thư mục đích $(android_display "$target"). Đã dừng để an toàn."
      return 1
    fi
  fi
  ensure_backend "$target" 0 || return 1
  if ! remote_is_dir "$target" ""; then
    warn "Thư mục đích $(android_display "$target") chưa tồn tại; adata sẽ tạo thư mục này khi khôi phục."
  fi
  warn "Khôi phục sẽ ghi đè các file trùng tên trong $(android_display "$target") (không xóa file thừa)."
  [ -n "$(target_package "$target")" ] && warn "Hãy đóng app đích trước khi khôi phục."
  if ! confirm "Tiếp tục khôi phục vào $(android_display "$target")?"; then
    err "Đã hủy khôi phục (cần xác nhận, hoặc thêm --yes)."
    return 1
  fi
  # Sao lưu trạng thái hiện tại trước khi khôi phục
  say "Sao lưu trạng thái hiện tại trước khi khôi phục..."
  local pre_name="pre-restore-$(now_stamp)" pre_abs="$from_abs/$pre_name" n=1
  while [ -e "$pre_abs" ]; do pre_name="pre-restore-$(now_stamp)-$n"; pre_abs="$from_abs/$pre_name"; n=$((n+1)); done
  mkdir -p "$pre_abs" || { err "Không tạo được thư mục sao lưu trạng thái hiện tại."; return 1; }
  local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="overwrite"
  pull_tree "$target" "" "$pre_abs" 0
  local pre_rc=$?
  CONFLICT_MODE="$saved_conflict"
  printf 'target=%s\npackage=%s\ntime=%s\nbackend=%s\nfiles=%s\nbytes=%s\nnote=pre-restore\n' \
    "$(android_display "$target")" "$(target_package "$target")" "$(now_iso)" "$BACKEND" "$PULL_OK" "$PULL_BYTES" > "$pre_abs/backup-info.txt"
  say "Đã sao lưu trạng thái hiện tại vào $(download_display "${from_rel:+$from_rel/}$pre_name") ($PULL_OK file)."
  remote_mkdir_p "$target" "" || { err "Không tạo được thư mục đích: $(android_display "$target")"; return 1; }
  [ "$pre_rc" -ne 0 ] && warn "Sao lưu trạng thái hiện tại có file lỗi; vẫn tiếp tục khôi phục theo xác nhận của bạn."
  # Đẩy toàn bộ file trong backup (trừ backup-info.txt) trở lại
  local ok=0 fail=0 f="" rel_from_bak=""
  while IFS= read -r f; do
    rel_from_bak="${f#"$bak_abs"/}"
    [ "$rel_from_bak" = "backup-info.txt" ] && continue
    if [ -d "$f" ]; then
      remote_mkdir_p "$target" "$rel_from_bak" || fail=$((fail+1))
    else
      if push_one_file "$target" "$f" "$rel_from_bak" 1; then ok=$((ok+1)); else fail=$((fail+1)); fi
    fi
  done <<EOF
$(find -L "$bak_abs" -mindepth 1 2>/dev/null | sort)
EOF
  say "Khôi phục xong: thành công $ok file, lỗi $fail."
  save_recent_folder backup "$from_rel"
  if [ "$fail" -ne 0 ]; then log_op "restore" "$(android_display "$target")" "$from_rel/$bak_name" "fail"; return 1; fi
  log_op "restore" "$(android_display "$target")" "$from_rel/$bak_name" "ok"
  return 0
}

# --- Watch ---
WATCH_COPIED=0; WATCH_SKIPPED=0; WATCH_FAILED=0
watch_snapshot() { # target rel -> dòng "rel<TAB>size<TAB>mtime" cho file
  local target="$1" rel="$2" listing="" type="" r=""
  listing="$(remote_find_all "$target" "$rel" 32)"
  [ -z "$listing" ] && return 0
  while IFS="$(printf '\t')" read -r type r; do
    [ "$type" = "f" ] || continue
    [ -z "$r" ] && continue
    printf '%s\t%s\t%s\n' "$r" "$(remote_size "$target" "$r")" "$(remote_mtime "$target" "$r")"
  done <<EOF
$listing
EOF
}

watch_once() { # target rel dest_abs state_file interval
  local target="$1" rel="$2" dest_abs="$3" state_file="$4" interval="$5"
  local snap1="" snap2="" line="" r="" sz="" mt="" key="" prev=""
  snap1="$(watch_snapshot "$target" "$rel")"
  case "$interval" in ''|*[!0-9]*) interval=0 ;; esac
  [ "$interval" -gt 0 ] && sleep "$interval"
  snap2="$(watch_snapshot "$target" "$rel")"
  ensure_dirs || return 1
  touch "$state_file" 2>/dev/null || true
  local new_state=""
  new_state="$CACHE_DIR/watch-state.tmp.$$"
  cp "$state_file" "$new_state" 2>/dev/null || : > "$new_state"
  if [ -z "$snap2" ]; then
    say "Theo dõi: chưa có file nào trong $(android_display "$target" "$rel")."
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
    if pull_one_file "$target" "$r" "$dest_abs/$r" "overwrite"; then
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
  local target_in="${POS[0]:-}" target="" rel_in="${POS[1]:-}" rel=""
  [ "${#POS[@]}" -ge 1 ] || { err "Cách dùng: adata watch <thư-mục-Android> [thư-mục-con] [--to <thư-mục-con-của-Download>] [--interval <giây>] [--once] [--yes]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục theo dõi không hợp lệ: '$rel_in' (không dùng ..)."; return 1; }
  local to_input="$OPT_TO"
  [ -z "$to_input" ] && to_input="$(custom_folder_for watch "$target")"
  resolve_download_dir "$to_input" 1 || return 1
  local dest_abs="$DL_ABS" dest_rel="$DL_REL"
  local interval="${OPT_INTERVAL:-$WATCH_INTERVAL_CFG}"
  case "$interval" in ''|*[!0-9]*) err "Khoảng quét phải là số giây nguyên: $interval"; return 1 ;; esac
  ensure_backend "$target" || return 1
  if ! remote_is_dir "$target" "$rel"; then
    err "Thư mục theo dõi không tồn tại: $(android_display "$target" "$rel")"
    return 1
  fi
  ensure_dirs || return 1
  local state_name="$(printf '%s' "${target:-Android}" | tr '/' '_')"
  local state_file="$CACHE_DIR/watch-${state_name}.tsv"
  WATCH_COPIED=0; WATCH_SKIPPED=0; WATCH_FAILED=0
  say "Theo dõi $(android_display "$target" "$rel") -> $(download_display "$dest_rel") (backend: $(backend_label), quét mỗi ${interval}s, cần dung lượng ổn định qua 2 lần quét)."
  if [ "$OPT_ONCE" = "1" ]; then
    watch_once "$target" "$rel" "$dest_abs" "$state_file" "$interval"
    say "Theo dõi (một lần): đã copy $WATCH_COPIED file, bỏ qua $WATCH_SKIPPED, lỗi $WATCH_FAILED."
    save_recent_folder watch "$dest_rel"
    log_op "watch-once" "$(android_display "$target")" "$rel -> $dest_rel" "copied=$WATCH_COPIED skipped=$WATCH_SKIPPED failed=$WATCH_FAILED"
    [ "$WATCH_FAILED" -eq 0 ]
    return $?
  fi
  say "Nhấn Ctrl+C để dừng."
  trap 'say ""; say "Đã dừng theo dõi. Tổng kết: đã copy $WATCH_COPIED file, bỏ qua $WATCH_SKIPPED, lỗi $WATCH_FAILED."; log_op "watch" "'"$(android_display "$target")"'" "'"$rel"' -> '"$dest_rel"'" "copied=$WATCH_COPIED skipped=$WATCH_SKIPPED failed=$WATCH_FAILED"; exit 0' INT
  while true; do
    watch_once "$target" "$rel" "$dest_abs" "$state_file" "$interval"
    sleep "$interval"
  done
}

# --- Liệt kê / tìm kiếm ---
print_entries() { # target rel -> in bảng, đặt ENTRIES[] (tên), ENTRY_TYPES[]
  local target="$1" rel="$2" names="" name="" i=0 sz="" mt="" datestr="" typ=""
  ENTRIES=(); ENTRY_TYPES=()
  names="$(remote_list_names "$target" "$rel")"
  if [ -z "$names" ]; then
    say "(Thư mục rỗng: $(android_display "$target" "$rel"))"
    return 0
  fi
  while IFS= read -r name; do
    [ -z "$name" ] && continue
    ENTRIES+=("$name")
    local child_rel="$name"
    [ -n "$rel" ] && child_rel="$rel/$name"
    if remote_is_dir "$target" "$child_rel"; then typ="thư mục"; else typ="file"; fi
    ENTRY_TYPES+=("$typ")
  done <<EOF
$names
EOF
  i=0
  while [ "$i" -lt "${#ENTRIES[@]}" ]; do
    name="${ENTRIES[$i]}"
    local child_rel2="$name"
    [ -n "$rel" ] && child_rel2="$rel/$name"
    sz="$(remote_size "$target" "$child_rel2")"
    mt="$(remote_mtime "$target" "$child_rel2")"
    datestr=""
    if [ -n "$mt" ]; then
      datestr="$(date -d "@$mt" '+%Y-%m-%d %H:%M' 2>/dev/null || printf '%s' "$mt")"
    fi
    if is_hidden_name "$name"; then
      printf '  %3d. [%s ẩn] %s' "$((i+1))" "${ENTRY_TYPES[$i]}" "$name"
    else
      printf '  %3d. [%s] %s' "$((i+1))" "${ENTRY_TYPES[$i]}" "$name"
    fi
    [ "${ENTRY_TYPES[$i]}" = "file" ] && printf ' (%s)' "$(human_size "${sz:-0}")"
    [ -n "$datestr" ] && printf ' - %s' "$datestr"
    printf '\n'
    i=$((i+1))
  done
}
ENTRIES=(); ENTRY_TYPES=()

cmd_list() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-$(target_arg)}" target="" rel_in="${POS[1]:-}" rel=""
  target="$(parse_target_arg "$target_in")" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục con không hợp lệ: '$rel_in' (không dùng ..)."; return 1; }
  ensure_backend "$target" || return 1
  if ! remote_exists "$target" "$rel"; then
    err "Không tồn tại: $(android_display "$target" "$rel")"
    return 1
  fi
  say "$(android_display "$target" "$rel") (backend: $(backend_label))"
  if remote_is_dir "$target" "$rel"; then
    print_entries "$target" "$rel"
  else
    if has_hidden_component "$rel"; then
      say "  [file ẩn] $rel ($(human_size "$(remote_size "$target" "$rel")"))"
    else
      say "  [file] $rel ($(human_size "$(remote_size "$target" "$rel")"))"
    fi
  fi
  return 0
}

cmd_find() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target="" keyword="${POS[1]:-}" rel_in="${POS[2]:-}" rel=""
  [ "${#POS[@]}" -ge 2 ] && [ -n "$keyword" ] || { err "Cách dùng: adata find <thư-mục-Android> <từ-khóa-hoặc-.đuôi> [thư-mục-con]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  rel="$(normalize_rel "$rel_in")" || { err "Thư mục con không hợp lệ: '$rel_in'."; return 1; }
  ensure_backend "$target" || return 1
  local listing="" type="" r="" count=0 lower_kw="" lower_r=""
  listing="$(remote_find_all "$target" "$rel" 16)"
  lower_kw="$(printf '%s' "$keyword" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
  say "Kết quả tìm '$keyword' trong $(android_display "$target" "$rel"):"
  while IFS="$(printf '\t')" read -r type r; do
    [ -z "$r" ] && continue
    lower_r="$(printf '%s' "$r" | tr 'ABCDEFGHIJKLMNOPQRSTUVWXYZ' 'abcdefghijklmnopqrstuvwxyz')"
    case "$lower_r" in *"$lower_kw"*)
      count=$((count+1))
      [ "$count" -gt 200 ] && { say "... (đã giới hạn 200 kết quả)"; break; }
      if [ "$type" = "d" ]; then
        if has_hidden_component "$r"; then printf '  %3d. [thư mục ẩn] %s/\n' "$count" "$r"
        else printf '  %3d. [thư mục] %s/\n' "$count" "$r"; fi
      elif has_hidden_component "$r"; then printf '  %3d. [file ẩn] %s (%s)\n' "$count" "$r" "$(human_size "$(remote_size "$target" "$r")")"
      else printf '  %3d. [file] %s (%s)\n' "$count" "$r" "$(human_size "$(remote_size "$target" "$r")")"; fi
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
  local target_in="${POS[0]:-}" target="" src_in="${POS[1]:-}" dst_in="${POS[2]:-}" src="" dst=""
  [ "${#POS[@]}" -ge 3 ] && [ -n "$src_in" ] && [ -n "$dst_in" ] || { err "Cách dùng: adata mv <thư-mục-Android> <đường-dẫn-cũ> <đường-dẫn-mới> [--yes]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  src="$(normalize_rel "$src_in")" || { err "Đường dẫn cũ không hợp lệ: '$src_in' (không dùng ..)."; return 1; }
  dst="$(normalize_rel "$dst_in")" || { err "Đường dẫn mới không hợp lệ: '$dst_in' (không dùng ..)."; return 1; }
  if [ -z "$src" ] || [ -z "$dst" ]; then
    err "Không được đổi tên/di chuyển chính thư mục làm việc $(android_display "$target")."
    return 1
  fi
  if protected_android_path "$(join_rel "$target" "$src")" || protected_android_path "$(join_rel "$target" "$dst")"; then
    err "Không được đổi tên/di chuyển thư mục hệ thống Android, Android/data, Android/obb hoặc Android/media."
    return 1
  fi
  ensure_backend "$target" || return 1
  remote_exists "$target" "$src" || { err "Không tồn tại: $(android_display "$target" "$src")"; return 1; }
  if remote_exists "$target" "$dst"; then
    err "Đích đã tồn tại, không ghi đè: $(android_display "$target" "$dst")"
    return 1
  fi
  local parent_rel=""
  case "$dst" in */*) parent_rel="${dst%/*}" ;; esac
  [ -n "$parent_rel" ] && remote_mkdir_p "$target" "$parent_rel"
  say "Đổi tên/di chuyển: $(android_display "$target" "$src") -> $(android_display "$target" "$dst") (backend: $(backend_label))"
  confirm "Tiếp tục?" || { err "Đã hủy (cần xác nhận hoặc --yes)."; return 1; }
  if remote_mv "$target" "$src" "$dst" && remote_exists "$target" "$dst"; then
    say "Đã đổi tên/di chuyển thành công."
    log_op "mv" "$(android_display "$target")" "$src -> $dst" "ok"
    return 0
  fi
  err "Đổi tên/di chuyển thất bại."
  log_op "mv" "$(android_display "$target")" "$src -> $dst" "fail"
  return 1
}

# --- Xóa một hoặc nhiều mục trong một lần ---
# DELETE_RELS được prepare_delete_rels kiểm chứng toàn bộ trước khi xóa bất kỳ mục nào.
DELETE_RELS=(); DELETE_TOTAL_BYTES=0; DELETE_FILE_COUNT=0; DELETE_DIR_COUNT=0

is_apk_path() { # chỉ file .apk (không phân biệt hoa/thường), không gồm .apks/.xapk/.apkm
  case "$1" in *.[aA][pP][kK]) return 0 ;; *) return 1 ;; esac
}

prepare_delete_rels() { # target đường-dẫn...
  local target="$1"; shift
  DELETE_RELS=(); DELETE_TOTAL_BYTES=0; DELETE_FILE_COUNT=0; DELETE_DIR_COUNT=0
  local raw="" rel="" existing="" duplicate=0 sz=""
  for raw in "$@"; do
    rel="$(normalize_rel "$raw")" || { err "Đường dẫn không hợp lệ: '$raw' (không dùng .. để thoát khỏi thư mục làm việc)."; return 1; }
    if [ -z "$rel" ]; then
      err "Không được xóa chính thư mục làm việc $(android_display "$target")."
      return 1
    fi
    if protected_android_path "$(join_rel "$target" "$rel")"; then
      err "Không được xóa thư mục hệ thống Android, Android/data, Android/obb hoặc Android/media: $(android_display "$target" "$rel")"
      return 1
    fi
    duplicate=0
    for existing in "${DELETE_RELS[@]}"; do
      if [ "$existing" = "$rel" ]; then duplicate=1; break; fi
      case "$rel" in "$existing"/*)
        err "Danh sách xóa bị chồng nhau: '$existing' đã chứa '$rel'. Chỉ giữ thư mục cha hoặc mục con, không giữ cả hai; chưa xóa mục nào."
        return 1 ;;
      esac
      case "$existing" in "$rel"/*)
        err "Danh sách xóa bị chồng nhau: '$rel' đã chứa '$existing'. Chỉ giữ thư mục cha hoặc mục con, không giữ cả hai; chưa xóa mục nào."
        return 1 ;;
      esac
    done
    if [ "$duplicate" = "1" ]; then
      warn "Bỏ qua đường dẫn trùng trong danh sách xóa: $rel"
      continue
    fi
    if ! remote_exists "$target" "$rel"; then
      err "Không tồn tại: $(android_display "$target" "$rel"). Chưa xóa mục nào trong danh sách."
      return 1
    fi
    DELETE_RELS+=("$rel")
  done
  [ "${#DELETE_RELS[@]}" -gt 0 ] || { err "Chưa chọn mục nào để xóa."; return 1; }

  say "Sắp xóa ${#DELETE_RELS[@]} mục trong $(android_display "$target") (backend: $(backend_label)):"
  local i=0
  while [ "$i" -lt "${#DELETE_RELS[@]}" ]; do
    rel="${DELETE_RELS[$i]}"
    if remote_is_dir "$target" "$rel"; then
      DELETE_DIR_COUNT=$((DELETE_DIR_COUNT+1))
      printf '  %3d. [thư mục] %s/\n' "$((i+1))" "$rel"
    else
      DELETE_FILE_COUNT=$((DELETE_FILE_COUNT+1))
      sz="$(remote_size "$target" "$rel")"
      case "$sz" in ''|*[!0-9]*)
        printf '  %3d. [file] %s (không rõ dung lượng)\n' "$((i+1))" "$rel" ;;
      *)
        DELETE_TOTAL_BYTES=$((DELETE_TOTAL_BYTES+sz))
        printf '  %3d. [file] %s (%s, %s byte)\n' "$((i+1))" "$rel" "$(human_size "$sz")" "$sz" ;;
      esac
    fi
    i=$((i+1))
  done
  if [ "$DELETE_DIR_COUNT" -gt 0 ]; then
    say "Tổng dung lượng file đã biết: $(human_size "$DELETE_TOTAL_BYTES") ($DELETE_TOTAL_BYTES byte); chưa gồm nội dung bên trong $DELETE_DIR_COUNT thư mục."
  else
    say "Tổng dung lượng: $(human_size "$DELETE_TOTAL_BYTES") ($DELETE_TOTAL_BYTES byte)."
  fi
  return 0
}

execute_delete_rels() { # target nhãn-log; dùng DELETE_RELS + OPT_NO_BACKUP/OPT_TO
  local target="$1" label="${2:-rm}" rel="" ans=""
  [ "${#DELETE_RELS[@]}" -gt 0 ] || { err "Chưa chọn mục nào để xóa."; return 1; }
  if [ "$ASSUME_YES" != "1" ]; then
    if [ "${#DELETE_RELS[@]}" -eq 1 ]; then
      printf 'Gõ XOA hoặc gõ lại tên "%s" để xác nhận xóa: ' "$(basename "${DELETE_RELS[0]}")"
    else
      printf 'Gõ XOA để xác nhận xóa %s mục trên: ' "${#DELETE_RELS[@]}"
    fi
    IFS= read -r ans || ans=""
    if [ "$ans" != "XOA" ] && ! { [ "${#DELETE_RELS[@]}" -eq 1 ] && [ "$ans" = "$(basename "${DELETE_RELS[0]}")" ]; }; then
      err "Xác nhận không khớp, đã hủy xóa. Chưa xóa mục nào."
      return 1
    fi
  fi

  local backup_display=""
  if [ "$OPT_NO_BACKUP" = "1" ]; then
    warn "Xóa ${#DELETE_RELS[@]} mục không sao lưu theo lựa chọn của bạn."
  else
    local to_input="$OPT_TO"
    if [ -z "$to_input" ]; then
      to_input="$(custom_folder_for trash "$target")/deleted-$(now_stamp)"; to_input="${to_input#/}"
      local suffix=1 base_input="$to_input"
      while [ -e "$DOWNLOAD_ROOT/$to_input" ]; do
        to_input="$base_input-$suffix"; suffix=$((suffix+1))
      done
    fi
    local saved_yes="$ASSUME_YES"; ASSUME_YES=1
    resolve_download_dir "$to_input" 1 || { ASSUME_YES="$saved_yes"; return 1; }
    ASSUME_YES="$saved_yes"
    backup_display="$(download_display "$DL_REL")"
    say "Sao lưu ${#DELETE_RELS[@]} mục trước khi xóa vào $backup_display ..."
    say "Cấu trúc đường dẫn tương đối được giữ nguyên để file trùng tên ở thư mục khác nhau không đè nhau."
    local saved_conflict="$CONFLICT_MODE"; CONFLICT_MODE="rename"
    # Sao lưu hàng loạt vẫn đối chiếu dung lượng/SHA-256 từng file, nhưng không
    # chờ ổn định dung lượng riêng cho từng file (mặc định 1 giây/file sẽ rất chậm
    # khi xóa nhiều APK); file đang thay đổi vẫn bị phát hiện qua đối chiếu.
    local saved_stable_wait="$STABLE_WAIT"; STABLE_WAIT=0
    for rel in "${DELETE_RELS[@]}"; do
      if remote_is_dir "$target" "$rel"; then
        pull_tree "$target" "$rel" "$DL_ABS" 0
        local brc=$?
        if [ "$brc" -ne 0 ]; then
          CONFLICT_MODE="$saved_conflict"; STABLE_WAIT="$saved_stable_wait"
          err "Sao lưu trước khi xóa có lỗi ở '$rel', dừng lại và chưa xóa mục nào. Bản sao lưu dở dang (nếu có) ở $backup_display"
          log_op "$label" "$(android_display "$target")" "${#DELETE_RELS[@]} mục; lỗi sao lưu $rel" "fail"
          return 1
        fi
      else
        pull_one_file "$target" "$rel" "$DL_ABS/$rel" "rename"
        local brc2=$?
        if [ "$brc2" -ne 0 ]; then
          CONFLICT_MODE="$saved_conflict"; STABLE_WAIT="$saved_stable_wait"
          err "Sao lưu trước khi xóa thất bại ở '$rel', dừng lại và chưa xóa mục nào. Bản sao lưu dở dang (nếu có) ở $backup_display"
          log_op "$label" "$(android_display "$target")" "${#DELETE_RELS[@]} mục; lỗi sao lưu $rel" "fail"
          return 1
        fi
      fi
    done
    CONFLICT_MODE="$saved_conflict"; STABLE_WAIT="$saved_stable_wait"
    say "Sao lưu trước khi xóa đã xong: $backup_display"
  fi

  local ok=0 fail=0
  for rel in "${DELETE_RELS[@]}"; do
    if remote_rm "$target" "$rel" && ! remote_exists "$target" "$rel"; then
      say "Đã xóa: $(android_display "$target" "$rel")"
      log_op "$label" "$(android_display "$target")" "$rel" "ok"
      ok=$((ok+1))
    else
      err "Xóa thất bại: $(android_display "$target" "$rel")"
      log_op "$label" "$(android_display "$target")" "$rel" "fail"
      fail=$((fail+1))
    fi
  done
  if [ -n "$backup_display" ]; then
    say "Kết quả xóa: thành công $ok/${#DELETE_RELS[@]} mục, lỗi $fail. Bản sao lưu trước khi xóa: $backup_display"
  else
    say "Kết quả xóa: thành công $ok/${#DELETE_RELS[@]} mục, lỗi $fail (không sao lưu)."
  fi
  log_op "$label" "$(android_display "$target")" "batch $ok/${#DELETE_RELS[@]} ok, $fail fail" "$([ "$fail" -eq 0 ] && printf ok || printf fail)"
  [ "$fail" -eq 0 ]
}

cmd_rm() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target=""
  [ "${#POS[@]}" -ge 2 ] && [ -n "${POS[1]:-}" ] || { err "Cách dùng: adata rm <thư-mục-Android> <đường-dẫn-1> [đường-dẫn-2 ...] [--yes] [--no-backup] [--to <thư-mục-con-của-Download>]"; return 1; }
  target="$(parse_target_arg "$target_in")" || return 1
  ensure_backend "$target" || return 1
  prepare_delete_rels "$target" "${POS[@]:1}" || return 1
  execute_delete_rels "$target" "rm"
}

cmd_rm_apk() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-}" target="" subdir_in="${POS[1]:-}" subdir=""
  [ "${#POS[@]}" -ge 1 ] && [ "${#POS[@]}" -le 2 ] || { err "Cách dùng: adata rm-apk <thư-mục-Android> [thư-mục-con] [--recursive] [--select 1,3,5-7 | --all] [--dry-run] [--yes] [--no-backup] [--to <thư-mục-con-của-Download>]"; return 1; }
  if [ "$OPT_ALL" = "1" ] && [ -n "$OPT_SELECT" ]; then
    err "Chỉ chọn một trong hai: --all hoặc --select <danh-sách-số>."
    return 1
  fi
  target="$(parse_target_arg "$target_in")" || return 1
  subdir="$(normalize_rel "$subdir_in")" || { err "Thư mục con quét APK không hợp lệ: '$subdir_in' (không dùng ..)."; return 1; }
  if [ "$OPT_RECURSIVE" = "1" ] && protected_android_path "$(join_rel "$target" "$subdir")"; then
    err "Không quét đệ quy xóa APK từ thư mục hệ thống $(android_display "$target" "$subdir") vì phạm vi quá rộng. Hãy chọn thư mục cụ thể như data/<package>, obb/<package>, media/<package> hoặc một thư mục con chứa APK."
    return 1
  fi
  ensure_backend "$target" || return 1
  if ! remote_exists "$target" "$subdir"; then
    err "Không tồn tại thư mục quét APK: $(android_display "$target" "$subdir")"
    return 1
  fi
  if ! remote_is_dir "$target" "$subdir"; then
    err "Đường dẫn quét APK không phải thư mục: $(android_display "$target" "$subdir"). Hãy truyền thư mục chứa các file .apk."
    return 1
  fi

  local maxdepth=1 scope_label="chỉ cấp thư mục này"
  if [ "$OPT_RECURSIVE" = "1" ]; then maxdepth=32; scope_label="đệ quy thư mục con (tối đa 32 cấp)"; fi
  say "Quét file .apk trong $(android_display "$target" "$subdir") ($scope_label, backend: $(backend_label)) ..."
  local listing="" type="" r=""
  local -a apk_rels=() sorted_rels=() apk_sizes=()
  listing="$(remote_find_all "$target" "$subdir" "$maxdepth")"
  while IFS="$(printf '\t')" read -r type r; do
    [ "$type" = "f" ] || continue
    [ -n "$r" ] || continue
    is_apk_path "$r" && apk_rels+=("$r")
  done <<EOF
$listing
EOF
  if [ "${#apk_rels[@]}" -eq 0 ]; then
    say "Không tìm thấy file .apk nào trong phạm vi đã chọn. Chưa xóa file nào."
    if [ "$OPT_RECURSIVE" != "1" ]; then say "Gợi ý: thêm --recursive nếu APK nằm trong thư mục con."; fi
    return 0
  fi
  if [ "${#apk_rels[@]}" -gt 1000 ]; then
    err "Tìm thấy ${#apk_rels[@]} file .apk, vượt giới hạn an toàn 1000 file cho một lần quét/xóa. Hãy thu hẹp thư mục con hoặc bỏ --recursive; chưa xóa file nào."
    return 1
  fi
  while IFS= read -r r; do [ -n "$r" ] && sorted_rels+=("$r"); done <<EOF
$(printf '%s\n' "${apk_rels[@]}" | LC_ALL=C sort)
EOF
  apk_rels=("${sorted_rels[@]}")

  local total_bytes=0 unknown_sizes=0 i=0 sz=""
  say "Tìm thấy ${#apk_rels[@]} file .apk:"
  while [ "$i" -lt "${#apk_rels[@]}" ]; do
    sz="$(remote_size "$target" "${apk_rels[$i]}")"
    case "$sz" in ''|*[!0-9]*) sz=""; unknown_sizes=$((unknown_sizes+1)) ;; *) total_bytes=$((total_bytes+sz)) ;; esac
    apk_sizes+=("$sz")
    if [ -n "$sz" ]; then
      printf '  %3d. %s (%s, %s byte)\n' "$((i+1))" "${apk_rels[$i]}" "$(human_size "$sz")" "$sz"
    else
      printf '  %3d. %s (không rõ dung lượng)\n' "$((i+1))" "${apk_rels[$i]}"
    fi
    i=$((i+1))
  done
  say "Tổng dung lượng đã biết của ${#apk_rels[@]} file .apk: $(human_size "$total_bytes") ($total_bytes byte)."
  [ "$unknown_sizes" -gt 0 ] && warn "$unknown_sizes file không đọc được dung lượng; tổng trên chưa gồm các file đó."

  if [ "$OPT_DRY_RUN" = "1" ] && [ "$OPT_ALL" != "1" ] && [ -z "$OPT_SELECT" ]; then
    say "Chế độ --dry-run: chỉ liệt kê, chưa xóa file nào."
    return 0
  fi

  local -a chosen_idx=() selected_rels=()
  local spec="" selected_text="" idx="" already=0 existing_idx=""
  if [ "$OPT_ALL" = "1" ]; then
    i=1
    while [ "$i" -le "${#apk_rels[@]}" ]; do chosen_idx+=("$i"); i=$((i+1)); done
  else
    spec="$OPT_SELECT"
    if [ -z "$spec" ]; then
      if [ "$ASSUME_YES" = "1" ]; then
        err "Khi dùng --yes phải chỉ rõ --all hoặc --select 1,3,5-7 để tránh xóa toàn bộ ngoài ý muốn. Chưa xóa file nào."
        return 1
      fi
      prompt_line "Chọn APK cần xóa (ví dụ 1,3,5-7; a = tất cả; 0 = hủy)" spec "0"
      case "$spec" in
        ''|0) say "Đã hủy xóa APK. Chưa xóa file nào."; return 0 ;;
        a|A|all|ALL)
          i=1
          while [ "$i" -le "${#apk_rels[@]}" ]; do chosen_idx+=("$i"); i=$((i+1)); done
          spec="" ;;
      esac
    fi
    if [ -n "$spec" ]; then
      spec="$(printf '%s' "$spec" | tr -d '[:space:]')"
      selected_text="$(parse_selection "$spec" "${#apk_rels[@]}")" || { err "Danh sách chọn không hợp lệ: '$spec'. Dùng dạng 1,3,5-7 trong phạm vi 1-${#apk_rels[@]}; chưa xóa file nào."; return 1; }
      while IFS= read -r idx; do
        [ -n "$idx" ] || continue
        already=0
        for existing_idx in "${chosen_idx[@]}"; do [ "$existing_idx" = "$idx" ] && already=1; done
        [ "$already" = "1" ] || chosen_idx+=("$idx")
      done <<EOF
$selected_text
EOF
    fi
  fi
  [ "${#chosen_idx[@]}" -gt 0 ] || { err "Chưa chọn file .apk nào hợp lệ; chưa xóa file nào."; return 1; }
  for idx in "${chosen_idx[@]}"; do selected_rels+=("${apk_rels[$((idx-1))]}"); done

  if [ "$OPT_DRY_RUN" = "1" ]; then
    say "Chế độ --dry-run: sẽ chọn ${#selected_rels[@]} file .apk sau đây, nhưng chưa xóa file nào:"
    for r in "${selected_rels[@]}"; do say "  - $r"; done
    return 0
  fi

  prepare_delete_rels "$target" "${selected_rels[@]}" || return 1
  execute_delete_rels "$target" "rm-apk"
}


# --- Quét toàn bộ những nơi có chứa APK ---
# Phạm vi: /sdcard (Download, Documents, DCIM, Android/...), Android/data|obb|media
# qua ADB nếu kết nối, thư mục Termux $HOME, volume thẻ nhớ ngoài trong /storage,
# và APK của app đã cài qua pm list packages -f (chỉ liệt kê, không xóa).
SCAN_PATHS=(); SCAN_DISPLAY=(); SCAN_BACKUP_RELS=(); SCAN_BACKENDS=(); SCAN_SOURCES=(); SCAN_SIZES=()
SCAN_SCANNED_SOURCES=(); SCAN_INACCESSIBLE=(); SCAN_SKIPPED_BACKUPS=0; SCAN_TRUNCATED=0
SCAN_MAX_DEPTH=32; SCAN_REPORT_EXPORTED=""
INSTALLED_PATHS=(); INSTALLED_PACKAGES=()
declare -A SCAN_SEEN=()

is_apk_bundle_path() {
  case "$1" in *.[aA][pP][kK][sS]|*.[xX][aA][pP][kK]|*.[aA][pP][kK][mM]) return 0 ;; *) return 1 ;; esac
}

is_scan_apk_path() {
  is_apk_path "$1" && return 0
  [ "$OPT_BUNDLES" = "1" ] && is_apk_bundle_path "$1"
}

SCAN_LABEL_DISPLAY=""; SCAN_LABEL_BACKUP=""
scan_path_labels() { # đường dẫn tuyệt đối -> SCAN_LABEL_DISPLAY + SCAN_LABEL_BACKUP
  local path="$1" rel_home=""
  case "$path" in
    "$SDCARD_ROOT"/*)
      SCAN_LABEL_DISPLAY="${path#"$SDCARD_ROOT"/}"
      SCAN_LABEL_BACKUP="$SCAN_LABEL_DISPLAY" ;;
    "$HOME"/*)
      rel_home="${path#"$HOME"/}"
      SCAN_LABEL_DISPLAY="~/$rel_home"
      SCAN_LABEL_BACKUP="TermuxHome/$rel_home" ;;
    "$STORAGE_ROOT"/*)
      SCAN_LABEL_DISPLAY="storage/${path#"$STORAGE_ROOT"/}"
      SCAN_LABEL_BACKUP="Storage/${path#"$STORAGE_ROOT"/}" ;;
    /*)
      SCAN_LABEL_DISPLAY="$path"
      SCAN_LABEL_BACKUP="${path#/}" ;;
    *)
      SCAN_LABEL_DISPLAY="$path"
      SCAN_LABEL_BACKUP="$path" ;;
  esac
}

scan_add_entry() { # path backend source
  local path="$1" backend="$2" source="$3" sz=""
  [ -n "$path" ] || return 0
  is_scan_apk_path "$path" || return 0
  # Không liệt kê lại bản sao lưu deleted-* của chính adata trong Download,
  # tránh xóa nhầm bản sao lưu khi chọn tất cả.
  case "$path" in
    "$DOWNLOAD_ROOT"/*/deleted-*/*|"$SDCARD_ROOT"/Download/*/deleted-*/*|"$SDCARD_ROOT"/Download/deleted-*/*)
      SCAN_SKIPPED_BACKUPS=$((SCAN_SKIPPED_BACKUPS+1)); return 0 ;;
  esac
  if [ -n "${SCAN_SEEN[$path]:-}" ]; then return 0; fi
  if [ "${#SCAN_PATHS[@]}" -ge 5000 ]; then SCAN_TRUNCATED=1; return 0; fi
  SCAN_SEEN["$path"]=1
  if [ "$backend" = "adb" ]; then
    sz="$("$ADB_BIN" shell "stat -c %s $(shq "$path")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
  else
    sz="$(stat -c %s "$path" 2>/dev/null || wc -c < "$path" 2>/dev/null | awk '{print $1}')"
  fi
  case "$sz" in ''|*[!0-9]*) sz="" ;; esac
  scan_path_labels "$path"
  SCAN_PATHS+=("$path"); SCAN_DISPLAY+=("$SCAN_LABEL_DISPLAY"); SCAN_BACKUP_RELS+=("$SCAN_LABEL_BACKUP")
  SCAN_BACKENDS+=("$backend"); SCAN_SOURCES+=("$source"); SCAN_SIZES+=("$sz")
}

scan_note_errors() { # source error_file
  local source="$1" err_file="$2" n=0
  [ -s "$err_file" ] || return 0
  n="$(wc -l < "$err_file" 2>/dev/null | awk '{print $1}')"
  case "$n" in ''|*[!0-9]*) n=1 ;; esac
  [ "$n" -gt 0 ] && SCAN_INACCESSIBLE+=("$source: $n dòng lỗi khi quét (một số thư mục con có thể bị Android chặn đọc)")
}

scan_collect_direct() { # root source prune_mode(sdcard|android|home|none)
  local root="$1" source="$2" prune_mode="${3:-none}"
  if [ ! -d "$root" ]; then
    SCAN_INACCESSIBLE+=("$source: không tồn tại hoặc không phải thư mục ($root)")
    return 0
  fi
  if ! ls "$root" >/dev/null 2>&1; then
    SCAN_INACCESSIBLE+=("$source: tồn tại nhưng Termux không đọc trực tiếp được ($root)")
    return 0
  fi
  SCAN_SCANNED_SOURCES+=("$source (trực tiếp: $root)")
  ensure_dirs || true
  local out_file="$CACHE_DIR/apk-scan-out.$$" err_file="$CACHE_DIR/apk-scan-err.$$" path=""
  local -a find_args=("$root" -maxdepth "$SCAN_MAX_DEPTH")
  case "$prune_mode" in
    sdcard|android)
      find_args+=( \( -path "$ANDROID_ROOT/data" -o -path "$ANDROID_ROOT/obb" -o -path "$ANDROID_ROOT/media" \) -prune -o ) ;;
    home)
      find_args+=( \( -path "$CACHE_DIR" -o -path "$HOME/storage" \) -prune -o ) ;;
  esac
  if [ "$OPT_BUNDLES" = "1" ]; then
    find_args+=( -type f \( -iname '*.apk' -o -iname '*.apks' -o -iname '*.xapk' -o -iname '*.apkm' \) -print )
  else
    find_args+=( -type f -iname '*.apk' -print )
  fi
  find "${find_args[@]}" > "$out_file" 2> "$err_file" || true
  while IFS= read -r path; do [ -n "$path" ] && scan_add_entry "$path" "direct" "$source"; done < "$out_file"
  scan_note_errors "$source" "$err_file"
  rm -f "$out_file" "$err_file"
}

scan_collect_adb() { # root source
  local root="$1" source="$2" out="" path="" pattern=""
  if ! "$ADB_BIN" shell "test -d $(shq "$root")" >/dev/null 2>&1; then
    SCAN_INACCESSIBLE+=("$source: qua ADB không thấy thư mục ($root)")
    return 0
  fi
  SCAN_SCANNED_SOURCES+=("$source (ADB không dây: $root)")
  if [ "$OPT_BUNDLES" = "1" ]; then
    pattern="\( -iname '*.apk' -o -iname '*.apks' -o -iname '*.xapk' -o -iname '*.apkm' \)"
  else
    pattern="-iname '*.apk'"
  fi
  out="$("$ADB_BIN" shell "find $(shq "$root") -maxdepth $SCAN_MAX_DEPTH -type f $pattern -print" 2>/dev/null | tr -d '\r')"
  while IFS= read -r path; do
    case "$path" in "$root"/*) scan_add_entry "$path" "adb" "$source" ;; esac
  done <<EOF
$out
EOF
}

scan_collect_installed() {
  INSTALLED_PATHS=(); INSTALLED_PACKAGES=()
  adb_connected || return 0
  local out="" line="" rest="" pkg="" path=""
  out="$("$ADB_BIN" shell "pm list packages -f" 2>/dev/null | tr -d '\r')"
  while IFS= read -r line; do
    case "$line" in package:*) ;; *) continue ;; esac
    rest="${line#package:}"
    pkg="${rest##*=}"; path="${rest%=*}"
    [ -n "$path" ] && [ -n "$pkg" ] || continue
    INSTALLED_PATHS+=("$path"); INSTALLED_PACKAGES+=("$pkg")
  done <<EOF
$out
EOF
}

scan_sort_entries() {
  [ "${#SCAN_PATHS[@]}" -gt 1 ] || return 0
  local -a order=() paths=() displays=() backups=() backends=() sources=() sizes=()
  local line="" idx=""
  while IFS="$(printf '\t')" read -r line idx; do [ -n "$idx" ] && order+=("$idx"); done <<EOF
$(i=0; while [ "$i" -lt "${#SCAN_DISPLAY[@]}" ]; do printf '%s\t%s\n' "${SCAN_DISPLAY[$i]}" "$i"; i=$((i+1)); done | LC_ALL=C sort)
EOF
  for idx in "${order[@]}"; do
    paths+=("${SCAN_PATHS[$idx]}"); displays+=("${SCAN_DISPLAY[$idx]}"); backups+=("${SCAN_BACKUP_RELS[$idx]}")
    backends+=("${SCAN_BACKENDS[$idx]}"); sources+=("${SCAN_SOURCES[$idx]}"); sizes+=("${SCAN_SIZES[$idx]}")
  done
  SCAN_PATHS=("${paths[@]}"); SCAN_DISPLAY=("${displays[@]}"); SCAN_BACKUP_RELS=("${backups[@]}")
  SCAN_BACKENDS=("${backends[@]}"); SCAN_SOURCES=("${sources[@]}"); SCAN_SIZES=("${sizes[@]}")
}

scan_write_report() { # report_file
  local report_file="$1" i=0 dir="" total=0 unknown=0
  local -A group_count=() group_bytes=() installed_group=()
  while [ "$i" -lt "${#SCAN_DISPLAY[@]}" ]; do
    dir="$(dirname "${SCAN_DISPLAY[$i]}")"
    group_count["$dir"]=$(( ${group_count[$dir]:-0} + 1 ))
    if [ -n "${SCAN_SIZES[$i]}" ]; then
      group_bytes["$dir"]=$(( ${group_bytes[$dir]:-0} + SCAN_SIZES[$i] ))
      total=$((total+SCAN_SIZES[$i]))
    else
      unknown=$((unknown+1))
    fi
    i=$((i+1))
  done
  i=0
  while [ "$i" -lt "${#INSTALLED_PATHS[@]}" ]; do
    case "${INSTALLED_PATHS[$i]}" in
      /data/app/*) dir="/data/app (app người dùng đã cài)" ;;
      /system/priv-app/*) dir="/system/priv-app (app hệ thống đặc quyền)" ;;
      /system/app/*) dir="/system/app (app hệ thống)" ;;
      /product/priv-app/*) dir="/product/priv-app (app sản phẩm đặc quyền)" ;;
      /product/app/*) dir="/product/app (app sản phẩm)" ;;
      /vendor/app/*) dir="/vendor/app (app nhà cung cấp)" ;;
      *) dir="$(dirname "${INSTALLED_PATHS[$i]}")" ;;
    esac
    installed_group["$dir"]=$(( ${installed_group[$dir]:-0} + 1 ))
    i=$((i+1))
  done
  {
    say "=== adata $APP_VERSION - Quét toàn bộ nơi chứa APK ==="
    say "Thời gian: $(now_iso)"
    if [ "$OPT_BUNDLES" = "1" ]; then say "Loại file: .apk, .apks, .xapk, .apkm"; else say "Loại file: .apk (thêm --bundles để gồm .apks/.xapk/.apkm)"; fi
    say "Độ sâu quét tối đa: $SCAN_MAX_DEPTH cấp"
    say ""
    say "Đã quét:"
    if [ "${#SCAN_SCANNED_SOURCES[@]}" -eq 0 ]; then say "  (không quét được nguồn nào)"; fi
    for dir in "${SCAN_SCANNED_SOURCES[@]}"; do say "  - $dir"; done
    if [ "${#SCAN_INACCESSIBLE[@]}" -gt 0 ]; then
      say "Chưa quét được / quét chưa đầy đủ:"
      for dir in "${SCAN_INACCESSIBLE[@]}"; do say "  - $dir"; done
    fi
    [ "$SCAN_SKIPPED_BACKUPS" -gt 0 ] && say "Đã bỏ qua $SCAN_SKIPPED_BACKUPS file trong thư mục sao lưu deleted-* của adata."
    [ "$SCAN_TRUNCATED" = "1" ] && say "CẢNH BÁO: đã chạm giới hạn 5000 file cho một lần quét, danh sách dưới đây chưa đầy đủ. Hãy xóa/xuất bớt rồi quét lại."
    say ""
    say "Tìm thấy ${#SCAN_PATHS[@]} file trong ${#group_count[@]} thư mục; tổng dung lượng đã biết $(human_size "$total") ($total byte)."
    [ "$unknown" -gt 0 ] && say "Có $unknown file không đọc được dung lượng; tổng trên chưa gồm các file đó."
    local current_dir=""
    i=0
    while [ "$i" -lt "${#SCAN_DISPLAY[@]}" ]; do
      dir="$(dirname "${SCAN_DISPLAY[$i]}")"
      if [ "$dir" != "$current_dir" ]; then
        current_dir="$dir"
        say ""
        say "[$dir] ${group_count[$dir]} file, $(human_size "${group_bytes[$dir]:-0}") (${group_bytes[$dir]:-0} byte)"
      fi
      if [ -n "${SCAN_SIZES[$i]}" ]; then
        printf '  %4d. %s (%s, %s byte) [%s]\n' "$((i+1))" "${SCAN_DISPLAY[$i]}" "$(human_size "${SCAN_SIZES[$i]}")" "${SCAN_SIZES[$i]}" "$([ "${SCAN_BACKENDS[$i]}" = "adb" ] && printf 'ADB' || printf 'Trực tiếp')"
      else
        printf '  %4d. %s (không rõ dung lượng) [%s]\n' "$((i+1))" "${SCAN_DISPLAY[$i]}" "$([ "${SCAN_BACKENDS[$i]}" = "adb" ] && printf 'ADB' || printf 'Trực tiếp')"
      fi
      i=$((i+1))
    done
    say ""
    if [ "${#INSTALLED_PATHS[@]}" -gt 0 ]; then
      say "APK của app đã cài qua ADB: ${#INSTALLED_PATHS[@]} package (chỉ liệt kê nơi chứa, không xóa bằng scan-apk)."
      for dir in "${!installed_group[@]}"; do say "  - $dir: ${installed_group[$dir]} package"; done
      if [ "$OPT_SHOW_INSTALLED" = "1" ]; then
        say "Danh sách app đã cài:"
        i=0
        while [ "$i" -lt "${#INSTALLED_PATHS[@]}" ]; do
          say "  - ${INSTALLED_PACKAGES[$i]}: ${INSTALLED_PATHS[$i]}"
          i=$((i+1))
        done
      else
        say "Thêm --show-installed để liệt kê từng package/đường dẫn app đã cài trên màn hình; báo cáo xuất ra luôn có danh sách đầy đủ ở cuối file."
      fi
    else
      say "APK của app đã cài: chưa liệt kê được (cần ADB không dây đã kết nối để chạy pm list packages -f)."
    fi
  } > "$report_file"
  # Báo cáo xuất ra luôn kèm danh sách app đã cài đầy đủ, kể cả khi màn hình chỉ hiện tổng hợp.
  if [ "${#INSTALLED_PATHS[@]}" -gt 0 ] && [ "$OPT_SHOW_INSTALLED" != "1" ]; then
    {
      say ""
      say "Danh sách đầy đủ APK của app đã cài:"
      i=0
      while [ "$i" -lt "${#INSTALLED_PATHS[@]}" ]; do
        say "  - ${INSTALLED_PACKAGES[$i]}: ${INSTALLED_PATHS[$i]}"
        i=$((i+1))
      done
    } >> "$report_file"
  fi
}

scan_backup_one() { # index dest_file
  local idx="$1" dest="$2" path="${SCAN_PATHS[$1]}" backend="${SCAN_BACKENDS[$1]}"
  local part="" final_dest="$dest" local_size="" source_size="${SCAN_SIZES[$1]}" rh="" lh="" n=1
  mkdir -p "$(dirname "$final_dest")" || { err "Không tạo được thư mục sao lưu: $(dirname "$final_dest")"; return 1; }
  while [ -e "$final_dest" ]; do
    final_dest="${dest%.*}-$(now_stamp)-$n.${dest##*.}"; n=$((n+1))
  done
  part="${final_dest}.part"; rm -f "$part"
  if [ "$backend" = "adb" ]; then
    if ! "$ADB_BIN" pull "$path" "$part" >/dev/null 2>&1; then
      rm -f "$part"; err "Sao lưu qua ADB thất bại: ${SCAN_DISPLAY[$idx]}"; return 1
    fi
    source_size="$("$ADB_BIN" shell "stat -c %s $(shq "$path")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
    rh="$("$ADB_BIN" shell "sha256sum $(shq "$path")" 2>/dev/null | tr -d '\r' | awk '{print $1}' | head -n 1)"
  else
    if ! cp "$path" "$part" 2>/dev/null; then
      rm -f "$part"; err "Sao lưu trực tiếp thất bại: ${SCAN_DISPLAY[$idx]}"; return 1
    fi
    source_size="$(stat -c %s "$path" 2>/dev/null || wc -c < "$path" 2>/dev/null | awk '{print $1}')"
    rh="$(local_sha256 "$path")"
  fi
  local_size="$(stat -c %s "$part" 2>/dev/null || wc -c < "$part" 2>/dev/null | awk '{print $1}')"
  case "$source_size" in ''|*[!0-9]*) ;; *)
    if [ "$local_size" != "$source_size" ]; then
      rm -f "$part"; err "Dung lượng sao lưu không khớp: ${SCAN_DISPLAY[$idx]} (nguồn $source_size byte, sao lưu $local_size byte)."; return 1
    fi ;;
  esac
  if [ "$USE_SHA256" = "1" ]; then
    lh="$(local_sha256 "$part")"
    if [ -n "$rh" ] && [ -n "$lh" ] && [ "$rh" != "$lh" ]; then
      rm -f "$part"; err "SHA-256 sao lưu không khớp: ${SCAN_DISPLAY[$idx]}"; return 1
    fi
  fi
  mv "$part" "$final_dest" || { err "Không hoàn tất được file sao lưu: $final_dest"; return 1; }
  say "Đã sao lưu: ${SCAN_DISPLAY[$idx]} -> $final_dest ($(human_size "${local_size:-0}"))"
  return 0
}

scan_delete_selected() { # index...
  local -a selected=("$@")
  [ "${#selected[@]}" -gt 0 ] || { err "Chưa chọn file APK nào để xóa."; return 1; }
  if [ "${#selected[@]}" -gt 1000 ]; then
    err "Đã chọn ${#selected[@]} file, vượt giới hạn xóa 1000 file một lần. Hãy chọn một phần bằng --select; chưa xóa file nào."
    return 1
  fi
  local idx="" total=0
  say "Sắp xóa ${#selected[@]} file APK từ danh sách quét toàn bộ:"
  for idx in "${selected[@]}"; do
    say "  - ${SCAN_DISPLAY[$idx]} ($(human_size "${SCAN_SIZES[$idx]:-0}"))"
    [ -n "${SCAN_SIZES[$idx]}" ] && total=$((total+SCAN_SIZES[$idx]))
  done
  say "Tổng dung lượng đã biết: $(human_size "$total") ($total byte)."
  if [ "$ASSUME_YES" != "1" ]; then
    local ans=""
    printf 'Gõ XOA để xác nhận xóa %s file trên: ' "${#selected[@]}"
    IFS= read -r ans || ans=""
    [ "$ans" = "XOA" ] || { err "Xác nhận không khớp, đã hủy xóa. Chưa xóa file nào."; return 1; }
  fi
  local backup_display=""
  if [ "$OPT_NO_BACKUP" = "1" ]; then
    warn "Xóa ${#selected[@]} file APK không sao lưu theo lựa chọn của bạn."
  else
    local to_input="$OPT_TO"
    if [ -z "$to_input" ]; then
      to_input="$(custom_folder_for trash "$CURRENT_TARGET")/deleted-$(now_stamp)"; to_input="${to_input#/}"
      local suffix=1 base_input="$to_input"
      while [ -e "$DOWNLOAD_ROOT/$to_input" ]; do to_input="$base_input-$suffix"; suffix=$((suffix+1)); done
    fi
    local saved_yes="$ASSUME_YES"; ASSUME_YES=1
    resolve_download_dir "$to_input" 1 || { ASSUME_YES="$saved_yes"; return 1; }
    ASSUME_YES="$saved_yes"
    backup_display="$(download_display "$DL_REL")"
    say "Sao lưu ${#selected[@]} file trước khi xóa vào $backup_display ..."
    for idx in "${selected[@]}"; do
      if ! scan_backup_one "$idx" "$DL_ABS/${SCAN_BACKUP_RELS[$idx]}"; then
        err "Sao lưu trước khi xóa có lỗi, dừng lại và chưa xóa file nào. Bản sao lưu dở dang (nếu có) ở $backup_display"
        log_op "scan-apk" "toàn bộ bộ nhớ" "${#selected[@]} file; lỗi sao lưu ${SCAN_DISPLAY[$idx]}" "fail"
        return 1
      fi
    done
    say "Sao lưu trước khi xóa đã xong: $backup_display"
  fi
  local ok=0 fail=0 path="" backend=""
  for idx in "${selected[@]}"; do
    path="${SCAN_PATHS[$idx]}"; backend="${SCAN_BACKENDS[$idx]}"
    if [ "$backend" = "adb" ]; then
      "$ADB_BIN" shell "rm -f $(shq "$path")" >/dev/null 2>&1
      if "$ADB_BIN" shell "test ! -e $(shq "$path")" >/dev/null 2>&1; then
        say "Đã xóa: ${SCAN_DISPLAY[$idx]}"; ok=$((ok+1)); log_op "scan-apk" "toàn bộ bộ nhớ" "${SCAN_DISPLAY[$idx]}" "ok"
      else
        err "Xóa thất bại: ${SCAN_DISPLAY[$idx]}"; fail=$((fail+1)); log_op "scan-apk" "toàn bộ bộ nhớ" "${SCAN_DISPLAY[$idx]}" "fail"
      fi
    else
      rm -f "$path" 2>/dev/null
      if [ ! -e "$path" ]; then
        say "Đã xóa: ${SCAN_DISPLAY[$idx]}"; ok=$((ok+1)); log_op "scan-apk" "toàn bộ bộ nhớ" "${SCAN_DISPLAY[$idx]}" "ok"
      else
        err "Xóa thất bại: ${SCAN_DISPLAY[$idx]}"; fail=$((fail+1)); log_op "scan-apk" "toàn bộ bộ nhớ" "${SCAN_DISPLAY[$idx]}" "fail"
      fi
    fi
  done
  if [ -n "$backup_display" ]; then
    say "Kết quả xóa từ danh sách quét: thành công $ok/${#selected[@]} file, lỗi $fail. Bản sao lưu: $backup_display"
  else
    say "Kết quả xóa từ danh sách quét: thành công $ok/${#selected[@]} file, lỗi $fail (không sao lưu)."
  fi
  if [ -n "$SCAN_REPORT_EXPORTED" ] && [ -f "$SCAN_REPORT_EXPORTED" ]; then
    printf '\nKết quả xóa sau khi quét: thành công %s/%s file, lỗi %s. Sao lưu: %s\n' "$ok" "${#selected[@]}" "$fail" "${backup_display:-không sao lưu}" >> "$SCAN_REPORT_EXPORTED" 2>/dev/null || true
  fi
  [ "$fail" -eq 0 ]
}

cmd_scan_apk() {
  parse_opts "$@" || return 1
  [ "${#POS[@]}" -eq 0 ] || { err "Cách dùng: adata scan-apk [--bundles] [--max-depth <1-64>] [--show-installed] [--export-to <thư-mục-con-của-Download>|--no-export] [--delete [--select 1,3,5-7|--all] [--yes] [--no-backup] [--to <thư-mục-con-sao-lưu>]]"; return 1; }
  if [ "$OPT_ALL" = "1" ] && [ -n "$OPT_SELECT" ]; then err "Chỉ chọn một trong hai: --all hoặc --select <danh-sách-số>."; return 1; fi
  if [ "$OPT_ALL" = "1" ] && [ "$OPT_DELETE" != "1" ]; then err "--all chỉ dùng cùng --delete; lệnh scan-apk mặc định đã quét toàn bộ nơi đọc được."; return 1; fi
  [ -n "$OPT_SELECT" ] && OPT_DELETE=1
  SCAN_MAX_DEPTH="${OPT_MAX_DEPTH:-32}"
  case "$SCAN_MAX_DEPTH" in ''|*[!0-9]*) err "--max-depth phải là số nguyên 1-64."; return 1 ;; esac
  if [ "$SCAN_MAX_DEPTH" -lt 1 ] || [ "$SCAN_MAX_DEPTH" -gt 64 ]; then err "--max-depth phải trong khoảng 1-64."; return 1; fi

  SCAN_PATHS=(); SCAN_DISPLAY=(); SCAN_BACKUP_RELS=(); SCAN_BACKENDS=(); SCAN_SOURCES=(); SCAN_SIZES=()
  SCAN_SCANNED_SOURCES=(); SCAN_INACCESSIBLE=(); SCAN_SKIPPED_BACKUPS=0; SCAN_TRUNCATED=0; SCAN_REPORT_EXPORTED=""
  SCAN_SEEN=(); INSTALLED_PATHS=(); INSTALLED_PACKAGES=()
  ensure_dirs || true

  local adb_ready=0
  if [ "$BACKEND_MODE" != "direct" ] && adb_available; then
    adb_connected || cmd_adb_connect >/dev/null 2>&1 || true
    adb_connected && adb_ready=1
  fi

  say "Đang quét toàn bộ nơi chứa APK (tối đa $SCAN_MAX_DEPTH cấp, tối đa 5000 file một lần)..."
  scan_collect_direct "$SDCARD_ROOT" "Bộ nhớ dùng chung /sdcard" "sdcard"
  case "$ANDROID_ROOT" in
    "$SDCARD_ROOT"|"$SDCARD_ROOT"/*) ;;
    *) scan_collect_direct "$ANDROID_ROOT" "Thư mục Android tùy chỉnh" "android" ;;
  esac
  if [ "$adb_ready" = "1" ]; then
    scan_collect_adb "$ANDROID_ROOT/data" "Android/data"
    scan_collect_adb "$ANDROID_ROOT/obb" "Android/obb"
    scan_collect_adb "$ANDROID_ROOT/media" "Android/media"
  else
    SCAN_INACCESSIBLE+=("Android/data: chưa quét được vì ADB không dây chưa kết nối và Android chặn Termux đọc trực tiếp; chạy mục 3/4 rồi quét lại")
    SCAN_INACCESSIBLE+=("Android/obb: chưa quét được vì ADB không dây chưa kết nối và Android chặn Termux đọc trực tiếp; chạy mục 3/4 rồi quét lại")
    scan_collect_direct "$ANDROID_ROOT/media" "Android/media" "none"
  fi
  case "$HOME" in
    "$SDCARD_ROOT"|"$SDCARD_ROOT"/*) ;;
    *) scan_collect_direct "$HOME" "Thư mục Termux" "home" ;;
  esac
  if [ -d "$STORAGE_ROOT" ]; then
    local vol="" vol_name=""
    for vol in "$STORAGE_ROOT"/*; do
      [ -d "$vol" ] || continue
      vol_name="$(basename "$vol")"
      case "$vol_name" in emulated|self) continue ;; esac
      if ls "$vol" >/dev/null 2>&1; then
        scan_collect_direct "$vol" "Thẻ nhớ/volume $vol_name" "none"
      elif [ "$adb_ready" = "1" ]; then
        scan_collect_adb "$vol" "Thẻ nhớ/volume $vol_name"
      else
        SCAN_INACCESSIBLE+=("Thẻ nhớ/volume $vol_name: Termux không đọc trực tiếp được và ADB chưa kết nối ($vol)")
      fi
    done
  fi
  scan_collect_installed
  scan_sort_entries

  local report_tmp="$CACHE_DIR/apk-scan-report-$$.txt"
  scan_write_report "$report_tmp"
  cat "$report_tmp"
  if [ "$OPT_NO_EXPORT" != "1" ]; then
    local export_input="${OPT_EXPORT_TO:-Android/logs}"
    local saved_yes="$ASSUME_YES"; ASSUME_YES=1
    if resolve_download_dir "$export_input" 1; then
      local report_name="apk-scan-$(now_stamp).txt" suffix=1
      while [ -e "$DL_ABS/$report_name" ]; do report_name="apk-scan-$(now_stamp)-$suffix.txt"; suffix=$((suffix+1)); done
      if cp "$report_tmp" "$DL_ABS/$report_name" 2>/dev/null; then
        SCAN_REPORT_EXPORTED="$DL_ABS/$report_name"
        say "Báo cáo quét đã xuất: $(download_display "${DL_REL:+$DL_REL/}$report_name")"
      else
        warn "Không xuất được báo cáo quét vào $(download_display "$DL_REL")."
      fi
    else
      warn "Không xuất được báo cáo quét; kết quả trên màn hình vẫn đầy đủ trong phạm vi đã quét."
    fi
    ASSUME_YES="$saved_yes"
  fi
  rm -f "$report_tmp"
  log_op "scan-apk" "toàn bộ bộ nhớ" "${#SCAN_PATHS[@]} file, ${#INSTALLED_PATHS[@]} app đã cài, ${#SCAN_INACCESSIBLE[@]} nguồn chưa đầy đủ" "ok"

  if [ "$OPT_DELETE" != "1" ]; then
    [ "${#SCAN_PATHS[@]}" -gt 0 ] && say "Muốn xóa từ danh sách này: chạy lại với --delete --select 1,3,5-7, hoặc vào menu 12 -> 4."
    return 0
  fi
  [ "${#SCAN_PATHS[@]}" -gt 0 ] || { say "Không có file APK nào trong danh sách quét để xóa."; return 0; }

  local -a chosen_idx=() selected_idx=()
  local spec="" selected_text="" idx="" already=0 existing_idx="" i=1
  if [ "$OPT_ALL" = "1" ]; then
    while [ "$i" -le "${#SCAN_PATHS[@]}" ]; do chosen_idx+=("$i"); i=$((i+1)); done
  else
    spec="$OPT_SELECT"
    if [ -z "$spec" ]; then
      if [ "$ASSUME_YES" = "1" ]; then
        err "Khi dùng --delete --yes phải chỉ rõ --all hoặc --select 1,3,5-7; chưa xóa file nào."
        return 1
      fi
      prompt_line "Chọn APK cần xóa từ danh sách quét (ví dụ 1,3,5-7; a = tất cả; 0 = không xóa)" spec "0"
      case "$spec" in
        ''|0) say "Đã quét xong, không xóa file nào."; return 0 ;;
        a|A|all|ALL)
          while [ "$i" -le "${#SCAN_PATHS[@]}" ]; do chosen_idx+=("$i"); i=$((i+1)); done
          spec="" ;;
      esac
    fi
    if [ -n "$spec" ]; then
      spec="$(printf '%s' "$spec" | tr -d '[:space:]')"
      selected_text="$(parse_selection "$spec" "${#SCAN_PATHS[@]}")" || { err "Danh sách chọn không hợp lệ: '$spec'. Dùng dạng 1,3,5-7 trong phạm vi 1-${#SCAN_PATHS[@]}; chưa xóa file nào."; return 1; }
      while IFS= read -r idx; do
        [ -n "$idx" ] || continue
        already=0
        for existing_idx in "${chosen_idx[@]}"; do [ "$existing_idx" = "$idx" ] && already=1; done
        [ "$already" = "1" ] || chosen_idx+=("$idx")
      done <<EOF
$selected_text
EOF
    fi
  fi
  [ "${#chosen_idx[@]}" -gt 0 ] || { err "Chưa chọn file APK nào hợp lệ; chưa xóa file nào."; return 1; }
  for idx in "${chosen_idx[@]}"; do selected_idx+=("$((idx-1))"); done
  if [ "$OPT_DRY_RUN" = "1" ]; then
    say "Chế độ --dry-run: sẽ chọn ${#selected_idx[@]} file sau đây, nhưng chưa xóa file nào:"
    for idx in "${selected_idx[@]}"; do say "  - ${SCAN_DISPLAY[$idx]}"; done
    return 0
  fi
  scan_delete_selected "${selected_idx[@]}"
}

# --- Trạng thái / chẩn đoán ---
cmd_status() {
  parse_opts "$@" || return 1
  local target_in="${POS[0]:-$(target_arg)}" target=""
  target="$(parse_target_arg "$target_in")" || return 1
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
  say "Thư mục làm việc: $(android_display "$target")"
  say "Đường dẫn thật: $(target_root "$target")"
  if [ -n "$(target_package "$target")" ]; then say "Package: $(target_package "$target")"; fi
  local dstate=""
  dstate="$(direct_target_state "$target")"
  case "$dstate" in
    ok) say "Truy cập trực tiếp: ĐỌC ĐƯỢC thư mục làm việc." ;;
    blocked) say "Truy cập trực tiếp: thư mục TỒN TẠI nhưng Android CHẶN Termux đọc (scoped storage từ Android 11)." ;;
    *) say "Truy cập trực tiếp: không đọc được (thư mục không tồn tại hoặc Android đang chặn quyền ở thư mục cha)." ;;
  esac
  if [ "$state" = "device" ]; then
    if adb_target_exists "$target"; then
      say "Qua ADB: THẤY thư mục làm việc, liệt kê thử được."
    else
      say "Qua ADB: KHÔNG thấy thư mục làm việc."
      target_missing_hint "$target"
    fi
  fi
  # Kết luận backend
  local saved_backend="$BACKEND"
  if ensure_backend "$target" 0 2>/dev/null; then
    if remote_is_dir "$target" ""; then
      say "Kết luận: dùng được backend $(backend_label)."
    else
      say "Kết luận: backend $(backend_label) sẵn sàng, nhưng thư mục làm việc chưa tồn tại; push/restore có thể tạo thư mục này nếu ghi được."
    fi
    BACKEND="$saved_backend"
    return 0
  fi
  BACKEND="$saved_backend"
  say "Kết luận: CHƯA truy cập được thư mục làm việc."
  say "Bước tiếp theo: mục 3 thiết lập ADB không dây trên điện thoại; nếu không được, mở app Files của hệ thống để copy thủ công. adata không tự vượt qua scoped storage được nếu không có ADB không dây."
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
adata $APP_VERSION - Làm việc với thư mục Android trong Termux
KHÔNG dùng Shizuku, không rish, không root, không máy tính.
Backend: trực tiếp nếu đọc thử thật được -> ADB không dây trên điện thoại -> báo lỗi + hướng dẫn Files thủ công.

Thư mục làm việc <thư-mục-Android> là bất kỳ thư mục nào trong /sdcard/Android:
  .                         chính thư mục Android
  data/com.example.app      Android/data/com.example.app
  obb/com.example.app       Android/obb/com.example.app
  media/com.example.app     Android/media/com.example.app
  ThuMucKhac/ThuMucCon      Android/ThuMucKhac/ThuMucCon
  Android/data/com.example.app hoặc /sdcard/Android/data/com.example.app cũng được.
  com.example.app           tương thích bản cũ, hiểu là data/com.example.app

Cách dùng:
  adata                      Mở menu tiếng Việt (mặc định ở thư mục Android)
  adata status [thư-mục-Android]
                             Chẩn đoán trạng thái và quyền truy cập
  adata adb-setup            Thiết lập ADB không dây (ghép nối + kết nối)
  adata adb-connect          Kết nối lại ADB không dây
  adata list [thư-mục-Android] [thư-mục-con]
  adata find <thư-mục-Android> <từ-khóa> [thư-mục-con]
  adata pull <thư-mục-Android> <đường-dẫn-trong-thư-mục> [--to <thư-mục-con-của-Download>]
  adata push <thư-mục-Android> <file-trong-Download> [thư-mục-con-đích] [--from <thư-mục-con-của-Download>]
  adata backup <thư-mục-Android> [--to <thư-mục-con-của-Download>] [--compress]
  adata restore <thư-mục-Android> [--from <thư-mục-con-của-Download>] [--backup <tên-backup>]
  adata watch <thư-mục-Android> [thư-mục-con] [--to <thư-mục-con-của-Download>] [--interval <giây>] [--once]
  adata mv <thư-mục-Android> <cũ> <mới>
  adata rm <thư-mục-Android> <đường-dẫn-1> [đường-dẫn-2 ...]
                             Xóa một hoặc nhiều file/thư mục trong một lần
  adata rm-apk <thư-mục-Android> [thư-mục-con] [--recursive]
               [--select 1,3,5-7 | --all] [--dry-run]
                             Quét và xóa nhiều file .apk trong một thư mục
  adata scan-apk [--bundles] [--show-installed]
                 [--delete [--select 1,3,5-7 | --all]]
                             Quét toàn bộ nơi chứa APK và xuất báo cáo
  adata update [--check] [--yes] [--force]
                             Kiểm tra/cập nhật bản mới từ GitHub (không hạ cấp)
  adata config [show]        Xem thiết lập thư mục tùy chỉnh
  adata config set <pull|push|backup|restore|watch|trash|log> <thư-mục-con>
  adata config reset [purpose]
  adata install              Cài lệnh adata vào ~/.local/bin
  adata --help | --version

Ví dụ:
  adata list .                         Liệt kê Android (data, obb, media, ...)
  adata list obb/com.example.app       Liệt kê Android/obb/com.example.app
  adata pull media/com.example.app anh.jpg --to Anh/2026
  adata push data/com.example.app save.dat files --from Game/Save
  adata backup obb/com.example.app --to MyBackups/2026
  adata rm data/com.example.app files/a.apk files/b.apk
  adata rm-apk data/com.example.app files --dry-run
  adata rm-apk data/com.example.app files --select 1,3,5-7
  adata rm-apk obb/com.example.app --recursive --all --yes
  adata scan-apk
  adata scan-apk --bundles --show-installed
  adata scan-apk --delete --select 1,3,5-7

Quét toàn bộ nơi chứa APK:
  scan-apk quét /sdcard (Download, Documents, DCIM, Android/...),
  Android/data|obb|media qua ADB nếu đã kết nối, thư mục Termux,
  thẻ nhớ/volume ngoài trong /storage và APK của app đã cài qua
  pm list packages -f. Kết quả gom theo thư mục, ghi rõ nguồn chưa
  quét được, xuất báo cáo vào Download/Android/logs/ và có thể chọn
  xóa nhiều file ngay từ danh sách. APK app đã cài chỉ liệt kê,
  không xóa. Tối đa 5000 file một lần quét, xóa tối đa 1000 file.

Xóa nhiều APK:
  Mặc định chỉ quét cấp thư mục đã chọn; thêm --recursive để quét thư mục con.
  Chỉ nhận file .apk (không gồm .apks/.xapk/.apkm), tối đa 1000 file một lần.
  Không quét đệ quy từ Android, Android/data, Android/obb hoặc Android/media.
  --dry-run chỉ liệt kê. Khi dùng --yes phải chỉ rõ --all hoặc --select.
  Trước khi xóa, toàn bộ file đã chọn được sao lưu vào một thư mục deleted-*
  trong Download và giữ nguyên cấu trúc đường dẫn, trừ khi dùng --no-backup.

Thư mục con của Download:
  --to/--from nhận đường dẫn tương đối so với Download, nhiều cấp được:
    adata pull data/com.example.app files/save.dat --to Game/Save/2026
    adata push data/com.example.app save.dat files --from Game/Save
  Mẫu thư mục tùy chỉnh hỗ trợ {android}, {target} và {package}.
  Đường dẫn tương đối chứa .. thoát khỏi Download sẽ bị từ chối.

File/thư mục ẩn:
  Mục bắt đầu bằng dấu chấm (.nomedia, .thumucan, ...) được hiển thị
  kèm nhãn [file ẩn]/[thư mục ẩn] ở menu duyệt (mục 5), menu copy ra
  (mục 7), menu đẩy vào (mục 8), bộ chọn thư mục con của Download,
  adata list và adata find, và chọn copy/đẩy theo số như mục thường.
  Copy cả thư mục, sao lưu, khôi phục và theo dõi cũng gồm mục ẩn bên
  trong. CLI nhập thẳng đường dẫn ẩn được, ví dụ:
    adata pull data/com.example.app files/.thumucan --to SaoLuuAn
    adata pull data/com.example.app files/.nomedia --to SaoLuuAn
    adata push data/com.example.app .thumucan files --from Game/Save

An toàn:
  Không xóa/đổi tên Android, Android/data, Android/obb hoặc Android/media.
  Không sao lưu/khôi phục toàn bộ các thư mục hệ thống đó; hãy chọn thư mục
  cụ thể như data/<package>, obb/<package> hoặc media/<package>.

Cờ chung:
  --yes            Đồng ý tạo thư mục đích/xác nhận khi chạy không tương tác
  --overwrite      File đích đã có thì ghi đè (pull)
  --rename         File đích đã có thì đổi tên tự động thêm dấu thời gian (pull)
  --skip           File đích đã có thì bỏ qua (pull)
  --flat           Copy trải phẳng, không giữ cấu trúc thư mục con (pull)
  --no-sha256      Chỉ đối chiếu dung lượng, bỏ qua SHA-256
  --no-backup      Không sao lưu trước ghi đè/xóa (nguy hiểm, có cảnh báo)
  --recursive      Quét thư mục con khi dùng rm-apk
  --select <số>    Chọn APK theo số/dải, ví dụ 1,3,5-7 (rm-apk)
  --all            Chọn tất cả APK tìm thấy (rm-apk)
  --dry-run        Chỉ liệt kê APK sẽ chọn, không xóa (rm-apk/scan-apk)
  --delete         Sau khi quét toàn bộ thì chọn xóa (scan-apk)
  --bundles        Gồm cả .apks/.xapk/.apkm khi quét toàn bộ
  --show-installed Liệt kê từng APK của app đã cài (scan-apk)
  --export-to <thư-mục>  Thư mục con của Download để xuất báo cáo quét
  --no-export      Không xuất báo cáo quét ra Download
  --max-depth <n>  Độ sâu quét toàn bộ, 1-64 (mặc định 32)

Giới hạn thật: từ Android 11, Termux thường không đọc trực tiếp được
Android/data/<package> hoặc Android/obb/<package> của app khác. adata dùng
ADB không dây tự kết nối trên điện thoại để làm việc; một số dữ liệu vẫn có
thể bị Android chặn cả với shell, khi đó adata báo đúng lỗi và dừng an toàn.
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
5. Menu mặc định làm việc ở thư mục Android. Vào mục 1 để đổi sang
   data/<package>, obb/<package>, media/<package> hoặc thư mục con khác;
   nhập package trần như com.example.app sẽ hiểu là data/com.example.app.
6. Kiểm tra ở mục 2, rồi liệt kê/copy ở mục 5-8. Khi duyệt ở mục 5,
   nhập c để đặt thư mục đang xem làm thư mục làm việc. File/thư mục
   ẩn (.nomedia, .thumucan) hiện kèm nhãn [ẩn] và copy được như thường.
7. Xóa nhiều file APK cùng lúc ở mục 12 -> 3: chọn thư mục con, chọn quét
   đệ quy hay chỉ cấp hiện tại, rồi chọn số/dải hoặc a để chọn tất cả.
8. Quét toàn bộ nơi chứa APK ở mục 12 -> 4: xem danh sách gom theo thư mục,
   báo cáo xuất ra Download/Android/logs/, rồi chọn số/dải để xóa hoặc 0.
Mọi thao tác phía Download đều chọn được thư mục con nhiều cấp, ví dụ
Download/Game/Save/2026, không chỉ gốc Download.

Lỗi thường gặp:
- Ghép nối thất bại: mã hết hạn/đổi nhanh, hoặc nhập cổng kết nối thay vì
  cổng ghép nối. Lấy mã mới ở màn hình "Ghép nối bằng mã" rồi thử lại.
- Kết nối lại thất bại sau khởi động lại: cổng kết nối đã đổi. Chạy mục 4
  (tự tìm qua mDNS), nếu vẫn không được thì ghép nối lại ở mục 3.
- Không thấy thư mục của app: app chưa cài, chưa chạy lần nào, hoặc sai
  tên package. Mở app đó một lần rồi kiểm tra lại.
- Android chặn đọc trực tiếp: bình thường từ Android 11, nhất là data/obb.
  Dùng ADB không dây ở mục 3.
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
require_current_target() {
  # Rỗng nghĩa là gốc Android, vẫn là thư mục làm việc hợp lệ.
  return 0
}

menu_choose_target() {
  local -a recents=()
  local line="" input="" idx=0 existing="" duplicate=0
  # Thư mục đã dùng gần đây ở bản mới.
  if [ -f "$TARGETS_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      [ -n "$line" ] || continue
      duplicate=0
      for existing in "${recents[@]}"; do [ "$existing" = "$line" ] && duplicate=1; done
      [ "$duplicate" = "1" ] && continue
      recents+=("$line")
    done < "$TARGETS_FILE"
  fi
  # Package đã dùng ở bản cũ được chuyển thành data/<package>.
  if [ -f "$PACKAGES_FILE" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      valid_package "$line" || continue
      line="data/$line"
      duplicate=0
      for existing in "${recents[@]}"; do [ "$existing" = "$line" ] && duplicate=1; done
      [ "$duplicate" = "1" ] && continue
      recents+=("$line")
    done < "$PACKAGES_FILE"
  fi

  say "Thư mục làm việc hiện tại: $(android_display "$CURRENT_TARGET")"
  say "Chọn nhanh:"
  say "   0. Android (gốc /sdcard/Android)"
  idx=0
  while [ "$idx" -lt "${#recents[@]}" ]; do
    printf '  %2d. %s\n' "$((idx+1))" "$(android_display "${recents[$idx]}")"
    idx=$((idx+1))
  done
  say "Hoặc nhập trực tiếp: data/<package>, obb/<package>, media/<package>,"
  say "một thư mục con khác của Android, hoặc package trần com.example.app"
  say "(package trần được hiểu là data/com.example.app)."
  prompt_line "Chọn số hoặc nhập thư mục trong Android (Enter = Android)" input "0"

  local target=""
  case "$input" in
    ''|0) target="" ;;
    *[!0-9]*)
      target="$(parse_target_arg "$input")" || return 1 ;;
    *)
      if [ "$input" -ge 1 ] && [ "$input" -le "${#recents[@]}" ]; then
        target="${recents[$((input-1))]}"
      else
        warn "Số ngoài phạm vi."
        return 1
      fi ;;
  esac

  CURRENT_TARGET="$target"
  config_set current_target "$target" || warn "Không lưu được thư mục làm việc vào config."
  save_target_recent "$target"
  say "Thư mục làm việc hiện tại: $(android_display "$target")"
  say "Đường dẫn thật: $(target_root "$target")"
  if ensure_backend "$target" 0; then
    if remote_is_dir "$target" ""; then
      say "Truy cập được qua backend: $(backend_label)."
    else
      warn "Thư mục chưa tồn tại; push/restore có thể tạo thư mục này qua backend $(backend_label) nếu ghi được."
    fi
  else
    warn "Chưa truy cập được thư mục này (xem hướng dẫn ở trên). Thư mục vẫn đã được lưu để dùng sau khi kết nối ADB."
  fi
  return 0
}

menu_browse() {
  require_current_target || return 1
  ensure_backend "$CURRENT_TARGET" || return 1
  local rel="" input="" page=1
  while true; do
    screen_header "$(android_display "$CURRENT_TARGET" "$rel") (backend: $(backend_label))"
    print_entries "$CURRENT_TARGET" "$rel"
    local total=${#ENTRIES[@]} pages=1
    pages=$(( (total + 19) / 20 )); [ "$pages" -lt 1 ] && pages=1
    [ "$total" -gt 20 ] && say "Trang $page/$pages (n/p để chuyển trang; danh sách đầy đủ vẫn chọn theo số được)"
    say "Nhập số để vào thư mục con, .. để lên thư mục cha, c để đặt thư mục đang xem làm thư mục làm việc, 0 để quay lại menu."
    printf 'Lựa chọn: '
    IFS= read -r input || return 0
    case "$input" in
      0) return 0 ;;
      ..)
        if [ -n "$rel" ]; then
          case "$rel" in */*) rel="${rel%/*}" ;; *) rel="" ;; esac
        elif [ -n "$CURRENT_TARGET" ]; then
          case "$CURRENT_TARGET" in */*) CURRENT_TARGET="${CURRENT_TARGET%/*}" ;; *) CURRENT_TARGET="" ;; esac
          config_set current_target "$CURRENT_TARGET" || true
          save_target_recent "$CURRENT_TARGET"
          ensure_backend "$CURRENT_TARGET" || return 1
        fi
        page=1 ;;
      c|C)
        CURRENT_TARGET="$(join_rel "$CURRENT_TARGET" "$rel")"
        rel=""
        config_set current_target "$CURRENT_TARGET" || warn "Không lưu được thư mục làm việc vào config."
        save_target_recent "$CURRENT_TARGET"
        say "Đã đặt thư mục làm việc: $(android_display "$CURRENT_TARGET")"
        page=1 ;;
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
            say "File: $(android_display "$CURRENT_TARGET" "$child") ($(human_size "$(remote_size "$CURRENT_TARGET" "$child")"))"
            if confirm "Copy file này ra thư mục con của Download?"; then
              if choose_download_subfolder pull "$(custom_folder_for pull "$CURRENT_TARGET")"; then
                ASSUME_YES=0 CONFLICT_MODE="" cmd_pull "$(target_arg)" "$child" --to "$PICKED_REL"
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
  require_current_target || return 1
  ensure_backend "$CURRENT_TARGET" || return 1
  local rel_in="" rel=""
  prompt_line "Thư mục con trong $(android_display "$CURRENT_TARGET") để liệt kê (Enter = thư mục làm việc)" rel_in ""
  rel="$(normalize_rel "$rel_in")" || { warn "Thư mục con không hợp lệ."; return 1; }
  remote_is_dir "$CURRENT_TARGET" "$rel" || { warn "Không phải thư mục hoặc không tồn tại: $rel"; return 1; }
  print_entries "$CURRENT_TARGET" "$rel"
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
  local chosen_idx="" chosen_child=""
  for chosen_idx in "${chosen[@]}"; do
    chosen_child="${ENTRIES[$((chosen_idx-1))]}"
    [ -n "$rel" ] && chosen_child="$rel/$chosen_child"
    if protected_android_path "$(join_rel "$CURRENT_TARGET" "$chosen_child")"; then
      warn "Bạn sắp copy toàn bộ $(android_display "$CURRENT_TARGET" "$chosen_child"), dữ liệu có thể rất lớn."
      confirm "Tiếp tục copy toàn bộ thư mục hệ thống này?" || { say "Đã hủy copy."; return 1; }
      break
    fi
  done
  choose_download_subfolder pull "$(custom_folder_for pull "$CURRENT_TARGET")" || { say "Đã hủy chọn thư mục đích."; return 1; }
  local flat_ans=""
  prompt_line "Giữ cấu trúc thư mục con? (Enter = giữ, f = trải phẳng)" flat_ans ""
  local idx2="" name="" child="" ok=0 fail=0
  for idx2 in "${chosen[@]}"; do
    name="${ENTRIES[$((idx2-1))]}"
    child="$name"; [ -n "$rel" ] && child="$rel/$name"
    if [ "$flat_ans" = "f" ] || [ "$flat_ans" = "F" ]; then
      ASSUME_YES=1 CONFLICT_MODE="" cmd_pull "$(target_arg)" "$child" --to "$PICKED_REL" --flat --yes && ok=$((ok+1)) || fail=$((fail+1))
    else
      ASSUME_YES=1 CONFLICT_MODE="" cmd_pull "$(target_arg)" "$child" --to "$PICKED_REL" --yes && ok=$((ok+1)) || fail=$((fail+1))
    fi
  done
  say "Copy xong: $ok mục thành công, $fail mục lỗi."
  [ "$fail" -eq 0 ]
}

menu_push() {
  require_current_target || return 1
  choose_download_subfolder push "$(custom_folder_for push "$CURRENT_TARGET")" || { say "Đã hủy chọn thư mục nguồn."; return 1; }
  local src_rel="$PICKED_REL" src_abs="$PICKED_ABS"
  local recursive=""
  prompt_line "Quét đệ quy thư mục con sâu hơn? (Enter = có, n = chỉ cấp này)" recursive ""
  local -a items=()
  local f=""
  if [ "$recursive" = "n" ] || [ "$recursive" = "N" ]; then
    # Gồm cả file/thư mục ẩn (.tên) trong Download để chọn đẩy vào được.
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      if [ -e "$src_abs/$f" ] || [ -L "$src_abs/$f" ]; then items+=("$f"); fi
    done <<EOF
$(local_list_names "$src_abs")
EOF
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
    if [ -d "$src_abs/${items[$i]}" ]; then
      if has_hidden_component "${items[$i]}"; then printf '  %3d. [thư mục ẩn] %s/\n' "$((i+1))" "${items[$i]}"
      else printf '  %3d. [thư mục] %s/\n' "$((i+1))" "${items[$i]}"; fi
    elif has_hidden_component "${items[$i]}"; then printf '  %3d. [file ẩn] %s (%s)\n' "$((i+1))" "${items[$i]}" "$(human_size "$(stat -c %s "$src_abs/${items[$i]}" 2>/dev/null || echo 0)")"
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
  prompt_line "Thư mục con đích trong $(android_display "$CURRENT_TARGET") (Enter = thư mục làm việc)" dest_in ""
  local idx2="" ok=0 fail=0
  for idx2 in "${chosen[@]}"; do
    ASSUME_YES=0 cmd_push "$(target_arg)" "${items[$((idx2-1))]}" "$dest_in" --from "$src_rel" && ok=$((ok+1)) || fail=$((fail+1))
  done
  say "Đẩy xong: $ok mục thành công, $fail mục lỗi."
  [ "$fail" -eq 0 ]
}

menu_backup() {
  require_current_target || return 1
  if protected_android_path "$CURRENT_TARGET"; then
    warn "Không sao lưu toàn bộ $(android_display "$CURRENT_TARGET") vì quá lớn và chứa dữ liệu của nhiều app."
    say "Hãy vào mục 1 chọn thư mục cụ thể như data/<package>, obb/<package> hoặc media/<package> rồi sao lưu lại."
    return 1
  fi
  choose_download_subfolder backup "$(custom_folder_for backup "$CURRENT_TARGET")" || { say "Đã hủy."; return 1; }
  local comp=""
  prompt_line "Nén thêm thành .tar.gz? (y/N)" comp "N"
  if [ "$comp" = "y" ] || [ "$comp" = "Y" ]; then
    ASSUME_YES=1 cmd_backup "$(target_arg)" --to "$PICKED_REL" --yes --compress
  else
    ASSUME_YES=1 cmd_backup "$(target_arg)" --to "$PICKED_REL" --yes
  fi
}

menu_restore() {
  require_current_target || return 1
  if protected_android_path "$CURRENT_TARGET"; then
    warn "Không khôi phục trực tiếp vào $(android_display "$CURRENT_TARGET") vì đây là thư mục hệ thống chứa dữ liệu của nhiều app."
    say "Hãy vào mục 1 chọn thư mục cụ thể như data/<package>, obb/<package> hoặc media/<package> rồi khôi phục lại."
    return 1
  fi
  choose_download_subfolder restore "$(custom_folder_for restore "$CURRENT_TARGET")" || { say "Đã hủy."; return 1; }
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
  warn "Khôi phục sẽ ghi đè file trùng tên trong $(android_display "$CURRENT_TARGET"). Trạng thái hiện tại sẽ được sao lưu trước."
  confirm "Xác nhận lần 1: tiếp tục khôi phục?" || { say "Đã hủy."; return 1; }
  local ans=""
  printf 'Xác nhận lần 2: gõ lại thư mục đích "%s": ' "$(android_display "$CURRENT_TARGET")"
  IFS= read -r ans || ans=""
  [ "$ans" = "$(android_display "$CURRENT_TARGET")" ] || [ "$ans" = "$CURRENT_TARGET" ] || { warn "Thư mục đích không khớp, đã hủy khôi phục."; return 1; }
  ASSUME_YES=1 cmd_restore "$(target_arg)" --from "$from_rel" --backup "${backups[$((choice-1))]}" --yes
}

menu_watch() {
  require_current_target || return 1
  local rel_in=""
  prompt_line "Thư mục con trong $(android_display "$CURRENT_TARGET") để theo dõi (Enter = thư mục làm việc)" rel_in ""
  choose_download_subfolder watch "$(custom_folder_for watch "$CURRENT_TARGET")" || { say "Đã hủy."; return 1; }
  local interval=""
  prompt_line "Khoảng quét (giây)" interval "$WATCH_INTERVAL_CFG"
  ASSUME_YES=1 cmd_watch "$(target_arg)" "$rel_in" --to "$PICKED_REL" --interval "$interval" --yes
}

menu_modify() {
  require_current_target || return 1
  say "1. Đổi tên / di chuyển"
  say "2. Xóa một hoặc nhiều file/thư mục (nhập từng đường dẫn, có sao lưu trước)"
  say "3. Xóa nhiều file APK cùng lúc (quét, chọn theo số/dải/tất cả, có sao lưu trước)"
  say "4. Quét toàn bộ nơi chứa APK (bộ nhớ dùng chung, Android/data|obb|media, Termux, thẻ nhớ, app đã cài)"
  say "0. Quay lại"
  local choice=""
  prompt_line "Chọn" choice "0"
  case "$choice" in
    1)
      local src="" dst=""
      prompt_line "Đường dẫn cũ trong $(android_display "$CURRENT_TARGET")" src ""
      prompt_line "Đường dẫn mới trong $(android_display "$CURRENT_TARGET")" dst ""
      ASSUME_YES=0 cmd_mv "$(target_arg)" "$src" "$dst" ;;
    2)
      local rel="" next_no=1
      local -a delete_paths=()
      say "Nhập từng đường dẫn cần xóa trong $(android_display "$CURRENT_TARGET"), mỗi dòng một đường dẫn."
      say "Nhập dòng trống để kết thúc và xem danh sách xác nhận."
      while true; do
        next_no=$((${#delete_paths[@]}+1))
        prompt_line "Đường dẫn $next_no (Enter để kết thúc)" rel ""
        [ -z "$rel" ] && break
        delete_paths+=("$rel")
      done
      if [ "${#delete_paths[@]}" -eq 0 ]; then say "Đã hủy xóa."; return 0; fi
      ASSUME_YES=0 cmd_rm "$(target_arg)" -- "${delete_paths[@]}" ;;
    3)
      local subdir="" recursive=""
      prompt_line "Thư mục con chứa APK trong $(android_display "$CURRENT_TARGET") (Enter = thư mục làm việc)" subdir ""
      prompt_line "Phạm vi quét (Enter = chỉ cấp thư mục này, r = đệ quy thư mục con)" recursive ""
      if [ "$recursive" = "r" ] || [ "$recursive" = "R" ]; then
        ASSUME_YES=0 cmd_rm_apk "$(target_arg)" --recursive -- "$subdir"
      else
        ASSUME_YES=0 cmd_rm_apk "$(target_arg)" -- "$subdir"
      fi ;;
    4)
      local bundles=""
      prompt_line "Loại file (Enter = chỉ .apk, b = gồm cả .apks/.xapk/.apkm)" bundles ""
      if [ "$bundles" = "b" ] || [ "$bundles" = "B" ]; then
        ASSUME_YES=0 cmd_scan_apk --bundles --delete
      else
        ASSUME_YES=0 cmd_scan_apk --delete
      fi ;;
    *) return 0 ;;
  esac
}

menu_settings() {
  while true; do
    screen_header "Cài đặt - thư mục tùy chỉnh"
    say "Thư mục làm việc: $(android_display "$CURRENT_TARGET")"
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
    choose_download_subfolder log "$(custom_folder_for log "$CURRENT_TARGET")" || { say "Đã hủy xuất log."; return 1; }
    local out="$PICKED_ABS/adata-log-$(now_stamp).txt"
    mkdir -p "$PICKED_ABS"
    {
      say "adata $APP_VERSION - log chẩn đoán $(now_iso)"
      say "Thư mục làm việc: $(android_display "$CURRENT_TARGET")"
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
    if target_needs_adb_preference "$CURRENT_TARGET" && adb_connected; then backend_disp="ADB không dây"
    elif [ "$(direct_target_state "$CURRENT_TARGET")" = "ok" ]; then backend_disp="Trực tiếp"
    elif adb_connected; then backend_disp="ADB không dây"; fi
    clear_screen
    print_logo
    say "=== adata $APP_VERSION - Làm việc với thư mục Android ==="
    say "Thư mục làm việc: $(android_display "$CURRENT_TARGET")"
    say "Đường dẫn thật: $(target_root "$CURRENT_TARGET")"
    say "Backend đang dùng: $backend_disp"
    if [ -n "$UPDATE_AVAILABLE" ]; then say "Có bản mới: adata $UPDATE_AVAILABLE (đang dùng $APP_VERSION) - chọn mục 16 để cập nhật."; fi
    say "1. Chọn thư mục làm việc trong Android"
    say "2. Kiểm tra trạng thái và chẩn đoán quyền truy cập"
    say "3. Thiết lập ADB không dây (ghép nối + kết nối)"
    say "4. Kết nối lại ADB không dây"
    say "5. Liệt kê thư mục và file (chọn theo số, phân trang)"
    say "6. Tìm file theo tên hoặc đuôi file"
    say "7. Copy file/thư mục ra thư mục con của Download"
    say "8. Đẩy file/thư mục từ thư mục con của Download vào Android"
    say "9. Sao lưu toàn bộ thư mục làm việc"
    say "10. Khôi phục từ bản sao lưu"
    say "11. Theo dõi thư mục, tự copy file mới ra thư mục con của Download"
    say "12. Đổi tên / di chuyển / xóa / quét toàn bộ APK (có xác nhận, có sao lưu trước)"
    say "13. Cài đặt (thư mục con của Download cho từng thao tác, lịch sử)"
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
      1) menu_choose_target ;;
      2)
        cmd_status "$(target_arg)"
        if protected_android_path "$CURRENT_TARGET"; then
          say "Không ghi thử vào thư mục hệ thống $(android_display "$CURRENT_TARGET"). Hãy chọn thư mục cụ thể ở mục 1 nếu muốn kiểm tra ghi."
        elif confirm "Kiểm tra ghi thử vào thư mục làm việc (tạo rồi xóa file thử ngay)?"; then
          if ensure_backend "$CURRENT_TARGET" 0; then
            remote_mkdir_p "$CURRENT_TARGET" "" || true
            local probe_rel=".adata-write-test-$$"
            if [ "$BACKEND" = "adb" ]; then
              if "$ADB_BIN" shell "touch $(shq "$(remote_path "$CURRENT_TARGET" "$probe_rel")")" >/dev/null 2>&1; then
                say "Ghi thử qua ADB: OK."
                remote_rm "$CURRENT_TARGET" "$probe_rel" || true
              else warn "Ghi thử qua ADB: THẤT BẠI (Android/app có thể chặn ghi)."; fi
            else
              if touch "$(remote_path "$CURRENT_TARGET" "$probe_rel")" 2>/dev/null; then
                say "Ghi thử trực tiếp: OK."
                rm -f "$(remote_path "$CURRENT_TARGET" "$probe_rel")"
              else warn "Ghi thử trực tiếp: THẤT BẠI."; fi
            fi
          fi
        fi ;;
      3) cmd_adb_setup ;;
      4) cmd_adb_connect ;;
      5) menu_browse ;;
      6)
        if require_current_target; then
          local kw="" sub=""
          prompt_line "Từ khóa hoặc đuôi file (ví dụ save hoặc .sav)" kw ""
          prompt_line "Thư mục con để tìm (Enter = toàn bộ thư mục làm việc)" sub ""
          [ -n "$kw" ] && cmd_find "$(target_arg)" "$kw" "$sub"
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
    rm-apk|rm-apks|delete-apk) shift; cmd_rm_apk "$@" ;;
    scan-apk|apk-scan|find-apk) shift; cmd_scan_apk "$@" ;;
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
