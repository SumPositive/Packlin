//
//  SnapshotSupport.swift
//  PackList
//
//  fastlane snapshot（スクショ自動撮影）実行中かどうかを判定するヘルパー。
//  SnapshotHelper が起動引数 -FASTLANE_SNAPSHOT YES を付けるので、それを読む。
//  撮影時だけ広告を隠したり、公開パック一覧にサンプルを流し込むために使う。
//

import Foundation

enum SnapshotSupport {
    // 荷造り撮影用の分岐はシミュレータだけで有効にする
    static var isPacking: Bool {
        #if targetEnvironment(simulator)
        packingSample != nil
        #else
        false
        #endif
    }

    /// fastlane snapshot による撮影中なら true。
    /// SnapshotHelper が UserDefaults 経由で -FASTLANE_SNAPSHOT YES をセットする。
    static var isRunningSnapshot: Bool {
        UserDefaults.standard.bool(forKey: "FASTLANE_SNAPSHOT")
    }
}

#if targetEnvironment(simulator)
import SwiftData

extension SnapshotSupport {
    // 依頼例と同じ沖縄旅行を使い、実際のAIには送信しない
    static let packingSample: [String]? = {
        guard isRunningSnapshot, UserDefaults.standard.bool(forKey: "snapshot.packing") else { return nil }
        let samples = [
            "ja": "沖縄旅行（3泊4日）|海遊び|子ども|衣類|水着|日焼け止め|子ども用浮き輪|ビーチサンダル|ラッシュガード|ビーチタオル|帽子|着替え|パジャマ|下着",
            "en": "Okinawa · 4 days|Beach|Kids|Clothes|Swimsuits|Sunscreen|Kids’ swim ring|Flip-flops|Rash guard|Beach towels|Sun hats|Spare outfits|Pajamas|Underwear",
            "de": "Okinawa · 4 Tage|Strand|Kinder|Kleidung|Badesachen|Sonnencreme|Schwimmring|Badeschuhe|UV-Shirt|Strandtücher|Sonnenhüte|Wechselkleidung|Schlafanzüge|Unterwäsche",
            "es": "Okinawa · 4 días|Playa|Niños|Ropa|Bañadores|Protector solar|Flotador infantil|Chanclas|Camiseta UV|Toallas de playa|Gorras|Mudas de ropa|Pijamas|Ropa interior",
            "fr": "Okinawa · 4 jours|Plage|Enfants|Vêtements|Maillots de bain|Crème solaire|Bouée enfant|Tongs|T-shirt anti-UV|Serviettes de plage|Chapeaux|Tenues de rechange|Pyjamas|Sous-vêtements",
            "it": "Okinawa · 4 giorni|Spiaggia|Bambini|Vestiti|Costumi da bagno|Crema solare|Ciambella da mare|Infradito|Maglietta UV|Teli da mare|Cappelli|Cambi|Pigiami|Biancheria",
            "ko": "오키나와 3박 4일|물놀이|아이|의류|수영복|선크림|어린이용 튜브|슬리퍼|래시가드|비치 타월|모자|갈아입을 옷|잠옷|속옷",
            "zh": "沖繩四天三夜|玩水|兒童|衣物|泳衣|防曬乳|兒童泳圈|海灘拖鞋|防曬衣|海灘毛巾|遮陽帽|換洗衣物|睡衣|內衣褲"
        ]
        return samples[String(Bundle.main.preferredLocalizations.first?.prefix(2) ?? "en")]?.components(separatedBy: "|")
    }()

    // 用意済み、チェック済み、数が足りない状態を同じ画面に並べる
    @MainActor
    static func packingContainer(_ schema: Schema, sample: [String]) throws -> ModelContainer {
        let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        let container = try ModelContainer(for: schema, configurations: [config])
        let context = container.mainContext
        let pack = M1Pack(id: "okinawa", name: sample[0])
        pack.classifyMode = .tag
        context.insert(pack)
        let group = pack.groupForNewItem()
        let counts = [3, 1, 1, 3, 1, 3, 3, 6, 3, 9]
        for (index, name) in sample.dropFirst(4).enumerated() {
            let tags = index == 2 || index == 4 ? [sample[1], sample[2]] : [sample[index < 7 ? 1 : 3]]
            let item = M3Item(name: name, check: [0, 1, 3].contains(index),
                              stock: index == 5 ? 2 : counts[index], need: counts[index],
                              tags: tags, order: index, parent: group)
            context.insert(item)
        }
        try context.save()
        return container
    }
}
#endif
