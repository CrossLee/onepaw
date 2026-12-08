import Foundation
import Testing
@testable import CrossToolCore

@Suite("Transfer Calendar Heatmap")
struct TransferCalendarHeatmapTests {
    private func makeCalendar() -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeDate(year: Int, month: Int, day: Int, hour: Int = 12, calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func makeItem(title: String, createdAt: Date) -> SharedItem {
        SharedItem(
            kind: .text,
            direction: .outgoing,
            title: title,
            detail: title,
            mimeType: "text/plain",
            createdAt: createdAt
        )
    }

    @Test("Defaults to recent 10 items when no calendar day is selected")
    func defaultsToRecentTen() {
        let cal = makeCalendar()
        let base = makeDate(year: 2026, month: 12, day: 8, calendar: cal)
        let items = (0..<15).map { idx in
            makeItem(
                title: "item-\(idx)",
                createdAt: cal.date(byAdding: .minute, value: -idx, to: base)!
            )
        }

        let recent = TransferCalendarHeatmap.filterItems(items, selectedDayKey: nil, calendar: cal)
        #expect(recent.count == 10)
        #expect(recent.first?.title == "item-0")
        #expect(recent.last?.title == "item-9")
    }

    @Test("Filters all items belonging to a selected calendar day")
    func filtersSelectedDay() {
        let cal = makeCalendar()
        let dayA = makeDate(year: 2026, month: 12, day: 8, hour: 9, calendar: cal)
        let dayA2 = makeDate(year: 2026, month: 12, day: 8, hour: 18, calendar: cal)
        let dayB = makeDate(year: 2026, month: 12, day: 5, hour: 10, calendar: cal)
        let items = [
            makeItem(title: "today-2", createdAt: dayA2),
            makeItem(title: "today-1", createdAt: dayA),
            makeItem(title: "earlier", createdAt: dayB),
        ]

        let filtered = TransferCalendarHeatmap.filterItems(
            items,
            selectedDayKey: "2026-12-08",
            calendar: cal
        )
        #expect(filtered.map(\.title) == ["today-2", "today-1"])

        let earlier = TransferCalendarHeatmap.filterItems(
            items,
            selectedDayKey: "2026-12-05",
            calendar: cal
        )
        #expect(earlier.map(\.title) == ["earlier"])
        #expect(TransferCalendarHeatmap.activeDayCount(in: items, calendar: cal) == 2)
    }

    @Test("Builds 26 Monday-first weeks with intensity levels and future-day masking")
    func buildsHeatmapGrid() {
        let cal = makeCalendar()
        // 2026-12-08 is a Tuesday -> Monday is Dec 7, Wed..Sun (Dec 9..13) are future.
        let ref = makeDate(year: 2026, month: 12, day: 8, calendar: cal)
        let dec7 = makeDate(year: 2026, month: 12, day: 7, calendar: cal)
        let items = [
            makeItem(title: "a", createdAt: ref),
            makeItem(title: "b", createdAt: ref),
            makeItem(title: "c", createdAt: ref),
            makeItem(title: "d", createdAt: dec7),
        ]

        let weeks = TransferCalendarHeatmap.buildWeeks(
            items: items,
            weeks: 26,
            referenceDate: ref,
            calendar: cal
        )
        #expect(weeks.count == 26)
        #expect(weeks.allSatisfy { $0.days.count == 7 })

        let allDays = weeks.flatMap(\.days)
        let today = allDays.first(where: { $0.id == "2026-12-08" })
        #expect(today?.isToday == true)
        #expect(today?.count == 3)
        #expect(today?.level == 2)

        let monday = allDays.first(where: { $0.id == "2026-12-07" })
        #expect(monday?.count == 1)
        #expect(monday?.level == 1)

        let wednesday = allDays.first(where: { $0.id == "2026-12-09" })
        #expect(wednesday?.isFuture == true)
        #expect(wednesday?.count == 0)
    }
}
