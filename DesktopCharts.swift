import AppKit
import Combine

import SwiftUI

enum DesktopChartKind: String, CaseIterable, Identifiable {
    case day, week, month
    var id: String {rawValue}
    var title: String {
        switch self {case .day:return "日计划图表"; case .week:return "周计划图表"; case .month:return "月计划图表"}
    }
    var visibleKey: String {"DesktopChart-" + rawValue + "-visible"}
    var frameKey: String {"DesktopChart-" + rawValue + "-frame"}
    var scope: PlannerScope {self == .week ? .week : .month}
    var defaultSize: NSSize {self == .day ? NSSize(width:370,height:640) : NSSize(width:1050,height:760)}
}

@MainActor
final class DesktopChartManager: NSObject, NSWindowDelegate {
    let store: PlanStore
    let preview: Bool
    private(set) var windows: [DesktopChartKind:PlanPanel] = [:]
    private var observer: NSObjectProtocol?
    private var positioned = Set<DesktopChartKind>()
    private var appearanceCancellable: AnyCancellable?
    init(store: PlanStore,preview: Bool) {
        self.store = store; self.preview = preview
        super.init()
        appearanceCancellable = AppearanceStore.shared.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async { self?.windows.values.forEach {$0.backgroundColor = NSColor(Palette.background)} }
        }
        observer = NotificationCenter.default.addObserver(forName:.liubaiDesktopChart,object:nil,queue:.main) {[weak self] note in
            MainActor.assumeIsolated {
                if let value = note.object as? String, let kind = DesktopChartKind(rawValue:value) {self?.show(kind)}
            }
        }
    }
    deinit {if let observer {NotificationCenter.default.removeObserver(observer)}}
    func restore() {
        for kind in DesktopChartKind.allCases where UserDefaults.standard.bool(forKey:kind.visibleKey) {show(kind)}
    }
    func toggle(_ kind: DesktopChartKind) {
        if windows[kind]?.isVisible == true {hide(kind)} else {show(kind)}
    }
    func show(_ kind: DesktopChartKind) {
        let window: PlanPanel
        if let existing = windows[kind] {window = existing}
        else {
            guard let screen = NSScreen.main else {return}
            let area = screen.visibleFrame.insetBy(dx:14,dy:14)
            let size = NSSize(width:min(kind.defaultSize.width,area.width),height:min(kind.defaultSize.height,area.height))
            let offset: CGFloat = kind == .day ? 0 : kind == .week ? 34 : 68
            let rect = NSRect(x:min(area.minX+offset,area.maxX-size.width),y:area.maxY-size.height-offset/2,width:size.width,height:size.height)
            window = PlanPanel(contentRect:rect,styleMask:[.titled,.closable,.resizable,.fullSizeContentView],backing:.buffered,defer:false)
            window.title = "规划 · " + kind.title; window.titleVisibility = .hidden; window.titlebarAppearsTransparent = true
            window.isMovableByWindowBackground = false; window.backgroundColor = NSColor(Palette.background)
            window.isOpaque = true; window.hasShadow = true; window.isReleasedWhenClosed = false; window.hidesOnDeactivate = false
            window.minSize = NSSize(width:min(kind == .day ? 340 : 840,area.width),height:min(480,area.height))
            window.maxSize = NSSize(width:2400,height:2000)
            for button in [NSWindow.ButtonType.closeButton,.miniaturizeButton,.zoomButton] {window.standardWindowButton(button)?.isHidden = true}
            window.collectionBehavior = [.canJoinAllSpaces,.stationary,.ignoresCycle]
            window.level = NSWindow.Level(rawValue:Int(CGWindowLevelForKey(.desktopIconWindow))+1)
            windows[kind] = window
            window.contentView = ResponsiveHostingView(rootView:DesktopChartView(store:store,kind:kind,close:{[weak self] in self?.hide(kind)})
                .environment(\.locale,Locale(identifier:"zh_CN")))
            window.setFrame(rect,display:false)
            if !preview, let value = UserDefaults.standard.string(forKey:kind.frameKey) {
                window.setFrame(Self.fittedFrame(NSRectFromString(value),within:area,minimum:window.minSize),display:false)
            }
            positioned.insert(kind); window.delegate = self
        }
        if !preview {UserDefaults.standard.set(true,forKey:kind.visibleKey)}
        // Keep it at desktop level, even when it is being added from the main window.
        window.orderFront(nil)
    }
    static func fittedFrame(_ saved: NSRect,within area: NSRect,minimum: NSSize) -> NSRect {
        guard saved.width.isFinite, saved.height.isFinite, saved.origin.x.isFinite, saved.origin.y.isFinite else {return area}
        let width = min(max(saved.width,minimum.width),area.width)
        let height = min(max(saved.height,minimum.height),area.height)
        return NSRect(x:min(max(saved.minX,area.minX),area.maxX-width),y:min(max(saved.minY,area.minY),area.maxY-height),width:width,height:height)
    }
    func hide(_ kind: DesktopChartKind) {
        windows[kind]?.orderOut(nil)
        if !preview {UserDefaults.standard.set(false,forKey:kind.visibleKey)}
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if let kind = windows.first(where:{$0.value === sender})?.key {hide(kind)}
        return false
    }
    func windowDidMove(_ notification: Notification) {saveFrame(notification)}
    func windowDidResize(_ notification: Notification) {saveFrame(notification)}
    private func saveFrame(_ notification: Notification) {
        guard !preview, let window = notification.object as? NSWindow,
              let kind = windows.first(where:{$0.value === window})?.key, positioned.contains(kind) else {return}
        UserDefaults.standard.set(NSStringFromRect(window.frame),forKey:kind.frameKey)
    }
}

