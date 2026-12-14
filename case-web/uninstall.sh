#!/usr/bin/env bash
# =====================================================================
# 案件分析系統（Case Analysis System，CAS）移除程式
# 用法：sudo cas-uninstall（或於安裝程式選擇「3. 移除已安裝的隊伍或系統」）
# - 列出此伺服器已建立的隊伍及已安裝的系統服務，詢問移除哪一支隊伍或完整移除整個系統服務
# - 須輸入隊伍或服務名稱確認，並可選擇保留一份資料備份（僅限 root 讀取）
# - 其他隊伍及共存的 Caddy／nginx 網站均不受影響
# Copyright by 27456
# =====================================================================
set -uo pipefail
TTY=/dev/tty
note(){ printf '%s\n' "$*"; }
warn(){ printf '\033[1;33m[注意] %s\033[0m\n' "$*"; }
die(){ printf '\033[1;31m[錯誤] %s\033[0m\n' "$*"; exit 1; }
ask(){ local v; printf '%s' "$1" > "$TTY"; IFS= read -r v < "$TTY" || true; printf '%s' "$v"; }

printf '\033[1;31m\n  案件分析系統（CAS）　移除隊伍或系統\033[0m\n  Copyright by 27456\n\n'
[ "$(id -u)" -eq 0 ] || die "請以管理員權限執行（在指令前加上 sudo）"
[ -r "$TTY" ] || die "未能讀取鍵盤輸入，請於終端機直接執行"
stty sane <"$TTY" 2>/dev/null || true

# ---------- 掃描已安裝的系統服務與隊伍 ----------
ITEM_KIND=()    # team | instance
ITEM_ENV=()
ITEM_NAME=()    # 服務名稱
ITEM_APPDIR=()
ITEM_LABEL=()   # 確認時須輸入的名稱
ITEM_TID=()     # 邏輯隊伍 ID（僅 team）
ITEM_SLUG=()    # 邏輯隊伍 slug（僅 team）
ITEM_DESC=()    # 顯示說明

