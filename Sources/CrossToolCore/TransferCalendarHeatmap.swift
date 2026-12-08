import Foundation

/// Single day cell inside the GitHub-style transfer activity heatmap.
public struct TransferCalendarDay: Identifiable, Equatable, Sendable {
    public let id: String
    public let date: Date
    public let count: Int
    public let level: Int
    public let isToday: Bool
    public let isFuture: Bool

    public init(
        id: String,
        date: Date,
        count: Int,
        level: Int,
        isToday: Bool,
        isFuture: Bool
    ) {
        self.id = id
        self.date = date
        self.count = count
        self.level = level
        self.isToday = isToday
        self.isFuture = isFuture
    }
}

/// One vertical week column (Monday -> Sunday) inside the activity heatmap.
public struct TransferCalendarWeek: Identifiable, Equatable, Sendable {
    public let id: String
    public let monthLabel: String?
    public let days: [TransferCalendarDay]

    public init(id: String, monthLabel: String?, days: [TransferCalendarDay]) {
        self.id = id
        self.monthLabel = monthLabel
        self.days = days
    }
}

/// Pure calendar bucketing and Recent-10 / Day filtering logic for LAN Transfer history.
public enum TransferCalendarHeatmap {
    public static let defaultRecentLimit = 10

    /// Stable calendar-day identifier (`YYYY-MM-DD`) in the provided calendar.
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 1970
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Maps an item count on a day into a 0...4 GitHub-style heat intensity level.
    public static func intensityLevel(for count: Int) -> Int {
        switch count {
        case ...0: return 0
        case 1...2: return 1
        case 3...5: return 2
        case 6...9: return 3
        default: return 4
        }
    }

    /// Formats a day key (`YYYY-MM-DD`) into a concise Chinese label (e.g. `2026年12月8日`).
    public static func displayDate(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = comps.year, let m = comps.month, let d = comps.day else {
            return dayKey(for: date, calendar: calendar)
        }
        return "\(y)年\(m)月\(d)日"
    }

    /// Builds `weeks` columns ending on the week containing `referenceDate` (Monday-first).
    public static func buildWeeks(
        items: [SharedItem],
        weeks: Int = 26,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> [TransferCalendarWeek] {
        let clampedWeeks = max(1, weeks)
        let todayStart = calendar.startOfDay(for: referenceDate)
        let todayKey = dayKey(for: todayStart, calendar: calendar)

        // Count items per local calendar day.
        var countsByDay: [String: Int] = [:]
        for item in items {
            let key = dayKey(for: item.createdAt, calendar: calendar)
            countsByDay[key, default: 0] += 1
        }

        // Find Monday of the week containing `todayStart` (weekday: 1=Sun, 2=Mon, ..., 7=Sat).
        let weekday = calendar.component(.weekday, from: todayStart)
        let daysSinceMonday = (weekday + 5) % 7
        guard let currentWeekMonday = calendar.date(byAdding: .day, value: -daysSinceMonday, to: todayStart),
              let firstMonday = calendar.date(byAdding: .day, value: -(clampedWeeks - 1) * 7, to: currentWeekMonday)
        else {
            return []
        }

        var result: [TransferCalendarWeek] = []
        result.reserveCapacity(clampedWeeks)
        var lastLabeledMonth: Int?

        for weekOffset in 0..<clampedWeeks {
            guard let weekMonday = calendar.date(byAdding: .day, value: weekOffset * 7, to: firstMonday) else {
                continue
            }
            var days: [TransferCalendarDay] = []
            days.reserveCapacity(7)

            for dayOffset in 0..<7 {
                guard let dayDate = calendar.date(byAdding: .day, value: dayOffset, to: weekMonday) else {
                    continue
                }
                let key = dayKey(for: dayDate, calendar: calendar)
                let isFuture = dayDate > todayStart
                let count = isFuture ? 0 : (countsByDay[key] ?? 0)
                days.append(
                    TransferCalendarDay(
                        id: key,
                        date: dayDate,
                        count: count,
                        level: intensityLevel(for: count),
                        isToday: key == todayKey,
                        isFuture: isFuture
                    )
                )
            }

            let representativeMonth = calendar.component(.month, from: weekMonday)
            let monthLabel: String?
            if lastLabeledMonth != representativeMonth {
                monthLabel = "\(representativeMonth)月"
                lastLabeledMonth = representativeMonth
            } else {
                monthLabel = nil
            }

            result.append(
                TransferCalendarWeek(
                    id: dayKey(for: weekMonday, calendar: calendar),
                    monthLabel: monthLabel,
                    days: days
                )
            )
        }
        return result
    }

    /// Returns items for `selectedDayKey` if selected; otherwise caps to the most recent `defaultLimit` items.
    public static func filterItems(
        _ items: [SharedItem],
        selectedDayKey: String?,
        defaultLimit: Int = defaultRecentLimit,
        calendar: Calendar = .current
    ) -> [SharedItem] {
        guard let selectedDayKey else {
            return Array(items.prefix(max(0, defaultLimit)))
        }
        return items.filter { dayKey(for: $0.createdAt, calendar: calendar) == selectedDayKey }
    }

    /// Counts distinct calendar days that contain at least one item.
    public static func activeDayCount(
        in items: [SharedItem],
        calendar: Calendar = .current
    ) -> Int {
        Set(items.map { dayKey(for: $0.createdAt, calendar: calendar) }).count
    }
}
