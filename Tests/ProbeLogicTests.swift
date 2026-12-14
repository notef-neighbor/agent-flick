import Foundation
import CoreGraphics
precondition(String(decoding: ProbeLogic.command(42, "click"), as: UTF8.self) == "42 click")
precondition(ProbeLogic.parse("42 ok x") == .accepted(42))
precondition(ProbeLogic.parse("42 err blocked") == .rejected(42, "blocked"))
precondition(ProbeLogic.parse("debug output") == nil)
precondition(ProbeLogic.parse("42 okay") == nil)
precondition(ProbeLogic.greenShare([]) == 0)
precondition(ProbeLogic.greenShare([210, 30, 25, 255]) == 0)
precondition(ProbeLogic.greenShare([16, 160, 62, 255, 220, 24, 15, 255]) == 0.5)
precondition(ProbeLogic.greenShare([20, 200, 60, 255]) == 1)
print("Adv command, reply, and red-to-green verification checks passed")
precondition(ProbeLogic.redShare([200, 26, 30, 255]) == 1)
precondition(ProbeLogic.redShare([220, 220, 220, 255]) == 0)
let palette: [[UInt8]] = [[250, 210, 0, 255], [0, 230, 245, 255], [240, 0, 240, 255], [255, 255, 255, 255]]
var testGrid = Array(repeating: UInt8(0), count: 32 * 32 * 4)
for (id, point) in [(8,22),(24,22),(8,10),(24,10)].enumerated() {
    for dy in -1...1 { for dx in -1...1 {
        let offset = ((point.1 + dy) * 32 + point.0 + dx) * 4
        testGrid.replaceSubrange(offset..<(offset+4), with: palette[id])
    }}
}
precondition(ProbeLogic.markerCode(testGrid) == 27)
precondition(ProbeLogic.markerCode(Array(repeating: 0, count: 32*32*4)) == nil)
precondition(ProbeLogic.labelIndex("  open\ncheckpoint  ") == 0)
precondition(ProbeLogic.labelIndex("TEST COMPLETE") == 3)
precondition(ProbeLogic.labelIndex("CHECK SYSTEM NOW") == nil)
precondition(ProbeLogic.labelIndex("Unknown app") == nil)
let sw = 96, sh = 208
func spot(_ x: Int, _ y: Int) -> ProbeLogic.Grid {
    var g = Array(repeating: UInt8(24), count: sw*sh)
    for yy in (y-2)...(y+2) { for xx in (x-2)...(x+2) {
        if (xx-x)*(xx-x) + (yy-y)*(yy-y) <= 5 { g[yy*sw+xx] = 110 }
    }}
    return .init(width: sw, height: sh, gray: g)
}
let pointer = ProbeLogic.cursorMove(before: spot(34,120), after: spot(45,112), dx: 55, dy: -40)
precondition(pointer?.start.x == 34.0/96.0 && pointer?.end.x == 45.0/96.0)
precondition(ProbeLogic.cursorMove(before: spot(34,120), after: spot(34,120), dx: 55, dy: -40) == nil)
precondition(ProbeLogic.cursorMove(before: spot(34,120), after: spot(45,112), dx: 55, dy: 40) == nil)

func box(_ s:String, _ x:Double, _ y:Double) -> ProbeLogic.TextBox {
    .init(s,CGRect(x:x-0.032,y:y-0.012,width:0.064,height:0.024))
}
let search = box("Search",0.25,0.61), cancel=box("Cancel",0.85,0.61)
precondition(!ProbeLogic.routeVision(.search,[search]).valid)
precondition(ProbeLogic.routeVision(.search,[search,cancel,box("Siri Suggestions",0.2,0.17)]).valid)
precondition(!ProbeLogic.routeVision(.search,[search,cancel,box("ChatGPT",0.5,0.075)]).valid)
let top = box("Top Hit",0.2,0.125), settings=box("Settings",0.23,0.205)
precondition(ProbeLogic.routeVision(.app,[top,settings]).target == settings.rect)
precondition(!ProbeLogic.routeVision(.app,[top,settings,box("Settings",0.34,0.225)]).valid)
precondition(!ProbeLogic.routeVision(.app,[box("Search the Web",0.2,0.125),settings]).valid)
let title=box("Settings",0.2,0.105), battery=box("Battery",0.2,0.58)
let wifi=box("Wi-Fi",0.2,0.31), bt=box("Bluetooth",0.2,0.35)
precondition(ProbeLogic.routeVision(.settings,[title,battery,wifi,bt]).target == battery.rect)
precondition(!ProbeLogic.routeVision(.settings,[battery,wifi,bt]).valid)
precondition(!ProbeLogic.routeVision(.battery,[title,battery,wifi,bt]).valid)
precondition(ProbeLogic.routeVision(.battery,[box("Battery",0.2,0.105),box("Low Power Mode",0.2,0.51)]).valid)
precondition(ProbeLogic.routeVision(.battery,[box("バッテリー",0.2,0.11),box("低電力モード",0.2,0.51)]).valid)
print("Adv safe route tests: search context, single app, Settings root, battery outcome")

finish("ProbeLogic")
