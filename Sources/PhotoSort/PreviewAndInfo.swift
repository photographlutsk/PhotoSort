import SwiftUI
import AppKit
import AVFoundation
import AVKit

struct PreviewView: View {
    @EnvironmentObject var lib: Library
    @LocalState var image: NSImage? = nil
    @LocalState var shownURL: URL? = nil
    @LocalState var fullImage: NSImage? = nil
    @LocalState var displayImage: NSImage? = nil
    @LocalState var displayRotation: Int = 0
    @LocalState var loadingFull = false

    private func computeRotated(_ img: NSImage, rotation: Int, isVideo: Bool) -> NSImage {
        guard !isVideo, rotation != 0 else { return img }
        return ImageLoader.rotatedImage(img, degrees: rotation)
    }

    private func syncDisplayImage() {
        guard let item = lib.focusedItem, !item.isVideo else { displayImage = nil; return }
        guard let base = fullImage ?? image else { displayImage = nil; return }
        let rot = item.ann.rotation
        if fullImage != nil {
            // fullImage is already rotated off-thread when loaded for the current rotation
            if displayRotation == rot && displayImage === fullImage { return }
            displayImage = computeRotated(base, rotation: rot, isVideo: false)
            displayRotation = rot
        } else {
            displayImage = computeRotated(base, rotation: rot, isVideo: false)
            displayRotation = rot
        }
    }

    private var effectiveTransitionDuration: Double {
        min(lib.slideshowTransitionDuration, max(0.15, lib.slideshowInterval * 0.8))
    }

    var body: some View {
        ZStack {
            (lib.isFullscreen ? Color.black : Color(white: 0.08)).ignoresSafeArea()
            if let item = lib.focusedItem, item.isVideo {
                VideoPreviewContainer(item: item)
                    .padding(.horizontal, lib.isFullscreen ? 0 : 24)
                    .padding(.top, lib.isFullscreen ? 0 : 36)
                    .padding(.bottom, lib.isFullscreen ? 0 : 108)
            } else if let display = displayImage {
                if lib.isSlideshowRunning && !lib.zoomed {
                    SharpSlideshowView(
                        image: display,
                        imageID: shownURL,
                        transition: lib.slideshowTransition,
                        duration: effectiveTransitionDuration,
                        isFullscreen: lib.isFullscreen
                    )
                    .ignoresSafeArea()
                    .overlay(alignment: .topLeading) {
                        if loadingFull && fullImage == nil && !lib.isFullscreen {
                            ProgressView().controlSize(.small).tint(.white).padding(16)
                        }
                    }
                } else {
                    ZoomableImageView(
                        image: display,
                        itemID: lib.focusID,
                        rotation: lib.focusedItem?.ann.rotation ?? 0,
                        targetZoom: lib.zoomScale,
                        zoomCommandVersion: lib.zoomCommandVersion,
                        isFullscreen: lib.isFullscreen,
                        onMagnificationChanged: { mag in
                            lib.syncZoomFromScrollView(mag)
                        },
                        onSwipe: { delta in
                            lib.moveFocus(by: delta)
                        }
                    )
                    .ignoresSafeArea()
                    .overlay(alignment: .topLeading) {
                        if loadingFull && fullImage == nil && !lib.isFullscreen {
                            ProgressView().controlSize(.small).tint(.white).padding(16)
                        }
                    }
                }
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }

            if let item = lib.focusedItem, (!lib.isFullscreen || lib.fullscreenHUDVisible) {
                VStack {
                    HStack(spacing: 10) {
                        if lib.isSlideshowRunning {
                            HStack(spacing: 6) {
                                Image(systemName: "play.fill").font(.system(size: 10))
                                Text("\(tr("Слайдшоу", "Slideshow")) · \(Int(lib.slideshowInterval.rounded()))\(tr("с", "s"))")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(Color.black.opacity(0.65), in: Capsule())
                        }
                        Spacer()
                        if lib.isFullscreen {
                            Button { lib.exitFullscreen() } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                                        .font(.system(size: 12, weight: .semibold))
                                    Text(tr("Вийти з повного екрана (Esc)", "Exit Fullscreen (Esc)"))
                                        .font(.caption.weight(.semibold))
                                }
                                .foregroundStyle(.white)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Color.black.opacity(0.72), in: Capsule())
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .onHover { lib.setFullscreenHUDHovering($0) }
                        } else {
                            Button { lib.toggleFullscreen() } label: {
                                Image(systemName: "arrow.up.left.and.arrow.down.right.circle.fill")
                                    .font(.system(size: 22)).foregroundStyle(.white.opacity(0.8))
                            }.buttonStyle(.plain).help(tr("Повний екран (F)", "Fullscreen (F)"))
                        }
                        Button { if lib.isFullscreen { lib.exitFullscreen() } else { lib.setTab(.grid) } } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.82))
                        }.buttonStyle(.plain)
                        .help(tr("Закрити перегляд (Esc)", "Close preview (Esc)"))
                        .onHover { if lib.isFullscreen { lib.setFullscreenHUDHovering($0) } }
                    }.padding(14)
                    Spacer()
                    PreviewHUD(item: item, index: (lib.focusedIndex ?? 0) + 1, total: lib.visible.count)
                        .padding(.bottom, 14)
                        .onHover { hovering in
                            if lib.isFullscreen { lib.setFullscreenHUDHovering(hovering) }
                        }
                }
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: lib.fullscreenHUDVisible)
        .contextMenu {
            if let item = lib.focusedItem {
                PhotoContextMenu(item: item)
            }
        }
        .task(id: lib.focusID) {
            guard let item = lib.focusedItem else { return }
            fullImage = nil; loadingFull = false
            lib.syncZoomFromScrollView(1.0)
            if item.isVideo { image = nil; displayImage = nil; shownURL = item.url; return }
            let url = item.url
            let rot = item.ann.rotation
            let slideshow = lib.isSlideshowRunning

            if let c = PreviewCache.shared.cached(url) {
                let disp: NSImage
                if rot != 0 {
                    disp = await Task.detached(priority: .userInitiated) {
                        ImageLoader.rotatedImage(c, degrees: rot)
                    }.value
                } else {
                    disp = c
                }
                if !Task.isCancelled, lib.focusID == url {
                    image = c; displayImage = disp; displayRotation = rot; shownURL = url
                }
            } else if slideshow && displayImage != nil {
                // During slideshow, keep the previous sharp image visible until the next full preview is ready
                let loaded = await PreviewCache.shared.image(for: url)
                guard !Task.isCancelled, lib.focusID == url, let loaded else { return }
                let curRot = lib.focusedItem?.ann.rotation ?? rot
                let disp: NSImage
                if curRot != 0 {
                    disp = await Task.detached(priority: .userInitiated) {
                        ImageLoader.rotatedImage(loaded, degrees: curRot)
                    }.value
                } else {
                    disp = loaded
                }
                if !Task.isCancelled, lib.focusID == url {
                    image = loaded; displayImage = disp; displayRotation = curRot; shownURL = url
                }
            } else {
                if shownURL != url { image = nil; displayImage = nil }
                if let t = ThumbnailCache.shared.cached(url) { image = t; syncDisplayImage() }
                let l = await PreviewCache.shared.image(for: url)
                if !Task.isCancelled, lib.focusID == url {
                    image = l; shownURL = url; syncDisplayImage()
                }
            }
            if lib.zoomed { await loadFull(url, rotation: item.ann.rotation) }
        }
        .onChange(of: lib.focusedItem?.ann.rotation ?? 0) { newRot in
            guard let item = lib.focusedItem, !item.isVideo else { return }
            if let base = fullImage {
                let url = item.url
                Task {
                    let rotated = await Task.detached(priority: .userInitiated) {
                        ImageLoader.rotatedImage(base, degrees: newRot)
                    }.value
                    if lib.focusID == url {
                        displayImage = rotated
                        displayRotation = newRot
                    }
                }
            } else if let base = image {
                displayImage = computeRotated(base, rotation: newRot, isVideo: false)
                displayRotation = newRot
            }
        }
        .onChange(of: lib.zoomed) { z in
            guard z, fullImage == nil, !loadingFull, let item = lib.focusedItem, !item.isVideo else { return }
            Task { await loadFull(item.url, rotation: item.ann.rotation) }
        }
    }

    private func loadFull(_ url: URL, rotation: Int) async {
        loadingFull = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let loaded = await Task.detached(priority: .userInitiated) { () -> (raw: NSImage, display: NSImage)? in
            guard let cg = ImageLoader.fullImage(url: url) else { return nil }
            let raw = ImageLoader.nsImage(cg, scale: scale)
            let disp = rotation != 0 ? ImageLoader.rotatedImage(raw, degrees: rotation) : raw
            return (raw, disp)
        }.value
        guard lib.focusID == url else { return }
        loadingFull = false
        if let loaded {
            fullImage = loaded.raw
            let curRot = lib.focusedItem?.ann.rotation ?? rotation
            if curRot == rotation {
                displayImage = loaded.display
                displayRotation = rotation
            } else {
                displayImage = computeRotated(loaded.raw, rotation: curRot, isVideo: false)
                displayRotation = curRot
            }
        }
    }
}