struct DesktopChartView: View {
    @ObservedObject private var appearance = AppearanceStore.shared
    @ObservedObject var store: PlanStore
    let kind: DesktopChartKind
    let close: () -> Void
    @State private var route: SheetRoute?
    @State private var showCompleted = false
    @State private var day = Calendar.current.startOfDay(for:Date())
    @State private var followToday = true
    private var dayPlans: [Plan] {PlanDates.items(store.plans,on:day,query:"",completed:showCompleted)}
    var body: some View {
        VStack(spacing:0) {
            HStack(spacing:8) {
                Image(systemName:kind == .day ? "sun.max" : "calendar").foregroundStyle(Palette.accent)
                Text(kind.title).font(.system(size:13,weight:.semibold,design:.serif))
                Text("规划").font(.system(size:10)).foregroundStyle(Palette.secondary)
                Spacer(minLength:0)
                Button {route = SheetRoute(date:kind == .day ? day : Date())} label:{Image(systemName:"plus").frame(width:30,height:30).contentShape(Rectangle())}
                    .help("添加计划").accessibilityLabel("添加计划")
                Button(action:close) {Image(systemName:"xmark").frame(width:30,height:30).contentShape(Rectangle())}
                    .help("收起此桌面图表").accessibilityLabel("收起此桌面图表")
            }.buttonStyle(.plain).padding(.horizontal,16).padding(.vertical,10).background(WindowDragArea())
            Divider().overlay(Palette.line)
            GeometryReader {geometry in
                ScrollView {
                    if kind == .day {dayContent.padding(16)}
                    else {
                        PlannerCalendar(store:store,scope:kind.scope,query:"",showCompleted:$showCompleted,viewportHeight:geometry.size.height-36,
                            edit:{route = SheetRoute(plan:$0,level:$0.level)},add:{route = SheetRoute(level:kind == .week ? .week : .month,date:$0)})
                            .padding(16)
                    }
                }
            }
            HStack {
                Text("桌面图表 · 拖动顶部调整位置").font(.system(size:10)).foregroundStyle(Palette.secondary)
                Spacer(minLength:0)
                if store.canUndo {Button("撤销") {store.undo()}.buttonStyle(.borderless).foregroundStyle(Palette.accent)}
            }.padding(.horizontal,16).padding(.vertical,10)
        }.background(Palette.background).foregroundStyle(Palette.ink).preferredColorScheme(appearance.colorScheme)
            .sheet(item:$route) {value in PlanEditor(store:store,original:value.plan,initialLevel:value.level,initialDate:value.date)}
            .onReceive(store.objectWillChange) {_ in if followToday {day = Calendar.current.startOfDay(for:Date())}}
    }
    private var dayContent: some View {
        VStack(alignment:.leading,spacing:14) {
            HStack(spacing:8) {
                Text(day.formatted(.dateTime.month().day().weekday(.wide))).font(.system(size:16,weight:.medium,design:.serif))
                Spacer(minLength:0)
                Button {shiftDay(-1)} label:{Image(systemName:"chevron.left").frame(width:30,height:30).contentShape(Rectangle())}.accessibilityLabel("前一天")
                Button {day = Calendar.current.startOfDay(for:Date()); followToday = true} label:{Text("今天").frame(height:30).contentShape(Rectangle())}
                Button {shiftDay(1)} label:{Image(systemName:"chevron.right").frame(width:30,height:30).contentShape(Rectangle())}.accessibilityLabel("后一天")
            }.buttonStyle(.plain)
            let all = PlanDates.items(store.plans,on:day,query:"",completed:true)
            let completed = all.filter(\.completed).count
            HStack {Text("已完成 \(completed) / \(all.count)"); Spacer(); Toggle("显示已完成",isOn:$showCompleted).toggleStyle(.checkbox)}
                .font(.system(size:10)).foregroundStyle(Palette.secondary)
            ProgressView(value:all.isEmpty ? 0 : Double(completed)/Double(all.count)).tint(Palette.accent)
            if dayPlans.isEmpty {
                Button {route = SheetRoute(level:kind == .week ? .week : kind == .month ? .month : .day,date:day)} label:{
                    VStack(spacing:12) {Image(systemName:"plus.circle").font(.system(size:24)); Text("添加这一天的计划")}
                        .foregroundStyle(Palette.secondary).frame(maxWidth:.infinity,minHeight:150).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            ForEach(dayPlans) {plan in
                HStack(alignment:.top,spacing:5) {
                    Button {store.toggle(plan)} label:{Image(systemName:plan.completed ? "checkmark.circle.fill" : "circle").font(.system(size:17)).foregroundStyle(plan.level.color).frame(width:32,height:38).contentShape(Rectangle())}
                        .buttonStyle(.plain).accessibilityLabel((plan.completed ? "重新打开：" : "完成：") + plan.title)
                    Button {route = SheetRoute(plan:store.plans.first(where:{$0.id == plan.id}) ?? plan,level:plan.level)} label:{
                        VStack(alignment:.leading,spacing:7) {
                            HStack {Text(plan.calendarTimeLabel).foregroundStyle(plan.level.color); Spacer(); Text(plan.level.title).foregroundStyle(Palette.secondary)}.font(.system(size:10))
                            Text(plan.title).font(.system(size:13,weight:.medium)).strikethrough(plan.completed).multilineTextAlignment(.leading)
                            if !plan.notes.isEmpty {Text(plan.notes).font(.system(size:11)).foregroundStyle(Palette.secondary).lineLimit(3)}
                        }.padding(.vertical,10).frame(maxWidth:.infinity,minHeight:50,alignment:.leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("编辑：" + plan.title)
                }.padding(.horizontal,8).background(Palette.card,in:RoundedRectangle(cornerRadius:9))
            }
            Text("显示日、周、月的具体安排；固定计划每次单独勾选完成。").font(.system(size:10)).foregroundStyle(Palette.secondary)
        }
    }
    private func shiftDay(_ step: Int) {day = PlanDates.adding(step,to:day); followToday = false}
}
