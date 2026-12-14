// Portions adapted from ESP32 iPhone Agent (ios/IPhoneAgent/Video/ScreenCaptureFeed.swift, commit 5e47d3b),
// Copyright (c) 2026 Henry Yuan. Licensed under the MIT License; see THIRD_PARTY_NOTICES.md.

import Combine
import CoreGraphics
import CoreImage
import CoreMedia
import Foundation
import UIKit
import Vision
@preconcurrency import ScreenCaptureKit

/// The phone's own screen, captured and read on the device. Frames arrive only while something on the screen changes.
@MainActor
final class ScreenFeed: ObservableObject {
    @Published private(set) var isSharing = false
    @Published private(set) var choosing = false
    @Published private(set) var message = "画面収録は停止中"
    let store = ScreenStore()
    /// Timing of a wait that never saw the screen come to rest (counts and ages only), for diagnosing a run.
    var onUnsettled: ((String) -> Void)?
    private let picker = SCContentSharingPicker.shared
    private lazy var receiver = PickerBridge(self)
    private var stream: SCStream?
    private var sink: FrameSink?
    private var generation: UUID?
    private var observing = false
    private var stoppedAt = -Double.infinity

    /// iOS does not show the sharing sheet again right after a capture has ended: asked at once it shows nothing, and
    /// keeps showing nothing for the next minute; asked 1 s later it does. 2 s leaves a margin.
    var mayAsk: Bool { HostClock.seconds - stoppedAt >= 2 }

    func start() {
        guard !isSharing, !choosing, UIApplication.shared.applicationState == .active else { return }
        guard picker.isAvailable else {
            message = "画面収録を利用できません。iOSと端末の制限を確認してください"
            return
        }
        store.reset(); generation = UUID(); choosing = true
        message = "iOSの画面で「画面全体」を選択"
        var settings = SCContentSharingPickerConfiguration()
        settings.showsMicrophoneControl = false
        picker.defaultConfiguration = settings
        picker.add(receiver); observing = true
        picker.isActive = true
        picker.present(using: .display)
    }

    var selectionPending: Bool { choosing && stream == nil }
    var awaitingSelection: Bool { selectionPending && observing && picker.isActive }

    func selected(_ filter: SCContentFilter) async {
        guard choosing, stream == nil, let id = generation else { return }
        guard filter.style == .display else {
            await stop("共有対象は「画面全体」を選択してください")
            return
        }
        let shape = filter.contentRect.size
        guard shape.width > 0, shape.height > 0 else { await stop("画面サイズを取得できません"); return }
        let c = SCStreamConfiguration()
        let scale = min(1, 768 / max(shape.width, shape.height))
        c.width = max(2, Int(shape.width * scale) / 2 * 2)
        c.height = max(2, Int(shape.height * scale) / 2 * 2)
        c.capturesAudio = false
        c.captureDynamicRange = .SDR
        let output = FrameSink(store)
        let run = SCStream(filter: filter, configuration: c, delegate: receiver)
        sink = output; stream = run
        do {
            try run.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try await run.startCapture()
            guard id == generation else { try? await run.stopCapture(); return }
            choosing = false; isSharing = true
            message = "画面共有中（指示時のみ AI へ静止画 1 枚を送信）"
        } catch {
            if id == generation { await stop("画面収録を開始できません: \(error.localizedDescription)") }
        }
    }

    func cancelled() async {
        guard choosing, stream == nil else { return }
        await stop("画面収録はキャンセルされました")
    }

    func failed(_ error: Error, stream candidate: SCStream? = nil) async {
        if let candidate, stream !== candidate { return }
        #if !LAB_PAD
        IntentTrace.note("stream error=\((error as NSError).code)")
        #endif
        await stop("画面収録が終了しました: \(error.localizedDescription)")
    }

    func stop(_ text: String = "画面収録は停止中", caller: StaticString = #function) async {
        #if !LAB_PAD
        if isSharing { IntentTrace.note("sharing stopped by \(caller)") }
        #endif
        generation = nil; choosing = false; isSharing = false
        let oldRun = stream; stream = nil; sink = nil
        store.reset()
        if observing { picker.isActive = false; picker.remove(receiver); observing = false }
        message = text
        try? await oldRun?.stopCapture()
        if oldRun != nil { stoppedAt = HostClock.seconds }
    }