// MARK: - Різкі GPU-переходи слайдшоу (без затемнення й розмиття)

private final class SharpSlideshowNSView: NSView {
    private let outgoingHost = CALayer()
    private let outgoingImg = CALayer()
    private let incomingHost = CALayer()
    private let incomingImg = CALayer()

    private var currentID: URL? = nil
    private var currentCG: CGImage? = nil
    private var animGeneration: Int = 0
    private var isFullscreenMode: Bool = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let root = layer else { return }
        root.masksToBounds = true

        outgoingHost.zPosition = 0
        outgoingHost.masksToBounds = true
        outgoingHost.isOpaque = true
        outgoingHost.opacity = 1.0
        outgoingHost.isHidden = true

        outgoingImg.contentsGravity = .resizeAspect
        outgoingImg.minificationFilter = .trilinear
        outgoingImg.magnificationFilter = .linear
        outgoingImg.isOpaque = false
        outgoingHost.addSublayer(outgoingImg)

        incomingHost.zPosition = 1
        incomingHost.masksToBounds = true
        incomingHost.isOpaque = true
        incomingHost.allowsGroupOpacity = true
        incomingHost.opacity = 1.0

        incomingImg.contentsGravity = .resizeAspect
        incomingImg.minificationFilter = .trilinear
        incomingImg.magnificationFilter = .linear
        incomingImg.isOpaque = false
        incomingHost.addSublayer(incomingImg)

        root.addSublayer(outgoingHost)
        root.addSublayer(incomingHost)

