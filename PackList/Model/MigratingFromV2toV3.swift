//  旧データ移行サービス
//  V2 CoreDataストアからV3 SwiftDataモデルへの移行をまとめる
//

import Foundation
import SwiftData
import CoreData

struct MigratingFromV2toV3 {
    /// 移行の結果。呼び出し元はこれを見てサンプルを入れるか決める
    enum Outcome: Equatable {
        /// 移行済み、または移行するものがない。サンプルを入れてよい
        case completed
        /// 旧データがあるのに移行できなかった（または確認できなかった）。次回起動で再試行するので、サンプルを入れない
        case failed

        var allowsSampleLoading: Bool { self == .completed }
    }

    // Migrate 完了フラグ
    private let migrationFlagKey = "MigratingFromV2toV3.migrated"
    // 旧データの移行に失敗したことがある印。立っている間は「パックがある＝移行済み」とみなさない
    // （失敗後に利用者が作ったパックを移行済みデータと取り違えて、再試行が止まるのを防ぐ）
    private let migrationFailedKey = "MigratingFromV2toV3.failed"

    private let userDefaults: UserDefaults

    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
    }

    @MainActor
    @discardableResult
    func migrateIfNeeded(modelContainer: ModelContainer, documentsReady: Bool) -> Outcome {
        guard userDefaults.bool(forKey: migrationFlagKey) == false else {
            // Migrate 完了
            return .completed
        }
        let failedBefore = userDefaults.bool(forKey: migrationFailedKey)

        let context = modelContainer.mainContext
        let packs: [M1Pack]
        do {
            packs = try context.fetch(FetchDescriptor<M1Pack>())
        } catch {
            // 移行前の既存データ確認失敗をAnalyticsへ送り、DB状態の問題分析に使う
            logError(error, domain: "legacy_migration_prefetch", message: "移行前パック取得失敗")
            // 完了フラグは立てずに次回へ回す。サンプルも入れない
            // 失敗の印も残す（残さないと、この後に利用者が作ったパックを次回「移行済みデータ」と取り違えて完了にしてしまう）
            // 旧データが実は無かった場合も、次回の走査で旧ストアが見つからなければ完了になるので害はない
            userDefaults.set(true, forKey: migrationFailedKey)
            return .failed
        }
        if !packs.isEmpty && !failedBefore {
            // 移行済みデータ（または移行後に作られたデータ）がある。Migrate 完了フラグをセットする
            userDefaults.set(true, forKey: migrationFlagKey)
            return .completed
        }

        // 本体と付属ファイルがそろうまで旧DBを開かず、次回起動で再試行する
        guard documentsReady else {
            userDefaults.set(true, forKey: migrationFailedKey)
            return .failed
        }

        // V2-CoreDataで使用されているSQLiteへのパスを求める
        // 旧ストア（E1 を持つ Core Data）だけを対象にする。Firebase など無関係な SQLite の失敗を移行失敗と数えないため
        var failed = false
        // 今回移した旧DBを先に調べ、読めないときは古い退避版で移行を完了しない
        let destination = URL.applicationSupportDirectory.appending(path: "LegacyDocuments", directoryHint: .isDirectory)
        let moved = BackupFolder.movedLegacyItems(defaults: userDefaults, destination: destination)
        let urls = candidateStoreURLs()
        let preferred = Self.preferredStores(in: urls, moved: moved)
        stores: for url in preferred + urls.filter({ !preferred.contains($0) }) {
            let isPreferred = preferred.contains(url)
            switch storeKind(url) {
            case .legacy:
                break
            case .notLegacy:
                continue
            case .unreadable(let error):
                // 旧DBの名前のファイルが読めないのは「対象外」ではなく読み込み失敗。完了にせず次回へ回す
                // ほかの名前の SQLite（Firebase など）は旧DBではないとみなして無視する
                guard Self.legacyFileNames.contains(url.lastPathComponent) else { continue }
                logError(error, domain: "legacy_migration_metadata", message: "旧DBメタデータ取得失敗 \(url.lastPathComponent)")
                failed = true
                if isPreferred { break stores }
                continue
            }
            do {
                let legacyStack = try LegacyCoreDataStack(storeURL: url)
                let legacyPacks = try legacyStack.fetchPacks()
                // 今回のDBが空なら、削除済みのパックを過去の版から復活させない
                if legacyPacks.isEmpty {
                    if isPreferred { break }
                    continue
                }

                // 失敗後に利用者が作ったパックがあれば、その後ろへ並べる
                let baseOrder = packs.map { $0.order }.max().map { $0 + ORDER_SPARSE } ?? 0
                importLegacyPacks(legacyPacks, into: context, baseOrder: baseOrder)
                if context.hasChanges {
                    do {
                        try context.save()
                    } catch {
                        // 途中まで入れたデータが後の自動保存で残ると、再試行で二重になるので取り消す
                        context.rollback()
                        throw error
                    }
                    context.undoManager?.removeAllActions()
                }
                markCompleted()
                return .completed
            } catch {
                // 旧DB移行失敗をAnalyticsへ送り、移行できないストアの傾向分析に使う
                logError(error, domain: "legacy_migration", message: "旧DB移行失敗 \(url.lastPathComponent)")
                failed = true
                if isPreferred { break }
            }
        }

        if failed {
            // 完了フラグは立てず、失敗の印を残して次回起動で再試行する
            userDefaults.set(true, forKey: migrationFailedKey)
            return .failed
        }
        // 旧ストアがない、または中が空だった。移行するものはない
        markCompleted()
        return .completed
    }

    private func markCompleted() {
        userDefaults.set(true, forKey: migrationFlagKey)
        userDefaults.removeObject(forKey: migrationFailedKey)
    }

    /// V2 で使っていた SQLite のファイル名。この名前のファイルが読めないときは移行失敗として再試行する
    private static let legacyFileNames = [
        "AzPackList.sqlite", // これがV2本番使用名
        "PackList.sqlite",
        "PackListData.sqlite"
    ]

    /// SQLite ファイルの種類
    private enum StoreKind {
        /// V2 の旧ストア（Core Data のメタデータに E1 エンティティがある）
        case legacy
        /// メタデータは読めたが旧ストアではない
        case notLegacy
        /// メタデータを読めなかった（Core Data 以外の SQLite、または壊れた・開けない旧ストア）
        case unreadable(Error)
    }

    private func storeKind(_ url: URL) -> StoreKind {
        let metadata: [String: Any]
        do {
            metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        } catch {
            return .unreadable(error)
        }
        let hashes = metadata[NSStoreModelVersionHashesKey] as? [String: Any]
        return hashes?["E1"] != nil ? .legacy : .notLegacy
    }

    // 同名の過去の退避版より、今回移した本体やフォルダ内のDBを優先する
    static func preferredStores(in urls: [URL], moved: [URL]) -> [URL] {
        let roots = moved.map { $0.standardizedFileURL.path }
        let matches = urls.filter { url in
            let path = url.standardizedFileURL.path
            return roots.contains { path == $0 || path.hasPrefix($0 + "/") }
        }
        // 移動済みの本体が列挙できない場合も、読み取り失敗として再試行する
        let known = moved.filter { legacyFileNames.contains($0.lastPathComponent) }
        return Set(matches + known).sorted { lhs, rhs in
            let a = legacyFileNames.firstIndex(of: lhs.lastPathComponent) ?? Int.max
            let b = legacyFileNames.firstIndex(of: rhs.lastPathComponent) ?? Int.max
            return a == b ? lhs.path < rhs.path : a < b
        }
    }

    /// V2-CoreDataで使用されているSQLiteへのパスを求める
    private func candidateStoreURLs() -> [URL] {
        let fileManager = FileManager.default
        let searchDirectories: [FileManager.SearchPathDirectory] = [
            .applicationSupportDirectory,
            .documentDirectory
        ]
        let preferredFileNames = Self.legacyFileNames

        var candidates: [URL] = []
        for directory in searchDirectories {
            guard let baseURL = fileManager.urls(for: directory, in: .userDomainMask).first else { continue }

            for fileName in preferredFileNames {
                let url = baseURL.appendingPathComponent(fileName)
                if fileManager.fileExists(atPath: url.path) {
                    candidates.append(url)
                }
            }

            if let enumerator = fileManager.enumerator(at: baseURL, includingPropertiesForKeys: nil) {
                for case let url as URL in enumerator where url.pathExtension.lowercased() == "sqlite" {
                    candidates.append(url)
                }
            }
        }

        var seen = Set<String>()
        return candidates.filter { seen.insert($0.path).inserted }
    }

    @MainActor
    private func importLegacyPacks(_ legacyPacks: [LegacyPackDTO], into context: ModelContext, baseOrder: Int) {
        let sortedPacks = legacyPacks
            .sorted { ll, rr in
                if ll.order == rr.order {
                    return ll.name.localizedCompare(rr.name) == .orderedAscending
                }
                return ll.order < rr.order
            }

        for (packIndex, packDTO) in sortedPacks.enumerated() {
            let pack = M1Pack(
                name: packDTO.name,
                memo: packDTO.memo,
                createdAt: Date().addingTimeInterval(TimeInterval(-packIndex)),
                order: baseOrder + packIndex * ORDER_SPARSE
            )
            context.insert(pack)

            let groups = packDTO.groups
                .sorted { ll, rr in
                    if ll.order == rr.order {
                        return ll.name.localizedCompare(rr.name) == .orderedAscending
                    }
                    return ll.order < rr.order
                }

            for (groupIndex, groupDTO) in groups.enumerated() {
                let group = M2Group(
                    name: groupDTO.name,
                    memo: groupDTO.memo,
                    order: groupIndex * ORDER_SPARSE,
                    parent: pack
                )
                context.insert(group)
                pack.child.append(group)

                let items = groupDTO.items
                    .sorted { ll, rr in
                        if ll.order == rr.order {
                            return ll.name.localizedCompare(rr.name) == .orderedAscending
                        }
                        return ll.order < rr.order
                    }

                for (itemIndex, itemDTO) in items.enumerated() {
                    let check: Bool
                    if itemDTO.need <= 0 {
                        check = false
                    } else {
                        check = itemDTO.stock >= itemDTO.need
                    }

                    let item = M3Item(
                        name: itemDTO.name,
                        memo: itemDTO.memo,
                        check: check,
                        stock: max(itemDTO.stock, 0),
                        need: max(itemDTO.need, 0),
                        weight: max(itemDTO.weight, 0),
                        order: itemIndex * ORDER_SPARSE,
                        parent: group
                    )
                    context.insert(item)
                    group.child.append(item)
                }
            }
        }
    }
}

