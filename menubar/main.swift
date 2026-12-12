// Wi-Fi見張り: メニューバーに常駐して、ネットにつながっているかを30秒ごとに確かめる。
// 切れた / 公衆Wi-Fiの時間切れ（同意画面待ち）になったら通知を出す。
import Cocoa
import Network
import UserNotifications
import ServiceManagement
import CoreWLAN
import CoreLocation

// 接続先（SSID）ごとのアイコンと、1回の同意で使える時間（分。nil は制限なし・不明）。
// SSIDにこの文字が含まれていたら当たり（大文字小文字は区別しない）。上から順に見て、最初に当たったものを使う。
// アイコン名は SF Symbols（Apple純正のアイコン集）の名前。増やしたいときはここに1行足して build.sh を実行する。
// SSIDと制限時間は2026年12月時点で調べたもの（変わることがある）。
let ssidIcons: [(match: String, symbol: String, label: String, limit: Int?)] = [
    // カフェ
    ("STARBUCKS",   "cup.and.saucer.fill", "スターバックス", 60),          // at_STARBUCKS_Wi2 / espresso_STARBUCKS
    ("tullys",      "cup.and.saucer.fill", "タリーズ", nil),               // tullys_Wi-Fi（制限なし）
    ("DOUTOR",      "cup.and.saucer.fill", "ドトール", 60),                // DOUTOR_FREE_Wi-Fi（エクセルシオールも）
    ("Komeda",      "cup.and.saucer.fill", "コメダ珈琲", 60),              // Komeda_Wi-Fi
    ("veloce",      "cup.and.saucer.fill", "カフェ・ベローチェ", 60),      // veloce_free_wifi（1日6回まで）
    // ファストフード・ファミレス
    ("MCD-FREE",    "takeoutbag.and.cup.and.straw.fill", "マクドナルド", 60), // 00_MCD-FREE-WIFI
    ("SK.GROUP",    "fork.knife",          "すかいらーく（ガスト等）", nil),   // .Wi2_Free_at_[SK.GROUP]
    // コンビニ
    ("LAWSON",      "storefront.fill",     "ローソン", 60),                // LAWSON_Free_Wi-Fi（1日5回まで）
    // 新幹線・駅・地下鉄
    ("Shinkansen",  "train.side.front.car", "新幹線", 30),                 // Shinkansen_Free_Wi-Fi（30分ごとに再ログイン）
    ("JR-EAST",     "tram.fill",           "JR東日本", 180),               // JR-EAST_FREE_Wi-Fi（駅・東北新幹線など）
    ("Toei_Subway", "tram.fill",           "都営地下鉄", 180),             // Toei_Subway_Free_Wi-Fi
    ("Metro_Free",  "tram.fill",           "東京メトロ", nil),             // Metro_Free_Wi-Fi（2026年7月から休止中）
    // 空港
    ("HANEDA",      "airplane",            "羽田空港", nil),               // HANEDA-FREE-WIFI
    ("NARITA",      "airplane",            "成田空港", nil),               // FreeWiFi-NARITA
]

// 動作確認用: 環境変数で接続先や経過時間を偽装できる（このときは通知を出さずログだけ書く）
let fakeEnv = ProcessInfo.processInfo.environment
let fakeSSID = fakeEnv["MIHARI_FAKE_SSID"]

enum NetState { case unknown, online, captive, offline }

