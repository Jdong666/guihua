import AppKit
import Combine

import SwiftUI

final class PlanPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

final class ResponsiveHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {true}
    override var mouseDownCanMoveWindow: Bool {false}
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    var panel: PlanPanel!
    var store: PlanStore!
    var statusItem: NSStatusItem!
    var desktopCharts: DesktopChartManager!
    var mode = "normal"
    var compactFrame: NSRect?
    var calendarMode = false
    var hasUnsavedDraft = false
    var clock: Timer?
    var observers: [NSObjectProtocol] = []
    var appearanceCancellables = Set<AnyCancellable>()
    func applicationDidFinishLaunching(_ notification: Notification) { initializeUI() }
    func initializeUI() {
        guard panel == nil else { return }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--self-test") {do {try Self.runTests(); print("SELF-TEST PASSED"); exit(0)} catch {fputs("SELF-TEST FAILED: \(error)\n",stderr); exit(1)}}
        let isPreview = args.contains("--preview") || args.contains("--render-preview") || Bundle.main.object(forInfoDictionaryKey:"LiubaiPreview") as? Bool == true
        store = PlanStore(preview:isPreview)
        panel = PlanPanel(contentRect:NSRect(x:0,y:0,width:370,height:810),styleMask:[.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],backing:.buffered,defer:false)
        panel.title = "规划"; panel.titleVisibility = .hidden; panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = false; panel.backgroundColor = NSColor(Palette.background)
        panel.isOpaque = true; panel.hasShadow = true; panel.isReleasedWhenClosed = false
        panel.minSize = NSSize(width:340,height:540); panel.maxSize = NSSize(width:1800,height:1800)
        panel.delegate = self; panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces,.fullScreenAuxiliary]
        // Keep the native close/minimize controls in the title bar, above the planner toolbar.
        panel.standardWindowButton(.closeButton)?.isHidden = false
        panel.standardWindowButton(.closeButton)?.toolTip = "关闭主窗口（规划继续运行）"
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = false
        panel.standardWindowButton(.miniaturizeButton)?.toolTip = "最小化到程序坞"
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        snap()
        panel.contentView = ResponsiveHostingView(rootView:MainView(store:store,preview:isPreview).environment(\.locale,Locale(identifier:"zh_CN")))
        if isPreview, let feature = Bundle.main.object(forInfoDictionaryKey:"LiubaiFeaturePreview") as? String {
            if feature == "interval" {
                let sample = Plan(title:"完成第一阶段的学习计划",level:.short,notes:"每周复盘，完成后整理一页学习笔记。",interval:PlanInterval(start:PlanEndpoint(),end:PlanEndpoint(input:.text,text:"第一阶段完成前")))
                panel.contentView = ResponsiveHostingView(rootView:PlanEditor(store:store,original:sample,initialLevel:.short).environment(\.locale,Locale(identifier:"zh_CN")))
                panel.setContentSize(NSSize(width:430,height:620))
            } else if feature == "appearance" {
                panel.contentView = ResponsiveHostingView(rootView:AppearanceSettingsView().environment(\.locale,Locale(identifier:"zh_CN")))
                panel.setContentSize(NSSize(width:470,height:430))
            }
        }
        if !isPreview, let frame = UserDefaults.standard.string(forKey:"WindowFrame") {
            let saved = NSRectFromString(frame)
            if saved.width <= 600, NSScreen.screens.contains(where:{$0.visibleFrame.intersects(saved)}) {panel.setFrame(saved,display:false)}
        }
        desktopCharts = DesktopChartManager(store:store,preview:isPreview)
        setupMenus()
        if !isPreview {desktopCharts.restore()}
        clock = Timer.scheduledTimer(withTimeInterval:60,repeats:true) { [weak self] _ in
            Task { @MainActor in self?.store.objectWillChange.send() }
        }
        observers.append(NotificationCenter.default.addObserver(forName:.liubaiWindowMode,object:nil,queue:.main) {[weak self] note in MainActor.assumeIsolated {self?.setMode(note.object as? String ?? "normal")}})
        observers.append(NotificationCenter.default.addObserver(forName:.liubaiSnap,object:nil,queue:.main) {[weak self] _ in MainActor.assumeIsolated {self?.snap()}})
        observers.append(NotificationCenter.default.addObserver(forName:.liubaiCalendarMode,object:nil,queue:.main) {[weak self] note in MainActor.assumeIsolated {self?.setCalendarMode(note.object as? Bool ?? false)}})
        observers.append(NotificationCenter.default.addObserver(forName:.liubaiDraftDirty,object:nil,queue:.main) {[weak self] note in MainActor.assumeIsolated {self?.hasUnsavedDraft = note.object as? Bool ?? false}})
        panel.makeKeyAndOrderFront(nil); NSApp.activate(ignoringOtherApps:true)
        let renderIndex = args.firstIndex(of:"--render-preview")
        let renderPath = renderIndex.flatMap {args.indices.contains($0+1) ? args[$0+1] : nil} ?? (isPreview ? Bundle.main.object(forInfoDictionaryKey:"LiubaiPreviewRenderPath") as? String : nil)
        let chartPreview = isPreview ? (Bundle.main.object(forInfoDictionaryKey:"LiubaiDesktopPreview") as? String).flatMap(DesktopChartKind.init(rawValue:)) : nil
        if let chartPreview {desktopCharts.show(chartPreview); desktopCharts.windows[chartPreview]?.makeKeyAndOrderFront(nil)}
        if let path = renderPath {
            DispatchQueue.main.asyncAfter(deadline:.now()+1.5) { [self] in
                guard let view = (chartPreview.flatMap {desktopCharts.windows[$0]} ?? panel).contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) else {exit(2)}
                view.cacheDisplay(in:view.bounds,to:bitmap)
                guard let png = bitmap.representation(using:.png,properties:[:]) else {exit(3)}
                do {try png.write(to:URL(fileURLWithPath:path)); print("PREVIEW RENDERED: \(path)"); exit(0)} catch {print(error);exit(4)}
            }
        }
    }
    func setupMenus() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let appMenu = NSMenu(); appItem.submenu = appMenu
        appMenu.addItem(withTitle:"关于规划",action:#selector(about),keyEquivalent:"").target = self
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:"隐藏规划",action:#selector(NSApplication.hide(_:)),keyEquivalent:"h")
        appMenu.addItem(withTitle:"退出规划",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let editItem = NSMenuItem(title:"编辑",action:nil,keyEquivalent:""); main.addItem(editItem)
        let edit = NSMenu(title:"编辑"); editItem.submenu = edit
        for (title,action,key) in [("撤销上次操作",#selector(undoPlan),"z"),("剪切",#selector(NSText.cut(_:)),"x"),("拷贝",#selector(NSText.copy(_:)),"c"),("粘贴",#selector(NSText.paste(_:)),"v"),("全选",#selector(NSText.selectAll(_:)),"a")] {
            let item = edit.addItem(withTitle:title,action:action,keyEquivalent:key); if key == "z" {item.target = self}
        }
        let planItem = NSMenuItem(title:"计划",action:nil,keyEquivalent:""); main.addItem(planItem)
        let planMenu = NSMenu(title:"计划"); planItem.submenu = planMenu
        planMenu.addItem(withTitle:"新计划",action:#selector(addPlan),keyEquivalent:"n").target = self
        planMenu.addItem(withTitle:"小组件设置",action:#selector(widgets),keyEquivalent:",").target = self
        let deleteItem = edit.addItem(withTitle:"删除所选计划",action:#selector(deleteSelectedPlan),keyEquivalent:"\u{7f}")
        deleteItem.keyEquivalentModifierMask = [.command]; deleteItem.target = self
        let chartsItem = NSMenuItem(title:"桌面图表",action:nil,keyEquivalent:""); main.addItem(chartsItem)
        let chartsMenu = NSMenu(title:"桌面图表"); chartsItem.submenu = chartsMenu
        for kind in DesktopChartKind.allCases {
            let item = chartsMenu.addItem(withTitle:kind.title,action:#selector(toggleDesktopChart(_:)),keyEquivalent:String(DesktopChartKind.allCases.firstIndex(of:kind)!+1))
            item.keyEquivalentModifierMask = [.command,.shift]
            item.representedObject = kind.rawValue; item.target = self
        }
        NSApp.mainMenu = main
        statusItem = NSStatusBar.system.statusItem(withLength:NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(named:"MenuMark") ?? NSImage(systemSymbolName:"calendar.badge.checkmark",accessibilityDescription:"规划")
        statusItem.button?.image?.size = NSSize(width:18,height:18)
        statusItem.button?.setAccessibilityLabel("规划")
        statusItem.button?.image?.isTemplate = true
        let status = NSMenu()
        status.addItem(withTitle:"显示规划",action:#selector(showPanel),keyEquivalent:"").target = self
        status.addItem(withTitle:"新计划",action:#selector(addPlan),keyEquivalent:"").target = self
        status.addItem(withTitle:"移到屏幕左侧",action:#selector(snapAction),keyEquivalent:"").target = self
        status.addItem(withTitle:"小组件设置…",action:#selector(widgets),keyEquivalent:"").target = self
        status.addItem(.separator())
        status.addItem(withTitle:"退出规划",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"")
        statusItem.menu = status
    }
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(toggleDesktopChart(_:)), let value = menuItem.representedObject as? String, let kind = DesktopChartKind(rawValue:value) {
            menuItem.state = desktopCharts.windows[kind]?.isVisible == true ? .on : .off
        }
        if menuItem.action == #selector(deleteSelectedPlan) {return NSApp.keyWindow === panel && (panel.firstResponder as? NSTextView)?.isEditable != true}
        return true
    }
    @objc func deleteSelectedPlan() {
        guard NSApp.keyWindow === panel, (panel.firstResponder as? NSTextView)?.isEditable != true else {return}
        NotificationCenter.default.post(name:.liubaiManagementDelete,object:nil)
    }
    @objc func toggleDesktopChart(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? String, let kind = DesktopChartKind(rawValue:value) {desktopCharts.toggle(kind)}
    }
    @objc func showPanel() {
        if panel.isMiniaturized {panel.deminiaturize(nil)}
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc func addPlan() {showPanel(); NotificationCenter.default.post(name:.liubaiQuickAdd,object:nil)}
    @objc func widgets() {showPanel(); NotificationCenter.default.post(name:.liubaiWidgets,object:nil)}
    @objc func undoPlan() {if let responder = NSApp.keyWindow?.firstResponder as? NSTextView, responder.isEditable {responder.undoManager?.undo()} else {store.undo()}}
    @objc func snapAction() {snap(); showPanel()}
    @objc func about() {NSApp.orderFrontStandardAboutPanel(options:[.applicationName:"规划",.applicationVersion:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "1.6",.credits:NSAttributedString(string:"让每一步，都有方向。\n五类计划 · 本地保存 · 系统提醒事项小组件")])}
    func setMode(_ mode: String) {
        self.mode = mode
        panel.level = mode == "pin" ? .floating : mode == "desktop" ? NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1) : .normal
        panel.collectionBehavior = mode == "desktop" ? [.canJoinAllSpaces,.stationary,.ignoresCycle] : [.canJoinAllSpaces,.fullScreenAuxiliary]
        panel.orderFront(nil)
    }
    func setCalendarMode(_ wide: Bool) {
        guard wide != calendarMode, let screen = panel.screen ?? NSScreen.main else {return}
        let visible = screen.visibleFrame.insetBy(dx:14,dy:14)
        calendarMode = wide
        if wide {
            compactFrame = panel.frame
            panel.minSize = NSSize(width:min(900,visible.width),height:540)
            let width = min(1120,visible.width), height = min(max(panel.frame.height,820),visible.height)
            let x = min(max(panel.frame.minX,visible.minX),visible.maxX-width)
            panel.setFrame(NSRect(x:x,y:visible.maxY-height,width:width,height:height),display:true,animate:true)
        } else {
            panel.minSize = NSSize(width:340,height:540)
            if let frame = compactFrame {panel.setFrame(frame,display:true,animate:true)}
            compactFrame = nil
        }
    }
    func snap() {
        if calendarMode {
            NotificationCenter.default.post(name:.liubaiCompact,object:nil)
            return
        }
        NotificationCenter.default.post(name:.liubaiCompact,object:nil)
        guard let screen = panel?.screen ?? NSScreen.main else {return}
        let frame = screen.visibleFrame
        let height = min(810,frame.height-28)
        panel.setFrame(NSRect(x:frame.minX+14,y:frame.maxY-height-14,width:370,height:height),display:true)
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard sender === panel else {return true}
        // Hide rather than destroy the view: preserve unsaved drafts and keep desktop charts running.
        panel.orderOut(nil)
        return false
    }
    func windowDidMove(_ notification: Notification) {saveFrame()}
    func windowDidResize(_ notification: Notification) {saveFrame()}
    func saveFrame() {guard Bundle.main.object(forInfoDictionaryKey:"LiubaiPreview") as? Bool != true, !ProcessInfo.processInfo.arguments.contains("--preview"), !ProcessInfo.processInfo.arguments.contains("--render-preview") else {return}; UserDefaults.standard.set(NSStringFromRect(panel.frame),forKey:"WindowFrame")}
    func applicationShouldHandleReopen(_ sender: NSApplication,hasVisibleWindows flag: Bool) -> Bool {showPanel(); return true}
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard hasUnsavedDraft else {return .terminateNow}
        let alert = NSAlert(); alert.messageText = "还有未保存的计划修改"
        alert.informativeText = "返回管理页保存修改，或放弃修改并退出。"
        alert.addButton(withTitle:"继续编辑"); alert.addButton(withTitle:"放弃修改并退出")
        showPanel()
        return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {false}

    static func runTests() throws {
        func check(_ value: @autoclosure () -> Bool,_ text: String) throws {if !value() {throw NSError(domain:"Tests",code:1,userInfo:[NSLocalizedDescriptionKey:text])}}
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("LiubaiTests-\(UUID().uuidString)")
        defer {try? FileManager.default.removeItem(at:directory)}
        let cal = PlanDates.calendar
        func date(_ year: Int,_ month: Int,_ day: Int) -> Date {cal.date(from:DateComponents(year:year,month:month,day:day))!}
        let store = PlanStore(directory:directory,startSync:false)
        var goal = Plan(title:"年度目标",level:.long)
        try check(store.save(goal),"create goal")
        var daily = Plan(title:"  今日任务  ",level:.day,due:Calendar.current.startOfDay(for:Date()),parentID:goal.id)
        try check(store.save(daily),"create linked task")
        try check(store.plans.first(where:{$0.id == daily.id})?.title == "今日任务","trim title")
        try check(store.items(level:nil,today:true,query:"",completed:false).count == 1,"today filter")
        daily = store.plans.first(where:{$0.id == daily.id})!; store.toggle(daily)
        try check(store.items(level:nil,today:true,query:"",completed:false).isEmpty,"completed hidden")
        try check(store.items(level:nil,today:true,query:"",completed:true).count == 1,"completed shown")
        store.undo(); try check(store.plans.first(where:{$0.id == daily.id})?.completed == false,"undo completion")
        store.move(daily,to:.long)
        try check(store.plans.first(where:{$0.id == daily.id})?.parentID == nil,"invalid parent cleared on move")
        store.undo()
        goal.level = .day; try check(store.save(goal),"change parent level")
        try check(store.plans.first(where:{$0.id == daily.id})?.parentID == nil,"invalid child cleared")
        store.undo(); store.delete(goal)
        try check(store.plans.count == 1 && store.plans[0].parentID == nil,"delete parent without deleting child")
        store.undo(); try check(store.plans.count == 2,"undo delete")
        let loaded = PlanStore(directory:directory,startSync:false)
        try check(loaded.plans.count == 2,"persistence roundtrip")
        try check(loaded.items(level:nil,today:false,query:"年度",completed:false).count == 1,"search")
        let overdue = Plan(title:"yesterday",level:.month,due:Calendar.current.date(byAdding:.day,value:-1,to:Date()))
        try check(overdue.isToday() && overdue.overdue,"overdue included in today")
        let future = Plan(title:"tomorrow",level:.day,due:Calendar.current.date(byAdding:.day,value:1,to:Date()))
        try check(!future.isToday(),"future daily excluded")
        let noDate = Plan(title:"anytime",level:.long)
        try check(!noDate.isToday(),"undated long excluded")
        let spanStart = date(2026,12,8), spanEnd = date(2026,12,12)
        var ranged = Plan(title:"阶段计划",level:.short)
        ranged.interval = PlanInterval(start:PlanEndpoint(date:spanStart),end:PlanEndpoint(date:spanEnd))
        ranged.normalizeSchedule()
        try check(ranged.hasValidSchedule && ranged.occurs(on:date(2026,12,10)) && !ranged.occurs(on:date(2026,12,13)),"inclusive date interval calendar")
        var mixed = ranged; mixed.interval?.end.input = .text; mixed.interval?.end.text = "第一阶段完成"
        try check(mixed.occurs(on:spanStart) && !mixed.occurs(on:date(2026,12,10)),"mixed interval only marks known milestone")
        var textOnly = Plan(title:"文字区间",level:.long,interval:PlanInterval(start:PlanEndpoint(input:.text,text:"项目启动后"),end:PlanEndpoint(input:.text,text:"验收前")))
        textOnly.normalizeSchedule()
        try check(textOnly.due == nil && !textOnly.hasCalendarDate && textOnly.hasValidSchedule,"text-only interval has no fabricated calendar date")
        var reversed = ranged; reversed.interval?.start.date = spanEnd; reversed.interval?.end.date = spanStart
        try check(!reversed.hasValidSchedule,"reverse interval validation")
        let intervalData = try JSONEncoder().encode(mixed)
        let decodedInterval = try JSONDecoder().decode(Plan.self,from:intervalData)
        try check(decodedInterval == mixed,"mixed interval persistence roundtrip")
        let oldPlanJSON = Data("{\"id\":\"legacy\",\"title\":\"old\",\"level\":\"day\",\"notes\":\"\",\"important\":false,\"completed\":false,\"created\":0,\"order\":0}".utf8)
        let noIntervalLegacy = try JSONDecoder().decode(Plan.self,from:oldPlanJSON)
        try check(noIntervalLegacy.interval == nil && noIntervalLegacy.repetition == nil && noIntervalLegacy.occurrenceDate == nil,"legacy plan decodes without new optional fields")
        let carryStart = date(2026,12,31), carryDay = date(2027,1,2), carryNext = date(2027,1,3)
        var carry = Plan(title:"跨年未完成事项",level:.day,due:carryStart,startMinute:540,endMinute:600)
        try check(!carry.isToday(on:carryDay) && !carry.occurs(on:carryDay,now:carryDay),"daily carryover defaults off")
        carry.autoCarryover = true
        try check(carry.isToday(on:carryDay) && carry.occurs(on:carryDay,now:carryDay),"enabled task carries across year and missed days")
        try check(!carry.occurs(on:carryStart,now:carryDay) && !carry.occurs(on:carryNext,now:carryDay),"carryover appears once on current day")
        let carriedItems = PlanDates.items([carry],on:carryDay,now:carryDay)
        try check(carriedItems.count == 1 && carriedItems[0].id == carry.id && carriedItems[0].due == carryStart && carriedItems[0].startMinute == 540 && carriedItems[0].endMinute == 600,"calendar carryover retains identity date and times")
        try check(PlanDates.items([carry],on:carryNext,now:carryDay).isEmpty,"carryover is not projected into future days")
        carry.completed = true; carry.completedAt = carryDay
        try check(carry.occurs(on:carryDay,now:carryNext) && !carry.occurs(on:carryNext,now:carryNext),"completed carryover stays on completion day")
        try check(PlanDates.items([carry],on:carryDay,now:carryNext).isEmpty && PlanDates.items([carry],on:carryDay,completed:true,now:carryNext).count == 1,"completed carryover respects completed filter")
        carry.completed = false; carry.completedAt = nil
        try check(carry.occurs(on:carryNext,now:carryNext),"reopening resumes carryover")
        let carryData = try JSONEncoder().encode(carry)
        let carryDecoded = try JSONDecoder().decode(Plan.self,from:carryData)
        try check(carryDecoded == carry,"carryover survives backup roundtrip")
        try check(store.save(carry),"save carryover setting")
        let carryReload = PlanStore(directory:directory,startSync:false)
        try check(carryReload.plans.first(where:{$0.id == carry.id})?.carriesForward == true,"carryover persists to disk")
        store.delete(carry)
        carry.autoCarryover = false
        try check(!carry.isToday(on:carryNext) && carry.occurs(on:carryStart,now:carryNext),"disabling restores chosen date")
        carry.autoCarryover = true; carry.level = .week; carry.normalizeSchedule()
        try check(carry.autoCarryover == nil && !carry.occurs(on:carryNext,now:carryNext),"changing category clears carryover")
        carry.level = .day; carry.autoCarryover = true; carry.reschedule(to:nil)
        try check(!carry.carriesForward && carry.autoCarryover == nil && carry.isToday(on:carryNext),"clearing date leaves ordinary undated task")
        try check(noIntervalLegacy.autoCarryover == nil && !noIntervalLegacy.carriesForward,"legacy tasks default carryover off")
        let yesterday = Calendar.current.date(byAdding:.day,value:-1,to:Date())!
        var old = Plan(title:"old completed daily",level:.day); old.completed = true; old.completedAt = yesterday
        try check(!old.isToday(),"old completions excluded")
        let encoded = try JSONEncoder().encode(Archive(plans:store.plans))
        let decoded = try JSONDecoder().decode(Archive.self,from:encoded)
        try check(decoded.plans == store.plans,"backup roundtrip")
        let journalURL = directory.appendingPathComponent("plans.json")
        let journal = try JSONDecoder().decode(Archive.self,from:Data(contentsOf:journalURL))
        try check(!(journal.pending ?? []).isEmpty,"offline changes journal persisted")
        try check(FileManager.default.fileExists(atPath:directory.appendingPathComponent("plans.previous.json").path),"automatic previous version backup")
        let previousData = try Data(contentsOf:directory.appendingPathComponent("plans.previous.json"))
        _ = try JSONDecoder().decode(Archive.self,from:previousData)
        let corruptionDirectory = directory.appendingPathComponent("corruption-test",isDirectory:true)
        try FileManager.default.createDirectory(at:corruptionDirectory,withIntermediateDirectories:true)
        try Data("broken-original".utf8).write(to:corruptionDirectory.appendingPathComponent("plans.json"))
        let recovered = PlanStore(directory:corruptionDirectory,startSync:false)
        try check(recovered.error != nil,"corruption reported")
        try check(recovered.save(Plan(title:"恢复后新计划",level:.day)),"save after corruption")
        let copies = try FileManager.default.contentsOfDirectory(at:corruptionDirectory,includingPropertiesForKeys:nil).filter {$0.lastPathComponent.hasPrefix("plans.recovery-")}
        try check(copies.count == 1,"corrupt original preserved")
        let preservedData = try Data(contentsOf:copies[0])
        try check(String(data:preservedData,encoding:.utf8) == "broken-original","corrupt file preserved exactly")
        let week = PlanDates.week(date(2027,1,1))
        try check(week.count == 7 && week[0] == date(2026,12,28) && week[6] == date(2027,1,3),"Monday week across year boundary")
        try check(PlanDates.week(date(2027,1,3)) == week,"Sunday stays in previous Monday week")
        let feb = PlanDates.month(date(2027,2,20))
        try check(feb.count == 28 && feb.first == date(2027,2,1) && feb.last == date(2027,2,28),"four week February grid")
        let leap = PlanDates.month(date(2028,2,1))
        try check(leap.contains(date(2028,2,29)) && leap.count % 7 == 0,"leap day present")
        let six = PlanDates.month(date(2026,11,1))
        try check(six.count == 42 && cal.component(.weekday,from:six[0]) == 2,"six week month starts Monday")
        let slot = date(2026,12,8)
        var timed = Plan(title:"时间计划",level:.day,due:slot,startMinute:9*60,endMinute:10*60)
        var late = Plan(title:"下午",level:.month,due:slot,startMinute:15*60)
        late.important = true
        let allDay = Plan(title:"全天",level:.week,due:slot)
        var finished = Plan(title:"完成",level:.day,due:slot); finished.completed = true
        let tomorrow = Plan(title:"明天",level:.day,due:PlanDates.adding(1,to:slot))
        let arranged = PlanDates.items([late,timed,allDay,finished,tomorrow,noDate],on:slot)
        try check(arranged.map(\.id) == [allDay.id,timed.id,late.id],"calendar filters exact day and sorts time before priority")
        try check(PlanDates.items([finished],on:slot,completed:true).count == 1,"calendar includes completed by scheduled date")
        // Completion retains every row and its position in all schedule lists.
        let fullListStore = PlanStore(directory:directory.appendingPathComponent("full-lists"),startSync:false)
        let todayDate = cal.startOfDay(for:Date())
        for index in 0..<12 {
            let task = Plan(title:"完整显示第 \(index + 1) 项",level:.day,due:todayDate,order:Double(index))
            try check(fullListStore.save(task),"save dense day fixture")
        }
        let fullBefore = PlanDates.items(fullListStore.plans,on:todayDate,completed:true)
        let todayBefore = fullListStore.items(level:nil,today:true,query:"",completed:true)
        let overviewBefore = fullListStore.items(level:.day,today:false,query:"",completed:true)
        try check(fullBefore.count == 12,"all twelve same-day tasks are available")
        let firstTask = fullBefore[0]
        fullListStore.toggle(firstTask)
        let fullAfter = PlanDates.items(fullListStore.plans,on:todayDate,completed:true)
        try check(fullAfter.map(\.id) == fullBefore.map(\.id) && fullAfter[0].completed,"calendar completion retains rows and order")
        try check(fullListStore.items(level:nil,today:true,query:"",completed:true).map(\.id) == todayBefore.map(\.id),"today retains completed task in place")
        try check(fullListStore.items(level:.day,today:false,query:"",completed:true).map(\.id) == overviewBefore.map(\.id),"overview retains completed task in place")
        fullListStore.toggle(fullAfter[0])
        let fullReopened = PlanDates.items(fullListStore.plans,on:todayDate,completed:true)
        try check(fullReopened.map(\.id) == fullBefore.map(\.id) && !fullReopened[0].completed,"cancel completion retains rows and order")
        let reopenedStore = PlanStore(directory:directory.appendingPathComponent("full-lists"),startSync:false)
        try check(reopenedStore.plans.count == 12 && reopenedStore.plans.allSatisfy {!$0.completed},"cancel completion persists across reopening")
        let recurring = Plan(title:"每周课程",level:.week,due:todayDate,repetition:PlanRepeat(frequency:.weekly,weekdays:[cal.component(.weekday,from:todayDate)]))
        try check(fullListStore.save(recurring),"save recurring completion fixture")
        let course = PlanDates.items(fullListStore.plans,on:todayDate,completed:true).first {$0.id == recurring.id}!
        fullListStore.toggle(course)
        let doneCourse = PlanDates.items(fullListStore.plans,on:todayDate,completed:true).first {$0.id == recurring.id}!
        try check(doneCourse.completed && fullListStore.items(level:nil,today:true,query:"",completed:true).contains {$0.id == recurring.id},"completed recurring occurrence remains visible")
        let nextWeek = PlanDates.adding(7,to:todayDate)
        try check(PlanDates.items(fullListStore.plans,on:nextWeek,completed:true).first {$0.id == recurring.id}?.completed == false,"course completion leaves next week untouched")
        fullListStore.toggle(doneCourse)
        try check(PlanDates.items(fullListStore.plans,on:todayDate,completed:true).first {$0.id == recurring.id}?.completed == false,"cancel recurring occurrence completion")
        var scheduledDone = Plan(title:"当天安排仍保留",level:.day,due:todayDate)
        scheduledDone.completed = true; scheduledDone.completedAt = PlanDates.adding(-1,to:todayDate)
        try check(scheduledDone.isToday(on:todayDate),"today keeps scheduled completed items regardless of completion date")
        timed.notes = "阶段评审"
        try check(PlanDates.items([timed,late],on:slot,query:"阶段").count == 1,"calendar searches notes")
        try check(timed.timeLabel == "09:00–10:00" && allDay.timeLabel == "全天","time labels")
        try check(store.save(timed),"save timed plan")
        let timedReload = PlanStore(directory:directory,startSync:false).plans.first {$0.id == timed.id}
        try check(timedReload?.startMinute == 540 && timedReload?.endMinute == 600,"time fields persist")
        let components = timed.reminderDueComponents!
        try check(components.hour == 9 && components.minute == 0,"reminder time mapping")
        var importedTime = timed; importedTime.applyReminderDate(components)
        try check(importedTime.due == timed.due && importedTime.startMinute == timed.startMinute && importedTime.endMinute == timed.endMinute,"reminder roundtrip retains local duration")
        importedTime.applyReminderDate(allDay.reminderDueComponents)
        try check(importedTime.startMinute == nil && importedTime.endMinute == nil,"external all day clears time range")
        importedTime.applyReminderDate(nil)
        try check(importedTime.due == nil,"external removes date")
        let legacyData = try JSONEncoder().encode(timed)
        var legacyObject = try JSONSerialization.jsonObject(with:legacyData) as! [String:Any]
        legacyObject.removeValue(forKey:"startMinute"); legacyObject.removeValue(forKey:"endMinute")
        let legacyPlan = try JSONDecoder().decode(Plan.self,from:JSONSerialization.data(withJSONObject:legacyObject))
        try check(legacyPlan.startMinute == nil && legacyPlan.endMinute == nil && legacyPlan.title == timed.title,"old archives decode without time fields")
        var invalid = timed; invalid.endMinute = invalid.startMinute
        try check(!store.save(invalid),"reject equal time endpoints"); store.error = nil
        invalid.endMinute = 400
        try check(!store.save(invalid),"reject reversed time range"); store.error = nil
        invalid = timed; invalid.due = nil
        try check(!store.save(invalid),"reject time without date"); store.error = nil
        let batchStore = PlanStore(directory:directory.appendingPathComponent("batch"),startSync:false)
        let batchGoal = Plan(title:"管理目标",level:.long,notes:"保留备注")
        let batchA = Plan(title:"上午任务",level:.day,notes:"第一条备注",due:slot,startMinute:540,endMinute:600,parentID:batchGoal.id)
        let batchB = Plan(title:"下午任务",level:.day,due:slot,startMinute:840,endMinute:900,parentID:batchGoal.id)
        try check(batchStore.save(batchGoal) && batchStore.save(batchA) && batchStore.save(batchB),"batch fixtures")
        let targetIDs: Set<String> = [batchA.id,batchB.id]
        let beforeBatch = batchStore.plans
        try check(batchStore.applyBatch(ids:targetIDs,action:.reschedule(date(2027,1,4))),"batch reschedule")
        let rescheduled = batchStore.plans.filter {targetIDs.contains($0.id)}
        try check(rescheduled.allSatisfy {$0.due == date(2027,1,4)} && rescheduled[0].startMinute == 540 && rescheduled[1].endMinute == 900,"batch date preserves time ranges")
        batchStore.undo(); try check(batchStore.plans == beforeBatch,"single undo restores full batch")
        try check(batchStore.applyBatch(ids:targetIDs,action:.complete(true)),"batch complete")
        try check(batchStore.plans.filter {targetIDs.contains($0.id)}.allSatisfy {$0.completed && $0.completedAt != nil},"all selected completed")
        batchStore.undo(); try check(batchStore.plans == beforeBatch,"undo completed batch")
        try check(batchStore.applyBatch(ids:targetIDs,action:.reschedule(nil)),"batch remove dates")
        try check(batchStore.plans.filter {targetIDs.contains($0.id)}.allSatisfy {$0.due == nil && $0.startMinute == nil && $0.endMinute == nil},"removing date clears time")
        batchStore.undo()
        try check(batchStore.applyBatch(ids:[batchGoal.id,batchA.id],action:.move(.month)),"batch move includes parent and child")
        try check(batchStore.plans.first {$0.id == batchA.id}?.parentID == nil,"same rank parent link cleared in batch")
        try check(batchStore.plans.first {$0.id == batchB.id}?.parentID == batchGoal.id,"valid unselected child keeps parent")
        batchStore.undo()
        try check(batchStore.applyBatch(ids:targetIDs,action:.important(true)),"batch priority")
        try check(batchStore.plans.filter {targetIDs.contains($0.id)}.allSatisfy(\.important),"batch priority changed")
        batchStore.undo()
        try check(!batchStore.applyBatch(ids:[batchA.id,"missing-id"],action:.complete(true)) && batchStore.plans == beforeBatch,"stale selection rejected without partial mutation"); batchStore.error = nil
        try check(batchStore.applyBatch(ids:[batchGoal.id,batchA.id],action:.delete),"batch delete")
        try check(batchStore.plans.count == 1 && batchStore.plans[0].id == batchB.id && batchStore.plans[0].parentID == nil,"delete selected keeps unselected child")
        batchStore.undo(); try check(batchStore.plans == beforeBatch,"undo restores deleted batch and links")
        if let copy = batchStore.duplicate(batchA) {
            try check(copy.id != batchA.id && copy.reminderID == nil && copy.notes == batchA.notes && copy.parentID == batchA.parentID && copy.startMinute == batchA.startMinute,"duplicate keeps details with fresh identity")
            try check(!copy.completed && copy.completedAt == nil,"duplicate resets completion")
        } else {try check(false,"duplicate saved")}
        batchStore.undo(); try check(batchStore.plans == beforeBatch,"undo duplicate")
        let batchReload = PlanStore(directory:directory.appendingPathComponent("batch"),startSync:false)
        try check(batchReload.plans == beforeBatch,"batch persistence and undo roundtrip")
        try check(batchA.hasValidTime && !invalid.hasValidTime,"inspector time validation")
        let desktopArea = NSRect(x:50,y:40,width:1200,height:760)
        let fit = DesktopChartManager.fittedFrame(NSRect(x:-9000,y:2000,width:2500,height:1800),within:desktopArea,minimum:NSSize(width:340,height:480))
        try check(desktopArea.contains(fit) && fit.size == desktopArea.size,"desktop chart frame fits changed screen")
        let smallFit = DesktopChartManager.fittedFrame(NSRect(x:80,y:60,width:50,height:80),within:desktopArea,minimum:NSSize(width:340,height:480))
        try check(smallFit.width == 340 && smallFit.height == 480 && desktopArea.contains(smallFit),"desktop chart restores minimum size")
        try check(Set(DesktopChartKind.allCases.map(\.frameKey)).count == 3 && Set(DesktopChartKind.allCases.map(\.visibleKey)).count == 3,"independent desktop chart settings")
        try check(batchStore.applyBatch(ids:[batchA.id],action:.delete),"quick single delete")
        try check(batchStore.plans.count == beforeBatch.count-1 && batchStore.plans.contains(where:{$0.id == batchB.id}),"quick delete preserves other plans")
        batchStore.undo(); try check(batchStore.plans == beforeBatch,"quick delete undo restores all fields and relations")
        let intervalStore = PlanStore(directory:directory.appendingPathComponent("interval"),startSync:false)
        try check(intervalStore.save(ranged),"save range")
        try check(intervalStore.applyBatch(ids:[ranged.id],action:.reschedule(date(2026,12,20))),"batch shifts range")
        try check(intervalStore.plans[0].interval?.start.calendarDate == date(2026,12,16) && intervalStore.plans[0].due == date(2026,12,20),"batch preserves duration")
        intervalStore.undo(); try check(intervalStore.plans[0].interval == ranged.interval,"undo range shift")
        try check(!intervalStore.save(reversed),"invalid range not persisted")
        var reminderRange = ranged; reminderRange.applyReminderDate(nil)
        try check(reminderRange.interval == ranged.interval && reminderRange.due == spanEnd,"reminder refresh preserves richer local interval")
        let isolatedName = "Guihua-AppearanceTests-" + UUID().uuidString
        let isolatedDefaults = UserDefaults(suiteName:isolatedName)!
        defer {isolatedDefaults.removePersistentDomain(forName:isolatedName)}
        let settings = AppearanceStore(defaults:isolatedDefaults)
        settings.apply(AppearancePreset.all[2])
        let reloadedSettings = AppearanceStore(defaults:isolatedDefaults)
        try check(reloadedSettings.backgroundHex == "F0F4F8" && reloadedSettings.accentHex == "4B6D91","appearance settings persist independently")
        reloadedSettings.reset(); try check(reloadedSettings.backgroundHex == "F7F5F0","appearance reset")
        print("Validated interval inclusivity, mixed/text dates, legacy decoding, interval persistence, reverse rejection, batch duration, reminder retention and appearance persistence/reset.")
        print("Validated desktop frame recovery/minimum size, independent chart settings and quick-delete undo.")
        print("Validated batch reschedule/time preservation, completion, priority, classification/parent links, atomic stale-selection rejection, deletion, duplication, single-step undo and persistence.")
        print("Validated Monday-first week/month grids, year boundary, leap day, exact dates, ordering, search, time persistence, legacy decoding and reminder component mapping.")
        print("Validated create/edit, relationships, completion, undo/delete, persistence, search, date filtering, backup, offline journal and corruption recovery.")
    }
}

@main
struct LiubaiMain {
    @MainActor static func main() {
        if ProcessInfo.processInfo.arguments.contains("--self-test") {
            do { try AppDelegate.runTests(); print("SELF-TEST PASSED"); exit(0) }
            catch { fputs("SELF-TEST FAILED: \(error)\n",stderr); exit(1) }
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let delegate = AppDelegate(); app.delegate = delegate
        app.finishLaunching()
        delegate.initializeUI()
        withExtendedLifetime(delegate) { app.run() }
    }
}
