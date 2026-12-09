import AppKit
import SwiftUI
import EventKit
import UniformTypeIdentifiers

@MainActor
final class PlanStore: ObservableObject {
    @Published private(set) var plans: [Plan] = []
    @Published private(set) var connected = false
    @Published var busy = false
    @Published var error: String?
    @Published var notice: String?
    @Published private(set) var canUndo = false
    private var calendars: [String:String] = [:]
    private var pending = Set<String>()
    private var deleted = Set<String>()
    private let events = EKEventStore()
    private let fileURL: URL
    private let ephemeral: Bool
    private var undoPlans: [Plan]?
    private var refreshWork: DispatchWorkItem?
    private var refreshGeneration = 0
    private var revision = 0
    private var observer: NSObjectProtocol?

    init(directory: URL? = nil, preview: Bool = false, startSync: Bool = true) {
        ephemeral = preview
        let folder = directory ?? FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Liubai",isDirectory:true)
        fileURL = folder.appendingPathComponent("plans.json")
        if preview {
            plans = Self.examples()
            return
        }
        do {
            if FileManager.default.fileExists(atPath:fileURL.path) {
                let archive = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:fileURL))
                plans = archive.plans; connected = archive.connected; calendars = archive.calendars; pending = Set(archive.pending ?? []); deleted = Set(archive.deleted ?? [])
            }
        } catch {
            // Preserve the original on a decoding failure. Never silently replace it.
            self.error = "无法读取计划文件。原文件已保留，请使用「导入备份」恢复。\n\(error.localizedDescription)"
        }
        observer = NotificationCenter.default.addObserver(forName:.EKEventStoreChanged,object:events,queue:.main) { [weak self] _ in
            Task { @MainActor in self?.scheduleRefresh() }
        }
        if startSync && connected {
            if EKEventStore.authorizationStatus(for:.reminder) == .fullAccess {
                Task { await self.refresh() }
            } else { connected = false; error = "提醒事项访问权限已关闭。计划缓存仍保留；可在「小组件」中重新连接。" }
        }
    }
    deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }

    private func persist() throws {
        guard !ephemeral else { return }
        let fm = FileManager.default
        try fm.createDirectory(at:fileURL.deletingLastPathComponent(),withIntermediateDirectories:true)
        let backup = fileURL.deletingLastPathComponent().appendingPathComponent("plans.previous.json")
        if fm.fileExists(atPath:fileURL.path), let existing = try? Data(contentsOf:fileURL), (try? JSONDecoder().decode(Archive.self,from:existing)) != nil {
            try existing.write(to:backup,options:.atomic)
        }
        if fm.fileExists(atPath:fileURL.path), let existing = try? Data(contentsOf:fileURL), (try? JSONDecoder().decode(Archive.self,from:existing)) == nil {
            let recovery = fileURL.deletingLastPathComponent().appendingPathComponent("plans.recovery-\(UUID().uuidString).json")
            try existing.write(to:recovery,options:.atomic)
        }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        try encoder.encode(Archive(plans:plans,connected:connected,calendars:calendars,pending:Array(pending),deleted:Array(deleted))).write(to:fileURL,options:.atomic)
    }
    private func remember() { undoPlans = plans; canUndo = true }
    private func fail(_ err: Error) { error = err.localizedDescription }
    private func validate(_ plan: Plan, among candidates: [Plan]? = nil) throws {
        guard !plan.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { throw issue("请先写下计划内容。") }
        if let message = plan.activeInterval?.validationMessage ?? plan.repeatValidation {throw issue(message)}
        if let start = plan.startMinute {
            guard plan.due != nil, (0..<1440).contains(start) else { throw issue("请为时间选择有效的计划日期。") }
        }
        if let end = plan.endMinute {
            guard let start = plan.startMinute, end > start, end < 1440 else { throw issue("结束时间需要晚于开始时间，且在同一天。") }
        }
        if let parent = plan.parentID {
            guard let p = (candidates ?? plans).first(where:{$0.id == parent}), p.level.rank < plan.level.rank else { throw issue("关联目标须属于更大的计划周期。") }
        }
    }
    private func issue(_ message: String) -> NSError { NSError(domain:"Liubai",code:1,userInfo:[NSLocalizedDescriptionKey:message]) }

    @discardableResult
    func save(_ plan: Plan) -> Bool {
        guard !busy else { return false }
        var updated = plan; updated.title = plan.title.trimmingCharacters(in:.whitespacesAndNewlines)
        if plan.occurrenceDate != nil, let original = plans.first(where:{$0.id == plan.id}) {
            updated.completed = original.completed; updated.completedAt = original.completedAt
        }
        updated.normalizeSchedule()
        do {
            try validate(updated)
            if connected { try writeRemote(&updated) }
            remember()
            if !connected {pending.insert(updated.id)}
            if let index = plans.firstIndex(where:{$0.id == plan.id}) { plans[index] = updated } else { plans.append(updated) }
            // Reclassifying a parent must not leave invalid upward links.
            for i in plans.indices where plans[i].parentID == updated.id && plans[i].level.rank <= updated.level.rank { plans[i].parentID = nil }
            revision += 1
            try persist()
            return true
        } catch { fail(error); return false }
    }
    func toggle(_ plan: Plan) {
        guard var updated = plans.first(where:{$0.id == plan.id}) else {return}
        if let rule = updated.activeRepeat, let date = plan.occurrenceDate {
            guard updated.occurs(on:date), !updated.completed else {return}
            let key = PlanDates.dayKey(date)
            updated.repetition?.completedDays = rule.completedDays.contains(key) ? rule.completedDays.filter {$0 != key} : rule.completedDays + [key]
        } else {
            updated.completed.toggle(); updated.completedAt = updated.completed ? Date() : nil
        }
        _ = save(updated)
    }
    func toggleSeries(_ plan: Plan) {
        guard var updated = plans.first(where:{$0.id == plan.id}), updated.activeRepeat != nil else {return}
        updated.completed.toggle(); updated.completedAt = updated.completed ? Date() : nil
        _ = save(updated)
    }
    func delete(_ plan: Plan) {
        guard !busy else { return }
        do {
            if connected, let rid = plan.reminderID, let reminder = events.calendarItem(withIdentifier:rid) as? EKReminder { try events.remove(reminder,commit:true) }
            remember(); if !connected, let rid = plan.reminderID {deleted.insert(rid)}; pending.remove(plan.id); plans.removeAll { $0.id == plan.id }
            for index in plans.indices where plans[index].parentID == plan.id { plans[index].parentID = nil }
            revision += 1; try persist()
        } catch { fail(error) }
    }
    func move(_ plan: Plan,to level: PlanLevel) {
        var updated = plan; updated.level = level
        if let parent = updated.parentID, let p = plans.first(where:{$0.id == parent}), p.level.rank >= level.rank { updated.parentID = nil }
        _ = save(updated)
    }
    enum BatchAction {
        case complete(Bool), important(Bool), reschedule(Date?), move(PlanLevel), delete
    }
    /// A multi-selection edit is one undo step and one EventKit commit.
    @discardableResult
    func applyBatch(ids: Set<String>, action: BatchAction) -> Bool {
        guard !busy, !ids.isEmpty else {return false}
        let affected = plans.filter {ids.contains($0.id)}
        guard affected.count == ids.count else {error = "有计划已被移除，请重新选择。"; return false}
        var result = plans
        switch action {
        case .delete: result.removeAll {ids.contains($0.id)}
        default:
            for i in result.indices where ids.contains(result[i].id) {
                switch action {
                case .complete(let done): result[i].completed = done; result[i].completedAt = done ? (result[i].completedAt ?? Date()) : nil
                case .important(let important): result[i].important = important
                case .reschedule(let date):
                    result[i].reschedule(to:date)
                case .move(let level): result[i].level = level
                case .delete: break
                }
            }
        }
        for i in result.indices where ids.contains(result[i].id) {result[i].normalizeSchedule()}
        let levels = Dictionary(uniqueKeysWithValues:result.map {($0.id,$0.level)})
        for i in result.indices {
            if let parent = result[i].parentID, levels[parent].map({$0.rank < result[i].level.rank}) != true {result[i].parentID = nil}
        }
        guard result != plans else {return true}
        do {
            for plan in result where ids.contains(plan.id) {try validate(plan,among:result)}
            if connected {
                if case .delete = action {
                    for plan in affected {
                        if let rid = plan.reminderID, let reminder = events.calendarItem(withIdentifier:rid) as? EKReminder {try events.remove(reminder,commit:false)}
                    }
                } else {
                    for i in result.indices where ids.contains(result[i].id) {try writeRemote(&result[i],commit:false)}
                }
                try events.commit()
            }
            remember()
            if !connected {
                if case .delete = action {deleted.formUnion(affected.compactMap(\.reminderID)); pending.subtract(ids)}
                else {pending.formUnion(ids)}
            }
            plans = result; revision += 1; try persist()
            return true
        } catch {events.reset(); fail(error); return false}
    }
    @discardableResult
    func duplicate(_ plan: Plan) -> Plan? {
        var copy = plan
        copy.id = UUID().uuidString; copy.title += "（副本）"; copy.reminderID = nil
        copy.completed = false; copy.completedAt = nil; copy.occurrenceDate = nil; copy.repetition?.completedDays = []; copy.created = Date(); copy.order = Date().timeIntervalSince1970
        guard save(copy) else {return nil}
        return plans.first {$0.id == copy.id}
    }
    func undo() {
        guard let previous = undoPlans, !busy else { return }
        do {
            var restored = previous
            if connected {
                // Commit the complete undo as one EventKit transaction.
                let previousIDs = Set(previous.map(\.id))
                for item in plans where !previousIDs.contains(item.id) {
                    if let rid = item.reminderID, let r = events.calendarItem(withIdentifier:rid) as? EKReminder { try events.remove(r,commit:false) }
                }
                for index in restored.indices { try writeRemote(&restored[index],commit:false) }
                try events.commit()
            }
            if !connected {
                let restoredRemote = Set(restored.compactMap(\.reminderID))
                let removedRemote = Set(plans.filter { p in !restored.contains(where:{$0.id == p.id}) }.compactMap(\.reminderID))
                deleted.formUnion(removedRemote); deleted.subtract(restoredRemote)
                pending.formUnion(restored.map(\.id))
            }
            plans = restored; revision += 1; undoPlans = nil; canUndo = false; try persist()
        } catch { events.reset(); fail(error) }
    }
    func items(level: PlanLevel?, today: Bool, query: String, completed: Bool) -> [Plan] {
        plans.map { today ? $0.occurrence(on:Date()) : $0 }.filter { plan in
            (level == nil || plan.level == level) && (!today || plan.isToday()) && (completed || !plan.completed) && (query.isEmpty || (plan.title + " " + plan.notes).localizedCaseInsensitiveContains(query))
        }.sorted {
            if $0.completed != $1.completed { return !$0.completed }
            if $0.important != $1.important { return $0.important }
            if $0.due != $1.due { return ($0.due ?? $0.activeInterval?.start.calendarDate ?? .distantFuture) < ($1.due ?? $1.activeInterval?.start.calendarDate ?? .distantFuture) }
            return $0.order < $1.order
        }
    }

    private func writeRemote(_ plan: inout Plan,commit: Bool = true) throws {
        guard EKEventStore.authorizationStatus(for:.reminder) == .fullAccess else { throw issue("请在系统设置 → 隐私与安全性 → 提醒事项中允许「规划」访问。") }
        if plan.level == .week && calendars[plan.level.rawValue] == nil {
            let available = events.calendars(for:.reminder)
            if let existing = available.first(where:{$0.title == plan.level.listTitle && $0.allowsContentModifications}) {calendars[plan.level.rawValue] = existing.calendarIdentifier}
            else {
                guard let source = events.defaultCalendarForNewReminders()?.source ?? events.sources.first(where:{$0.sourceType == .local || $0.sourceType == .calDAV}) else {throw issue("没有可用的提醒事项账户，请修复连接。")}
                let calendar = EKCalendar(for:.reminder,eventStore:events)
                calendar.title = plan.level.listTitle; calendar.source = source; calendar.cgColor = NSColor(plan.level.color).cgColor
                try events.saveCalendar(calendar,commit:true); calendars[plan.level.rawValue] = calendar.calendarIdentifier
            }
        }
        guard let cid = calendars[plan.level.rawValue], let calendar = events.calendar(withIdentifier:cid), calendar.allowsContentModifications else { throw issue("\(plan.level.listTitle) 列表不可写或已被移除。请在「小组件」中点「修复连接」。") }
        let reminder = plan.reminderID.flatMap { events.calendarItem(withIdentifier:$0) as? EKReminder } ?? EKReminder(eventStore:events)
        reminder.calendar = calendar; reminder.title = plan.title; reminder.notes = plan.notes.isEmpty ? nil : plan.notes
        reminder.priority = plan.important ? 1 : 0
        reminder.dueDateComponents = plan.reminderDueComponents
        reminder.isCompleted = plan.completed; reminder.completionDate = plan.completed ? (plan.completedAt ?? Date()) : nil
        try events.save(reminder,commit:commit)
        plan.reminderID = reminder.calendarItemIdentifier
        plan.completedAt = reminder.completionDate
    }
    func connect() async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            let granted = try await events.requestFullAccessToReminders()
            guard granted else { throw issue("尚未获得提醒事项权限。你仍可使用本地计划；要启用小组件，请到系统设置 → 隐私与安全性 → 提醒事项，允许「规划」。") }
            let available = events.calendars(for:.reminder)
            let source = events.defaultCalendarForNewReminders()?.source ?? events.sources.first(where:{$0.sourceType == .local}) ?? events.sources.first(where:{$0.sourceType == .calDAV})
            guard let source else { throw issue("没有可用的提醒事项账户。请先打开系统「提醒事项」完成初始化，或启用 iCloud 提醒事项。") }
            for level in PlanLevel.allCases {
                if let cid = calendars[level.rawValue], let calendar = events.calendar(withIdentifier:cid), calendar.allowsContentModifications { continue }
                if let existing = available.first(where:{($0.title == level.listTitle || $0.title == level.legacyListTitle) && $0.allowsContentModifications}) { calendars[level.rawValue] = existing.calendarIdentifier; continue }
                let calendar = EKCalendar(for:.reminder,eventStore:events)
                calendar.title = level.listTitle; calendar.source = source
                calendar.cgColor = NSColor(level.color).cgColor
                try events.saveCalendar(calendar,commit:true)
                calendars[level.rawValue] = calendar.calendarIdentifier
            }
            var migrated = plans
            // Existing synchronized records are fetched below, never overwritten by a stale cache.
            for rid in deleted {
                if let reminder = events.calendarItem(withIdentifier:rid) as? EKReminder { try events.remove(reminder,commit:false) }
            }
            for index in migrated.indices where migrated[index].reminderID == nil || pending.contains(migrated[index].id) { try writeRemote(&migrated[index],commit:false) }
            try events.commit()
            plans = migrated; connected = true; pending.removeAll(); deleted.removeAll(); revision += 1; try persist()
            await refresh()
            notice = "连接成功。五个计划列表已准备好，可添加提醒事项小组件；原有列表名称会保留。"
        } catch { events.reset(); fail(error) }
    }
    func disconnect() {
        connected = false; refreshGeneration += 1; refreshWork?.cancel()
        do { try persist(); notice = "已切换为本地模式。系统提醒事项中的列表会保留。" } catch { fail(error) }
    }
    private func scheduleRefresh() {
        guard connected, !busy else { return }
        refreshWork?.cancel()
        let work = DispatchWorkItem { [weak self] in Task { await self?.refresh() } }
        refreshWork = work; DispatchQueue.main.asyncAfter(deadline:.now()+0.6,execute:work)
    }
    func refresh() async {
        guard connected, EKEventStore.authorizationStatus(for:.reminder) == .fullAccess else { return }
        let target = PlanLevel.allCases.compactMap { level -> EKCalendar? in calendars[level.rawValue].flatMap { events.calendar(withIdentifier:$0) } }
        guard target.count == PlanLevel.allCases.count else { error = "一个规划列表已被移除。计划缓存已保留，请在「小组件」中修复连接。"; return }
        refreshGeneration += 1
        let generation = refreshGeneration, currentRevision = revision
        let fetched: [EKReminder]? = await withCheckedContinuation { continuation in
            _ = events.fetchReminders(matching:events.predicateForReminders(in:target)) { continuation.resume(returning:$0) }
        }
        guard connected, generation == refreshGeneration else { return }
        guard currentRevision == revision else { scheduleRefresh(); return }
        guard let reminders = fetched else { error = "未能读取提醒事项，已保留本地缓存。请稍后重试。"; return }
        let byRemote = Dictionary(plans.compactMap { p in p.reminderID.map { ($0,p) } },uniquingKeysWith:{first,_ in first})
        var result: [Plan] = []
        for reminder in reminders {
            guard let level = PlanLevel.allCases.first(where:{calendars[$0.rawValue] == reminder.calendar.calendarIdentifier}) else { continue }
            var plan = byRemote[reminder.calendarItemIdentifier] ?? Plan(title:reminder.title ?? "未命名计划",level:level)
            plan.reminderID = reminder.calendarItemIdentifier; plan.level = level; plan.title = reminder.title ?? "未命名计划"
            plan.notes = reminder.notes ?? ""; plan.important = reminder.priority > 0 && reminder.priority <= 4
            if plan.activeRepeat == nil {plan.completed = reminder.isCompleted; plan.completedAt = reminder.completionDate}
            plan.applyReminderDate(reminder.dueDateComponents)
            result.append(plan)
        }
        let resultLevels = Dictionary(uniqueKeysWithValues:result.map { ($0.id,$0.level) })
        for i in result.indices {
            if let parentID = result[i].parentID, resultLevels[parentID].map({$0.rank < result[i].level.rank}) != true { result[i].parentID = nil }
        }
        let oldByID = Dictionary(uniqueKeysWithValues:plans.map {($0.id,$0)})
        let newByID = Dictionary(uniqueKeysWithValues:result.map {($0.id,$0)})
        if oldByID != newByID { plans = result; undoPlans = nil; canUndo = false }
        do { try persist() } catch { fail(error) }
    }
    func exportBackup() {
        let panel = NSSavePanel(); panel.nameFieldStringValue = "规划备份-\(Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))).json"
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted,.sortedKeys]; try enc.encode(Archive(plans:plans)).write(to:url,options:.atomic); notice = "备份已导出。" } catch { fail(error) }
    }
    func importBackup() {
        let panel = NSOpenPanel(); panel.allowedContentTypes = [.json]; panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let archive = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:url))
            guard archive.version == 1 else { throw issue("暂不支持这个备份版本。") }
            var incoming = archive.plans.filter { p in !plans.contains(where:{$0.id == p.id}) }
            var seen = Set(plans.map(\.id)); incoming = incoming.filter { seen.insert($0.id).inserted }
            for i in incoming.indices { incoming[i].reminderID = nil }
            if connected { for i in incoming.indices { try writeRemote(&incoming[i],commit:false) }; try events.commit() }
            remember(); plans += incoming; revision += 1; try persist(); notice = "已导入 \(incoming.count) 条计划；同 ID 的现有计划已跳过。"
        } catch { events.reset(); fail(error) }
    }
    static func examples() -> [Plan] {
        let cal = Calendar.current, now = Date()
        let goal = Plan(title:"把喜欢的事，做成长期的事",level:.long,notes:"给重要的事情留一点时间。")
        let sprint = Plan(title:"完成第一阶段的学习计划",level:.short,due:cal.date(byAdding:.day,value:12,to:now),parentID:goal.id)
        let month = Plan(title:"读完一本书，整理一页笔记",level:.month,due:PlanLevel.month.defaultDate(),parentID:goal.id)
        let day1 = Plan(title:"专注 45 分钟，推进重要的一步",level:.day,due:cal.startOfDay(for:now),important:true,parentID:sprint.id)
        let day2 = Plan(title:"散步，让想法慢下来",level:.day,due:cal.startOfDay(for:now))
        var done = Plan(title:"给今天留出一点空白",level:.day,due:cal.startOfDay(for:now)); done.completed = true; done.completedAt = now
        var morning = day1; morning.startMinute = 9*60; morning.endMinute = 9*60+45
        var afternoon = day2; afternoon.startMinute = 17*60; afternoon.endMinute = 17*60+30
        let week = PlanDates.week(now)
        let fixtures = [(0,"梳理本周重点",600,630),(2,"推进项目与整理笔记",840,930),(3,"阶段复盘",900,960),(4,"为下周留好时间",960,990),(5,"阅读与散步",600,660),(6,"回顾这一周",1140,1170)].map { day,title,start,end in
            Plan(title:title,level:.day,due:week[day],startMinute:start,endMinute:end)
        }
        return [goal,sprint,month,morning,afternoon,done] + fixtures + [
            Plan(title:"整理项目会议记录",level:.day,due:cal.startOfDay(for:now),startMinute:660,endMinute:690),
            Plan(title:"推进本月的阅读目标",level:.day,due:cal.startOfDay(for:now),startMinute:840,endMinute:870),
            Plan(title:"提交阶段成果",level:.short,due:cal.date(bySetting:.day,value:15,of:now),startMinute:900),
            Plan(title:"整理本月的收获",level:.month,due:cal.date(bySetting:.day,value:23,of:now))
        ]
    }
}
