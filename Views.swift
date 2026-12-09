import SwiftUI
import AppKit

struct SheetRoute: Identifiable {
    let id = UUID()
    var plan: Plan?
    var level: PlanLevel = .day
    var widget = false
    var date: Date?
}

struct MainView: View {
    @ObservedObject var store: PlanStore
    @State private var scope: PlannerScope = (ProcessInfo.processInfo.arguments.contains("--management-preview") || Bundle.main.object(forInfoDictionaryKey:"LiubaiManagementPreview") as? Bool == true) ? .manage : .overview
    @State private var managementDirty = false
    @State private var pendingScope: PlannerScope?
    @State private var query = ""
    @State private var showSearch = false
    @State private var showCompleted = false
    @State private var collapsed: Set<PlanLevel> = []
    @State private var route: SheetRoute?
    @State private var pin = false
    @State private var desktop = false
    @State private var expanded: Set<PlanLevel> = []
    @State private var deleting: Plan?
    let preview: Bool
    var body: some View {
        VStack(spacing:0) {
            header
            if scope == .manage {
                picker.padding(.horizontal,22).padding(.bottom,12)
                PlanManagement(store:store,dirty:$managementDirty)
            } else {
            GeometryReader { geometry in
            ScrollView {
                VStack(alignment:.leading,spacing:scope.isCalendar ? 12 : 18) {
                    if !scope.isCalendar { intro }
                    picker
                    if showSearch {
                        HStack(spacing:7) {
                            Image(systemName:"magnifyingglass").foregroundStyle(Palette.secondary)
                            TextField("搜索计划和备注",text:$query).textFieldStyle(.plain)
                            if !query.isEmpty { Button { query = "" } label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain) }
                        }.padding(10).background(Palette.card,in:RoundedRectangle(cornerRadius:10))
                    }
                    if scope.isCalendar {
                        PlannerCalendar(store:store,scope:scope,query:query,showCompleted:$showCompleted,viewportHeight:geometry.size.height - 78 - (showSearch ? 50 : 0),
                            edit:{route = SheetRoute(plan:$0,level:$0.level)},
                            add:{route = SheetRoute(date:$0)})
                    } else if scope == .today { todayContent } else { overviewContent }
                    if !scope.isCalendar && !store.plans.isEmpty {
                        HStack(spacing:6) {
                            Image(systemName:"leaf").font(.system(size:11))
                            Text("把目标排进日程，让每一步都有方向。")
                        }.font(.system(size:10)).foregroundStyle(Palette.secondary.opacity(0.8)).frame(maxWidth:.infinity).padding(.top,2)
                    }
                }.padding(.horizontal,22).padding(.top,7).padding(.bottom,24)
            }.scrollIndicators(.hidden)
            }
            }
            footer
        }
        .frame(minWidth:340,minHeight:540)
        .background(Palette.background)
        .foregroundStyle(Palette.ink)
        .font(.system(size:12))
        .sheet(item:$route) { value in
            if value.widget { WidgetHelp(store:store) }
            else { PlanEditor(store:store,original:value.plan,initialLevel:value.level,initialDate:value.date) }
        }
        .alert("暂时无法完成",isPresented:Binding(get:{store.error != nil},set:{if !$0 {store.error = nil}})) { Button("知道了") { store.error = nil } } message:{Text(store.error ?? "")}
        .alert("规划",isPresented:Binding(get:{store.notice != nil},set:{if !$0 {store.notice = nil}})) { Button("好的") { store.notice = nil } } message:{Text(store.notice ?? "")}
        .confirmationDialog("删除这条计划？",isPresented:Binding(get:{deleting != nil},set:{if !$0 {deleting = nil}}),titleVisibility:.visible) {
            Button("删除计划",role:.destructive) { if let deleting {store.delete(deleting)}; deleting = nil }
            Button("取消",role:.cancel) {deleting = nil}
        } message:{Text("删除后可以通过菜单中的「撤销上次操作」恢复。")}
        .onReceive(NotificationCenter.default.publisher(for:.liubaiQuickAdd)) {_ in newPlan()}
        .onReceive(NotificationCenter.default.publisher(for:.liubaiWidgets)) {_ in route = SheetRoute(widget:true)}
        .onChange(of:scope) { old,new in
            if old.isWide != new.isWide { NotificationCenter.default.post(name:.liubaiCalendarMode,object:new.isWide) }
        }
        .onReceive(NotificationCenter.default.publisher(for:.liubaiCompact)) {_ in requestScope(.overview)}
        .confirmationDialog("离开管理页前，放弃未保存的修改？",isPresented:Binding(get:{pendingScope != nil},set:{if !$0 {pendingScope = nil}}),titleVisibility:.visible) {
            Button("放弃修改并切换",role:.destructive) {if let next = pendingScope {managementDirty = false; scope = next}; pendingScope = nil}
            Button("继续编辑",role:.cancel) {pendingScope = nil}
        }
        .onChange(of:managementDirty) {_,value in NotificationCenter.default.post(name:.liubaiDraftDirty,object:value)}
        .onAppear {if scope.isWide {NotificationCenter.default.post(name:.liubaiCalendarMode,object:true)}}
        .disabled(store.busy)
        .overlay { if store.busy { ZStack {Palette.background.opacity(0.8); VStack(spacing:12) {ProgressView().controlSize(.small); Text("正在连接提醒事项…").foregroundStyle(Palette.secondary)} }.ignoresSafeArea() } }
    }
    private var header: some View {
        HStack(spacing:8) {
            HStack(spacing:6) { Image(nsImage:NSImage(named:"BrandLogo") ?? NSImage()).resizable().interpolation(.high).frame(width:22,height:22).accessibilityHidden(true); Text("规划").font(.system(size:13,weight:.semibold,design:.serif)).tracking(3) }
            Spacer()
            Button { if scope == .manage {NotificationCenter.default.post(name:.liubaiManagementSearch,object:nil)} else {showSearch.toggle(); if !showSearch {query = ""}} } label:{Image(systemName:"magnifyingglass").frame(width:30,height:30).contentShape(Rectangle())}.help("搜索计划（⌘F）").keyboardShortcut("f",modifiers:.command)
            Button { pin.toggle(); desktop = false; NotificationCenter.default.post(name:.liubaiWindowMode,object:"\(pin ? "pin" : "normal")") } label:{Image(systemName:pin ? "pin.fill" : "pin").frame(width:30,height:30).contentShape(Rectangle())}.help(pin ? "取消置顶" : "固定在其他窗口上方")
            Menu {
                ForEach(DesktopChartKind.allCases) {kind in
                    Button(kind.title) {NotificationCenter.default.post(name:.liubaiDesktopChart,object:kind.rawValue)}
                }
                Divider()
                Text("独立面板，可同时显示，随计划同步")
            } label:{Image(systemName:"desktopcomputer").frame(width:30,height:30).contentShape(Rectangle())}
                .menuStyle(.borderlessButton).fixedSize().help("添加日、周、月桌面图表")
            Menu {
                Button("新建计划",systemImage:"plus") {newPlan()}.keyboardShortcut("n")
                Toggle("显示已完成",isOn:$showCompleted)
                Button("撤销上次操作") {store.undo()}.disabled(!store.canUndo).keyboardShortcut("z")
                Divider()
                Button(desktop ? "退出桌面模式" : "贴在桌面（显示在其他窗口后方）") { desktop.toggle(); pin = false; NotificationCenter.default.post(name:.liubaiWindowMode,object:desktop ? "desktop" : "normal") }
                Button("移到屏幕左侧") {NotificationCenter.default.post(name:.liubaiSnap,object:nil)}
                Button("添加系统小组件…") {route = SheetRoute(widget:true)}
                Divider()
                Button("导出备份…") {store.exportBackup()}
                Button("导入备份…") {store.importBackup()}
                Button("打开数据文件夹") { let folder = FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("Liubai"); try? FileManager.default.createDirectory(at:folder,withIntermediateDirectories:true); NSWorkspace.shared.open(folder) }
                Divider()
                Button("退出规划") {NSApp.terminate(nil)}.keyboardShortcut("q")
            } label:{Image(systemName:"ellipsis").frame(width:30,height:30).contentShape(Rectangle())}.menuStyle(.borderlessButton).fixedSize()
        }
        .buttonStyle(.plain).foregroundStyle(Palette.secondary)
        .padding(.horizontal,22).padding(.top,18).padding(.bottom,17)
        .background(WindowDragArea())
    }
    private var intro: some View {
        HStack(alignment:.center) {
            VStack(alignment:.leading,spacing:7) {
                Text(Date().formatted(.dateTime.month(.wide).day()) + "  ·  " + Date().formatted(.dateTime.weekday(.wide)))
                    .font(.system(size:10)).foregroundStyle(Palette.secondary)
                Text(scope.heading)
                    .font(.system(size:21,weight:.medium,design:.serif)).tracking(0.2)
            }
            Spacer(minLength:8)
            let items = store.plans.filter {$0.isToday()}
            let done = items.filter(\.completed).count
            ZStack {
                Circle().stroke(Palette.line,lineWidth:3)
                Circle().trim(from:0,to:items.isEmpty ? 0 : CGFloat(done)/CGFloat(items.count)).stroke(Palette.accent,style:StrokeStyle(lineWidth:3,lineCap:.round)).rotationEffect(.degrees(-90))
                VStack(spacing:1) {Text("\(done)/\(items.count)").font(.system(size:11,weight:.medium,design:.rounded)); Text("今日").font(.system(size:8)).foregroundStyle(Palette.secondary)}
            }.frame(width:43,height:43).accessibilityLabel("今日已完成 \(done) 项，共 \(items.count) 项")
        }.padding(.bottom,4)
    }
    private var picker: some View {
        HStack(spacing:3) {
            ForEach(PlannerScope.allCases) { value in scopeButton(value.rawValue,selected:scope == value) {requestScope(value)}.keyboardShortcut(KeyEquivalent(Character(String(PlannerScope.allCases.firstIndex(of:value)!+1))),modifiers:.command) }
        }.padding(3).background(Palette.line.opacity(0.5),in:RoundedRectangle(cornerRadius:10))
    }
    private func newPlan() {
        if scope == .manage {NotificationCenter.default.post(name:.liubaiManagementQuickAdd,object:nil)}
        else {route = SheetRoute()}
    }
    private func requestScope(_ next: PlannerScope) {
        guard next != scope else {return}
        if scope == .manage && managementDirty {pendingScope = next} else {scope = next}
    }
    private func scopeButton(_ title: String,selected: Bool,action:@escaping()->Void) -> some View {
        Button(action:action) {Text(title).font(.system(size:11,weight:selected ? .medium : .regular)).frame(maxWidth:.infinity).padding(.vertical,7).foregroundStyle(selected ? Palette.ink : Palette.secondary).background(selected ? Palette.card : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())}.buttonStyle(.plain)
    }
    private var overviewContent: some View {
        VStack(spacing:13) { ForEach(PlanLevel.allCases) {level in section(level)} }
    }
    private func section(_ level: PlanLevel) -> some View {
        let items = store.items(level:level,today:false,query:query,completed:showCompleted)
        let openCount = store.plans.filter {$0.level == level && !$0.completed}.count
        return VStack(alignment:.leading,spacing:0) {
            HStack(spacing:9) {
                Image(systemName:level.symbol).font(.system(size:13,weight:.medium)).foregroundStyle(level.color).frame(width:27,height:27).background(level.color.opacity(0.08),in:RoundedRectangle(cornerRadius:8))
                Button {if collapsed.contains(level) {collapsed.remove(level)} else {collapsed.insert(level)}} label:{
                    HStack(spacing:7) {Text(level.title).font(.system(size:12,weight:.semibold)); Text(String(openCount)).font(.system(size:10,design:.rounded)).foregroundStyle(Palette.secondary); Image(systemName:collapsed.contains(level) ? "chevron.right" : "chevron.down").font(.system(size:7)).foregroundStyle(Palette.secondary.opacity(0.6))}
                }.buttonStyle(.plain)
                Spacer()
                Button {route = SheetRoute(level:level)} label:{Image(systemName:"plus").font(.system(size:12)).foregroundStyle(Palette.secondary).frame(width:23,height:25).contentShape(Rectangle())}.buttonStyle(.plain).help("添加\(level.title)")
            }.padding(.horizontal,13).padding(.top,12).padding(.bottom,8)
            if !collapsed.contains(level) {
                if items.isEmpty {
                    Button {route = SheetRoute(level:level)} label:{HStack(spacing:5){Text("写下一件想做的事"); Image(systemName:"arrow.up.right").font(.system(size:8))}.font(.system(size:11)).foregroundStyle(Palette.secondary.opacity(0.72)).frame(maxWidth:.infinity,alignment:.leading).padding(.leading,15).padding(.bottom,15)}.buttonStyle(.plain)
                } else {
                    let displayed = expanded.contains(level) ? items : Array(items.prefix(4))
                    VStack(spacing:0) {ForEach(displayed) {plan in taskRow(plan)}}.padding(.horizontal,13)
                    if items.count > 4 {
                        Button {if expanded.contains(level) {expanded.remove(level)} else {expanded.insert(level)}} label:{Text(expanded.contains(level) ? "收起" : "查看另外 \(items.count-4) 项").font(.system(size:10)).foregroundStyle(level.color).frame(maxWidth:.infinity,alignment:.leading).padding(.leading,39).padding(.vertical,7)}.buttonStyle(.plain)
                    }
                    Color.clear.frame(height:5)
                }
            }
        }.background(Palette.card,in:RoundedRectangle(cornerRadius:14)).overlay(RoundedRectangle(cornerRadius:14).stroke(Palette.line.opacity(0.6),lineWidth:0.6))
    }
    private var todayContent: some View {
        let items = store.items(level:nil,today:true,query:query,completed:showCompleted)
        return VStack(alignment:.leading,spacing:12) {
            HStack {Text("今日清单").font(.system(size:12,weight:.semibold)); Spacer(); Text("\(items.filter{!$0.completed}.count) 件待办").font(.system(size:10)).foregroundStyle(Palette.secondary)}
            if items.isEmpty {
                VStack(spacing:12) {Image(systemName:"sun.haze").font(.system(size:34,weight:.ultraLight)).foregroundStyle(Palette.accent); Text(query.isEmpty ? "给今天留一点空间" : "没有找到相关计划").font(.system(size:14,design:.serif)); Text(query.isEmpty ? "添加日计划，或给其他计划设置到期日。" : "试试其他关键词。").font(.system(size:10)).foregroundStyle(Palette.secondary); Button("＋  写下今天的第一件事") {route = SheetRoute()}.buttonStyle(.plain).font(.system(size:11)).foregroundStyle(Palette.accent).padding(.top,6)}.frame(maxWidth:.infinity).padding(.vertical,40)
            } else {
                VStack(spacing:0) {ForEach(items) {plan in taskRow(plan,showLevel:true)}}.padding(13).background(Palette.card,in:RoundedRectangle(cornerRadius:14))
            }
        }
    }
    private func taskRow(_ plan: Plan,showLevel: Bool = false) -> some View {
        HStack(alignment:.top,spacing:9) {
            Button {store.toggle(plan)} label:{
                ZStack {Circle().stroke(plan.completed ? plan.level.color : Palette.line.opacity(1.7),lineWidth:1.2); if plan.completed {Circle().fill(plan.level.color); Image(systemName:"checkmark").font(.system(size:8,weight:.bold)).foregroundStyle(.white)}}.frame(width:15,height:15).frame(width:30,height:30).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel(plan.completed ? "重新打开：\(plan.title)" : "完成：\(plan.title)")
            VStack(alignment:.leading,spacing:5) {
                HStack(alignment:.firstTextBaseline,spacing:5) {
                    Text(plan.title).font(.system(size:12)).lineSpacing(3).strikethrough(plan.completed).foregroundStyle(plan.completed ? Palette.secondary : Palette.ink).fixedSize(horizontal:false,vertical:true)
                    if plan.important && !plan.completed {Circle().fill(Color(red:0.72,green:0.48,blue:0.33)).frame(width:4,height:4)}
                }
                if plan.due != nil || plan.parentID != nil || showLevel {
                    HStack(spacing:6) {
                        if showLevel {Text(plan.level.title).foregroundStyle(plan.level.color)}
                        if let due = plan.due {Text(dueLabel(due) + (plan.startMinute == nil ? "" : " · " + plan.timeLabel)).foregroundStyle(plan.overdue ? Color(red:0.69,green:0.40,blue:0.31) : Palette.secondary)}
                        if let parentID = plan.parentID, let parent = store.plans.first(where:{$0.id == parentID}) {Image(systemName:"arrow.turn.up.right").font(.system(size:8)); Text(parent.title).lineLimit(1)}
                    }.font(.system(size:9)).foregroundStyle(Palette.secondary)
                }
            }.padding(.vertical,7).frame(maxWidth:.infinity,minHeight:36,alignment:.leading).contentShape(Rectangle()).onTapGesture {route = SheetRoute(plan:plan,level:plan.level)}
        }.padding(.vertical,7)
        .contextMenu {
            Button("编辑计划") {route = SheetRoute(plan:plan,level:plan.level)}
            Button(plan.completed ? "设为未完成" : "标记完成") {store.toggle(plan)}
            Button(plan.important ? "取消重点" : "设为重点") {var p = plan; p.important.toggle(); _ = store.save(p)}
            Menu("移到…") {ForEach(PlanLevel.allCases) {level in Button(level.title) {store.move(plan,to:level)}.disabled(plan.level == level)}}
            Divider()
            Button("删除计划…",role:.destructive) {deleting = plan}
        }
    }
    private var footer: some View {
        HStack {
            Button {newPlan()} label:{HStack(spacing:7){Image(systemName:"plus").font(.system(size:12,weight:.medium)); Text("新计划").font(.system(size:12,weight:.medium)); Text("⌘N").font(.system(size:9)).opacity(0.5)}}.buttonStyle(.plain).foregroundStyle(Palette.accent)
            Spacer()
            Button {route = SheetRoute(widget:true)} label:{HStack(spacing:5){Circle().fill(store.connected ? Palette.accent : Palette.secondary.opacity(0.6)).frame(width:4,height:4); Text(store.connected ? "已连接 · 小组件" : "启用小组件"); Image(systemName:"arrow.up.right").font(.system(size:8))}.font(.system(size:10)).foregroundStyle(Palette.secondary)}.buttonStyle(.plain)
        }.padding(.horizontal,23).padding(.vertical,17).background(Palette.background).overlay(alignment:.top) {Rectangle().fill(Palette.line.opacity(0.8)).frame(height:0.6).padding(.horizontal,22)}
    }
    private func dueLabel(_ date: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(date) {return "今天"}
        if cal.isDateInTomorrow(date) {return "明天"}
        return (cal.component(.year,from:date) == cal.component(.year,from:Date()) ? date.formatted(.dateTime.month().day()) : date.formatted(.dateTime.year().month().day())) + (cal.startOfDay(for:date) < cal.startOfDay(for:Date()) ? " · 已逾期" : "")
    }
}

