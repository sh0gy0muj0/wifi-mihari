# Wi-Fi見張り

スタバなどの公衆Wi-Fiは、1時間くらいで時間切れになります。
しかもWi-Fiのマークはついたままなので、ページが開かなくなってから気づきます。
これは、その時間切れを見張るMacのメニューバーアプリです。

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/states-dark.png">
  <img src="docs/states-light.png" alt="状態ごとのアイコン" width="520">
</picture>

左から: ネットにつながっている / 時間切れ（同意画面待ち） / 切断 / 同じ3つをスタバで

## やること

- 30秒おきに、ネットに本当に出られるかを確かめる。Wi-Fiが切り替わったときとスリープから戻ったときも確かめる
- 時間切れや切断になったら通知する。通知をクリックすると、Wi-Fiを入れ直して同意画面を開く
- つないでいるWi-Fiで、アイコンが変わる（カフェ、駅、空港など）
- 制限時間がわかっているWi-Fiなら、残り時間を出す。残り10分を切るとメニューバーにも出し、5分前に通知する
- 暗号化されていないWi-Fiにつないだら、1回知らせる

同意ボタンは自分で押します。規約への同意を自動で済ませる機能はありませんし、入れる予定もありません。

## 入れ方

ビルド済みのアプリは配っていません（Appleの公証を通していないので、配っても「開けません」と止められます）。ソースからビルドしてください。

必要なもの: macOS 13以降、Xcode または Command Line Tools（`xcode-select --install`）

```sh
git clone https://github.com/sh0gy0muj0/wifi-mihari.git
cd wifi-mihari
./menubar/build.sh
open ~/Applications/Wi-Fi見張り.app
```

`~/Applications/Wi-Fi見張り.app` ができます。Apple シリコンと Intel のどちらでも動きます。

初回に2つ許可を求められます。

- **通知**: 時間切れを知らせるため
- **位置情報**: macOSは、位置情報の許可がないアプリにはWi-Fiの名前（SSID）を教えてくれません。許可しなくても見張りと通知は動きますが、アイコンは地球儀のままで、残り時間も出ません。位置情報そのものは使っていませんし、どこにも送りません

Macの起動時に立ち上げたいときは、メニューの「ログイン時に起動」にチェックを入れてください。

アイコンがメニューバーに見当たらないときは、ノッチの裏に隠れているかもしれません。⌘キーを押しながらほかのアイコンをドラッグすると並べ替えられます。

### 再接続だけ欲しい場合

常駐させずに、押したときだけ「Wi-Fiを入れ直す → 同意画面を開く」をするアプリも作れます。

```sh
./install.sh
```

`~/Applications/Wi-Fi再接続.app` ができるので、Dockに置いてください。ショートカットアプリの「シェルスクリプトを実行」から呼べば、メニューバーにも置けます。

```sh
"$HOME/Applications/Wi-Fi再接続.app/Contents/Resources/wifi-reconnect.sh"
```

## 対応している公衆Wi-Fi

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/places-dark.png">
  <img src="docs/places-light.png" alt="場所ごとのアイコン" width="660">
</picture>

| アイコン | 接続先 | SSID（この文字を含めば当たり） | 制限時間 |
|---|---|---|---|
| コーヒーカップ | スターバックス | `STARBUCKS` | 60分 |
| | タリーズ | `tullys` | なし |
| | ドトール・エクセルシオール | `DOUTOR` | 60分 |
| | コメダ珈琲 | `Komeda` | 60分 |
| | カフェ・ベローチェ | `veloce` | 60分 |
| 紙袋とドリンク | マクドナルド | `MCD-FREE` | 60分 |
| ナイフとフォーク | すかいらーく（ガストなど） | `SK.GROUP` | 不明 |
| お店 | ローソン | `LAWSON` | 60分 |
| 新幹線 | 東海道・山陽・九州新幹線 | `Shinkansen` | 30分 |
| 電車 | JR東日本 | `JR-EAST` | 180分 |
| | 都営地下鉄 | `Toei_Subway` | 180分 |
| | 東京メトロ（2026年7月から休止中） | `Metro_Free` | 不明 |
| 飛行機 | 羽田空港 / 成田空港 | `HANEDA` / `NARITA` | 不明 |

どれにも当たらないWi-Fiでは地球儀になります。

SSIDと制限時間は、2026年12月に各社の案内やまとめ記事で調べたものです。変わっていたら教えてください。足したいときは、`menubar/main.swift` の先頭にある `ssidIcons` に1行足して、`build.sh` を実行し直します。

## 仕組み

- `http://captive.apple.com/hotspot-detect.html` を取りにいきます。`Success` が返ればつながっている、別のページやリダイレクトが返れば同意画面待ち、エラーなら切断と判断します
- 一瞬の途切れで通知しないよう、悪くなったときは5秒後にもう一度確かめます。スリープ中と、復帰してから20秒の間は判断しません
- 残り時間は、「同意画面待ち」から「つながっている」に変わった時刻を同意した時刻として計算しています。アプリを入れる前からつながっていたときは、残りは出せません
- 再接続は、`networksetup` でWi-Fiをオフにしてからオンにしているだけです。管理者パスワードは要りません。中身は `wifi-reconnect.sh` です

### 動作確認用モード

お店に行かなくても表示を確かめられるよう、環境変数で接続先を偽装できます。このモードでは通知を出さず、ログだけを書きます。

```sh
MIHARI_FAKE_SSID=at_STARBUCKS_Wi2 MIHARI_FAKE_START_MIN_AGO=56 MIHARI_FAKE_OPEN=1 \
  ~/Applications/Wi-Fi見張り.app/Contents/MacOS/WiFiMihari
```

## 正直なところ

- 作者もまだ、全部のお店では試せていません
- 似たアプリはすでにあります。[NetCheck](https://github.com/uxvic/NetCheck) や [Foghorn](https://github.com/Jubblin/Foghorn) は、通信速度や原因の切り分けまでやってくれます。こちらが勝っているのは、日本の公衆Wi-Fiを見分けることと、残り時間を出すことくらいです

## ライセンス

MIT