        applyBackground(isFullscreen: false)
        syncBackingScale()
    }
    required init?(coder: NSCoder) { fatalError() }

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
    }

    private func syncBackingScale() {
        let s = backingScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contentsScale = s
        outgoingHost.contentsScale = s
        outgoingImg.contentsScale = s
        incomingHost.contentsScale = s
        incomingImg.contentsScale = s
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        syncBackingScale()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        syncBackingScale()
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingHost.frame = bounds
        outgoingImg.frame = outgoingHost.bounds
        incomingHost.frame = bounds
        incomingImg.frame = incomingHost.bounds
        CATransaction.commit()
    }

    func applyBackground(isFullscreen: Bool) {
        isFullscreenMode = isFullscreen
        let bg = (isFullscreen ? NSColor.black : NSColor(white: 0.08, alpha: 1.0)).cgColor
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.backgroundColor = bg
        outgoingHost.backgroundColor = bg
        incomingHost.backgroundColor = bg
        CATransaction.commit()
    }

    func show(image: NSImage, imageID: URL?, transition: SlideshowTransition, duration: Double, isFullscreen: Bool) {
        if isFullscreen != isFullscreenMode {
            applyBackground(isFullscreen: isFullscreen)
        }
        syncBackingScale()
        var rect = NSRect(origin: .zero, size: image.size)
        guard let nextCG = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return }

        // First image or same imageID update (e.g. full-res upgrade or rotation)
        if currentID == nil || currentID == imageID {
            animGeneration += 1
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outgoingHost.removeAllAnimations()
            incomingHost.removeAllAnimations()
            outgoingHost.isHidden = true
            outgoingImg.contents = nil
            outgoingHost.transform = CATransform3DIdentity
            incomingHost.opacity = 1.0
            incomingHost.transform = CATransform3DIdentity
            incomingImg.contents = nextCG
            CATransaction.commit()
            currentID = imageID
            currentCG = nextCG
            return
        }

        let prevCG = currentCG
        currentID = imageID
        currentCG = nextCG

        animGeneration += 1
        let gen = animGeneration

        if transition == .none || prevCG == nil || duration <= 0.01 {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outgoingHost.removeAllAnimations()
            incomingHost.removeAllAnimations()
            outgoingHost.isHidden = true
            outgoingImg.contents = nil
            outgoingHost.transform = CATransform3DIdentity
            incomingHost.opacity = 1.0
            incomingHost.transform = CATransform3DIdentity
            incomingImg.contents = nextCG
            CATransaction.commit()
            return
        }

        let timing = CAMediaTimingFunction(name: .easeInEaseOut)

        // Place sharp outgoing image on z=0 at FULL opacity=1.0
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        outgoingHost.removeAllAnimations()
        incomingHost.removeAllAnimations()
        outgoingHost.frame = bounds
        outgoingImg.frame = outgoingHost.bounds
        outgoingImg.contents = prevCG
        outgoingHost.opacity = 1.0
        outgoingHost.transform = CATransform3DIdentity
        outgoingHost.isHidden = false

        // Place sharp incoming image on opaque z=1 host
        incomingHost.frame = bounds
        incomingImg.frame = incomingHost.bounds
        incomingImg.contents = nextCG
        if transition == .fade {
            incomingHost.opacity = 0.0
            incomingHost.transform = CATransform3DIdentity
        } else {
            incomingHost.opacity = 1.0
            incomingHost.transform = CATransform3DMakeTranslation(bounds.width, 0, 0)
        }
        CATransaction.commit()

        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in
            guard let self, self.animGeneration == gen else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.outgoingHost.isHidden = true
            self.outgoingImg.contents = nil
            self.outgoingHost.transform = CATransform3DIdentity
            self.incomingHost.opacity = 1.0
            self.incomingHost.transform = CATransform3DIdentity
            CATransaction.commit()
        }

        if transition == .fade {
            // Mathematically exact linear dissolve: outgoing stays at 1.0, incoming fades 0 -> 1 (0% dimming)
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 0.0
            fade.toValue = 1.0
            fade.duration = duration
            fade.timingFunction = timing
            incomingHost.add(fade, forKey: "slideshowFade")
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            incomingHost.opacity = 1.0
            CATransaction.commit()
        } else {
            let w = bounds.width
            let outSlide = CABasicAnimation(keyPath: "transform.translation.x")
            outSlide.fromValue = 0.0
            outSlide.toValue = -w
            outSlide.duration = duration
            outSlide.timingFunction = timing
            outgoingHost.add(outSlide, forKey: "slideshowOutSlide")

            let inSlide = CABasicAnimation(keyPath: "transform.translation.x")
            inSlide.fromValue = w
            inSlide.toValue = 0.0
            inSlide.duration = duration
            inSlide.timingFunction = timing
            incomingHost.add(inSlide, forKey: "slideshowInSlide")

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            outgoingHost.transform = CATransform3DMakeTranslation(-w, 0, 0)
            incomingHost.transform = CATransform3DIdentity
            CATransaction.commit()
        }
        CATransaction.commit()
    }
}

private struct SharpSlideshowView: NSViewRepresentable {
    let image: NSImage
    let imageID: URL?
    let transition: SlideshowTransition
    let duration: Double
    let isFullscreen: Bool

    func makeNSView(context: Context) -> SharpSlideshowNSView {
        let v = SharpSlideshowNSView(frame: .zero)
        v.show(image: image, imageID: imageID, transition: transition, duration: duration, isFullscreen: isFullscreen)
        return v
    }

    func updateNSView(_ nsView: SharpSlideshowNSView, context: Context) {
        nsView.show(image: image, imageID: imageID, transition: transition, duration: duration, isFullscreen: isFullscreen)
    }
}

// MARK: - Нативний плавний GPU-зум (120Hz) у точку курсора + перегортання тачпадом

private final class CenteringClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var rect = super.constrainBoundsRect(proposedBounds)
        guard let doc = documentView else { return rect }
        if rect.size.width > doc.frame.size.width {
            rect.origin.x = (doc.frame.size.width - rect.size.width) * 0.5
        }
        if rect.size.height > doc.frame.size.height {
            rect.origin.y = (doc.frame.size.height - rect.size.height) * 0.5
        }
        return rect
    }
}

private final class ZoomImageCanvasView: NSView {
    private var currentImage: NSImage? = nil

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.contentsGravity = .resize
        layer?.minificationFilter = .trilinear
        layer?.magnificationFilter = .linear
        layer?.isOpaque = false
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isOpaque: Bool { false }

    func updateImage(_ img: NSImage) {
        if currentImage === img { return }
        currentImage = img
        var rect = NSRect(origin: .zero, size: img.size)
        let cg = img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = cg
        CATransaction.commit()
    }
}

private final class SmoothZoomScrollView: NSScrollView {
    var onMagnificationChanged: ((Double) -> Void)?
    var onSwipe: ((Int) -> Void)?
    var isFullscreen: Bool = false {
        didSet {
            if oldValue != isFullscreen && lastAspect > 0 {
                updateCanvasFitFrame(aspect: lastAspect, forceCenter: magnification <= 1.01)
            }
        }
    }

    private var lastPanPoint: NSPoint? = nil
    private var lastLayoutSize: NSSize = .zero
    private var lastAspect: CGFloat = 0
    private let canvas = ZoomImageCanvasView(frame: .zero)

    private var zoomAnimTimer: Timer? = nil
    private var animTargetMag: CGFloat = 1.0
    private var animAnchorDoc: NSPoint = .zero
    private var animLastTick: TimeInterval = 0
    private var lastReportTime: TimeInterval = 0
    private var lastReportedMag: Double = 1.0