struct PlanEditor: View {
    @ObservedObject var store: PlanStore
    let original: Plan?
    let initialLevel: PlanLevel
    var initialDate: Date? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var level = PlanLevel.day
    @State private var notes = ""
    @State private var hasDue = true
    @State private var due = Date()
    @State private var hasTime = false
    @State private var hasEnd = false
    @State private var startTime = Calendar.current.date(bySettingHour:9,minute:0,second:0,of:Date())!
    @State private var endTime = Calendar.current.date(bySettingHour:10,minute:0,second:0,of:Date())!
    private var minuteStart: Int { Calendar.current.component(.hour,from:startTime)*60 + Calendar.current.component(.minute,from:startTime) }
    private var minuteEnd: Int { Calendar.current.component(.hour,from:endTime)*60 + Calendar.current.component(.minute,from:endTime) }
    private var invalidTime: Bool { hasDue && hasTime && hasEnd && minuteEnd <= minuteStart }
    @State private var important = false
    @State private var parentID = ""
    @FocusState private var titleFocused: Bool
    var body: some View {
        VStack(alignment:.leading,spacing:19) {
            HStack {Text(original == nil ? "写下一件想做的事" : "编辑计划").font(.system(size:19,weight:.medium,design:.serif)); Spacer(); Button {dismiss()} label:{Image(systemName:"xmark")}.buttonStyle(.plain).foregroundStyle(Palette.secondary)}
            TextField("计划内容",text:$title,axis:.vertical).font(.system(size:15)).lineLimit(2...4).textFieldStyle(.plain).focused($titleFocused).padding(13).background(Palette.card,in:RoundedRectangle(cornerRadius:10))
            VStack(alignment:.leading,spacing:15) {
                Picker("所属周期",selection:$level) {ForEach(PlanLevel.allCases) {Text($0.title).tag($0)}}
                Toggle("设置计划日期",isOn:$hasDue).toggleStyle(.switch).controlSize(.small)
                if hasDue {
                    DatePicker("计划日期",selection:$due,displayedComponents:.date).datePickerStyle(.field)
                    Toggle("设置具体时间",isOn:$hasTime).toggleStyle(.switch).controlSize(.small)
                    if hasTime {
                        DatePicker("开始时间",selection:$startTime,displayedComponents:.hourAndMinute).datePickerStyle(.field)
                        Toggle("设置结束时间",isOn:$hasEnd).toggleStyle(.switch).controlSize(.small)
                        if hasEnd { DatePicker("结束时间",selection:$endTime,displayedComponents:.hourAndMinute).datePickerStyle(.field) }
                        if invalidTime { Text("结束时间需晚于开始时间（同一天）。").font(.system(size:10)).foregroundStyle(.red) }
                    }
                }
                Toggle("标为重点",isOn:$important).toggleStyle(.switch).controlSize(.small)
                let parents = store.plans.filter {$0.level.rank < level.rank && $0.id != original?.id && (!$0.completed || $0.id == parentID)}
                if !parents.isEmpty {
                    Picker("关联目标",selection:$parentID) {Text("不关联").tag(""); ForEach(parents) {Text("\($0.level.title) · \($0.title)").tag($0.id)}}
                }
            }.font(.system(size:12))
            VStack(alignment:.leading,spacing:7) {Text("备注").font(.system(size:11)).foregroundStyle(Palette.secondary); TextEditor(text:$notes).font(.system(size:12)).scrollContentBackground(.hidden).frame(height:68).padding(8).background(Palette.card,in:RoundedRectangle(cornerRadius:10))}
            HStack {Text(level.subtitle).font(.system(size:10)).foregroundStyle(Palette.secondary); Spacer(); Button("取消") {dismiss()}.keyboardShortcut(.cancelAction); Button("保存计划") {save()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.accent).disabled(title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || invalidTime)}
        }.padding(25).frame(width:360).background(Palette.background).foregroundStyle(Palette.ink)
        .onAppear {
            if let p = original {
                title = p.title; level = p.level; notes = p.notes; hasDue = p.due != nil; due = p.due ?? Date(); important = p.important; parentID = p.parentID ?? ""
                hasTime = p.startMinute != nil; hasEnd = p.endMinute != nil
                if let start = p.startMinute {startTime = Calendar.current.date(bySettingHour:start/60,minute:start%60,second:0,of:due)!}
                if let end = p.endMinute {endTime = Calendar.current.date(bySettingHour:end/60,minute:end%60,second:0,of:due)!}
            } else {level = initialLevel; hasDue = initialDate != nil || initialLevel.defaultDate() != nil; due = initialDate ?? initialLevel.defaultDate() ?? Date()}
            titleFocused = true
        }
        .onChange(of:level) {_,new in if let parent = store.plans.first(where:{$0.id == parentID}), parent.level.rank >= new.rank {parentID = ""}}
    }
    private func save() {
        var plan = original ?? Plan(title:title,level:level)
        plan.title = title; plan.level = level; plan.notes = notes; plan.due = hasDue ? Calendar.current.startOfDay(for:due) : nil; plan.important = important; plan.parentID = parentID.isEmpty ? nil : parentID
        plan.startMinute = hasDue && hasTime ? minuteStart : nil
        plan.endMinute = hasDue && hasTime && hasEnd ? minuteEnd : nil
        if store.save(plan) {dismiss()}
    }
}

