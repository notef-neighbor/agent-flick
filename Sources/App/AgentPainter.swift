#if !LAB_PAD
import CoreMedia
import CoreVideo
import UIKit

/// Paints the floating agent (AgentFace) into video frames for the picture-in-picture window.
@MainActor
final class AgentPainter {
    /// 2.5:1, a short strip (face left, caption right): iOS gives the window one of a few widths of its own, so the
    /// flatter the frame, the less of the screen it covers.
    static let size = CGSize(width: 600, height: 240)
    private var pool: CVPixelBufferPool?
    private var format: CMVideoFormatDescription?

    init() {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: Int(Self.size.width),
            kCVPixelBufferHeightKey: Int(Self.size.height),
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
    }

    /// One frame, shown as soon as it is enqueued.
    func frame(_ face: AgentFace) -> CMSampleBuffer? {
        guard let pool else { return nil }
        var made: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) == kCVReturnSuccess, let buffer = made else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: Int(Self.size.width),
                                height: Int(Self.size.height), bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        if let context {
            context.translateBy(x: 0, y: Self.size.height)
            context.scaleBy(x: 1, y: -1)
            UIGraphicsPushContext(context)
            draw(face, in: context)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        guard context != nil else { return nil }
        return sample(buffer)
    }

    private func draw(_ face: AgentFace, in context: CGContext) {
        let size = Self.size
        // Left clear rather than painted: if iOS shows what is behind the window, only the character remains.
        context.clear(CGRect(origin: .zero, size: size))

        AgentFacePainter.draw(face, in: context, diameter: size.height)

        let caption = NSAttributedString(string: face.caption, attributes: [
            .font: UIFont.systemFont(ofSize: 36, weight: .bold),
            .foregroundColor: UIColor.white,
            .paragraphStyle: {
                let style = NSMutableParagraphStyle()
                style.alignment = .left
                style.lineBreakMode = .byCharWrapping
                return style
            }(),
        ])
        // Readable over a light background too, should the window let it through.
        context.setShadow(offset: .zero, blur: 8, color: UIColor.black.cgColor)
        caption.draw(in: CGRect(x: size.height + 4, y: size.height / 2 - 44, width: size.width - size.height - 16, height: 88))
    }

    private func sample(_ buffer: CVPixelBuffer) -> CMSampleBuffer? {
        if format == nil || !CMVideoFormatDescriptionMatchesImageBuffer(format!, imageBuffer: buffer) {
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: buffer, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &sample)
        guard let sample else { return nil }
        if let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(attachments) > 0 {
            let first = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(first, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        return sample
    }
}
#endif
