import Foundation
import Testing
@testable import DokiCore

struct ManualSourceMemoryTests {
    private func rule(_ host: String = "source.example") throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(host)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\\\.example/[^\\\" ]+)"}}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    private func response(_ request: URLRequest, _ text: String) -> DirectResponse {
        .init(data: Data(text.utf8), status: 200, headers: [:], url: request.url!)
    }

    private func episodes(_ titles: [String], host: String = "source.example") throws -> [OnlineSourceEpisode] {
        let html = titles.enumerated().map { index, title in
            "<a href='/play/\(index + 1)'>\(title)</a>"
        }.joined()
        return try OnlineSourceClient.parseEpisodes(
            html,
            url: URL(string: "https://\(host)/show")!,
            rule: try rule(host)
        )
    }

    @Test func memoryUsesChannelPositionNotSiteNumber() throws {
        let list = try episodes(["第101话", "第102话", "第103话", "第104话", "第105话", "第106话"])
        let subject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: try rule().id)
        let memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-1", rule: try rule(), subject: subject,
            episodes: list, selected: list[4], playedAsSort: 5
        ))
        #expect(memory.channelIndex == 0)
        #expect(memory.episodeIndex == 4)
        #expect(memory.playedAsSort == 5)
    }

    @Test func manualAnchorDoesNotAuthorizeNextBonus() async throws {
        let rule = try rule()
        let list = try episodes(["第1话", "Making01", "第2话"])
        let subject = OnlineSourceSubject(id: "work", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let memory = try #require(ManualSourceMemory.make(subjectID: "bgm", rule: rule, subject: subject,
            episodes: list, selected: list[0], playedAsSort: 1))
        let client = OnlineSourceClient(http: DirectHTTP { request, _ in
            #expect(request.url!.path == "/show")
            return response(request, "<a href='/play/1'>第1话</a><a href='/play/2'>Making01</a><a href='/play/3'>第2话</a>")
        })
        let result = try await OnlinePlaybackCoordinator(client: client).replayManual(memory, targetSort: 2, rules: [rule])
        guard case let .miss(miss) = result else { Issue.record("Bonus must require confirmation"); return }
        #expect(!miss.countsAsFailure)
        #expect(!miss.invalidatesMemory)
    }

    @Test func offsetIndexRequiresSameNumberingClassAndIntegerDelta() {
        #expect(ManualEpisodeLayout.offsetIndex(from: 5, to: 6, baseIndex: 4) == 5)
        #expect(ManualEpisodeLayout.offsetIndex(from: 5.5, to: 6.5, baseIndex: 4) == 5)
        #expect(ManualEpisodeLayout.offsetIndex(from: 5, to: 5.5, baseIndex: 4) == nil)
        #expect(ManualEpisodeLayout.offsetIndex(from: 5, to: 6.5, baseIndex: 4) == nil)
        #expect(ManualEpisodeLayout.offsetIndex(from: 5, to: 4, baseIndex: 0) == nil)
    }

    @Test func replayMapsNextEpisodeByPosition() async throws {
        let rule = try rule()
        let list = try episodes(["第101话", "第102话", "第103话", "第104话", "第105话", "第106话"])
        let subject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-1", rule: rule, subject: subject,
            episodes: list, selected: list[4], playedAsSort: 5
        ))
        let http = DirectHTTP { request, _ in
            if request.url!.path == "/show" {
                return self.response(request, "<a href='/play/1'>第101话</a><a href='/play/2'>第102话</a><a href='/play/3'>第103话</a><a href='/play/4'>第104话</a><a href='/play/5'>第105话</a><a href='/play/6'>第106话</a>")
            }
            if request.url!.path == "/play/6" {
                return self.response(request, "<video src='https://cdn.example/six.m3u8'></video>")
            }
            if request.url!.host == "cdn.example" {
                return self.response(request, request.url!.path.hasSuffix(".ts") ? String(repeating: "synthetic-media-", count: 20) : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST")
            }
            Issue.record("unexpected request \(request.url!.absoluteString)")
            throw DirectServiceError("unexpected")
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 6, rules: [rule])
        guard case let .hit(playback, updated) = result else {
            Issue.record("expected replay hit")
            return
        }
        #expect(playback.candidate.episode.number == 106)
        #expect(updated.episodeIndex == 5)
        #expect(updated.playedAsSort == 6)
        #expect(updated.revision == memory.revision + 1)
    }

    @Test func missingChannelPreservesMemoryForConfirmation() async throws {
        let rule = try rule()
        let list = try episodes(["第1话", "第2话"])
        let subject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        var memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-1", rule: rule, subject: subject,
            episodes: list, selected: list[0], playedAsSort: 1
        ))
        memory = ManualSourceMemory(
            subjectID: memory.subjectID, ruleID: memory.ruleID, ruleHost: memory.ruleHost, ruleName: memory.ruleName,
            subject: memory.subject, channelIndex: 0, channelName: "missing", episodeIndex: 0,
            playedAsSort: memory.playedAsSort, updatedAt: memory.updatedAt, consecutiveFailures: 0,
            unavailableUntil: nil, revision: memory.revision
        )
        let http = DirectHTTP { request, _ in
            if request.url!.path == "/show" {
                return self.response(request, "<a href='/play/1'>第1话</a>")
            }
            throw DirectServiceError("unexpected")
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 2, rules: [rule])
        guard case let .miss(miss) = result else {
            Issue.record("expected miss")
            return
        }
        #expect(!miss.invalidatesMemory)
        #expect(!miss.countsAsFailure)
    }

    @Test func resolveFailureFeedsCooldown() async throws {
        let rule = try rule()
        let list = try episodes(["第1话", "第2话"])
        let subject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-1", rule: rule, subject: subject,
            episodes: list, selected: list[0], playedAsSort: 1
        ))
        let http = DirectHTTP { request, _ in
            if request.url!.path == "/show" {
                return self.response(request, "<a href='/play/1'>第1话</a><a href='/play/2'>第2话</a>")
            }
            if request.url!.path == "/play/2" {
                return self.response(request, "<html>needBrowser()</html>")
            }
            throw DirectServiceError("unexpected")
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 2, rules: [rule])
        guard case let .miss(miss) = result else {
            Issue.record("expected miss")
            return
        }
        #expect(miss.countsAsFailure)
        #expect(!miss.invalidatesMemory)
    }
}

