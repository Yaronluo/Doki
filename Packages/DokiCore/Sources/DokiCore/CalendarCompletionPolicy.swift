import Foundation

/// Determines whether a subject returned by Bangumi `/calendar` (a coarse
/// weekly table that often lags behind season finales) has already finished
/// airing before a target broadcast calendar date.
///
/// Rules are strictly conservative: missing or incomplete episode metadata
/// never hides an active show.
public enum CalendarCompletionPolicy {
    /// Minimum whole-day gap after the final episode's airdate before hiding a
    /// weekly calendar slot. A 2-day tolerance absorbs ±1 day JST/CST midnight
    /// offsets between Bangumi's `air_weekday` and date-only `airdate` while
    /// reliably filtering out the following week's slot (6–8 days later).
    public static let weeklyBoundaryToleranceDays = 2

    /// Maximum declared episode count eligible for automatic completion
    /// detection from the episode list, protecting open-ended long-running
    /// series whose future episodes may not yet be entered on Bangumi.
    public static let maxAutoCompletedEpisodeCount = 200

    /// Returns `true` only when positive evidence proves the subject finished
    /// airing before `date` (so `date` should not present it as airing).
    public static func isEnded(
        subject: Subject,
        episodes: [Episode],
        tmdbAiring: TMDBAiring? = nil,
        bgmlistEndDate: Date? = nil,
        on date: Date,
        calendar: Calendar = DiscoveryPolicy.calendar
    ) -> Bool {
        guard let targetDayIndex = dayIndex(for: date, calendar: calendar) else {
            return false
        }

        // 1. Official Bangumi main episodes are the primary source of truth.
        let officialMain = episodes.filter {
            !$0.isProvisional
                && $0.sort.isFinite
                && $0.sort.rounded(.down) == $0.sort
                && $0.sort >= 1
        }
        let officialDayIndices = officialMain.compactMap { ep in
            ep.airDate.flatMap { dayIndex(for: $0, calendar: calendar) }
        }

        // If any official main episode airs on, after, or within the ±1 day
        // midnight boundary of `date`, the show is still active on `date`.
        if let latestOfficial = officialDayIndices.max(),
           targetDayIndex - latestOfficial < weeklyBoundaryToleranceDays {
            return false
        }

        // Explicitly declared finite episode count (`eps > 0` from Bangumi
        // `/v0/subjects/{id}`), all main episodes present and dated, and the
        // latest episode ended at least `weeklyBoundaryToleranceDays` ago.
        // Never use `total_episodes` (entered DB row count) when `eps == 0`
        // or unverified (`nil`), so ongoing series with lagging episode entries
        // cannot be falsely marked completed.
        if let declaredTotal = subject.declaredTotalEpisodes,
           declaredTotal > 0,
           declaredTotal <= maxAutoCompletedEpisodeCount {
            let distinctSorts = Set(officialMain.map(\.sort))
            if distinctSorts.count >= declaredTotal,
               !officialMain.isEmpty,
               officialDayIndices.count == officialMain.count,
               let latestOfficial = officialDayIndices.max(),
               targetDayIndex - latestOfficial >= weeklyBoundaryToleranceDays {
                return true
            }
        }

        // 2. Explicit bgmlist `end` timestamp (when upstream records a finale).
        if let bgmlistEndDate,
           let endDayIndex = dayIndex(for: bgmlistEndDate, calendar: calendar),
           targetDayIndex - endDayIndex >= 1 {
            return true
        }

        // 3. TMDB airing snapshot fallback (requires concrete dated season
        //    episodes — never trust a dateless `showEnded` flag alone).
        if let tmdbAiring,
           let season = tmdbAiring.seasonAirDates,
           !season.isEmpty {
            let window: [String?]?
            if let declaredTotal = subject.declaredTotalEpisodes,
               declaredTotal > 0,
               season.count >= declaredTotal {
                window = Array(season.prefix(declaredTotal))
            } else if tmdbAiring.showEnded,
                      subject.declaredTotalEpisodes != 0 {
                window = season
            } else {
                window = nil
            }
            if let window, !window.isEmpty {
                let parsedIndices = window.compactMap { $0.flatMap(dayIndex(fromISO:)) }
                if parsedIndices.count == window.count,
                   let latestSeason = parsedIndices.max(),
                   targetDayIndex - latestSeason >= weeklyBoundaryToleranceDays {
                    return true
                }
            }
        }

        return false
    }

    /// Returns `true` when the official main episode list already proves an
    /// episode airs on, after, or within the ±1 day boundary of `date`, so a
    /// background completion verifier does not need to re-fetch it.
    public static func hasConfirmedEpisodeOnOrAfter(
        episodes: [Episode],
        date: Date,
        calendar: Calendar = DiscoveryPolicy.calendar
    ) -> Bool {
        guard let targetDayIndex = dayIndex(for: date, calendar: calendar) else {
            return false
        }
        return episodes.contains { ep in
            guard !ep.isProvisional,
                  ep.sort.isFinite,
                  ep.sort.rounded(.down) == ep.sort,
                  ep.sort >= 1,
                  let airDate = ep.airDate,
                  let epDayIndex = dayIndex(for: airDate, calendar: calendar) else {
                return false
            }
            return targetDayIndex - epDayIndex < weeklyBoundaryToleranceDays
        }
    }

    static func dayIndex(for date: Date, calendar: Calendar) -> Int? {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day else {
            return nil
        }
        return civilDayIndex(year: year, month: month, day: day)
    }

    static func dayIndex(fromISO value: String) -> Int? {
        let bytes = Array(value.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45 else { return nil }
        func digit(_ b: UInt8) -> Int? { (b >= 48 && b <= 57) ? Int(b - 48) : nil }
        guard let y0 = digit(bytes[0]), let y1 = digit(bytes[1]), let y2 = digit(bytes[2]), let y3 = digit(bytes[3]),
              let m0 = digit(bytes[5]), let m1 = digit(bytes[6]),
              let d0 = digit(bytes[8]), let d1 = digit(bytes[9]) else {
            return nil
        }
        let year = y0 * 1000 + y1 * 100 + y2 * 10 + y3
        let month = m0 * 10 + m1
        let day = d0 * 10 + d1
        guard year >= 1, (1...12).contains(month), day >= 1 else { return nil }
        let isLeap = (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0)
        let maxDay: Int
        switch month {
        case 2: maxDay = isLeap ? 29 : 28
        case 4, 6, 9, 11: maxDay = 30
        default: maxDay = 31
        }
        guard day <= maxDay else { return nil }
        return civilDayIndex(year: year, month: month, day: day)
    }

    private static func civilDayIndex(year: Int, month: Int, day: Int) -> Int {
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }
}
