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
    var supportsInterval: Bool { self == .long || self == .short }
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

struct PlanEndpoint: Codable, Equatable {
    enum Input: String, Codable { case date, text }
    var input: Input = .date
    var date = Calendar.current.startOfDay(for:Date())
    var text = ""
    var calendarDate: Date? { input == .date ? PlanDates.calendar.startOfDay(for:date) : nil }
    var label: String { input == .date ? date.formatted(.dateTime.year().month().day().locale(Locale(identifier:"zh_CN"))) : text.trimmingCharacters(in:.whitespacesAndNewlines) }
}

struct PlanInterval: Codable, Equatable {
    var start = PlanEndpoint()
    var end = PlanEndpoint()
    var validationMessage: String? {
        if start.input == .text && start.label.isEmpty { return "请填写开始条件，或改用日期。" }
        if end.input == .text && end.label.isEmpty { return "请填写结束条件，或改用日期。" }
        if let a = start.calendarDate, let b = end.calendarDate, a > b { return "结束日期不能早于开始日期。" }
        return nil
    }
    var label: String { start.label + " → " + end.label }
    var calendarDates: [Date] { [start.calendarDate,end.calendarDate].compactMap {$0} }
    func occurs(on date: Date) -> Bool {
        let day = PlanDates.calendar.startOfDay(for:date)
        if let a = start.calendarDate, let b = end.calendarDate { return a <= day && day <= b }
        return calendarDates.contains(day)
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
    var interval: PlanInterval?

    var activeInterval: PlanInterval? { level.supportsInterval ? interval : nil }
    var hasCalendarDate: Bool { activeInterval.map { !$0.calendarDates.isEmpty } ?? (due != nil) }
    var scheduleLabel: String? {
        if let interval = activeInterval { return interval.label }
        return due.map { $0.formatted(.dateTime.month().day()) + (startMinute == nil ? "" : " · " + timeLabel) }
    }
    var calendarTimeLabel: String { activeInterval != nil ? "周期计划" : timeLabel }
    var hasValidSchedule: Bool { hasValidTime && (activeInterval?.validationMessage == nil) }
    func occurs(on date: Date) -> Bool {
        if let interval = activeInterval { return interval.occurs(on:date) }
        return due.map { PlanDates.calendar.isDate($0,inSameDayAs:date) } == true
    }
    mutating func normalizeSchedule() {
        if let interval = activeInterval {
            due = interval.end.calendarDate ?? interval.start.calendarDate
            startMinute = nil; endMinute = nil
        } else { interval = nil }
    }
    mutating func reschedule(to date: Date?) {
        guard let date else {due = nil; interval = nil; startMinute = nil; endMinute = nil; return}
        let day = PlanDates.calendar.startOfDay(for:date)
        if var interval = activeInterval, let reference = interval.end.calendarDate ?? interval.start.calendarDate {
            let delta = PlanDates.calendar.dateComponents([.day],from:reference,to:day).day ?? 0
            if interval.start.input == .date {interval.start.date = PlanDates.adding(delta,to:interval.start.date)}
            if interval.end.input == .date {interval.end.date = PlanDates.adding(delta,to:interval.end.date)}
            self.interval = interval; normalizeSchedule()
        } else {interval = nil; due = day}
    }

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
        let reminderDate = activeInterval?.end.calendarDate ?? (activeInterval == nil ? due : nil)
        guard let due = reminderDate else { return nil }
        var parts = Calendar.current.dateComponents([.year,.month,.day],from:due)
        if let startMinute { parts.hour = startMinute / 60; parts.minute = startMinute % 60; parts.timeZone = .current }
        return parts
    }
    mutating func applyReminderDate(_ parts: DateComponents?) {
        // EventKit has one due date. The richer interval remains authoritative locally.
        if activeInterval != nil {normalizeSchedule(); return}
        let date = parts.flatMap { ($0.calendar ?? Calendar.current).date(from:$0) }
        let minute = parts?.hour.map { $0 * 60 + (parts?.minute ?? 0) }
        if minute != startMinute { endMinute = nil }
        due = date.map { Calendar.current.startOfDay(for:$0) }; startMinute = date == nil ? nil : minute
    }
    var overdue: Bool {
        let deadline: Date?
        if let interval = activeInterval {deadline = interval.end.calendarDate} else {deadline = due}
        return !completed && deadline.map { PlanDates.calendar.startOfDay(for:$0) < PlanDates.calendar.startOfDay(for:Date()) } == true
    }
    func isToday(on date: Date = Date()) -> Bool {
        let cal = Calendar.current
        if completed { return completedAt.map { cal.isDate($0,inSameDayAs:date) } ?? false }
        if let interval = activeInterval {
            if interval.occurs(on:date) {return true}
            return interval.end.calendarDate.map {$0 < cal.startOfDay(for:date)} == true
        }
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
            p.occurs(on:date) && (completed || !p.completed) &&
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
