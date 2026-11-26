import Foundation

public struct DailyTime: Equatable, Sendable {
    public let hour: Int
    public let minute: Int
    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }
}

public enum Schedule {
    /// Occurrence of the daily time on the calendar day containing `day`. A time that does not exist
    /// that day (DST gap) moves to the next valid time.
    static func occurrence(on day: Date, at time: DailyTime, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day, matchingPolicy: .nextTime)
    }

    /// Next run strictly after `now`: today when still ahead, otherwise tomorrow.
    public static func nextRun(after now: Date, at time: DailyTime, calendar: Calendar = .current) -> Date {
        if let today = occurrence(on: now, at: time, calendar: calendar), today > now { return today }
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now.addingTimeInterval(86_400)
        return occurrence(on: tomorrow, at: time, calendar: calendar) ?? tomorrow
    }

    /// Latest scheduled run at or before `now`.
    public static func lastScheduledRun(atOrBefore now: Date, at time: DailyTime, calendar: Calendar = .current) -> Date {
        if let today = occurrence(on: now, at: time, calendar: calendar), today <= now { return today }
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now.addingTimeInterval(-86_400)
        return occurrence(on: yesterday, at: time, calendar: calendar) ?? yesterday
    }

    /// Check-on-wake: a run is missed when the last run is older than the latest scheduled time that has
    /// already passed. No recorded run counts as missed.
    public static func isRunMissed(lastRun: Date?, now: Date, scheduled: DailyTime, calendar: Calendar = .current) -> Bool {
        guard let lastRun else { return true }
        return lastRun < lastScheduledRun(atOrBefore: now, at: scheduled, calendar: calendar)
    }
}