    /// Red and green share of a region of the screen (fractions), for the in-app click test. nil stops measuring.
    func measureColour(in region: CGRect?) { store.setColourRegion(region) }
    var colour: ScreenStore.Colour? { store.colour }

    struct TextItem: Sendable {
        let text: String
        /// Normalized top-left coordinates (0...1).
        let rect: CGRect
    }

    struct Snapshot: Sendable {
        let jpeg: Data
        let pixelSize: CGSize
        let texts: [TextItem]
        let grid: ProbeLogic.Grid?
        let frameAt: Double
    }

    /// Captures the current screen on demand as JPEG + full OCR text boxes + grayscale grid.
    func captureSnapshot(maxDimension: CGFloat = 768, quality: CGFloat = 0.65,
                         includeImage: Bool = true, timeout: Double = 3.0) async -> Snapshot? {
        guard isSharing, let sink else { return nil }
        return await withCheckedContinuation { cont in
            let box = OnceContinuation(cont)
            sink.requestSnapshot(maxDimension: maxDimension, quality: quality, includeImage: includeImage) { snap in
                box.resume(returning: snap)
            }
            Task {
                try? await Task.sleep(for: .milliseconds(Int(timeout * 1000)))
                box.resume(returning: nil)
            }
        }
    }

    /// Fast grayscale grid capture (no OCR) for closed-loop pointer tracking after a mouse move.
    func captureGrid(newerThan stamp: Double, timeout: Double = 0.7) async -> (grid: ProbeLogic.Grid, frameAt: Double)? {
        guard isSharing, let sink else { return nil }
        return await withCheckedContinuation { cont in
            let box = OnceContinuation(cont)
            sink.requestGrid(newerThan: stamp) { result in
                box.resume(returning: result)
            }
            Task {
                try? await Task.sleep(for: .milliseconds(Int(timeout * 1000)))
                sink.requestGrid(newerThan: 0) { fallback in
                    box.resume(returning: fallback)
                }
            }
        }
    }
}

private final class OnceContinuation<T: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?
    init(_ continuation: CheckedContinuation<T, Never>) { self.continuation = continuation }
    func resume(returning value: T) {
        lock.lock()
        let c = continuation
        continuation = nil
        lock.unlock()
        c?.resume(returning: value)
    }
}

extension ScreenFeed: PilotEyes {
    var alive: Bool { isSharing }
    func want(_ labels: Set<String>) { store.want(labels) }
    func latest() -> ScreenReading? { store.reading() }

    func reading(newerThan stamp: Double, timeout: Double) async -> ScreenReading? {
        let until = HostClock.seconds + timeout
        while isSharing, !Task.isCancelled {
            if let reading = store.reading(), reading.frameAt > stamp { return reading }
            guard HostClock.seconds < until else { return nil }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return nil
    }

    func settled(quiet: Double, timeout: Double) async -> ScreenReading? {
        let began = HostClock.seconds
        let framesBefore = store.frameCount
        var earlier: ScreenReading?
        // A stopped run must not sit out the wait: its sleeps return at once, and the loop would spin.
        while isSharing, !Task.isCancelled {
            let now = HostClock.seconds
            if let reading = store.reading() {
                if reading.isNewest, now - reading.frameAt >= quiet { return reading }
                if reading.frameAt >= began, reading.frameAt > earlier?.frameAt ?? 0 {
                    if let earlier, earlier.agrees(with: reading) { return reading }
                    earlier = reading
                }
            }
            guard now < began + timeout else { break }
            try? await Task.sleep(for: .milliseconds(30))
        }
        guard isSharing else { return nil }
        let reading = store.reading()
        guard !Task.isCancelled else { return reading }
        onUnsettled?(String(format: "unsettled after %.1fs: %d frames, newest frame %.2fs old, reading %.2fs old",
                            timeout, store.frameCount - framesBefore, HostClock.seconds - store.newestFrame,
                            reading.map { HostClock.seconds - $0.frameAt } ?? -1))
        return reading
    }
}

/// The clock frames are stamped with.
@MainActor
final class HostClock: PilotClock {
    nonisolated static var seconds: Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }
    var now: Double { Self.seconds }
    func sleep(_ seconds: Double) async { try? await Task.sleep(for: .milliseconds(Int(seconds * 1000))) }
}