// MARK: - Legacy CoreData Stack

/// V2-CoreData Stack に PackList5（V2最終版）の構造を適用させる
private struct LegacyCoreDataStack {
    let context: NSManagedObjectContext

    init(storeURL: URL) throws {
        let model = LegacyCoreDataStack.makeModel()
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let options: [String: Any] = [
            NSMigratePersistentStoresAutomaticallyOption: true,
            NSInferMappingModelAutomaticallyOption: true
        ]
        try coordinator.addPersistentStore(ofType: NSSQLiteStoreType, configurationName: nil, at: storeURL, options: options)

        let context = NSManagedObjectContext(concurrencyType: .privateQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        context.mergePolicy = NSMergeByPropertyObjectTrumpMergePolicy
        self.context = context
    }

    func fetchPacks() throws -> [LegacyPackDTO] {
        var result: [LegacyPackDTO] = []
        var fetchError: Error?
        context.performAndWait {
            do {
                let request = NSFetchRequest<NSManagedObject>(entityName: "E1")
                request.returnsObjectsAsFaults = false
                let objects = try context.fetch(request)
                result = objects.map { LegacyPackDTO(managedObject: $0) }
            } catch {
                fetchError = error
            }
        }
        if let fetchError { throw fetchError }
        return result
    }

    /// PackList5（V2最終版）の構造
    private static func makeModel() -> NSManagedObjectModel {
        let model = NSManagedObjectModel()

        let e1 = NSEntityDescription()
        e1.name = "E1"
        e1.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let e2 = NSEntityDescription()
        e2.name = "E2"
        e2.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let e3 = NSEntityDescription()
        e3.name = "E3"
        e3.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        let e4 = NSEntityDescription()
        e4.name = "E4photo"
        e4.managedObjectClassName = NSStringFromClass(NSManagedObject.self)

        // MARK: E1 Attributes
        e1.properties = [
            LegacyCoreDataStack.stringAttribute(name: "name"),
            LegacyCoreDataStack.stringAttribute(name: "note"),
            LegacyCoreDataStack.int32Attribute(name: "row"),
            LegacyCoreDataStack.int16Attribute(name: "sumNoCheck"),
            LegacyCoreDataStack.int16Attribute(name: "sumNoGray"),
            LegacyCoreDataStack.int32Attribute(name: "sumWeightNed"),
            LegacyCoreDataStack.int32Attribute(name: "sumWeightStk")
        ]

        // MARK: E2 Attributes
        e2.properties = [
            LegacyCoreDataStack.stringAttribute(name: "name"),
            LegacyCoreDataStack.stringAttribute(name: "note"),
            LegacyCoreDataStack.int32Attribute(name: "row"),
            LegacyCoreDataStack.int16Attribute(name: "sumNoCheck"),
            LegacyCoreDataStack.int16Attribute(name: "sumNoGray"),
            LegacyCoreDataStack.int32Attribute(name: "sumWeightNed"),
            LegacyCoreDataStack.int32Attribute(name: "sumWeightStk")
        ]

        // MARK: E3 Attributes
        e3.properties = [
            LegacyCoreDataStack.int16Attribute(name: "lack"),
            LegacyCoreDataStack.stringAttribute(name: "name"),
            LegacyCoreDataStack.int16Attribute(name: "need"),
            LegacyCoreDataStack.int16Attribute(name: "noCheck"),
            LegacyCoreDataStack.int16Attribute(name: "noGray"),
            LegacyCoreDataStack.stringAttribute(name: "note"),
            LegacyCoreDataStack.stringAttribute(name: "photoUrl"),
            LegacyCoreDataStack.int32Attribute(name: "row"),
            LegacyCoreDataStack.stringAttribute(name: "shopKeyword"),
            LegacyCoreDataStack.stringAttribute(name: "shopNote"),
            LegacyCoreDataStack.stringAttribute(name: "shopUrl"),
            LegacyCoreDataStack.int16Attribute(name: "stock"),
            LegacyCoreDataStack.int32Attribute(name: "weight"),
            LegacyCoreDataStack.int32Attribute(name: "weightLack"),
            LegacyCoreDataStack.int32Attribute(name: "weightNed"),
            LegacyCoreDataStack.int32Attribute(name: "weightStk")
        ]

        // MARK: E4 Attributes
        e4.properties = [
            LegacyCoreDataStack.binaryAttribute(name: "photoData")
        ]

        // Relationships
        let e1Childs = LegacyCoreDataStack.relationship(name: "childs", destination: e2, minCount: 0, maxCount: 0, deleteRule: .nullifyDeleteRule)
        let e2Parent = LegacyCoreDataStack.relationship(name: "parent", destination: e1, minCount: 0, maxCount: 1, deleteRule: .nullifyDeleteRule)
        e1Childs.inverseRelationship = e2Parent
        e2Parent.inverseRelationship = e1Childs

        let e2Childs = LegacyCoreDataStack.relationship(name: "childs", destination: e3, minCount: 0, maxCount: 0, deleteRule: .nullifyDeleteRule)
        let e3Parent = LegacyCoreDataStack.relationship(name: "parent", destination: e2, minCount: 0, maxCount: 1, deleteRule: .nullifyDeleteRule)
        e2Childs.inverseRelationship = e3Parent
        e3Parent.inverseRelationship = e2Childs

        let e3Photo = LegacyCoreDataStack.relationship(name: "e4photo", destination: e4, minCount: 0, maxCount: 1, deleteRule: .cascadeDeleteRule)

        e1.properties.append(e1Childs)
        e2.properties.append(contentsOf: [e2Parent, e2Childs])
        e3.properties.append(contentsOf: [e3Parent, e3Photo])

        model.entities = [e1, e2, e3, e4]
        return model
    }

    private static func stringAttribute(name: String) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = .stringAttributeType
        attribute.isOptional = true
        return attribute
    }

