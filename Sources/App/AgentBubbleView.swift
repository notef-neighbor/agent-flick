#if !LAB_PAD
import AVKit
import SwiftUI
import UIKit

/// Hosts the layer the picture-in-picture window copies; it has to be on screen in the app when the agent starts.
final class AgentLayerView: UIView {
    override class var layerClass: AnyClass { AVSampleBufferDisplayLayer.self }
    var displayLayer: AVSampleBufferDisplayLayer { layer as! AVSampleBufferDisplayLayer }
    var onWindow: (() -> Void)?

    override func didMoveToWindow() {
        super.didMoveToWindow()
        displayLayer.videoGravity = .resizeAspect
        isOpaque = false
        backgroundColor = .clear
        if window != nil { onWindow?() }
    }
}

/// The agent's layer inside a container of its own, so SwiftUI rebuilding the host never takes it out of a window
/// that another host has just put it in.
struct AgentBubbleView: UIViewRepresentable {
    let bubble: AgentBubble

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.isUserInteractionEnabled = false
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard bubble.view.superview !== container else { return }
        bubble.view.removeFromSuperview()
        bubble.view.frame = container.bounds
        bubble.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(bubble.view)
    }
}
#endif
