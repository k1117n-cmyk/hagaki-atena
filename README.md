# はがき宛名印刷

![Version 0.1](https://img.shields.io/badge/version-0.1-2563EB)
![macOS 14以上](https://img.shields.io/badge/macOS-14%2B-24292F?logo=apple&logoColor=white)
![Apple Silicon arm64](https://img.shields.io/badge/Apple_Silicon-arm64-087F72)
![Swift](https://img.shields.io/badge/Swift-F05138?logo=swift&logoColor=white)

Appleシリコン搭載Macで、年賀はがきなどの宛名面を縦書きで印刷するアプリです。住所録からチェックした宛先をまとめて印刷したり、1件につき1ページのPDFに保存したりできます。

- 個人宛・会社宛、宛名と差出人の連名（各3名まで）
- 住所録の検索、UTF-8形式のCSV読み込み・書き出し
- はがきサイズ（100 × 148 mm）のプレビューと0.1 mm単位の印刷位置調整
- 印刷データの送信に成功した宛先と日時の記録

[使い方とデータの保存場所](AddressBook/Distribution/README.txt) ／ [練習用の架空住所録](AddressBook/Distribution/sample.csv)

## ビルド

Appleシリコン搭載Mac、macOS 14以降、SwiftコンパイラとmacOS SDKを含むXcode Command Line Toolsを使用します。リポジトリのルートで次のコマンドを実行してください。

```bash
sh Prototype/Fonts/fetch-fonts.sh
bash AddressBook/build.sh
open "AddressBook/build/はがき宛名印刷.app"
```

初回はフォントの取得にインターネット接続が必要です。取得元とSHA-256は [sources.tsv](Prototype/Fonts/sources.tsv) に記載しています。

## テスト

フォント取得後、以下を実行します。通常テストではPython 3を使用します。画面テストはMacのデスクトップ上でテスト用アプリを起動します。

```bash
mkdir -p AddressBook/build/test-output
bash AddressBook/Tests/run.sh AddressBook/build/test-output
bash AddressBook/Tests/controls.sh AddressBook/build/test-output
bash AddressBook/build.sh --developer-print
bash AddressBook/Tests/separation.sh
```

分離テストは通常版と開発者版の両方をビルドした状態で実行してください。テスト用の住所録は一時フォルダに作成します。

## 配布用ZIPの作成

```bash
bash AddressBook/package.sh
```

通常版のアプリ、説明書、サンプルCSV、フォントのライセンス文書を `AddressBook/build/Release/` 内のZIPにまとめます。アプリにはad-hoc署名を行います。Appleの公証は含みません。

## フォント

各フォントの著作権表示と利用条件は以下の原文をご覧ください。

- [Noto Sans JP](Prototype/Fonts/NotoSansJP-OFL.txt)
- [Noto Serif JP](Prototype/Fonts/NotoSerifJP-OFL.txt)
- [Yuji Syuku](Prototype/Fonts/YujiSyuku-OFL.txt)