    private var swipeAccumX: CGFloat = 0
    private var swipeTriggeredForGesture = false
    private var lastDiscreteSwipeTime: TimeInterval = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let clip = CenteringClipView()
        clip.drawsBackground = false
        contentView = clip
        documentView = canvas
        drawsBackground = false
        hasHorizontalScroller = false
        hasVerticalScroller = false
        autohidesScrollers = true
        allowsMagnification = true
        minMagnification = 1.0
        maxMagnification = 8.0
        magnification = 1.0
        scrollerStyle = .overlay

        NotificationCenter.default.addObserver(self, selector: #selector(handleLiveMagnifyStart), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLiveMagnifyEnd), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit {
        stopZoomAnimation()
        NotificationCenter.default.removeObserver(self)
    }

    private func reportMagnification(force: Bool = false) {
        let now = ProcessInfo.processInfo.systemUptime
        let m = Double(magnification)
        if !force && (now - lastReportTime < 0.035 || abs(m - lastReportedMag) < 0.006) {
            return
        }
        lastReportTime = now
        lastReportedMag = m
        DispatchQueue.main.async { [weak self] in
            self?.onMagnificationChanged?(m)
        }
    }

    @objc private func handleLiveMagnifyStart() {
        stopZoomAnimation()
        reportMagnification(force: true)
    }

    @objc private func handleLiveMagnifyEnd() {
        animTargetMag = magnification
        reportMagnification(force: true)
    }

    override func magnify(with event: NSEvent) {
        stopZoomAnimation()
        super.magnify(with: event)
        animTargetMag = magnification
        reportMagnification(force: event.phase == .ended || event.phase == .cancelled)
    }

    override func smartMagnify(with event: NSEvent) {
        let ptInDoc = canvas.convert(event.locationInWindow, from: nil)
        let nextMag: CGFloat = (zoomAnimTimer != nil ? animTargetMag : magnification) > 1.05 ? 1.0 : 2.5
        animateZoom(to: nextMag, centeredAt: ptInDoc)
    }

    func setImage(_ img: NSImage, resetZoom: Bool) {
        canvas.updateImage(img)
        let s = img.size
        let aspect = (s.width > 0 && s.height > 0) ? (s.width / s.height) : 1.0
        if resetZoom {
            stopZoomAnimation()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            magnification = 1.0
            CATransaction.commit()
            animTargetMag = 1.0
            lastAspect = aspect
            updateCanvasFitFrame(aspect: aspect, forceCenter: true)
            reportMagnification(force: true)
        } else if abs(aspect - lastAspect) > 0.005 || canvas.frame.size.width < 10 {
            lastAspect = aspect
            updateCanvasFitFrame(aspect: aspect, forceCenter: magnification <= 1.01)
        }
    }

    private func animateZoom(to target: CGFloat, centeredAt docPoint: NSPoint) {
        let clamped = max(1.0, min(8.0, target))
        animTargetMag = clamped
        animAnchorDoc = docPoint
        if abs(magnification - clamped) < 0.003 {
            stopZoomAnimation()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            setMagnification(clamped, centeredAt: clamped <= 1.01 ? NSPoint(x: canvas.bounds.midX, y: canvas.bounds.midY) : docPoint)
            CATransaction.commit()
            reportMagnification(force: true)
            return
        }
        if zoomAnimTimer == nil {
            animLastTick = ProcessInfo.processInfo.systemUptime
            let t = Timer(timeInterval: 1.0 / 120.0, repeats: true) { [weak self] _ in
                self?.stepZoomAnimation()
            }
            RunLoop.main.add(t, forMode: .common)
            zoomAnimTimer = t
        }
    }

    private func stepZoomAnimation() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = CGFloat(min(0.05, max(0.001, now - animLastTick)))
        animLastTick = now

        let cur = magnification
        let target = animTargetMag
        let alpha = 1.0 - exp(-dt * 18.0)
        var next = cur + (target - cur) * alpha

        if abs(target - next) < 0.004 {
            next = target
            stopZoomAnimation()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let anchor = target <= 1.01 ? NSPoint(x: canvas.bounds.midX, y: canvas.bounds.midY) : animAnchorDoc
            setMagnification(next, centeredAt: anchor)
            CATransaction.commit()
            reportMagnification(force: true)
            return
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let anchor = target <= 1.01 ? NSPoint(x: canvas.bounds.midX, y: canvas.bounds.midY) : animAnchorDoc
        setMagnification(next, centeredAt: anchor)
        CATransaction.commit()
        reportMagnification(force: false)
    }

    private func stopZoomAnimation() {
        zoomAnimTimer?.invalidate()
        zoomAnimTimer = nil
    }

    func applyCommandZoom(_ target: Double) {
        let centerInDoc = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        animateZoom(to: CGFloat(target), centeredAt: centerInDoc)
    }

    override func layout() {
        super.layout()
        if bounds.size != lastLayoutSize && bounds.size.width > 10 && bounds.size.height > 10 {
            lastLayoutSize = bounds.size
            if lastAspect > 0 {
                updateCanvasFitFrame(aspect: lastAspect, forceCenter: magnification <= 1.01)
            }
        }
    }

