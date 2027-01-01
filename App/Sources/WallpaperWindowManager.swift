import AppKit
import SceneKit
import Metal
import MetalKit
import QuartzCore
import CoreGraphics
import IOKit.ps

struct ScreenDescriptor: Identifiable, Equatable {
    let id: String          // Stable CGDirectDisplayID string (e.g. "1", "2")
    let index: Int          // 1-based display number
    let name: String        // Localized macOS display name (e.g. "Built-in Retina Display")
    let isMain: Bool
    let resolution: String
}

/// Explicit Metal host (MTKView + SCNRenderer) with ZERO private SCNDisplayLink.
/// Drawn synchronously on demand by WallpaperWindowManager so secondary monitors NEVER freeze
/// and paused/occluded displays consume a true 0.0% GPU!
private final class MetalWallpaperHost: NSObject, MTKViewDelegate {
    let mtkView: MTKView
    let scnRenderer: SCNRenderer
    private let commandQueue: MTLCommandQueue
    private var tilePass: MTLRenderPassDescriptor?
    private var lastDrawTime: CFTimeInterval = CACurrentMediaTime()

    init(frame: NSRect, device: MTLDevice, commandQueue: MTLCommandQueue, sceneRenderer: HelmetSceneRenderer, sampleCount: Int) {
        self.commandQueue = commandQueue
        self.scnRenderer = SCNRenderer(device: device, options: nil)
        self.scnRenderer.scene = sceneRenderer.scene
        self.scnRenderer.pointOfView = sceneRenderer.cameraNode
        self.scnRenderer.autoenablesDefaultLighting = false

        let view = MTKView(frame: frame, device: device)
        view.autoresizingMask = []
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        // Depth is cleared on every draw and never read after the render pass.
        if device.supportsFamily(.apple1) {
            view.depthStencilStorageMode = .memoryless
        }
        view.sampleCount = device.supportsTextureSampleCount(sampleCount) ? sampleCount : 1
        view.clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        view.framebufferOnly = true
        view.autoResizeDrawable = false
        view.isPaused = true
        view.enableSetNeedsDisplay = false
        if let metalLayer = view.layer as? CAMetalLayer {
            metalLayer.presentsWithTransaction = false
            metalLayer.displaySyncEnabled = true
            metalLayer.maximumDrawableCount = 2
            metalLayer.isOpaque = true
        }
        self.mtkView = view
        super.init()
        view.delegate = self
    }

    // MTKView normally keeps a private multisampled color buffer for each
    // display. On Apple GPUs both MSAA targets can stay in tile memory: the
    // only persistent output is the resolved single-sample drawable.
    private func renderPass(for view: MTKView, drawable: CAMetalDrawable) -> MTLRenderPassDescriptor? {
        let target = drawable.texture
        guard view.sampleCount > 1, view.depthStencilStorageMode == .memoryless else {
            return view.currentRenderPassDescriptor
        }
        if let pass = tilePass, let color = pass.colorAttachments[0].texture,
           color.width == target.width, color.height == target.height,
           color.pixelFormat == target.pixelFormat, color.sampleCount == view.sampleCount {
            pass.colorAttachments[0].resolveTexture = target
            return pass
        }

        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: target.pixelFormat,
            width: target.width, height: target.height, mipmapped: false)
        desc.textureType = .type2DMultisample
        desc.sampleCount = view.sampleCount
        desc.storageMode = .memoryless
        desc.usage = .renderTarget
        let color = target.device.makeTexture(descriptor: desc)
        desc.pixelFormat = view.depthStencilPixelFormat
        guard let color, let depth = target.device.makeTexture(descriptor: desc) else {
            return view.currentRenderPassDescriptor
        }

        let pass = MTLRenderPassDescriptor()
        let attachment = pass.colorAttachments[0]!
        attachment.texture = color
        attachment.loadAction = .clear
        attachment.clearColor = view.clearColor
        attachment.resolveTexture = target
        attachment.storeAction = .multisampleResolve
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = view.clearDepth
        pass.depthAttachment.storeAction = .dontCare
        tilePass = pass
        return pass
    }

    func releaseDrawables() {
        tilePass = nil
        mtkView.releaseDrawables()
    }

    func setSampleCount(_ count: Int) {
        guard let dev = mtkView.device else { return }
        let safe = dev.supportsTextureSampleCount(count) ? count : 1
        if mtkView.sampleCount != safe {
            tilePass = nil
            mtkView.sampleCount = safe
        }
    }

    func renderFrame() {
        mtkView.draw()
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        // Re-render immediately after monitor resolution/scale change
        if size.width > 1 && size.height > 1 {
            view.draw()
        }
    }

    func draw(in view: MTKView) {
        let dw = view.drawableSize.width
        let dh = view.drawableSize.height
        guard dw > 1 && dh > 1 else { return }
        guard let drawable = view.currentDrawable,
              let cmdBuf = commandQueue.makeCommandBuffer(),
              let rpd = renderPass(for: view, drawable: drawable) else { return }

        if view.depthStencilStorageMode == .memoryless {
            rpd.depthAttachment.storeAction = .dontCare
        }
        let now = CACurrentMediaTime()
        let renderTime = max(now, lastDrawTime + 1e-4)
        lastDrawTime = renderTime

        let viewport = CGRect(x: 0, y: 0, width: dw, height: dh)
        scnRenderer.render(atTime: renderTime, viewport: viewport, commandBuffer: cmdBuf, passDescriptor: rpd)
        tilePass?.colorAttachments[0].resolveTexture = nil
        cmdBuf.present(drawable)
        cmdBuf.commit()
    }
}

