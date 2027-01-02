<p align="center">
  <img width="1456" height="484" alt="Holeberry" src="Assets/README header.png"/>
</p>

<p align="center">
  <a href="README.md">English</a> ·
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="README.ja.md">日本語</a> ·
  <a href="https://holeberryapp.com">Website</a>
</p>

<p align="center">
  <b>Pi-hole が、メニューバーに。</b><br />
  Pi-hole® サーバーの監視と操作のための、ネイティブでモダンな macOS メニューバーアプリ——ブラウザのタブは不要です。
</p>

<p align="center">
  <a href="https://github.com/pedrovieira/Holeberry/releases">
    <img width="216" src="https://img.shields.io/github/downloads/pedrovieira/Holeberry/total?style=for-the-badge&label=Downloads&labelColor=2A0E52&color=C2318F" alt="総ダウンロード数" />
  </a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white&style=flat-square" alt="macOS 14+" />
  <img src="https://img.shields.io/badge/license-MIT-blue.svg?style=flat-square" alt="MIT License" />
  <img src="https://img.shields.io/github/v/release/pedrovieira/Holeberry?style=flat-square" alt="Latest release" />
  <img src="https://img.shields.io/badge/Pi--hole-v5%20%26%20v6-96C93C.svg?style=flat-square" alt="Pi-hole v5 & v6" />
</p>

## Holeberry とは？

<picture>
  <source media="(max-width: 600px)" srcset="Assets/menu.png" width="600">
  <img width="299" align="right" alt="2 台の Pi-hole サーバーを表示した Holeberry メニュー" src="Assets/menu.png"/>
</picture>

Holeberry は、Pi-hole® をいつでも手元で操作できる軽量な macOS メニューバーアプリです。ブロッキングの状態やクエリ統計の確認、指定した時間だけ、または無期限でブロッキングを無効化、現在のブラウザタブのドメインをブロック解除、最近ブロックされたドメインの許可リストへの追加やブロック解除——すべて Pi-hole のウェブインターフェースを開かずに完結します。

Pi-hole® **v6** と **v5**（*完全にはテストされていません*）、複数サーバー、グローバルキーボードショートカットに対応しています。

メニューを開くと Pi-hole® の健全性を確認でき、2 台構成ではサーバーごとの状態も表示されます。全サーバーの**総クエリ数とブロックされたクエリ数**もまとめて確認できます。

### インストール

