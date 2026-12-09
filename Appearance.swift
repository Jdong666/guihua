import SwiftUI
import AppKit
import Combine

@MainActor final class AppearanceStore: ObservableObject {
    static let shared = AppearanceStore()
    @Published var backgroundHex: String { didSet { save() } }
    @Published var cardHex: String { didSet { save() } }
    @Published var accentHex: String { didSet { save() } }
    private let defaults: UserDefaults
    init(defaults:UserDefaults = .standard) {
        self.defaults = defaults
        backgroundHex = defaults.string(forKey:"Appearance.background") ?? "F7F5F0"
        cardHex = defaults.string(forKey:"Appearance.card") ?? "FEFCF9"
        accentHex = defaults.string(forKey:"Appearance.accent") ?? "4D7363"
    }
    private func save() {
        defaults.set(backgroundHex,forKey:"Appearance.background")
        defaults.set(cardHex,forKey:"Appearance.card")
        defaults.set(accentHex,forKey:"Appearance.accent")
    }
    func apply(_ preset: AppearancePreset) {backgroundHex = preset.background; cardHex = preset.card; accentHex = preset.accent}
    func reset() {backgroundHex = "F7F5F0"; cardHex = "FEFCF9"; accentHex = "4D7363"}
    var colorScheme: ColorScheme? {
        let c = NSColor(backgroundHex.color ?? .white).usingColorSpace(.deviceRGB) ?? .white
        return (0.2126*c.redComponent + 0.7152*c.greenComponent + 0.0722*c.blueComponent) < 0.46 ? .dark : .light
    }
}

struct AppearancePreset: Identifiable {
    let name: String; let background: String; let card: String; let accent: String
    var id: String {name}
    static let all = [
        AppearancePreset(name:"暖纸",background:"F7F5F0",card:"FEFCF9",accent:"4D7363"),
        AppearancePreset(name:"清新",background:"EFF5F2",card:"FAFDFC",accent:"3F796B"),
        AppearancePreset(name:"浅蓝",background:"F0F4F8",card:"FBFCFE",accent:"4B6D91"),
        AppearancePreset(name:"柔粉",background:"F8F1F1",card:"FFFafa",accent:"A35E68")
    ]
}

@MainActor enum Palette {
    static var background: Color { AppearanceStore.shared.backgroundHex.color ?? Color(red:0.967,green:0.961,blue:0.943) }
    static var card: Color { AppearanceStore.shared.cardHex.color ?? Color(red:0.993,green:0.989,blue:0.978) }
    static var ink: Color {
        let c = NSColor(background).usingColorSpace(.deviceRGB) ?? .white
        let brightness = 0.2126*c.redComponent + 0.7152*c.greenComponent + 0.0722*c.blueComponent
        return brightness < 0.46 ? .white : Color(red:0.22,green:0.25,blue:0.24)
    }
    static var secondary: Color { ink.opacity(0.68) }
    static var accent: Color { AppearanceStore.shared.accentHex.color ?? Color(red:0.30,green:0.45,blue:0.39) }
    static var line: Color { Color(nsColor:NSColor(Palette.ink).withAlphaComponent(0.12)) }
}

private extension String {
    var color: Color? {
        let value = trimmingCharacters(in:CharacterSet.alphanumerics.inverted)
        guard value.count == 6, let hex = UInt64(value,radix:16) else {return nil}
        return Color(.sRGB,red:Double((hex>>16)&255)/255,green:Double((hex>>8)&255)/255,blue:Double(hex&255)/255,opacity:1)
    }
}

private extension Color {
    var hexRGB: String {
        let c = NSColor(self).usingColorSpace(.deviceRGB) ?? NSColor.white
        return String(format:"%02X%02X%02X",Int(c.redComponent*255),Int(c.greenComponent*255),Int(c.blueComponent*255))
    }
}

struct AppearanceSettingsView: View {
    @ObservedObject private var settings = AppearanceStore.shared
    @Environment(\.dismiss) private var dismiss
    private var background: Binding<Color> {Binding(get:{settings.backgroundHex.color ?? Palette.background},set:{settings.backgroundHex = $0.hexRGB})}
    private var card: Binding<Color> {Binding(get:{settings.cardHex.color ?? Palette.card},set:{settings.cardHex = $0.hexRGB})}
    private var accent: Binding<Color> {Binding(get:{settings.accentHex.color ?? Palette.accent},set:{settings.accentHex = $0.hexRGB})}
    var body: some View {
        VStack(alignment:.leading,spacing:19) {
            HStack {Text("自定义外观").font(.system(size:20,weight:.medium,design:.serif)); Spacer(); Button {dismiss()} label:{Image(systemName:"xmark").frame(width:30,height:30).contentShape(Rectangle())}.buttonStyle(.plain)}
            Text("选择配色，或分别调整背景、卡片和强调色。更改会立即保存并应用。")
                .font(.system(size:12)).foregroundStyle(Palette.secondary).fixedSize(horizontal:false,vertical:true)
            HStack(spacing:10) {ForEach(AppearancePreset.all) {preset in
                Button {settings.apply(preset)} label:{VStack(spacing:7) {
                    RoundedRectangle(cornerRadius:9).fill(preset.background.color ?? .white).frame(height:52).overlay(alignment:.center) {RoundedRectangle(cornerRadius:6).fill(preset.card.color ?? .white).padding(8).overlay(Circle().fill(preset.accent.color ?? .green).frame(width:9,height:9))}.overlay(RoundedRectangle(cornerRadius:9).stroke(Palette.line,lineWidth:1))
                    Text(preset.name).font(.system(size:11)).foregroundStyle(Palette.ink)
                }.frame(maxWidth:.infinity)}.buttonStyle(.plain)
            }}
            Divider()
            colorRow("窗口背景",color:background)
            colorRow("计划卡片",color:card)
            colorRow("强调色",color:accent)
            HStack {Button("恢复默认") {settings.reset()}; Spacer(); Button("完成") {dismiss()}.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).tint(Palette.accent)}
        }.padding(25).frame(width:420).background(Palette.background).foregroundStyle(Palette.ink)
    }
    private func colorRow(_ title:String,color:Binding<Color>) -> some View {
        HStack {Text(title).font(.system(size:12)); Spacer(); ColorPicker("",selection:color,supportsOpacity:false).labelsHidden().frame(width:50)}
    }
}