/// Manages desktop-level pure-native SceneKit/Metal wallpaper windows across multiple displays,
/// with per-screen character selection, explicit unified MTKView+SCNRenderer Metal rendering
/// (immune to macOS secondary-display SCNDisplayLink freezes!), and smart per-display occlusion pause.
final class WallpaperWindowManager: NSObject {
    private let metalDevice: MTLDevice? = MTLCreateSystemDefaultDevice()
    private lazy var commandQueue: MTLCommandQueue? = metalDevice?.makeCommandQueue()

    private var windows: [NSWindow] = []
    private var hosts: [MetalWallpaperHost] = []
    private var renderers: [HelmetSceneRenderer] = []
    private var screenIDs: [String] = []
    private var displayLinks: [CADisplayLink] = []
    private var lastStepTimes: [CFAbsoluteTime] = []
    private var currentLinkFPS: [Int] = []
    private var screenIdleFPS: [Int] = []
    private var windowScreens: [NSScreen] = []
    private var screenResting: [Bool] = []
    private var releasedDrawables: [Bool] = []

    private var occlusionTimer: Timer?
    private var nextIdleEventTimer: Timer?
    private var lastIdleEventStamp: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var mouseMonitor: Any?
    private var cachedAudioSnap: AudioSnapshot?
    private var cachedAudioSnapTime: CFAbsoluteTime = 0
    private var lastMousePoint: NSPoint = .zero
    private var isScreenAsleep = false
    private var isBatteryEcoActive = false
    private var isLowBatteryAlert = false
    private var wasOnBattery: Bool? = nil
    private var lastHourlyRotationTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent()
    private var screenOccluded: [Bool] = []
    private(set) var isOccluded = false

    // Multi-screen "Mode Duo Complice" state
    private var lastMouseMoveTime: CFAbsoluteTime = 0
    private var nextDuoGlanceTime: CFAbsoluteTime = CFAbsoluteTimeGetCurrent() + 12.0
    private var duoGlanceEndTime: CFAbsoluteTime = 0
    private var duoWinkFired: Bool = false
    private var duoLeftIdx: Int = 0
    private var duoRightIdx: Int = 1

    private let audioEngine: AudioCaptureEngine
    var config: WallpaperConfig
    var onResourceStateChange: ((String) -> Void)?
    var onScreensChanged: (([ScreenDescriptor]) -> Void)?
    var onRequestFlavorRotation: (() -> Void)?

    static func displayID(for screen: NSScreen) -> String {
        if let num = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber {
            return String(num.uint32Value)
        }
        return "\(Int(screen.frame.origin.x))_\(Int(screen.frame.origin.y))"
    }

    static func currentScreens() -> [ScreenDescriptor] {
        let mainID = NSScreen.screens.first.map { displayID(for: $0) }
        return NSScreen.screens.enumerated().map { idx, screen in
            let sid = displayID(for: screen)
            let w = Int(screen.frame.width)
            let h = Int(screen.frame.height)
            return ScreenDescriptor(
                id: sid,
                index: idx + 1,
                name: screen.localizedName,
                isMain: sid == mainID,
                resolution: "\(w)×\(h)"
            )
        }
    }

    init(audioEngine: AudioCaptureEngine, config: WallpaperConfig) {
        self.audioEngine = audioEngine
        self.config = config
        super.init()
        setupObservers()
        audioEngine.fft.onAudioWakeSignal = { [weak self] in
            self?.handleAudioWakeSignal()
        }
    }

    deinit {
        stop()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        DistributedNotificationCenter.default().removeObserver(self)
    }

    func start() {
        refreshPowerState()
        rebuildWindows()
        startTimers()
    }

    func stop() {
        occlusionTimer?.invalidate(); occlusionTimer = nil
        nextIdleEventTimer?.invalidate(); nextIdleEventTimer = nil
        if let mon = mouseMonitor {
            NSEvent.removeMonitor(mon)
            mouseMonitor = nil
        }
        audioEngine.fft.wakeOnNextSignal = false
        closeAllWindows()
    }

