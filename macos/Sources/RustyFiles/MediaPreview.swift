import AppKit
import ImageIO

/// One background decode at a time. A drag replaces the queued position.
@MainActor
final class MediaPreview: FlippedView {
    static let models: Set<String> = ["obj","ply","stl","fbx","gltf","glb","usd","usda","abc","blend"]
    private let image = NSImageView()
    private let status = NSTextField(labelWithString: "")
    private let slider = NSSlider(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let play = NSButton(title: "▶", target: nil, action: nil)
    private let previous = NSButton(title: "◀|", target: nil, action: nil)
    private let next = NSButton(title: "|▶", target: nil, action: nil)
    private let rate = NSPopUpButton(frame: .zero, pullsDown: false)
    private let mode = NSPopUpButton(frame: .zero, pullsDown: false)
    private var frames: FrameList?
    private var scene: ScenePreview?
    private var index = 0
    private var direction = 1
    private var playing = false
    private var timer: Task<Void, Never>?
    private var pending = false
    private var revision = 0
    private var yaw: Float = -0.52, pitch: Float = 0.32, zoom: Float = 1
    private var wire = false
    private var isScene = false
    private var lastPoint: NSPoint?
    var onImage: (() -> Void)?
    var displayedNumber: UInt64? { frames.flatMap { $0.numbers.indices.contains(index) ? $0.numbers[index] : nil } }
    func testPlay() { play.performClick(nil) }
    func testScrubToStart() {
        slider.doubleValue = 0
        _ = slider.sendAction(slider.action, to: slider.target)
    }

    init(url: URL) {
        super.init(frame: .zero)
        image.imageScaling = .scaleProportionallyUpOrDown
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.lineBreakMode = .byTruncatingMiddle
        status.alignment = .center
        status.stringValue = url.lastPathComponent
        rate.addItems(withTitles: ["12","24","25","30","60"])
        rate.selectItem(at: 1)
        mode.addItems(withTitles: ["↻","↔","→"])
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(seek)
        for button in [play, previous, next] {
            button.target = self
            button.action = #selector(pressed(_:))
        }
        for control in [play,previous,next,rate,mode,slider] as [NSControl] {
            control.controlSize = .small
            control.isHidden = true
            addSubview(control)
        }
        addSubview(image)
        addSubview(status)
        isScene = Self.models.contains(url.pathExtension.lowercased())
        let model = isScene
        Task.detached(priority: .userInitiated) { [weak self] in
            let mesh = model ? openScenePreview(path: url.path) : nil
            let sequence = model ? nil : scanFrames(path: url.path)
            await self?.loaded(mesh, sequence, url)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func loaded(_ mesh: ScenePreview?, _ sequence: FrameList?, _ url: URL) {
        scene = mesh
        frames = sequence
        if let sequence {
            index = Int(sequence.position)
            slider.maxValue = Double(sequence.paths.count - 1)
            status.toolTip = sequence.ranges
            for c in [play, previous, next, rate, mode, slider] as [NSControl] { c.isHidden = false }
        } else if mesh != nil && url.pathExtension.lowercased() != "blend" {
            play.title = "△"
            play.isHidden = false
            play.toolTip = String(localized: "Wireframe")
        }
        needsLayout = true
        request()
    }

    override func layout() {
        super.layout()
        let w = bounds.width, h = bounds.height
        let controls: CGFloat = frames == nil ? 22 : 66
        image.frame = NSRect(x: 0, y: 0, width: w, height: max(0,h-controls))
        status.frame = NSRect(x: 0, y: h-controls, width: max(0,w-(isScene ? 36 : 0)), height: 18)
        slider.frame = NSRect(x: 3, y: h-48, width: max(0,w-6), height: 21)
        let x = max(0,(w-192)/2)
        previous.frame = NSRect(x: x, y: h-25, width: 32, height: 24)
        play.frame = NSRect(x: isScene ? w-34 : x+32, y: h-25, width: 32, height: 24)
        next.frame = NSRect(x: x+64, y: h-25, width: 32, height: 24)
        mode.frame = NSRect(x: x+96, y: h-25, width: 44, height: 24)
        rate.frame = NSRect(x: x+140, y: h-25, width: 52, height: 24)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { stop() }
    }

    func stop() { timer?.cancel(); playing = false; if !isScene { play.title = "▶" } }

    @objc private func pressed(_ sender: NSButton) {
        if isScene { wire.toggle(); request(); return }
        guard let frames else { return }
        if sender === play {
            if playing { stop(); return }
            playing = true
            play.title = "Ⅱ"
            direction = 1
            if index == frames.paths.count-1 { index = 0; request() }
            else { advance() }
        } else {
            stop()
            index = max(0,min(frames.paths.count-1,index+(sender === next ? 1 : -1)))
            request()
        }
    }

    @objc private func seek() { stop(); index = Int(slider.doubleValue.rounded()); request() }

    private func advance() {
        guard playing, let frames else { return }
        if mode.indexOfSelectedItem != 1 { direction = 1 }
        if !(0..<frames.paths.count).contains(index + direction) {
            switch mode.indexOfSelectedItem {
            case 1: direction *= -1
            case 2: stop(); return
            default: index = -1
            }
        }
        index += direction
        request()
    }

    private func request() {
        revision += 1
        slider.doubleValue = Double(index)
        guard !pending else { return }
        pending = true
        let token = revision, path = frames?.paths[index], mesh = scene
        let camera = (yaw,pitch,zoom,wire)
        let start = ProcessInfo.processInfo.systemUptime
        Task.detached(priority: .userInitiated) { [weak self] in
            let picture = Self.picture(path, mesh, camera)
            await self?.present(picture, token, start)
        }
    }

    nonisolated private static func picture(_ path: String?, _ scene: ScenePreview?, _ camera: (Float,Float,Float,Bool)) -> CGImage? {
        if let scene {
            let pixels = scene.render(yaw: camera.0, pitch: camera.1, zoom: camera.2, wire: camera.3)
            guard let provider = CGDataProvider(data: pixels.data as CFData) else { return nil }
            let flags = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.first.rawValue
            return CGImage(width: Int(pixels.width), height: Int(pixels.height), bitsPerComponent: 8,
                bitsPerPixel: 32, bytesPerRow: Int(pixels.width)*4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: flags), provider: provider, decode: nil,
                shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let path, let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true, kCGImageSourceThumbnailMaxPixelSize:1200,
            kCGImageSourceShouldCacheImmediately:true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func present(_ frame: CGImage?, _ token: Int, _ start: Double) {
        pending = false
        if token != revision { request(); return }
        guard let frame else {
            stop()
            image.image = nil
            status.stringValue = String(localized: "Preview unavailable")
            return
        }
        image.image = NSImage(cgImage: frame, size: .zero)
        defer { onImage?() }
        guard let frames else { return }
        status.stringValue = "\(frames.numbers[index])  ·  \(frames.ranges)  ·  \(index+1)/\(frames.paths.count)"
        guard playing else { return }
        let wait = max(0,1/(Double(rate.titleOfSelectedItem ?? "24") ?? 24) - (ProcessInfo.processInfo.systemUptime-start))
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait*1e9))
            if !Task.isCancelled { self?.advance() }
        }
    }

    override func mouseDown(with event: NSEvent) { lastPoint = event.locationInWindow }
    override func mouseDragged(with event: NSEvent) {
        guard scene != nil, let lastPoint else { return }
        let p = event.locationInWindow
        yaw += Float(p.x-lastPoint.x)*0.012
        pitch -= Float(p.y-lastPoint.y)*0.012
        self.lastPoint = p
        request()
    }
    override func scrollWheel(with event: NSEvent) {
        guard scene != nil else { super.scrollWheel(with: event); return }
        zoom = min(8,max(0.1,zoom*exp(Float(event.scrollingDeltaY)*0.02)))
        request()
    }
}
