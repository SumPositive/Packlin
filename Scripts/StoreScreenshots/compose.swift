// compose.swift
// fastlane snapshot の画面写真に、言葉と背景を付けて App Store 用の画像を作る
//
// 使い方（リポジトリ直下で）:
//   xcrun swift Scripts/StoreScreenshots/compose.swift [--only ja] [--scene 01AI] [--out フォルダ]
// 入力: fastlane/screenshots/<言語>/<機種>-<カット>.png
// 出力: fastlane/screenshots_store/<言語>/<機種>-<番号><名前>.png
//
// 文字組みは HTML(WebKit) に任せ、書き出しは App Store の指定サイズ・透過なしにそろえる
// 体調メモ（Condition）の同名スクリプトを元にしている。見た目はモチメモ用の「荷札と持ち物」

import AppKit
import WebKit

// MARK: - 内容

/// 1枚分の言葉
struct Copy { let tab, title, text: String }

/// 場面（並び順がそのまま App Store の並び順になる）
enum Scene: Int, CaseIterable {
    case ai, packing, packs, quantity, tags, gallery

    var fileName: String { ["01AI", "02Packing", "03Packs", "04Quantity", "05Tags", "06PublicPacks"][rawValue] }
    /// 取扱説明の前段と同じ色
    var tone: String { ["#087b85", "#19734c", "#1f6fd1", "#b85c00", "#7a4fc4", "#2a8048"][rawValue] }
    /// 端末に映す元画像
    var screen: String { ["06AIRequest", "07Packing", "01PackList", "04ItemDetail", "02ItemBrowse", "05PublicGallery"][rawValue] }
    /// 手前に拡大して重ねる吹き出しの元画像（数量の場面だけ）
    var bubble: String? { self == .quantity ? "03QuantityPanel" : nil }
}

