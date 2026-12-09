import Foundation
import SwiftUI

enum PlanLevel: String, CaseIterable, Codable, Identifiable {
    case long, short, month, day
    var id: String { rawValue }
    var title: String {
        switch self { case .long: return "大周期计划"; case .short: return "小周期计划"; case .month: return "月计划"; case .day: return "日计划" }
    }
    var subtitle: String {
        switch self { case .long: return "半年 · 一年 · 更远"; case .short: return "一周 · 几周 · 一个阶段"; case .month: return "这个月，向前一步"; case .day: return "把今天过得有条理" }
    }
    var symbol: String {
        switch self { case .long: return "mountain.2"; case .short: return "flag"; case .month: return "calendar"; case .day: return "sun.max" }
    }
    var color: Color {
        switch self { case .long: return Color(red:0.42, green:0.48, blue:0.64); case .short: return Color(red:0.49, green:0.55, blue:0.43); case .month: return Color(red:0.69, green:0.51, blue:0.35); case .day: return Color(red:0.33, green:0.54, blue:0.49) }
    }
    var listTitle: String { "规划 · \(title)" }
    var legacyListTitle: String { "留白 · \(title)" }
    var rank: Int { Self.allCases.firstIndex(of:self)! }
    func defaultDate(now: Date = Date()) -> Date? {
        let cal = Calendar.current
        switch self {
        case .day: return cal.startOfDay(for:now)
        case .month: return cal.date(byAdding:.day,value:-1,to:cal.dateInterval(of:.month,for:now)!.end)
        default: return nil
        }
    }
}

struct Plan: Identifiable, Codable, Equatable {
    var id = UUID().uuidString
    var title: String
    var level: PlanLevel
    var notes = ""
    var due: Date?
    var startMinute: Int?
    var endMinute: Int?
    var important = false
    var completed = false
    var completedAt: Date?
    var created = Date()
    var order = Date().timeIntervalSince1970
    var parentID: String?
    var reminderID: String?

    var hasValidTime: Bool {
        if let startMinute {
            guard due != nil, (0..<1440).contains(startMinute) else {return false}
        }
        if let endMinute {
            guard let startMinute, endMinute > startMinute, endMinute < 1440 else {return false}
        }
        return true
    }
    var timeLabel: String {
        guard let startMinute else { return "全天" }
        func clock(_ value: Int) -> String { String(format:"%02d:%02d",value / 60,value % 60) }
        return clock(startMinute) + (endMinute.map { "–" + clock($0) } ?? "")
    }
    var reminderDueComponents: DateComponents? {
        guard let due else { return nil }
        var parts = Calendar.current.dateComponents([.year,.month,.day],from:due)
        if let startMinute { parts.hour = startMinute / 60; parts.minute = startMinute % 60; parts.timeZone = .current }
        return parts
    }
    mutating func applyReminderDate(_ parts: DateComponents?) {
        let date = parts.flatMap { ($0.calendar ?? Calendar.current).date(from:$0) }
        let minute = parts?.hour.map { $0 * 60 + (parts?.minute ?? 0) }
        if minute != startMinute { endMinute = nil }
        due = date.map { Calendar.current.startOfDay(for:$0) }; startMinute = date == nil ? nil : minute
    }
    var overdue: Bool { !completed && due.map { Calendar.current.startOfDay(for:$0) < Calendar.current.startOfDay(for:Date()) } == true }
    func isToday(on date: Date = Date()) -> Bool {
        let cal = Calendar.current
        if completed { return completedAt.map { cal.isDate($0,inSameDayAs:date) } ?? false }
        if let due { return cal.startOfDay(for:due) <= cal.startOfDay(for:date) }
        return level == .day
    }
}

struct Archive: Codable {
    var version = 1
    var plans: [Plan] = []
    var connected = false
    var calendars: [String:String] = [:]
    var pending: [String]? = nil
    var deleted: [String]? = nil
}

enum Palette {
    static let background = Color(red:0.967,green:0.961,blue:0.943)
    static let card = Color(red:0.993,green:0.989,blue:0.978)
    static let ink = Color(red:0.22,green:0.25,blue:0.24)
    static let secondary = Color(red:0.51,green:0.54,blue:0.50)
    static let accent = Color(red:0.30,green:0.45,blue:0.39)
    static let line = Color(red:0.88,green:0.89,blue:0.85)
}

// Calendar arithmetic uses local civil days, including daylight-saving transitions.
enum PlanDates {
    static var calendar: Calendar {
        var value = Calendar(identifier:.gregorian)
        value.timeZone = .current; value.firstWeekday = 2; value.minimumDaysInFirstWeek = 4
        return value
    }
    static func adding(_ days: Int, to date: Date) -> Date { calendar.date(byAdding:.day,value:days,to:date)! }
    static func week(_ date: Date) -> [Date] {
        let start = calendar.startOfDay(for:date)
        let offset = (calendar.component(.weekday,from:start) + 5) % 7
        return (0..<7).map { adding($0-offset,to:start) }
    }
    static func month(_ date: Date) -> [Date] {
        let first = calendar.dateInterval(of:.month,for:date)!.start
        let start = week(first)[0]
        let count = calendar.range(of:.day,in:.month,for:first)!.count
        let offset = calendar.dateComponents([.day],from:start,to:first).day!
        return (0..<((count+offset+6)/7*7)).map { adding($0,to:start) }
    }
    static func items(_ plans: [Plan], on date: Date, query: String = "", completed: Bool = false) -> [Plan] {
        plans.filter { p in
            p.due.map { calendar.isDate($0,inSameDayAs:date) } == true && (completed || !p.completed) &&
            (query.isEmpty || (p.title + " " + p.notes).localizedCaseInsensitiveContains(query))
        }.sorted {
            if $0.startMinute != $1.startMinute { return ($0.startMinute ?? -1) < ($1.startMinute ?? -1) }
            if $0.completed != $1.completed { return !$0.completed }
            if $0.important != $1.important { return $0.important }
            if $0.order != $1.order { return $0.order < $1.order }
            return $0.id < $1.id
        }
    }
}