    private func updateCanvasFitFrame(aspect: CGFloat, forceCenter: Bool) {
        let padX: CGFloat = isFullscreen ? 0 : 48
        let padY: CGFloat = isFullscreen ? 0 : 132
        let availW = max(100, bounds.width - padX)
        let availH = max(100, bounds.height - padY)
        let fitW: CGFloat
        let fitH: CGFloat
        if availW / availH > aspect {
            fitH = availH
            fitW = availH * aspect
        } else {
            fitW = availW
            fitH = availW / aspect
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        canvas.frame = NSRect(origin: .zero, size: NSSize(width: fitW.rounded(), height: fitH.rounded()))
        if forceCenter {
            let origin = NSPoint(x: (canvas.frame.width - contentView.bounds.width) * 0.5, y: (canvas.frame.height - contentView.bounds.height) * 0.5)
            contentView.setBoundsOrigin(origin)
            reflectScrolledClipView(contentView)
        }
        CATransaction.commit()
    }

    override func scrollWheel(with event: NSEvent) {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if mods.contains(.option) || mods.contains(.command) {
            let dy = event.scrollingDeltaY
            if abs(dy) > 0.01 {
                let scaleFactor: CGFloat = event.hasPreciseScrollingDeltas ? exp(dy * 0.012) : (dy > 0 ? 1.18 : (1.0 / 1.18))
                let base = zoomAnimTimer != nil ? animTargetMag : magnification
                let ptInDoc = canvas.convert(event.locationInWindow, from: nil)
                animateZoom(to: base * scaleFactor, centeredAt: ptInDoc)
            }
            return
        }
        if magnification > 1.02 {
            super.scrollWheel(with: event)
            return
        }
        // Перегортання фото свайпом двома пальцями вліво / вправо на тачпаді
        if event.phase == .began {
            swipeAccumX = 0
            swipeTriggeredForGesture = false
        }
        if event.momentumPhase != [] {
            return
        }
        if event.phase == .ended || event.phase == .cancelled {
            swipeAccumX = 0
            swipeTriggeredForGesture = false
            return
        }
        let dx = event.scrollingDeltaX
        let dy = event.scrollingDeltaY
        if abs(dx) > abs(dy) && abs(dx) > 0.5 {
            if event.phase == [] {
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastDiscreteSwipeTime > 0.25 {
                    lastDiscreteSwipeTime = now
                    let step = dx < 0 ? 1 : -1
                    DispatchQueue.main.async { [weak self] in self?.onSwipe?(step) }
                }
                return
            }
            if !swipeTriggeredForGesture {
                swipeAccumX += dx
                if abs(swipeAccumX) >= 42 {
                    swipeTriggeredForGesture = true
                    let step = swipeAccumX < 0 ? 1 : -1
                    swipeAccumX = 0
                    DispatchQueue.main.async { [weak self] in self?.onSwipe?(step) }
                }
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 {
            let ptInDoc = canvas.convert(event.locationInWindow, from: nil)
            let nextMag: CGFloat = (zoomAnimTimer != nil ? animTargetMag : magnification) > 1.05 ? 1.0 : 2.5
            animateZoom(to: nextMag, centeredAt: ptInDoc)
            return
        }
        if magnification > 1.01 {
            stopZoomAnimation()
            lastPanPoint = event.locationInWindow
            NSCursor.closedHand.push()
        } else {
            super.mouseDown(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard magnification > 1.01, let prev = lastPanPoint else {
            super.mouseDragged(with: event)
            return
        }
        let cur = event.locationInWindow
        let dx = (cur.x - prev.x) / magnification
        let dy = (cur.y - prev.y) / magnification
        lastPanPoint = cur
        var origin = contentView.bounds.origin
        origin.x -= dx
        origin.y -= dy
        let constrained = contentView.constrainBoundsRect(NSRect(origin: origin, size: contentView.bounds.size))
        contentView.scroll(to: constrained.origin)
        reflectScrolledClipView(contentView)
    }

    override func mouseUp(with event: NSEvent) {
        if lastPanPoint != nil {
            lastPanPoint = nil
            NSCursor.pop()
        } else {
            super.mouseUp(with: event)
        }
    }
}

private struct ZoomPercentageButton: View {
    @ObservedObject var zoomDisplay: ZoomDisplayState
    let accent: Color
    let onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            Text(zoomDisplay.zoomed ? "\(Int((zoomDisplay.scale * 100).rounded()))%" : tr("Вмістити", "Fit"))
                .font(.caption.bold())
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(zoomDisplay.zoomed ? accent : Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
        }
        .buttonStyle(.plain)
        .help(tr("250% / Вмістити (Z)", "250% / Fit (Z)"))
    }
}

struct ZoomableImageView: NSViewRepresentable {
    let image: NSImage
    let itemID: URL?
    let rotation: Int
    let targetZoom: Double
    let zoomCommandVersion: Int
    let isFullscreen: Bool
    let onMagnificationChanged: (Double) -> Void
    let onSwipe: (Int) -> Void

    final class Coordinator {
        var lastItemID: URL? = nil
        var lastRotation: Int = 0
        var lastCommandVersion: Int = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let sv = SmoothZoomScrollView(frame: .zero)
        sv.onMagnificationChanged = onMagnificationChanged
        sv.onSwipe = onSwipe
        sv.isFullscreen = isFullscreen
        context.coordinator.lastItemID = itemID
        context.coordinator.lastRotation = rotation
        context.coordinator.lastCommandVersion = zoomCommandVersion
        sv.setImage(image, resetZoom: true)
        return sv
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        guard let sv = nsView as? SmoothZoomScrollView else { return }
        sv.onMagnificationChanged = onMagnificationChanged
        sv.onSwipe = onSwipe
        sv.isFullscreen = isFullscreen
        let itemChanged = context.coordinator.lastItemID != itemID
        let rotChanged = context.coordinator.lastRotation != rotation
        if itemChanged || rotChanged {
            context.coordinator.lastItemID = itemID
            context.coordinator.lastRotation = rotation
            sv.setImage(image, resetZoom: itemChanged)
        } else {
            sv.setImage(image, resetZoom: false)
        }
        if context.coordinator.lastCommandVersion != zoomCommandVersion {
            context.coordinator.lastCommandVersion = zoomCommandVersion
            sv.applyCommandZoom(targetZoom)
        }
    }
}

// MARK: - Вбудований відеоплеєр для різних форматів

struct VideoPreviewContainer: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var item: PhotoItem
    @LocalState var playable: Bool? = nil
    @LocalState var poster: NSImage? = nil

    var body: some View {
        ZStack {
            if playable == true {
                NativeVideoPlayerView(url: item.url)
                    .id(item.url)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if playable == false {
                VStack(spacing: 14) {
                    if let poster {
                        Image(nsImage: poster).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxHeight: 360).clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: "film.stack").font(.system(size: 56)).foregroundStyle(.white.opacity(0.6))
                    }
                    Text(tr("Формат \(item.ext) потребує зовнішнього плеєра", "Format \(item.ext) requires an external player")).font(.headline).foregroundStyle(.white)
                    Text(tr("macOS не відтворює цей кодек/контейнер напряму, але ви можете відкрити його в плеєрі за 1 клік:", "macOS cannot play this codec/container directly, but you can open it in an external player:"))
                        .font(.callout).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).frame(maxWidth: 420)
                    HStack(spacing: 10) {
                        Button { lib.openExternally([item]) } label: { Label(tr("Відкрити за замовчуванням", "Open Default Player"), systemImage: "play.circle.fill") }
                            .buttonStyle(.borderedProminent)
                        ForEach(EditorFinder.installedVideoPlayers()) { player in
                            Button(player.name) { EditorFinder.open([item.url], in: player) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(24)
            } else {
                ProgressView(tr("Завантаження відео…", "Loading video…")).controlSize(.large).tint(.white)
            }
        }
        .task(id: item.url) {
            playable = nil
            poster = ThumbnailCache.shared.cached(item.url)
            let url = item.url
            let canPlay = await Task.detached(priority: .userInitiated) { () -> Bool in
                let asset = AVURLAsset(url: url)
                let ok = (try? await asset.load(.isPlayable)) ?? false
                if !ok { return false }
                let tracks = (try? await asset.loadTracks(withMediaType: .video)) ?? []
                return !tracks.isEmpty || ok
            }.value
            if !Task.isCancelled, item.url == url {
                playable = canPlay
                if !canPlay, poster == nil {
                    poster = await ThumbnailCache.shared.thumbnail(for: url)
                }
            }
        }
    }
}

struct NativeVideoPlayerView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.controlsStyle = .inline
        view.showsFullScreenToggleButton = true
        view.showsFrameSteppingButtons = true
        view.allowsPictureInPicturePlayback = true
        view.videoGravity = .resizeAspect
        let player = AVPlayer(url: url)
        view.player = player
        player.play()
        return view
    }

    func updateNSView(_ view: AVPlayerView, context: Context) {
        if let current = (view.player?.currentItem?.asset as? AVURLAsset)?.url, current == url { return }
        view.player?.pause()
        let player = AVPlayer(url: url)
        view.player = player
        player.play()
    }

    static func dismantleNSView(_ view: AVPlayerView, coordinator: ()) {
        view.player?.pause()
        view.player?.replaceCurrentItem(with: nil)
        view.player = nil
    }
}

struct PreviewHUD: View {
    @EnvironmentObject var lib: Library
    @ObservedObject var item: PhotoItem
    let index: Int; let total: Int

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                Button { lib.toggleTag(for: [item]) } label: {
                    Image(systemName: item.ann.tagged ? "checkmark.square.fill" : "square")
                        .font(.system(size: 18))
                        .foregroundStyle(item.ann.tagged ? lib.theme.accent : Color.white.opacity(0.75))
                }.buttonStyle(.plain)
                StarsEditor(rating: item.ann.rating) { lib.setRating($0, for: [item]) }
                LabelPickerRow(current: item.ann.label) { lib.setLabel($0, for: [item]) }
                Text(item.name).font(.headline).lineLimit(1).truncationMode(.middle)
                Text("\(index) / \(total)").foregroundStyle(.white.opacity(0.6))

                if !item.isVideo {
                    Divider().frame(height: 16)
                    HStack(spacing: 6) {
                        Button { lib.rotate(by: -90, for: [item]) } label: { Image(systemName: "rotate.left") }.buttonStyle(.plain).help(tr("Повернути ліворуч 90° ([)", "Rotate left 90° ([)"))
                        Button { lib.rotate(by: 90, for: [item]) } label: { Image(systemName: "rotate.right") }.buttonStyle(.plain).help(tr("Повернути праворуч 90° (])", "Rotate right 90° (])"))
                        Button { lib.autoOrient(targets: [item]) } label: { Image(systemName: "wand.and.stars") }.buttonStyle(.plain).help(tr("Автоповорот (аналіз, ⌥R)", "Auto-orient (⌥R)"))
                    }
                    Divider().frame(height: 16)
                    HStack(spacing: 6) {
                        Button { lib.zoomOut() } label: { Image(systemName: "minus.magnifyingglass") }.buttonStyle(.plain).help(tr("Зменшити (-)", "Zoom out (-)"))
                        ZoomPercentageButton(zoomDisplay: lib.zoomDisplay, accent: lib.theme.accent) {
                            lib.toggleZoom()
                        }
                        Button { lib.zoomIn() } label: { Image(systemName: "plus.magnifyingglass") }.buttonStyle(.plain).help(tr("Збільшити (=)", "Zoom in (=)"))
                    }
                }
                Divider().frame(height: 16)
                HStack(spacing: 8) {
                    Button { lib.toggleSlideshow() } label: {
                        Image(systemName: lib.isSlideshowRunning ? "pause.fill" : "play.fill")
                    }.buttonStyle(.plain).help(lib.isSlideshowRunning ? tr("Зупинити слайдшоу (S)", "Stop slideshow (S)") : tr("Запустити слайдшоу (S)", "Start slideshow (S)"))
                    Menu {
                        ForEach([2.0, 3.0, 5.0, 8.0, 10.0], id: \.self) { sec in
                            Button { lib.slideshowInterval = sec } label: {
                                let label = "\(Int(sec))\(tr("с", "s"))"
                                Text(abs(lib.slideshowInterval - sec) < 0.1 ? "✓ \(label)" : label)
                            }
                        }
                        Divider()
                        Button { lib.slideshowLoop.toggle() } label: {
                            Text(lib.slideshowLoop ? tr("✓ По колу", "✓ Loop") : tr("По колу", "Loop"))
                        }
                        Divider()
                        Menu(tr("Перехід", "Transition")) {
                            ForEach(SlideshowTransition.allCases) { t in
                                Button { lib.slideshowTransition = t } label: {
                                    Text(lib.slideshowTransition == t ? "✓ \(t.title)" : t.title)
                                }
                            }
                        }
                        Menu(tr("Час переходу", "Transition Duration")) {
                            ForEach([0.2, 0.4, 0.65, 1.0, 1.5, 2.0, 3.0], id: \.self) { d in
                                Button { lib.slideshowTransitionDuration = d } label: {
                                    let label = "\(d.formatted(.number.precision(.fractionLength(0...2))))\(tr("с", "s"))"
                                    Text(abs(lib.slideshowTransitionDuration - d) < 0.05 ? "✓ \(label)" : label)
                                }
                            }
                        }
                    } label: {
                        Text("\(Int(lib.slideshowInterval.rounded()))\(tr("с", "s"))").font(.caption.bold())
                    }.menuStyle(.borderlessButton).fixedSize().id(lib.language)
                    Button { lib.toggleFullscreen() } label: {
                        Image(systemName: lib.isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }.buttonStyle(.plain).help(lib.isFullscreen ? tr("Вийти з повного екрана (F)", "Exit fullscreen (F)") : tr("Повний екран (F)", "Fullscreen (F)"))
                }
                Divider().frame(height: 16)
                HStack(spacing: 8) {
                    Button { lib.copyToClipboard([item]) } label: { Image(systemName: "doc.on.doc") }.buttonStyle(.plain).help(tr("Копіювати у буфер (⌘C)", "Copy to clipboard (⌘C)"))
                    Button { lib.selection = [item.id]; lib.transfer(taggedOnly: false, move: false) } label: { Image(systemName: "folder.badge.plus") }.buttonStyle(.plain).help(tr("Копіювати в папку…", "Copy to folder…"))
                    Button { lib.selection = [item.id]; lib.transfer(taggedOnly: false, move: true) } label: { Image(systemName: "folder") }.buttonStyle(.plain).help(tr("Перемістити в папку…", "Move to folder…"))
                    if !item.isVideo {
                        Button { lib.selection = [item.id]; lib.showExport = true } label: { Image(systemName: "square.and.arrow.down") }.buttonStyle(.plain).help(tr("Експортувати фото… (⇧⌘E)", "Export photo… (⇧⌘E)"))
                    }
                    Button { SocialTarget.system.smartShare(items: [item], mode: .photoJPEG, lib: lib) } label: { Image(systemName: "square.and.arrow.up") }.buttonStyle(.plain).help(tr("Поділитися / AirDrop…", "Share / AirDrop…"))
                    Button { lib.trashTargets([item]) } label: { Image(systemName: "trash") }.buttonStyle(.plain).help(tr("У Кошик (⌘⌫)", "Move to Trash (⌘⌫)"))
                }
            }
            if let meta = item.meta {
                let line: String = item.isVideo
                    ? [meta.durationText, meta.dimensions, meta.frameRate.map { String(format: "%.2f fps", $0) }, meta.videoCodec].compactMap { $0 }.joined(separator: "   |   ")
                    : [meta.camera, meta.lens, meta.exposureLine.isEmpty ? nil : meta.exposureLine].compactMap { $0 }.joined(separator: "   |   ")
                if !line.isEmpty { Text(line).font(.callout).foregroundStyle(.white.opacity(0.75)) }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.ultraThinMaterial.opacity(0.92), in: RoundedRectangle(cornerRadius: 12))
        .environment(\.colorScheme, .dark)
    }
}

struct InfoPanel: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if lib.selection.count > 1 && !lib.showPreview { MultiSelectionInfo(count: lib.selection.count) }
                else if let item = lib.focusedItem { ItemInfo(item: item) }
                else { Text(tr("Немає вибраного файлу", "No file selected")).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .center).padding(.top, 40) }
            }.padding(14)
        }.background(lib.theme.sidebarBackground)
    }
}

