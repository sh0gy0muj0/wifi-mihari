#!/bin/zsh
# 公衆Wi-Fi（スタバ等）の時間切れ後に、Wi-Fiを入れ直して同意画面を開くスクリプト。
# 常駐はしない。手動で起動したときに1回だけ動く。
# ※ 同意ボタンを押すのは自分。規約の同意そのものを飛ばすものではありません。

set -u

# ---- 設定 ----
CHECK_URL="http://captive.apple.com/hotspot-detect.html"  # Appleの疎通確認ページ（HTTPのまま）
WAIT_IP_SEC=30        # Wi-Fi ON後、IPアドレスが付くまで待つ最大秒数
OFF_SEC=2             # Wi-Fi OFFにしておく秒数

notify() {
  /usr/bin/osascript -e "display notification \"$1\" with title \"Wi-Fi再接続\"" >/dev/null 2>&1
}

# ---- Wi-Fiのデバイス名（en0など）を自動で探す ----
IF=$(/usr/sbin/networksetup -listallhardwareports \
      | /usr/bin/awk '/Hardware Port: (Wi-Fi|AirPort)/{getline; print $2; exit}')
if [[ -z "$IF" ]]; then
  notify "Wi-Fiのデバイスが見つかりません"
  exit 1
fi

# ---- 1. Wi-Fiを OFF → ON ----
notify "Wi-Fiを入れ直しています…"
/usr/sbin/networksetup -setairportpower "$IF" off
sleep "$OFF_SEC"
/usr/sbin/networksetup -setairportpower "$IF" on

# ---- 2. IPアドレスが付くまで待つ（DHCPの完了待ち）----
ip=""
for _ in {1..$WAIT_IP_SEC}; do
  ip=$(/usr/sbin/ipconfig getifaddr "$IF" 2>/dev/null)
  [[ -n "$ip" ]] && break
  sleep 1
done
if [[ -z "$ip" ]]; then
  notify "${WAIT_IP_SEC}秒待ってもつながりませんでした。メニューバーからWi-Fiを選んでください"
  exit 1
fi
sleep 2   # 経路が落ち着くまで少し待つ

# ---- 3. 同意画面が必要か確かめて、必要ならブラウザで開く ----
# ネットに出られる状態なら captive.apple.com は "Success" を返す。
# 同意前は、店のWi-Fiが別のページ（同意画面）に差し替えて返す。
body=$(/usr/bin/curl -s -m 5 "$CHECK_URL" 2>/dev/null)
if [[ "$body" == *"<TITLE>Success</TITLE>"* ]]; then
  notify "もうつながっています（$ip）"
  exit 0
fi

notify "同意画面を開きます"
/usr/bin/open "$CHECK_URL"
exit 0
