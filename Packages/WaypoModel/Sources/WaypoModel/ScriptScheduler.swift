import Foundation

public enum ScriptScheduler {
    /// The enabled cron and interval scripts whose next fire has arrived.
    /// Measures from the last scheduled fire so a script that was missed
    /// while the app was suspended fires once, not once per missed interval.
    public static func due(_ scripts: [Script], now: Date, calendar: Calendar = .current) -> [Script] {
        scripts.filter { script in
            guard script.isEnabled, let schedule = script.schedule else { return false }
            let anchor = script.lastScheduledFireAt ?? script.createdAt
            guard let next = schedule.nextFireDate(after: anchor, calendar: calendar) else {
                return false
            }
            return next <= now
        }
    }

    /// A short human description of a schedule, for the editor's summary line.
    public static func nextFireDescription(_ schedule: ScriptSchedule) -> String {
        switch schedule {
        case .interval(let seconds):
            if seconds % 3600 == 0 {
                let hours = seconds / 3600
                return hours == 1 ? "Every hour" : "Every \(hours) hours"
            }
            if seconds % 60 == 0 {
                let minutes = seconds / 60
                return minutes == 1 ? "Every minute" : "Every \(minutes) minutes"
            }
            return "Every \(seconds) seconds"
        case .cron(let expression):
            return "Cron “\(expression.text)”"
        }
    }
}