struct RatingFilterBar: View {
    @EnvironmentObject var lib: Library
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(tr("ПОКАЗАТИ ЗА РЕЙТИНГОМ", "FILTER BY RATING")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                if lib.ratingOnlyActive {
                    Button(tr("Усі", "All")) { lib.resetFilters() }
                        .buttonStyle(.plain)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(lib.theme.accent)
                }
            }
            HStack(spacing: 4) {
                Button { lib.showOnlyRating(nil) } label: {
                    Text("★+")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(
                            (lib.minRating == 1 && lib.exactRating == nil && lib.sortKey == .rating)
                            ? Color.orange : Color.secondary.opacity(0.18),
                            in: RoundedRectangle(cornerRadius: 5)
                        )
                        .foregroundStyle(
                            (lib.minRating == 1 && lib.exactRating == nil && lib.sortKey == .rating)
                            ? Color.white : Color.primary
                        )
                }
                .buttonStyle(.plain)
                .help(tr("Показати тільки файли з будь-яким рейтингом (від 1★ до 5★)", "Show only files with any rating (1★–5★)"))

                ForEach(1...5, id: \.self) { r in
                    let active = lib.exactRating == r
                    Button { lib.showOnlyRating(r) } label: {
                        Text("\(r)★")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(active ? Color.orange : Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
                            .foregroundStyle(active ? Color.white : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(tr("Показати тільки файли з рейтингом \(r)★ (не змінює оцінку фото)", "Show only files rated \(r)★"))
                }
            }
        }
    }
}

struct MultiSelectionInfo: View {
    @EnvironmentObject var lib: Library; let count: Int
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Вибрано файлів: \(count)", "Selected files: \(count)")).font(.headline)
            Text(tr("Оцінити вибрані", "Rate Selected")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            StarsEditor(rating: 0) { lib.setRating($0) }
            LabelPickerRow(current: .none) { lib.setLabel($0) }
            Divider()
            RatingFilterBar()
            Divider()
            HStack(spacing: 6) {
                Button { lib.rotate(by: -90) } label: { Label("−90°", systemImage: "rotate.left") }
                Button { lib.rotate(by: 90) } label: { Label("+90°", systemImage: "rotate.right") }
                Button { lib.autoOrient() } label: { Label(tr("Авто", "Auto"), systemImage: "wand.and.stars") }
            }.controlSize(.small)
            Divider()
            Button(tr("Позначити / зняти (T)", "Tag / Untag (T)")) { lib.toggleTag() }
            Button(tr("Копіювати в папку…", "Copy to Folder…")) { lib.transfer(taggedOnly: false, move: false) }
            Button(tr("Перемістити в папку…", "Move to Folder…")) { lib.transfer(taggedOnly: false, move: true) }
            Button(tr("Експортувати фото…", "Export Photos…")) { lib.showExport = true }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("НАДІСЛАТИ (\(count))", "SHARE (\(count))")).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                SocialShareRow(items: lib.targetItems)
            }
            Menu(tr("Відкрити в редакторі", "Open in Editor")) {
                ForEach(EditorFinder.installed()) { ed in Button(ed.name) { EditorFinder.open(lib.targetItems.map(\.url), in: ed) } }
                Divider(); Button(tr("Вибрати програму…", "Choose App…")) { EditorFinder.chooseAndOpen(lib.targetItems.map(\.url)) }
            }
        }
    }
}