    func rebuildWindows() {
        closeAllWindows()

        guard let device = metalDevice else { return }

        let screens: [NSScreen]
        if config.allScreens {
            screens = NSScreen.screens
        } else if let main = NSScreen.main ?? NSScreen.screens.first {
            screens = [main]
        } else {
            screens = []
        }

        // Strictly above macOS static wallpaper (.desktopWindow), strictly below desktop icons (.desktopIconWindow)
        let desktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) + 1)
        let now = CFAbsoluteTimeGetCurrent()

        for screen in screens {
            let sid = Self.displayID(for: screen)
            let modelForScreen = config.allScreens ? config.model(forDisplayID: sid) : config.helmetModel
            guard let screenQueue = device.makeCommandQueue() ?? commandQueue else { continue }
            let renderScale = effectiveRenderScale(for: screen)
            let samples = effectiveSampleCount(for: screen)
            // Exact hardware integer divisors: 24 Hz on 120Hz ProMotion (120/5), 30 Hz on 180Hz/60Hz (180/6, 60/2)
            let idleFPS = (screen.maximumFramesPerSecond == 120) ? 24 : 30
            let activeFPS = activeTargetFPS()
            let initialFPS: Float = Float(isBatteryEcoActive ? idleFPS : activeFPS)

            let win = NSWindow(
                contentRect: NSRect(origin: .zero, size: screen.frame.size),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false,
                screen: screen
            )
            win.setFrame(screen.frame, display: false)
            win.level = desktopLevel
            win.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            win.ignoresMouseEvents = true
            win.isOpaque = true
            win.backgroundColor = .black
            win.hasShadow = false
            win.isReleasedWhenClosed = false

            let renderer = HelmetSceneRenderer(initialModel: modelForScreen)
            let layout = effectiveStageLayout(for: screen)
            renderer.cameraNode.camera?.fieldOfView = layout.fovDegrees
            let host = MetalWallpaperHost(
                frame: layout.frame,
                device: device,
                commandQueue: screenQueue,
                sceneRenderer: renderer,
                sampleCount: samples
            )

            // Pure static black root backdrop: WindowServer NEVER re-composites Menu Bar / Liquid Glass Dock / ultrawide black margins!
            let rootView = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            rootView.wantsLayer = true
            rootView.layer?.backgroundColor = NSColor.black.cgColor
            rootView.layer?.isOpaque = true
            rootView.addSubview(host.mtkView)

            win.contentView = rootView
            win.orderFrontRegardless()

            // Balanced Retina render scale + compact centered Metal stage when background is pure black!
            host.mtkView.layer?.contentsScale = renderScale
            host.mtkView.drawableSize = CGSize(
                width: max(1, (layout.frame.width * renderScale).rounded()),
                height: max(1, (layout.frame.height * renderScale).rounded())
            )

            // Native per-display hardware CADisplayLink synced directly to each monitor's vsync
            // (eliminates ProMotion 120Hz VRR judder on MacBook while staying silky on 180Hz external!)
            let link = screen.displayLink(target: self, selector: #selector(handleDisplayLink(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum: initialFPS, maximum: initialFPS, preferred: initialFPS)
            link.isPaused = config.paused || isScreenAsleep
            link.add(to: .main, forMode: .common)

            windows.append(win)
            hosts.append(host)
            renderers.append(renderer)
            screenIDs.append(sid)
            displayLinks.append(link)
            lastStepTimes.append(now)
            currentLinkFPS.append(Int(initialFPS))
            screenIdleFPS.append(idleFPS)
            windowScreens.append(screen)
            screenOccluded.append(false)
            screenResting.append(false)
            releasedDrawables.append(false)
        }

        onScreensChanged?(Self.currentScreens())
        tickAllScreens(force: true)
    }

    private func closeAllWindows() {
        nextIdleEventTimer?.invalidate()
        nextIdleEventTimer = nil
        duoGlanceEndTime = 0
        for link in displayLinks {
            link.invalidate()
        }
        for h in hosts {
            h.mtkView.delegate = nil
        }
        for w in windows {
            w.orderOut(nil)
            w.close()
        }
        displayLinks.removeAll()
        lastStepTimes.removeAll()
        currentLinkFPS.removeAll()
        screenIdleFPS.removeAll()
        windowScreens.removeAll()
        screenResting.removeAll()
        releasedDrawables.removeAll()
        windows.removeAll()
        hosts.removeAll()
        renderers.removeAll()
        screenIDs.removeAll()
        screenOccluded.removeAll()
    }

    func applyConfig(_ newConfig: WallpaperConfig) {
        let screensChanged = (newConfig.allScreens != config.allScreens)
        config = newConfig
        if !config.autoPauseBackground {
            isOccluded = false
            screenOccluded = [Bool](repeating: false, count: windows.count)
        }
        refreshPowerState()
        if screensChanged {
            rebuildWindows()
        } else {
            wakeAllVisibleScreens()
            updateAudioSuspension()
            syncSampleCounts()
            syncDisplayLinks()
            tickAllScreens(force: true)
        }
        notifyResourceState()
    }

    func triggerBoot() {
        for r in renderers { r.triggerBoot() }
        wakeAllVisibleScreens()
        syncDisplayLinks()
        tickAllScreens(force: true)
    }

    func triggerBlink() {
        for r in renderers { r.triggerBlink() }
        wakeAllVisibleScreens()
        tickAllScreens(force: true)
    }

    func triggerFocus() {
        for r in renderers { r.triggerFocus() }
        wakeAllVisibleScreens()
        tickAllScreens(force: true)
    }

    func triggerWink() {
        for r in renderers { r.triggerWink() }
        wakeAllVisibleScreens()
        tickAllScreens(force: true)
    }

    func previewDrop(_ kind: DropEvent.Kind) {
        for r in renderers { r.startReaction(kind, config: config, preview: true) }
        wakeAllVisibleScreens()
        tickAllScreens(force: true)
    }

    func triggerTestShockwave() {
        for r in renderers { r.triggerTestShockwave(config: config) }
        wakeAllVisibleScreens()
        tickAllScreens(force: true)
    }

    func triggerChargeAnimation() {
        for r in renderers { r.triggerChargeAnimation(style: config.chargeAnimStyle) }
        wakeAllVisibleScreens()
        syncDisplayLinks()
        tickAllScreens(force: true)
    }

    private func readPowerInfo() -> (onBattery: Bool, batteryPercent: Int?) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue() else {
            return (false, nil)
        }
        let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String?
        let onBattery = (type == kIOPSBatteryPowerValue)
        var pct: Int? = nil
        if let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] {
            for src in sources {
                if let desc = IOPSGetPowerSourceDescription(info, src)?.takeUnretainedValue() as? [String: Any],
                   let cur = desc[kIOPSCurrentCapacityKey as String] as? Int,
                   let maxCap = desc[kIOPSMaxCapacityKey as String] as? Int, maxCap > 0 {
                    pct = max(0, min(100, (cur * 100) / maxCap))
                    break
                }
            }
        }
        return (onBattery, pct)
    }

    private func computeNightDimFactor() -> Double {
        guard config.autoNightMode else { return 1.0 }
        let comps = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let mins = (comps.hour ?? 12) * 60 + (comps.minute ?? 0)
        // Late evening / night comfort window: 21:30 (1290) -> 07:00 (420)
        if mins >= 1290 || mins < 420 {
            return 0.62
        }
        // Gentle 30-min dusk ramp (21:00 -> 21:30)
        if mins >= 1260 && mins < 1290 {
            let t = Double(mins - 1260) / 30.0
            return 1.0 - t * 0.38
        }
        return 1.0
    }

    private func refreshPowerState() {
        let pwr = readPowerInfo()
        let lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        let nextEco = config.autoBatteryEco && (pwr.onBattery || lowPower)
        let nextLowAlert = config.batteryReactions && pwr.onBattery && (pwr.batteryPercent ?? 100) <= 20

        // Detect Battery -> AC plug-in transition and play the emerald green charging animation!
        if let prevBat = wasOnBattery, prevBat && !pwr.onBattery && config.batteryReactions {
            DispatchQueue.main.async { [weak self] in
                self?.triggerChargeAnimation()
            }
        }
        wasOnBattery = pwr.onBattery

        var changed = false
        if nextEco != isBatteryEcoActive {
            isBatteryEcoActive = nextEco
            syncSampleCounts()
            changed = true
        }
        if nextLowAlert != isLowBatteryAlert {
            isLowBatteryAlert = nextLowAlert
            changed = true
        }
        if changed {
            notifyResourceState()
        }
    }

    private func effectiveRenderScale(for screen: NSScreen) -> CGFloat {
        let native = screen.backingScaleFactor
        if native >= 2.0 {
            return isBatteryEcoActive ? 1.15 : 1.35
        }
        return native
    }

    private func effectiveSampleCount(for screen: NSScreen) -> Int {
        if isBatteryEcoActive && screen.backingScaleFactor >= 2.0 {
            return 1
        }
        return 2
    }

    /// When ambient studio halo is OFF (pure black backdrop), frame MTKView tightly around the helmet + hair + ear shockwaves
    /// so macOS WindowServer skips re-compositing the Menu Bar, Liquid Glass Dock, and empty ultrawide sidebars 60x/sec!
    /// Vertical FOV is adjusted mathematically so the 3D helmet renders at the EXACT same pixel size & perspective.
    private func effectiveStageLayout(for screen: NSScreen) -> (frame: NSRect, fovDegrees: CGFloat) {
        let sw = screen.frame.width
        let sh = screen.frame.height
        let baseFOV: Double = 24.5
        if config.ambientHaloIntensity > 0.005 {
            return (NSRect(x: 0, y: 0, width: sw, height: sh), CGFloat(baseFOV))
        }
        let ratioH = min(1.0, max(0.76, config.helmetScale * 1.15))
        let stageH = max(64.0, (Double(sh) * ratioH).rounded())
        let stageW = min(Double(sw), (stageH * 1.32).rounded())
        let ox = ((Double(sw) - stageW) * 0.5).rounded()
        let oy = ((Double(sh) - stageH) * 0.5).rounded()
        let halfRad = (baseFOV * 0.5) * Double.pi / 180.0
        let adjFov = 2.0 * atan(tan(halfRad) * (stageH / max(1.0, Double(sh)))) * 180.0 / Double.pi
        return (NSRect(x: ox, y: oy, width: stageW, height: stageH), CGFloat(adjFov))
    }

    private func syncSampleCounts() {
        for idx in 0..<hosts.count {
            guard idx < windowScreens.count, idx < renderers.count else { continue }
            let screen = windowScreens[idx]
            let scale = effectiveRenderScale(for: screen)
            let layout = effectiveStageLayout(for: screen)
            if hosts[idx].mtkView.frame != layout.frame {
                hosts[idx].mtkView.frame = layout.frame
            }
            if let cam = renderers[idx].cameraNode.camera, abs(cam.fieldOfView - layout.fovDegrees) > 0.01 {
                cam.fieldOfView = layout.fovDegrees
            }
            hosts[idx].setSampleCount(effectiveSampleCount(for: screen))
            hosts[idx].mtkView.layer?.contentsScale = scale
            let targetSize = CGSize(
                width: max(1, (layout.frame.width * scale).rounded()),
                height: max(1, (layout.frame.height * scale).rounded())
            )
            if hosts[idx].mtkView.drawableSize != targetSize {
                hosts[idx].mtkView.drawableSize = targetSize
            }
        }
    }

    private func activeTargetFPS() -> Int {
        if isBatteryEcoActive { return 30 }
        return config.preferredFPS >= 60 ? 60 : 30
    }

    private func wakeScreen(_ idx: Int) {
        guard idx < renderers.count else { return }
        renderers[idx].wakeFromRest()
        if idx < screenResting.count && screenResting[idx] {
            screenResting[idx] = false
            if idx < lastStepTimes.count {
                lastStepTimes[idx] = CFAbsoluteTimeGetCurrent()
            }
        }
    }

    private func wakeAllVisibleScreens() {
        let now = CFAbsoluteTimeGetCurrent()
        var wokeAny = false
        for idx in 0..<renderers.count {
            let occ = idx < screenOccluded.count ? screenOccluded[idx] : false
            if !occ {
                renderers[idx].wakeFromRest()
                if idx < screenResting.count && screenResting[idx] {
                    screenResting[idx] = false
                    wokeAny = true
                }
                if idx < lastStepTimes.count { lastStepTimes[idx] = now }
            }
        }
        if wokeAny {
            syncDisplayLinks()
            notifyResourceState()
        }
    }

    private func syncDisplayLinks() {
        let globalPause = config.paused || isScreenAsleep
        let now = CFAbsoluteTimeGetCurrent()
        let activeFPS = activeTargetFPS()
        var anyVisibleResting = false
        for idx in 0..<displayLinks.count {
            let occludedThis = idx < screenOccluded.count ? screenOccluded[idx] : false
            let restingThis = idx < screenResting.count ? screenResting[idx] : false
            let shouldPause = globalPause || occludedThis || restingThis
            // Keep the presented image. Release transient attachments only on
            // occlusion or pause, avoiding churn on every blink.
            if globalPause || occludedThis {
                if !releasedDrawables[idx] {
                    hosts[idx].releaseDrawables()
                    releasedDrawables[idx] = true
                }
            } else {
                releasedDrawables[idx] = false
            }
            if !globalPause && !occludedThis && restingThis {
                anyVisibleResting = true
            }
            let link = displayLinks[idx]
            if link.isPaused != shouldPause {
                link.isPaused = shouldPause
                if !shouldPause && idx < lastStepTimes.count {
                    lastStepTimes[idx] = now
                }
            }
            if !shouldPause {
                let active = idx < renderers.count ? renderers[idx].isHighActivity : true
                let idleFPS = idx < screenIdleFPS.count ? screenIdleFPS[idx] : 30
                // Exact integer divisors of 120Hz ProMotion & 180Hz external: 30/60 Hz active, 24/30 Hz settling
                let targetFPS = (active && !isBatteryEcoActive) ? activeFPS : idleFPS
                if idx < currentLinkFPS.count && currentLinkFPS[idx] != targetFPS {
                    currentLinkFPS[idx] = targetFPS
                    let f = Float(targetFPS)
                    link.preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
                }
            }
        }
        // Arm zero-polling event-driven audio wake + single-shot autonomous blink/glance timer ONLY when resting!
        audioEngine.fft.wakeOnNextSignal = anyVisibleResting && (audioEngine.currentMode != .off)
        if anyVisibleResting {
            // Periodic occlusion checks must not postpone an already scheduled blink.
            if nextIdleEventTimer == nil { scheduleNextIdleEventTimer() }
        } else {
            nextIdleEventTimer?.invalidate()
            nextIdleEventTimer = nil
        }
    }

    // MARK: - 100% Event-Driven Wake (Zero 10 Hz Polling! Native mouseMoved + Audio Onset Push + One-Shot Blink Timer!)
    private func startTimers() {
        occlusionTimer?.invalidate()
        nextIdleEventTimer?.invalidate()
        lastMousePoint = NSEvent.mouseLocation

        // Slow 1.5s safety-net occlusion timer (instant updates already driven by NSWorkspace app/Space notifications!)
        let ot = Timer(timeInterval: 1.50, repeats: true) { [weak self] _ in
            self?.checkOcclusion()
        }
        ot.tolerance = 0.30
        RunLoop.main.add(ot, forMode: .common)
        occlusionTimer = ot

        // Native macOS global mouse monitor: 0 CPU wakeups while mouse is still, <5ns when awake, instant wake when resting!
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged]) { [weak self] _ in
                self?.handleGlobalMouseMoved()
            }
        }

        syncDisplayLinks()
    }

    private func sharedAudioSnapshot(now: CFAbsoluteTime) -> AudioSnapshot? {
        guard audioEngine.currentMode != .off else { return nil }
        if let cached = cachedAudioSnap, (now - cachedAudioSnapTime) < 0.008 {
            return cached
        }
        let snap = audioEngine.fft.snapshot()
        cachedAudioSnap = snap
        cachedAudioSnapTime = now
        return snap
    }

    private func handleGlobalMouseMoved() {
        guard !config.paused, !isScreenAsleep, !isOccluded else { return }
        let anyResting = screenResting.enumerated().contains { idx, resting in
            resting && !(idx < screenOccluded.count && screenOccluded[idx])
        }
        guard anyResting else { return }
        let mouse = NSEvent.mouseLocation
        if hypot(mouse.x - lastMousePoint.x, mouse.y - lastMousePoint.y) > 0.75 {
            lastMousePoint = mouse
            lastMouseMoveTime = CFAbsoluteTimeGetCurrent()
            wakeAllVisibleScreens()
        }
    }

    private func handleAudioWakeSignal() {
        guard !config.paused, !isScreenAsleep, !isOccluded else { return }
        wakeAllVisibleScreens()
    }

    private var canStartDuo: Bool {
        config.duoMode && config.gazeMode != "fixed" && renderers.count >= 2
            && renderers.indices.contains { !screenOccluded[$0] && !renderers[$0].quietDesktop(config) }
    }

    /// One timer shared by the resting displays.
    private func scheduleNextIdleEventTimer() {
        nextIdleEventTimer?.invalidate()
        nextIdleEventTimer = nil
        guard !config.paused, !isScreenAsleep, !isOccluded else { return }

        let now = CFAbsoluteTimeGetCurrent()
        lastIdleEventStamp = now
        var minDelay: Double = 30.0
        var hasResting = false

        for idx in 0..<renderers.count {
            guard idx < screenResting.count, screenResting[idx] else { continue }
            if idx < screenOccluded.count && screenOccluded[idx] { continue }
            hasResting = true
            let sec = renderers[idx].secondsUntilNextIdleEvent(config: config)
            if sec < minDelay { minDelay = sec }
        }
        guard hasResting else { return }

        if canStartDuo {
            let visibleCount = (0..<renderers.count).filter { !($0 < screenOccluded.count && screenOccluded[$0]) }.count
            if visibleCount >= 2 {
                let duoWait = max(0.25, nextDuoGlanceTime - now)
                if duoWait < minDelay { minDelay = duoWait }
            }
        }

        let delay = max(0.20, min(30.0, minDelay))
        let t = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            self?.fireScheduledIdleEvent()
        }
        t.tolerance = min(0.15, delay * 0.1)
        RunLoop.main.add(t, forMode: .common)
        nextIdleEventTimer = t
    }

    private func fireScheduledIdleEvent() {
        nextIdleEventTimer = nil
        guard !config.paused, !isScreenAsleep, !isOccluded else { return }
        let now = CFAbsoluteTimeGetCurrent()
        let elapsed = max(0.05, now - lastIdleEventStamp)

        if canStartDuo && (now - lastMouseMoveTime) > 3.2 && now >= nextDuoGlanceTime {
            let visibleCount = (0..<renderers.count).filter { !($0 < screenOccluded.count && screenOccluded[$0]) }.count
            if visibleCount >= 2 {
                wakeAllVisibleScreens()
                return
            }
        }

        var wokeAny = false
        for idx in 0..<renderers.count {
            guard idx < screenResting.count, screenResting[idx] else { continue }
            if idx < screenOccluded.count && screenOccluded[idx] { continue }
            if renderers[idx].advanceIdleTimers(dt: elapsed, config: config) {
                screenResting[idx] = false
                if idx < lastStepTimes.count { lastStepTimes[idx] = now }
                wokeAny = true
            }
        }
        if wokeAny {
            syncDisplayLinks()
            notifyResourceState()
        } else {
            scheduleNextIdleEventTimer()
        }
    }

    private static let ignoredSystemOwners: Set<String> = [
        "Window Server", "Dock", "Wallpaper", "WallpaperAgent", "WallpaperVideoExtension",
        "SystemUIServer", "Control Center", "Notification Center", "Spotlight", "WindowManager"
    ]

    private func checkOcclusion() {
        refreshPowerState()
        if config.flavorRotationMode == "hourly" {
            let now = CFAbsoluteTimeGetCurrent()
            if now - lastHourlyRotationTime >= 3600.0 {
                lastHourlyRotationTime = now
                onRequestFlavorRotation?()
            }
        }
        guard config.autoPauseBackground, !windows.isEmpty else {
            screenOccluded = [Bool](repeating: false, count: windows.count)
            if isOccluded {
                isOccluded = false
                notifyResourceState()
            }
            updateAudioSuspension()
            return
        }

        let myPID = ProcessInfo.processInfo.processIdentifier
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return
        }

        // Quartz display coordinates always use the primary display (origin (0,0)) height as the flip reference
        let primaryHeight = NSScreen.screens.first(where: { $0.frame.origin == .zero })?.frame.height
            ?? NSScreen.screens.first?.frame.height
            ?? 1080
        var allCovered = true
        var hiddenCache: [Int32: Bool] = [:]

        // Pre-filter opaque layer-0 app windows once across all monitors
        var opaqueRects: [CGRect] = []
        opaqueRects.reserveCapacity(16)
        for info in list {
            guard let layer = info[kCGWindowLayer as String] as? Int, layer == 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32, pid != myPID,
                  let alpha = info[kCGWindowAlpha as String] as? Double, alpha > 0.92,
                  let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            if let isOnscreen = info[kCGWindowIsOnscreen as String] as? Bool, !isOnscreen {
                continue
            }
            if let owner = info[kCGWindowOwnerName as String] as? String {
                if Self.ignoredSystemOwners.contains(owner) { continue }
                if owner == "Finder" {
                    let winName = (info[kCGWindowName as String] as? String) ?? ""
                    if winName.isEmpty && rect.width >= 600 && rect.height >= 400 {
                        continue
                    }
                }
            }
            let isHiddenApp: Bool
            if let cached = hiddenCache[pid] {
                isHiddenApp = cached
            } else {
                isHiddenApp = NSRunningApplication(processIdentifier: pid)?.isHidden ?? false
                hiddenCache[pid] = isHiddenApp
            }
            if isHiddenApp { continue }
            opaqueRects.append(rect)
        }

        for (idx, win) in windows.enumerated() {
            let sf = win.frame
            guard sf.width > 1 && sf.height > 1 else { continue }
            let screen = idx < windowScreens.count ? windowScreens[idx] : nil
            let visFrame = screen?.visibleFrame ?? sf
            let visArea = max(1.0, visFrame.width * visFrame.height)

            // Visible frame (excludes Menu Bar & Dock!) in Quartz coordinates
            let quartzVisible = CGRect(
                x: visFrame.origin.x,
                y: primaryHeight - (visFrame.origin.y + visFrame.height),
                width: visFrame.width,
                height: visFrame.height
            )

            // Inner 3x3 sample grid across the centered helmet silhouette (so even a centered browser on 21:9 ultrawide
            // or two split-screen apps covering the helmet drop GPU cleanly to 0.0%!)
            let helmetSpan = min(sf.width * 0.70, sf.height * 0.68 * max(0.60, CGFloat(config.helmetScale)))
            let hx = sf.midX
            let hy = primaryHeight - sf.midY
            let dx = helmetSpan * 0.36
            let dy = helmetSpan * 0.36
            let samplePts: [CGPoint] = [
                CGPoint(x: hx - dx, y: hy - dy), CGPoint(x: hx, y: hy - dy), CGPoint(x: hx + dx, y: hy - dy),
                CGPoint(x: hx - dx, y: hy),      CGPoint(x: hx, y: hy),      CGPoint(x: hx + dx, y: hy),
                CGPoint(x: hx - dx, y: hy + dy), CGPoint(x: hx, y: hy + dy), CGPoint(x: hx + dx, y: hy + dy)
            ]

            var coveredThisScreen = false
            var coveredPoints = 0
            var ptCovered = [Bool](repeating: false, count: 9)

            for rect in opaqueRects {
                // Fast check 1: single maximized app covering >= 90% of visibleFrame (excluding Dock & Menu Bar!)
                let inter = rect.intersection(quartzVisible)
                if !inter.isNull && (inter.width * inter.height) / visArea >= 0.90 {
                    coveredThisScreen = true
                    break
                }
                // Check 2: when background is pure black (no wide ambient halo), pause if opaque windows cover 100% of the helmet 3x3 grid!
                if config.ambientHaloIntensity <= 0.005 {
                    for pIdx in 0..<9 where !ptCovered[pIdx] {
                        if rect.contains(samplePts[pIdx]) {
                            ptCovered[pIdx] = true
                            coveredPoints += 1
                        }
                    }
                    if coveredPoints == 9 {
                        coveredThisScreen = true
                        break
                    }
                }
            }

            if idx < screenOccluded.count {
                let wasCovered = screenOccluded[idx]
                screenOccluded[idx] = coveredThisScreen
                if wasCovered && !coveredThisScreen {
                    wakeScreen(idx)
                }
            }
            if !coveredThisScreen {
                allCovered = false
            }
        }

        if allCovered != isOccluded {
            isOccluded = allCovered
            if !isOccluded {
                let now = CFAbsoluteTimeGetCurrent()
                for i in 0..<lastStepTimes.count { lastStepTimes[i] = now }
            }
            notifyResourceState()
        }
        updateAudioSuspension()
        syncDisplayLinks()
    }

    /// Avoids tearing down & recreating the CoreAudio HAL Aggregate Device on window occlusion
    /// (which causes audible speaker clicks/crackles on MacBook speakers!); only stops hardware on manual Pause or Screen Sleep.
    private func updateAudioSuspension() {
        let shouldStopHardware = config.paused || isScreenAsleep
        audioEngine.setHardwareSuspended(shouldStopHardware)
        audioEngine.fft.isSuspended = shouldStopHardware || isOccluded
    }

    private func notifyResourceState() {
        if config.paused {
            onResourceStateChange?("Pause manuelle")
        } else if isScreenAsleep {
            onResourceStateChange?("Écran en veille")
        } else if isOccluded {
            onResourceStateChange?("Bureau masqué")
        } else {
            let visibleIndices = (0..<renderers.count).filter { !($0 < screenOccluded.count && screenOccluded[$0]) }
            let allResting = !visibleIndices.isEmpty && visibleIndices.allSatisfy { $0 < screenResting.count && screenResting[$0] }
            if allResting {
                onResourceStateChange?("Rendu au repos")
            } else if isBatteryEcoActive {
                onResourceStateChange?("Éco sur batterie")
            } else {
                let anyHigh = visibleIndices.contains { renderers[$0].isHighActivity }
                let fps = anyHigh ? "\(activeTargetFPS()) fps VSync" : "éco VSync"
                onResourceStateChange?("3D Metal actif • \(fps)")
            }
        }
    }

    @objc private func handleDisplayLink(_ sender: CADisplayLink) {
        guard let idx = displayLinks.firstIndex(where: { $0 === sender }) else { return }
        tickScreen(idx, force: false)
    }

    private func tickAllScreens(force: Bool) {
        for idx in 0..<renderers.count {
            tickScreen(idx, force: force)
        }
    }

    private func tickScreen(_ idx: Int, force: Bool) {
        guard idx < renderers.count, idx < windows.count, idx < hosts.count else { return }
        if !force && (config.paused || isScreenAsleep || isOccluded) {
            return
        }
        if idx < screenOccluded.count && screenOccluded[idx] {
            return
        }

        let now = CFAbsoluteTimeGetCurrent()
        let prevTime = idx < lastStepTimes.count ? lastStepTimes[idx] : (now - 1.0 / 60.0)
        let dt = min(0.05, max(0.004, now - prevTime))
        if idx < lastStepTimes.count {
            lastStepTimes[idx] = now
        }

        let mouse = NSEvent.mouseLocation
        let movedNow = hypot(mouse.x - lastMousePoint.x, mouse.y - lastMousePoint.y) > 0.75
        if movedNow {
            lastMousePoint = mouse
            lastMouseMoveTime = now
            if duoGlanceEndTime > now {
                duoGlanceEndTime = 0
                for r in renderers { r.setDuoGlance(x: 0, y: 0, active: false) }
            }
        }
        let moved = movedNow || (now - lastMouseMoveTime) < 0.06

        // Multi-screen "Mode Duo Complice": neighboring monitors occasionally glance at each other & wink!
        if (duoGlanceEndTime > 0 || canStartDuo) && (now - lastMouseMoveTime) > 3.2 {
            let visibleIndices = (0..<renderers.count).filter { !($0 < screenOccluded.count && screenOccluded[$0]) }
            if visibleIndices.count >= 2 {
                if duoGlanceEndTime > now {
                    if !duoWinkFired && (duoGlanceEndTime - now) < 1.85 {
                        duoWinkFired = true
                        let winker = Bool.random() ? duoLeftIdx : duoRightIdx
                        if winker < renderers.count {
                            let side = (winker == duoLeftIdx) ? 1 : 0
                            renderers[winker].triggerWink(side: side)
                        }
                    }
                } else {
                    if duoGlanceEndTime > 0 {
                        duoGlanceEndTime = 0
                        for r in renderers { r.setDuoGlance(x: 0, y: 0, active: false) }
                    }
                    if now >= nextDuoGlanceTime && canStartDuo {
                        let sorted = visibleIndices.sorted { windows[$0].frame.origin.x < windows[$1].frame.origin.x }
                        duoLeftIdx = sorted.first!
                        duoRightIdx = sorted.last!
                        duoGlanceEndTime = now + 2.9
                        duoWinkFired = false
                        nextDuoGlanceTime = now + Double.random(in: 14.0...26.0)
                        renderers[duoLeftIdx].setDuoGlance(x: 0.86, y: 0.04, active: true)
                        renderers[duoRightIdx].setDuoGlance(x: -0.86, y: 0.04, active: true)
                    }
                }
            }
        } else if duoGlanceEndTime > 0 {
            duoGlanceEndTime = 0
            for r in renderers { r.setDuoGlance(x: 0, y: 0, active: false) }
        }

        let snap = sharedAudioSnapshot(now: now)
        let bins = snap?.bins ?? []
        let fresh = snap?.fresh ?? false
        let kickSeq = snap?.kickSeq ?? 0
        let kickStr = snap?.kickStrength ?? 0
        let subLin  = snap?.subBassLinear ?? 0

        let nightDim = computeNightDimFactor()
        let frame = windows[idx].frame
        let nx = ((mouse.x - frame.origin.x) / max(1.0, frame.size.width)) * 2.0 - 1.0
        let ny = (1.0 - (mouse.y - frame.origin.y) / max(1.0, frame.size.height)) * 2.0 - 1.0
        renderers[idx].setPointer(nx: nx, ny: ny, moved: moved)

        // Apply this specific monitor's assigned character, Sugar Pop Run flavor, and EQ style!
        var screenCfg = config
        screenCfg.nightDimFactor = nightDim
        screenCfg.lowBatteryAlert = isLowBatteryAlert
        if config.allScreens && idx < screenIDs.count {
            let sid = screenIDs[idx]
            screenCfg.helmetModel = config.model(forDisplayID: sid)
            screenCfg.activeFlavorOverride = config.flavorID(forDisplayID: sid, model: screenCfg.helmetModel)
            screenCfg.eqStyle = config.eqStyle(forDisplayID: sid, model: screenCfg.helmetModel)
        } else {
            screenCfg.activeFlavorOverride = (screenCfg.helmetModel == "pop") ? config.popFlavor : config.poupouFlavor
        }
        renderers[idx].step(dt: dt, config: screenCfg, audioBins: bins, audioFresh: fresh,
                            kickSeq: kickSeq, kickStrength: kickStr, subBassLinear: subLin, preparingDrop: snap?.preparingDrop ?? false, drop: snap?.drop)
        hosts[idx].renderFrame()

        // Event-driven GPU rest: once springs, eyes & audio completely settle, pause CADisplayLink (0.0% GPU!)
        if !force && idx < displayLinks.count && idx < currentLinkFPS.count {
            if renderers[idx].isResting {
                if idx < screenResting.count && !screenResting[idx] {
                    screenResting[idx] = true
                    syncDisplayLinks()
                    notifyResourceState()
                }
            } else {
                let idleFPS = idx < screenIdleFPS.count ? screenIdleFPS[idx] : 30
                let targetFPS = (renderers[idx].isHighActivity && !isBatteryEcoActive) ? activeTargetFPS() : idleFPS
                if currentLinkFPS[idx] != targetFPS {
                    currentLinkFPS[idx] = targetFPS
                    let f = Float(targetFPS)
                    displayLinks[idx].preferredFrameRateRange = CAFrameRateRange(minimum: f, maximum: f, preferred: f)
                    notifyResourceState()
                }
            }
        }
    }

    // MARK: - System Wake / Unlock / Display Notifications
    private func setupObservers() {
        let wsNC = NSWorkspace.shared.notificationCenter
        wsNC.addObserver(self, selector: #selector(handleWake), name: NSWorkspace.didWakeNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(handleScreenSleep), name: NSWorkspace.screensDidSleepNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(handleScreenWake), name: NSWorkspace.screensDidWakeNotification, object: nil)
        // Instant event-driven occlusion on app switch, hide/unhide, or Space swipe!
        wsNC.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.didHideApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.didUnhideApplicationNotification, object: nil)
        wsNC.addObserver(self, selector: #selector(handleWorkspaceChange), name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleScreenParamsChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handlePowerStateChanged),
            name: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil
        )

        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleScreenUnlocked),
            name: NSNotification.Name("com.apple.screenIsUnlocked"),
            object: nil
        )
    }

    @objc private func handleWorkspaceChange() {
        guard !config.paused, !isScreenAsleep else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
            self?.checkOcclusion()
        }
    }

    @objc private func handleScreenSleep() {
        isScreenAsleep = true
        updateAudioSuspension()
        syncDisplayLinks()
        notifyResourceState()
    }

    @objc private func handleScreenWake() {
        isScreenAsleep = false
        updateAudioSuspension()
        let now = CFAbsoluteTimeGetCurrent()
        for i in 0..<lastStepTimes.count { lastStepTimes[i] = now }
        syncDisplayLinks()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.triggerBoot()
            self?.notifyResourceState()
        }
    }

    @objc private func handleWake() {
        isScreenAsleep = false
        updateAudioSuspension()
        let now = CFAbsoluteTimeGetCurrent()
        for i in 0..<lastStepTimes.count { lastStepTimes[i] = now }
        syncDisplayLinks()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.triggerBoot()
            self?.notifyResourceState()
        }
    }

    @objc private func handleScreenUnlocked() {
        isScreenAsleep = false
        updateAudioSuspension()
        let now = CFAbsoluteTimeGetCurrent()
        for i in 0..<lastStepTimes.count { lastStepTimes[i] = now }
        syncDisplayLinks()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self else { return }
            if self.config.flavorRotationMode == "unlock" {
                self.onRequestFlavorRotation?()
            }
            self.triggerBoot()
            self.notifyResourceState()
        }
    }

    @objc private func handlePowerStateChanged() {
        DispatchQueue.main.async { [weak self] in
            self?.refreshPowerState()
        }
    }

    @objc private func handleScreenParamsChanged() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.rebuildWindows()
        }
    }
}
