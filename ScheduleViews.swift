import SwiftUI

struct PlanScheduleForm: View {
    @Binding var plan: Plan
    @State private var showStartCalendar = false
    @State private var showEndCalendar = false
    private var intervalMode: Bool {plan.level.supportsInterval}
    var body: some View {
        VStack(alignment:.leading,spacing:11) {
            if intervalMode {
                Toggle("设置计划时间区间",isOn:Binding(get:{plan.interval != nil},set:{enabled in
                    if enabled {
                        let start = plan.due ?? Calendar.current.startOfDay(for:Date())
                        plan.interval = PlanInterval(start:PlanEndpoint(date:start),end:PlanEndpoint(date:PlanDates.adding(plan.level == .long ? 90 : 7,to:start)))
                    } else {plan.interval = nil}
                })).toggleStyle(.switch).controlSize(.small)
                if plan.interval != nil {
                    endpoint(title:"开始",isStart:true,showCalendar:$showStartCalendar)
                    endpoint(title:"结束",isStart:false,showCalendar:$showEndCalendar)
                    if let message = plan.interval?.validationMessage {Text(message).font(.system(size:10)).foregroundStyle(.red)}
                    Text("两端可分别选择日期或文字。时间区间保留在目标分类中，不会展开到每日清单、周历或月历。文字条件不会自动换算成日期。")
                        .font(.system(size:10)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
                } else {
                    Toggle("设置计划日期",isOn:Binding(get:{plan.due != nil},set:{plan.due = $0 ? Calendar.current.startOfDay(for:Date()) : nil})).toggleStyle(.switch).controlSize(.small)
                    if plan.due != nil {DatePicker("计划日期",selection:dateBinding,displayedComponents:.date).datePickerStyle(.field)}
                }
            } else {
                HStack {
                    Text("计划日期").font(.system(size:11,weight:.medium)).foregroundStyle(Palette.secondary); Spacer()
                    Button("今天") {plan.due = PlanDates.calendar.startOfDay(for:Date())}.buttonStyle(.plain)
                    Button("明天") {plan.due = PlanDates.adding(1,to:Date())}.buttonStyle(.plain)
                    Button("清除") {plan.due = nil; plan.startMinute = nil; plan.endMinute = nil; plan.repetition = nil; plan.autoCarryover = nil}.buttonStyle(.plain).disabled(plan.due == nil)
                }.font(.system(size:10)).foregroundStyle(Palette.accent)
                if plan.due != nil {DatePicker("日期",selection:dateBinding,displayedComponents:.date).datePickerStyle(.field)}
                else {Text("未排期 · 不会显示在周历和月历中").font(.system(size:10)).foregroundStyle(Palette.secondary)}
                Picker("时间安排",selection:timing) {Text("全天").tag(0); Text("开始时间").tag(1); Text("时间段").tag(2)}
                if plan.startMinute != nil {DatePicker("开始时间",selection:timeBinding(end:false),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
                if plan.endMinute != nil {DatePicker("结束时间",selection:timeBinding(end:true),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
                if !plan.hasValidTime {Text("结束时间须晚于开始时间，且在同一天。") .font(.system(size:10)).foregroundStyle(.red)}
                if plan.level == .day {
                    Divider()
                    Toggle("未完成自动延续到次日",isOn:Binding(get:{plan.carriesForward},set:{enabled in
                        plan.autoCarryover = enabled
                        if enabled && plan.due == nil {plan.due = PlanDates.calendar.startOfDay(for:Date())}
                    })).toggleStyle(.switch).controlSize(.small)
                    Text(plan.carriesForward ? "未完成时继续显示在当天的清单和日、周、月图表中，完成后停止延续。保留原计划日期和时间，不会复制新事项。" : "关闭后只按所选日期安排，不会自动延续。未排期的日计划仍保留在今日清单中。")
                        .font(.system(size:10)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
                }
                if plan.level.supportsRepeat {repeatControls}
            }
        }.onChange(of:plan.level) {_,_ in plan.normalizeSchedule()}
    }
    private var repeatControls: some View {
        VStack(alignment:.leading,spacing:10) {
            Divider()
            Toggle(plan.level == .week ? "固定重复 · 每周" : "固定重复 · 每月",isOn:Binding(get:{plan.activeRepeat != nil},set:{enabled in
                if enabled {
                    plan.due = plan.due ?? PlanDates.calendar.startOfDay(for:Date())
                    plan.completed = false; plan.completedAt = nil
                    plan.repetition = PlanRepeat(frequency:plan.level == .week ? .weekly : .monthly,weekdays:[PlanDates.calendar.component(.weekday,from:plan.due!)])
                } else {plan.repetition = nil}
            })).toggleStyle(.switch).controlSize(.small)
            if let rule = plan.activeRepeat {
                if rule.frequency == .weekly {
                    Text("每周重复的星期（可多选）").font(.system(size:10)).foregroundStyle(Palette.secondary)
                    HStack(spacing:4) {
                        ForEach([2,3,4,5,6,7,1],id:\.self) {day in
                            let selected = rule.weekdays.contains(day)
                            Button {
                                plan.repetition?.weekdays = selected ? rule.weekdays.filter {$0 != day} : rule.weekdays + [day]
                            } label:{Text([2:"一",3:"二",4:"三",5:"四",6:"五",7:"六",1:"日"][day]!).font(.system(size:11,weight:.medium)).frame(maxWidth:.infinity,minHeight:34).background(selected ? Palette.accent.opacity(0.16) : Palette.card,in:RoundedRectangle(cornerRadius:7)).contentShape(Rectangle())}
                                .buttonStyle(.plain).foregroundStyle(selected ? Palette.accent : Palette.secondary)
                                .accessibilityLabel("周" + [2:"一",3:"二",4:"三",5:"四",6:"五",7:"六",1:"日"][day]! + (selected ? "，已选择" : "，未选择"))
                        }
                    }
                } else if let due = plan.due {
                    Text("每月 \(PlanDates.calendar.component(.day,from:due)) 日重复；当月没有这一天时，安排在月末。").font(.system(size:10)).foregroundStyle(Palette.secondary)
                }
                Toggle("设置重复截止日期",isOn:Binding(get:{plan.repetition?.until != nil},set:{enabled in plan.repetition?.until = enabled ? PlanDates.adding(90,to:plan.due ?? Date()) : nil})).toggleStyle(.checkbox)
                if rule.until != nil {
                    DatePicker("重复至",selection:Binding(get:{plan.repetition?.until ?? Date()},set:{plan.repetition?.until = PlanDates.calendar.startOfDay(for:$0)}),displayedComponents:.date).datePickerStyle(.field)
                }
                Text("从计划日期开始重复。每次单独勾选完成；修改内容、时间或删除会作用于整组固定计划。").font(.system(size:10)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
                if let message = plan.repeatValidation {Text(message).font(.system(size:10)).foregroundStyle(.red)}
            } else {
                Text("关闭时只显示一次；打开后会自动显示在后续周历、月历和每日清单中。").font(.system(size:10)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
            }
        }
    }
    @ViewBuilder private func endpoint(title:String,isStart:Bool,showCalendar:Binding<Bool>) -> some View {
        if plan.interval != nil {
            let input = Binding<PlanEndpoint.Input>(get:{isStart ? plan.interval!.start.input : plan.interval!.end.input},set:{value in updateEndpoint(isStart) {$0.input = value}})
            VStack(alignment:.leading,spacing:7) {
                HStack {
                    Text(title).font(.system(size:11,weight:.medium)).foregroundStyle(Palette.secondary)
                    Spacer()
                    Picker(title+"输入方式",selection:input) {Text("日期").tag(PlanEndpoint.Input.date); Text("文字").tag(PlanEndpoint.Input.text)}.pickerStyle(.segmented).frame(width:126)
                }
                if input.wrappedValue == .date {
                    HStack(spacing:7) {
                        DatePicker(title,selection:Binding(get:{isStart ? plan.interval!.start.date : plan.interval!.end.date},set:{date in updateEndpoint(isStart) {$0.date = PlanDates.calendar.startOfDay(for:date)}}),displayedComponents:.date).datePickerStyle(.field).labelsHidden()
                        Button {showCalendar.wrappedValue.toggle()} label:{Image(systemName:"calendar").frame(width:30,height:30).contentShape(Rectangle())}.buttonStyle(.bordered).help("打开日历选择日期")
                            .popover(isPresented:showCalendar,arrowEdge:.bottom) {DatePicker(title,selection:Binding(get:{isStart ? plan.interval!.start.date : plan.interval!.end.date},set:{date in updateEndpoint(isStart) {$0.date = PlanDates.calendar.startOfDay(for:date)}}),displayedComponents:.date).datePickerStyle(.graphical).padding(10)}
                    }
                } else {
                    TextField(isStart ? "例如：项目启动后" : "例如：第一阶段完成前",text:Binding(get:{isStart ? plan.interval!.start.text : plan.interval!.end.text},set:{text in updateEndpoint(isStart) {$0.text = text}})).textFieldStyle(.roundedBorder)
                }
            }
        }
    }
    private func updateEndpoint(_ start:Bool,_ edit:(inout PlanEndpoint)->Void) {
        guard var interval = plan.interval else {return}
        if start {edit(&interval.start)} else {edit(&interval.end)}
        plan.interval = interval
        plan.normalizeSchedule()
    }
    private var dateBinding: Binding<Date> {Binding(get:{plan.due ?? Date()},set:{plan.due = PlanDates.calendar.startOfDay(for:$0)})}
    private var timing: Binding<Int> {Binding(get:{plan.startMinute == nil ? 0 : plan.endMinute == nil ? 1 : 2},set:{mode in
        if mode == 0 {plan.startMinute = nil; plan.endMinute = nil}
        else {plan.due = plan.due ?? PlanDates.calendar.startOfDay(for:Date()); plan.startMinute = plan.startMinute ?? 540; plan.endMinute = mode == 2 ? (plan.endMinute ?? min(1439,plan.startMinute!+60)) : nil}
    })}
    private func timeBinding(end:Bool) -> Binding<Date> {Binding(get:{let m = (end ? plan.endMinute : plan.startMinute) ?? (end ? 600 : 540); return Calendar.current.date(bySettingHour:m/60,minute:m%60,second:0,of:plan.due ?? Date())!},set:{date in let m = Calendar.current.component(.hour,from:date)*60+Calendar.current.component(.minute,from:date); if end {plan.endMinute = m} else {plan.startMinute = m}})}
}
