#!/bin/zsh
# メニューバー常駐アプリ「Wi-Fi見張り.app」をビルドして ~/Applications に置く。
# main.swift や ../wifi-reconnect.sh を直したら、もう一度これを実行する。
set -eu

HERE=${0:A:h}
APP="$HOME/Applications/Wi-Fi見張り.app"
EXE="WiFiMihari"

# 動いていたら止める
/usr/bin/pkill -x "$EXE" 2>/dev/null || true

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

# Apple シリコンと Intel の両方で動くよう、2つ作って1つにまとめる
TMP=$(mktemp -d)
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target "$arch-apple-macosx13.0" \
    "$HERE/main.swift" -o "$TMP/$arch"
done
/usr/bin/lipo -create "$TMP/arm64" "$TMP/x86_64" -output "$APP/Contents/MacOS/$EXE"
rm -rf "$TMP"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.mujoapps.wifi-mihari</string>
  <key>CFBundleName</key><string>Wi-Fi見張り</string>
  <key>CFBundleDisplayName</key><string>Wi-Fi見張り</string>
  <key>CFBundleExecutable</key><string>$EXE</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocationUsageDescription</key><string>接続中のWi-Fiの名前（SSID）を読み取って、接続先に合わせたアイコンを出すために使います。</string>
  <key>NSLocationWhenInUseUsageDescription</key><string>接続中のWi-Fiの名前（SSID）を読み取って、接続先に合わせたアイコンを出すために使います。</string>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSExceptionDomains</key>
    <dict>
      <key>captive.apple.com</key>
      <dict><key>NSExceptionAllowsInsecureHTTPLoads</key><true/></dict>
    </dict>
  </dict>
</dict>
</plist>
PLIST

cp "$HERE/../wifi-reconnect.sh" "$APP/Contents/Resources/wifi-reconnect.sh"
chmod +x "$APP/Contents/Resources/wifi-reconnect.sh"
/usr/bin/codesign --force --sign - "$APP"

echo "作成しました: $APP"