/// What the capture queue and the main actor share. Every text line of the frame last read stays in here;
/// only the boxes of labels that were asked for are handed out.
final class ScreenStore: @unchecked Sendable {
    struct Colour: Sendable { let at: Double; let red: Double; let green: Double }
    private let lock = NSLock()
    private var wanted = Set<String>()
    private var lines = [ReadLine]()
    private var linesRisky = [Bool]()
    private var linesAt = 0.0
    private var linesGrid: ProbeLogic.Grid?
    private var newestFrameAt = 0.0
    private var frames = 0
    private var colourRegion: CGRect?
    private var lastColour: Colour?

    func reset() {
        lock.lock(); defer { lock.unlock() }
        wanted = []; lines = []; linesRisky = []; linesAt = 0; linesGrid = nil; newestFrameAt = 0; colourRegion = nil; lastColour = nil
        readHeldFrame = nil
    }

    /// Asks the capture side to read the frame it already holds: a still screen sends no new one.
    var readHeldFrame: (@Sendable () -> Void)?

    func want(_ labels: Set<String>) {
        lock.lock()
        wanted = labels
        if labels.isEmpty { lines = []; linesRisky = []; linesAt = 0; linesGrid = nil }
        let stale = !labels.isEmpty && linesAt < newestFrameAt || (!labels.isEmpty && linesAt == 0)
        let kick = readHeldFrame
        lock.unlock()
        if stale { kick?() }
    }

    var wantsText: Bool { lock.lock(); defer { lock.unlock() }; return !wanted.isEmpty }

    func setColourRegion(_ region: CGRect?) {
        lock.lock(); defer { lock.unlock() }
        colourRegion = region; lastColour = nil
    }
    var colourTarget: CGRect? { lock.lock(); defer { lock.unlock() }; return colourRegion }
    var colour: Colour? { lock.lock(); defer { lock.unlock() }; return lastColour }
    func measured(_ colour: Colour) { lock.lock(); lastColour = colour; lock.unlock() }

    func frameArrived(at stamp: Double) {
        lock.lock(); frames += 1; if stamp > newestFrameAt { newestFrameAt = stamp }; lock.unlock()
    }
    var frameCount: Int { lock.lock(); defer { lock.unlock() }; return frames }
    var newestFrame: Double { lock.lock(); defer { lock.unlock() }; return newestFrameAt }

    func read(at stamp: Double, lines found: [ReadLine], grid: ProbeLogic.Grid?) {
        let risky = ScreenText.risky(found)
        lock.lock(); defer { lock.unlock() }
        guard !wanted.isEmpty, stamp >= linesAt else { return }
        lines = found; linesRisky = risky; linesAt = stamp; linesGrid = grid
    }

    #if DEBUG
    /// Why an asked-for label was not found: lines that contain it (every other letter masked) and how many letters
    /// off the lines that nearly spell it are. What a line really says stays in here.
    func nearMisses(_ labels: Set<String>) -> [String] {
        lock.lock(); defer { lock.unlock() }
        func distance(_ a: [Character], _ b: [Character]) -> Int {
            var row = Array(0...b.count)
            for i in 1...max(1, a.count) where i <= a.count {
                var previous = row[0]; row[0] = i
                for j in 1...max(1, b.count) where j <= b.count {
                    let old = row[j]
                    row[j] = min(row[j] + 1, row[j - 1] + 1, previous + (a[i - 1] == b[j - 1] ? 0 : 1))
                    previous = old
                }
            }
            return row[b.count]
        }
        var out = [String]()
        for line in lines {
            let text = ScreenText.fold(line.spellings[0])
            for label in labels where label.count >= 3 {
                let where_ = String(format: "@%.2f,%.2f", line.rect.midX, line.rect.midY)
                if let range = text.range(of: label) {
                    let mask: (Substring) -> String = { String($0.map { $0.isLetter || $0.isNumber ? "•" : $0 }) }
                    out.append("'" + mask(text[..<range.lowerBound]) + "[" + label + "]" + mask(text[range.upperBound...]) + "'" + where_)
                } else if abs(text.count - label.count) <= 2, distance(Array(text), Array(label)) <= 2 {
                    out.append("~\(text.count) letters, \(distance(Array(text), Array(label))) off [" + label + "]" + where_)
                }
            }
        }
        return out
    }
    #endif

