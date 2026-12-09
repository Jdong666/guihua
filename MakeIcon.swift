// Rebuild the app icon, header logo and monochrome menu icon with AppKit.
// xcrun swiftc -framework AppKit MakeIcon.swift -o /tmp/guihua-icon (choose any output binary path)
// Run the binary with the source folder as its single argument; no extra icon tools are required.
import AppKit

let output = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let cream = NSColor(calibratedRed:0.97,green:0.965,blue:0.92,alpha:1)
let green = NSColor(calibratedRed:0.23,green:0.40,blue:0.34,alpha:1)
func rounded(_ rect:NSRect,_ radius:CGFloat,_ color:NSColor) {
    color.setFill(); NSBezierPath(roundedRect:rect,xRadius:radius,yRadius:radius).fill()
}
func line(_ points:[NSPoint],_ width:CGFloat,_ color:NSColor) {
    let path=NSBezierPath(); path.move(to:points[0]); for point in points.dropFirst() {path.line(to:point)}
    path.lineWidth=width; path.lineCapStyle = .round; path.lineJoinStyle = .round; color.setStroke(); path.stroke()
}
func drawBrand() {
    let tile=NSBezierPath(roundedRect:NSRect(x:64,y:64,width:896,height:896),xRadius:200,yRadius:200)
    NSGraphicsContext.saveGraphicsState()
    let shadow=NSShadow(); shadow.shadowColor=NSColor.black.withAlphaComponent(0.15); shadow.shadowBlurRadius=19; shadow.shadowOffset=NSSize(width:0,height:-7); shadow.set()
    green.setFill(); tile.fill()
    NSGraphicsContext.restoreGraphicsState()
    NSGradient(starting:NSColor(calibratedRed:0.31,green:0.49,blue:0.42,alpha:1),ending:NSColor(calibratedRed:0.19,green:0.35,blue:0.30,alpha:1))!.draw(in:tile,angle:-90)
    NSGraphicsContext.saveGraphicsState()
    let pageShadow=NSShadow(); pageShadow.shadowColor=NSColor.black.withAlphaComponent(0.12); pageShadow.shadowBlurRadius=14; pageShadow.shadowOffset=NSSize(width:0,height:-8); pageShadow.set()
    rounded(NSRect(x:247,y:249,width:530,height:518),67,cream)
    NSGraphicsContext.restoreGraphicsState()
    line([NSPoint(x:265,y:630),NSPoint(x:759,y:630)],13,green.withAlphaComponent(0.22))
    line([NSPoint(x:378,y:722),NSPoint(x:378,y:804)],28,cream)
    line([NSPoint(x:646,y:722),NSPoint(x:646,y:804)],28,cream)
    line([NSPoint(x:378,y:715),NSPoint(x:378,y:756)],15,green)
    line([NSPoint(x:646,y:715),NSPoint(x:646,y:756)],15,green)
    rounded(NSRect(x:313,y:518,width:54,height:54),16,green.withAlphaComponent(0.48))
    rounded(NSRect(x:411,y:518,width:54,height:54),16,green.withAlphaComponent(0.48))
    rounded(NSRect(x:313,y:419,width:54,height:54),16,green.withAlphaComponent(0.28))
    rounded(NSRect(x:313,y:320,width:54,height:54),16,green.withAlphaComponent(0.18))
    line([NSPoint(x:443,y:418),NSPoint(x:525,y:337),NSPoint(x:690,y:513)],40,green)
}
func drawMenu() {
    let shape=NSBezierPath(roundedRect:NSRect(x:160,y:150,width:704,height:660),xRadius:95,yRadius:95)
    shape.lineWidth=58; NSColor.black.setStroke(); shape.stroke()
    line([NSPoint(x:330,y:756),NSPoint(x:330,y:892)],60,.black)
    line([NSPoint(x:693,y:756),NSPoint(x:693,y:892)],60,.black)
    line([NSPoint(x:175,y:638),NSPoint(x:850,y:638)],48,.black)
    line([NSPoint(x:331,y:416),NSPoint(x:466,y:292),NSPoint(x:692,y:513)],65,.black)
}
func png(_ size:Int,_ url:URL,menu:Bool=false) throws {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:bitmap)
    NSColor.clear.setFill(); NSRect(x:0,y:0,width:size,height:size).fill()
    let transform=AffineTransform(scale:CGFloat(size)/1024); (transform as NSAffineTransform).concat()
    if menu {drawMenu()} else {drawBrand()}
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:url)
}
try FileManager.default.createDirectory(at:output.appendingPathComponent("AppIcon.iconset"),withIntermediateDirectories:true)
for base in [16,32,128,256,512] {
    try png(base,output.appendingPathComponent("AppIcon.iconset/icon_\(base)x\(base).png"))
    try png(base*2,output.appendingPathComponent("AppIcon.iconset/icon_\(base)x\(base)@2x.png"))
}
try png(1024,output.appendingPathComponent("规划-Logo.png"))
try png(128,output.appendingPathComponent("BrandLogo.png"))
try png(72,output.appendingPathComponent("MenuMark.png"),menu:true)
// Modern ICNS entries carry the PNG representation at each standard and Retina size.
let entries:[(String,String)] = [
    ("icp4","icon_16x16.png"),("icp5","icon_32x32.png"),("icp6","icon_32x32@2x.png"),
    ("ic07","icon_128x128.png"),("ic08","icon_256x256.png"),("ic09","icon_512x512.png"),
    ("ic10","icon_512x512@2x.png"),("ic11","icon_16x16@2x.png"),
    ("ic12","icon_32x32@2x.png"),("ic13","icon_128x128@2x.png"),("ic14","icon_256x256@2x.png")
]
func lengthBytes(_ value:Int) -> Data {
    var bigEndian=UInt32(value).bigEndian
    return withUnsafeBytes(of:&bigEndian) {Data($0)}
}
var chunks=Data()
for (kind,name) in entries {
    let data=try Data(contentsOf:output.appendingPathComponent("AppIcon.iconset/"+name))
    chunks.append(Data(kind.utf8)); chunks.append(lengthBytes(data.count+8)); chunks.append(data)
}
var icon=Data("icns".utf8); icon.append(lengthBytes(chunks.count+8)); icon.append(chunks)
try icon.write(to:output.appendingPathComponent("AppIcon.icns"))
guard let image=NSImage(contentsOf:output.appendingPathComponent("AppIcon.icns")), !image.representations.isEmpty else {
    fatalError("The generated app icon could not be decoded")
}
print("Generated planning logo and decodable ICNS with all icon sizes.")
