# App Store スクリーンショットの自動撮影・アップロード（Packlin / モチメモ）

`fastlane snapshot` でシミュレータからスクショを自動撮影し、`deliver` でアップロードします。
各機種・各言語で7カットを撮影し、ストア用に6枚にまとめます。

---

## ステップ 0: 用意済みファイル

以下を用意済みです:

- `fastlane/PackListSnapshotUITests/SnapshotHelper.swift` … fastlane 公式ヘルパー（Xcode 26 対応済みの版）
- `fastlane/PackListSnapshotUITests/PacklinSnapshotUITests.swift` … 撮影用 UI テスト（通常画面5カットとAIの依頼画面・荷造り画面の各1カット）
- `fastlane/Snapfile` … 撮影対象の言語・デバイス設定
- `fastlane/Fastfile` … レーン `screenshots` / `upload_screenshots` / `screenshots_and_upload`

`fastlane/PackListSnapshotUITests/` の 2 つの .swift は「置き場所」です。次のステップで **スクショ専用の
新規 UITest ターゲット** に取り込みます。

> ⚠️ 既存の `PackListUITests` には入れません。専用ターゲットに分離することで、
> 通常の Test 実行（Cmd+U / CI）では撮影テストが一切走りません。

---

## ステップ 1: スクショ専用 UITest ターゲットを新設（← 手動 GUI 操作）

1. `Packlin.xcodeproj` を Xcode で開く
2. **File > New > Target…** → **UI Testing Bundle** を選択
3. 設定:
   - **Product Name**: `PackListSnapshotUITests`
   - **Target to be Tested**: `Packlin`
   - Team / Organization は他ターゲットに合わせる
4. 生成された `PackListSnapshotUITests/` 内の雛形 .swift（`...UITests.swift` /
   `...LaunchTests.swift`）は不要なので **削除**（Move to Trash）

> Snapfile の `only_testing` は
> `PackListSnapshotUITests/PacklinSnapshotUITests` の `testTakeScreenshots`、`testAIRequest`、`testPacking` を指しています。
> ターゲット名・クラス名・メソッド名がこの3つと一致している必要があります。
> 別名にする場合は Snapfile も合わせて変更してください。

---

## ステップ 2: ファイルを専用ターゲットに紐付け

1. `fastlane/PackListSnapshotUITests/PacklinSnapshotUITests.swift` を Xcode にドラッグして
   **PackListSnapshotUITests ターゲットにのみ**追加（Target Membership をこのターゲットだけにチェック）
2. `fastlane/PackListSnapshotUITests/SnapshotHelper.swift` も同様に
   **PackListSnapshotUITests ターゲットにのみ**追加

> SnapshotHelper.swift はアプリ本体や既存 PackListUITests には入れないこと（撮影専用）。
> `fastlane/PackListSnapshotUITests/` を編集したら Xcode 側の実体にも反映すること（両方同期）。

---

## ステップ 3: スキーム設定（テストを共有可能に）

1. Xcode の **Product > Scheme > Manage Schemes…**
2. `Packlin` スキームの **Shared** にチェックが入っていることを確認
3. **Edit Scheme… > Test** タブで、`PackListSnapshotUITests` がテスト対象に含まれていることを確認
   - 通常の Cmd+U で撮影を走らせたくない場合は、ここで `PackListSnapshotUITests` の
     チェックを **外して** おく（fastlane は `only_testing` で明示指定するので影響しない）

---

## ステップ 4: 撮影して確認（アップロードしない）

```sh
cd /Users/sumpositive/GitLocal/Packlin
fastlane screenshots
```

- 出力先: `fastlane/screenshots/<言語>/<デバイス>-01PackList.png`
- `fastlane/screenshots/screenshots.html` をブラウザで開くと一覧できる
- 0 枚のときは Snapfile の `only_testing` とターゲット/クラス/メソッド名の一致を疑う

### シミュレータ起動失敗（Clone の launch-failed 等）が出たら