struct ItemInfo: View {
    @EnvironmentObject var lib: Library; @ObservedObject var item: PhotoItem
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(item.name).font(.headline).textSelection(.enabled)
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle(tr("Позначено", "Tagged"), isOn: Binding(get: { item.ann.tagged }, set: { _ in lib.toggleTag(for: [item]) }))
                    VStack(alignment: .leading, spacing: 4) {
                        Text(tr("Оцінити фото", "Rate photo")).font(.caption2).foregroundStyle(.secondary)
                        StarsEditor(rating: item.ann.rating) { lib.setRating($0, for: [item]) }
                    }
                    HStack { LabelPickerRow(current: item.ann.label) { lib.setLabel($0, for: [item]) }; if item.ann.label != .none { Text(item.ann.label.title).font(.caption).foregroundStyle(.secondary) } }
                    Divider()
                    RatingFilterBar()
                }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            if !item.isVideo {
                section(tr("Поворот", "Rotation")) {
                    HStack(spacing: 6) {
                        Button { lib.rotate(by: -90, for: [item]) } label: { Image(systemName: "rotate.left") }.help(tr("Ліворуч 90° ([)", "Left 90° ([)"))
                        Button { lib.rotate(by: 90, for: [item]) } label: { Image(systemName: "rotate.right") }.help(tr("Праворуч 90° (])", "Right 90° (])"))
                        Button { lib.autoOrient(targets: [item]) } label: { Label(tr("Автоповорот", "Auto-Orient"), systemImage: "wand.and.stars") }.help(tr("Автоматично визначити орієнтацію (⌥R)", "Auto-detect orientation (⌥R)"))
                        if item.ann.rotation != 0 {
                            Button("0°") { lib.resetRotation(for: [item]) }.help(tr("Скинути поворот", "Reset rotation"))
                        }
                    }.controlSize(.small)
                }
            }
            section(tr("Швидке надсилання", "Quick Share")) {
                SocialShareRow(items: [item])
            }
            section(tr("Файл", "File")) {
                row(tr("Тип", "Type"), item.ext + (item.isVideo ? tr(" (Відео)", " (Video)") : (item.isRaw ? " (RAW)" : "")))
                row(tr("Розмір", "Size"), Fmt.size(item.fileSize))
                row(tr("Розміри", "Dimensions"), item.meta?.dimensions)
                if item.isVideo {
                    row(tr("Тривалість", "Duration"), item.meta?.durationText)
                    row(tr("Кадрів/с", "Frame Rate"), item.meta?.frameRate.map { String(format: "%.2f fps", $0) })
                    row(tr("Кодек", "Codec"), item.meta?.videoCodec)
                } else if item.ann.rotation != 0 {
                    row(tr("Поворот", "Rotation"), "\(item.ann.rotation)°")
                }
                row(tr("Змінено", "Modified"), Fmt.formatDate(item.modDate))
                row(tr("Папка", "Folder"), item.url.deletingLastPathComponent().lastPathComponent)
            }
            if !item.isVideo, let m = item.meta {
                section(tr("Зйомка", "Capture")) {
                    row(tr("Дата", "Date"), m.captureDate.map { Fmt.formatDate($0) }); row(tr("Камера", "Camera"), m.camera); row(tr("Об'єктив", "Lens"), m.lens)
                    row(tr("Витримка", "Shutter"), m.shutterText); row(tr("Діафрагма", "Aperture"), m.fNumber.map { String(format: "f/%.1f", $0) })
                    row("ISO", m.iso.map { "\($0)" }); row(tr("Фокусна", "Focal"), m.focalLength.map { String(format: "%.0f \(tr("мм", "mm"))", $0) })
                }
            }
            section(tr("Опис (IPTC)", "Description (IPTC)")) {
                row(tr("Підпис", "Caption"), item.ann.caption.isEmpty ? nil : item.ann.caption)
                row(tr("Ключові слова", "Keywords"), item.ann.keywords.isEmpty ? nil : item.ann.keywords.joined(separator: ", "))
                Button(tr("Редагувати…", "Edit…")) { lib.metadataTargets = [item] }.padding(.top, 4)
            }
            HStack(spacing: 6) {
                if !item.isVideo {
                    Button(tr("Експорт…", "Export…")) { lib.selection = [item.id]; lib.showExport = true }
                }
                Menu(tr("Редактор", "Editor")) {
                    ForEach(EditorFinder.installed()) { ed in Button(ed.name) { EditorFinder.open([item.url], in: ed) } }
                    Divider(); Button(tr("Вибрати програму…", "Choose App…")) { EditorFinder.chooseAndOpen([item.url]) }
                }
                Button("Finder") { lib.revealInFinder([item]) }
            }.controlSize(.small)
        }
    }
    @ViewBuilder private func section<Content: View>(_ t: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) { Text(t.uppercased()).font(.caption2.weight(.semibold)).foregroundStyle(.secondary); content() }
    }
    @ViewBuilder private func row(_ k: String, _ v: String?) -> some View {
        if let v, !v.isEmpty { HStack(alignment: .firstTextBaseline, spacing: 8) { Text(k).foregroundStyle(.secondary).frame(width: 96, alignment: .leading); Text(v).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }.font(.callout) }
    }
}
