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
                    Text("两端可分别选择日期或文字。两端都是日期时，周历和月历会标出整个区间；文字条件不会自动换算成日期。")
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
                    Button("清除") {plan.due = nil; plan.startMinute = nil; plan.endMinute = nil}.buttonStyle(.plain).disabled(plan.due == nil)
                }.font(.system(size:10)).foregroundStyle(Palette.accent)
                if plan.due != nil {DatePicker("日期",selection:dateBinding,displayedComponents:.date).datePickerStyle(.field)}
                else {Text("未排期 · 不会显示在周历和月历中").font(.system(size:10)).foregroundStyle(Palette.secondary)}
                Picker("时间安排",selection:timing) {Text("全天").tag(0); Text("开始时间").tag(1); Text("时间段").tag(2)}
                if plan.startMinute != nil {DatePicker("开始时间",selection:timeBinding(end:false),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
                if plan.endMinute != nil {DatePicker("结束时间",selection:timeBinding(end:true),displayedComponents:.hourAndMinute).datePickerStyle(.field)}
                if !plan.hasValidTime {Text("结束时间须晚于开始时间，且在同一天。") .font(.system(size:10)).foregroundStyle(.red)}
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
