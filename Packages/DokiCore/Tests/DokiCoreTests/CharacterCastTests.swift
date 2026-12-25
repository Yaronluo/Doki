import Foundation
import Testing
@testable import DokiCore

@Suite("Character cast media grouping")
struct CharacterCastTests {
    @Test("Decodes the subject metadata returned by /characters/{id}/persons")
    func decodesSubjectMetadata() throws {
        let json = #"""
        {"id":10869,"name":"大地葉","type":1,"images":{"large":"https://lain.bgm.tv/pic/crt/l/00.jpg"},
         "subject_id":293049,"subject_name":"かぐや様は告らせたい?～天才たちの恋愛頭脳戦～",
         "subject_name_cn":"辉夜大小姐想让我告白?～天才们的恋爱头脑战～","subject_type":2,"staff":"主角"}
        """#
        let row = try JSONDecoder().decode(CatalogCharacterCast.self, from: Data(json.utf8))
        #expect(row.id == 10869)
        #expect(row.subjectID == 293049)
        #expect(row.subjectNameCN == "辉夜大小姐想让我告白?～天才们的恋爱头脑战～")
        #expect(row.subjectType == 2)
        #expect(row.characterRole == "主角")
        #expect(row.credit.name == "大地葉")
    }

    @Test("Decodes voiced character rows returned by /persons/{id}/characters")
    func decodesPersonCharacters() throws {
        let json = #"""
        {"id":133201,"name":"陸奥こまろ","type":1,
         "images":{"large":"https://lain.bgm.tv/pic/crt/l/ed/03/133201_crt_WJ85d.jpg"},
         "subject_id":554779,"subject_name":"生徒会にも穴はある！",
         "subject_name_cn":"学生会也有洞！","subject_type":2,"staff":"主角"}
        """#
        let row = try JSONDecoder().decode(CatalogPersonCharacter.self, from: Data(json.utf8))
        #expect(row.id == 133201)
        #expect(row.name == "陸奥こまろ")
        #expect(row.subjectID == 554779)
        #expect(row.subjectType == 2)
        #expect(row.subjectName == "生徒会にも穴はある！")
        #expect(row.subjectNameCN == "学生会也有洞！")
        #expect(row.characterRole == "主角")
    }

    @Test("Shirogane keeps both anime voice actors and excludes the live-action actor")
    func shiroganeBreakdown() {
        let rows = [
            cast(10869, "大地葉", subject: 293049, type: 2),
            cast(10869, "大地葉", subject: 317614, type: 2),
            cast(12483, "古川慎", subject: 185359, type: 4, role: "客串"),
            cast(12483, "古川慎", subject: 248175, type: 2),
            cast(12483, "古川慎", subject: 250372, type: 4, role: "客串"),
            cast(12483, "古川慎", subject: 293049, type: 2),
            cast(12483, "古川慎", subject: 317613, type: 2),
            cast(12483, "古川慎", subject: 317614, type: 2),
            cast(12483, "古川慎", subject: 389474, type: 2),
            cast(12483, "古川慎", subject: 425211, type: 2),
            cast(12483, "古川慎", subject: 565802, type: 2),
            cast(34187, "平野紫耀", subject: 275397, type: 6),
            cast(34187, "平野紫耀", subject: 324629, type: 6),
            cast(34187, "平野紫耀", subject: 338079, type: 6)
        ]
        let breakdown = CharacterCastGrouping.breakdown(from: rows)

        #expect(breakdown.hasSubjectMetadata)
        #expect(breakdown.voiceActors.map(\.name) == ["古川慎", "大地葉"])
        #expect(breakdown.voiceActors.contains(where: { $0.id == 34187 }) == false)
        #expect(breakdown.voiceActors[0].animeCount == 7)
        #expect(breakdown.voiceActors[0].gameCount == 2)
        #expect(breakdown.voiceActors[0].detail == "本角色 动画 7 部 · 游戏 2 部")
        #expect(breakdown.voiceActors[0].compactDetail == "本角色 动画 7 · 游戏 2")
        #expect(breakdown.voiceActors[1].animeCount == 2)
        #expect(breakdown.voiceActors[1].detail == "本角色 动画 2 部")
        #expect(breakdown.liveActionActors.map(\.name) == ["平野紫耀"])
        #expect(breakdown.liveActionActors[0].liveActionCount == 3)
        #expect(breakdown.liveActionActors[0].detail == "本角色 真人版 3 部")
    }

    @Test("A regular anime character keeps all dub actors and sorts the widest coverage first")
    func nijikaBreakdown() {
        let rows = [
            cast(32687, "鈴代紗弓", subject: 217844, type: 4, role: "配角"),
            cast(32687, "鈴代紗弓", subject: 328609, type: 2),
            cast(32687, "鈴代紗弓", subject: 436738, type: 2),
            cast(32687, "鈴代紗弓", subject: 459642, type: 2),
            cast(32687, "鈴代紗弓", subject: 483776, type: 2),
            cast(32687, "鈴代紗弓", subject: 537409, type: 2),
            cast(32687, "鈴代紗弓", subject: 718086, type: 2),
            cast(40274, "姜英俊", subject: 436738, type: 2),
            cast(40274, "姜英俊", subject: 459642, type: 2),
            cast(79171, "李昀晴", subject: 328609, type: 2),
            cast(79310, "楊慧玉", subject: 328609, type: 2)
        ]
        let breakdown = CharacterCastGrouping.breakdown(from: rows)

        #expect(breakdown.voiceActors.map(\.name) == ["鈴代紗弓", "姜英俊", "李昀晴", "楊慧玉"])
        #expect(breakdown.voiceActors[0].animeCount == 6)
        #expect(breakdown.voiceActors[0].gameCount == 1)
        #expect(breakdown.voiceActors[0].detail == "本角色 动画 6 部 · 游戏 1 部")
        #expect(breakdown.voiceActors[1].animeCount == 2)
        #expect(breakdown.liveActionActors.isEmpty)
    }

    @Test("A response without subject metadata falls back instead of inventing media counts")
    func missingMetadataFallsBack() {
        let rows = [
            CatalogCharacterCast(id: 1, name: "A"),
            CatalogCharacterCast(id: 1, name: "A"),
            CatalogCharacterCast(id: 2, name: "B")
        ]
        let breakdown = CharacterCastGrouping.breakdown(from: rows)
        #expect(breakdown.hasSubjectMetadata == false)
        #expect(breakdown.voiceActors.isEmpty)
        #expect(breakdown.liveActionActors.isEmpty)
    }

    @Test("Duplicate subject rows count once")
    func duplicateSubjectRows() {
        let rows = [
            cast(12483, "古川慎", subject: 248175, type: 2),
            cast(12483, "古川慎", subject: 248175, type: 2),
            cast(12483, "古川慎", subject: 185359, type: 4, role: "客串")
        ]
        let breakdown = CharacterCastGrouping.breakdown(from: rows)
        #expect(breakdown.voiceActors.count == 1)
        #expect(breakdown.voiceActors[0].animeCount == 1)
        #expect(breakdown.voiceActors[0].gameCount == 1)
    }

    private func cast(
        _ id: Int,
        _ name: String,
        subject: Int,
        type: Int,
        subjectName: String? = nil,
        role: String = "主角"
    ) -> CatalogCharacterCast {
        CatalogCharacterCast(
            id: id,
            name: name,
            type: 1,
            subjectID: subject,
            subjectName: subjectName ?? "作品\(subject)",
            subjectNameCN: subjectName,
            subjectType: type,
            characterRole: role
        )
    }
}
