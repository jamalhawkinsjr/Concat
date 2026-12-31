// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

/// Direct manipulation overlay over the preview frame:
/// tap to select, drag to pan, corner grip or 2-finger pinch/rotate to scale & rotate,
/// midline + 90-degree snapping with lime guides, safe-area guides, double-tap text editing.
public struct PreviewOverlayView: View {
    public let view: ProjectView
    public let selectedId: String?
    public let position: Double
    public let bounds: [String: ClipBounds]
    public let onSelect: (String?) -> Void
    public let onDoubleTapText: (Clip) -> Void
    public let onCommitTransform: (String, Double, Double, Double, Double) -> Void

    @State private var activeClipId: String? = nil
    @State private var liveScale: Double = 1.0
    @State private var liveOffsetX: Double = 0.0
    @State private var liveOffsetY: Double = 0.0
    @State private var liveRotation: Double = 0.0
    @State private var isMoving: Bool = false
    @State private var snapX: Bool = false
    @State private var snapY: Bool = false

    @State private var dragMode: DragMode = .none
    @State private var startScale: Double = 1.0
    @State private var startOffsetX: Double = 0.0
    @State private var startOffsetY: Double = 0.0
    @State private var startRotation: Double = 0.0
    @State private var cornerStartDist: CGFloat = 1.0
    @State private var cornerStartAngle: Double = 0.0
    @State private var didMovePastSlop: Bool = false
    @State private var lastTapClipId: String? = nil
    @State private var lastTapTime: Date = .distantPast

    private enum DragMode {
        case none
        case body
        case corner
    }

    private struct VisualBox {
        let center: CGPoint
        let size: CGSize
        let rotationDeg: Double
    }