/// 折り返してよい位置は <wbr> で示す
let copies: [String: [Copy]] = [
    "ja": [
        Copy(tab: "AIで作成", title: "いつものAIに<wbr>作ってもらう", text: "旅の予定を伝えるだけ。<wbr>AIが考えた持ち物を確認して、<wbr>パックに保存できます"),
        Copy(tab: "荷造り", title: "あとは詰めながら<wbr>チェック", text: "水着、日焼け止め、浮き輪。<wbr>バッグに入れたら、<wbr>一つずつチェック。"),
        Copy(tab: "パック", title: "行き先ごとに<wbr>まとめる", text: "出張・登山・家族旅行。<wbr>行き先ごとにパックを作り、<wbr>重さも一緒に確かめられます"),
        Copy(tab: "数量", title: "数と重さを<wbr>その場で", text: "行の数字を押すと<wbr>吹き出しが開き、<wbr>重さ・在庫・必要数を<wbr>すぐ変えられます"),
        Copy(tab: "タグ", title: "タグで<wbr>さっと絞る", text: "タグを押せば、<wbr>そのアイテムだけが並びます。<wbr>1つに複数のタグも付けられます"),
        Copy(tab: "公開パック", title: "みんなのリストを<wbr>使える", text: "ほかの人が公開したパックを、<wbr>自分のパックとして<wbr>取り込めます"),
    ],
    "en-US": [
        Copy(tab: "AI", title: "Ask your favorite AI", text: "Describe your trip. Review the suggested list and save it as a pack."),
        Copy(tab: "Packing", title: "Check as you pack", text: "Swimsuits, sunscreen, a swim ring. Check each item off as it goes in the bag."),
        Copy(tab: "Packs", title: "One pack per trip", text: "Business trip, hike, family vacation. Make a pack for each and see its weight too."),
        Copy(tab: "Quantity", title: "Counts and weight, right there", text: "Tap the numbers on a row to change weight, stock and needed count in a bubble."),
        Copy(tab: "Tags", title: "Filter by tag", text: "Tap a tag to show just those items. One item can have several tags."),
        Copy(tab: "Public packs", title: "Borrow lists from others", text: "Import packs other people have published as your own."),
    ],
    "de-DE": [
        Copy(tab: "KI", title: "Frag deine Lieblings-KI", text: "Reise beschreiben, Packliste prüfen und als Pack speichern."),
        Copy(tab: "Packen", title: "Einpacken und abhaken", text: "Badesachen, Sonnencreme, Schwimmring. Hake beim Packen alles einzeln ab."),
        Copy(tab: "Packs", title: "Ein Pack pro Reise", text: "Geschäftsreise, Wanderung, Familienurlaub: Erstelle für jede ein Pack und sieh auch das Gewicht."),
        Copy(tab: "Menge", title: "Menge und Gewicht sofort", text: "Tippe auf die Zahlen einer Zeile und ändere Gewicht, Bestand und Bedarf in einer Sprechblase."),
        Copy(tab: "Tags", title: "Nach Tag filtern", text: "Tippe auf einen Tag, und nur diese Objekte erscheinen. Ein Objekt kann mehrere Tags haben."),
        Copy(tab: "Öffentliche Packs", title: "Listen von anderen nutzen", text: "Übernimm Packs, die andere veröffentlicht haben, als dein eigenes Pack."),
    ],
    "es-ES": [
        Copy(tab: "IA", title: "Pídeselo a tu IA favorita", text: "Describe tu viaje, revisa la lista y guárdala como un pack."),
        Copy(tab: "Equipaje", title: "Marca lo que guardas", text: "Bañadores, protector solar, flotador. Marca cada cosa al meterla en la maleta."),
        Copy(tab: "Packs", title: "Un pack por viaje", text: "Viaje de trabajo, montaña, vacaciones en familia: crea un pack para cada uno y consulta también el peso."),
        Copy(tab: "Cantidad", title: "Cantidad y peso al momento", text: "Toca los números de una fila para cambiar peso, stock y cantidad necesaria en una burbuja."),
        Copy(tab: "Etiquetas", title: "Filtra por etiqueta", text: "Toca una etiqueta y solo verás esos ítems. Un ítem puede tener varias etiquetas."),
        Copy(tab: "Packs públicos", title: "Usa listas de otros", text: "Importa como tuyos los packs que otras personas han publicado."),
    ],
    "fr-FR": [
        Copy(tab: "IA", title: "Demandez à votre IA préférée", text: "Décrivez votre voyage, vérifiez la liste et créez votre pack."),
        Copy(tab: "Bagages", title: "Un objet, une coche", text: "Maillots, crème solaire, bouée… Cochez chaque objet en le rangeant dans la valise."),
        Copy(tab: "Packs", title: "Un pack par voyage", text: "Déplacement pro, randonnée, vacances en famille&nbsp;: créez un pack pour chacun et voyez aussi son poids."),
        Copy(tab: "Quantité", title: "Quantités et poids sur place", text: "Touchez les chiffres d’une ligne pour modifier poids, stock et quantité nécessaire dans une bulle."),
        Copy(tab: "Tags", title: "Filtrez par tag", text: "Touchez un tag pour n’afficher que ces éléments. Un élément peut avoir plusieurs tags."),
        Copy(tab: "Packs publics", title: "Profitez des listes des autres", text: "Importez comme les vôtres les packs publiés par d’autres personnes."),
    ],
    "it": [
        Copy(tab: "IA", title: "Chiedi alla tua IA preferita", text: "Descrivi il viaggio, controlla la lista e salvala come pack."),
        Copy(tab: "Bagagli", title: "In valigia? Spunta!", text: "Costumi, crema solare, ciambella. Spunta ogni cosa mentre la metti in valigia."),
        Copy(tab: "Pack", title: "Un pack per ogni viaggio", text: "Trasferta, escursione, vacanza in famiglia: crea un pack per ciascuno e controlla anche il peso."),
        Copy(tab: "Quantità", title: "Quantità e peso al volo", text: "Tocca i numeri di una riga per cambiare peso, scorte e quantità necessaria in un fumetto."),
        Copy(tab: "Tag", title: "Filtra per tag", text: "Tocca un tag per vedere solo quegli elementi. Un elemento può avere più tag."),
        Copy(tab: "Pack pubblici", title: "Usa le liste degli altri", text: "Importa come tuoi i pack pubblicati da altre persone."),
    ],
    "ko": [
        Copy(tab: "AI로 만들기", title: "늘 쓰는 AI에게 맡겨요", text: "여행 계획을 알려 주세요. AI가 추천한 준비물을 확인하고 팩으로 저장할 수 있어요."),
        Copy(tab: "짐 싸기", title: "짐을 싸면서<wbr>하나씩 체크", text: "수영복, 선크림, 튜브까지.<wbr>가방에 넣을 때마다<wbr>하나씩 체크하세요."),
        Copy(tab: "팩", title: "여행마다 하나의 팩", text: "출장, 등산, 가족 여행. 목적지마다 팩을 만들고 무게도 함께 확인할&nbsp;수&nbsp;있습니다"),
        Copy(tab: "수량", title: "수량과 무게를 그 자리에서", text: "행의 숫자를 누르면 말풍선에서 무게·재고·필요수를 바로 바꿀&nbsp;수&nbsp;있습니다"),
        Copy(tab: "태그", title: "태그로 빠르게 걸러 보기", text: "태그를 누르면 그 항목만 표시됩니다. 한 항목에 여러 태그를 붙일&nbsp;수&nbsp;있습니다"),
        Copy(tab: "공개 팩", title: "다른 사람의 리스트 활용", text: "다른 사람이 공개한 팩을 내 팩으로 가져올&nbsp;수&nbsp;있습니다"),
    ],
    "zh-Hant": [
        Copy(tab: "AI 製作", title: "交給常用的 AI<wbr>幫你列清單", text: "告訴 AI 你的旅行計畫，<wbr>確認建議的物品後，<wbr>就能存成行李包。"),
        Copy(tab: "整理行李", title: "邊收拾，邊勾選", text: "泳衣、防曬乳、兒童泳圈。<wbr>每放進一件，就勾選一項。"),
        Copy(tab: "行李包", title: "每趟旅程<wbr>一個行李包", text: "出差、登山、家庭旅行，<wbr>為每趟行程建立行李包，<wbr>也能同時確認重量"),
        Copy(tab: "數量", title: "當場調整<wbr>數量與重量", text: "點一下列上的數字，<wbr>就能在氣泡中<wbr>修改重量、庫存與需要數"),
        Copy(tab: "標籤", title: "用標籤快速篩選", text: "點一下標籤，<wbr>就只顯示那些物品。<wbr>一個物品可加上多個標籤"),
        Copy(tab: "公開行李包", title: "借用大家的清單", text: "把其他人公開的行李包，<wbr>匯入為自己的行李包"),
    ],
]

