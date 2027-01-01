import Combine
import Foundation
import SwiftUI
import UIKit

@MainActor
final class MonitorViewModel: ObservableObject {
    @Published var state = MonitorState()
    @Published var scope = ScopeData()
    @Published var displayFrame: UIImage? = nil

    private var activeSource: CameraSource?
    private var lastRawFrame: UIImage?
    private var lastFpsTick = Date()
    private var framesSinceTick = 0
    private var analysisCounter = 0
    private var toastWork: DispatchWorkItem?
    private var prevBrightness: CGFloat = UIScreen.main.brightness
    private let fxQueue = DispatchQueue(label: "com.scenephotoclub.scope.fx", qos: .userInteractive)
    private var fxBusy = false

    init() {
        startSource(.testCard)
    }

    func startSource(_ mode: SourceMode) {
        activeSource?.stop()
        activeSource = nil

        state.sourceMode = mode
        state.isConnected = false
        state.activePanel = mode == .testCard ? .none : state.activePanel
        state.cameraModel = ""
        state.cameraFirmware = ""

        let src: CameraSource
        switch mode {
        case .nikonWifi:
            src = NikonPtpipSource(host: state.nikonIp)
        case .canonWifi:
            src = CanonWifiSource(host: state.canonIp)
        case .sonyWifi:
            src = SonyWifiSource(host: state.sonyIp)
        case .testCard:
            src = TestPatternSource()
        }
        activeSource = src

        let cbs = CameraCallbacks(
            onStatus: { [weak self] st in
                guard let self else { return }
                self.state.isConnected = st.connected
                self.state.statusText = st.message
                if st.width > 0 && st.height > 0 {
                    self.state.inputWidth = st.width
                    self.state.inputHeight = st.height
                }
            },
            onFrame: { [weak self] img, ms in
                self?.handleIncomingFrame(img, transportMs: ms)
            },
            onControlState: { [weak self] ctrl in
                self?.state.camera = ctrl
            },
            onDeviceInfo: { [weak self] info in
                self?.state.cameraModel = info.displayName()
                self?.state.cameraFirmware = info.deviceVersion
            },
            onNotify: { [weak self] msg in
                self?.showToast(msg)
            }
        )
        src.start(callbacks: cbs)
    }

    private func handleIncomingFrame(_ img: UIImage, transportMs: Float) {
        lastRawFrame = img
        state.transportMs = transportMs
        framesSinceTick += 1
        let now = Date()
        let dt = now.timeIntervalSince(lastFpsTick)
        if dt >= 1.0 {
            state.fpsEstimate = Float(Double(framesSinceTick) / dt)
            framesSinceTick = 0
            lastFpsTick = now
        }

        let needFx = state.falseColorMode != .off || state.zebraEnabled || state.peakingEnabled
        let needScope = state.showShootingTools && (state.showHistogram || state.showWaveform || state.showVectorscope || state.showSpotMeter || state.falseColorMode == .elZone)
        analysisCounter += 1
        let doScope = needScope && (analysisCounter % 2 == 0)

        if !needFx && !doScope {
            displayFrame = img
            return
        }
        if !needFx {
            displayFrame = img
        }
        guard !fxBusy else { return }
        fxBusy = true

        let fc = state.falseColorMode
        let zeb = state.zebraEnabled
        let zebT = state.zebraThreshold
        let peak = state.peakingEnabled
        let peakCol = state.peakingColor
        let peakSens = state.peakingSensitivity

        fxQueue.async { [weak self] in
            let rendered = needFx
                ? ScopeAnalyzer.applyEffects(
                    image: img,
                    falseColor: fc,
                    zebra: zeb,
                    zebraThreshold: zebT,
                    peaking: peak,
                    peakingColor: peakCol,
                    peakingSensitivity: peakSens
                )
                : img
            let analyzed = doScope ? ScopeAnalyzer.analyze(image: img) : nil

            DispatchQueue.main.async {
                guard let self else { return }
                if needFx { self.displayFrame = rendered }
                if let analyzed { self.scope = analyzed }
                self.fxBusy = false
            }
        }
    }

    // MARK: - 3-State HUD Cycle (matches Android v4.1.3)

    func toggleHudVisibility() {
        guard !state.touchLocked else { return }
        let next = state.hudMode.next()
        state.hudMode = next
        if next != .full {
            state.activePanel = .none
        }
        let ar = state.arabicUi
        switch next {
        case .shoot:
            showToast(ar ? "تم إخفاء القوائم — أدوات التصوير ظاهرة" : "Menus hidden — shooting tools active")
        case .pure:
            showToast(ar ? "عرض صافي — اضغط لإظهار الكل" : "All hidden — tap SHOW to restore")
        case .full:
            showToast(ar ? "تم إظهار كل القوائم" : "Full HUD restored")
        }
    }

    func togglePanel(_ panel: ActivePanel) {
        guard !state.touchLocked else { return }
        state.activePanel = (state.activePanel == panel) ? .none : panel
    }

    func toggleLanguage() {
        guard !state.touchLocked else { return }
        state.arabicUi.toggle()
    }

    func toggleTouchLock() {
        state.touchLocked.toggle()
        if state.touchLocked { state.activePanel = .none }
    }

    func toggleMaxBrightness() {
        guard !state.touchLocked else { return }
        state.maxBrightness.toggle()
        if state.maxBrightness {
            prevBrightness = UIScreen.main.brightness
            UIScreen.main.brightness = 1.0
        } else {
            UIScreen.main.brightness = prevBrightness
        }
    }

    func saveSnapshot() {
        guard let img = displayFrame ?? lastRawFrame else {
            showToast(state.arabicUi ? "لا توجد صورة للحفظ" : "No frame to save")
            return
        }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        showToast(state.arabicUi ? "تم حفظ لقطة في الصور" : "Snapshot saved to Photos")
    }

    // MARK: - Camera Controls

    func triggerShutter() { activeSource?.triggerPhotoCapture() }
    func toggleRec() { activeSource?.toggleMovieRecording() }
    func setMovieMode(_ movie: Bool) { activeSource?.setMovieMode(movie) }
    func toggleHostPc() { activeSource?.toggleHostPcMode() }
    func triggerAf(normX: CGFloat? = nil, normY: CGFloat? = nil) { activeSource?.triggerAutofocus(normX: normX, normY: normY) }
    func driveFocus(near: Bool, steps: Int) { activeSource?.driveManualFocus(near: near, steps: steps) }
    func stepProp(_ prop: CameraProp, delta: Int) { activeSource?.stepProperty(prop, delta: delta) }
    func refreshProps() { activeSource?.refreshProperties() }

    func showToast(_ msg: String) {
        toastWork?.cancel()
        state.lastToast = msg
        let work = DispatchWorkItem { [weak self] in
            self?.state.lastToast = nil
        }
        toastWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2, execute: work)
    }

    deinit {
        activeSource?.stop()
    }
}
