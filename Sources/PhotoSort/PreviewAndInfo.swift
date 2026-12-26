import SwiftUI
import AppKit
import AVFoundation
import AVKit

struct PreviewView: View {
    @EnvironmentObject var lib: Library
    @LocalState var image: NSImage? = nil
    @LocalState var shownURL: URL? = nil
    @LocalState var fullImage: NSImage? = nil
    @LocalState var loadingFull = false

    private func rotated(_ img: NSImage, item: PhotoItem?) -> NSImage {
        guard let item, !item.isVideo, item.ann.rotation != 0 else { return img }
        return ImageLoader.rotatedImage(img, degrees: item.ann.rotation)
    }

    private var slideshowTransitionStyle: AnyTransition {
        switch lib.slideshowTransition {
        case .fade:
            return .opacity
        case .slide:
            return .asymmetric(
                insertion: .move(edge: .trailing).combined(with: .opacity),
                removal: .move(edge: .leading).combined(with: .opacity)
            )
        case .none:
            return .identity
        }
    }

    var body: some View {
        ZStack {
            (lib.isFullscreen ? Color.black : Color(white: 0.08)).ignoresSafeArea()
            if let item = lib.focusedItem, item.isVideo {
                VideoPreviewContainer(item: item)
                    .padding(.horizontal, lib.isFullscreen ? 0 : 24)
                    .padding(.top, lib.isFullscreen ? 0 : 36)
                    .padding(.bottom, lib.isFullscreen ? 0 : 108)
            } else if let base = fullImage ?? image {
                let display = rotated(base, item: lib.focusedItem)
                if lib.isSlideshowRunning && !lib.zoomed {
                    ZStack {
                        Image(nsImage: display)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .id(shownURL)
                            .transition(slideshowTransitionStyle)
                    }
                    .ignoresSafeArea()
                    .animation(lib.slideshowTransition == .none ? nil : .easeInOut(duration: 0.65), value: shownURL)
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

            if lib.isFullscreen {
                VStack {
                    Spacer()
                    Color.clear
                        .frame(height: 44)
                        .contentShape(Rectangle())
                        .onHover { hovering in
                            lib.fullscreenHUDVisible = hovering
                        }
                }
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
                        Button { lib.toggleFullscreen() } label: {
                            Image(systemName: lib.isFullscreen ? "arrow.down.right.and.arrow.up.left.circle.fill" : "arrow.up.left.and.arrow.down.right.circle.fill")
                                .font(.system(size: 22)).foregroundStyle(.white.opacity(0.8))
                        }.buttonStyle(.plain).help(lib.isFullscreen ? tr("Вийти з повного екрана (F)", "Exit fullscreen (F)") : tr("Повний екран (F)", "Fullscreen (F)"))
                        Button { if lib.isFullscreen { lib.exitFullscreen() } else { lib.setTab(.grid) } } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.75))
                        }.buttonStyle(.plain).help(tr("Закрити перегляд (Esc)", "Close preview (Esc)"))
                    }.padding(14)
                    Spacer()
                    PreviewHUD(item: item, index: (lib.focusedIndex ?? 0) + 1, total: lib.visible.count)
                        .padding(.bottom, 14)
                        .onHover { hovering in
                            if lib.isFullscreen { lib.fullscreenHUDVisible = hovering }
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
            if item.isVideo { image = nil; shownURL = item.url; return }
            let url = item.url
            if shownURL != url { image = nil }
            if let c = PreviewCache.shared.cached(url) { image = c; shownURL = url }
            else {
                if let t = ThumbnailCache.shared.cached(url) { image = t; shownURL = url }
                let l = await PreviewCache.shared.image(for: url)
                if !Task.isCancelled, lib.focusID == url { image = l; shownURL = url }
            }
            if lib.zoomed { await loadFull(url) }
        }
        .onChange(of: lib.zoomed) { z in
            guard z, fullImage == nil, !loadingFull, let item = lib.focusedItem, !item.isVideo else { return }
            Task { await loadFull(item.url) }
        }
    }

