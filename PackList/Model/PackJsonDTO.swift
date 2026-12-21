//
//  PackJsonDTO.swift
//  PackList
//
//  Created by sumpo on 2025/09/23.
//

import Foundation

/// 全パックをまとめたバックアップ用DTO
struct BackupJsonDTO: Codable {
    let productName: String
    let copyright: String
    let version: String
    let exportedAt: Date
    let packs: [PackJsonDTO]

    enum CodingKeys: String, CodingKey {
        case productName = "ProductName"
        case copyright
        case version
        case exportedAt
        case packs
    }
}

// AIへの依頼後に元の内容が変化していないか比較する
struct PackJsonDTO: Codable, Equatable {
    /// グループやアイテム構造を内包するDTO
    struct Group: Codable, Equatable {
        struct Item: Codable, Equatable {
            /// JSONには含めないが、従来形式との互換性維持のために残しておく
            let id: M3Item.ID?
            /// 並び順はインポート時に採番するためオプショナルに変更
            let order: Int?
            let name: String
            let memo: String
            let check: Bool
            /// stockもアプリ内で決定するので任意扱い
            let stock: Int?
            let need: Int
            let weight: Int
            /// タグ。旧形式のJSONには無いので任意扱い（空のときは書き出さない）
            var tags: [String]? = nil
        }

        let id: M2Group.ID?
        let order: Int?
        let name: String
        let memo: String
        let items: [Item]
        /// タグ式で追加したアイテムの入れ物（「タグ式グループ」）なら true。旧形式には無いので任意扱い
        var isTagModeGroup: Bool? = nil
    }

    /// 生成元アプリを識別するための名称（JSONではProductNameキー）
    let productName: String
    let copyright: String
    let version: String
    let id: M1Pack.ID?
    let order: Int?
    let name: String
    let memo: String
    let createdAt: Date
    let groups: [Group]
    /// 分類方式（PackClassifyMode.rawValue: "group" / "tag"）。旧形式には無いので任意扱いで、無ければグループ式
    var classifyMode: String? = nil

    /// ChatGPTへ指示するキー名に合わせてプロパティをマッピング
    enum CodingKeys: String, CodingKey {
        case productName = "ProductName"
        case copyright
        case version
        case id
        case order
        case name
        case memo
        case createdAt
        case groups
        case classifyMode
    }
}

extension M1Pack {
    func exportRepresentation() -> PackJsonDTO {
        PackJsonDTO(
            productName: PACK_JSON_DTO_PRODUCT_NAME, // 共有時にアプリ名を残す
            copyright: PACK_JSON_DTO_COPYRIGHT, // Load時に差異チェック
            version: PACK_JSON_DTO_VERSION, // Load時に差異チェックしてマイグレション
            id: nil, // 読み込み側で生成
            order: nil, // 読み込み側で決定
            name: name,
            memo: memo,
            createdAt: createdAt,
            groups: child
                .sorted { $0.order < $1.order }
                .map { $0.exportRepresentation() },
            classifyMode: classifyMode.rawValue
        )
    }

    /// バックアップ用。IDを含めてエクスポートすることで、インポート時にIDで同一パックを照合できる
    func backupRepresentation() -> PackJsonDTO {
        PackJsonDTO(
            productName: PACK_JSON_DTO_PRODUCT_NAME,
            copyright: PACK_JSON_DTO_COPYRIGHT,
            version: PACK_JSON_DTO_VERSION,
            id: id, // バックアップではIDを保持してインポート側の重複判定に使う
            order: nil,
            name: name,
            memo: memo,
            createdAt: createdAt,
            groups: child
                .sorted { $0.order < $1.order }
                .map { $0.exportRepresentation() },
            classifyMode: classifyMode.rawValue
        )
    }
}

extension M2Group {
    func exportRepresentation() -> PackJsonDTO.Group {
        PackJsonDTO.Group(
            id: nil, // グループIDも読み込み側で生成
            order: nil,
            name: name,
            memo: memo,
            items: child
                .sorted { $0.order < $1.order }
                .map { $0.exportRepresentation() },
            // 「タグ式グループ」だけ印を付ける（それ以外は書き出さない）
            isTagModeGroup: parent?.tagModeGroupID == id ? true : nil
        )
    }
}

extension M3Item {
    func exportRepresentation() -> PackJsonDTO.Group.Item {
        PackJsonDTO.Group.Item(
            id: nil, // 読み込み側で生成
            order: nil,
            name: name,
            memo: memo,
            check: check,
            stock: stock,
            need: need,
            weight: weight,
            tags: tags.isEmpty ? nil : tags
        )
    }
}