/// 機種ごとの大きさと配置（数値は書き出し画像のピクセル）
struct Device {
    let name: String
    let width, height: Int
    let scale: Double                     // 荷札・持ち物の大きさ（iPhone 17 Pro Max を 1 とする）
    let pad, pill, title, body: Int       // 荷札の左右の余白と文字の大きさ
    let tagTop: Int                       // 荷札の上端
    let textHeight: Int                   // 荷札の部分の最低の高さ（6枚で端末の位置をそろえる）
    let gap: Int                          // 荷札と端末のあいだ（持ち物を置く）
    let screenWidth, bezel, radius: Int   // 端末の幅・縁の太さ・角丸
    let tilt: Double                      // 端末の傾き（アイコンのバッグは 3.5°）
    let bubbleWidth, bubbleRadius: Int    // 手前に重ねる吹き出しの幅と角丸
    let bubbleTop: Int                    // 吹き出しの上端（端末の上端から）
}

let devices = [
    Device(name: "iPhone 17 Pro Max", width: 1320, height: 2868, scale: 1,
           pad: 80, pill: 54, title: 112, body: 54, tagTop: 150, textHeight: 1080, gap: 230,
           screenWidth: 1060, bezel: 24, radius: 150, tilt: 3.5,
           bubbleWidth: 1200, bubbleRadius: 64, bubbleTop: 700),
    // 横に広いので、傾きは小さめ
    Device(name: "iPad Pro 13-inch (M5)", width: 2064, height: 2752, scale: 1.3,
           pad: 170, pill: 66, title: 140, body: 64, tagTop: 170, textHeight: 1160, gap: 250,
           screenWidth: 1640, bezel: 40, radius: 90, tilt: 1.8,
           bubbleWidth: 1600, bubbleRadius: 64, bubbleTop: 560),
    // 縦が短いので荷札を小さめにし、端末の下は切り落とす
    Device(name: "iPhone Duo", width: 1398, height: 2034, scale: 0.78,
           pad: 110, pill: 42, title: 92, body: 42, tagTop: 110, textHeight: 770, gap: 150,
           screenWidth: 1040, bezel: 24, radius: 110, tilt: 3,
           bubbleWidth: 1180, bubbleRadius: 60, bubbleTop: 470),
]

