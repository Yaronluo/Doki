import Foundation
import DokiCore
import DokiAppCore

/// Standard Apple Continuity Handoff `NSUserActivity` builders & handler shared across iOS and macOS.
enum DokiHandoffActivity {
    static let browseActivityType = "com.doki.handoff.browse"
    static let playActivityType = "com.doki.handoff.play"

    static func makeBrowseActivity(subjectID: String, title: String) -> NSUserActivity {
        let activity = NSUserActivity(activityType: browseActivityType)
        activity.title = title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        var info: [AnyHashable: Any] = ["subjectID": subjectID]
        if let url = DokiDeepLink.subjectURL(subjectID: subjectID) {
            info["deepLink"] = url.absoluteString
        }
        activity.userInfo = info
        activity.requiredUserInfoKeys = Set(info.keys.compactMap { $0 as? String })
        return activity
    }

    static func makePlayActivity(
        subjectID: String,
        episodeID: String,
        title: String,
        positionSeconds: Double,
        sourceID: String? = nil,
        danmakuOffset: Double = 0
    ) -> NSUserActivity {
        let activity = NSUserActivity(activityType: playActivityType)
        activity.title = title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        var info: [AnyHashable: Any] = [
            "subjectID": subjectID,
            "episodeID": episodeID,
            "positionSeconds": positionSeconds
        ]
        if let sourceID { info["sourceID"] = sourceID }
        if danmakuOffset != 0 { info["danmakuOffset"] = danmakuOffset }
        if let url = DokiDeepLink.playURL(subjectID: subjectID, episodeID: episodeID) {
            info["deepLink"] = url.absoluteString
        }
        activity.userInfo = info
        activity.requiredUserInfoKeys = Set(info.keys.compactMap { $0 as? String })
        return activity
    }

    @MainActor
    static func handle(_ activity: NSUserActivity, model: AppModel) -> Bool {
        if let info = activity.userInfo, let subjectID = info["subjectID"] as? String {
            if activity.activityType == playActivityType, let episodeID = info["episodeID"] as? String {
                let startAt = info["positionSeconds"] as? Double
                model.openSubjectFromAnyTab(subjectID)
                if let subject = model.subject(id: subjectID) ?? model.catalogSubjects[subjectID],
                   let episode = model.episode(id: episodeID) {
                    model.presentPlayer(for: subject, episode: episode, startAt: startAt)
                    return true
                }
                // Cold-start Handoff: load metadata before presenting playback so
                // episodeID and positionSeconds are preserved.
                Task { @MainActor in
                    await model.refreshSubjectMetadata(subjectID)
                    guard let subject = model.subject(id: subjectID) ?? model.catalogSubjects[subjectID] else {
                        return
                    }
                    let episode = model.episode(id: episodeID)
                        ?? model.episodes(for: subject).first { $0.id == episodeID }
                        ?? model.nextEpisode(for: subject)
                    if let episode {
                        model.presentPlayer(for: subject, episode: episode, startAt: startAt)
                    }
                }
                return true
            }
            model.openSubjectFromAnyTab(subjectID)
            return true
        }
        if let rawLink = activity.userInfo?["deepLink"] as? String,
           let url = URL(string: rawLink) {
            model.handleDeepLink(url)
            return true
        }
        if let url = activity.webpageURL {
            model.handleDeepLink(url)
            return true
        }
        return false
    }
}