[Homebrew](https://brew.sh) でインストールします。

```bash
brew install --cask holeberry
```

または、手動でインストールします。

1. [Releases](https://github.com/pedrovieira/Holeberry/releases) ページから最新の `Holeberry-<バージョン>.dmg` をダウンロードします。
2. DMG を開き、**Holeberry** を `Applications` フォルダにドラッグします。

Holeberry は Developer ID で署名され、Apple による完全な公証（notarization）を受けています。

### 動作環境

- **macOS 14（Sonoma）以降** —— Holeberry は Swift 6 で構築され、最新の macOS API を活用しています。
- Mac からアクセスできる Pi-hole® サーバー（v6 または v5）。ローカルネットワーク上でも、その他の場所でも構いません。

## 機能

### 複数サーバー

1 つのメニューで最大 **2 つの Pi-hole® サーバー**を管理できます。Holeberry でのすべての操作——ブロッキング、ブロック解除、許可リストの変更など——は**すべてのサーバーに同時に**適用されます。

これは重要なことです。Mac が最初の DNS サーバーだけを使うとは限らないからです。Holeberry を使えば、すべてのサーバーが常に同期した状態を保ちます。サーバーごとのステータスドットと集計統計がメニューに直接表示されます。

<p align="center">
  <img width="700" height="351" alt="desktop-app-banner" src="Assets/max-connections.png"/>
</p>

### タイマー付きでブロッキングを無効化

ブロッキングを**グローバルに**、すべての Pi-hole® サーバーで指定した時間だけ、または無期限で無効化できる便利な方法です。メニューバーの**タイマーピル**にカウントダウンが表示され、時間になるとブロッキングは自動的に再有効化されます。

<p align="center">
  <img width="422" height="164" alt="desktop-app-banner" src="Assets/menu-unblock.png"/>
</p>

### 今見ているブラウザタブをブロック解除

Holeberry は **WebKit（Safari、Orion）、Chrome/Chromium、Gecko（Firefox、Zen など）**の現在のタブを検出し、そのドメインと `www.` 版のブロックを解除します——Pi-hole のブロッキングでページが読み込めないときにぴったりです。ページは読み込まれ、ネットワークの他の部分は保護されたままです。ドメインを許可リストに追加することもできます。

[対応ブラウザと検出の仕組み](docs/SUPPORTED-BROWSERS.md)を参照してください。

<p align="center">
  <img width="668" height="251" alt="desktop-app-banner" src="Assets/browser-unblock.png"/>
</p>

### Gravity が、メニューバーに。

メニューから、またはグローバルキーボードショートカットで、**すべてのサーバーに同時に** **gravity 更新**を実行できます。自動更新をスケジュールすることもできます：6 時間または 12 時間ごと、毎日、または毎週。Gravity 更新には Pi-hole® **v6** が必要です。

### 最近ブロックされたドメインをひと目で

Pi-hole® が最近ブロックしたドメイン（この Mac または全クライアント）を閲覧し、メニューから直接ブロック解除や許可リストへの追加ができます。

<p align="center">
  <img width="400" height="316" src="Assets/recently-blocked.png"/>
</p>

### AI エージェントに Holeberry を使わせる

AI エージェントは `holeberry` コマンドで、ステータス、統計、ブロックされたドメイン、デバイスを読み取り、ブロッキングの一時停止や再開、ドメインのブロック解除、Gravity の更新ができます。

AI エージェントのアクセスは既定でオフです。「設定 → AI」でオンにします。アクセスをオンにすると、エージェントは常に読み取れます。各操作には個別のスイッチが必要です：**Pause and resume blocking**、**Unblock domains**、**Update Gravity**。

AI エージェントはサーバーアドレス、統計、ブロックされたドメイン、デバイス名とデバイスの IP アドレスを見ることができ、それらを AI プロバイダーに送信できます。

「設定 → AI」で、**Command line tool** と **Agent skill** の **Install…** をクリックしてインストールします。アプリを削除する前に、両方の行で **Remove** をクリックしてください。カスタムの Claude Code フォルダを使う場合は、次を実行します：

```bash
mkdir -p "$CLAUDE_CONFIG_DIR/skills"
ln -s "/Applications/Holeberry.app/Contents/Resources/Skills/holeberry" "$CLAUDE_CONFIG_DIR/skills/holeberry"
```

すべてのコマンド、フラグ、終了コードは [CLI リファレンス](docs/CLI-REFERENCE.md) を参照してください。

## ウィジェット

Holeberry をデスクトップまたは通知センターに追加できます。各ウィジェットは過去 24 時間のデータを表示し、すべてのサーバーまたは選択した 1 台のサーバーを対象にできます。

### Query statistics（クエリ統計）

ブロック率、総クエリ数、ブロックされたクエリ数を表示します。中サイズと大サイズにはグラフが追加され、大サイズでは 2 台構成の場合にサーバーごとのデータも表示します。

<p align="center">
  <img width="150" align="top" alt="クエリ統計ウィジェット（小）" src="Assets/widget-query-statistics-small.png"/>
  <img width="315" align="top" alt="クエリ統計ウィジェット（中）" src="Assets/widget-query-statistics-medium.png"/>
  <img width="315" align="top" alt="クエリ統計ウィジェット（大）" src="Assets/widget-query-statistics-large.png"/>
</p>

### Top blocked domains（ブロックされたドメインの上位）

Pi-hole® が最も多くブロックしたドメイン：中サイズでは上位 5 件、大サイズでは上位 10 件を表示します。

<p align="center">
  <img width="315" align="top" alt="ブロックされたドメイン上位ウィジェット（中）" src="Assets/widget-top-blocked-medium.png"/>
  <img width="315" align="top" alt="ブロックされたドメイン上位ウィジェット（大）" src="Assets/widget-top-blocked-large.png"/>
</p>

## 今後の予定

将来のバージョンでは、AdGuard Home や Technitium など他の DNS プロバイダーを、単独で、または Pi-hole® と並行してサポートする可能性があります。

これは約束ではなく願望リストであり、優先順位は需要によって決まります。実現してほしいものがあれば、[issue](https://github.com/pedrovieira/Holeberry/issues) を開いてください。

## FAQ

### Pi-hole の認証情報はどこに保存されますか？
macOS **キーチェーン** に保存されます——メールや Safari、システムが使うのと同じ安全なストレージです。Holeberry がパスワードを平文で保存することはありません。

### パスワードなしの Pi-hole は使えますか？
使えます。パスワード未設定のサーバー（v5・v6 とも）を完全にサポートしています——サーバーを追加するときは Credential 欄を空のままにしてください。そのようなサーバーには認証情報は一切保存されません。

### Holeberry にはどの権限が必要ですか？ なぜですか？
- **ローカルネットワーク**：Pi-hole サーバーへの接続に必要です。
- **Automation**：任意。WebKit/Chromium ベースのブラウザで現在のタブを読み取るために使用します。初回使用時に macOS が確認します。
- **ファイルとフォルダ**（macOS 27 以降）：任意。Firefox/Gecko ベースのブラウザで現在のタブを読み取るために使用します。「システム設定 → プライバシーとセキュリティ → ファイルとフォルダ」で一度オンにしてください（Holeberry → 使用するブラウザ）。アクセスがブロックされている場合、Holeberry がこの設定へのリンクを表示します。

**メニューにブラウザタブが表示されない場合は？** 使用するブラウザの権限を確認し、「設定 → 一般」でブラウザタブのブロック解除がオンになっていることを確認してください。

## ソースからビルド

```bash
git clone https://github.com/pedrovieira/Holeberry.git
cd Holeberry
open Holeberry.xcodeproj
```

**Holeberry** scheme を選択し、実行（⌘R）します。Xcode 27 以降が必要です。テスト、lint、プロジェクト生成については [CONTRIBUTING.md](CONTRIBUTING.md#build-and-test) を参照してください。

## コントリビュート

バグ報告や機能リクエストは [issues](https://github.com/pedrovieira/Holeberry/issues) へお寄せください。PR は `main` ブランチをターゲットにし、既存のテストスイートが通るようにしてください。AI を利用したコントリビューションも歓迎します——AI 支援で作成した PR には、その旨と使用したツールとモデルを PR の説明に明記してください。大きな変更を計画している場合は、まず issue を開いてください——お互いの時間の節約になります。

## AI 支援による開発

このプロジェクトのコードの大部分は AI が書いたもので、そのことは率直に伝えておきたいと思います。アーキテクチャ、機能、スコープ、そして設計は、すべての段階で私が指示しレビューしました。AI はそこに到達するのを速くしただけです。

## 謝辞

[Sparkle](https://github.com/sparkle-project/Sparkle)、[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts)、[Defaults](https://github.com/sindresorhus/Defaults)、[SymbolPicker](https://github.com/SzpakKamil/SymbolPicker)、[XcodeGen](https://github.com/yonaskolb/XcodeGen)、[SwiftLint](https://github.com/realm/SwiftLint)、および `swift-format` を使って構築しています。

---

*Pi-hole® は Pi-hole LLC の登録商標です。Holeberry は独立したプロジェクトであり、Pi-hole LLC とは提携していません。*