// MARK: - 引数

func option(_ name: String) -> String? {
    guard let i = CommandLine.arguments.firstIndex(of: name),
          i + 1 < CommandLine.arguments.count else { return nil }
    return CommandLine.arguments[i + 1]
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let source = root.appendingPathComponent("fastlane/screenshots")
let output = option("--out").map { URL(fileURLWithPath: $0) }
    ?? root.appendingPathComponent("fastlane/screenshots_store")
let locales = option("--only").map { [$0] }
    ?? ["ja", "en-US", "de-DE", "es-ES", "fr-FR", "it", "ko", "zh-Hant"]
// 既存のカットを変更せず、指定した場面だけを再合成できるようにする
let scenes = Scene.allCases.filter { option("--scene") == nil || option("--scene") == $0.fileName }
if scenes.isEmpty { fail("対象の場面が見つかりません") }
let work = FileManager.default.temporaryDirectory
    .appendingPathComponent("store-screenshots-\(ProcessInfo.processInfo.processIdentifier)")
try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

// MARK: - 画像

func loadImage(_ url: URL) -> CGImage {
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        fail("元の画面写真がありません: \(url.path)\n先に fastlane screenshots を実行してください")
    }
    return image
}

func writePNG(_ image: CGImage, _ url: URL) {
    guard let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
        fail("書き出せません: \(url.path)")
    }
    CGImageDestinationAddImage(dst, image, nil)
    guard CGImageDestinationFinalize(dst) else { fail("書き出せません: \(url.path)") }
}

/// 透過なしの決まった大きさへ描き直す
func flatten(_ image: CGImage, width: Int, height: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    return ctx.makeImage()!
}

/// 数量の吹き出し（クリーム色の地）の範囲を返す。
/// 横いっぱいにクリーム色が続く行を本体とみなし、上の小さな三角は含めない
func bubbleRect(_ image: CGImage) -> CGRect? {
    let w = image.width, h = image.height
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let p = ctx.data!.bindMemory(to: UInt8.self, capacity: w * h * 4)
    func cream(_ x: Int, _ y: Int) -> Bool {
        let i = (y * w + x) * 4
        let r = Int(p[i]), g = Int(p[i + 1]), b = Int(p[i + 2])
        return 240 <= r && b <= 236 && 12 <= r - b && 5 <= g - b
    }
    let step = 4   // 間引いて数える
    var rows = [Int](repeating: 0, count: h)
    for y in stride(from: 0, to: h, by: step) {
        var n = 0
        for x in stride(from: 0, to: w, by: step) where cream(x, y) { n += 1 }
        rows[y] = n
    }
    guard let most = rows.max(), 0 < most else { return nil }
    let ys = rows.indices.filter { most / 2 <= rows[$0] && 0 < rows[$0] }
    let top = ys.first!, bottom = ys.last! + step
    var cols = [Int](repeating: 0, count: w)
    for x in stride(from: 0, to: w, by: step) {
        var n = 0
        for y in stride(from: top, to: bottom, by: step) where cream(x, y) { n += 1 }
        cols[x] = n
    }
    let colMost = cols.max()!
    let xs = cols.indices.filter { colMost * 3 / 10 <= cols[$0] && 0 < cols[$0] }
    let left = xs.first!, right = xs.last! + step
    return CGRect(x: left, y: top, width: right - left, height: bottom - top)
}

// MARK: - HTML

