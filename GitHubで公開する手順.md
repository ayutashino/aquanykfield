# AquaNYK フィールドツール — GitHub Pages で公開する手順

GitHub Pages は **https** で配信されるので、GPS・音声入力・カメラ・クラウド受信箱送信まで、iPhoneアプリ版と同じ機能がブラウザで使えます。

このフォルダ（`index.html` / `species_dict.js` / `contours/` / `.nojekyll` など）をそのまま公開します。

---

## いちばん確実：ターミナルで公開（推奨）

Macの「ターミナル」を開き、1行ずつ実行してください（`<ユーザー名>`と`<リポジトリ名>`は自分のものに置き換え）。

```bash
# 1) このフォルダへ移動
cd ~/Desktop/FieldLog-iPhone

# 2) 準備途中のGit情報を一旦消す(空なので消してOK)
rm -rf .git

# 3) リポジトリを作り直してコミット
git init -b main
git add -A
git commit -m "AquaNYK フィールドツール"
```

次に **github.com** で空のリポジトリを新規作成します（**README等は追加しない**／PublicでもPrivateでも可。Pagesを無料で使うならPublicが簡単）。作成後に出るURLを使って：

```bash
# 4) 作成したリポジトリを接続してアップロード
git remote add origin https://github.com/<ユーザー名>/<リポジトリ名>.git
git push -u origin main
```

> 初回pushで認証を求められたら、GitHubのユーザー名と\*\*パーソナルアクセストークン(PAT)\*\*を使います（パスワードは不可）。PATは GitHub → Settings → Developer settings → Personal access tokens で発行できます。GitHub Desktop アプリを使うと認証が簡単です。

### Pages を有効化

1. リポジトリの **Settings → Pages**
2. **Source: Deploy from a branch**
3. **Branch: main / (root)** を選んで **Save**
4. 1〜2分待つと、上部に公開URLが出ます：
   `https://<ユーザー名>.github.io/<リポジトリ名>/`

このURLをiPhone/PCのブラウザで開けば完成です。ホーム画面に追加すればアプリのように使えます。

---

## ターミナルを使わない方法（ドラッグ&ドロップ）

1. github.com で空のリポジトリを新規作成 → **uploading an existing file**
2. `index.html`・`species_dict.js`・`.nojekyll`・`contours`フォルダ を**まとめてドラッグ&ドロップ**（`contours`は713ファイルあるので少し時間がかかります）
3. Commit
4. 上と同じく **Settings → Pages → main / root** で有効化

> `contours`(等深線・67MB)が重ければ、アップロードしなくても地図は動きます（深さの等高線が出ないだけ）。まず`index.html`と`species_dict.js`だけで公開し、後から`contours`を足してもOKです。

---

## クラウド受信箱(採集記録の送信)を github.io から使う場合

Firebase の設定で、公開ドメインを許可しておくと確実です。

- Firebase Console → **Authentication → Settings → Authorized domains** に
  `<ユーザー名>.github.io` を追加。

これでログイン・受信箱送信がそのドメインからも通ります（メール/パスワードのログインは通常そのままでも動きますが、念のため追加推奨）。

---

## 更新のしかた（2回目以降）

`index.html` などを直したら、ターミナルで：

```bash
cd ~/Desktop/FieldLog-iPhone
git add -A
git commit -m "更新: 〇〇"
git push
```

数十秒〜1分で github.io のサイトに反映されます。

---

## メモ

- `.nojekyll` は、GitHub Pages が多数のJSファイルを勝手に加工しないための空ファイルです（同梱済み）。
- `.gitignore` で `.DS_Store` を除外済みです。
- iOS用の `WebView.swift` などは一緒に入っていても害はありません（Pagesは`index.html`だけを配信します）。気になれば削除してからコミットしてOK。