```sh
xcrun simctl shutdown all
sudo killall -9 com.apple.CoreSimulator.CoreSimulatorService
```
でクリーンにしてから再実行。Snapfile で `number_of_retries(3)` 済み。

---

## ステップ 5: アップロード（審査提出はしない）

```sh
# .env を用意（初回のみ）
cp fastlane/.env.example fastlane/.env
# .env に ASC_KEY_ID / ASC_ISSUER_ID / ASC_KEY_PATH を記入

fastlane upload_screenshots          # 撮影済みを ASC に反映（置き換え）
# または
fastlane screenshots_and_upload      # 撮影 → アップロードを一括
```

`submit_for_review(false)` なので App Store 審査には出さず、保存のみ。

---

## カットを増やすとき

`fastlane/PackListSnapshotUITests/PacklinSnapshotUITests.swift` の `testTakeScreenshots` に
`snapshot("02GroupList")` のように追記する。画面遷移は accessibilityIdentifier を
付けてから CreditMemo の `openMenu` のように識別子タップで行うのが安定する。
編集後は Xcode 側の実体にも反映すること。

---

## App Store 用の合成スクショ（言葉と背景付き）

撮影した画面に、背景・見出し・説明を付けた画像を作ってアップロードします（体調メモと同じ型）。

見た目は「荷札と持ち物」: アイコンと同じ小豆の斜めグラデの地に、ひもで吊るした生成りの荷札（番号・画面名・チェック付きの見出し・説明）。端末はアイコンのバッグと同じく右へ傾け（偶数の場面は左右反転）、オレンジの四角と青い＋が点線をたどって端末へ集まる。荷札の穴の補強リングと下の帯が場面の色。取扱説明の前段（azukid.com の `.pop-packlin`）と同じ作り

- スクリプト: `Scripts/StoreScreenshots/compose.swift`（AppKit＋WebKit、追加ライブラリ不要）
- 入力: `fastlane/screenshots/<言語>/<機種>-<カット>.png`
- 出力: `fastlane/screenshots_store/<言語>/<機種>-<番号><名前>.png`（git 管理外）
- 6場面: 01AI（依頼）／02Packing（荷造り）／03Packs（パック一覧）／04Quantity（数量）／05Tags（タグ）／06PublicPacks（公開パック）
- 6場面 × 3機種（iPhone 17 Pro Max／iPad Pro 13-inch (M5)／iPhone Duo）× 8言語 = 144枚

```
fastlane screenshots           # 撮影 → 合成
fastlane compose_screenshots   # 合成だけ（文言を直したとき）
fastlane upload_screenshots    # screenshots_store を送る（144枚そろっていないと止まる）
```

- 1枚目は撮影用の沖縄旅行の依頼文を起動引数で渡し、ChatGPTを選択した画面を撮る。AIへの送信は行わない
- 2枚目は同じ旅行の持ち物を撮影時だけメモリ上に作り、チェック途中の画面を撮る（07Packing）
- 1枚目だけ再合成する場合はリポジトリ直下で `xcrun swift Scripts/StoreScreenshots/compose.swift --scene 01AI`
- 1言語だけ確かめるには `--only ja`
- 文字が多すぎて端末が下がると「注意:」が出る。文言を短くするか `textHeight` を広げる（機種ごとの荷札・持ち物の大きさは `Device` の `scale`・`gap`・`tilt`）
- 数量の吹き出しはクリーム色の地を探して切り抜く。吹き出しの色を変えたら `bubbleRect` も直す
- 撮り直したら azukid.com で `python3 tools/packlin_shots.py` も実行する（取扱説明の画像）
- 審査提出後のバージョンはスクショを差し替えられない。提出前に送ること
- iPhone Duo は外側画面（1398x2034）で撮る。シミュレータは Xcode 27.2 の iOS 27.2 ランタイムにだけある。アップロード（APP_IPHONE_DUO）には fastlane 2.241.1 以降が必要。fastlane の screenshots.html には Duo が載らないので PNG を直接見る