// リダイレクトを追わない（同意画面へ飛ばされた時点で「時間切れ」と判断するため）
final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate, CLLocationManagerDelegate {
    let checkURL = URL(string: "http://captive.apple.com/hotspot-detect.html")!
    let interval: TimeInterval = 30          // 確認の間隔（秒）

    var statusItem: NSStatusItem!
    let stateItem = NSMenuItem(title: "確認中…", action: nil, keyEquivalent: "")
    let ssidItem = NSMenuItem(title: "接続先: —", action: nil, keyEquivalent: "")
    let locationItem = NSMenuItem(title: "接続先の名前を出すには位置情報の許可が必要です…", action: #selector(openLocationSettings), keyEquivalent: "")
    let timeItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
    let secItem = NSMenuItem(title: "⚠︎ このWi-Fiは暗号化されていません", action: nil, keyEquivalent: "")
    let loginItem = NSMenuItem(title: "ログイン時に起動", action: #selector(toggleLogin), keyEquivalent: "")
    let locationManager = CLLocationManager()
    var ssid: String?
    var state: NetState = .unknown
    var pending: NetState?
    var pendingCount = 0
    var checking = false
    var reconnectingUntil = Date.distantPast // 自分で再接続している間は通知しない
    var graceUntil = Date.distantPast        // スリープ中と復帰直後は「悪くなった」と判断しない
    var isOpenNetwork = false
    // 同意した時刻（残り時間の計算用）。アプリを再起動しても消えないよう保存する
    var sessionSSID: String? = UserDefaults.standard.string(forKey: "session.ssid")
    var sessionStart: Date? = UserDefaults.standard.object(forKey: "session.start") as? Date
    var warnedSoon = UserDefaults.standard.bool(forKey: "session.warnedSoon")
    var timer: Timer?
    let monitor = NWPathMonitor()
    let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        cfg.timeoutIntervalForRequest = 6
        cfg.waitsForConnectivity = false
        return URLSession(configuration: cfg, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func applicationDidFinishLaunching(_ n: Notification) {
        // 新しいアイコンは左端に足されるので、ノッチ付きMacだとノッチの裏に隠れやすい。
        // 初回だけ右寄り（右端から約200pt）に置く。あとで⌘ドラッグで動かした位置は覚えておく。
        let posKey = "NSStatusItem Preferred Position wifi-mihari"
        if UserDefaults.standard.object(forKey: posKey) == nil {
            UserDefaults.standard.set(200.0, forKey: posKey)
        }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.autosaveName = "wifi-mihari"
        statusItem.behavior = []   // ⌘ドラッグで外へ出しても消えないようにする
        setIcon(.unknown)

        let menu = NSMenu()
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        ssidItem.isEnabled = false
        menu.addItem(ssidItem)
        timeItem.isEnabled = false
        timeItem.isHidden = true
        menu.addItem(timeItem)
        secItem.isEnabled = false
        secItem.isHidden = true
        menu.addItem(secItem)
        locationItem.target = self
        locationItem.isHidden = true
        menu.addItem(locationItem)
        menu.addItem(.separator())
        add(menu, "再接続して同意画面を開く", #selector(reconnect), "r")
        add(menu, "同意画面だけ開く", #selector(openPortal), "o")
        add(menu, "今すぐ確認", #selector(checkNow), "")
        menu.addItem(.separator())
        loginItem.target = self
        menu.addItem(loginItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "終了", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        updateLoginItem()

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let action = UNNotificationAction(identifier: "reconnect", title: "再接続", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: "down", actions: [action], intentIdentifiers: [], options: [])
        ])
        center.requestAuthorization(options: [.alert, .sound]) { ok, err in
            log("通知の許可: \(ok) \(err?.localizedDescription ?? "")")
        }

        // macOSでは、位置情報の許可がないとSSID（接続先の名前）が読めない
        locationManager.delegate = self
        locationManager.requestWhenInUseAuthorization()

        // Wi-Fiの切り替わり・スリープ復帰・一定間隔で確認する
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.check() }
        }
        monitor.start(queue: .global())
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(willSleep), name: NSWorkspace.willSleepNotification, object: nil)
        ws.addObserver(self, selector: #selector(didWake), name: NSWorkspace.didWakeNotification, object: nil)
        if let m = fakeEnv["MIHARI_FAKE_START_MIN_AGO"], let mins = Double(m), let fakeSSID {
            sessionSSID = fakeSSID
            sessionStart = Date().addingTimeInterval(-mins * 60)
            warnedSoon = false
        }
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in self?.check() }
        check()
    }

    func add(_ menu: NSMenu, _ title: String, _ sel: Selector, _ key: String) {
        let item = NSMenuItem(title: title, action: sel, keyEquivalent: key)
        item.target = self
        menu.addItem(item)
    }

    // MARK: - 確認

    @objc func checkNow() { check() }

    // スリープ中〜復帰後20秒は、Wi-Fiのつなぎ直し中なので「切れた」と判断しない
    @objc func willSleep() {
        graceUntil = .distantFuture
        log("スリープに入ります")
    }

    @objc func didWake() {
        graceUntil = Date().addingTimeInterval(20)
        log("スリープから戻りました（20秒は様子見）")
        check()
        DispatchQueue.main.asyncAfter(deadline: .now() + 21) { self.check() }
    }

    func check() {
        refreshSSID()
        updateRemaining()
        if checking { return }
        checking = true
        var req = URLRequest(url: checkURL)
        req.httpShouldHandleCookies = false
        session.dataTask(with: req) { data, _, err in
            let result: NetState
            if err != nil {
                result = .offline
            } else if let d = data, let body = String(data: d, encoding: .utf8),
                      body.contains("<TITLE>Success</TITLE>") {
                result = .online
            } else {
                result = .captive   // 別のページ（同意画面）やリダイレクトが返ってきた
            }
            DispatchQueue.main.async {
                self.checking = false
                self.apply(result)
            }
        }.resume()
    }

    func apply(_ r: NetState) {
        log("確認結果: \(r)")
        if r == state { pending = nil; return }

        if r != .online && state != .unknown && Date() < graceUntil {
            log("スリープ復帰直後なので、まだ切り替えない")
            return
        }

        // 一瞬の途切れで通知しないよう、悪くなった時は5秒後にもう一度確かめてから切り替える
        if r != .online && state != .unknown {
            if pending == r { pendingCount += 1 } else { pending = r; pendingCount = 1 }
            if pendingCount < 2 {
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.check() }
                return
            }
        }

        let old = state
        state = r
        pending = nil
        // 同意画面待ち → つながった、になったら、そこを同意した時刻とする
        if old == .captive && r == .online { startSession() }
        setIcon(r)
        updateRemaining()

        guard old != .unknown, Date() > reconnectingUntil else { return }
        switch r {
        case .captive:
            notify("Wi-Fiの時間切れです", "クリックで再接続して同意画面を開きます", down: true)
        case .offline:
            notify("ネットワークが切れました", "クリックで再接続を試します", down: true)
        case .online:
            notify("つながりました", "", down: false)
        case .unknown:
            break
        }
    }

    func setIcon(_ s: NetState) {
        let place = self.place()
        // システムのWi-Fiマークと見分けやすいよう、ふだんは地球儀。状態は右下のバッジで出す
        let base = place?.symbol ?? "globe.asia.australia"
        let text: String
        let img: NSImage?
        switch s {
        case .unknown: text = "確認中…";                 img = makeIcon(base, badge: nil)
        case .online:  text = "つながっています";         img = makeIcon(base, badge: nil)
        case .captive: text = "時間切れ（同意画面待ち）"; img = makeIcon(base, badge: "exclamationmark.circle.fill")
        case .offline: text = "つながっていません";       img = makeIcon(base, badge: "xmark.circle.fill")
        }
        statusItem.button?.image = img
        statusItem.button?.alphaValue = (s == .unknown) ? 0.4 : 1.0
        let where_ = place?.label ?? ssid ?? "Wi-Fi"
        statusItem.button?.toolTip = "\(where_): \(text)"
        stateItem.title = text
        if let ssid {
            ssidItem.title = place != nil ? "接続先: \(place!.label)（\(ssid)）" : "接続先: \(ssid)"
        } else {
            ssidItem.title = "接続先: —"
        }
    }

    // メニューバー用のアイコンを作る。badge にアイコン名を渡すと、右下に赤いバッジとして重ねる。
    func makeIcon(_ name: String, badge: String?) -> NSImage? {
        let cfg = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        guard let base = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(cfg) else { return nil }
        guard let badge else {
            base.isTemplate = true   // メニューバーの明暗に合わせて白黒が自動で切り替わる
            return base
        }
        let size = NSSize(width: max(base.size.width, 18) + 5, height: 18)
        let img = NSImage(size: size, flipped: false) { rect in
            // 本体はメニューバーの文字色、バッジは赤
            let tinted = base.withSymbolConfiguration(.init(paletteColors: [.labelColor])) ?? base
            let bs = tinted.size
            tinted.draw(in: NSRect(x: 0, y: (rect.height - bs.height) / 2, width: bs.width, height: bs.height))
            let bcfg = NSImage.SymbolConfiguration(pointSize: 9, weight: .bold)
                .applying(.init(paletteColors: [.white, .systemRed]))
            if let b = NSImage(systemSymbolName: badge, accessibilityDescription: nil)?
                .withSymbolConfiguration(bcfg) {
                b.draw(in: NSRect(x: rect.width - b.size.width, y: 0, width: b.size.width, height: b.size.height))
            }
            return true
        }
        img.isTemplate = false
        return img
    }

    // MARK: - 接続先の名前（SSID）

    func refreshSSID() {
        let st = locationManager.authorizationStatus
        let allowed = !(st == .notDetermined || st == .denied || st == .restricted)
        locationItem.isHidden = allowed || st == .notDetermined
        let iface = CWWiFiClient.shared().interface()
        let new = fakeSSID ?? (allowed ? iface?.ssid() : nil)
        guard new != ssid else { return }
        ssid = new
        log("接続先: \(new ?? "(不明)")")

        // 別のWi-Fiに移ったら、残り時間の記録は捨てる（Wi-Fiが一瞬切れて名前が空になっただけなら残す）
        if let new, let s = sessionSSID, s != new { clearSession() }

        // 暗号化なしのWi-Fiなら知らせる（同じWi-Fiには24時間に1回まで）
        if fakeSSID != nil {
            isOpenNetwork = fakeEnv["MIHARI_FAKE_OPEN"] == "1"
        } else if let sec = iface?.security() {
            isOpenNetwork = (new != nil && sec == CWSecurity.none)
        } else {
            isOpenNetwork = false
        }
        secItem.isHidden = !isOpenNetwork
        if isOpenNetwork, let new { warnOpenNetwork(new) }

        setIcon(state)
        updateRemaining()
    }

    func warnOpenNetwork(_ name: String) {
        var warned = UserDefaults.standard.dictionary(forKey: "openWarned") as? [String: Date] ?? [:]
        if let last = warned[name], Date().timeIntervalSince(last) < 24 * 3600 { return }
        warned[name] = Date()
        UserDefaults.standard.set(warned, forKey: "openWarned")
        let label = place()?.label ?? name
        notify("このWi-Fiは暗号化されていません",
               "\(label): https のサイトは中身が守られますが、それ以外の通信はのぞかれるおそれがあります",
               down: false, id: "wifi-open")
    }

    // MARK: - 残り時間

    func place() -> (match: String, symbol: String, label: String, limit: Int?)? {
        ssidIcons.first { m in ssid?.localizedCaseInsensitiveContains(m.match) == true }
    }

    func startSession() {
        guard let ssid else { return }
        sessionSSID = ssid
        sessionStart = Date()
        warnedSoon = false
        saveSession()
        log("同意した時刻を記録: \(ssid)")
    }

    func clearSession() {
        sessionSSID = nil
        sessionStart = nil
        warnedSoon = false
        saveSession()
    }

    func saveSession() {
        let d = UserDefaults.standard
        d.set(sessionSSID, forKey: "session.ssid")
        d.set(sessionStart, forKey: "session.start")
        d.set(warnedSoon, forKey: "session.warnedSoon")
    }

    // 残り時間をメニューに出す。残り10分を切ったらメニューバーにも出し、5分前に通知する
    func updateRemaining() {
        var menuText: String?
        var barText = ""
        if state == .online, let p = place(), let limit = p.limit {
            if let start = sessionStart, sessionSSID == ssid {
                let left = Int(ceil(Double(limit) - Date().timeIntervalSince(start) / 60))
                if left > 0 {
                    menuText = "残り 約\(left)分（\(limit)分で切れます）"
                    if left <= 10 { barText = "\(left)分" }
                    if left <= 5 && !warnedSoon {
                        warnedSoon = true
                        saveSession()
                        notify("あと\(left)分ほどでWi-Fiが切れます",
                               "\(p.label)の制限時間（\(limit)分）がもうすぐです。キリのいいところで保存を",
                               down: false, id: "wifi-soon")
                    }
                } else {
                    menuText = "そろそろ時間切れのはずです（\(limit)分制限）"
                }
            } else {
                menuText = "\(limit)分で切れます（同意した時刻が不明なので残りは出せません）"
            }
        }
        timeItem.title = menuText ?? ""
        timeItem.isHidden = (menuText == nil)
        if statusItem.button?.title != barText {
            statusItem.button?.title = barText
            statusItem.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
            statusItem.button?.imagePosition = .imageLeft
            if !barText.isEmpty { log("メニューバー表示: \(barText)") }
        }
        if let menuText { log("残り時間: \(menuText)") }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        log("位置情報の許可: \(manager.authorizationStatus.rawValue)")
        DispatchQueue.main.async { self.refreshSSID() }
    }

    @objc func openLocationSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices")!)
    }

    // MARK: - 通知

    func notify(_ title: String, _ body: String, down: Bool, id: String = "wifi-state") {
        log("通知: \(title) / \(body)")
        if fakeSSID != nil { return }   // 動作確認中は通知を出さない
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = .default
        if down { c.categoryIdentifier = "down" }
        let req = UNNotificationRequest(identifier: id, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let isDown = response.notification.request.content.categoryIdentifier == "down"
        let clicked = response.actionIdentifier == UNNotificationDefaultActionIdentifier
            || response.actionIdentifier == "reconnect"
        if isDown && clicked { DispatchQueue.main.async { self.reconnect() } }
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    // MARK: - 操作

    @objc func reconnect() {
        guard let path = Bundle.main.path(forResource: "wifi-reconnect", ofType: "sh") else {
            openPortal(); return
        }
        reconnectingUntil = Date().addingTimeInterval(45)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = [path]
        p.terminationHandler = { _ in
            DispatchQueue.main.async { self.check() }
        }
        do { try p.run() } catch { log("再接続スクリプトを起動できません: \(error)") }
    }

    @objc func openPortal() {
        NSWorkspace.shared.open(checkURL)
    }

    @objc func toggleLogin() {
        let svc = SMAppService.mainApp
        do {
            if svc.status == .enabled { try svc.unregister() } else { try svc.register() }
        } catch {
            let a = NSAlert()
            a.messageText = "ログイン項目を変更できませんでした"
            a.informativeText = "システム設定 → 一般 → ログイン項目 から追加してください。\n(\(error.localizedDescription))"
            a.runModal()
        }
        updateLoginItem()
    }

    func updateLoginItem() {
        loginItem.state = (SMAppService.mainApp.status == .enabled) ? .on : .off
    }
}

func log(_ s: String) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    FileHandle.standardError.write("[\(f.string(from: Date()))] \(s)\n".data(using: .utf8)!)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)   // Dockには出さない
app.run()
