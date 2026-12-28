//
//  PacklinSnapshotUITests.swift
//  PackListSnapshotUITests  ← スクショ専用の UITest ターゲット
//
//  fastlane snapshot 用の UI テスト。
//  ※ 撮影専用ターゲットに置くことで、通常の Test 実行（Cmd+U / 既存 PackListUITests）
//    では一切走らない。撮影は fastlane（capture_screenshots）からのみ起動する。
//
//  撮影カット（タグ式のサンプルパックで撮る。サンプルは初回起動時にタグ式で投入される）:
//    01PackList      … パック一覧（起動直後。バッグにタグがぶら下がったタグ式のアイコン）
//    02ItemBrowse    … 先頭パックのアイテム縦覧（先頭のタグで絞り込んだ状態）
//    03QuantityPanel … 先頭アイテムの数量パネル（吹き出し）
//    04ItemDetail    … 先頭アイテムのアイテム詳細（タグ・数量）
//    05PublicGallery … 公開パックから取得（実サーバのサンプル・広告なし）
//    06AIRequest     … いつものAIに旅の持ち物を依頼する画面
//    07Packing       … 沖縄旅行の荷造り途中のチェックリスト
//
//  ※ サンプルパックは「パックが1つも無いとき」だけ投入されるので、撮影前にアプリを入れ直す
//    （Snapfile の reinstall_app(true)）。古いデータが残るとグループ式のままになる。
//
//  遷移の考え方:
//   - 先頭パック行/グループ行の遷移領域は透明な NavigationLink(Color.clear) で、
//     accessibilityIdentifier を付けても isHittable=false になり要素タップが空振りする。
//   - そこで identifier での element.tap() に加え、失敗時は「セル領域の座標を直接タップ」する
//     フォールバックを持たせる（coordinate(withNormalizedOffset:).tap() は hittable 判定を回避する）。
//

import XCTest

final class PacklinSnapshotUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testTakeScreenshots() throws {
        let app = XCUIApplication()
        setupSnapshot(app)
        app.launch()
        sleep(2)

        // 01: パック一覧
        snapshot("01PackList")

        // 05: 公開パックから取得（★ push で深い画面に入る前に、ルートで撮る。
        //     こうすれば popToRoot 不要で確実にルートから popover を開ける）
        if tap(app, "packAdd_button") {
            sleep(1)
            // ポップオーバー内の「公開パックから取得」項目を identifier→実文言→座標で多段タップ
            if tapPublicGalleryOption(app) {
                sleep(3) // 実サーバ取得を待つ
                snapshot("05PublicGallery")
                // シートを閉じてパック一覧へ戻る（下スワイプ or 閉じるボタン）
                dismissSheet(app)
                sleep(1)
            }
        }

        // 02: 先頭パック → アイテム縦覧（タグ式なのでグループ一覧を経由しない）
        guard tapFirstRowNavigation(app, identifier: "packRow_first_open") else { return }
        sleep(2)
        // 先頭のタグで絞り込んで、タグ式らしい画面にする
        if tap(app, "browseTag_first", timeout: 3) {
            sleep(1)
        }
        snapshot("02ItemBrowse")

        // 03: 先頭アイテムの数量部分 → 数量パネル（吹き出し）
        if tapFirstQuantity(app) {
            sleep(1)
            snapshot("03QuantityPanel")
            // 吹き出しの外（画面上部）をタップして閉じる
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
            sleep(1)
        }

