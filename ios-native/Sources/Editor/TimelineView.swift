// SPDX-License-Identifier: AGPL-3.0-or-later

import SwiftUI
import UIKit

/// Full-parity multi-track timeline canvas with centered playhead, filmstrips,
/// waveforms, trim handles, long-press drag-across-lanes, snap guides, pinch zoom,
/// cover button, sound toggle, cut transition buttons, and add-media button.
public struct TimelineView: View {
    public let view: ProjectView
    public let position: Double
    public let selectedId: String?
    public let coverImage: UIImage?
    @ObservedObject public var mediaCache: MediaCache
    public let projectPath: String

    public let onScrub: (Double) -> Void
    public let onSelect: (String?) -> Void
    public let onTrim: (String, String, Double) -> Void
    public let onMove: (String, Double, LaneTarget) -> Void
    public let onAddMedia: () -> Void
    public let onOpenCover: () -> Void
    public let onOpenTransition: (String) -> Void
    public let onToggleMainSound: (String, Bool) -> Void

    @State private var pxPerSecond: CGFloat = 64.0
    @State private var pinchBaseZoom: CGFloat? = nil
    @State private var scrollY: CGFloat = 0.0
    @State private var userScrolledV: Bool = false

    @State private var touchDown: Bool = false
    @State private var interaction: Interaction = .none
    @State private var snappedAt: Double? = nil
    @State private var dragBasePos: Double = 0.0
    @State private var dragBaseScrollY: CGFloat = 0.0

    private static let laneGap: CGFloat = 6
    private static let handleWidth: CGFloat = 14
    private static let snapPx: CGFloat = 10
    private static let minClipLength: Double = 1.0 / 60.0

    private struct LaneRow {
        let track: Track
        let isMain: Bool
        let y: CGFloat
        let height: CGFloat
        var center: CGFloat { y + height / 2 }
    }

    private enum Interaction {
        case none
        case scrubHorizontal
        case scrollVertical
        case trim(clip: Clip, edge: String, delta: Double, minDelta: Double, maxDelta: Double)
        case move(clip: Clip, start: Double, rowIndex: Int)
    }

    public var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let _ = mediaCache.version
            let rows = computeRows(height: size.height)
            let centre = size.width / 2.0

