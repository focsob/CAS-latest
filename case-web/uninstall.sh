#!/usr/bin/env bash
# =====================================================================
# 案件分析系統（Case Analysis System，CAS）移除程式
# 用法：sudo cas-uninstall（或於安裝程式選擇「3. 移除已安裝的隊伍」）
# - 列出此伺服器已安裝的隊伍，詢問移除哪一隊；須輸入隊伍名稱確認
# - 可選擇保留一份資料備份（只限 root 讀取）；其他隊伍及其他網站不受影響
# Copyright by 27456
# =====================================================================
set -uo pipefail
TTY=/dev/tty
note(){ printf '%s\n' "$*"; }
warn(){ printf '\033[1;33m[注意] %s\033[0m\n' "$*"; }
die(){ printf '\033[1;31m[錯誤] %s\033[0m\n' "$*"; exit 1; }
ask(){ local v; read -r -p "$1" v < "$TTY" || true; printf '%s' "$v"; }

printf '\033[1;31m\n  案件分析系統（CAS）　移除已安裝的隊伍\033[0m\n  Copyright by 27456\n\n'
[ "$(id -u)" -eq 0 ] || die "請以管理員權限執行（在指令前加上 sudo）"
[ -r "$TTY" ] || die "未能讀取鍵盤輸入，請於終端機直接執行"
stty sane <"$TTY" 2>/dev/null || true

# ---------- 已安裝的隊伍 ----------
ENVS=(); TEAMS=()
for f in /etc/caseweb/*.env; do
  [ -f "$f" ] || continue
  # shellcheck disable=SC1090
  APPDIR=$( (. "$f"; printf '%s' "${APPDIR:-}") )
  [ -n "$APPDIR" ] || continue
  t=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1])).get("team",""))' "$APPDIR/data/config.json" 2>/dev/null || true)
  ENVS+=("$f"); TEAMS+=("${t:-$(basename "$f" .env)}")
done
[ ${#ENVS[@]} -gt 0 ] || die "此伺服器未有已安裝的隊伍"

note "此伺服器已安裝的隊伍："
for i in "${!ENVS[@]}"; do
  # shellcheck disable=SC1090
  info=$( (. "${ENVS[$i]}"; printf '%s（網址 %s，網頁埠 %s，資料 %s）' "$NAME" "${DOMAIN:-?}" "${HPORT:-?}" "${APPDIR:-?}") )
  note "  $((i + 1)). ${TEAMS[$i]}　$info"
done
while :; do
  n=$(ask "請選擇要移除的隊伍（1 至 ${#ENVS[@]}；直接按 Enter 取消）：")
  [ -z "$n" ] && { note "已取消，沒有移除任何隊伍"; exit 0; }
  [[ "$n" =~ ^[0-9]+$ ]] && [ "$n" -ge 1 ] && [ "$n" -le ${#ENVS[@]} ] && break
  note "請輸入 1 至 ${#ENVS[@]}"
done
ENVF="${ENVS[$((n - 1))]}"; TEAM="${TEAMS[$((n - 1))]}"
# shellcheck disable=SC1090
. "$ENVF"
: "${NAME:?}" "${APPDIR:?}"
WEB="${WEB:-nginx}"; TLS="${TLS:-none}"; DOMAIN="${DOMAIN:-}"; CERT_DIR="${CERT_DIR:-/etc/caseweb/certs/$NAME}"

printf '\n\033[1;31m將會移除隊伍「%s」：停止系統、刪除程式、網站設定及所有案件資料。此動作無法復原。\033[0m\n' "$TEAM"
c=$(ask "如確定移除，請輸入隊伍名稱「$TEAM」：")
[ "$c" = "$TEAM" ] || { note "名稱不符，已取消，沒有移除任何資料"; exit 0; }
KEEP=y
while :; do
  KEEP=$(ask "是否保留一份資料備份（只限管理員讀取）？（y／n，預設 y）："); KEEP=${KEEP:-y}
  case "$KEEP" in y|Y|是) KEEP=y; break ;; n|N|否) KEEP=n; break ;; esac; note "請輸入 y 或 n"
done

# ---------- 備份 ----------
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

# ---------- 網站設定 ----------
note "移除網站設定"
if [ "$WEB" = caddy ] && [ -f /etc/caddy/Caddyfile ]; then
  SITE="/etc/caddy/$NAME.caddy"
  cp -a /etc/caddy/Caddyfile "/etc/caddy/Caddyfile.before-remove-$NAME"
  grep -vxF "import $SITE" /etc/caddy/Caddyfile > /etc/caddy/Caddyfile.tmp && cat /etc/caddy/Caddyfile.tmp > /etc/caddy/Caddyfile
  rm -f /etc/caddy/Caddyfile.tmp "$SITE" "$SITE.prev" "/etc/caddy/Caddyfile.prev-$NAME"
  if caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile >/dev/null 2>&1; then systemctl reload caddy 2>/dev/null || true
  else warn "Caddy 設定未能通過檢查，請檢查 /etc/caddy/Caddyfile（移除前的設定：/etc/caddy/Caddyfile.before-remove-$NAME）"; fi
else
  rm -f "/etc/nginx/sites-enabled/$NAME" "/etc/nginx/sites-available/$NAME" "/etc/nginx/sites-available/$NAME.prev"
  if command -v nginx >/dev/null; then nginx -t >/dev/null 2>&1 && systemctl reload nginx 2>/dev/null || warn "nginx 設定未能通過檢查，請執行 nginx -t"; fi
fi

# ---------- 憑證 ----------
rm -rf "$CERT_DIR" "/etc/letsencrypt/renewal-hooks/deploy/$NAME.sh" "/etc/caseweb/cloudflare-$NAME.ini"
if [ "$TLS" = cloudflare ] && [ -n "$DOMAIN" ] && command -v certbot >/dev/null && ! grep -qsx "DOMAIN=$DOMAIN" $(ls /etc/caseweb/*.env 2>/dev/null | grep -vxF "$ENVF"); then
  certbot delete -n --cert-name "$DOMAIN" >/dev/null 2>&1 || true
fi

# ---------- 程式及資料 ----------
note "刪除程式及資料"
rm -f "$ENVF"
[ "$KEEP" = y ] || rm -rf "/var/backups/$NAME"
case "$APPDIR" in /opt/?*) rm -rf "$APPDIR" ;; *) warn "資料夾 $APPDIR 不在 /opt 之下，為安全起見未有刪除，請自行刪除" ;; esac
id "$NAME" >/dev/null 2>&1 && userdel "$NAME" 2>/dev/null || true

ls /etc/caseweb/*.env >/dev/null 2>&1 || rm -f /usr/local/sbin/cas-uninstall  # 已沒有任何隊伍
printf '\n\033[1;32m已移除隊伍「%s」。\033[0m\n' "$TEAM"
[ "$KEEP" = y ] && note "資料備份：${B:-（沒有資料）}；每日備份：/var/backups/$NAME"
note "伺服器上的其他隊伍及網站不受影響。"
exit 0
