// SPDX-License-Identifier: AGPL-3.0-or-later

import QuartzCore
import SwiftUI
import UIKit

/// UIView backed by CAMetalLayer that attaches its layer pointer directly to
/// Concat's Rust wgpu Metal preview renderer.
public final class MetalSurfaceUIView: UIView {
    public override class var layerClass: AnyClass {
        CAMetalLayer.self
    }

    private var metalLayer: CAMetalLayer {
        layer as! CAMetalLayer
    }

    weak var preview: PreviewBridge? {
        didSet {
            if oldValue !== preview {
                oldValue?.detachSurface()
                attachedSize = .zero
                attachIfReady()
            }
        }
    }

    private var attachedSize: CGSize = .zero

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        isOpaque = true
        contentScaleFactor = UIScreen.main.scale
        metalLayer.contentsScale = contentScaleFactor
        metalLayer.isOpaque = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        attachIfReady()
    }

    public override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            attachIfReady()
        } else {
            detach()
        }
    }

    public override func willMove(toWindow newWindow: UIWindow?) {
        if newWindow == nil {
            detach()
        }
        super.willMove(toWindow: newWindow)
    }

    deinit {
        detach()
    }

    func attachIfReady() {
        guard window != nil, let preview else { return }
        let scale = window?.screen.scale ?? UIScreen.main.scale
        contentScaleFactor = scale
        metalLayer.contentsScale = scale

        let pxW = UInt32(max(0, (bounds.width * scale).rounded()))
        let pxH = UInt32(max(0, (bounds.height * scale).rounded()))
        guard pxW >= 2, pxH >= 2 else { return }

        let targetSize = CGSize(width: CGFloat(pxW), height: CGFloat(pxH))
        guard targetSize != attachedSize else { return }

        metalLayer.drawableSize = targetSize
        let rawPtr = UInt64(UInt(bitPattern: Unmanaged.passUnretained(metalLayer).toOpaque()))
        do {
            _ = try preview.attachSurface(layerPointer: rawPtr, width: pxW, height: pxH)
            attachedSize = targetSize
        } catch {
            attachedSize = .zero
        }
    }

    func detach() {
        if attachedSize != .zero {
            preview?.detachSurface()
            attachedSize = .zero
        }
    }
}

public struct MetalPreviewView: UIViewRepresentable {
    public let preview: PreviewBridge?

    public func makeUIView(context: Context) -> MetalSurfaceUIView {
        let view = MetalSurfaceUIView(frame: .zero)
        view.preview = preview
        return view
    }

    public func updateUIView(_ uiView: MetalSurfaceUIView, context: Context) {
        uiView.preview = preview
        uiView.attachIfReady()
    }

    public static func dismantleUIView(_ uiView: MetalSurfaceUIView, coordinator: ()) {
        uiView.detach()
    }
}