    private static func int16Attribute(name: String) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = .integer16AttributeType
        attribute.isOptional = true
        return attribute
    }

    private static func int32Attribute(name: String) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = .integer32AttributeType
        attribute.isOptional = true
        return attribute
    }

    private static func binaryAttribute(name: String) -> NSAttributeDescription {
        let attribute = NSAttributeDescription()
        attribute.name = name
        attribute.attributeType = .binaryDataAttributeType
        attribute.isOptional = true
        return attribute
    }

    private static func relationship(name: String,
                                      destination: NSEntityDescription,
                                      minCount: Int,
                                      maxCount: Int,
                                      deleteRule: NSDeleteRule) -> NSRelationshipDescription {
        let relationship = NSRelationshipDescription()
        relationship.name = name
        relationship.destinationEntity = destination
        relationship.minCount = minCount
        relationship.maxCount = maxCount
        relationship.deleteRule = deleteRule
        relationship.isOptional = true
        return relationship
    }
}

// MARK: - Legacy DTO

private struct LegacyPackDTO {
    let name: String
    let memo: String
    let order: Int
    let groups: [LegacyGroupDTO]

    init(managedObject: NSManagedObject) {
        name = managedObject.stringValue(forKey: "name")
        memo = managedObject.stringValue(forKey: "note")
        order = managedObject.intValue(forKey: "row")
        if let set = managedObject.value(forKey: "childs") as? Set<NSManagedObject> {
            groups = set.map { LegacyGroupDTO(managedObject: $0) }
        } else if let array = managedObject.value(forKey: "childs") as? [NSManagedObject] {
            groups = array.map { LegacyGroupDTO(managedObject: $0) }
        } else {
            groups = []
        }
    }
}

