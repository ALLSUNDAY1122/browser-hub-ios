# Browser Hub PoC 検証シート

作成: 2026-12-18（ChatGPT共有「ブックマークアプリ開発」のPoC計画に基づく）

## 判定基準（元の計画どおり）

- Safari・Chrome・Braveのうち、少なくとも2つを安定して指定起動できれば本開発へ進む。
- 1つしか安定しない場合は、ウィジェットとブックマーク管理を中心に仕様を変更する。

※ 2026-12-18の一次確認で判明した修正点:
Safari専用の公開URLスキームは存在しない。https URLを開くと端末の「標準ブラウザ」が開く。
そのため判定は「Chrome / Brave の指定起動が安定するか」を主軸にし、
Safariについては「標準ブラウザがSafariの端末で開けるか」と
「アプリ内Safari画面（SFSafariViewController）で代替できるか」を分けて記録する。

## URLスキーム（一次確認済み）

| ブラウザ | 変換方法 | 根拠 |
|---|---|---|
| Chrome | https → `googlechromes://…`、http → `googlechrome://…` | Chromium公式ドキュメント（OpenInChrome） |
| Brave | `brave://open-url?url=<URLエンコード済みURL>` | Brave iOSソース（scheme="brave", host="open-url", query "url"） |
| Firefox | `firefox://open-url?url=<URLエンコード済みURL>` | ブラウザURLスキーム一覧 |
| Edge | https → `microsoft-edge-https://…`、http → `microsoft-edge-http://…` | ブラウザURLスキーム一覧 |
| Safari / 標準 | https URLそのまま（標準ブラウザが開く） | Safari専用スキームなし |
| Safari（アプリ内） | SFSafariViewController | Apple公式 |

前提: `canOpenURL` で検出するには Info.plist の `LSApplicationQueriesSchemes` への宣言が必要
（PoCのInfo.plistに6スキーム宣言済み）。`open` 自体は宣言なしでも試行できるため、PoCでは両方をログに残す。

## PoC-A 検証マトリクス（実機で記入）

各セルに「成功 / 失敗 / 別アプリで開いた / URLが切れた」等を記録する。
2回目以降も安定するかを確認するため、各組み合わせを2回試す。

| URL | 標準ブラウザ | Chrome | Brave | Firefox | Edge | Safari画面（アプリ内） |
|---|---|---|---|---|---|---|
| https://www.google.com/ |  |  |  |  |  |  |
| https://chatgpt.com/ |  |  |  |  |  |  |
| https://www.youtube.com/ |  |  |  |  |  |  |
| https://github.com/ |  |  |  |  |  |  |
| https://www.notion.so/ |  |  |  |  |  |  |
| 日本語URL（ja.wikipedia.org/wiki/ブックマーク） |  |  |  |  |  |  |
| パラメータ付き（google.com/search?q=…&hl=ja） |  |  |  |  |  |  |
| http://example.com/ |  |  |  |  |  |  |
| 未インストールのブラウザで開く | — |  |  |  |  | — |

追加確認:
- [ ] 指定ブラウザが未インストールのとき、無反応で終わらず案内を出せるか（現PoCはログ記録のみ。本開発でApp Store誘導を検討）
- [ ] YouTube / X など、サイト側が自社アプリへ誘導するケースの挙動
- [ ] 標準ブラウザをChromeに設定した状態で「標準ブラウザ」ボタンがChromeを開くことの確認（Safari指定不可の裏付け）

## PoC-B ブックマーク保存

- [ ] 登録（タイトル / URL / 指定ブラウザ / フォルダ）できる
- [ ] アプリ終了後もデータが残る
- [ ] 削除・並び替えができる
- [ ] 登録したブックマークをタップすると指定ブラウザで開く
- [ ] 100件登録しても動作が重くない（本開発前に確認）

## PoC-C 共有メニュー登録（実装済み・実機検証待ち）

Share Extension（BrowserHubShare）を追加済み。Safari / Chrome / Brave の共有から
URLとタイトルを受け取り、App Groups（group.jp.allsunday1122.browserhubpoc）経由で
本体のブックマークへ追加する。保存画面には受け取った形式（public.url / plain-text）を
表示するので、ブラウザごとの差をそのまま記録できる。

| 共有元 | 取得形式 | URL正しい | タイトル正しい | 保存後に一覧へ反映 |
|---|---|---|---|---|
| Safari |  |  |  |  |
| Chrome |  |  |  |  |
| Brave |  |  |  |  |
| Firefox |  |  |  |  |
| X / YouTube アプリ内共有 |  |  |  |  |

- [ ] 共有メニューに「Browser Hubへ保存」が出る（初回は「その他」から有効化が必要な場合あり）
- [ ] 保存後、本体アプリを開くと先頭に追加されている（前面復帰時に再読込）
- [ ] URLが取れない共有（テキストのみ等）でも画面が壊れず、URL欄を手入力して保存できる

前提: 署名前提として Apple Developer ポータルで3つのApp ID
（本体 / .share / .widget）すべてに App Group を有効化すること。

## PoC-D ホーム画面ウィジェット（実装済み・実機検証待ち）

WidgetKit（BrowserHubWidget）で先頭4件を表示する。タップは本体アプリの
ディープリンク（browserhub://open?id=...）経由で指定ブラウザを起動する。
ウィジェットから他アプリのURLスキームは直接開けないため、本体経由が前提。

- [ ] ウィジェット追加画面に「Browser Hub」が出て、小・中サイズで4件表示される
- [ ] タップで指定ブラウザが開く（本体画面が一瞬見えるか、体感速度を記録）
- [ ] ブックマーク追加・削除・並び替え後、ウィジェット表示が更新される
- [ ] 共有メニューから保存した分もウィジェットに反映される
- [ ] 削除済みブックマークの古い表示をタップしても壊れない（何も起きないのが正常）

判定の読み替え: 本体経由でも「ホーム画面から実質1タップ」で指定ブラウザが開けば
PoC-Dは成立。本体画面のちらつきが気になる場合は、本開発で
「ウィジェット→即遷移」の見せ方（起動直後の自動遷移を隠す画面設計）を検討する。

## 実行手順

1. `poc-test-page.html` をiPhoneで開き、Web経由の簡易テストを行う（確認ダイアログが出る場合あり。参考値）。
2. PoCアプリをビルドして実機に入れ、PoC-Aマトリクスを埋める（こちらが正式判定）。
3. アプリ内の「ログを共有」で検証ログを送り、結果をこのシートへ転記する。
4. 判定基準に照らして本開発（MVP）へ進むか、仕様変更するかを決める。