struct WidgetHelp: View {
    @ObservedObject var store: PlanStore
    @Environment(\.dismiss) private var dismiss
    @State private var showDisconnect = false
    var body: some View {
        VStack(alignment:.leading,spacing:19) {
            HStack {Text("把计划放在桌面上").font(.system(size:20,weight:.medium,design:.serif)); Spacer(); Button {dismiss()} label:{Image(systemName:"xmark")}.buttonStyle(.plain)}
            Text("规划通过系统「提醒事项」提供真正的桌面小组件。连接后，两边的内容和完成状态会同步。").font(.system(size:12)).foregroundStyle(Palette.secondary).lineSpacing(5)
            VStack(alignment:.leading,spacing:13) {
                step("1","连接提醒事项","首次连接时，允许「规划」访问提醒事项。")
                step("2","添加小组件","右键桌面空白处 → 编辑小组件 → 提醒事项。")
                step("3","选择计划列表","添加小组件后，右键 → 编辑小组件 → 选择「规划 · 日计划」等列表；已有的「留白」列表也可继续使用。")
                step("4","摆在桌面左侧","按需添加四个列表；小组件的外观由 macOS 提供。")
            }.padding(16).background(Palette.card,in:RoundedRectangle(cornerRadius:13))
            Text("大周期 / 小周期由你按项目划分，月计划按月份设到期日。「今天」包含已到期与逾期事项。关联目标保存在本机，小组件中显示事项内容与完成状态。").font(.system(size:10)).foregroundStyle(Palette.secondary).lineSpacing(4)
            if store.connected {
                HStack {Label("已连接，四个列表已就绪",systemImage:"checkmark.circle.fill").font(.system(size:11)).foregroundStyle(Palette.accent); Spacer(); Button("刷新") {Task {await store.refresh()}}}
                HStack {Button("打开提醒事项") {NSWorkspace.shared.open(URL(fileURLWithPath:"/System/Applications/Reminders.app"))}; Button("修复连接") {Task {await store.connect()}}; Spacer(); Button("断开") {showDisconnect = true}.foregroundStyle(Palette.secondary)}.font(.system(size:11))
            } else {
                Button {Task {await store.connect()}} label:{Text("连接提醒事项，启用小组件").frame(maxWidth:.infinity).padding(.vertical,5)}.buttonStyle(.borderedProminent).tint(Palette.accent)
                Text("也可以先关闭此页，直接使用本地计划。连接时会导入现有计划。").font(.system(size:10)).foregroundStyle(Palette.secondary)
            }
            HStack {Spacer(); Button("完成") {dismiss()}.keyboardShortcut(.cancelAction)}
        }.padding(25).frame(width:380).background(Palette.background).foregroundStyle(Palette.ink)
        .confirmationDialog("切换为本地模式？",isPresented:$showDisconnect,titleVisibility:.visible) {Button("断开连接") {store.disconnect()}; Button("取消",role:.cancel){}} message:{Text("列表会留在提醒事项中。断开期间的本地修改会在重新连接时同步；同一事项两边都改动时，以本地修改为准。")}
    }
    private func step(_ number: String,_ title: String,_ text: String) -> some View {
        HStack(alignment:.top,spacing:11) {Text(number).font(.system(size:10,weight:.medium,design:.rounded)).foregroundStyle(Palette.accent).frame(width:20,height:20).background(Palette.accent.opacity(0.08),in:Circle()); VStack(alignment:.leading,spacing:4) {Text(title).font(.system(size:12,weight:.medium)); Text(text).font(.system(size:11)).foregroundStyle(Palette.secondary).lineSpacing(3)}}
    }
}

struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ view: NSView,context: Context) {}
    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool {true}
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {true}
        override func mouseDown(with event: NSEvent) {window?.performDrag(with:event)}
    }
}

extension Notification.Name {
    static let liubaiDesktopChart = Notification.Name("LiubaiDesktopChart")
    static let liubaiManagementDelete = Notification.Name("LiubaiManagementDelete")
    static let liubaiDraftDirty = Notification.Name("LiubaiDraftDirty")
    static let liubaiManagementSearch = Notification.Name("LiubaiManagementSearch")
    static let liubaiManagementQuickAdd = Notification.Name("LiubaiManagementQuickAdd")
    static let liubaiQuickAdd = Notification.Name("LiubaiQuickAdd")
    static let liubaiWidgets = Notification.Name("LiubaiWidgets")
    static let liubaiWindowMode = Notification.Name("LiubaiWindowMode")
    static let liubaiToggleCompleted = Notification.Name("LiubaiToggleCompleted")
    static let liubaiCalendarMode = Notification.Name("LiubaiCalendarMode")
    static let liubaiCompact = Notification.Name("LiubaiCompact")
    static let liubaiSnap = Notification.Name("LiubaiSnap")
}
