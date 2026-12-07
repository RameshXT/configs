#!/usr/bin/env bash

GREEN='\033[0;32m'
BLUE='\033[0;34m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NC='\033[0m'

ui_ok()    { echo -e "${GREEN}[OK]${NC}: $1" >&3; }
ui_info()  { echo -e "${BLUE}[INFO]${NC}: $1" >&3; }
ui_warn()  { echo -e "${YELLOW}[WARNING]${NC}: $1" >&3; }
ui_error() { echo -e "${RED}[ERROR]${NC}: $1" >&3; }

exec 3>&1

spin() {
  local pid=$1
  local msg=$2
  local delay=0.08
  local spinstr=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏')
  local i=0
  local count=0
  local LC_ALL=C.UTF-8
  local LANG=C.UTF-8
  while kill -0 "$pid" 2>/dev/null; do
    printf "\r${BLUE}[INFO]${NC}: %s [%s] " "$msg" "${spinstr[i]}" >&3
    i=$(( (i + 1) % ${#spinstr[@]} ))
    count=$((count + 1))
    sleep $delay
  done
  while [ $count -lt 12 ]; do
    printf "\r${BLUE}[INFO]${NC}: %s [%s] " "$msg" "${spinstr[i]}" >&3
    i=$(( (i + 1) % ${#spinstr[@]} ))
    count=$((count + 1))
    sleep $delay
  done
  wait "$pid" 2>/dev/null || true
  printf "\r${GREEN}[OK]${NC}: %s              \n" "$msg" >&3
}

unset INSTALL_BANNER_PRINTED 2>/dev/null || true

if [ "${1:-}" != "--child" ]; then
  cat <<'EOF' >&3
 ____            _              
| __ )  __ _ ___| |__  _ __ ___ 
|  _ \ / _` / __| '_ \| '__/ __|
| |_) | (_| \__ \ | | | | | (__ 
|____/ \__,_|___/_| |_|_|  \___|  by RameshXT

EOF
  echo -e -n "${YELLOW}Are you sure you want to install bashrc customizations? (y/n): ${NC}" >&3
  read -r response </dev/tty || response="n"
  if [[ ! "$response" =~ ^[Yy]$ ]]; then
    echo -e "\n${BLUE}[INFO]${NC}: Installation aborted by user." >&3
    exit 0
  fi

  echo -e "${BLUE}[bashrc]${NC}: Installing...\n" >&3
fi

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-.}")" && pwd)"

if [ ! -f "$SCRIPT_DIR/../assets/aws_config.template" ]; then
  TMP_BOOT="$(mktemp -d)"
  curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 10 --max-time 30 "https://github.com/RameshXT/configs/releases/download/custom-bashrc/bashrc.tar.gz" -o "$TMP_BOOT/bashrc.tar.gz" 2>/dev/null &
  spin $! "Bootstrapping bashrc bundle..."
  if [ ! -s "$TMP_BOOT/bashrc.tar.gz" ]; then
    echo -e "${RED}[ERROR]${NC}: Failed to download release bundle." >&3
    rm -rf "$TMP_BOOT"
    exit 1
  fi
  tar -xzf "$TMP_BOOT/bashrc.tar.gz" -C "$TMP_BOOT"
  bash "$TMP_BOOT/scripts/install.sh" --child
  ret=$?
  rm -rf "$TMP_BOOT"
  exit $ret
fi

LOG_FILE="/tmp/bashrc_install.log"
exec 1>"$LOG_FILE" 2>&1
set -x

echo -e "" >&3
ui_info "Starting bashrc bundle installation. Logs: $LOG_FILE"
echo -e "" >&3

BASHRC_DIR="$HOME/.config/bashrc.d"
BASHRC="$HOME/.bashrc"
AWS_CONFIG_DIR="$HOME/.aws"
AWS_CONFIG_FILE="$AWS_CONFIG_DIR/config"
MARKER_START="# >>> custom bashrc bundle >>>"
MARKER_END="# <<< custom bashrc bundle <<<"

if [ ! -f "$AWS_CONFIG_FILE" ]; then
  mkdir -p "$AWS_CONFIG_DIR"
  cp "$SCRIPT_DIR/../assets/aws_config.template" "$AWS_CONFIG_FILE"
  sed -i 's/\r$//' "$AWS_CONFIG_FILE"
  ui_ok "AWS: Initialized template in ~/.aws/config"
else
  _AWS_MERGE_TMP="$(mktemp)"
  _AWS_ADDED=$(awk -v out_file="$_AWS_MERGE_TMP" '
    function norm_hdr(s) {
      gsub(/\r/, "", s)
      gsub(/^[ \t]+|[ \t]+$/, "", s)
      gsub(/[ \t]+/, " ", s)
      return s
    }
    function trim(s) {
      gsub(/^[ \t]+|[ \t\r\n]+$/, "", s)
      return s
    }
    function flush_tpl(    h) {
      if (tpl_hdr != "") {
        h = norm_hdr(tpl_hdr)
        if (!(h in have) && (tpl_sess == "" || !(tpl_sess in orig_prof_sess))) {
          have[h] = 1
          added++
          add_buf = add_buf "\n" tpl_block
        }
        tpl_hdr = ""
        tpl_block = ""
        tpl_sess = ""
      }
    }
    NR == FNR {
      gsub(/\r/, "")
      if ($0 ~ /^[ \t]*\[[^]]+\][ \t]*$/) {
        have[norm_hdr($0)] = 1
      } else if ($0 ~ /^[ \t]*sso_session[ \t]*=/) {
        val = $0; sub(/^[^=]*=/, "", val)
        orig_prof_sess[trim(val)] = 1
      }
      next
    }
    { gsub(/\r/, "") }
    /^[ \t]*$/ {
      flush_tpl()
      pending_comment = ""
      next
    }
    /^[ \t]*#/ {
      if (tpl_hdr == "") {
        pending_comment = (pending_comment == "" ? $0 : pending_comment "\n" $0)
      } else {
        tpl_block = tpl_block $0 "\n"
      }
      next
    }
    /^[ \t]*\[[^]]+\][ \t]*$/ {
      flush_tpl()
      tpl_hdr = $0
      tpl_block = (pending_comment != "" ? pending_comment "\n" : "") $0 "\n"
      tpl_sess = ""
      pending_comment = ""
      next
    }
    {
      if (tpl_hdr != "") {
        if ($0 ~ /^[ \t]*sso_session[ \t]*=/) {
          val = $0; sub(/^[^=]*=/, "", val)
          tpl_sess = trim(val)
        }
        tpl_block = tpl_block $0 "\n"
      }
    }
    END {
      flush_tpl()
      if (added > 0) {
        printf "%s", add_buf > out_file
      }
      print (added + 0)
    }
  ' "$AWS_CONFIG_FILE" "$SCRIPT_DIR/../assets/aws_config.template")
  if [ "${_AWS_ADDED:-0}" -gt 0 ] && [ -s "$_AWS_MERGE_TMP" ]; then
    cp "$AWS_CONFIG_FILE" "${AWS_CONFIG_FILE}.bak"
    if [ -s "$AWS_CONFIG_FILE" ] && [ -n "$(tail -c 1 "$AWS_CONFIG_FILE" 2>/dev/null || true)" ]; then
      echo "" >> "$AWS_CONFIG_FILE"
    fi
    cat "$_AWS_MERGE_TMP" >> "$AWS_CONFIG_FILE"
    ui_ok "AWS: Added ${_AWS_ADDED} missing section(s) to ~/.aws/config (backup: ~/.aws/config.bak)"
  else
    ui_ok "AWS: Configuration already up to date"
  fi
  if grep -q '^# display_name = SVPL Observability$' "$AWS_CONFIG_FILE" 2>/dev/null; then
    cp "$AWS_CONFIG_FILE" "${AWS_CONFIG_FILE}.bak"
    sed -i 's/^# display_name = SVPL Observability$/# display_name = Smaitic Venture Observability/' "$AWS_CONFIG_FILE"
    ui_ok "AWS: Renamed display_name to Smaitic Venture Observability in ~/.aws/config"
  fi
  rm -f "$_AWS_MERGE_TMP"
  unset _AWS_MERGE_TMP _AWS_ADDED
fi

ORG_NAME=$(grep "sso_session =" "$AWS_CONFIG_FILE" | head -n 1 | awk '{print $3}')

mkdir -p "$BASHRC_DIR"
cp "$SCRIPT_DIR/../assets/history.sh" "$BASHRC_DIR/history.sh"
cp "$SCRIPT_DIR/../assets/aliases.sh" "$BASHRC_DIR/aliases.sh"
cp "$SCRIPT_DIR/../assets/terminal.sh" "$BASHRC_DIR/terminal.sh"
cp "$SCRIPT_DIR/../assets/aws.sh" "$BASHRC_DIR/aws.sh"
cp "$SCRIPT_DIR/../assets/kubecolor.sh" "$BASHRC_DIR/kubecolor.sh"

for _f in "$BASHRC_DIR/history.sh" "$BASHRC_DIR/aliases.sh" "$BASHRC_DIR/terminal.sh" "$BASHRC_DIR/aws.sh" "$BASHRC_DIR/kubecolor.sh"; do
  sed -i 's/\r$//' "$_f"
done
unset _f

ui_ok "Scripts: Copied bash configurations to $BASHRC_DIR"

LATEST_TAG=$(curl -fsSLI -o /dev/null -w "%{url_effective}" https://github.com/kubecolor/kubecolor/releases/latest 2>/dev/null | tr -d '\r' | sed 's|.*/tag/||')
if [ -n "$LATEST_TAG" ]; then
  KUBECOLOR_VERSION="${LATEST_TAG#v}"
  CURRENT_VERSION=$(kubecolor --kubecolor-version 2>/dev/null | awk '{print $NF}' | tr -d 'v' || true)
  if [ "$CURRENT_VERSION" = "$KUBECOLOR_VERSION" ]; then
    ui_ok "Kubecolor: Already up-to-date (v${KUBECOLOR_VERSION})"
  else
    ARCH="$(dpkg --print-architecture 2>/dev/null || echo "amd64")"
    TMP_KUBECOLOR="$(mktemp -d)"
    DEB_NAME="kubecolor_${KUBECOLOR_VERSION}_linux_${ARCH}.deb"
    BASE_URL="https://github.com/kubecolor/kubecolor/releases/download/${LATEST_TAG}"

    curl -fsSL "${BASE_URL}/${DEB_NAME}" -o "${TMP_KUBECOLOR}/${DEB_NAME}" 2>/dev/null &
    spin $! "Downloading kubecolor v${KUBECOLOR_VERSION} (${ARCH})..."

    if [ -s "${TMP_KUBECOLOR}/${DEB_NAME}" ]; then
      curl -fsSL "${BASE_URL}/checksums.txt" -o "${TMP_KUBECOLOR}/checksums.txt" 2>/dev/null || true
      CHECKSUM_OK=0
      if [ -s "${TMP_KUBECOLOR}/checksums.txt" ]; then
        if (cd "${TMP_KUBECOLOR}" && grep " ${DEB_NAME}$" checksums.txt | sha256sum -c - >/dev/null 2>&1); then
          CHECKSUM_OK=1
        fi
      else
        CHECKSUM_OK=1
      fi

      if [ $CHECKSUM_OK -eq 1 ]; then
        SUDO_CMD=""
        if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
          SUDO_CMD="sudo"
        fi
        $SUDO_CMD dpkg -i "${TMP_KUBECOLOR}/${DEB_NAME}" >/dev/null 2>&1
        ui_ok "Kubecolor: Installed v${KUBECOLOR_VERSION}"
      else
        ui_error "Kubecolor: SHA256 checksum verification failed"
      fi
    else
      ui_warn "Kubecolor: Package download failed, skipping"
    fi
    rm -rf "${TMP_KUBECOLOR}"
  fi
else
  ui_warn "Kubecolor: Failed to resolve latest release tag"
fi

if [ -n "$WSL_DISTRO_NAME" ] && ! command -v wslview >/dev/null 2>&1; then
  if command -v apt-get >/dev/null 2>&1; then
    SUDO_CMD=""
    if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then
      SUDO_CMD="sudo"
    fi
    $SUDO_CMD apt-get update -qq >/dev/null 2>&1 || true
    $SUDO_CMD apt-get install -y -qq wslu >/dev/null 2>&1 || true
    if command -v wslview >/dev/null 2>&1; then
      ui_ok "WSL: Installed wslu for browser integration"
    fi
  fi
fi

if grep -qF "$MARKER_START" "$BASHRC" 2>/dev/null; then
  awk -v start="$MARKER_START" -v end="$MARKER_END" '
    $0 == start { in_block=1; next }
    $0 == end { in_block=0; next }
    !in_block { print }
  ' "$BASHRC" > "${BASHRC}.tmp" && mv "${BASHRC}.tmp" "$BASHRC"
fi

{
  echo ""
  echo "$MARKER_START"
  echo 'source ~/.config/bashrc.d/aws.sh'
  echo 'source ~/.config/bashrc.d/history.sh'
  echo 'source ~/.config/bashrc.d/terminal.sh'
  echo 'source ~/.config/bashrc.d/kubecolor.sh'
  echo 'source ~/.config/bashrc.d/aliases.sh'
  echo "$MARKER_END"
} >> "$BASHRC"
ui_ok "Wrapper: Injected strictly ordered source statements to ~/.bashrc"

ui_ok "Status: All files in place"
echo -e "\n${GREEN}[DONE]${NC}: Installation complete!" >&3
ui_ok "Shell reloaded! All aliases are ready to use.\n"
exec bash -i </dev/tty >/dev/tty 2>&1