/// 見た目「荷札と持ち物」: アイコンと同じ小豆の斜めグラデの地に、ひもで吊るした生成りの荷札（言葉）、
/// その下に右へ傾けた端末（アイコンのバッグと同じ傾き）。アイコンのオレンジの四角と青い＋が、
/// 点線をたどって端末（パック）へ集まる。荷札の穴の補強リングと下の帯が場面の色
func html(_ scene: Scene, _ d: Device, _ locale: String) -> String {
    let copy = copies[locale]![scene.rawValue]
    func shot(_ name: String) -> URL { source.appendingPathComponent("\(locale)/\(d.name)-\(name).png") }
    // 別ボリュームの画像は WebKit が読めないことがあるので、作業フォルダへ写す
    let file = "\(locale)-\(d.width)-\(scene.rawValue).png"
    writePNG(loadImage(shot(scene.screen)), work.appendingPathComponent(file))
    var bubble = ""
    if let name = scene.bubble {
        let image = loadImage(shot(name))
        guard let rect = bubbleRect(image) else { fail("吹き出しが見つかりません: \(locale) \(d.name)-\(name)") }
        let crop = "\(locale)-\(d.width)-\(scene.rawValue)-bubble.png"
        writePNG(image.cropping(to: rect)!, work.appendingPathComponent(crop))
        bubble = "<div class='bubble'><img src='\(crop)'></div>"
    }
    // 英語の見出しは長いので、1行に収まる大きさにする（欧州語も同じ）
    let latin = !["ja", "ko", "zh-Hant"].contains(locale)
    var title = latin ? Int(Double(d.title) * 0.8) : d.title
    // AIと荷造りの見出しを荷札に収め、ほかの場面と端末の位置をそろえる
    if scene == .ai || scene == .packing {
        if d.name.hasPrefix("iPad") { title = latin ? 100 : 116 }
        if d.name == "iPhone Duo" { title = min(title, 85) }
    }
    let s = d.scale
    func px(_ v: Double) -> Int { Int((v * s).rounded()) }
    let no = String(format: "%02d", scene.rawValue + 1)
    let flip = scene.rawValue % 2 == 1   // 場面ごとに、ひもと持ち物の向きを左右入れ替える
    let check = "<svg class='check' viewBox='0 0 100 100'><circle cx='50' cy='50' r='46' fill='#ee8022'/>"
        + "<path d='M28 52 L44 67 L73 36' fill='none' stroke='#fff' stroke-width='12' "
        + "stroke-linecap='round' stroke-linejoin='round'/></svg>"
    // ひも: 画面の上端から荷札の穴まで
    let holeY = d.tagTop + px(76)
    let cx = d.width / 2
    let from = cx + (flip ? 1 : -1) * px(150)
    let string = """
    <svg class='string' width='\(d.width)' height='\(holeY + 10)'><path d='M\(from) -10 \
    C\(from + (flip ? -1 : 1) * px(40)) \(holeY / 3), \(cx + (flip ? 1 : -1) * px(30)) \(holeY * 2 / 3), \(cx) \(holeY)' \
    fill='none' stroke='#e7cfa6' stroke-width='\(px(9))' stroke-linecap='round'/></svg>
    """
    return """
    <!DOCTYPE html><html lang="\(locale)"><meta charset="utf-8"><style>
    * { margin: 0; padding: 0; box-sizing: border-box; }
    html, body { width: \(d.width)px; height: \(d.height)px; overflow: hidden; }
    body {
      --tone: \(scene.tone);
      position: relative;
      font-family: -apple-system, "Hiragino Sans", sans-serif;
      color: #2a211c;
      background:
        radial-gradient(rgba(255,235,215,.07) \(px(2.2))px, transparent \(px(2.9))px) 0 0 / \(px(26))px \(px(26))px,
        radial-gradient(ellipse at 50% 28%, rgba(255,220,190,.16), transparent 62%),
        linear-gradient(160deg, #bd5f57 0%, #9c4842 50%, #6f2e2c 100%);
      word-break: keep-all; overflow-wrap: anywhere;
    }
    .string { position: absolute; left: 0; top: 0; z-index: 3; }
    .text { position: relative; z-index: 2; min-height: \(d.textHeight)px; padding-top: \(d.tagTop)px; }
    .tag-wrap { width: \(d.width - d.pad * 2)px; margin: 0 auto; transform: rotate(\(flip ? 1.4 : -1.4)deg); transform-origin: 50% 0;
                filter: drop-shadow(0 \(px(22))px \(px(34))px rgba(40,10,8,.45)); }
    .tag {
      position: relative; padding: \(px(140))px \(px(60))px \(px(92))px; text-align: center;
      background:
        radial-gradient(rgba(120,80,40,.06) 1px, transparent 1.6px) 0 0 / 9px 7px,
        linear-gradient(180deg, #fffaf1, #f8eedd);
      clip-path: polygon(\(px(110))px 0, calc(100% - \(px(110))px) 0, 100% \(px(110))px,
                         100% 100%, 0 100%, 0 \(px(110))px);
    }
    /* 穴と補強リング（場面の色） */
    .hole { position: absolute; left: 50%; top: \(px(44))px; width: \(px(64))px; height: \(px(64))px; margin-left: -\(px(32))px;
            border-radius: 50%; background: #8a3d38;
            box-shadow: 0 0 0 \(px(14))px var(--tone), inset 0 \(px(4))px \(px(8))px rgba(0,0,0,.45); }
    /* 下の帯とミシン目 */
    .tag::after { content: ""; position: absolute; left: 0; right: 0; bottom: 0; height: \(px(32))px; background: var(--tone); }
    .tag::before { content: ""; position: absolute; left: \(px(30))px; right: \(px(30))px; bottom: \(px(54))px;
                   border-top: \(px(4))px dashed rgba(120,80,50,.35); }
    .meta { display: inline-flex; align-items: center; gap: .45em; padding: .2em .85em; border-radius: 9em;
            background: var(--tone); color: #fff; font-size: \(d.pill)px; font-weight: 700; line-height: 1.35; }
    .meta b { font-weight: 800; opacity: .78; }
    h1 { margin-top: .3em; font-size: \(title)px; font-weight: 800; line-height: 1.25; text-wrap: balance; }
    .check { width: .8em; height: .8em; vertical-align: -.07em; margin-right: .2em; }
    p { margin: .45em auto \(px(24))px; font-size: \(d.body)px; font-weight: 500; line-height: 1.5; text-wrap: balance; color: #6b5040; }
    img { display: block; width: 100%; }
    main { position: relative; z-index: 1; padding-top: \(d.gap)px; }
    .screen {
      width: \(d.screenWidth)px; margin: 0 auto; overflow: hidden; background: #fff;
      border: \(d.bezel)px solid #1d1d1f; border-radius: \(d.radius)px;
      box-shadow: 0 0 0 \(px(5))px #f6e9d6, 0 \(px(40))px \(px(100))px rgba(30,5,5,.55);
      transform: rotate(\(flip ? -d.tilt : d.tilt)deg); transform-origin: 50% 0;
    }
    /* 吹き出しは端末の手前に拡大して重ね、少し傾けて貼り付けたように見せる */
    .bubble {
      position: absolute; left: 50%; top: \(d.gap + d.bubbleTop)px; z-index: 2;
      width: \(d.bubbleWidth)px; margin-left: -\(d.bubbleWidth / 2)px; overflow: hidden;
      border-radius: \(d.bubbleRadius)px; box-shadow: 0 0 0 \(px(6))px var(--tone), 0 30px 90px rgba(0,0,0,.5);
      transform: rotate(-2deg);
    }
    /* アイコンの持ち物 */
    .item { position: absolute; z-index: 3; box-shadow: 0 \(px(14))px \(px(30))px rgba(40,10,8,.42); }
    .sq { border-radius: 26%; background: linear-gradient(#f6ab48, #ee8022); }
    .plus { border-radius: 50%; background: linear-gradient(#74c6ff, #54b3f5); }
    .plus::before, .plus::after { content: ""; position: absolute; left: 50%; top: 50%; background: #f8f8f8;
                                  border-radius: 9em; transform: translate(-50%, -50%); }
    .plus::before { width: 42%; height: 12%; }
    .plus::after  { width: 12%; height: 42%; }
    .dot { position: absolute; z-index: 3; border-radius: 50%; background: #f3d2bd; }
    </style><body>
    \(string)
    <div class="text"><div class="tag-wrap"><div class="tag"><i class="hole"></i>
      <span class="meta"><b>\(no)</b>\(copy.tab)</span>
      <h1>\(check)\(copy.title)</h1><p>\(copy.text)</p>
    </div></div></div>
    <main><div class="screen"><img src="\(file)"></div>\(bubble)\(items(d, flip, lower: bubble.isEmpty))</main>
    </body></html>
    """
}

