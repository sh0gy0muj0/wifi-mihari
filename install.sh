#!/bin/zsh
# wifi-reconnect.sh を中に入れた「Wi-Fi再接続.app」を ~/Applications に作る。
# スクリプトを書き換えたら、もう一度これを実行すれば反映される。
set -eu

HERE=${0:A:h}
APP="$HOME/Applications/Wi-Fi再接続.app"

mkdir -p "$HOME/Applications"
rm -rf "$APP"

/usr/bin/osacompile -o "$APP" -e '
set scriptPath to POSIX path of (path to me) & "Contents/Resources/wifi-reconnect.sh"
do shell script "/bin/zsh " & quoted form of scriptPath
'

cp "$HERE/wifi-reconnect.sh" "$APP/Contents/Resources/wifi-reconnect.sh"
chmod +x "$APP/Contents/Resources/wifi-reconnect.sh"
/usr/bin/codesign --force --sign - "$APP" 2>/dev/null  # 中身を足したので署名し直す

echo "作成しました: $APP"
echo "ショートカットの「シェルスクリプトを実行」に入れるコマンド:"
echo "  \"\$HOME/Applications/Wi-Fi再接続.app/Contents/Resources/wifi-reconnect.sh\""