    private func loadFull(_ url: URL) async {
        loadingFull = true
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let cg = await Task.detached(priority: .userInitiated) { ImageLoader.fullImage(url: url) }.value
        guard lib.focusID == url else { return }
        loadingFull = false
        if let cg { fullImage = ImageLoader.nsImage(cg, scale: scale) }
    }
}

// MARK: - Нативний плавний зум у точку курсора + перегортання тачпадом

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
    var image: NSImage? {
        didSet { needsDisplay = true }
    }
    override var isOpaque: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        guard let image else { return }
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: bounds, from: .zero, operation: .sourceOver, fraction: 1.0)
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

        NotificationCenter.default.addObserver(self, selector: #selector(handleLiveMagnify), name: NSScrollView.willStartLiveMagnifyNotification, object: self)
        NotificationCenter.default.addObserver(self, selector: #selector(handleLiveMagnify), name: NSScrollView.didEndLiveMagnifyNotification, object: self)
    }
    required init?(coder: NSCoder) { fatalError() }
    deinit { NotificationCenter.default.removeObserver(self) }

    override func magnify(with event: NSEvent) {
        super.magnify(with: event)
        handleLiveMagnify()
    }

    func setImage(_ img: NSImage, resetZoom: Bool) {
        canvas.image = img
        let s = img.size
        let aspect = (s.width > 0 && s.height > 0) ? (s.width / s.height) : 1.0
        if resetZoom {
            magnification = 1.0
            lastAspect = aspect
            updateCanvasFitFrame(aspect: aspect, forceCenter: true)
        } else if abs(aspect - lastAspect) > 0.005 || canvas.frame.size.width < 10 {
            lastAspect = aspect
            updateCanvasFitFrame(aspect: aspect, forceCenter: magnification <= 1.01)
        }
    }

    func applyCommandZoom(_ target: Double) {
        let clamped = CGFloat(max(1.0, min(8.0, target)))
        let centerInDoc = NSPoint(x: contentView.bounds.midX, y: contentView.bounds.midY)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.animator().setMagnification(clamped, centeredAt: centerInDoc)
        }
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
        canvas.frame = NSRect(origin: .zero, size: NSSize(width: fitW.rounded(), height: fitH.rounded()))
        if forceCenter {
            let origin = NSPoint(x: (canvas.frame.width - contentView.bounds.width) * 0.5, y: (canvas.frame.height - contentView.bounds.height) * 0.5)
            contentView.setBoundsOrigin(origin)
            reflectScrolledClipView(contentView)
        }
    }

    @objc private func handleLiveMagnify() {
        let m = Double(magnification)
        DispatchQueue.main.async { [weak self] in
            self?.onMagnificationChanged?(m)
        }
    }

    override func scrollWheel(with event: NSEvent) {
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
            let nextMag: CGFloat = magnification > 1.05 ? 1.0 : 2.5
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.2
                ctx.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.animator().setMagnification(nextMag, centeredAt: ptInDoc)
            } completionHandler: { [weak self] in
                guard let self else { return }
                let m = Double(self.magnification)
                DispatchQueue.main.async { self.onMagnificationChanged?(m) }
            }
            return
        }
        if magnification > 1.01 {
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
                        Button {
                            lib.toggleZoom()
                        } label: {
                            Text(lib.zoomed ? "\(Int((lib.zoomScale * 100).rounded()))%" : tr("Вмістити", "Fit"))
                                .font(.caption.bold())
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(lib.zoomed ? lib.theme.accent : Color.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                        }.buttonStyle(.plain).help(tr("250% / Вмістити (Z)", "250% / Fit (Z)"))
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
                    } label: {
                        Text("\(Int(lib.slideshowInterval.rounded()))\(tr("с", "s"))").font(.caption.bold())
                    }.menuStyle(.borderlessButton).fixedSize()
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