    public var body: some View {
        GeometryReader { geo in
            let frameSize = geo.size
            let visibleClips = placeableAtPlayhead()
            let selectedClip = visibleClips.first { $0.id == selectedId }

            ZStack {
                // Safe-area + snap guides while moving
                if isMoving {
                    Canvas { ctx, size in
                        let safeRect = CGRect(
                            x: size.width * 0.06,
                            y: size.height * 0.08,
                            width: size.width * 0.88,
                            height: size.height * 0.84
                        )
                        ctx.stroke(
                            Path(safeRect),
                            with: .color(Color.white.opacity(0.35)),
                            style: StrokeStyle(lineWidth: 1, dash: [6, 5])
                        )
                        if snapX {
                            var p = Path()
                            p.move(to: CGPoint(x: size.width / 2, y: 0))
                            p.addLine(to: CGPoint(x: size.width / 2, y: size.height))
                            ctx.stroke(p, with: .color(ConcatColors.accent), lineWidth: 1.5)
                        }
                        if snapY {
                            var p = Path()
                            p.move(to: CGPoint(x: 0, y: size.height / 2))
                            p.addLine(to: CGPoint(x: size.width, y: size.height / 2))
                            ctx.stroke(p, with: .color(ConcatColors.accent), lineWidth: 1.5)
                        }
                    }
                    .allowsHitTesting(false)
                }

                // Selection bounding box & corner handles
                if let clip = selectedClip {
                    let box = boxOf(clip, in: frameSize)
                    SelectionChromeView(box: box)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(singleFingerGesture(frameSize: frameSize, visibleClips: visibleClips, selectedClip: selectedClip))
            .simultaneousGesture(magnifyGesture(selectedClip: selectedClip))
            .simultaneousGesture(rotateGesture(selectedClip: selectedClip))
        }
    }

    private func placeableAtPlayhead() -> [Clip] {
        let trackOrder = Dictionary(uniqueKeysWithValues: view.tracks.enumerated().map { ($0.element.id, $0.offset) })
        let mainId = view.mainTrackId
        return view.clips
            .filter { $0.kind.placeable && position >= $0.start && position < $0.end }
            .sorted { a, b in
                let aOverlay = a.trackId != mainId
                let bOverlay = b.trackId != mainId
                if aOverlay != bOverlay { return aOverlay }
                let aText = a.kind == .text
                let bText = b.kind == .text
                if aText != bText { return aText }
                return (trackOrder[a.trackId] ?? 0) > (trackOrder[b.trackId] ?? 0)
            }
    }

    private func transformOf(_ clip: Clip) -> (scale: Double, ox: Double, oy: Double, rot: Double) {
        if activeClipId == clip.id && isMoving {
            return (liveScale, liveOffsetX, liveOffsetY, liveRotation)
        }
        return (clip.scale, clip.offsetX, clip.offsetY, clip.rotation)
    }

    private func boxOf(_ clip: Clip, in frame: CGSize) -> VisualBox {
        let t = transformOf(clip)
        let anchor = CGPoint(
            x: frame.width / 2.0 + CGFloat(t.ox) * frame.width,
            y: frame.height / 2.0 + CGFloat(t.oy) * frame.height
        )
        if clip.kind == .text || clip.kind == .shape {
            if let b = bounds[clip.id], b.width > 0, b.height > 0 {
                let w = CGFloat(b.width) * frame.width * CGFloat(t.scale)
                let h = CGFloat(b.height) * frame.height * CGFloat(t.scale)
                let rad = t.rot * .pi / 180.0
                let dx = CGFloat(b.offsetX) * frame.width * CGFloat(t.scale)
                let dy = CGFloat(b.offsetY) * frame.height * CGFloat(t.scale)
                let cx = anchor.x + dx * CGFloat(cos(rad)) - dy * CGFloat(sin(rad))
                let cy = anchor.y + dx * CGFloat(sin(rad)) + dy * CGFloat(cos(rad))
                return VisualBox(center: CGPoint(x: cx, y: cy), size: CGSize(width: max(40, w), height: max(28, h)), rotationDeg: t.rot)
            }
            if clip.kind == .text {
                let fontSize = clip.text?.optDouble("fontSize", 0.07) ?? 0.07
                let content = clip.text?.optString("content", "Text") ?? "Text"
                let lines = content.split(separator: "\n", omittingEmptySubsequences: false)
                let maxChars = max(1, lines.map(\.count).max() ?? 4)
                let h = max(32, CGFloat(fontSize) * frame.height * CGFloat(lines.count) * 1.35 * CGFloat(t.scale))
                let w = max(60, min(frame.width * 0.9, CGFloat(fontSize) * frame.height * CGFloat(maxChars) * 0.62 * CGFloat(t.scale)))
                return VisualBox(center: anchor, size: CGSize(width: w, height: h), rotationDeg: t.rot)
            } else {
                let side = max(44, frame.height * 0.35 * CGFloat(t.scale))
                return VisualBox(center: anchor, size: CGSize(width: side, height: side), rotationDeg: t.rot)
            }
        }

        // Video or Image fitted into frame
        let media = view.mediaOf(clip)
        let mw = Double(media?.width ?? view.width)
        let mh = Double(media?.height ?? view.height)
        let mediaAspect = (mw > 0 && mh > 0) ? mw / mh : Double(frame.width / max(1, frame.height))
        let frameAspect = Double(frame.width / max(1, frame.height))
        let fittedW: CGFloat
        let fittedH: CGFloat
        if mediaAspect > frameAspect {
            fittedW = frame.width
            fittedH = frame.width / CGFloat(mediaAspect)
        } else {
            fittedH = frame.height
            fittedW = frame.height * CGFloat(mediaAspect)
        }
        return VisualBox(
            center: anchor,
            size: CGSize(width: fittedW * CGFloat(t.scale), height: fittedH * CGFloat(t.scale)),
            rotationDeg: t.rot
        )
    }

    private func cornersOf(_ box: VisualBox) -> [CGPoint] {
        let hw = box.size.width / 2
        let hh = box.size.height / 2
        let rad = box.rotationDeg * .pi / 180.0
        let c = CGFloat(cos(rad))
        let s = CGFloat(sin(rad))
        let locals = [
            CGPoint(x: -hw, y: -hh),
            CGPoint(x: hw, y: -hh),
            CGPoint(x: -hw, y: hh),
            CGPoint(x: hw, y: hh)
        ]
        return locals.map { p in
            CGPoint(x: box.center.x + p.x * c - p.y * s, y: box.center.y + p.x * s + p.y * c)
        }
    }

    private func pointInBox(_ pt: CGPoint, box: VisualBox, slack: CGFloat = 6) -> Bool {
        let dx = pt.x - box.center.x
        let dy = pt.y - box.center.y
        let rad = -box.rotationDeg * .pi / 180.0
        let rx = dx * CGFloat(cos(rad)) - dy * CGFloat(sin(rad))
        let ry = dx * CGFloat(sin(rad)) + dy * CGFloat(cos(rad))
        return abs(rx) <= box.size.width / 2 + slack && abs(ry) <= box.size.height / 2 + slack
    }

    private func singleFingerGesture(frameSize: CGSize, visibleClips: [Clip], selectedClip: Clip?) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragMode == .none {
                    didMovePastSlop = false
                    // Check selected clip corner grip first
                    if let sel = selectedClip {
                        let box = boxOf(sel, in: frameSize)
                        let corners = cornersOf(box)
                        if corners.contains(where: { hypot($0.x - value.startLocation.x, $0.y - value.startLocation.y) <= 26 }) {
                            dragMode = .corner
                            activeClipId = sel.id
                            startScale = sel.scale
                            startOffsetX = sel.offsetX
                            startOffsetY = sel.offsetY
                            startRotation = sel.rotation
                            liveScale = sel.scale
                            liveOffsetX = sel.offsetX
                            liveOffsetY = sel.offsetY
                            liveRotation = sel.rotation
                            let anchor = CGPoint(
                                x: frameSize.width / 2 + CGFloat(sel.offsetX) * frameSize.width,
                                y: frameSize.height / 2 + CGFloat(sel.offsetY) * frameSize.height
                            )
                            cornerStartDist = max(12, hypot(value.startLocation.x - anchor.x, value.startLocation.y - anchor.y))
                            cornerStartAngle = atan2(Double(value.startLocation.y - anchor.y), Double(value.startLocation.x - anchor.x)) * 180.0 / .pi
                            return
                        }
                    }

                    // Otherwise hit test topmost placeable clip
                    if let hit = visibleClips.first(where: { pointInBox(value.startLocation, box: boxOf($0, in: frameSize)) }) {
                        dragMode = .body
                        activeClipId = hit.id
                        startScale = hit.scale
                        startOffsetX = hit.offsetX
                        startOffsetY = hit.offsetY
                        startRotation = hit.rotation
                        liveScale = hit.scale
                        liveOffsetX = hit.offsetX
                        liveOffsetY = hit.offsetY
                        liveRotation = hit.rotation
                    }
                }

                let travel = hypot(value.translation.width, value.translation.height)
                if travel > 6 {
                    didMovePastSlop = true
                    isMoving = true
                }
                guard didMovePastSlop, let activeId = activeClipId else { return }
                if selectedId != activeId {
                    onSelect(activeId)
                }

                if dragMode == .body {
                    var nextX = startOffsetX + Double(value.translation.width / max(1, frameSize.width))
                    var nextY = startOffsetY + Double(value.translation.height / max(1, frameSize.height))
                    let snapTolX = Double(8.0 / max(1, frameSize.width))
                    let snapTolY = Double(8.0 / max(1, frameSize.height))
                    let sx = abs(nextX) <= snapTolX
                    let sy = abs(nextY) <= snapTolY
                    if sx { nextX = 0.0 }
                    if sy { nextY = 0.0 }
                    if (sx && !snapX) || (sy && !snapY) {
                        UISelectionFeedbackGenerator().selectionChanged()
                    }
                    snapX = sx
                    snapY = sy
                    liveOffsetX = nextX
                    liveOffsetY = nextY
                } else if dragMode == .corner {
                    let anchor = CGPoint(
                        x: frameSize.width / 2 + CGFloat(startOffsetX) * frameSize.width,
                        y: frameSize.height / 2 + CGFloat(startOffsetY) * frameSize.height
                    )
                    let curDist = max(8, hypot(value.location.x - anchor.x, value.location.y - anchor.y))
                    let curAngle = atan2(Double(value.location.y - anchor.y), Double(value.location.x - anchor.x)) * 180.0 / .pi
                    liveScale = min(max(startScale * Double(curDist / cornerStartDist), 0.05), 8.0)
                    var rot = startRotation + (curAngle - cornerStartAngle)
                    let nearest90 = (rot / 90.0).rounded() * 90.0
                    if abs(rot - nearest90) <= 4.0 {
                        rot = nearest90
                    }
                    liveRotation = rot
                }
            }
            .onEnded { value in
                defer {
                    dragMode = .none
                    isMoving = false
                    snapX = false
                    snapY = false
                }
                if didMovePastSlop, let clipId = activeClipId {
                    onCommitTransform(clipId, liveScale, liveOffsetX, liveOffsetY, liveRotation)
                    activeClipId = nil
                    return
                }
                // Treat as tap
                if let hit = visibleClips.first(where: { pointInBox(value.location, box: boxOf($0, in: frameSize)) }) {
                    let now = Date()
                    if hit.kind == .text && lastTapClipId == hit.id && now.timeIntervalSince(lastTapTime) < 0.4 {
                        lastTapClipId = nil
                        onDoubleTapText(hit)
                    } else {
                        lastTapClipId = hit.id
                        lastTapTime = now
                        onSelect(hit.id)
                    }
                } else {
                    lastTapClipId = nil
                    onSelect(nil)
                }
                activeClipId = nil
            }
    }