/// アイコンのオレンジの四角2つと青い＋を端末のまわりに置き、点線で端末の中へつなぐ（main の中の座標）
func items(_ d: Device, _ flip: Bool, lower: Bool) -> String {
    let s = d.scale, w = Double(d.width), g = Double(d.gap)
    var html = ""
    func at(_ x: Double, _ size: Double) -> Double { flip ? w - x - size : x }
    func item(_ cls: String, x: Double, y: Double, size: Double, rot: Double) {
        html += "<i class='item \(cls)' style='left:\(Int(at(x, size)))px;top:\(Int(y))px;"
            + "width:\(Int(size))px;height:\(Int(size))px;transform:rotate(\((flip ? -rot : rot)))deg)'></i>"
    }
    // 持ち物側ほど小さく、端末側ほど大きい点を4つ
    func dots(_ a: (Double, Double), _ b: (Double, Double)) {
        for i in 1...3 {
            let t = Double(i) / 3, r = (6 + Double(i) * 1.8) * s
            let x = a.0 + (b.0 - a.0) * t, y = a.1 + (b.1 - a.1) * t
            html += "<i class='dot' style='left:\(Int(at(x - r, r * 2)))px;top:\(Int(y - r))px;"
                + "width:\(Int(r * 2))px;height:\(Int(r * 2))px'></i>"
        }
    }
    // 端末の上の縁（傾いている）の y。x は画像の左端から
    let left = (w - Double(d.screenWidth)) / 2
    func edge(_ x: Double) -> Double {
        let t = tan((flip ? -d.tilt : d.tilt) * .pi / 180)
        return g + ((flip ? w - x : x) - w / 2) * t
    }
    let a = 150 * s, b = 140 * s, c = 120 * s
    let sq1 = (x: left - a * 0.35, y: g * 0.08)
    let plus = (x: w - left - b * 0.6, y: g * 0.02)
    let sq2 = (x: w - left - c * 0.55, y: g + 620 * s)
    item("sq", x: sq1.x, y: sq1.y, size: a, rot: -9)
    item("plus", x: plus.x, y: plus.y, size: b, rot: 0)
    if lower { item("sq", x: sq2.x, y: sq2.y, size: c, rot: 8) }   // 吹き出しの場面は重なるので置かない
    // 点は端末の縁の手前で止める
    let x1 = left + 300 * s, x2 = w - left - 280 * s
    dots((sq1.x + a * 1.0, sq1.y + a * 0.6), (x1, edge(x1) - 26 * s))
    dots((plus.x, plus.y + b * 0.6), (x2, edge(x2) - 26 * s))
    return html
}