    func reading() -> ScreenReading? {
        lock.lock(); defer { lock.unlock() }
        guard linesAt > 0 else { return nil }
        // Short labels are often the reader's second or third guess; a guess counts when it spells an asked-for label.
        let chosen = zip(lines, linesRisky).map { line, risky in
            TextBox(line.spellings.first { ScreenText.label(for: ScreenText.fold($0), among: wanted) != nil } ?? line.spellings[0],
                    line.rect, risky: risky)
        }
        let found = ScreenText.hits(in: chosen, wanted: wanted)
        return ScreenReading(frameAt: linesAt, isNewest: linesAt >= newestFrameAt, hits: found.hits,
                             others: found.others, grid: linesGrid)
    }
}

private final class PickerBridge: NSObject, SCContentSharingPickerObserver, SCStreamDelegate, @unchecked Sendable {
    weak var owner: ScreenFeed?
    init(_ owner: ScreenFeed) { self.owner = owner }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        Task { @MainActor [weak self] in await self?.owner?.selected(filter) }
    }
    func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {
        Task { @MainActor [weak self] in await self?.owner?.cancelled() }
    }
    func contentSharingPickerStartDidFailWithError(_ error: Error) {
        Task { @MainActor [weak self] in await self?.owner?.failed(error) }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Task { @MainActor [weak self] in await self?.owner?.failed(error, stream: stream) }
    }
}

private final class FrameSink: NSObject, SCStreamOutput, @unchecked Sendable {
    let queue = DispatchQueue(label: "AdvPilot.screen", qos: .userInitiated)
    private let reader = DispatchQueue(label: "AdvPilot.reader", qos: .userInitiated)
    private let store: ScreenStore
    private let colourContext = CIContext(options: [.cacheIntermediates: false])
    private let gridContext = CIContext(options: [.cacheIntermediates: false])
    private var swatch = [UInt8](repeating: 0, count: 24 * 24 * 4)
    private var held: (pixels: CVPixelBuffer, stamp: Double)?
    private var waiting: (pixels: CVPixelBuffer, stamp: Double)?
    private var busy = false
    private var pendingSnapshots = [(maxDimension: CGFloat, quality: CGFloat, includeImage: Bool, done: @Sendable (ScreenFeed.Snapshot?) -> Void)]()
    private var pendingGrids = [(after: Double, done: @Sendable ((grid: ProbeLogic.Grid, frameAt: Double)?) -> Void)]()

    init(_ store: ScreenStore) {
        self.store = store
        super.init()
        store.readHeldFrame = { [weak self] in
            self?.queue.async { [weak self] in
                guard let self, let held = self.held else { return }
                self.waiting = held
                self.readNewest()
            }
        }
    }

    func requestSnapshot(maxDimension: CGFloat, quality: CGFloat, includeImage: Bool,
                         done: @escaping @Sendable (ScreenFeed.Snapshot?) -> Void) {
        queue.async { [self] in
            if let held {
                deliverSnapshot(held, maxDimension: maxDimension, quality: quality, includeImage: includeImage, done: done)
            } else {
                pendingSnapshots.append((maxDimension, quality, includeImage, done))
            }
        }
    }

