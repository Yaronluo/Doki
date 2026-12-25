import Testing
import DokiCore

@Suite("Person company aliases")
struct PersonCompanyAliasTests {
    /// 東宝-style entries: the alias list is where the latin company name lives,
    /// and Bangumi sometimes swaps the 英文名/日文名 labels, so every alias-ish
    /// value with latin letters is offered.
    @Test func collectsLatinAliasesFromCompanyInfobox() {
        let detail = CatalogPersonDetail(
            id: 985,
            name: "東宝",
            summary: "",
            type: 2,
            infobox: [
                CatalogPersonInfoBox(key: "简体中文名", value: .string("东宝株式会社")),
                CatalogPersonInfoBox(key: "别名", value: .pairs([
                    CatalogPersonInfoBox.Pair(value: "東宝株式会社"),
                    CatalogPersonInfoBox.Pair(key: "英文名", value: "Toho Co."),
                    CatalogPersonInfoBox.Pair(key: "日文名", value: "東宝"),
                    CatalogPersonInfoBox.Pair(key: "罗马字", value: "Toho"),
                    CatalogPersonInfoBox.Pair(key: "英文名", value: "Toho Co."),
                ])),
            ]
        )
        #expect(detail.latinCompanyAliases == ["Toho Co.", "Toho"])
    }

    /// 小学馆's infobox labels are swapped (英文名 holds the Japanese name and
    /// 日文名 holds "Shogakukan Inc."), so the collector cannot trust labels.
    @Test func keepsLatinValuesEvenWhenBangumiSwapsLabels() {
        let detail = CatalogPersonDetail(
            id: 6749,
            name: "小学館",
            summary: "",
            type: 2,
            infobox: [
                CatalogPersonInfoBox(key: "别名", value: .pairs([
                    CatalogPersonInfoBox.Pair(key: "英文名", value: "株式会社小学館"),
                    CatalogPersonInfoBox.Pair(key: "日文名", value: "Shogakukan Inc."),
                    CatalogPersonInfoBox.Pair(key: "罗马字", value: "Shogakukan"),
                ])),
            ]
        )
        #expect(detail.latinCompanyAliases == ["Shogakukan Inc.", "Shogakukan"])
    }

    @Test func ignoresPeopleWithoutCompanyAliases() {
        let detail = CatalogPersonDetail(id: 51697, name: "中谷敏夫", summary: "", type: 1)
        #expect(detail.latinCompanyAliases.isEmpty)
    }

    @Test func localizesCareerLabelsAndParsesCreditAirDatesAndRoles() {
        let person = CatalogPersonDetail(
            id: 2064,
            name: "新海誠",
            summary: "",
            career: ["director", "writer", "producer", "director", "seiyu", "动画监督"]
        )
        #expect(person.localizedCareers == ["导演", "编剧", "制片人", "声优", "动画监督"])

        let fullDate = CreditAirDateParts.parse(airDate: "2022-11-11", fallbackYear: 0)
        #expect(fullDate.year == 2022)
        #expect(fullDate.month == 11)
        #expect(fullDate.day == 11)
        #expect(fullDate.yearLabel == "2022")
        #expect(fullDate.monthLabel == "11月")
        #expect(fullDate.sortKey == 20221111)

        let fallbackOnly = CreditAirDateParts.parse(airDate: nil, fallbackYear: 2016)
        #expect(fallbackOnly.year == 2016)
        #expect(fallbackOnly.month == nil)
        #expect(fallbackOnly.monthLabel == nil)
        #expect(fallbackOnly.sortKey == 20160000)

        let unknown = CreditAirDateParts.parse(airDate: "", fallbackYear: 0)
        #expect(unknown.year == nil)
        #expect(unknown.yearLabel == "待定")
        #expect(unknown.sortKey == 0)

        let roles = CreditStaffRoleHelper.prioritizedRoles(["分镜", "脚本", "导演", "原作", "导演", "音乐"])
        #expect(roles == ["导演", "原作", "脚本", "分镜", "音乐"])
        #expect(CreditStaffRoleHelper.filterBucket(for: "总导演") == "导演")
        #expect(CreditStaffRoleHelper.filterBucket(for: "系列构成") == "脚本")
        #expect(CreditStaffRoleHelper.filterBucket(for: "主题歌作曲") == "音乐 · 音响")
    }
}