extension ManualSourceMemoryTests {
    private func namedRule(_ name: String, host: String = "source.example") throws -> OnlineSourceRule {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"\(name)","searchConfig":{"searchUrl":"https://\(host)/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"},"matchVideo":{"matchVideoUrl":"(?<v>https://cdn\\\\.example/[^\\\" ]+)"}}}}
        """
        return try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
    }

    @Test func changedRuleRequiresConfirmationWithoutDeletingMemory() async throws {
        let oldRule = try namedRule("Old name")
        let newRule = try namedRule("New name")
        #expect(oldRule.id != newRule.id)
        let list = try episodes(["第1话", "第2话"])
        let subject = OnlineSourceSubject(id: "subject", name: "Test", url: URL(string: "https://source.example/show")!, sourceID: oldRule.id)
        let memory = try #require(ManualSourceMemory.make(
            subjectID: "bgm-1", rule: oldRule, subject: subject,
            episodes: list, selected: list[0], playedAsSort: 1
        ))
        let http = DirectHTTP { request, _ in
            if request.url!.path == "/show" {
                return self.response(request, "<a href='/play/1'>第1话</a><a href='/play/2'>第2话</a>")
            }
            if request.url!.path == "/play/2" {
                return self.response(request, "<video src='https://cdn.example/two.m3u8'></video>")
            }
            return self.response(request, request.url!.path.hasSuffix(".ts") ? String(repeating: "synthetic-media-", count: 20) : "#EXTM3U\n#EXTINF:6,\nsample.ts\n#EXT-X-ENDLIST")
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 2, rules: [newRule])
        guard case let .miss(miss) = result else { Issue.record("Changed rule requires confirmation"); return }
        #expect(!miss.invalidatesMemory)
        #expect(!miss.countsAsFailure)
    }
}

struct ManualReplayEmptyListTests {
    @Test func emptySubjectPageDefersWithoutDeletingMemory() async throws {
        let json = """
        {"factoryId":"web-selector","version":2,"arguments":{"name":"empty","searchConfig":{"searchUrl":"https://source.example/search?q={keyword}","requestInterval":1,"subjectFormatId":"a","channelFormatId":"no-channel","selectorSubjectFormatA":{"selectLists":"a"},"selectorChannelFormatNoChannel":{"selectEpisodes":"a","matchEpisodeSortFromName":"第(?<ep>[0-9.]+)话"}}}}
        """
        let rule = try JSONDecoder().decode(OnlineSourceRule.self, from: Data(json.utf8))
        let subject = OnlineSourceSubject(id: "subject", name: "Empty", url: URL(string: "https://source.example/show")!, sourceID: rule.id)
        let episode = OnlineSourceEpisode(id: "one", number: 1, title: "第1话", channel: "线路 1", url: URL(string: "https://source.example/play/1")!)
        let memory = ManualSourceMemory(
            subjectID: "bgm-empty", ruleID: rule.id, ruleHost: "source.example", ruleName: rule.name,
            subject: subject, channelIndex: 0, channelName: "线路 1", episodeIndex: 0, playedAsSort: 1
        )
        let http = DirectHTTP { request, _ in
            .init(data: Data(), status: 200, url: request.url!)
        }
        let result = try await OnlinePlaybackCoordinator(client: .init(http: http))
            .replayManual(memory, targetSort: 2, rules: [rule])
        guard case let .miss(miss) = result else {
            Issue.record("expected miss")
            return
        }
        #expect(miss.cooldownSeconds == 600)
        #expect(!miss.invalidatesMemory)
        #expect(!miss.countsAsFailure)
    }
}

struct SourceHealthTests {
    @Test func consecutiveFailuresOpenCircuitAndSuccessClosesIt() {
        var health = SourceHealth()
        #expect(!health.isCircuitOpen)
        health.recordFailure()
        #expect(!health.isCircuitOpen)
        health.recordFailure()
        #expect(health.isCircuitOpen)
        health.recordSuccess()
        #expect(!health.isCircuitOpen)
        #expect(health.consecutiveFailures == 0)
        #expect(health.score > 0.3)
    }
}