INST_ENVS=()
for f in /etc/caseweb/*.env; do
  [ -f "$f" ] || continue
  # shellcheck disable=SC1090
  meta=$( (. "$f"; printf '%s\t%s\t%s\t%s' "${NAME:-}" "${APPDIR:-}" "${DOMAIN:-?}" "${HPORT:-?}") )
  s_name=$(cut -f1 <<<"$meta"); s_dir=$(cut -f2 <<<"$meta"); s_dom=$(cut -f3 <<<"$meta"); s_hp=$(cut -f4 <<<"$meta")
  [ -n "$s_name" ] && [ -n "$s_dir" ] || continue
  INST_ENVS+=("$f")
  # 查詢三層權限架構下於資料庫內建立的隊伍清單
  py="$s_dir/venv/bin/python"; [ -x "$py" ] || py=$(command -v python3 || true)
  if [ -n "$py" ] && [ -f "$s_dir/app/teamcfg.py" ] && [ -d "$s_dir/data" ]; then
    tjson=$("$py" -I "$s_dir/app/teamcfg.py" --list-teams "$s_dir/data" 2>/dev/null || true)
    if [ -n "$tjson" ]; then
      while IFS=$'\t' read -r tid tslug tname tcases tusers; do
        [ -n "$tid" ] && [ -n "$tname" ] || continue
        ITEM_KIND+=("team")
        ITEM_ENV+=("$f")
        ITEM_NAME+=("$s_name")
        ITEM_APPDIR+=("$s_dir")
        ITEM_LABEL+=("$tname")
        ITEM_TID+=("$tid")
        ITEM_SLUG+=("${tslug:-team-$tid}")
        ITEM_DESC+=("隊伍「$tname」（所屬服務 $s_name，網址 $s_dom，案件 ${tcases:-0} 個，使用者 ${tusers:-0} 位）")
      done < <(python3 -I - "$tjson" <<'PY' 2>/dev/null || true
import json, sys
try:
    arr = json.loads(sys.argv[1])
except Exception:
    arr = []
if isinstance(arr, list):
    for t in arr:
        try:
            tid = int(t.get('id') or 0)
        except (TypeError, ValueError):
            tid = 0
        if tid > 0:
            print(f"{tid}\t{t.get('slug','')}\t{t.get('name','')}\t{t.get('cases',0)}\t{t.get('users',0)}")
PY
      )
    fi
  fi
done

for f in "${INST_ENVS[@]}"; do
  # shellcheck disable=SC1090
  meta=$( (. "$f"; printf '%s\t%s\t%s\t%s' "${NAME:-}" "${APPDIR:-}" "${DOMAIN:-?}" "${HPORT:-?}") )
  s_name=$(cut -f1 <<<"$meta"); s_dir=$(cut -f2 <<<"$meta"); s_dom=$(cut -f3 <<<"$meta"); s_hp=$(cut -f4 <<<"$meta")
  legacy_team=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1])).get("team",""))' "$s_dir/data/config.json" 2>/dev/null || true)
  lbl="${legacy_team:-$s_name}"
  ITEM_KIND+=("instance")
  ITEM_ENV+=("$f")
  ITEM_NAME+=("$s_name")
  ITEM_APPDIR+=("$s_dir")
  ITEM_LABEL+=("$lbl")
  ITEM_TID+=("")
  ITEM_SLUG+=("")
  if [ -n "$legacy_team" ]; then
    ITEM_DESC+=("完整移除系統服務「$s_name」（隊伍 $legacy_team，網址 $s_dom，網頁埠 $s_hp，資料 $s_dir）")
  else
    ITEM_DESC+=("完整移除系統服務「$s_name」（網址 $s_dom，網頁埠 $s_hp，資料 $s_dir，包含全部隊伍與設定）")
  fi
done

[ ${#ITEM_KIND[@]} -gt 0 ] || die "此伺服器未有已安裝的案件分析系統或隊伍"

has_teams=0
for k in "${ITEM_KIND[@]}"; do [ "$k" = "team" ] && has_teams=1; done
if [ "$has_teams" = 1 ]; then
  note "可選擇移除個別隊伍（保留系統及其他隊伍），或完整移除整個系統服務："
else
  note "此伺服器已安裝的系統服務："
fi
for i in "${!ITEM_KIND[@]}"; do
  note "  $((i + 1)). ${ITEM_DESC[$i]}"
done

while :; do
  n=$(ask "請選擇要移除的項目（1 至 ${#ITEM_KIND[@]}；直接按 Enter 取消）：")
  [ -z "$n" ] && { note "已取消，沒有移除任何資料"; exit 0; }
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#ITEM_KIND[@]} ] && break
  note "請輸入 1 至 ${#ITEM_KIND[@]}"
done

idx=$((n - 1))
KIND="${ITEM_KIND[$idx]}"
ENVF="${ITEM_ENV[$idx]}"
LABEL="${ITEM_LABEL[$idx]}"
TID="${ITEM_TID[$idx]}"
TSLUG="${ITEM_SLUG[$idx]}"
# shellcheck disable=SC1090
. "$ENVF"
: "${NAME:?}" "${APPDIR:?}"
SERVICE="${SERVICE:-$NAME}"
WEB="${WEB:-nginx}"; TLS="${TLS:-none}"; DOMAIN="${DOMAIN:-}"; CERT_DIR="${CERT_DIR:-/etc/caseweb/certs/$NAME}"

# ---------- 模式 A：移除個別邏輯隊伍（保留系統服務與其他隊伍） ----------
if [ "$KIND" = "team" ]; then
  printf '\n\033[1;31m將會移除隊伍「%s」：封存該隊資料並撤銷該隊所有使用者與裝置的登入權限。\033[0m\n' "$LABEL"
  note "系統服務（$NAME）、其他隊伍及網站設定均不受影響。"
  c=$(ask "如確定移除，請輸入隊伍名稱「$LABEL」：")
  [ "$c" = "$LABEL" ] || { note "名稱不符，已取消，沒有移除任何資料"; exit 0; }
  KEEP=y
  while :; do
    KEEP=$(ask "是否先保留一份資料備份（僅限管理員讀取）？（y／n，預設 y）："); KEEP=${KEEP:-y}
    case "$KEEP" in y|Y|是) KEEP=y; break ;; n|N|否) KEEP=n; break ;; esac; note "請輸入 y 或 n"
  done
  B=""
  if [ "$KEEP" = y ] && [ -d "$APPDIR/data" ]; then
    B="/var/backups/$NAME-team-$TSLUG-removed-$(date +%Y%m%d-%H%M).tar.gz"
    mkdir -p /var/backups
    ( umask 077; tar czf "$B" -C "$APPDIR" data ) && note "已備份資料：$B" || die "備份失敗，已停止（沒有移除任何資料）"
  fi
  py="$APPDIR/venv/bin/python"; [ -x "$py" ] || py=$(command -v python3 || true)
  [ -n "$py" ] && [ -f "$APPDIR/app/teamcfg.py" ] || die "找不到移除隊伍工具（$APPDIR/app/teamcfg.py）"
  "$py" -I "$APPDIR/app/teamcfg.py" --remove-team "$APPDIR/data" "$TID" >/dev/null || die "移除隊伍失敗，請檢查系統狀態"
  systemctl restart "$SERVICE" >/dev/null 2>&1 || true
  printf '\n\033[1;32m已移除隊伍「%s」。\033[0m\n' "$LABEL"
  [ -n "$B" ] && note "資料備份：$B"
  note "系統服務、其他隊伍及伺服器上的其他網站均不受影響。"
  exit 0
fi

# ---------- 模式 B：完整移除系統服務 ----------
printf '\n\033[1;31m將會完整移除「%s」（服務 %s）：停止系統、刪除程式、網站設定及所有隊伍與案件資料。此動作無法復原。\033[0m\n' "$LABEL" "$NAME"
c=$(ask "如確定移除，請輸入「$LABEL」：")
[ "$c" = "$LABEL" ] || { note "名稱不符，已取消，沒有移除任何資料"; exit 0; }
KEEP=y
while :; do
  KEEP=$(ask "是否保留一份資料備份（僅限管理員讀取）？（y／n，預設 y）："); KEEP=${KEEP:-y}
  case "$KEEP" in y|Y|是) KEEP=y; break ;; n|N|否) KEEP=n; break ;; esac; note "請輸入 y 或 n"
done

# ---------- 備份 ----------
B=""
if [ "$KEEP" = y ] && [ -d "$APPDIR/data" ]; then
  B="/var/backups/$NAME-removed-$(date +%Y%m%d-%H%M).tar.gz"
  mkdir -p /var/backups; ( umask 077; tar czf "$B" -C "$APPDIR" data ) && note "已備份資料：$B" || die "備份失敗，已停止（沒有移除任何資料）"
fi

# ---------- 系統服務 ----------
note "停止系統服務"
systemctl disable --now "$NAME-update.timer" "$NAME.socket" "$NAME" >/dev/null 2>&1 || true
rm -rf "/etc/systemd/system/$NAME.service" "/etc/systemd/system/$NAME.socket" "/etc/systemd/system/$NAME-update.service" \
  "/etc/systemd/system/$NAME-update.timer" "/etc/systemd/system/$NAME.service.d"
systemctl daemon-reload
rm -f "/usr/local/sbin/$NAME-update" "/etc/cron.daily/$NAME-backup" "/var/log/$NAME-update.log"

# ---------- 網站設定（不影響共存的 Caddy／nginx 其他網站） ----------
note "移除網站設定"
if [ "$WEB" = caddy ] && [ -f /etc/caddy/Caddyfile ]; then
  SITE="/etc/caddy/$NAME.caddy"
  cp -a /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.before-remove-$NAME"
  grep -vxF "import $SITE" /etc/caddy/Caddyfile > /etc/caddy/Caddyfile.tmp || true
  cat /etc/caddy/Caddyfile.tmp > /etc/caddy/Caddyfile
  rm -f /etc/caddy/Caddyfile.tmp "$SITE" "$SITE.prev" "/etc/caddy/Caddyfile.prev-$NAME"
  if caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then
    systemctl reload caddy 2>/dev/null || true
  else
    warn "Caddy 設定未能通過檢查，已還原原有設定（請檢查 /etc/caddy/Caddyfile）"
    cp -a "/etc/caddy/Caddyfile.before-remove-$NAME" /etc/caddy/Caddyfile
  fi
else
  rm -f "/etc/nginx/sites-enabled/$NAME" "/etc/nginx/sites-available/$NAME" "/etc/nginx/sites-available/$NAME.prev" \
    "/etc/nginx/conf.d/$NAME.conf" "/etc/nginx/conf.d/$NAME.conf.prev"
  if command -v nginx >/dev/null; then
    nginx -t >/dev/null 2>&1 && systemctl reload nginx 2>/dev/null || warn "nginx 設定未能通過檢查，請執行 nginx -t"
  fi
fi

# ---------- 憑證 ----------
rm -rf "$CERT_DIR" "/etc/letsencrypt/renewal-hooks/deploy/$NAME.sh" "/etc/caseweb/cloudflare-$NAME.ini"
DOMAIN_IN_USE=0
if [ -n "$DOMAIN" ]; then
  for other in /etc/caseweb/*.env; do
    [ -f "$other" ] && [ "$other" != "$ENVF" ] || continue
    grep -qsx "DOMAIN=$DOMAIN" "$other" && { DOMAIN_IN_USE=1; break; }
  done
fi
if [ "$TLS" = cloudflare ] && [ -n "$DOMAIN" ] && [ "$DOMAIN_IN_USE" = 0 ] && command -v certbot >/dev/null; then
  certbot delete -n --cert-name "$DOMAIN" >/dev/null 2>&1 || true
fi

# ---------- 程式及資料 ----------
note "刪除程式及資料"
rm -f "$ENVF"
[ "$KEEP" = y ] || rm -rf "/var/backups/$NAME"
case "$APPDIR" in /opt/?*) rm -rf "$APPDIR" ;; *) warn "資料夾 $APPDIR 不在 /opt 之下，為安全起見未有刪除，請自行刪除" ;; esac
id "$NAME" >/dev/null 2>&1 && userdel "$NAME" 2>/dev/null || true

ls /etc/caseweb/*.env >/dev/null 2>&1 || rm -f /usr/local/sbin/cas-uninstall  # 已沒有任何已安裝的系統
printf '\n\033[1;32m已完整移除「%s」。\033[0m\n' "$LABEL"
[ "$KEEP" = y ] && note "資料備份：${B:-（沒有資料）}；每日備份：/var/backups/$NAME"
note "伺服器上的其他系統及網站均不受影響。"
exit 0
