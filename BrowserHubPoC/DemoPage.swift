import Foundation

/// 審査用デモページ。
/// プロファイルごとに保存データ（localStorage・Cookie）が分かれることを、
/// 外部サイトや実アカウントに頼らず確認できるようにする。
/// HTMLはアプリに埋め込み、固定のbaseURLで読み込む。
/// 保存先は読み込んだタブのプロファイルのデータストアになるため、
/// プロファイルを切り替えて同じデモを開くと、保存値が分かれていることが見える。
enum DemoPage {
    /// デモページの固定URL（実在しないホスト。読み込みは loadHTMLString で行う）。
    static let baseURLString = "https://example.invalid/demo"

    static var baseURL: URL {
        // 固定文字列のため常に成功する
        URL(string: baseURLString)!
    }

    static let html = """
    <!DOCTYPE html>
    <html lang="ja">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>分離デモ</title>
    <style>
      body { font-family: -apple-system, sans-serif; margin: 24px; line-height: 1.6; color: #1c1c1e; }
      h1 { font-size: 20px; }
      button { display: block; width: 100%; padding: 14px; margin: 10px 0; font-size: 16px;
               border-radius: 10px; border: 1px solid #c7c7cc; background: #f2f2f7; }
      button.primary { background: #007aff; color: #fff; border-color: #007aff; }
      .value { background: #f2f2f7; border-radius: 10px; padding: 12px 16px; margin: 16px 0; }
      .value b { font-size: 18px; }
      p.note { color: #636366; font-size: 14px; }
    </style>
    </head>
    <body>
    <h1>分離デモ</h1>
    <p>このページは、プロファイルごとにログイン状態の保存先が分かれることを確認するためのデモです。</p>
    <p>下のボタンで「ログイン」すると、このプロファイルの保存領域（localStorageとCookie）にアカウント名が保存されます。別のプロファイルに切り替えて同じデモを開くと、保存値はプロファイルごとに分かれています。</p>

    <div class="value">
      現在の保存値（localStorage）：<b id="lsValue">未ログイン</b><br>
      現在の保存値（Cookie）：<b id="cookieValue">未ログイン</b>
    </div>

    <button class="primary" onclick="loginAs('demo-a')">demo-a でログイン</button>
    <button class="primary" onclick="loginAs('demo-b')">demo-b でログイン</button>
    <button onclick="logout()">ログアウト（保存値を消す）</button>

    <p class="note">確認のしかた：1つ目のプロファイルで demo-a でログイン → ホームに戻り、別のプロファイルでこのデモを開く（未ログインと表示される）→ demo-b でログイン → 最初のプロファイルに戻ると demo-a のまま残っています。</p>

    <script>
      function readCookie() {
        var parts = document.cookie.split(';');
        for (var i = 0; i < parts.length; i++) {
          var pair = parts[i].trim().split('=');
          if (pair[0] === 'demoAccount') { return decodeURIComponent(pair[1] || ''); }
        }
        return '';
      }
      function refresh() {
        var ls = localStorage.getItem('demoAccount') || '';
        var ck = readCookie();
        document.getElementById('lsValue').textContent = ls ? ls : '未ログイン';
        document.getElementById('cookieValue').textContent = ck ? ck : '未ログイン';
      }
      function loginAs(name) {
        localStorage.setItem('demoAccount', name);
        document.cookie = 'demoAccount=' + encodeURIComponent(name) + '; path=/; max-age=31536000';
        refresh();
      }
      function logout() {
        localStorage.removeItem('demoAccount');
        document.cookie = 'demoAccount=; path=/; max-age=0';
        refresh();
      }
      refresh();
    </script>
    </body>
    </html>
    """
}