    func requestGrid(newerThan stamp: Double, done: @escaping @Sendable ((grid: ProbeLogic.Grid, frameAt: Double)?) -> Void) {
        queue.async { [self] in
            if let held, held.stamp > stamp {
                deliverGrid(held, done: done)
            } else {
                pendingGrids.append((stamp, done))
            }
        }
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sample.isValid,
              let rows = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let info = rows.first, let status = info[.status] as? Int,
              status == SCFrameStatus.complete.rawValue || status == SCFrameStatus.started.rawValue,
              let pixels = CMSampleBufferGetImageBuffer(sample),
              let displayTime = info[.displayTime] as? NSNumber else { return }
        let stamp = CMClockMakeHostTimeFromSystemUnits(displayTime.uint64Value).seconds
        guard stamp.isFinite, stamp > 0, stamp <= HostClock.seconds + 0.05 else { return }
        store.frameArrived(at: stamp)
        held = (pixels, stamp)
        if !pendingGrids.isEmpty {
            let ready = pendingGrids.filter { stamp > $0.after }
            pendingGrids.removeAll { stamp > $0.after }
            for req in ready { deliverGrid((pixels, stamp), done: req.done) }
        }
        if !pendingSnapshots.isEmpty {
            let reqs = pendingSnapshots
            pendingSnapshots.removeAll()
            for req in reqs {
                deliverSnapshot((pixels, stamp), maxDimension: req.maxDimension, quality: req.quality,
                                includeImage: req.includeImage, done: req.done)
            }
        }
        if let region = store.colourTarget { measureColour(pixels, region, stamp) }
        guard store.wantsText else { waiting = nil; return }
        waiting = held
        readNewest()
    }

    private func deliverGrid(_ frame: (pixels: CVPixelBuffer, stamp: Double),
                             done: @escaping @Sendable ((grid: ProbeLogic.Grid, frameAt: Double)?) -> Void) {
        let handover = Handover(frame.pixels), stamp = frame.stamp
        reader.async { [self] in
            let g = handover.take().flatMap { self.grid($0) }
            done(g.map { ($0, stamp) })
        }
    }

    private func deliverSnapshot(_ frame: (pixels: CVPixelBuffer, stamp: Double),
                                 maxDimension: CGFloat, quality: CGFloat, includeImage: Bool,
                                 done: @escaping @Sendable (ScreenFeed.Snapshot?) -> Void) {
        let handover = Handover(frame.pixels), stamp = frame.stamp
        reader.async { [self] in
            guard let copy: (CGImage, ProbeLogic.Grid?) = handover.take().flatMap({ pixels in
                let image = CIImage(cvPixelBuffer: pixels)
                return gridContext.createCGImage(image, from: image.extent).map { ($0, grid(pixels)) }
            }) else {
                done(nil)
                return
            }
            let (picture, g) = copy
            let lines = read(picture)
            let items = lines.map { ScreenFeed.TextItem(text: $0.spellings[0], rect: $0.rect) }
            let jpeg = includeImage ? Self.encodeJPEG(picture, maxDimension: maxDimension, quality: quality, maxBytes: 135_000) : Data()
            let size = CGSize(width: picture.width, height: picture.height)
            done(ScreenFeed.Snapshot(jpeg: jpeg, pixelSize: size, texts: items, grid: g, frameAt: stamp))
        }
    }

