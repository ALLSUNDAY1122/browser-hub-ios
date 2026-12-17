# Browser Hub PoC（ブラウザ横断ブックマークアプリ）

iPhoneでSafari以外のブラウザ（Chrome / Braveなど）のブックマークをホーム画面アイコンとして残せない問題を解消し、
ブックマークを一元管理してサイトごとに指定ブラウザで開けるアプリの技術検証用PoC。

元の計画: ChatGPT共有「ブックマークアプリ開発」（2026-12-18共有）
https://chatgpt.com/share/6b24523a-4b00-83ec-a8ae-ff36ea8e58c3

## このPoCで検証すること

- PoC-A（実装済み）: Safari / Chrome / Brave / Firefox / Edge を指定して安定起動できるか
- PoC-B（実装済み）: ブックマーク保存（タイトル / URL / 指定ブラウザ / フォルダ）、削除・並び替え、永続化
- PoC-C（実装済み）: 共有メニューから登録（Share Extension。受け取った形式を表示してブラウザ差を記録できる）
- PoC-D（実装済み）: ホーム画面ウィジェットから起動（WidgetKit。本体アプリのディープリンク経由）

判定基準: Chrome / Brave の指定起動が安定すれば本開発へ進む。
（Safari専用スキームは存在しないため、Safariは「標準ブラウザ」と「アプリ内Safari画面」で分けて評価する。詳細は VERIFICATION.md）

## 構成

- `Shared/BookmarkShared.swift` — 全ターゲット共有（ブラウザ定義、URL変換の純粋関数、App Groups保存、ウィジェット用ディープリンク）
- `BrowserHubPoC/BrowserLauncher.swift` — ブラウザ起動の実行部（canOpenURL / open）
- `BrowserHubPoC/BookmarkStore.swift` — ブックマーク保存（App Groups共有、変更時にウィジェット更新）
- `BrowserHubPoC/ContentView.swift` — PoC画面（起動ボタン、検証用URL、ブックマーク、検証ログ共有）
- `BrowserHubPoC/Info.plist` — LSApplicationQueriesSchemes と browserhub スキーム宣言済み
- `BrowserHubShare/ShareViewController.swift` — PoC-C 共有メニュー登録
- `BrowserHubWidget/BrowserHubWidget.swift` — PoC-D ホーム画面ウィジェット（先頭4件）
- `BrowserHubPoCTests/BrowserLauncherTests.swift` — URL変換とディープリンクの単体テスト
- `project.yml` — XcodeGen定義
- `VERIFICATION.md` — 実機検証シート
- `poc-test-page.html` — ビルド前にiPhoneで試せるWeb簡易テスト

## ビルド手順（既存アプリと同じ流れ）

1. GitHubにリポジトリを作成し、このフォルダをpushする
2. Codemagicに登録し、XcodeGenでプロジェクト生成 → ビルド → TestFlight配信
3. 実機で VERIFICATION.md のマトリクスを埋める
4. アプリ内「ログを共有」で検証ログを送る

Bundle ID（仮）: `jp.allsunday1122.browserhubpoc`（共有: `.share`、ウィジェット: `.widget`）

署名前提: Apple Developer ポータルで3つのApp IDすべてに App Group
`group.jp.allsunday1122.browserhubpoc` を有効化すること（entitlements済み）。
未有効化だと共有メニューとウィジェットが本体データを読めない。

## 本開発（MVP）への接続

PoC判定が通れば、元の計画どおり以下へ進む:
ホーム（一覧・検索・フォルダ切替）/ 追加・編集 / ブラウザ選択 / 設定（既定ブラウザ、書き出し・読み込み）/
ウィジェット設定、共有メニュー登録、長押しでブラウザ変更。
収益化案は買い切り980円（無料版は登録12件・フォルダ2個まで）が元の計画。
