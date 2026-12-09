import SwiftUI

enum PlannerScope: String, CaseIterable, Identifiable {
    case overview = "全部计划", today = "今天", week = "周视图", month = "月视图", manage = "管理"
    var id: String {rawValue}
    var isCalendar: Bool {self == .week || self == .month}
    var isWide: Bool {isCalendar || self == .manage}
    var heading: String {
        switch self {
        case .overview: return "让每一步，都有方向。"
        case .today: return "今天，慢慢来。"
        case .week: return "一周有安排，做事有节奏。"
        case .month: return "把想做的事，放进日子里。"
        case .manage: return "把计划整理得顺手。"
        }
    }
}

private struct CalendarDay: Identifiable { var date: Date; var id: Date {date} }

struct PlannerCalendar: View {
    @ObservedObject private var appearance = AppearanceStore.shared
    @ObservedObject var store: PlanStore
    let scope: PlannerScope
    let query: String
    @Binding var showCompleted: Bool
    let viewportHeight: CGFloat
    let edit: (Plan) -> Void
    let add: (Date) -> Void
    @State private var anchor = Date()
    @State private var followCurrent = true
    @State private var selectedDay: CalendarDay?
    private let weekdays = ["周一","周二","周三","周四","周五","周六","周日"]
    private var cal: Calendar {PlanDates.calendar}
    private var days: [Date] {scope == .week ? PlanDates.week(anchor) : PlanDates.month(anchor)}
    private var cellHeight: CGFloat {max(94,(viewportHeight - 147)/CGFloat(days.count/7) - 1)}
    private var cellLimit: Int {cellHeight >= 184 ? 3 : cellHeight >= 148 ? 2 : 1}
    private var periodTitle: String {
        if scope == .month {return anchor.formatted(.dateTime.year().month(.wide))}
        let week = PlanDates.week(anchor)
        let format = Date.FormatStyle.dateTime.year().month().day().locale(Locale(identifier:"zh_CN"))
        return week[0].formatted(format) + " — " + week[6].formatted(format)
    }
    private func items(_ date: Date) -> [Plan] {PlanDates.items(store.plans,on:date,query:query,completed:showCompleted)}
    private func shift(_ step: Int) {
        followCurrent = false
        if scope == .week {anchor = PlanDates.adding(step*7,to:anchor)}
        else {anchor = cal.date(byAdding:.month,value:step,to:cal.dateInterval(of:.month,for:anchor)!.start)!}
    }
    var body: some View {
        VStack(alignment:.leading,spacing:14) {
            navigation
            if scope == .week {weekGrid} else {monthGrid}
            HStack(spacing:14) {
                ForEach(PlanLevel.allCases.filter(\.isDailySchedule)) {level in
                    HStack(spacing:4) {Circle().fill(level.color).frame(width:5,height:5); Text(level.title)}
                }
                Spacer()
                Toggle("显示已完成",isOn:$showCompleted).toggleStyle(.checkbox)
            }.font(.system(size:10)).foregroundStyle(Palette.secondary)
            let undated = store.plans.filter {!$0.completed && $0.level.isDailySchedule && !$0.hasCalendarDate}.count
            Text("按计划日期排列 · 全天事项在前，具体时间在后" + (undated > 0 ? " · 另有 \(undated) 项未设日期，可在「全部计划」中安排。" : " · 点击日期添加，点击事项编辑。"))
                .font(.system(size:10)).foregroundStyle(Palette.secondary).lineSpacing(4)
        }
        .sheet(item:$selectedDay) {day in dayDetail(day.date)}
        .onReceive(store.objectWillChange) {_ in
            if followCurrent && !cal.isDateInToday(anchor) {anchor = Date()}
        }
    }
    private var navigation: some View {
        HStack(spacing:12) {
            Text(periodTitle).font(.system(size:17,weight:.medium,design:.serif))
            Spacer()
            Text("\(Set(days.filter {scope == .week || cal.isDate($0,equalTo:anchor,toGranularity:.month)}.flatMap {items($0).map(\.id)}).count) 项" + (query.isEmpty ? "计划" : "匹配"))
                .font(.system(size:10)).foregroundStyle(Palette.secondary)
            Button {shift(-1)} label:{Image(systemName:"chevron.left").frame(width:32,height:32).contentShape(Rectangle())}
                .help(scope == .week ? "上一周" : "上个月").accessibilityLabel(scope == .week ? "上一周" : "上个月")
            Button {anchor = Date(); followCurrent = true} label:{Text(scope == .week ? "本周" : "本月").padding(.horizontal,8).frame(height:32).contentShape(Rectangle())}
            Button {shift(1)} label:{Image(systemName:"chevron.right").frame(width:32,height:32).contentShape(Rectangle())}
                .help(scope == .week ? "下一周" : "下个月").accessibilityLabel(scope == .week ? "下一周" : "下个月")
        }.buttonStyle(.plain)
    }
    private var weekGrid: some View {
        HStack(alignment:.top,spacing:8) {
            ForEach(Array(days.enumerated()),id:\.element) {index,date in
                weekColumn(date,index:index)
            }
        }.fixedSize(horizontal:false,vertical:true)
    }
    private func weekColumn(_ date: Date,index: Int) -> some View {
        let plans = items(date)
        let isToday = cal.isDateInToday(date)
        return VStack(alignment:.leading,spacing:12) {
            VStack(alignment:.leading,spacing:6) {
                HStack {Text(weekdays[index]).font(.system(size:11,weight:.medium)); Spacer(); plus(date)}
                HStack(alignment:.firstTextBaseline,spacing:4) {
                    Text("\(cal.component(.day,from:date))").font(.system(size:25,weight:.light,design:.rounded))
                    Text("\(cal.component(.month,from:date))月").font(.system(size:9)).foregroundStyle(Palette.secondary)
                    Spacer(minLength:0)
                    if isToday {Circle().fill(Palette.accent).frame(width:5,height:5)}
                }
            }.foregroundStyle(isToday ? Palette.accent : Palette.ink)
            Rectangle().fill(Palette.line).frame(height:0.6)
            if plans.isEmpty {
                Button {add(date)} label:{Text(query.isEmpty ? "留一点空白\n＋ 添加计划" : "无匹配计划").font(.system(size:10)).lineSpacing(7).foregroundStyle(Palette.secondary.opacity(0.8)).frame(maxWidth:.infinity,minHeight:65,alignment:.topLeading).contentShape(Rectangle())}.buttonStyle(.plain)
            } else {
                ForEach(plans) {plan in calendarTask(plan,compact:false)}
            }
            Spacer(minLength:12)
        }.padding(11).frame(maxWidth:.infinity,minHeight:350,alignment:.topLeading)
            .background {
                Button {selectedDay = CalendarDay(date:date)} label:{RoundedRectangle(cornerRadius:12).fill(isToday ? Palette.accent.opacity(0.045) : Palette.card).contentShape(Rectangle())}
                    .buttonStyle(.plain).accessibilityLabel("查看这一天：" + date.formatted(.dateTime.month().day()))
            }
            .overlay(RoundedRectangle(cornerRadius:12).stroke(isToday ? Palette.accent.opacity(0.45) : Palette.line.opacity(0.7),lineWidth:0.7).allowsHitTesting(false))
    }
    private var monthGrid: some View {
        VStack(spacing:0) {
            HStack(spacing:0) {
                ForEach(0..<7,id:\.self) {index in Text(weekdays[index]).font(.system(size:11,weight:.medium)).foregroundStyle(Palette.secondary).frame(maxWidth:.infinity).padding(.vertical,11)}
            }
            Grid(horizontalSpacing:1,verticalSpacing:1) {
                ForEach(0..<(days.count/7),id:\.self) {row in
                    GridRow {
                        ForEach(0..<7,id:\.self) {column in monthCell(days[row*7+column])}
                    }
                }
            }.padding(1).background(Palette.line.opacity(0.7))
                .clipShape(RoundedRectangle(cornerRadius:12))
        }
    }
    private func monthCell(_ date: Date) -> some View {
        let plans = items(date)
        let isToday = cal.isDateInToday(date)
        let inMonth = cal.isDate(date,equalTo:anchor,toGranularity:.month)
        return VStack(alignment:.leading,spacing:3) {
            HStack(spacing:3) {
                Button {selectedDay = CalendarDay(date:date)} label:{
                    Text("\(cal.component(.day,from:date))").font(.system(size:12,weight:isToday ? .semibold : .regular,design:.rounded))
                        .foregroundStyle(isToday ? .white : inMonth ? Palette.ink : Palette.secondary)
                        .frame(width:23,height:23).background(isToday ? Palette.accent : .clear,in:Circle()).frame(minWidth:30,minHeight:30).contentShape(Rectangle())
                }.buttonStyle(.plain).help("查看 \(date.formatted(.dateTime.month().day())) 的计划")
                if plans.count > cellLimit {Text("\(plans.count)项").font(.system(size:8)).foregroundStyle(Palette.secondary)}
                Spacer(minLength:0)
                plus(date)
            }
            ForEach(Array(plans.prefix(cellLimit))) {plan in calendarTask(plan,compact:true)}
            if plans.count > cellLimit && cellHeight >= 126 {
                Button {selectedDay = CalendarDay(date:date)} label:{Text("还有 \(plans.count-cellLimit) 项 · 展开").font(.system(size:9)).foregroundStyle(Palette.accent).frame(maxWidth:.infinity,minHeight:24,alignment:.leading).contentShape(Rectangle())}.buttonStyle(.plain)
            }
            Spacer(minLength:0)
        }.padding(6).frame(maxWidth:.infinity,alignment:.topLeading).frame(height:cellHeight,alignment:.top)
            .background {
                Button {selectedDay = CalendarDay(date:date)} label:{
                    Rectangle().fill(isToday ? Palette.accent.opacity(0.035) : inMonth ? Palette.card : Palette.background).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("查看这一天：" + date.formatted(.dateTime.month().day()))
            }
    }
    private func plus(_ date: Date) -> some View {
        Button {add(date)} label:{Image(systemName:"plus").font(.system(size:10)).foregroundStyle(Palette.secondary).frame(width:30,height:30).contentShape(Rectangle())}
            .buttonStyle(.plain).help("添加 \(date.formatted(.dateTime.month().day())) 的计划")
            .accessibilityLabel("添加 \(date.formatted(.dateTime.month().day())) 的计划")
    }
    private func calendarTask(_ plan: Plan,compact: Bool) -> some View {
        HStack(alignment:.top,spacing:5) {
            Button {store.toggle(plan)} label:{Image(systemName:plan.completed ? "checkmark.circle.fill" : "circle").font(.system(size:12)).foregroundStyle(plan.level.color).frame(width:26,height:compact ? 26 : 30).contentShape(Rectangle())}
                .buttonStyle(.plain).accessibilityLabel(plan.completed ? "重新打开：\(plan.title)" : "完成：\(plan.title)")
            Button {openEditor(plan)} label:{
                Group {
                    if compact {
                        HStack(spacing:4) {
                            Text(plan.startMinute.map {String(format:"%02d:%02d",$0/60,$0%60)} ?? "全天")
                                .font(.system(size:8,weight:.medium,design:.rounded)).foregroundStyle(plan.level.color).fixedSize()
                            Text((plan.important ? "★ " : "") + plan.title).font(.system(size:10)).lineLimit(1)
                                .strikethrough(plan.completed).foregroundStyle(plan.completed ? Palette.secondary : Palette.ink)
                        }
                    } else {
                        VStack(alignment:.leading,spacing:4) {
                            HStack(spacing:3) {
                                Text(plan.calendarTimeLabel).font(.system(size:10,weight:.medium,design:.rounded)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                                if plan.important {Image(systemName:"star.fill").font(.system(size:7))}
                            }.foregroundStyle(plan.level.color)
                            Text(plan.title).font(.system(size:11)).foregroundStyle(plan.completed ? Palette.secondary : Palette.ink)
                                .strikethrough(plan.completed).lineLimit(5).multilineTextAlignment(.leading)
                            Text(plan.level.title).font(.system(size:8)).foregroundStyle(Palette.secondary)
                        }
                    }
                }.padding(.vertical,compact ? 2 : 4).frame(maxWidth:.infinity,minHeight:compact ? 26 : 30,alignment:.leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help(plan.calendarTimeLabel + " · " + plan.title + (plan.notes.isEmpty ? "" : "\n" + plan.notes))
        }.padding(compact ? 0 : 7).padding(.vertical,compact ? 1 : 0)
            .background(compact ? .clear : plan.level.color.opacity(0.045),in:RoundedRectangle(cornerRadius:7))
            .opacity(plan.completed ? 0.65 : 1)
    }
    private func openEditor(_ occurrence: Plan) {
        let plan = store.plans.first(where:{$0.id == occurrence.id}) ?? occurrence
        if selectedDay != nil {
            selectedDay = nil
            DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {edit(plan)}
        } else {edit(plan)}
    }
    private func dayDetail(_ date: Date) -> some View {
        VStack(alignment:.leading,spacing:18) {
            HStack {
                VStack(alignment:.leading,spacing:5) {
                    Text(date.formatted(.dateTime.month(.wide).day().weekday(.wide))).font(.system(size:20,weight:.medium,design:.serif))
                    Text("\(items(date).count) 项计划" + (query.isEmpty ? "" : " · 当前搜索结果")).font(.system(size:11)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Button("完成") {selectedDay = nil}.keyboardShortcut(.cancelAction)
            }
            ScrollView {
                LazyVStack(spacing:12) {
                    if items(date).isEmpty {Text("这一天还留着空白。").foregroundStyle(Palette.secondary).padding(30)}
                    ForEach(items(date)) {plan in
                        calendarTask(plan,compact:false)
                    }
                }
            }.frame(minHeight:160,maxHeight:380)
            Button("＋ 添加这一天的计划") {
                selectedDay = nil
                DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {add(date)}
            }.buttonStyle(.borderedProminent).tint(Palette.accent)
        }.padding(24).frame(width:400).background(Palette.background).foregroundStyle(Palette.ink)
    }
}