// MARK: - 書き出し

/// 1枚ずつ順に読み込んで撮る
final class Renderer: NSObject, WKNavigationDelegate {
    private var jobs: [(Scene, Device, String)] = []
    private let web = WKWebView(frame: .zero)
    private var count = 0

    override init() {
        super.init()
        web.navigationDelegate = self
        for locale in locales {
            guard copies[locale] != nil else { fail("未対応の言語です: \(locale)") }
            for d in devices { for s in scenes { jobs.append((s, d, locale)) } }
        }
    }

    func next() {
        guard let (scene, d, locale) = jobs.first else {
            try? FileManager.default.removeItem(at: work)
            print("\(count) 枚を書き出しました: \(output.path)")
            exit(0)
        }
        web.setFrameSize(NSSize(width: d.width, height: d.height))
        let page = work.appendingPathComponent("page.html")
        try! html(scene, d, locale).write(to: page, atomically: true, encoding: .utf8)
        web.loadFileURL(page, allowingReadAccessTo: work)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let (scene, d, locale) = jobs.removeFirst()
        // 文字が想定より高いと端末の位置がずれるので知らせる。画像の読み込み漏れは失敗にする
        let js = """
        [[...document.images].every(i => i.complete && 0 < i.naturalWidth),
         document.querySelector('.text').offsetHeight]
        """
        webView.evaluateJavaScript(js) { result, _ in
            let values = result as? [Any] ?? []
            guard values.first as? Bool == true else { fail("画像を読み込めません: \(locale) \(d.name) \(scene.fileName)") }
            if let height = (values.last as? NSNumber)?.intValue, d.textHeight < height {
                print("注意: 文字が \(height - d.textHeight)px はみ出して端末が下がります: \(locale) \(d.name) \(scene.fileName)")
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                webView.takeSnapshot(with: nil) { image, error in
                    guard let cg = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
                        fail("撮影に失敗しました: \(String(describing: error))")
                    }
                    let dir = output.appendingPathComponent(locale)
                    try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    writePNG(flatten(cg, width: d.width, height: d.height),
                             dir.appendingPathComponent("\(d.name)-\(scene.fileName).png"))
                    self.count += 1
                    self.next()
                }
            }
        }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let renderer = Renderer()
renderer.next()
app.run()