    private static func encodeJPEG(_ cgImage: CGImage, maxDimension: CGFloat, quality: CGFloat, maxBytes: Int) -> Data {
        let w = CGFloat(cgImage.width), h = CGFloat(cgImage.height)
        guard w > 0, h > 0 else { return Data() }
        var dim = max(240, min(maxDimension, max(w, h)))
        var q = max(0.3, min(0.85, quality))
        for _ in 0..<5 {
            let scale = min(1, dim / max(w, h))
            let target = CGSize(width: max(2, floor(w * scale)), height: max(2, floor(h * scale)))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let rendered = UIGraphicsImageRenderer(size: target, format: format).image { _ in
                UIImage(cgImage: cgImage).draw(in: CGRect(origin: .zero, size: target))
            }
            if let data = rendered.jpegData(compressionQuality: q) {
                if data.count <= maxBytes || dim <= 320 { return data }
            }
            q = max(0.35, q - 0.12)
            dim = max(320, dim * 0.8)
        }
        return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.4) ?? Data()
    }

    /// One frame is read at a time and always the newest: when a burst of frames ends, the last one is the one that gets read.
    private func readNewest() {
        guard !busy, let job = waiting else { return }
        waiting = nil; busy = true
        // Only the handover holds the stream's buffer from here on; the closure must not keep it alive through `job`.
        let handover = Handover(job.pixels), stamp = job.stamp
        reader.async { [self] in
            // The stream cannot be told to keep more buffers on iOS, so its buffer is given back before the slow reading starts.
            let copy = handover.take().flatMap { pixels in
                let image = CIImage(cvPixelBuffer: pixels)
                return gridContext.createCGImage(image, from: image.extent).map { ($0, grid(pixels)) }
            }
            if let (picture, grid) = copy { store.read(at: stamp, lines: read(picture), grid: grid) }
            queue.async { [self] in busy = false; readNewest() }
        }
    }

    private final class Handover: @unchecked Sendable {
        private var pixels: CVPixelBuffer?
        init(_ pixels: CVPixelBuffer) { self.pixels = pixels }
        func take() -> CVPixelBuffer? { defer { pixels = nil }; return pixels }
    }

    private func read(_ picture: CGImage) -> [ReadLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US", "ja-JP"]
        // Without detection the two-language list reads Japanese labels as Latin letters.
        request.automaticallyDetectsLanguage = true
        // The language model settles look-alike characters (調 read as 誷) that the picture alone leaves open.
        request.usesLanguageCorrection = true
        try? VNImageRequestHandler(cgImage: picture, orientation: .up).perform([request])
        var lines = [ReadLine]()
        for item in request.results ?? [] {
            // 0.3 is the reader's lowest grade and the one it gives many correct short Japanese labels. A wrong
            // reading only matters if it spells an asked-for label exactly, so nothing is gained by dropping these.
            let candidates = item.topCandidates(5)
            guard let best = candidates.first, best.confidence >= 0.3 else { continue }
            let guesses = candidates.map(\.string)
            let b = item.boundingBox
            lines.append(ReadLine(spellings: guesses, rect: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)))
        }
        return lines
    }

    private func grid(_ pixels: CVPixelBuffer) -> ProbeLogic.Grid? {
        let image = CIImage(cvPixelBuffer: pixels)
        guard image.extent.width > 0, image.extent.height > 0 else { return nil }
        let w = 96
        let h = max(24, Int(Double(w) * image.extent.height / image.extent.width))
        var gray = [UInt8](repeating: 0, count: w * h)
        let scaled = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: Double(w) / image.extent.width, y: Double(h) / image.extent.height))
        gray.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                gridContext.render(scaled, toBitmap: base, rowBytes: w, bounds: CGRect(x: 0, y: 0, width: w, height: h),
                                   format: .L8, colorSpace: CGColorSpaceCreateDeviceGray())
            }
        }
        return ProbeLogic.Grid(width: w, height: h, gray: gray)
    }

    private func measureColour(_ pixels: CVPixelBuffer, _ region: CGRect, _ stamp: Double) {
        let image = CIImage(cvPixelBuffer: pixels)
        let e = image.extent
        // 0.15: stay clear of the region's rounded corners and its edge.
        let inner = region.insetBy(dx: region.width * 0.15, dy: region.height * 0.15)
        let rect = CGRect(x: e.minX + inner.minX * e.width, y: e.minY + (1 - inner.maxY) * e.height,
                          width: inner.width * e.width, height: inner.height * e.height).intersection(e)
        guard rect.width > 2, rect.height > 2 else { return }
        let patch = image.cropped(to: rect)
            .transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
            .transformed(by: CGAffineTransform(scaleX: 24 / rect.width, y: 24 / rect.height))
        swatch.withUnsafeMutableBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            colourContext.render(patch, toBitmap: base, rowBytes: 24 * 4, bounds: CGRect(x: 0, y: 0, width: 24, height: 24),
                                 format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        }
        store.measured(.init(at: stamp, red: ProbeLogic.redShare(swatch), green: ProbeLogic.greenShare(swatch)))
    }
}
