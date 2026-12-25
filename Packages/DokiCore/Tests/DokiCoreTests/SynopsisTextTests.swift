import Testing
import DokiCore

@Suite("Synopsis text language heuristics")
struct SynopsisTextTests {
    @Test func japaneseKanaIsDetected() {
        #expect(SynopsisText.looksJapanese("猫猫は花街の薬師としての日常へと戻っていた。"))
        #expect(SynopsisText.looksJapanese("カタカナだけの短い行"))
        #expect(!SynopsisText.looksJapanese("猫猫回到后宫的日常。"))
        #expect(!SynopsisText.looksJapanese("An English-only synopsis."))
        #expect(!SynopsisText.looksJapanese(""))
        #expect(!SynopsisText.looksJapanese("暂无简介"))
    }

    @Test func chineseHanWithoutKana() {
        #expect(SynopsisText.looksChinese("猫猫回到后宫的日常，察觉到一丝违和感。"))
        #expect(SynopsisText.looksChinese("繁體中文亦可辨識。"))
        #expect(!SynopsisText.looksChinese("猫猫は花街の薬師としての日常へと戻っていた。"))
        #expect(!SynopsisText.looksChinese("English only."))
    }

    @Test func preferredFallbackRules() {
        let japanese = "猫猫は花街の薬師としての日常へと戻っていた。"
        let seasonZh = "叛乱平息后，猫猫回到花街药师的日常，却因一顿早饭察觉违和。"
        let showZh = "花街出身的药师少女猫猫被拐入后宫做下人。"
        let mixedKanaZh = "在京都居住的内向男高中生直实面前，突然出现从10年后穿越而来26岁的自己（の视角）。即使世界毁灭，我也想再见你一面。"
        let mixedBangumiZh = "社恐少女组建乐队，在《アイドル》演出后继续迈步前行。"
        #expect(SynopsisText.preferred(bangumi: "暂无简介", tmdb: showZh) == showZh)
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: showZh, chineseSeason: seasonZh, showOverview: showZh) == seasonZh)
        // Movie / S1 where subjectOverview equals showOverview still replaces Japanese Bangumi.
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: showZh, chineseSeason: showZh, showOverview: showZh) == showZh)
        // Season 2+ without a season-specific overview falls back to whole-show Chinese over Japanese.
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: showZh, chineseSeason: nil, showOverview: showZh) == showZh)
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: showZh, chineseSeason: nil) == showZh)
        // Mixed-kana Chinese is recognized for both Bangumi primary and TMDB replacement.
        #expect(SynopsisText.preferred(bangumi: mixedBangumiZh, tmdb: showZh) == mixedBangumiZh)
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: mixedKanaZh, chineseSeason: mixedKanaZh, showOverview: mixedKanaZh) == mixedKanaZh)
        // English Bangumi is also upgraded to Chinese TMDB when available.
        #expect(SynopsisText.preferred(bangumi: "An English-only synopsis.", tmdb: showZh, chineseSeason: nil, showOverview: showZh) == showZh)
        // Chinese Bangumi stays primary.
        #expect(SynopsisText.preferred(bangumi: seasonZh, tmdb: showZh) == seasonZh)
        // Neither Bangumi nor TMDB has Chinese → keep Bangumi (Japanese).
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: "English only.", chineseSeason: "English only.") == japanese)
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: nil) == japanese)
        #expect(SynopsisText.preferred(bangumi: japanese, tmdb: nil, chineseSeason: "別の日本語です。") == japanese)
    }

    @Test func creditsOnlyAndGenericTitleHeuristics() {
        let credits = """
        脚本：鈴木智尋
        分镜：斎藤圭一郎
        演出：斎藤圭一郎
        作画监督：長澤礼子
        """
        #expect(SynopsisText.looksLikeCreditsOnly(credits))
        #expect(SynopsisText.looksLikeCreditsOnly("脚本：铃木智寻\n分镜・演出：斋藤圭一郎"))
        #expect(!SynopsisText.looksLikeCreditsOnly("芙莉莲和菲伦在旅途中遇到了一位老魔法使。\n脚本：铃木智寻"))
        #expect(!SynopsisText.looksLikeCreditsOnly(""))

        #expect(SynopsisText.isGenericEpisodeTitle(""))
        #expect(SynopsisText.isGenericEpisodeTitle("第 1 话"))
        #expect(SynopsisText.isGenericEpisodeTitle("第12集"))
        #expect(SynopsisText.isGenericEpisodeTitle("Episode 3"))
        #expect(SynopsisText.isGenericEpisodeTitle("EP 04"))
        #expect(!SynopsisText.isGenericEpisodeTitle("冒险的终点"))
        #expect(!SynopsisText.isGenericEpisodeTitle("冒険の終わり"))
    }

    @Test func preferredEpisodeSynopsisBlendsBangumiAndTMDB() {
        let jpBangumi = "魔王を倒した勇者一行のその後を描く、フリーレンの新たな旅が始まる。"
        let zhTMDB = "打倒魔王的勇者一行凯旋归来，精灵魔法使芙莉莲开启了重新认识人类的旅程。"
        let zhBangumi = "勇者一行讨伐魔王归来，十年冒险画上句号，芙莉莲独自踏上收集魔法之旅。"
        let creditsOnly = "脚本：铃木智寻\n分镜：斋藤圭一郎\n演出：斋藤圭一郎"
        let zhWithJapaneseQuote = "小孤独在星歌的鼓励下，演唱了《アイドル》后终于鼓起勇气在舞台上迈出了第一步。"

        // Bangumi Japanese → TMDB Chinese wins.
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: jpBangumi, tmdb: zhTMDB) == zhTMDB)
        // Bangumi empty/placeholder → TMDB fallback.
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: "", tmdb: zhTMDB) == zhTMDB)
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: "暂无本集简介", tmdb: zhTMDB) == zhTMDB)
        // Bangumi credits-only → TMDB Chinese plot wins; if TMDB empty, keep Bangumi credits.
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: creditsOnly, tmdb: zhTMDB) == zhTMDB)
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: creditsOnly, tmdb: nil) == creditsOnly)
        // Bangumi already good Chinese → keep Bangumi (even if it quotes a Japanese word).
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: zhBangumi, tmdb: zhTMDB) == zhBangumi)
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: zhWithJapaneseQuote, tmdb: zhTMDB) == zhWithJapaneseQuote)
        // Bangumi overly terse Chinese stub → richer TMDB Chinese wins.
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: "序章。", tmdb: zhTMDB) == zhTMDB)
        // TMDB empty or non-Chinese → keep Bangumi.
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: jpBangumi, tmdb: nil) == jpBangumi)
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: jpBangumi, tmdb: "Frieren begins a new journey.") == jpBangumi)
        #expect(SynopsisText.preferredEpisodeSynopsis(bangumi: zhBangumi, tmdb: "Frieren begins a new journey.") == zhBangumi)
    }

    @Test func preferredEpisodeTitleBlendsBangumiAndTMDB() {
        // Bangumi Japanese title → TMDB real Chinese title wins.
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "冒険の終わり", tmdb: "冒险的终点") == "冒险的终点")
        // TMDB generic placeholder never overrides real Bangumi title (even Japanese).
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "冒険の終わり", tmdb: "第 1 集") == "冒険の終わり")
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "冒险的终点", tmdb: "第 1 集") == "冒险的终点")
        // Bangumi generic/empty → TMDB real title wins.
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "第 1 话", tmdb: "冒险的终点") == "冒险的终点")
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "", tmdb: "冒险的终点") == "冒险的终点")
        // Both real Chinese → Bangumi stays primary.
        #expect(SynopsisText.preferredEpisodeTitle(bangumi: "冒险的终点", tmdb: "旅程的尽头") == "冒险的终点")
    }
}
