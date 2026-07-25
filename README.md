# フィールド調査記録 — iPhoneアプリ化手順(WebViewラッパー版)

HTMLプロトタイプをそのままiPhoneアプリとして動かすためのSwiftプロジェクト一式です。
GPSはネイティブ(CoreLocation)ブリッジ経由なので、ブラウザ版で効かなかった
現在地取得・GPSログ(航跡)がiPhoneのGPSチップで正しく動きます。

## 同梱ファイル

| ファイル | 役割 |
|---|---|
| `FieldLogApp.swift` | アプリのエントリポイント |
| `ContentView.swift` | WebViewを全画面表示 |
| `WebView.swift` | WKWebView本体(GPSブリッジ / Excelダウンロード / ダイアログ対応) |
| `index.html` | HTMLプロトタイプ(最新版のコピー) |

## セットアップ(約10分)

1. **Xcodeで新規プロジェクト作成**
   - Xcode → `File > New > Project…` → **iOS > App** を選択
   - Product Name: `FieldLog`(任意) / Interface: **SwiftUI** / Language: **Swift**
   - Storage: None(どれでも可。使いません)

2. **生成されたSwiftファイルを差し替え**
   - プロジェクト内の `FieldLogApp.swift`(または`<プロジェクト名>App.swift`)と `ContentView.swift` を削除
   - このフォルダの `FieldLogApp.swift` / `ContentView.swift` / `WebView.swift` をXcodeのプロジェクトナビゲータへドラッグ
   - ダイアログで **「Copy items if needed」にチェック**、Target にチェックが入っていることを確認

3. **index.html を追加**
   - `index.html` を同様にドラッグして追加(Copy items if needed + Target チェック)
   - Target > Build Phases > **Copy Bundle Resources** に `index.html` が入っていればOK

4. **位置情報の許可文言を設定**
   - Target > **Info** タブ → 「Custom iOS Target Properties」で右クリック → Add Row
   - Key: `Privacy - Location When In Use Usage Description`
   - Value: `調査地点のGPS記録・航跡ログに使用します`

5. **実機で実行**
   - Target > **Signing & Capabilities** → Team に自分のApple IDを設定(無料アカウント可)
   - iPhoneをケーブル接続 → iPhone側で「このコンピュータを信頼」
   - iPhoneの `設定 > プライバシーとセキュリティ > デベロッパモード` をON(再起動を求められます)
   - Xcode上部のデバイス選択でiPhoneを選び **▶ Run**
   - 初回起動時は iPhone の `設定 > 一般 > VPNとデバイス管理` で開発者App(自分のApple ID)を「信頼」

## 使い方のポイント

- **Excel出力 / 日報Excel / JSONバックアップ**: 出力すると共有シートが開くので、
  「ファイルに保存」やAirDrop、メール添付などで取り出せます。
- **Excel取込 / JSON復元**: ボタンを押すとiOSのファイル選択が開きます(「ファイル」App内のxlsxを選択)。
- **GPSログ**: 「▶ GPSログ開始」で航跡記録。画面がスリープすると記録が止まるため、
  調査中は画面をつけたままにしてください(常時記録が必要になったらバックグラウンド対応を追加します)。

## 制約(プロトタイプゆえの割り切り)

- **無料Apple IDの場合、7日でアプリの署名が切れます**。切れたらXcodeから再Run(データは消えません)。
- **Excel機能と地図タイルはインターネット接続時のみ**(SheetJS/LeafletをCDNから読むため)。
  記録・GPSログ・履歴閲覧はオフラインで動きます。完全オフライン化したい場合は
  ライブラリJSをローカル同梱に切り替えるので声をかけてください。
- データはアプリ内のWebView領域(localStorage)に保存されます。アプリを削除すると消えるため、
  **定期的にExcel出力かJSONバックアップを推奨**します。

## プロトタイプを更新したら

HTML側を改良したら、新しいHTMLを `index.html` にリネームしてXcode内のファイルと
差し替えて再Runするだけで反映されます(データはlocalStorageに残っているのでそのまま)。
