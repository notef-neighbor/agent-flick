import Foundation
import CoreGraphics

enum ProbeLogic {
    static let labels = ["OPEN CHECKPOINT", "CHECK SYSTEM", "FINISH TEST", "TEST COMPLETE"]
    static func labelIndex(_ raw: String) -> Int? {
        let normal = raw.uppercased().split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return labels.firstIndex(of: normal)
    }

    struct Point: Sendable { let x: Double; let y: Double }
    struct Grid: Sendable { let width: Int; let height: Int; let gray: [UInt8] }

    static func normalized(_ t: String) -> String {
        t.folding(options: [.caseInsensitive, .widthInsensitive], locale: .current)
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    enum RouteStage: Int, Sendable { case search, app, settings, battery }
    struct TextBox: Sendable {
        let text: String
        let rect: CGRect
        init(_ text: String, _ rect: CGRect) { self.text = normalized(text); self.rect = rect }
    }
    static func routeVision(_ stage: RouteStage, _ boxes: [TextBox]) -> (valid: Bool, target: CGRect?) {
        func named(_ labels: Set<String>, inY range: ClosedRange<Double>) -> [TextBox] {
            boxes.filter { labels.contains($0.text) && range.contains($0.rect.midY) }
        }
        let searchWords: Set<String> = ["search", "検索"]
        let resultLabels: Set<String> = ["settings", "設定"]
        let batteryLabels: Set<String> = ["battery", "バッテリー"]
        let resultHeaders: Set<String> = ["top hit", "top hits", "applications", "apps", "トップヒット", "アプリ"]
        let suggestions: Set<String> = ["siri suggestions", "suggestions", "siriからの提案", "siriの提案", "提案"]
        let dismissal: Set<String> = ["cancel", "キャンセル", "done", "完了"]
        let settingsRows: Set<String> = ["airplane mode", "wi-fi", "bluetooth", "cellular", "mobile service",
            "general", "notifications", "sounds & haptics", "accessibility", "機内モード", "モバイル通信", "一般", "通知", "アクセシビリティ"]
        let batteryRows: Set<String> = ["battery health", "battery health & charging", "battery percentage", "low power mode",
            "battery usage", "last 24 hours", "battery level", "バッテリーの状態", "バッテリー残量", "低電力モード", "バッテリー使用状況"]
        let notSystem: Set<String> = ["adv pilot", "chatgpt", "ask chatgpt", "new chat", "新しいチャット"]
        switch stage {
        case .search:
            let search = named(searchWords, inY: 0.075...0.83)
            let suggested = named(suggestions, inY: 0.06...0.63)
            let cancel = named(dismissal, inY: 0.075...0.83)
            let hasSourceHeading = !named(notSystem, inY: 0.045...0.14).isEmpty
            let searchPlusCancel = search.contains { a in
                a.rect.midX < 0.50 && cancel.contains { b in b.rect.midX > 0.72 && abs(a.rect.midY-b.rect.midY) < 0.045 }
            }
            return (!hasSourceHeading && !search.isEmpty && (!suggested.isEmpty || searchPlusCancel),nil)
        case .app:
            let headers = named(resultHeaders, inY: 0.06...0.52)
            let hits = named(resultLabels, inY: 0.11...0.66).filter { target in
                (0.065...0.82).contains(target.rect.midX) &&
                headers.contains { h in let y=target.rect.midY-h.rect.midY; return (0.022...0.19).contains(y) }
            }
            return (hits.count == 1,hits.count == 1 ? hits.first?.rect : nil)
        case .settings:
            let headings = named(resultLabels, inY: 0.032...0.24)
            let sections = Set(named(settingsRows,inY: 0.16...0.96).map(\.text))
            let targets = named(batteryLabels, inY: 0.16...0.89).filter { $0.rect.midX < 0.65 }
            let root = !headings.isEmpty && sections.count >= 2
            return (root,root && targets.count == 1 ? targets.first?.rect : nil)
        case .battery:
            let headers = named(batteryLabels, inY: 0.036...0.24)
            let rows = named(batteryRows, inY: 0.13...0.92)
            return (!headers.isEmpty && !rows.isEmpty,nil)
        }
    }

    static func cursorMove(before: Grid, after: Grid, dx: Int, dy: Int, knownStart: Point? = nil) -> (start: Point, end: Point)? {
        let w = before.width, h = before.height
        guard w == after.width, h == after.height, w > 8, h > 8,
              before.gray.count == w*h, after.gray.count == w*h else { return nil }
        var remaining = Set<Int>()
        for i in 0..<(w*h) where abs(Int(before.gray[i])-Int(after.gray[i])) >= 16 { remaining.insert(i) }
        guard remaining.count >= 10, remaining.count <= (knownStart == nil ? 480 : 800) else { return nil }
        var candidates: [(Point,Int)] = []
        while let root = remaining.first {
            remaining.remove(root)
            var queue = [root], idx = 0
            var minX = w, maxX = 0, minY = h, maxY = 0, sumX = 0, sumY = 0
            while idx < queue.count {
                let k = queue[idx]; idx += 1
                let x = k%w, y = k/w
                minX = min(minX,x); maxX = max(maxX,x); minY = min(minY,y); maxY = max(maxY,y)
                sumX += x; sumY += y
                for yy in max(0,y-1)...min(h-1,y+1) {
                    for xx in max(0,x-1)...min(w-1,x+1) {
                        let n = yy*w+xx
                        if remaining.remove(n) != nil { queue.append(n) }
                    }
                }
            }
            guard (5...65).contains(queue.count), (2...11).contains(maxX-minX+1), (2...11).contains(maxY-minY+1),
                  minX > 1, minY > h/12, maxX < w-2, maxY < h-h/12 else { continue }
            let weight = Double(queue.count)
            candidates.append((Point(x: Double(sumX)/weight/Double(w), y: Double(sumY)/weight/Double(h)),queue.count))
        }
        guard candidates.count >= 2 else { return nil }
        let vx = Double(dx), vy = Double(dy)
        func aligns(_ src: Point,_ dst: Point) -> Bool {
            let x = (dst.x-src.x)*Double(w), y = (dst.y-src.y)*Double(h)
            let product = x*vx+y*vy, cross = abs(x*vy-y*vx)
            let distance = hypot(x,y)
            return distance >= 3 && distance < Double(w)*0.7 && product > 0 && cross < abs(product)*0.53
        }
        if let knownStart {
            let starts = candidates.filter { hypot($0.0.x-knownStart.x,$0.0.y-knownStart.y) < 0.040 }
            guard starts.count == 1, let a = starts.first else { return nil }
            let ends = candidates.filter { max(a.1,$0.1) <= 3*min(a.1,$0.1) && aligns(a.0,$0.0) }
            guard ends.count == 1, let b = ends.first else { return nil }
            return (a.0,b.0)
        }
        var pairs: [(Point,Point)] = []
        for a in candidates { for b in candidates {
            if max(a.1,b.1) <= 3*min(a.1,b.1) && aligns(a.0,b.0) { pairs.append((a.0,b.0)) }
            if pairs.count > 1 { return nil }
        }}
        return pairs.first
    }

    static func command(_ id: UInt32, _ body: String) -> Data {
        Data("\(id) \(body)".utf8)
    }

    enum Reply: Equatable {
        case accepted(UInt32)
        case rejected(UInt32, String)
    }

    static func parse(_ text: String) -> Reply? {
        let fields = text.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard fields.count >= 2, let id = UInt32(fields[0]) else { return nil }
        switch fields[1] {
        case "ok": return .accepted(id)
        case "err": return .rejected(id, fields.count == 3 ? String(fields[2]) : "Advが入力を拒否")
        default: return nil
        }
    }

    // Red and green fill most of the test target. A cursor move or small UI update cannot fake this.
    static func greenShare(_ rgba: [UInt8]) -> Double {
        guard rgba.count >= 4, rgba.count % 4 == 0 else { return 0 }
        let count = stride(from: 0, to: rgba.count, by: 4).reduce(into: 0) { hits, i in
            let r = Int(rgba[i]), g = Int(rgba[i + 1]), b = Int(rgba[i + 2])
            if g >= 100 && g - r >= 42 && g - b >= 30 { hits += 1 }
        }
        return Double(count) / Double(rgba.count / 4)
    }

    static func redShare(_ rgba: [UInt8]) -> Double {
        guard rgba.count >= 4, rgba.count % 4 == 0 else { return 0 }
        let n = stride(from: 0, to: rgba.count, by: 4).filter { i in
            let r = Int(rgba[i]), g = Int(rgba[i+1]), b = Int(rgba[i+2])
            return r >= 125 && r - g >= 62 && r - b >= 62
        }.count
        return Double(n) / Double(rgba.count / 4)
    }

    static func markerCode(_ rgba: [UInt8], side: Int = 32) -> Int? {
        guard side == 32, rgba.count == side * side * 4 else { return nil }
        // The capture bitmap's tested order is top-L/R then bottom-L/R; decode the pad's bottom-first code.
        let positions = [(8,22),(24,22),(8,10),(24,10)]
        var value = 0
        for (x,y) in positions {
            var hist = [0,0,0,0]
            for dy in -1...1 { for dx in -1...1 {
                let i = ((y + dy) * side + x + dx) * 4
                let r = Int(rgba[i]), g = Int(rgba[i+1]), b = Int(rgba[i+2])
                let id: Int?
                if r > 165 && g > 105 && b < 90 { id = 0 }
                else if r < 100 && g > 140 && b > 140 { id = 1 }
                else if r > 140 && g < 115 && b > 155 { id = 2 }
                else if r > 210 && g > 210 && b > 210 { id = 3 }
                else { id = nil }
                if let id { hist[id] += 1 }
            }}
            guard let id = hist.firstIndex(where: { $0 >= 7 }) else { return nil }
            value = value * 4 + id
        }
        return value
    }
}