private struct LegacyGroupDTO {
    let name: String
    let memo: String
    let order: Int
    let items: [LegacyItemDTO]

    init(managedObject: NSManagedObject) {
        name = managedObject.stringValue(forKey: "name")
        memo = managedObject.stringValue(forKey: "note")
        order = managedObject.intValue(forKey: "row")
        if let set = managedObject.value(forKey: "childs") as? Set<NSManagedObject> {
            items = set.map { LegacyItemDTO(managedObject: $0) }
        } else if let array = managedObject.value(forKey: "childs") as? [NSManagedObject] {
            items = array.map { LegacyItemDTO(managedObject: $0) }
        } else {
            items = []
        }
    }
}

private struct LegacyItemDTO {
    let name: String
    let memo: String
    let order: Int
    let stock: Int
    let need: Int
    let weight: Int

    init(managedObject: NSManagedObject) {
        name = managedObject.stringValue(forKey: "name")
        memo = managedObject.stringValue(forKey: "note")
        order = managedObject.intValue(forKey: "row")
        stock = managedObject.intValue(forKey: "stock")
        need = managedObject.intValue(forKey: "need")
        weight = managedObject.intValue(forKey: "weight")
    }
}

private extension NSManagedObject {
    func stringValue(forKey key: String) -> String {
        value(forKey: key) as? String ?? ""
    }

    func intValue(forKey key: String) -> Int {
        if let number = value(forKey: key) as? NSNumber {
            return number.intValue
        }
        if let string = value(forKey: key) as? String, let int = Int(string) {
            return int
        }
        return 0
    }
}
