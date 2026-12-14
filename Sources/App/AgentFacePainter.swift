import UIKit

enum AgentFacePainter {
    // The original PiP frame is 240 points high. Scale the strokes and gaps along with the features.
    static let side: CGFloat = 240

    static func draw(_ face: AgentFace, in context: CGContext, diameter: CGFloat) {
        context.saveGState()
        defer { context.restoreGState() }
        context.scaleBy(x: diameter / side, y: diameter / side)
        let center = CGPoint(x: side / 2, y: side / 2)
        let radius = side * 0.34
        let tint = color(face.mood)

        context.setLineCap(.round)
        context.setLineWidth(10)
        tint.withAlphaComponent(0.25).setStroke()
        context.strokeEllipse(in: CGRect(x: center.x - radius - 14, y: center.y - radius - 14,
                                         width: (radius + 14) * 2, height: (radius + 14) * 2))
        if face.mood == .listening {
            context.setLineWidth(10 + 18 * face.ring)
            tint.setStroke()
            context.strokeEllipse(in: CGRect(x: center.x - radius - 14, y: center.y - radius - 14,
                                             width: (radius + 14) * 2, height: (radius + 14) * 2))
        } else if face.mood == .thinking {
            let start = face.ring * 2 * .pi - .pi / 2
            tint.setStroke()
            context.addArc(center: center, radius: radius + 14, startAngle: start, endAngle: start + .pi * 0.6, clockwise: false)
            context.strokePath()
        }

        UIColor(red: 0.93, green: 0.94, blue: 0.97, alpha: face.mood == .sleepy ? 0.7 : 1).setFill()
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        UIColor(red: 0.1, green: 0.11, blue: 0.16, alpha: 1).setFill()
        let eyeWidth = radius * 0.2
        let eyeHeight = max(radius * 0.04, radius * 0.3 * face.eyeOpen)
        for side in [-1.0, 1.0] {
            let eye = CGPoint(x: center.x + side * radius * 0.38, y: center.y - radius * 0.15)
            context.fillEllipse(in: CGRect(x: eye.x - eyeWidth / 2, y: eye.y - eyeHeight / 2, width: eyeWidth, height: eyeHeight))
        }
        let mouthWidth = radius * 0.5
        let mouthHeight = max(radius * 0.05, radius * 0.38 * face.mouthOpen)
        let mouth = CGRect(x: center.x - mouthWidth / 2, y: center.y + radius * 0.32 - mouthHeight / 2,
                           width: mouthWidth, height: mouthHeight)
        UIBezierPath(roundedRect: mouth, cornerRadius: mouthHeight / 2).fill()
    }

    private static func color(_ mood: AgentFace.Mood) -> UIColor {
        switch mood {
        case .sleepy: .systemGray
        case .resting: .systemTeal
        case .listening: .systemGreen
        case .thinking: .systemOrange
        case .speaking: .systemBlue
        }
    }
}
