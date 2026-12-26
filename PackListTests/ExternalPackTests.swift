// 外部AIとの受け渡しで、端末の情報や元のパックを壊さないことを確認する
import Foundation
import Testing
@testable import Packlin

struct ExternalPackTests {
    // ヘルプに載せる例が実際の取り込み形式と一致することを確認する
    @Test("依頼文とヘルプで使う回答例を取り込める")
    func exampleReply() throws {
        let json = ExternalPack.exampleJSON
        let prompt = try ExternalPack.prompt(request: "旅行", source: nil)
        // 改行やインデントを含まない回答例にする
        let hasNewline = json.contains { $0.isNewline }
        #expect(!hasNewline)
        #expect(!json.contains(": "))
        #expect(prompt.contains(json))
        let result = try ExternalPack.preview(json)
        #expect(result.dto.importedItemCount == 1)
        #expect(result.dto.groups.first?.items.first?.need == 2)
    }


    // 同名の2件を番号で区別し、メモと進捗の引き継ぎも検証する
    private var source: PackJsonDTO {
        let items = [1, 2].map { index in
            PackJsonDTO.Group.Item(id: nil, order: nil, name: "服", memo: "非公開\(index)",
                                   check: index == 2, stock: index, need: 2, weight: 180, tags: ["衣類"])
        }
        let group = PackJsonDTO.Group(id: nil, order: nil, name: "旅行", memo: "非公開", items: items)
        return PackJsonDTO(productName: PACK_JSON_DTO_PRODUCT_NAME, copyright: PACK_JSON_DTO_COPYRIGHT,
                           version: PACK_JSON_DTO_VERSION, id: nil, order: nil, name: "出張", memo: "非公開",
                           createdAt: Date(), groups: [group], classifyMode: "group")
    }

    @Test("回答の前後の説明を除き、必要数の初期値とタグを整える")
    func fencedJSON() throws {
        let text = """
        持ち物です
        ```json
        {"name":"出張","items":[{"name":"充電器","tags":[" 必須 ","必須"]}]}
        ```
        """
        let result = try ExternalPack.preview(text)
        #expect(result.dto.classifyMode == "tag")
        #expect(result.dto.groups.first?.isTagModeGroup == true)
        let item = try #require(result.dto.groups.first?.items.first)
        #expect(item.need == 1)
        #expect(item.tags == ["必須"])
        #expect(result.removed == nil)
    }

    @Test("依頼文にメモや進捗を含めず同名の元項目を区別する")
    func revision() throws {
        let original = source
        let id = UUID()
        let prompt = try ExternalPack.prompt(request: "整理", source: original, requestID: id)
        #expect(prompt.contains(id.uuidString))
        #expect(!prompt.contains("非公開"))
        #expect(!prompt.contains("\"stock\""))
        #expect(!prompt.contains("\"check\""))
        #expect(prompt.contains("\"ref\":2"))
        let text = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"シャツ","ref":2},{"name":"靴","group":"旅行"}]}"#
        let result = try ExternalPack.preview(text, source: original, requestID: id)
        #expect(result.removed == ["服"])
        #expect(result.dto.groups.count == 1)
        let item = try #require(result.dto.groups.first?.items.first)
        #expect(item.memo == "非公開2")
        #expect(item.check && item.stock == 2 && item.weight == 180)
        #expect(result.dto.memo == original.memo)
        #expect(result.dto.classifyMode == "group")
    }

    // 同じ連番でも、依頼が異なる回答や識別子のない旧形式では上書きさせない
    @Test("最新の修正依頼と回答の識別子が一致しなければ拒否する")
    func mismatchedRevision() {
        let id = UUID()
        let reply = #"{"requestID":"\#(id.uuidString)","name":"出張","items":[{"name":"服","ref":1}]}"#
        let legacy = #"{"name":"出張","items":[{"name":"服","ref":1}]}"#
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(reply, source: source, requestID: UUID())
        }
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(legacy, source: source, requestID: id)
        }
        #expect(throws: ExternalPack.Failure.reference) {
            _ = try ExternalPack.preview(reply, source: source)
        }
    }

    @Test("照合できない回答と共有ファイルは修正時だけ再依頼を求める")
    func newOnly() throws {
        let raw = #"{"name":"出張","items":[{"name":"服"}]}"#
        let native = String(decoding: try JSONEncoder().encode(source), as: UTF8.self)
        // 新規作成ではどちらもこれまでどおり取り込める
        for text in [raw, native] {
            #expect(throws: ExternalPack.Failure.reference) {
                _ = try ExternalPack.preview(text, source: source)
            }
            let result = try ExternalPack.preview(text)
            #expect(result.removed == nil)
            #expect(result.dto.importedItemCount == (text == raw ? 1 : 2))
        }
    }

    @Test("不正な回答やバックアップを単体のパックとして取り込まない")
    func invalid() {
        // 依頼の照合を通したうえで、値と連番の検証を確認する
        let id = UUID()
        for text in [
            #"{"packs":[]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","need":-1}]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","ref":0}]}"#,
            #"{"requestID":"\#(id.uuidString)","name":"A","items":[{"name":"B","ref":1},{"name":"C","ref":1}]}"#
        ] {
            #expect(throws: ExternalPack.Failure.self) {
                _ = try ExternalPack.preview(text, source: source, requestID: id)
            }
        }
    }
}