            Canvas { ctx, canvasSize in
                drawTimeline(ctx: &ctx, size: canvasSize, rows: rows, centre: centre)
            }
            .background(ConcatColors.page)
            .clipped()
            .contentShape(Rectangle())
            .gesture(primaryGesture(size: size, rows: rows, centre: centre))
            .simultaneousGesture(
                MagnificationGesture()
                    .onChanged { mag in
                        let base = pinchBaseZoom ?? pxPerSecond
                        if pinchBaseZoom == nil { pinchBaseZoom = base }
                        pxPerSecond = min(max(base * mag, 8.0), 600.0)
                    }
                    .onEnded { _ in
                        pinchBaseZoom = nil
                    }
            )
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35)
                    .sequenced(before: DragGesture(minimumDistance: 0))
                    .onChanged { phase in
                        switch phase {
                        case .second(true, let drag):
                            guard let drag else { return }
                            handleLongPressDrag(drag: drag, size: size, rows: rows, centre: centre)
                        default:
                            break
                        }
                    }
                    .onEnded { phase in
                        if case .second(true, _) = phase {
                            finishLongPressMove(rows: rows)
                        }
                    }
            )
        }
    }

    // MARK: - Layout & Coordinates

    private func xOf(_ time: Double, centre: CGFloat) -> CGFloat {
        centre + CGFloat(time - position) * pxPerSecond
    }

    private func timeOf(_ x: CGFloat, centre: CGFloat) -> Double {
        position + Double((x - centre) / pxPerSecond)
    }

    private func computeRows(height: CGFloat) -> [LaneRow] {
        let mainId = view.mainTrackId
        let displayTracks = Array(view.tracks.reversed())
        var heights: [CGFloat] = []
        for track in displayTracks {
            let trackClips = view.clips.filter { $0.trackId == track.id }
            if track.id == mainId {
                heights.append(Dimens.mainTrack)
            } else if trackClips.contains(where: { $0.kind == .audio }) {
                heights.append(Dimens.audioLane)
            } else if !trackClips.isEmpty {
                heights.append(Dimens.overlayLane)
            } else {
                heights.append(Dimens.emptyLane)
            }
        }
        let total = heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * Self.laneGap
        let topLimit = Dimens.ruler + 10
        let available = max(0, height - Dimens.ruler - 16)

        var startY: CGFloat
        if total <= available {
            startY = topLimit + (available - total) * 0.3
        } else if userScrolledV {
            let minOffset = height - 12 - total
            let clamped = min(max(topLimit - scrollY, minOffset), topLimit)
            startY = clamped
        } else {
            // Auto-position main track around 55% height
            var yAcc: CGFloat = 0
            var mainMid: CGFloat = total / 2
            for (idx, track) in displayTracks.enumerated() {
                if track.id == mainId {
                    mainMid = yAcc + heights[idx] / 2
                    break
                }
                yAcc += heights[idx] + Self.laneGap
            }
            let desired = height * 0.55 - mainMid
            let minOffset = height - 12 - total
            startY = min(max(desired, minOffset), topLimit)
        }

        var rows: [LaneRow] = []
        var y = startY
        for (idx, track) in displayTracks.enumerated() {
            rows.append(LaneRow(track: track, isMain: track.id == mainId, y: y, height: heights[idx]))
            y += heights[idx] + Self.laneGap
        }
        return rows
    }

    // MARK: - Drawing

    private func drawTimeline(ctx: inout GraphicsContext, size: CGSize, rows: [LaneRow], centre: CGFloat) {
        // 1. Lane backgrounds
        for row in rows {
            let rect = CGRect(x: 0, y: row.y, width: size.width, height: row.height)
            let bg = row.isMain ? ConcatColors.well : ConcatColors.launchPanel.opacity(0.6)
            ctx.fill(Path(rect), with: .color(bg))
        }

        // 2. Clips per lane
        for row in rows {
            let laneClips = view.clips.filter { $0.trackId == row.track.id }
            for clip in laneClips {
                var effectiveStart = clip.start
                var effectiveDuration = clip.duration
                var dimmed = false

                if case .trim(let tc, let edge, let delta, _, _) = interaction, tc.id == clip.id {
                    if edge == "start" {
                        effectiveStart += delta
                        effectiveDuration -= delta
                    } else {
                        effectiveDuration += delta
                    }
                } else if case .move(let mc, _, _) = interaction, mc.id == clip.id {
                    dimmed = true
                }

                let left = xOf(effectiveStart, centre: centre) + 1
                let right = xOf(effectiveStart + effectiveDuration, centre: centre) - 1
                guard right >= -20, left <= size.width + 20 else { continue }
                let vInset: CGFloat = row.isMain ? 0 : 1
                let box = CGRect(
                    x: left,
                    y: row.y + vInset,
                    width: max(4, right - left),
                    height: max(4, row.height - vInset * 2)
                )
                drawClip(ctx: &ctx, clip: clip, box: box, isMain: row.isMain, dimmed: dimmed)
            }
        }

        // 3. Main track extras (Cover, Sound toggle, Cut transitions, Add +)
        if let mainRow = rows.first(where: \.isMain) {
            drawMainExtras(ctx: &ctx, mainRow: mainRow, centre: centre)
        }

        // 4. Selection frame & trim handles
        if let selId = selectedId,
           let clip = view.clip(selId),
           let row = rows.first(where: { $0.track.id == clip.trackId }) {
            var start = clip.start
            var dur = clip.duration
            var drawRowY = row.y
            var drawRowH = row.height
            var isFloating = false

            if case .trim(let tc, let edge, let delta, _, _) = interaction, tc.id == clip.id {
                if edge == "start" {
                    start += delta
                    dur -= delta
                } else {
                    dur += delta
                }
            } else if case .move(let mc, let newStart, let rowIdx) = interaction, mc.id == clip.id {
                start = newStart
                isFloating = true
                if rows.indices.contains(rowIdx) {
                    drawRowY = rows[rowIdx].y
                    drawRowH = rows[rowIdx].height
                } else if rowIdx < 0, let first = rows.first {
                    drawRowY = max(Dimens.ruler + 2, first.y - 16)
                    drawRowH = 26
                    drawNewLaneLine(ctx: &ctx, y: first.y - 3, width: size.width)
                } else if let last = rows.last {
                    drawRowY = min(size.height - 28, last.y + last.height + 4)
                    drawRowH = 26
                    drawNewLaneLine(ctx: &ctx, y: last.y + last.height + 3, width: size.width)
                }
            }

            let left = xOf(start, centre: centre) + 1
            let right = xOf(start + dur, centre: centre) - 1
            let box = CGRect(x: left, y: drawRowY, width: max(4, right - left), height: drawRowH)

            if isFloating {
                drawClip(ctx: &ctx, clip: clip, box: box, isMain: row.isMain, dimmed: false)
            }
            drawSelectionFrame(ctx: &ctx, box: box, duration: dur, showDuration: drawRowH >= 40)
        }

        // 5. Snap vertical guide
        if let snapped = snappedAt {
            let sx = xOf(snapped, centre: centre)
            var p = Path()
            p.move(to: CGPoint(x: sx, y: Dimens.ruler))
            p.addLine(to: CGPoint(x: sx, y: size.height))
            ctx.stroke(p, with: .color(ConcatColors.accent), lineWidth: 1)
        }

        // 6. Ruler (on top so scrolled lanes clip underneath)
        drawRuler(ctx: &ctx, size: size, centre: centre)

        // 7. Center playhead
        var ph = Path()
        ph.move(to: CGPoint(x: centre, y: Dimens.ruler - 7))
        ph.addLine(to: CGPoint(x: centre, y: size.height))
        ctx.stroke(ph, with: .color(ConcatColors.accent), lineWidth: 2)

        let knobR: CGFloat = touchDown ? 7.5 : 5.0
        let knobCenter = CGPoint(x: centre, y: Dimens.ruler - 7)
        ctx.fill(
            Path(ellipseIn: CGRect(x: knobCenter.x - knobR, y: knobCenter.y - knobR, width: knobR * 2, height: knobR * 2)),
            with: .color(ConcatColors.accent)
        )
        let innerR = knobR * 0.35
        ctx.fill(
            Path(ellipseIn: CGRect(x: knobCenter.x - innerR, y: knobCenter.y - innerR, width: innerR * 2, height: innerR * 2)),
            with: .color(ConcatColors.page)
        )
    }

    private func drawRuler(ctx: inout GraphicsContext, size: CGSize, centre: CGFloat) {
        ctx.fill(Path(CGRect(x: 0, y: 0, width: size.width, height: Dimens.ruler)), with: .color(ConcatColors.page))

        let step: Double
        if pxPerSecond > 90 { step = 1.0 }
        else if pxPerSecond > 40 { step = 2.0 }
        else if pxPerSecond > 15 { step = 5.0 }
        else { step = 10.0 }

        let minT = max(0.0, floor(timeOf(0, centre: centre) / step) * step)
        let maxT = max(minT + step, ceil(timeOf(size.width, centre: centre) / step) * step)

        var t = minT
        while t <= maxT {
            let x = xOf(t, centre: centre)
            if abs(x - centre) > 22 {
                let txt = Text(shortTimecode(t))
                    .font(.system(size: 9, weight: .medium).monospacedDigit())
                    .foregroundColor(ConcatColors.fgDim)
                ctx.draw(txt, at: CGPoint(x: x, y: 12), anchor: .center)
            }
            let midX = xOf(t + step / 2.0, centre: centre)
            if midX >= 0 && midX <= size.width {
                ctx.fill(
                    Path(ellipseIn: CGRect(x: midX - 1.2, y: 11, width: 2.4, height: 2.4)),
                    with: .color(ConcatColors.fgDim.opacity(0.6))
                )
            }
            t += step
        }
    }

    private func drawClip(ctx: inout GraphicsContext, clip: Clip, box: CGRect, isMain: Bool, dimmed: Bool) {
        let radius: CGFloat = isMain ? 6 : 5
        let shape = RoundedRectangle(cornerRadius: radius).path(in: box)
        let kindColor = KindColors.of(clip.kind)

        ctx.drawLayer { layer in
            if dimmed { layer.opacity = 0.3 }
            layer.clip(to: shape)

            switch clip.kind {
            case .video, .image:
                layer.fill(shape, with: .color(kindColor.well))
                if let media = view.mediaOf(clip) {
                    let tileCount = max(1, min(60, Int(ceil(box.width / max(24, box.height)))))
                    let from = clip.sourceStart
                    let to = clip.sourceStart + clip.duration * max(0.05, clip.speed)
                    if let stripImg = mediaCache.strip(
                        file: media.path,
                        from: from,
                        to: to,
                        count: tileCount,
                        height: Int(box.height * 2)
                    ) {
                        layer.draw(Image(uiImage: stripImg), in: box)
                    }
                }
                if !isMain {
                    layer.fill(shape, with: .color(Color.black.opacity(0.25)))
                }

            case .audio:
                layer.fill(shape, with: .color(kindColor.well))
                if let media = view.mediaOf(clip),
                   let peaks = mediaCache.peaks(projectPath: projectPath, file: media.path),
                   !peaks.max.isEmpty {
                    let waveTop = box.minY + 13
                    let waveH = max(4, box.maxY - 1 - waveTop)
                    let midY = waveTop + waveH / 2
                    let stepPx: CGFloat = 2.5
                    var path = Path()
                    var x = box.minX + 1
                    while x < box.maxX - 1 {
                        let frac = Double((x - box.minX) / max(1, box.width))
                        let srcTime = clip.sourceStart + frac * clip.duration * max(0.05, clip.speed)
                        let idx = Int(srcTime * Double(peaks.perSecond))
                        if peaks.max.indices.contains(idx) {
                            let amp = CGFloat(min(1.0, max(abs(peaks.max[idx]), abs(peaks.min.indices.contains(idx) ? peaks.min[idx] : 0))))
                            let half = max(1, amp * (waveH / 2))
                            path.move(to: CGPoint(x: x, y: midY - half))
                            path.addLine(to: CGPoint(x: x, y: midY + half))
                        }
                        x += stepPx
                    }
                    layer.stroke(path, with: .color(kindColor.color.opacity(0.9)), lineWidth: 1.2)
                }

            default:
                layer.fill(shape, with: .color(kindColor.color.opacity(0.92)))
            }

            // Sticky label for non-main clips
            if !isMain && box.width > 22 {
                let labelX = max(box.minX, 0) + 6
                let labelText = Text(clip.name.isEmpty ? clip.kind.rawValue.capitalized : clip.name)
                    .font(.system(size: clip.kind == .audio ? 9 : 11, weight: .semibold))
                    .foregroundColor(.white)
                layer.draw(labelText, at: CGPoint(x: labelX, y: clip.kind == .audio ? box.minY + 6 : box.midY), anchor: .leading)
            }

            // Main-track badges (speed, muted)
            if isMain {
                var badgeX = box.minX + 5
                if abs(clip.speed - 1.0) > 1e-3 && box.width > 36 {
                    let pill = CGRect(x: badgeX, y: box.minY + 4, width: 32, height: 15)
                    layer.fill(RoundedRectangle(cornerRadius: 4).path(in: pill), with: .color(Color.black.opacity(0.65)))
                    layer.draw(
                        Text(String(format: "%.1fx", clip.speed)).font(.system(size: 9, weight: .semibold)).foregroundColor(.white),
                        at: CGPoint(x: pill.midX, y: pill.midY),
                        anchor: .center
                    )
                    badgeX += 36
                }
                if clip.muted && box.width > 28 {
                    let pill = CGRect(x: badgeX, y: box.minY + 4, width: 18, height: 15)
                    layer.fill(RoundedRectangle(cornerRadius: 4).path(in: pill), with: .color(Color.black.opacity(0.65)))
                    layer.draw(
                        Image(systemName: "speaker.slash.fill"),
                        in: CGRect(x: pill.midX - 5, y: pill.midY - 4.5, width: 10, height: 9)
                    )
                }
            }

            // Effects dot indicator
            if !clip.videoEffects.isEmpty && clip.kind != .transition && box.width > 18 {
                layer.fill(
                    Path(ellipseIn: CGRect(x: box.maxX - 10, y: box.minY + 4, width: 6, height: 6)),
                    with: .color(ConcatColors.accent)
                )
            }
        }
    }

    private func drawMainExtras(ctx: inout GraphicsContext, mainRow: LaneRow, centre: CGFloat) {
        let zeroX = xOf(0, centre: centre)
        let mainClips = view.clips.filter { $0.trackId == mainRow.track.id }.sorted { $0.start < $1.start }

        // 1. Cover square
        let coverRect = coverButtonRect(mainRow: mainRow, zeroX: zeroX)
        let coverShape = RoundedRectangle(cornerRadius: 6).path(in: coverRect)
        ctx.drawLayer { layer in
            layer.clip(to: coverShape)
            layer.fill(coverShape, with: .color(ConcatColors.launchRaised))
            if let img = coverImage {
                layer.draw(Image(uiImage: img), in: coverRect)
            } else if let first = mainClips.first,
                      let media = view.mediaOf(first),
                      let strip = mediaCache.strip(file: media.path, from: first.sourceStart, to: first.sourceStart + 0.5, count: 1, height: 112) {
                layer.draw(Image(uiImage: strip), in: coverRect)
            }
            let bar = CGRect(x: coverRect.minX, y: coverRect.maxY - 16, width: coverRect.width, height: 16)
            layer.fill(Path(bar), with: .color(Color.black.opacity(0.72)))
            layer.draw(
                Text("Cover").font(.system(size: 9, weight: .semibold)).foregroundColor(.white),
                at: CGPoint(x: bar.midX, y: bar.midY),
                anchor: .center
            )
        }
        ctx.stroke(coverShape, with: .color(ConcatColors.lineStrong), lineWidth: 1)

        // 2. Main Track Sound Toggle
        let mainVideos = mainClips.filter { $0.kind == .video }
        if !mainVideos.isEmpty {
            let allMuted = mainVideos.allSatisfy(\.muted)
            let soundCenter = soundToggleCenter(mainRow: mainRow, coverRect: coverRect)
            let circle = CGRect(x: soundCenter.x - 15, y: soundCenter.y - 15, width: 30, height: 30)
            ctx.fill(Path(ellipseIn: circle), with: .color(ConcatColors.raised))
            let icon = Text(Image(systemName: allMuted ? "speaker.slash.fill" : "speaker.wave.2.fill"))
                .font(.system(size: 13))
                .foregroundColor(allMuted ? ConcatColors.fgDim : ConcatColors.fg)
            ctx.draw(icon, at: soundCenter, anchor: .center)
            ctx.draw(
                Text(allMuted ? "Muted" : "Sound").font(.system(size: 8, weight: .medium)).foregroundColor(ConcatColors.fgMuted),
                at: CGPoint(x: soundCenter.x, y: soundCenter.y + 22),
                anchor: .center
            )
        }

        // 3. Cut transition buttons between touching main clips
        if mainClips.count >= 2 {
            let transitions = view.clips.filter { $0.kind == .transition }
            for i in 0..<(mainClips.count - 1) {
                let a = mainClips[i]
                let b = mainClips[i + 1]
                guard abs(a.end - b.start) <= 1e-3 else { continue }
                guard a.id != selectedId && b.id != selectedId else { continue }
                let cx = xOf(b.start, centre: centre)
                let rect = CGRect(x: cx - 11, y: mainRow.center - 11, width: 22, height: 22)
                let hasTrans = transitions.contains { $0.start <= b.start && $0.end >= b.start }
                ctx.fill(
                    RoundedRectangle(cornerRadius: 5).path(in: rect),
                    with: .color(hasTrans ? ConcatColors.accent : .white)
                )
                let glyph = Text(Image(systemName: "square.on.square.intersection.dashed"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(ConcatColors.onAccent)
                ctx.draw(glyph, at: CGPoint(x: rect.midX, y: rect.midY), anchor: .center)
            }
        }

        // 4. Add Media + Button
        let mainEnd = mainClips.map(\.end).max() ?? 0.0
        let addRect = addMediaRect(mainRow: mainRow, mainEndX: xOf(mainEnd, centre: centre))
        ctx.fill(RoundedRectangle(cornerRadius: 8).path(in: addRect), with: .color(.white))
        ctx.draw(
            Text(Image(systemName: "plus")).font(.system(size: 18, weight: .bold)).foregroundColor(ConcatColors.page),
            at: CGPoint(x: addRect.midX, y: addRect.midY),
            anchor: .center
        )
        if mainClips.isEmpty {
            ctx.draw(
                Text("Add media").font(.system(size: 13, weight: .medium)).foregroundColor(ConcatColors.fgMuted),
                at: CGPoint(x: addRect.maxX + 10, y: addRect.midY),
                anchor: .leading
            )
        }
    }

    private func drawSelectionFrame(ctx: inout GraphicsContext, box: CGRect, duration: Double, showDuration: Bool) {
        let border = RoundedRectangle(cornerRadius: 6).path(in: box)
        ctx.stroke(border, with: .color(ConcatColors.accent), lineWidth: 3)

        let leftHandle = CGRect(x: box.minX - Self.handleWidth, y: box.minY, width: Self.handleWidth, height: box.height)
        let rightHandle = CGRect(x: box.maxX, y: box.minY, width: Self.handleWidth, height: box.height)

        let leftPath = RoundedCorners(radius: 6, corners: [.topLeft, .bottomLeft]).path(in: leftHandle)
        let rightPath = RoundedCorners(radius: 6, corners: [.topRight, .bottomRight]).path(in: rightHandle)
        ctx.fill(leftPath, with: .color(.white))
        ctx.fill(rightPath, with: .color(.white))

        let gripH = min(22, box.height * 0.45)
        for rect in [leftHandle, rightHandle] {
            let grip = CGRect(x: rect.midX - 1, y: rect.midY - gripH / 2, width: 2, height: gripH)
            ctx.fill(Capsule().path(in: grip), with: .color(ConcatColors.page))
        }

        if showDuration && box.width > 34 {
            let pill = CGRect(x: box.minX + 5, y: box.maxY - 19, width: 38, height: 15)
            ctx.fill(RoundedRectangle(cornerRadius: 4).path(in: pill), with: .color(Color.black.opacity(0.7)))
            ctx.draw(
                Text(secondsLabel(duration)).font(.system(size: 9, weight: .semibold).monospacedDigit()).foregroundColor(.white),
                at: CGPoint(x: pill.midX, y: pill.midY),
                anchor: .center
            )
        }
    }

    private func drawNewLaneLine(ctx: inout GraphicsContext, y: CGFloat, width: CGFloat) {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: y))
        p.addLine(to: CGPoint(x: width, y: y))
        ctx.stroke(p, with: .color(ConcatColors.accent), style: StrokeStyle(lineWidth: 2, dash: [12, 8]))
    }

    // MARK: - Button Hit Geometry

    private func coverButtonRect(mainRow: LaneRow, zeroX: CGFloat) -> CGRect {
        let side = mainRow.height
        return CGRect(x: zeroX - 12 - side, y: mainRow.y, width: side, height: side)
    }

    private func soundToggleCenter(mainRow: LaneRow, coverRect: CGRect) -> CGPoint {
        CGPoint(x: coverRect.minX - 10 - 15, y: mainRow.center - 6)
    }

    private func addMediaRect(mainRow: LaneRow, mainEndX: CGFloat) -> CGRect {
        CGRect(x: mainEndX + 12, y: mainRow.center - 20, width: 40, height: 40)
    }

    // MARK: - Snapping & Trim Clamping

    private func snapTargets(excluding clipId: String) -> [Double] {
        var targets: [Double] = [0.0, position]
        for c in view.clips where c.id != clipId {
            targets.append(c.start)
            targets.append(c.end)
        }
        return targets
    }

    private func snapTime(_ raw: Double, excluding clipId: String) -> (Double, Double?) {
        let tol = Double(Self.snapPx / max(1, pxPerSecond))
        var best: Double? = nil
        var bestDist = tol
        for target in snapTargets(excluding: clipId) {
            let d = abs(raw - target)
            if d <= bestDist {
                bestDist = d
                best = target
            }
        }
        if let best {
            return (best, best)
        }
        return (raw, nil)
    }

    private func trimBounds(clip: Clip, edge: String) -> (min: Double, max: Double) {
        let neighbors = view.clips.filter { $0.trackId == clip.trackId && $0.id != clip.id }
        let mediaDur = (clip.kind == .video || clip.kind == .audio) ? view.mediaOf(clip)?.duration : nil
        let spd = max(0.05, clip.speed)

        if edge == "start" {
            let prevEnd = neighbors.filter { $0.end <= clip.start + 1e-4 }.map(\.end).max() ?? 0.0
            let byNeighbor = prevEnd - clip.start
            let bySource = -clip.sourceStart / spd
            let minD = max(byNeighbor, bySource, -clip.start)
            let maxD = clip.duration - Self.minClipLength
            return (min(minD, 0), max(maxD, 0))
        } else {
            let nextStart = neighbors.filter { $0.start >= clip.end - 1e-4 }.map(\.start).min()
            let minD = -(clip.duration - Self.minClipLength)
            var maxD = 3600.0
            if let nextStart {
                maxD = min(maxD, nextStart - clip.end)
            }
            if let mediaDur {
                let remainingSource = max(0.0, mediaDur - (clip.sourceStart + clip.duration * spd))
                maxD = min(maxD, remainingSource / spd)
            }
            return (min(minD, 0), max(maxD, 0))
        }
    }

    // MARK: - Gestures

    private func primaryGesture(size: CGSize, rows: [LaneRow], centre: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                touchDown = true
                if case .none = interaction {
                    // Check trim handles of currently selected clip first
                    if let selId = selectedId,
                       let clip = view.clip(selId),
                       let row = rows.first(where: { $0.track.id == clip.trackId }) {
                        let left = xOf(clip.start, centre: centre)
                        let right = xOf(clip.end, centre: centre)
                        let yOK = value.startLocation.y >= row.y - 6 && value.startLocation.y <= row.y + row.height + 6
                        if yOK {
                            if value.startLocation.x >= left - Self.handleWidth - 10 && value.startLocation.x <= left + 8 {
                                let bounds = trimBounds(clip: clip, edge: "start")
                                interaction = .trim(clip: clip, edge: "start", delta: 0, minDelta: bounds.min, maxDelta: bounds.max)
                                return
                            }
                            if value.startLocation.x >= right - 8 && value.startLocation.x <= right + Self.handleWidth + 10 {
                                let bounds = trimBounds(clip: clip, edge: "end")
                                interaction = .trim(clip: clip, edge: "end", delta: 0, minDelta: bounds.min, maxDelta: bounds.max)
                                return
                            }
                        }
                    }

                    let dx = value.translation.width
                    let dy = value.translation.height
                    if hypot(dx, dy) > 6 {
                        if abs(dy) > abs(dx) * 1.4 {
                            dragBaseScrollY = scrollY
                            userScrolledV = true
                            interaction = .scrollVertical
                        } else {
                            dragBasePos = position
                            interaction = .scrubHorizontal
                        }
                    }
                }

                switch interaction {
                case .trim(let clip, let edge, _, let minD, let maxD):
                    var rawDelta = Double(value.translation.width / pxPerSecond)
                    let edgeTime = (edge == "start" ? clip.start : clip.end) + rawDelta
                    let (snapped, hit) = snapTime(edgeTime, excluding: clip.id)
                    if hit != nil {
                        if snappedAt != hit { UISelectionFeedbackGenerator().selectionChanged() }
                        rawDelta = snapped - (edge == "start" ? clip.start : clip.end)
                    }
                    snappedAt = hit
                    let clamped = min(max(rawDelta, minD), maxD)
                    interaction = .trim(clip: clip, edge: edge, delta: clamped, minDelta: minD, maxDelta: maxD)

                case .scrubHorizontal:
                    let nextPos = dragBasePos - Double(value.translation.width / pxPerSecond)
                    onScrub(nextPos)

                case .scrollVertical:
                    scrollY = max(0, dragBaseScrollY - value.translation.height)

                default:
                    break
                }
            }
            .onEnded { value in
                touchDown = false
                snappedAt = nil
                let current = interaction
                interaction = .none

                switch current {
                case .trim(let clip, let edge, let delta, _, _):
                    if abs(delta) > 1e-4 {
                        onTrim(clip.id, edge, delta)
                    }
                case .scrubHorizontal:
                    // Gentle predicted fling
                    let predictedDx = value.predictedEndTranslation.width - value.translation.width
                    if abs(predictedDx) > 30 {
                        let target = position - Double((predictedDx * 0.45) / pxPerSecond)
                        onScrub(target)
                    }
                case .none:
                    handleTap(at: value.location, rows: rows, centre: centre)
                default:
                    break
                }
            }
    }

    private func handleTap(at point: CGPoint, rows: [LaneRow], centre: CGFloat) {
        if let mainRow = rows.first(where: \.isMain) {
            let zeroX = xOf(0, centre: centre)
            let mainClips = view.clips.filter { $0.trackId == mainRow.track.id }.sorted { $0.start < $1.start }

            // 1. Cut transition buttons
            if mainClips.count >= 2 {
                for i in 0..<(mainClips.count - 1) {
                    let a = mainClips[i]
                    let b = mainClips[i + 1]
                    guard abs(a.end - b.start) <= 1e-3, a.id != selectedId, b.id != selectedId else { continue }
                    let cx = xOf(b.start, centre: centre)
                    if abs(point.x - cx) <= 18 && abs(point.y - mainRow.center) <= 18 {
                        onOpenTransition(b.id)
                        return
                    }
                }
            }

            // 2. Add media +
            let mainEnd = mainClips.map(\.end).max() ?? 0.0
            let addRect = addMediaRect(mainRow: mainRow, mainEndX: xOf(mainEnd, centre: centre)).insetBy(dx: -10, dy: -10)
            if addRect.contains(point) {
                onAddMedia()
                return
            }

            // 3. Cover square
            let coverRect = coverButtonRect(mainRow: mainRow, zeroX: zeroX)
            if coverRect.insetBy(dx: -6, dy: -6).contains(point) {
                onSelect(nil)
                onOpenCover()
                return
            }

            // 4. Main sound toggle
            let videos = mainClips.filter { $0.kind == .video }
            if !videos.isEmpty {
                let sc = soundToggleCenter(mainRow: mainRow, coverRect: coverRect)
                if hypot(point.x - sc.x, point.y - sc.y) <= 24 {
                    let shouldMute = videos.contains { !$0.muted }
                    onToggleMainSound(mainRow.track.id, shouldMute)
                    return
                }
            }
        }

        // 5. Clip hit test
        if let hit = clipAt(point: point, rows: rows, centre: centre) {
            onSelect(hit.id == selectedId ? nil : hit.id)
        } else {
            onSelect(nil)
        }
    }

    private func clipAt(point: CGPoint, rows: [LaneRow], centre: CGFloat) -> Clip? {
        guard let row = rows.first(where: { point.y >= $0.y && point.y <= $0.y + $0.height }) else {
            return nil
        }
        let t = timeOf(point.x, centre: centre)
        return view.clips.first { $0.trackId == row.track.id && t >= $0.start && t <= $0.end }
    }

    private func handleLongPressDrag(drag: DragGesture.Value, size: CGSize, rows: [LaneRow], centre: CGFloat) {
        if case .move(let clip, _, _) = interaction {
            let rawStart = max(0.0, clip.start + Double(drag.translation.width / pxPerSecond))
            let (sStart, hitStart) = snapTime(rawStart, excluding: clip.id)
            let (sEnd, hitEnd) = snapTime(rawStart + clip.duration, excluding: clip.id)
            var nextStart = rawStart
            var hit: Double? = nil
            if let hitStart {
                nextStart = sStart
                hit = hitStart
            } else if let hitEnd {
                nextStart = max(0.0, sEnd - clip.duration)
                hit = hitEnd
            }
            if hit != nil && hit != snappedAt {
                UISelectionFeedbackGenerator().selectionChanged()
            }
            snappedAt = hit

            let y = drag.location.y
            let rowIdx: Int
            if let first = rows.first, y < first.y - 6 {
                rowIdx = -1
            } else if let last = rows.last, y > last.y + last.height + 6 {
                rowIdx = rows.count
            } else if let found = rows.firstIndex(where: { y >= $0.y - 4 && y <= $0.y + $0.height + 4 }) {
                rowIdx = found
            } else {
                rowIdx = rows.firstIndex(where: { $0.track.id == clip.trackId }) ?? 0
            }
            interaction = .move(clip: clip, start: nextStart, rowIndex: rowIdx)
        } else if let hit = clipAt(point: drag.startLocation, rows: rows, centre: centre) {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            onSelect(hit.id)
            let idx = rows.firstIndex(where: { $0.track.id == hit.trackId }) ?? 0
            interaction = .move(clip: hit, start: hit.start, rowIndex: idx)
        }
    }

    private func finishLongPressMove(rows: [LaneRow]) {
        snappedAt = nil
        guard case .move(let clip, let newStart, let rowIdx) = interaction else { return }
        interaction = .none

        let target: LaneTarget
        if rowIdx < 0 {
            target = .newTop
        } else if rowIdx >= rows.count {
            target = .newBottom
        } else {
            target = .existing(rows[rowIdx].track.id)
        }

        let laneChanged: Bool
        switch target {
        case .existing(let tid): laneChanged = tid != clip.trackId
        case .newTop, .newBottom: laneChanged = true
        }

        if laneChanged || abs(newStart - clip.start) > 1e-4 {
            onMove(clip.id, newStart, target)
        }
    }
}