        // 04: 先頭アイテムの行（名称のあたり）→ アイテム詳細
        // 縦覧の先頭の行は並べ替え条件・検索・タグ一覧なので、数量ボタンを持つ行（アイテム）の先頭を選ぶ
        let firstItemRow = app.cells.containing(.button, identifier: "itemRow_quantity").firstMatch
        if firstItemRow.waitForExistence(timeout: 3) {
            // 左端のチェック丸と右端の数量を避け、名称のあたりを叩く
            firstItemRow.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)).tap()
            sleep(2)
            snapshot("04ItemDetail")
        }
    }

    // 既存のカットとは別に起動し、下書きとAIの選択を撮影中だけ指定する
    @MainActor
    func testAIRequest() throws {
        let app = XCUIApplication()
        setupSnapshot(app)
        // キーボードを出さず、依頼文を送信せずに撮影する
        let examples = [
            "ja": "沖縄へ家族で3泊4日。海で遊ぶので、子どもの持ち物も入れて。",
            "en-US": "Four days in Okinawa with the family. Include beach gear for the kids.",
            "de-DE": "Vier Tage auf Okinawa mit der Familie. Denk auch an Strandsachen für die Kinder.",
            "es-ES": "Cuatro días en Okinawa en familia. Incluye cosas de playa para los niños.",
            "fr-FR": "Quatre jours en famille à Okinawa. Pense aux affaires de plage des enfants.",
            "it": "Quattro giorni a Okinawa in famiglia. Includi anche il necessario per i bambini in spiaggia.",
            "ko": "가족과 오키나와로 3박 4일 여행을 가요. 아이들 물놀이 용품도 챙겨 주세요.",
            "zh-Hant": "全家去沖繩玩四天三夜，會去海邊，請把孩子玩水的用品也列進去。"
        ]
        let request = try XCTUnwrap(examples[Snapshot.deviceLanguage])
        app.launchArguments += ["-external.draft.create", request, "-external.provider", "ChatGPT",
                                "-external.shortcuts.chatGPT", "NO"]
        app.launch()
        XCTAssertTrue(tap(app, "packAdd_button"))
        XCTAssertTrue(tap(app, "packAdd_externalAI"))
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 8))
        XCTAssertEqual(editor.value as? String, request)
        snapshot("06AIRequest")
    }

    // 沖縄旅行の例を開き、リストの描画を待ってから撮影する
    @MainActor
    func testPacking() throws {
        let app = XCUIApplication()
        setupSnapshot(app)
        app.launchArguments += ["-snapshot.packing", "YES"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(identifier: "itemRow_quantity").firstMatch.waitForExistence(timeout: 12))
        snapshot("07Packing")
    }

    /// 表示中のシート/ポップオーバーを閉じる。閉じるボタン→下スワイプの順で試す。
    @MainActor
    private func dismissSheet(_ app: XCUIApplication) {
        // 公開パック画面の閉じるボタン（chevron.down のツールバー）を identifier で探す
        // （iPhone Duo の外側画面ではツールバーが右の列に出て、navigationBars.buttons では取れない）
        let byId = app.buttons["publicGallery_close"]
        if byId.waitForExistence(timeout: 2) {
            if byId.isHittable { byId.tap() } else { byId.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        } else {
            let close = app.navigationBars.buttons.firstMatch
            if close.exists && close.isHittable { close.tap() } else { app.swipeDown() }
        }
        // 閉じきるまで待つ（パック一覧の＋ボタンが押せるようになるまで）
        _ = app.buttons["packAdd_button"].waitForExistence(timeout: 3)
    }

    /// パック追加ポップオーバー内の「公開パックから取得」項目をタップする。
    @MainActor
    @discardableResult
    private func tapPublicGalleryOption(_ app: XCUIApplication) -> Bool {
        // ① identifier で（button/other/cell 横断）
        let byId: [XCUIElement] = [
            app.buttons["packAdd_publicGallery"],
            app.otherElements["packAdd_publicGallery"],
            app.cells["packAdd_publicGallery"]
        ]
        for e in byId where e.waitForExistence(timeout: 3) {
            if e.isHittable { e.tap(); return true }
            e.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return true
        }
        // ② ローカライズ文言で（8言語）。public.pack.gallery.title の実文言
        for label in ["公開パック", "Public packs", "Öffentliche Packs", "Packs públicos",
                      "Packs publics", "Pack pubblici", "공개 팩", "公開行李包"] {
            let byLabel = app.buttons[label]
            if byLabel.waitForExistence(timeout: 1) {
                byLabel.tap(); return true
            }
            let staticText = app.staticTexts[label]
            if staticText.exists {
                staticText.tap(); return true
            }
        }
        return false
    }

    /// 先頭行の遷移をタップする。
    /// ①identifier 要素が hittable ならそれをタップ。
    /// ②ダメなら、先頭セル（または画面上部のリスト領域）の右寄りの座標を直接タップする。
    @MainActor
    @discardableResult
    private func tapFirstRowNavigation(_ app: XCUIApplication, identifier: String) -> Bool {
        // ① identifier 要素（button/link/other/cell 横断）が hittable ならタップ
        let candidates: [XCUIElement] = [
            app.buttons[identifier],
            app.links[identifier],
            app.otherElements[identifier],
            app.cells[identifier]
        ]
        for element in candidates where element.exists {
            if element.isHittable {
                element.tap()
                return true
            }
            // 存在するが hittable でないときは、その要素の座標中央付近をタップ
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return true
        }

        // ② identifier が取れないとき: リスト先頭セルの右寄りを座標タップ
        //   セルが列挙できればそれを、なければ画面上部の行帯を狙う。
        let firstCell = app.cells.element(boundBy: 0)
        if firstCell.waitForExistence(timeout: 5) {
            // 右2/3が遷移領域なので、右寄り(dx=0.75)・縦中央(dy=0.5)を叩く
            firstCell.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.5)).tap()
            return true
        }
        // セルも取れない場合の最終手段: 画面全体の上部・右寄りを座標タップ
        let point = app.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.28))
        point.tap()
        return true
    }

    /// 識別子の要素が見えたらタップする（可視ボタン向け。packAdd 系）。
    @MainActor
    @discardableResult
    private func tap(_ app: XCUIApplication, _ identifier: String, timeout: TimeInterval = 8) -> Bool {
        let candidates = [
            app.buttons[identifier],
            app.otherElements[identifier],
            app.cells[identifier],
            app.links[identifier]
        ]
        for element in candidates where element.waitForExistence(timeout: 2) {
            if element.isHittable {
                element.tap()
                return true
            }
            element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            return true
        }
        let primary = app.buttons[identifier]
        if primary.waitForExistence(timeout: timeout) {
            primary.tap()
            return true
        }
        return false
    }

    /// 先頭アイテムの数量部分をタップする。
    /// itemRow_quantity は全行にあり、さらに行全体のボタン（ラベル＝名称）にも同じ identifier が伝わるため、
    /// app.buttons["itemRow_quantity"] は複数一致で失敗する。数量のラベル（「1.2kg、0、/、1」のように / を含む）で先頭を選ぶ。
    @MainActor
    @discardableResult
    private func tapFirstQuantity(_ app: XCUIApplication) -> Bool {
        let matches = app.buttons.matching(identifier: "itemRow_quantity")
        let quantity = matches.matching(NSPredicate(format: "label CONTAINS %@", "/")).firstMatch
        // ラベルで取れないときは、行のボタンの次に並ぶ数量ボタン（2番目）を使う
        let target = quantity.waitForExistence(timeout: 3) ? quantity : matches.element(boundBy: 1)
        guard target.exists else { return false }
        if target.isHittable {
            target.tap()
        } else {
            target.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
        return true
    }

    /// パック一覧（ルート）まで戻る。
    @MainActor
    private func popToRoot(_ app: XCUIApplication) {
        for _ in 0..<4 {
            if app.buttons["packAdd_button"].waitForExistence(timeout: 1) {
                break
            }
            let back = app.navigationBars.buttons.firstMatch
            if back.exists && back.isHittable { back.tap(); sleep(1) } else { break }
        }
    }
}
