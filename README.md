# FOCUS METER

> AIが、あなたの集中力を理解する。

Macのカメラとパソコンの操作情報を組み合わせて、学習中の行動の特徴を分析し、**集中状態の推定指数（FMI）** を表示する macOS アプリです。分析はすべてこのMacの中で行い、外部には送信しません。

FMIは心理的な集中力を直接測るものではありません。行動の特徴から推定した指数として扱い、本人の自己評価や学習成果と照らし合わせて検証できるように設計しています。

| 分析レポート | AI学習アドバイザー |
|---|---|
| ![分析レポート](docs/images/demo-reports-1.png) | ![AI学習アドバイザー](docs/images/demo-advisor-1.png) |

※ スクリーンショットはデモモード（架空の記録）で撮影しています。

## FMI（集中状態の推定指数）

`FMI = 0.40 × V + 0.40 × P + 0.20 × R`（0〜100）

- **V（カメラ）:** 顔の向き・視線の安定・姿勢の安定・頭部の動き（まばたきは検証の結果、精度が足りないため現在は測定していません）
- **P（PC操作）:** 学習対象アプリの利用割合・対象外アプリへの切り替え・操作の継続性・操作のない時間。読書・動画視聴など操作が少ない学習スタイルでは、操作の少なさを減点しません。
- **R（学習リズム）:** 学習の継続・中断の頻度・中断からの戻り・本人の通常の中断頻度との差

直近60秒のデータから計算し、データが足りない分は推定信頼度を下げます。重みは研究開始時の仮説で、本人の自己評価が十分にたまり、共通の重みより明らかに合う場合だけ、本人に合わせた重み（個人モデル）を使います。詳しくは [docs/phase4-fmi.md](docs/phase4-fmi.md) と [docs/phase5-personal.md](docs/phase5-personal.md) を見てください。

「AI学習アドバイザー」は、保存した記録を統計的に比べて提案する機能です。文章を生成するAIは使っていません。顔の検出には macOS 標準の Vision を使い、すべてこのMacの中で処理します。

## 動作環境

- macOS 14 以降
- Swift 6（Xcode 16 以降、または Command Line Tools 16 以降）

## ビルドと実行

```bash
./scripts/build_app.sh          # build/FocusMeter.app を作る
open build/FocusMeter.app
./scripts/test.sh               # ユニットテスト
```

Xcode をインストールしている場合は `Package.swift` を Xcode で開いても開発できます。

## 実装状況

| Phase | 内容 | 状態 |
|---|---|---|
| 1 | プロジェクトの土台・画面・ナビゲーション・データモデル・ローカル保存 | ✅ 完了 |
| 2 | カメラ（権限・映像取得・顔検出・特徴量）— [詳細](docs/phase2-camera.md) | ✅ 完了 |
| 3 | PC操作の検知（アプリ切り替え・操作回数・アイドル時間）— [詳細](docs/phase3-pc-activity.md) | ✅ 完了 |
| 4 | FMI（V・P・R・信頼度・グラフ・保存）— [詳細](docs/phase4-fmi.md) | ✅ 完了 |
| 5 | 個人別分析（自己評価・学習成果・個人モデル・AIアドバイス） — [詳細](docs/phase5-personal.md) | ✅ 完了 |
| 6 | 完成度の向上（エラー処理・プライバシー確認・デモデータ・アイコン・発表資料）— [詳細](docs/phase6-polish.md) | ✅ 完了 |

実装していない機能（画面分析）は、アプリ内で「未実装」と表示します。データが足りないときは「データ取得待ち」「データ不足」と表示します。架空の値は表示しません。

## ファイル構成

```
Package.swift
Sources/
  FocusMeterCore/            UIに依存しないロジック（テスト対象）
    Models/                  LearningStyle, StudySession, UserSettings,
                             AnalysisRecords（CameraFeature, PCFeature, FocusScore,
                             SelfReport, LearningResult, PersonalModel）
    Session/SessionClock     セッションの状態遷移と経過時間（一時停止を除く）
    Persistence/             SQLite ラッパー, スキーマとマイグレーション, FocusMeterStore
    Analysis/
      Camera/                顔の特徴量の10秒集計（Vision の結果から）
      PCActivity/            PC操作の10秒集計
      FMI/                   V・P・R・信頼度・平滑化・状態の説明・統計
      Personal/              学習リズムの基準, 個人モデルの学習と検証, 低下予測, アドバイス
    Demo/                    デモ用の架空データの生成（別ファイルに保存）
  FocusMeterApp/             SwiftUI アプリ
    App/                     エントリポイント, AppModel（アプリ全体の状態）
    Views/                   6つの画面
    Components/              デザインシステム（カード, ゲージ, 空状態など）
    Services/                カメラ（AVFoundation + Vision）, PC操作の監視, 権限, 分析対象アプリ
Tests/FocusMeterCoreTests/   Swift Testing によるユニットテスト
Resources/                   Info.plist（カメラ利用目的の説明文を含む）, AppIcon.icns
scripts/                     build_app.sh, test.sh, make_icon.sh（アイコン生成）
docs/                        各 Phase の設計と検証結果, privacy.md, images/（スクリーンショット）
```

## データとプライバシー

- 保存場所: `~/Library/Application Support/FocusMeter/focusmeter.sqlite`
- 10秒単位の数値の特徴量だけを保存します。映像・入力した文字・画面の画像は保存しません。
- 「設定・プライバシー」画面から、JSONでのエクスポート、全データの削除、すべての分析機能の停止ができます。
- 確認結果は [docs/privacy.md](docs/privacy.md) にまとめています。

## デモモード

発表やデモ用に、「設定・プライバシー」画面から架空の記録（21日分・33セッション）を表示できます。

- 実際の記録とは別のファイル（`demo.sqlite`）に作ります。実際の記録は変わりません。
- 表示中は全画面に「デモデータを表示中です」の帯が出て、学習は開始できません。
- アプリを起動し直すと、必ず実際の記録に戻ります。

## 開発用の署名

`build_app.sh` は、ログインキーチェーンに開発用の自己署名証明書「FocusMeter Local Development」があれば、それで署名します。署名の要件（アプリID＋証明書）が毎回同じになるため、再ビルドしてもカメラなどの許可が保たれます。証明書が無い場合はアドホック署名になり、再ビルドのたびに許可を求め直されることがあります。

この証明書はローカル開発専用です。配布用の署名（Developer ID）ではありません。不要になったら「キーチェーンアクセス」から削除できます。

## ライセンス

[MIT License](LICENSE)

第4回「全国情報教育コンテスト」応募作品（チーム COTTA）。
