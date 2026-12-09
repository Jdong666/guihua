import SwiftUI

private enum ManagementStatus: String, CaseIterable, Identifiable {
    case open = "待完成", all = "全部状态", done = "已完成"
    var id: String {rawValue}
}
private enum ManagementDate: String, CaseIterable, Identifiable {
    case all = "全部日期", today = "今天", week = "本周", overdue = "已逾期", undated = "未排期"
    var id: String {rawValue}
}

struct PlanManagement: View {
    @ObservedObject var store: PlanStore
    @Binding var dirty: Bool
    @State private var level: PlanLevel?
    @State private var status = ManagementStatus.open
    @State private var dateFilter = ManagementDate.all
    @State private var query = ""
    @State private var checked = Set<String>()
    @State private var draft: Plan?
    @State private var baseline: Plan?
    @State private var pendingSelection: Plan?
    @State private var confirmDelete = false
    @State private var deleteIDs = Set<String>()
    @State private var showReschedule = false
    @State private var rescheduleDate = Date()
    @FocusState private var searchFocused: Bool
    @FocusState private var quickFocused: Bool
    @State private var quickTitle = ""
    @State private var quickLevel = PlanLevel.day
    @State private var quickDated = true
    @State private var quickDate = Date()
    @State private var feedback = ""
    private var hasChanges: Bool {draft != baseline}
    private var conflict: Bool {
        guard let baseline else {return false}
        return store.plans.first(where:{$0.id == baseline.id}) != baseline
    }
    private var visible: [Plan] {
        store.items(level:level,today:false,query:query,completed:true).filter {p in
            guard status == .all || (status == .done ? p.completed : !p.completed) else {return false}
            switch dateFilter {
            case .all: return true
            case .today: return p.due.map {Calendar.current.isDateInToday($0)} == true
            case .week: return p.due.map {due in PlanDates.week(Date()).contains {PlanDates.calendar.isDate($0,inSameDayAs:due)}} == true
            case .overdue: return p.overdue
            case .undated: return p.due == nil
            }
        }
    }
    private var visibleIDs: Set<String> {Set(visible.map(\.id))}
    private var deletingDraft: Bool {hasChanges && draft.map {deleteIDs.contains($0.id)} == true}
    var body: some View {
        HStack(spacing:0) {
            sidebar.frame(width:160)
            Divider().overlay(Palette.line)
            VStack(alignment:.leading,spacing:0) {
                listToolbar
                quickAdd
                if !checked.isEmpty {batchToolbar}
                ScrollView {
                    LazyVStack(spacing:2) {
                        if visible.isEmpty {
                            VStack(spacing:10) {
                                Image(systemName:"tray").font(.system(size:26)).foregroundStyle(Palette.secondary)
                                Text("这里还没有计划").font(.system(size:14,weight:.medium))
                                Text("在上方写下内容，按回车添加。\n也可以调整筛选条件。").font(.system(size:11)).foregroundStyle(Palette.secondary).multilineTextAlignment(.center)
                            }.frame(maxWidth:.infinity).padding(.top,70)
                        }
                        ForEach(visible) {p in planRow(p)}
                    }.padding(10)
                }
                HStack {
                    Text(feedback.isEmpty ? "点卡片编辑 · 方框多选 · 垃圾桶删除 · ⌘⌫ 删除所选" : feedback).lineLimit(2)
                    Spacer(minLength:0)
                    Button {store.undo(); feedback = "已撤销上次操作"} label:{Text("撤销").padding(.horizontal,10).frame(minHeight:30).contentShape(Rectangle())}.disabled(!store.canUndo || hasChanges).buttonStyle(.bordered).foregroundStyle(Palette.accent)
                }.font(.system(size:10)).foregroundStyle(Palette.secondary).padding(12)
            }.frame(minWidth:310,maxWidth:.infinity)
            Divider().overlay(Palette.line)
            inspector.frame(width:330)
        }
        .background(Palette.background)
        .confirmationDialog("有尚未保存的修改",isPresented:Binding(get:{pendingSelection != nil},set:{if !$0 {pendingSelection = nil}}),titleVisibility:.visible) {
            Button("保存并切换") {if saveDraft(), let next = pendingSelection {open(next); pendingSelection = nil}}.disabled(conflict)
            Button("放弃修改并切换",role:.destructive) {if let next = pendingSelection {open(next)}; pendingSelection = nil}
            Button("继续编辑",role:.cancel) {pendingSelection = nil}
        }
        .confirmationDialog("删除所选的 \(deleteIDs.count) 条计划？",isPresented:$confirmDelete,titleVisibility:.visible) {
            Button(deletingDraft ? "放弃修改并删除" : "删除计划",role:.destructive) {deletePlans(deleteIDs)}
            Button("取消",role:.cancel) {}
        } message:{Text(deletingDraft ? "这条计划有未保存的修改。删除会同时放弃这些修改；原计划可撤销恢复。" : "关联的下级计划会保留。删除后可撤销。")}
        .onReceive(NotificationCenter.default.publisher(for:.liubaiManagementDelete)) {_ in
            requestDelete(checked.isEmpty ? Set(draft.map {[$0.id]} ?? []) : checked)
        }
        .onReceive(NotificationCenter.default.publisher(for:.liubaiManagementSearch)) {_ in searchFocused = true}
        .onReceive(NotificationCenter.default.publisher(for:.liubaiManagementQuickAdd)) {_ in quickFocused = true}
        .onChange(of:draft) {_,_ in dirty = hasChanges}
        .onChange(of:visibleIDs) {_,ids in checked.formIntersection(ids)}
        .onChange(of:store.plans) {_,_ in
            if !hasChanges {reload()}
        }
        .onAppear {
            if (ProcessInfo.processInfo.arguments.contains("--management-preview") || Bundle.main.object(forInfoDictionaryKey:"LiubaiManagementPreview") as? Bool == true), let p = store.plans.first(where:{$0.startMinute != nil}) {open(p)}
            if ProcessInfo.processInfo.arguments.contains("--batch-preview") {checked = Set(visible.prefix(3).map(\.id))}
        }
    }
    private var sidebar: some View {
        VStack(alignment:.leading,spacing:5) {
            Text("计划管理").font(.system(size:17,weight:.medium,design:.serif)).padding(.bottom,13)
            category("所有周期",symbol:"square.grid.2x2",selected:level == nil,count:store.plans.filter{!$0.completed}.count) {level = nil}
            ForEach(PlanLevel.allCases) {l in
                category(l.title,symbol:l.symbol,selected:level == l,count:store.plans.filter{$0.level == l && !$0.completed}.count) {level = l; quickLevel = l}
            }
            Divider().padding(.vertical,14)
            Text("按日期查看").font(.system(size:10)).foregroundStyle(Palette.secondary).padding(.bottom,5)
            ForEach(ManagementDate.allCases) {d in
                Button {dateFilter = d} label:{
                    HStack {Text(d.rawValue); Spacer(); if dateFilter == d {Image(systemName:"checkmark").font(.system(size:9))}}
                        .font(.system(size:11)).padding(.vertical,8).padding(.horizontal,8).foregroundStyle(dateFilter == d ? Palette.accent : Palette.secondary)
                        .frame(maxWidth:.infinity,minHeight:34,alignment:.leading)
                        .background(dateFilter == d ? Palette.accent.opacity(0.07) : .clear,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            Spacer(minLength:10)
            Text("先筛选，再编辑。\n每天的安排会同步显示在周历和月历中。")
                .font(.system(size:10)).foregroundStyle(Palette.secondary).lineSpacing(4)
        }.padding(14).frame(maxHeight:.infinity,alignment:.top)
    }
    private func category(_ title: String,symbol: String,selected: Bool,count: Int,action:@escaping()->Void) -> some View {
        Button(action:action) {
            HStack(spacing:7) {Image(systemName:symbol).frame(width:14); Text(title); Spacer(minLength:0); Text("\(count)").font(.system(size:10)).monospacedDigit()}
                .font(.system(size:11,weight:selected ? .medium : .regular)).padding(.vertical,10).padding(.horizontal,8)
                .foregroundStyle(selected ? Palette.accent : Palette.ink)
                .background(selected ? Palette.accent.opacity(0.09) : .clear,in:RoundedRectangle(cornerRadius:8)).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    private var listToolbar: some View {
        VStack(alignment:.leading,spacing:12) {
            HStack {
                Text(level?.title ?? "所有计划").font(.system(size:17,weight:.medium,design:.serif))
                Text("\(visible.count)").font(.system(size:11)).foregroundStyle(Palette.secondary)
                Spacer()
                Picker("状态",selection:$status) {ForEach(ManagementStatus.allCases) {Text($0.rawValue).tag($0)}}.labelsHidden().frame(width:100)
            }
            HStack(spacing:7) {
                Image(systemName:"magnifyingglass").foregroundStyle(Palette.secondary)
                TextField("搜索标题或备注",text:$query).focused($searchFocused).textFieldStyle(.plain)
                if !query.isEmpty {Button {query = ""} label:{Image(systemName:"xmark.circle.fill")}.buttonStyle(.plain)}
            }.padding(9).background(Palette.card,in:RoundedRectangle(cornerRadius:8))
        }.padding(14)
    }
    private var quickAdd: some View {
        VStack(alignment:.leading,spacing:9) {
            HStack(spacing:8) {
                Image(systemName:"plus.circle").foregroundStyle(Palette.accent)
                TextField("写下一条计划，回车添加",text:$quickTitle).focused($quickFocused).textFieldStyle(.plain).onSubmit {addQuick()}
                Button("添加") {addQuick()}.buttonStyle(.borderedProminent).tint(Palette.accent)
                    .disabled(quickTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || hasChanges)
            }
            HStack(spacing:8) {
                Picker("周期",selection:$quickLevel) {ForEach(PlanLevel.allCases) {Text($0.title).tag($0)}}.labelsHidden().frame(width:110)
                Toggle("排期",isOn:$quickDated).toggleStyle(.checkbox)
                if quickDated {DatePicker("日期",selection:$quickDate,displayedComponents:.date).labelsHidden().datePickerStyle(.field)}
                Spacer(minLength:0)
            }.font(.system(size:10)).controlSize(.small)
        }.padding(11).background(Palette.card,in:RoundedRectangle(cornerRadius:9)).padding(.horizontal,12).padding(.bottom,10)
    }
    private var batchToolbar: some View {
        VStack(alignment:.leading,spacing:8) {
            HStack {
                Text("已选 \(checked.count) 项").fontWeight(.medium)
                Spacer()
                Button("全选结果") {checked = visibleIDs}
                Button("取消") {checked.removeAll()}
            }
            HStack(spacing:9) {
                Menu("完成") {
                    Button("标记完成") {perform(.complete(true))}
                    Button("设为未完成") {perform(.complete(false))}
                }
                Menu("改期") {
                    Button("今天") {perform(.reschedule(Date()))}
                    Button("明天") {perform(.reschedule(PlanDates.adding(1,to:Date())))}
                    Button("选择日期…") {showReschedule = true}
                    Button("取消日期与时间") {perform(.reschedule(nil))}
                }.popover(isPresented:$showReschedule) {
                    VStack(spacing:15) {
                        DatePicker("统一改到",selection:$rescheduleDate,displayedComponents:.date).datePickerStyle(.graphical)
                        Text("保留各计划原有的开始与结束时间。").font(.system(size:10)).foregroundStyle(Palette.secondary)
                        HStack {Button("取消") {showReschedule = false}; Button("应用到所选计划") {showReschedule = false; perform(.reschedule(rescheduleDate))}.buttonStyle(.borderedProminent).tint(Palette.accent)}
                    }.padding(18).frame(width:300)
                }
                Menu("周期") {ForEach(PlanLevel.allCases) {l in Button(l.title) {perform(.move(l))}}}
                Menu("更多") {
                    Button("设为重点") {perform(.important(true))}
                    Button("取消重点") {perform(.important(false))}
                }
            }.menuStyle(.borderlessButton).fixedSize().disabled(hasChanges)
            Button(role:.destructive) {requestDelete(checked)} label:{Label("删除所选",systemImage:"trash").padding(.vertical,6).frame(maxWidth:.infinity).contentShape(Rectangle())}
                .buttonStyle(.bordered).tint(.red)
            if hasChanges {Text("先保存或还原修改，再完成、改期或调整周期。删除仍可使用。").foregroundStyle(Palette.secondary)}
        }.font(.system(size:10)).padding(11).background(Palette.accent.opacity(0.07)).clipShape(RoundedRectangle(cornerRadius:8)).padding(.horizontal,12).padding(.bottom,8)
    }
    private func planRow(_ p: Plan) -> some View {
        HStack(alignment:.center,spacing:0) {
            Button {
                if checked.contains(p.id) {checked.remove(p.id)} else {checked.insert(p.id)}
            } label:{
                Image(systemName:checked.contains(p.id) ? "checkmark.square.fill" : "square")
                    .font(.system(size:16)).foregroundStyle(checked.contains(p.id) ? Palette.accent : Palette.secondary)
                    .frame(width:32).frame(minHeight:60).contentShape(Rectangle())
            }.buttonStyle(.plain).help("选择这条计划以批量处理").accessibilityLabel("选择：" + p.title)
                .accessibilityValue(checked.contains(p.id) ? "已选择" : "未选择")
            Button {if !hasChanges {store.toggle(p)}} label:{
                Image(systemName:p.completed ? "checkmark.circle.fill" : "circle").font(.system(size:17)).foregroundStyle(p.level.color)
                    .frame(width:32).frame(minHeight:60).contentShape(Rectangle())
            }.buttonStyle(.plain).disabled(hasChanges).help(p.completed ? "设为未完成" : "标记完成")
                .accessibilityLabel(p.completed ? "重新打开：" + p.title : "完成：" + p.title)
            Button {choose(p)} label:{
                VStack(alignment:.leading,spacing:6) {
                    HStack(alignment:.top,spacing:4) {
                        Text(p.title).font(.system(size:12,weight:.medium)).lineLimit(2).multilineTextAlignment(.leading).strikethrough(p.completed)
                        if p.important {Image(systemName:"star.fill").font(.system(size:9)).foregroundStyle(p.level.color)}
                        Spacer(minLength:0)
                    }
                    HStack(spacing:6) {
                        Text(p.level.title).foregroundStyle(p.level.color)
                        if let date = p.due {Text(date.formatted(.dateTime.month().day()) + (p.startMinute == nil ? "" : " · " + p.timeLabel)).foregroundStyle(p.overdue ? .orange : Palette.secondary)}
                        else {Text("未排期").foregroundStyle(Palette.secondary)}
                    }.font(.system(size:9))
                    if !p.notes.isEmpty {Text(p.notes).font(.system(size:10)).foregroundStyle(Palette.secondary).lineLimit(1)}
                }.padding(.vertical,12).padding(.horizontal,6).frame(maxWidth:.infinity,minHeight:60,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("编辑：" + p.title)
            Button(role:.destructive) {requestDelete([p.id])} label:{
                Image(systemName:"trash").font(.system(size:13)).foregroundStyle(Palette.secondary)
                    .frame(width:34).frame(minHeight:60).contentShape(Rectangle())
            }.buttonStyle(.plain).help("删除计划（可撤销）").accessibilityLabel("删除：" + p.title)
        }.padding(.horizontal,5)
            .background {
                Button {choose(p)} label:{RoundedRectangle(cornerRadius:8).fill(draft?.id == p.id ? Palette.accent.opacity(0.09) : Palette.card).contentShape(Rectangle())}
                    .buttonStyle(.plain).accessibilityLabel("打开计划卡片：" + p.title)
            }
            .overlay(RoundedRectangle(cornerRadius:8).stroke(draft?.id == p.id ? Palette.accent.opacity(0.4) : .clear,lineWidth:1).allowsHitTesting(false))
            .contextMenu {
                Button("编辑计划") {choose(p)}
                Button(checked.contains(p.id) ? "取消选择" : "选择计划") {if checked.contains(p.id) {checked.remove(p.id)} else {checked.insert(p.id)}}
                Divider()
                Button("删除计划",role:.destructive) {requestDelete([p.id])}
            }
    }
    @ViewBuilder private var inspector: some View {
        if let selected = draft {
            VStack(alignment:.leading,spacing:0) {
                HStack {
                    Text("计划详情").font(.system(size:16,weight:.medium,design:.serif))
                    Spacer()
                    if hasChanges {Text("未保存").font(.system(size:10)).foregroundStyle(.orange)}
                    Menu {
                        Button("复制为新计划") {if let copy = store.duplicate(selected) {open(copy); feedback = "已复制计划"}}
                    } label:{Image(systemName:"ellipsis")}.menuStyle(.borderlessButton).fixedSize().disabled(hasChanges)
                }.padding(16)
                if conflict {
                    VStack(alignment:.leading,spacing:6) {
                        Text("这条计划已在其他地方更改或移除。请先重新载入。")
                        Button("重新载入（放弃当前修改）") {reload(); feedback = "已载入最新内容"}
                    }.font(.system(size:11)).padding(12).background(Color.orange.opacity(0.08))
                }
                ScrollView {
                    PlanDetailForm(store:store,plan:Binding(get:{draft ?? selected},set:{draft = $0})).padding(16)
                }
                Divider()
                HStack {
                    Button(role:.destructive) {requestDelete([selected.id])} label:{Label("删除",systemImage:"trash")}.help("删除当前计划（⌘⌫，可撤销）")
                    Button("还原") {reload()}.disabled(!hasChanges)
                    Spacer()
                    Button("保存修改") {_ = saveDraft()}.keyboardShortcut("s",modifiers:.command).buttonStyle(.borderedProminent).tint(Palette.accent)
                        .disabled(!hasChanges || conflict || selected.title.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty || !selected.hasValidTime)
                }.controlSize(.regular).padding(14)
            }.background(Palette.card)
        } else {
            VStack(spacing:12) {
                Image(systemName:"square.and.pencil").font(.system(size:27)).foregroundStyle(Palette.accent.opacity(0.7))
                Text("选中一条计划").font(.system(size:16,weight:.medium,design:.serif))
                Text("在这里直接修改内容、日期、时间和备注。\n完成后点保存，或按 ⌘S。").font(.system(size:11)).foregroundStyle(Palette.secondary).lineSpacing(5).multilineTextAlignment(.center)
            }.frame(maxWidth:.infinity,maxHeight:.infinity).background(Palette.card)
        }
    }
    private func open(_ p: Plan) {baseline = p; draft = p; dirty = false}
    private func choose(_ p: Plan) {
        guard p.id != draft?.id else {return}
        if hasChanges {pendingSelection = p} else {open(p)}
    }
    private func reload() {
        if let id = baseline?.id, let latest = store.plans.first(where:{$0.id == id}) {open(latest)}
        else {draft = nil; baseline = nil; dirty = false}
    }
    @discardableResult private func saveDraft() -> Bool {
        guard let draft, !conflict, store.save(draft) else {return false}
        reload(); feedback = "已保存修改"; return true
    }
    private func addQuick() {
        guard !hasChanges, !quickTitle.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else {return}
        let p = Plan(title:quickTitle,level:quickLevel,due:quickDated ? Calendar.current.startOfDay(for:quickDate) : nil)
        if store.save(p) {
            quickTitle = ""; status = .open; level = nil; dateFilter = .all; query = ""
            if let saved = store.plans.first(where:{$0.id == p.id}) {open(saved)}
            feedback = "已添加；右侧可继续补充时间和备注"; quickFocused = true
        }
    }
    private func requestDelete(_ ids: Set<String>) {
        guard !ids.isEmpty, !store.busy else {return}
        deleteIDs = ids
        if ids.count > 1 || deletingDraft {confirmDelete = true} else {deletePlans(ids)}
    }
    private func deletePlans(_ ids: Set<String>) {
        guard store.applyBatch(ids:ids,action:.delete) else {return}
        if let current = draft, ids.contains(current.id) {draft = nil; baseline = nil; dirty = false}
        checked.subtract(ids)
        if !hasChanges {reload()}
        feedback = "已删除 \(ids.count) 条计划 · 点右下方撤销可恢复"
        deleteIDs.removeAll()
    }
    private func perform(_ action: PlanStore.BatchAction, ids: Set<String>? = nil) {
        guard !hasChanges else {return}
        let targets = ids ?? checked
        if store.applyBatch(ids:targets,action:action) {checked.removeAll(); reload(); feedback = "已处理 \(targets.count) 条计划，可撤销"}
    }
}

private struct PlanDetailForm: View {
    @ObservedObject var store: PlanStore
    @Binding var plan: Plan
    private var dateBinding: Binding<Date> {Binding(get:{plan.due ?? Date()},set:{plan.due = Calendar.current.startOfDay(for:$0)})}
    private var timing: Binding<Int> {
        Binding(get:{plan.startMinute == nil ? 0 : plan.endMinute == nil ? 1 : 2},set:{mode in
            if mode == 0 {plan.startMinute = nil; plan.endMinute = nil}
            else {
                if plan.due == nil {plan.due = Calendar.current.startOfDay(for:Date())}
                plan.startMinute = plan.startMinute ?? 540
                plan.endMinute = mode == 2 ? (plan.endMinute ?? min(1439,(plan.startMinute ?? 540)+60)) : nil
            }
        })
    }
    private func timeBinding(end: Bool) -> Binding<Date> {
        Binding(get:{let m = (end ? plan.endMinute : plan.startMinute) ?? (end ? 600 : 540); return Calendar.current.date(bySettingHour:m/60,minute:m%60,second:0,of:plan.due ?? Date())!},set:{date in
            let m = Calendar.current.component(.hour,from:date)*60 + Calendar.current.component(.minute,from:date)
            if end {plan.endMinute = m} else {plan.startMinute = m}
        })
    }
    var body: some View {
        VStack(alignment:.leading,spacing:12) {
            fieldLabel("计划内容")
            TextField("想完成什么？",text:$plan.title,axis:.vertical).font(.system(size:16,weight:.medium)).lineLimit(1...5).textFieldStyle(.plain)
            fieldLabel("详细内容与备注")
            TextEditor(text:$plan.notes).font(.system(size:12)).scrollContentBackground(.hidden).frame(minHeight:115).padding(8)
                .background(Palette.background,in:RoundedRectangle(cornerRadius:8))
            Toggle("已完成",isOn:Binding(get:{plan.completed},set:{plan.completed = $0; plan.completedAt = $0 ? Date() : nil})).toggleStyle(.checkbox)
            Divider()
            Picker("所属周期",selection:$plan.level) {ForEach(PlanLevel.allCases) {Text($0.title).tag($0)}}
                .onChange(of:plan.level) {_,new in
                    if let id = plan.parentID, let parent = store.plans.first(where:{$0.id == id}), parent.level.rank >= new.rank {plan.parentID = nil}
                }
            Toggle("重点计划",isOn:$plan.important).toggleStyle(.checkbox)
            Divider()
            HStack {
                fieldLabel("日期")
                Spacer()
                Button {plan.due = Calendar.current.startOfDay(for:Date())} label:{Text("今天").frame(minWidth:34,minHeight:30).contentShape(Rectangle())}
                Button {plan.due = Calendar.current.startOfDay(for:PlanDates.adding(1,to:Date()))} label:{Text("明天").frame(minWidth:34,minHeight:30).contentShape(Rectangle())}
                Button {plan.due = nil; plan.startMinute = nil; plan.endMinute = nil} label:{Text("清除").frame(minWidth:34,minHeight:30).contentShape(Rectangle())}.disabled(plan.due == nil)
            }.font(.system(size:10)).buttonStyle(.plain).foregroundStyle(Palette.accent)
            if plan.due != nil {DatePicker("计划日期",selection:dateBinding,displayedComponents:.date).datePickerStyle(.field)}
            else {Text("未排期 · 不会显示在周历和月历中").font(.system(size:10)).foregroundStyle(Palette.secondary)}
            Picker("时间安排",selection:timing) {Text("全天").tag(0); Text("开始时间").tag(1); Text("时间段").tag(2)}
            if plan.startMinute != nil {DatePicker("开始",selection:timeBinding(end:false),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
            if plan.endMinute != nil {DatePicker("结束",selection:timeBinding(end:true),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
            if !plan.hasValidTime {Text("结束时间须晚于开始时间，且在同一天。").font(.system(size:10)).foregroundStyle(.red)}
            Divider()
            let parents = store.plans.filter {$0.id != plan.id && $0.level.rank < plan.level.rank && (!$0.completed || $0.id == plan.parentID)}
            if !parents.isEmpty {
                Picker("关联目标",selection:Binding(get:{plan.parentID ?? ""},set:{plan.parentID = $0.isEmpty ? nil : $0})) {
                    Text("不关联").tag("")
                    ForEach(parents) {p in Text(p.title).tag(p.id)}
                }
            }
            if let parent = store.plans.first(where:{$0.id == plan.parentID}) {Text("向着「\(parent.title)」推进。").font(.system(size:10)).foregroundStyle(Palette.secondary)}
        }.font(.system(size:12))
    }
    private func fieldLabel(_ text: String) -> some View {Text(text).font(.system(size:11,weight:.medium)).foregroundStyle(Palette.secondary)}
}
