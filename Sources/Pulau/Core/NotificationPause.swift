import Foundation

enum NotificationPauseOption: Equatable, Sendable {
    case oneHour
    case untilTomorrow

    func deadline(from now: Date = .now, calendar: Calendar = .current) -> Date {
        switch self {
        case .oneHour:
            return now.addingTimeInterval(3600)
        case .untilTomorrow:
            let startOfTomorrow = calendar.date(
                byAdding: .day,
                value: 1,
                to: calendar.startOfDay(for: now)
            ) ?? now.addingTimeInterval(86_400)
            // "Until tomorrow" resumes at 8:00 AM local time.
            return calendar.date(byAdding: .hour, value: 8, to: startOfTomorrow) ?? startOfTomorrow
        }
    }
}

enum NotificationPauseStatus {
    static func text(
        until date: Date,
        now: Date = .now,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let time = formatter.string(from: date)
        if calendar.isDate(date, inSameDayAs: now) {
            return "Paused until \(time)"
        }
        return "Paused until tomorrow at \(time)"
    }
}
