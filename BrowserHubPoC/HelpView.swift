import SwiftUI

/// ヘルプ画面。
/// プロファイルで分離される範囲とされない範囲、パスキーの注意、
/// 審査用デモへの導線を示す。
/// 分離の説明は「端末内の保存データがプロファイルごとに分かれる」範囲に限り、
/// 接続元まで変わるような誤解を与えない文面にする。
struct HelpView: View {
    @Environment(\.dismiss) private var dismiss
    /// 審査用デモを開く（現在のプロファイルのタブで開く）。
    var onOpenDemo: () -> Void

    var body: some View {
        NavigationStack {
            List {
                Section("プロファイルで分離されるもの") {
                    separationRow("Cookie", detail: "サイトが保存する識別情報")
                    separationRow("localStorage", detail: "サイトが端末に保存するデータ")
                    separationRow("IndexedDB", detail: "サイトが使う端末内データベース")
                    separationRow("キャッシュ", detail: "読み込みを速くするための一時保存")
                    separationRow("Service Worker", detail: "サイトの裏側で動く仕組みの登録情報")
                    separationRow("ログイン状態", detail: "上記の保存データで保たれるため、プロファイルごとに別アカウントでログインできます")
                }

                Section("プロファイルで分離されないもの") {
                    separationRow("IPアドレス", detail: "接続元のネットワークアドレスは全プロファイル共通です")
                    separationRow("端末情報", detail: "機種やOSの情報はプロファイルでは変わりません")
                    separationRow("通信経路", detail: "どのネットワークを通るかはプロファイルでは変わりません")
                    Text("プロファイルは「端末の中の保存先を分ける」仕組みです。サイトから見た接続元が変わるわけではありません。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("パスキーについて") {
                    Text("現在は、サイトへのログインにパスワードを使ってください。")
                    Text("パスキーは、Appleのデフォルトブラウザ権限がこのアプリに付与された後に使えるようになる見込みです（申請中）。権限が付くまでは、パスキーが必要な場面では外部ブラウザで開く方法も使えます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("分離の確認（審査用デモ）") {
                    Text("外部サイトや実アカウントを使わずに、プロファイルごとに保存データが分かれることを確認できるデモページです。デモアカウント demo-a／demo-b で「ログイン」すると、そのプロファイルの保存領域にアカウント名が保存されます。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button {
                        dismiss()
                        onOpenDemo()
                    } label: {
                        Label("分離デモを開く", systemImage: "person.2")
                    }
                }

                Section("使い方の要点") {
                    Text("・プロファイルはログインの入れ物です。用途やアカウントごとに分けると、切り替えてもログイン状態が残ります。")
                    Text("・ブラウザ画面の上部にプロファイルの色と名前が常時表示されます。どのアカウントで開いているかを確認できます。")
                    Text("・ログイン状態を消したいときは、プロファイルの詳細画面の最下部から消去できます。")
                }
                .font(.footnote)
            }
            .navigationTitle("ヘルプ")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("閉じる") { dismiss() }
                }
            }
        }
    }

    private func separationRow(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - 初回案内

/// 初回起動時に一度だけ表示する案内。
/// プロファイルの考え方（ログインの入れ物）を最初に伝える。
struct OnboardingView: View {
    var onFinish: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Browser Hubへようこそ")
                .font(.title2.weight(.bold))

            onboardingPoint(
                systemImage: "person.crop.rectangle.stack",
                title: "プロファイルはログインの入れ物です",
                detail: "プロファイルごとにCookieとログイン状態が分かれます。別アカウントでログインしても、元のプロファイルのログインは残ります。"
            )
            onboardingPoint(
                systemImage: "person.2",
                title: "「個人」と「仕事」の2つから始めます",
                detail: "最初に2つのプロファイルが用意されています。名前や色は後から変更でき、プロファイルの追加もできます。"
            )
            onboardingPoint(
                systemImage: "arrow.left.arrow.right",
                title: "切り替えてもログインは残ります",
                detail: "タブとプロファイルの一覧から、ログイン済みのタブへそのまま戻れます。アプリを再起動してもログイン状態は保持されます。"
            )

            Spacer()

            Button {
                onFinish()
            } label: {
                Text("はじめる")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(24)
        .interactiveDismissDisabled()
    }

    private func onboardingPoint(systemImage: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
