import Foundation
import SwiftUI
import AppKit
@main struct Verify {
@MainActor static func main() {
 var cal=Calendar(identifier:.gregorian);cal.timeZone=TimeZone(identifier:"America/Los_Angeles")!
 func date(_ y:Int,_ m:Int,_ d:Int)->Date { cal.date(from:DateComponents(year:y,month:m,day:d,hour:12,minute:34,second:56))! }
 let cases:[(Date,Calendar.Component,Int,Int,Int,Int)] = [
 (date(2024,2,29),.year,2025,2025,2,28),(date(2026,1,31),.month,2,2026,2,28),
 (date(2024,1,31),.month,2,2024,2,29),(date(2026,3,31),.month,4,2026,4,30),
 (date(2026,11,11),.day,1,2026,11,1),(date(2026,3,7),.day,8,2026,3,8)]
 for (source,c,v,y,m,d) in cases {
 let result=ReplicaDate.replacing(c,with:v,in:source,calendar:cal)
 let parts=cal.dateComponents([.year,.month,.day,.hour,.minute,.second],from:result)
 precondition(parts.year==y && parts.month==m && parts.day==d && parts.hour==12 && parts.minute==34 && parts.second==56,"Unexpected calendar result: \(parts)")
 }
 var selected = 1
 let binding = Binding<Int>(get: { selected }, set: { selected = $0 })
 let wheel = ReplicaWheel(selection: binding, values: Array(1...12), suffix: "月")
 let coordinator = ReplicaWheel.Coordinator(wheel)
 let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 55, height: 180))
 let content = ReplicaWheel.WheelContent(frame: NSRect(x: 0, y: 0, width: 55, height: 455))
 content.values = Array(1...12); content.suffix = "月"
 scroll.documentView = content; coordinator.scroll = scroll
 scroll.contentView.scroll(to: NSPoint(x: 0, y: 25))
 coordinator.didScroll()
 precondition(selected == 2, "Confirm immediately after scrolling must use the visible month")
 coordinator.snap?.cancel()
 precondition(selected == 2, "Dismantling the wheel cannot discard the visible selection")
 let cyclic = ReplicaWheel(selection: binding, values: Array(1...12), suffix: "月", cyclic: true)
 let cyclicCoordinator = ReplicaWheel.Coordinator(cyclic)
 content.values = cyclic.renderedValues
 content.frame.size.height = CGFloat(content.values.count-1)*25+180
 cyclicCoordinator.scroll = scroll
 scroll.contentView.scroll(to: NSPoint(x: 0, y: (50*12+11)*25))
 cyclicCoordinator.didScroll()
 precondition(selected == 12, "Cyclic wheel resolves the visible December")
 scroll.contentView.scroll(to: NSPoint(x: 0, y: (50*12+12)*25))
 cyclicCoordinator.didScroll()
 precondition(selected == 1, "Cyclic month wheel continues to January without a blank edge")
 cyclicCoordinator.snap?.cancel()
 content.values = Array(1...12); content.center = 215
 precondition(content.index(atVisiblePoint: NSPoint(x: 20, y: 215)) == 5, "Center click keeps the selected month")
 precondition(content.index(atVisiblePoint: NSPoint(x: 20, y: 293)) == 9, "Perspective fourth row maps to the visible tenth month")
 precondition(content.index(atVisiblePoint: NSPoint(x: 20, y: 142)) == 1, "Perspective fourth row above maps to the visible second month")
 precondition(content.index(atVisiblePoint: NSPoint(x: 20, y: 500)) == 10, "Outside perspective arc clamps safely without out-of-range indexing")
 precondition(cal.component(.day, from: ReplicaDate.preservingDay(of: date(2026,1,31), inMonth: date(2026,2,1), calendar: cal)) == 28, "Non-leap target month clamps the asset day to February 28")
 precondition(cal.component(.day, from: ReplicaDate.preservingDay(of: date(2026,1,31), inMonth: date(2024,2,1), calendar: cal)) == 29, "Leap target month uses February 29")
 let crossYear = cal.dateComponents([.year,.month,.day], from: ReplicaDate.preservingDay(of: date(2026,12,31), inMonth: date(2027,4,1), calendar: cal))
 precondition(crossYear.year == 2027 && crossYear.month == 4 && crossYear.day == 30, "Cross-year month selection preserves the day with safe month-end clamping")
 print("PASS: 17 date wheel and month-selection checks")
}
}