    private func magnifyGesture(selectedClip: Clip?) -> some Gesture {
        MagnificationGesture()
            .onChanged { scale in
                guard let sel = selectedClip else { return }
                if !isMoving {
                    activeClipId = sel.id
                    startScale = sel.scale
                    startOffsetX = sel.offsetX
                    startOffsetY = sel.offsetY
                    startRotation = sel.rotation
                    liveOffsetX = sel.offsetX
                    liveOffsetY = sel.offsetY
                    liveRotation = sel.rotation
                    isMoving = true
                }
                liveScale = min(max(startScale * Double(scale), 0.05), 8.0)
            }
            .onEnded { _ in
                if let id = activeClipId, isMoving {
                    onCommitTransform(id, liveScale, liveOffsetX, liveOffsetY, liveRotation)
                }
                isMoving = false
                activeClipId = nil
            }
    }

    private func rotateGesture(selectedClip: Clip?) -> some Gesture {
        RotationGesture()
            .onChanged { angle in
                guard let sel = selectedClip else { return }
                if !isMoving {
                    activeClipId = sel.id
                    startScale = sel.scale
                    startOffsetX = sel.offsetX
                    startOffsetY = sel.offsetY
                    startRotation = sel.rotation
                    liveScale = sel.scale
                    liveOffsetX = sel.offsetX
                    liveOffsetY = sel.offsetY
                    isMoving = true
                }
                var rot = startRotation + angle.degrees
                let nearest90 = (rot / 90.0).rounded() * 90.0
                if abs(rot - nearest90) <= 4.0 { rot = nearest90 }
                liveRotation = rot
            }
            .onEnded { _ in
                if let id = activeClipId, isMoving {
                    onCommitTransform(id, liveScale, liveOffsetX, liveOffsetY, liveRotation)
                }
                isMoving = false
                activeClipId = nil
            }
    }

    private struct SelectionChromeView: View {
        let box: VisualBox

        var body: some View {
            ZStack {
                Rectangle()
                    .stroke(Color.black.opacity(0.35), lineWidth: 3.5)
                Rectangle()
                    .stroke(Color.white, lineWidth: 1.5)
            }
            .frame(width: box.size.width, height: box.size.height)
            .overlay(alignment: .topLeading) { cornerDot.offset(x: -6, y: -6) }
            .overlay(alignment: .topTrailing) { cornerDot.offset(x: 6, y: -6) }
            .overlay(alignment: .bottomLeading) { cornerDot.offset(x: -6, y: 6) }
            .overlay(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(Color.black.opacity(0.45)).frame(width: 26, height: 26)
                    Circle().fill(ConcatColors.accent).frame(width: 24, height: 24)
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(ConcatColors.onAccent)
                }
                .offset(x: 12, y: 12)
            }
            .rotationEffect(.degrees(box.rotationDeg))
            .position(box.center)
        }

        private var cornerDot: some View {
            ZStack {
                Circle().fill(Color.black.opacity(0.45)).frame(width: 14, height: 14)
                Circle().fill(Color.white).frame(width: 12, height: 12)
            }
        }
    }
}
