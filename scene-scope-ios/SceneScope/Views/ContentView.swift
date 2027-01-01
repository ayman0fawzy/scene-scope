import SwiftUI

struct ContentView: View {
    @StateObject private var vm = MonitorViewModel()

    var body: some View {
        let ar = vm.state.arabicUi
        let cam = vm.state.camera
        let camConnected = vm.state.sourceMode.isCameraControl && cam.supported && vm.state.isConnected

        ZStack {
            SceneColors.deepNavy.ignoresSafeArea()

            // Raw / Processed Live View Canvas
            if let img = vm.displayFrame {
                Image(uiImage: img)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(x: vm.state.flipHorizontal ? -1 : 1, y: 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if !vm.state.touchLocked {
                            vm.toggleHudVisibility()
                        }
                    }
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(SceneColors.sceneOrange)
                    Text(vm.state.statusText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(SceneColors.mutedWhite)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                }
            }

            // Shooting Overlays (kept in FULL & SHOOT; hidden in PURE)
            if vm.state.showShootingTools {
                FrameGuidesView(
                    aspectGuide: vm.state.aspectGuide,
                    gridMode: vm.state.gridMode,
                    dualFormat: vm.state.dualFormatGuide,
                    showSpotCross: vm.state.showSpotMeter || vm.state.falseColorMode == .elZone
                )
                .ignoresSafeArea()

                if vm.state.falseColorMode != .off {
                    HStack {
                        FalseColorLegendView(mode: vm.state.falseColorMode)
                            .padding(.leading, 12)
                        Spacer()
                    }
                }

                if vm.state.showSpotMeter || vm.state.falseColorMode == .elZone {
                    VStack {
                        SpotMeterBadgeView(scope: vm.scope)
                            .padding(.top, vm.state.showMenus ? 52 : 12)
                        Spacer()
                    }
                }

                // Operational Shutter / REC / AF / BODY Rail (kept visible in SHOOT mode!)
                if camConnected {
                    HStack {
                        Spacer()
                        cameraActionRail
                            .padding(.trailing, 12)
                    }
                }

                // Scopes Row (drops cleanly down when Dock is hidden in SHOOT mode)
                if vm.state.showHistogram || vm.state.showWaveform || vm.state.showVectorscope {
                    let bottomPad: CGFloat = {
                        if !vm.state.showMenus { return 14 }
                        return vm.state.activePanel != .none ? 196 : 68
                    }()
                    VStack {
                        Spacer()
                        HStack {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) {
                                    if vm.state.showHistogram { HistogramWidgetView(scope: vm.scope) }
                                    if vm.state.showWaveform { WaveformWidgetView(scope: vm.scope) }
                                    if vm.state.showVectorscope { VectorscopeWidgetView(scope: vm.scope) }
                                }
                            }
                            Spacer()
                        }
                        .padding(.leading, 12)
                        .padding(.bottom, bottomPad)
                    }
                    .environment(\.layoutDirection, .leftToRight)
                }
            }

            // Top Telemetry Strip (FULL mode only; leaves end space for fixed 3-state HUD button)
            if vm.state.showMenus {
                VStack {
                    HStack(spacing: 6) {
                        statusPill(ar: ar)
                        Spacer(minLength: 4)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 5) {
                                hudChip(ar ? "EN" : "عر", active: false, enabled: !vm.state.touchLocked) { vm.toggleLanguage() }
                                hudChip("SNAP", active: false, enabled: !vm.state.touchLocked) { vm.saveSnapshot() }
                                hudChip("BRT", active: vm.state.maxBrightness, enabled: !vm.state.touchLocked) { vm.toggleMaxBrightness() }
                                hudChip(vm.state.touchLocked ? "LOCKED" : "LOCK", active: vm.state.touchLocked, enabled: true) { vm.toggleTouchLock() }
                            }
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 88)
                    .padding(.top, 10)
                    Spacer()
                }
            }

            // Fixed 3-state HUD Cycle Button — stationary in exact same corner across FULL / SHOOT / PURE
            VStack {
                HStack {
                    Spacer()
                    fixedHudCycleButton(ar: ar)
                        .padding(.top, 10)
                        .padding(.trailing, 12)
                }
                Spacer()
            }

            // Toast notification
            if let msg = vm.state.lastToast {
                VStack {
                    Text(msg)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(SceneColors.pureWhite)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 7)
                        .background(SceneColors.royalNavy)
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(SceneColors.sceneOrange, lineWidth: 1))
                        .cornerRadius(12)
                        .padding(.top, 54)
                    Spacer()
                }
            }

            // Bottom Tool Drawer + Dock (FULL mode only)
            if vm.state.showMenus {
                VStack(spacing: 8) {
                    Spacer()
                    if vm.state.activePanel != .none {
                        toolDrawer(ar: ar)
                    }
                    dockBar(ar: ar, camConnected: camConnected)
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
        .environment(\.layoutDirection, ar ? .rightToLeft : .leftToRight)
        .sheet(isPresented: $vm.state.showCompatSheet) {
            CompatibilitySheet(arabicUi: ar)
        }
    }

    private func fixedHudCycleButton(ar: Bool) -> some View {
        let mode = vm.state.hudMode
        let enabled = vm.state.showMenus ? !vm.state.touchLocked : true
        let bg: Color = {
            switch mode {
            case .full: return SceneColors.panelScrim
            case .shoot: return SceneColors.royalNavyMid.opacity(0.90)
            case .pure: return SceneColors.panelScrim.opacity(0.42)
            }
        }()
        let border: Color = {
            switch mode {
            case .full: return SceneColors.pureWhite.opacity(0.18)
            case .shoot: return SceneColors.sceneOrange.opacity(0.85)
            case .pure: return SceneColors.pureWhite.opacity(0.24)
            }
        }()
        let fg: Color = {
            switch mode {
            case .full: return enabled ? SceneColors.pureWhite : SceneColors.mutedWhite.opacity(0.4)
            case .shoot: return SceneColors.sceneOrange
            case .pure: return SceneColors.pureWhite.opacity(0.85)
            }
        }()

        return Button {
            vm.toggleHudVisibility()
        } label: {
            VStack(spacing: 2) {
                Text(ar ? mode.labelAr : mode.labelEn)
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(fg)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    ForEach(1...3, id: \.self) { i in
                        Circle()
                            .fill(i <= mode.filledDots ? SceneColors.sceneOrange.opacity(mode == .pure ? 0.75 : 1.0) : SceneColors.pureWhite.opacity(0.25))
                            .frame(width: 4, height: 4)
                    }
                }
            }
            .frame(width: 68, height: 36)
            .background(bg)
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(border, lineWidth: 1))
            .cornerRadius(14)
        }
        .disabled(!enabled)
    }

    private func statusPill(ar: Bool) -> some View {
        let dotColor: Color = {
            if vm.state.camera.isRecordingMovie { return SceneColors.signalRed }
            if vm.state.isConnected { return SceneColors.signalGreen }
            return SceneColors.signalAmber
        }()
        let srcLabel = ar ? vm.state.sourceMode.labelAr : vm.state.sourceMode.labelEn

        return Button {
            if !vm.state.touchLocked { vm.togglePanel(.source) }
        } label: {
            HStack(spacing: 7) {
                Circle().fill(dotColor).frame(width: 8, height: 8)
                Text("SCENE SCOPE")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundColor(SceneColors.pureWhite)
                Text(
                    vm.state.isConnected
                        ? "\(srcLabel) • \(vm.state.inputWidth)x\(vm.state.inputHeight) • \(Int(vm.state.fpsEstimate))fps"
                        : vm.state.statusText
                )
                .font(.system(size: 10))
                .foregroundColor(vm.state.isConnected ? SceneColors.mutedWhite : SceneColors.signalAmber)
                .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(SceneColors.panelScrim)
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(SceneColors.pureWhite.opacity(0.14), lineWidth: 1))
            .cornerRadius(18)
        }
    }

    private var cameraActionRail: some View {
        let cam = vm.state.camera
        let enabled = !vm.state.touchLocked
        return VStack(spacing: 8) {
            Button { vm.setMovieMode(!cam.isMovieMode) } label: {
                Text(cam.isMovieMode ? "VIDEO" : "PHOTO")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(SceneColors.pureWhite)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(cam.isMovieMode ? SceneColors.signalRed : SceneColors.royalNavyMid)
                    .cornerRadius(9)
            }
            .disabled(!enabled)

            Button {
                if cam.isMovieMode { vm.toggleRec() } else { vm.triggerShutter() }
            } label: {
                ZStack {
                    Circle().stroke(SceneColors.pureWhite, lineWidth: 3).frame(width: 52, height: 52)
                    RoundedRectangle(cornerRadius: cam.isRecordingMovie ? 6 : 22)
                        .fill(cam.isRecordingMovie || cam.isMovieMode ? SceneColors.signalRed : SceneColors.sceneOrange)
                        .frame(width: cam.isRecordingMovie ? 22 : 38, height: cam.isRecordingMovie ? 22 : 38)
                }
            }
            .disabled(!enabled)

            hudChip("AF", active: cam.focusBusy, enabled: enabled) { vm.triggerAf() }

            Button { vm.toggleHostPc() } label: {
                Text(cam.hostPcMode ? "PC" : "BODY")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundColor(cam.hostPcMode ? SceneColors.pureWhite : SceneColors.deepNavy)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(cam.hostPcMode ? SceneColors.royalNavyMid : SceneColors.signalGreen)
                    .cornerRadius(9)
            }
            .disabled(!enabled)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(SceneColors.pureWhite.opacity(0.16), lineWidth: 1))
        .cornerRadius(16)
    }

    private func toolDrawer(ar: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            switch vm.state.activePanel {
            case .source:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(SourceMode.allCases) { m in
                            hudChip(ar ? m.labelAr : m.labelEn, active: vm.state.sourceMode == m) {
                                vm.startSource(m)
                            }
                        }
                        hudChip(ar ? "مصفوفة التوافق" : "COMPAT", active: false) {
                            vm.state.showCompatSheet = true
                        }
                    }
                }
                if vm.state.sourceMode != .testCard {
                    HStack(spacing: 8) {
                        TextField("Camera IP", text: ipBinding(for: vm.state.sourceMode))
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 12, design: .monospaced))
                            .keyboardType(.numbersAndPunctuation)
                            .autocorrectionDisabled()
                        hudChip(ar ? "اتصال" : "CONNECT", active: true) {
                            vm.startSource(vm.state.sourceMode)
                        }
                    }
                }
                Text(ar ? "نسخة آيفون Beta (واي فاي فقط) — بروتوكولات D7200 / Z6II / C50 وSony HTTP." : "iOS Wi-Fi Beta — D7200 / Z6II / C50 PTP/IP & CCAPI + Sony HTTP.")
                    .font(.system(size: 9))
                    .foregroundColor(SceneColors.mutedWhite)

            case .camera:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        propDial("SHUTTER", vm.state.camera.shutter)
                        propDial("APERTURE", vm.state.camera.aperture)
                        propDial("ISO", vm.state.camera.iso)
                        propDial("EV", vm.state.camera.evBias)
                        propDial("WB", vm.state.camera.whiteBalance)
                        hudChip("REFRESH", active: false) { vm.refreshProps() }
                    }
                }

            case .exposure:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(FalseColorMode.allCases) { m in
                            hudChip(m.label, active: vm.state.falseColorMode == m) { vm.state.falseColorMode = m }
                        }
                        hudChip("SPOT", active: vm.state.showSpotMeter) { vm.state.showSpotMeter.toggle() }
                        hudChip("ZEBRA", active: vm.state.zebraEnabled) { vm.state.zebraEnabled.toggle() }
                        hudChip("70%", active: vm.state.zebraEnabled && abs(vm.state.zebraThreshold - 0.70) < 0.03) {
                            vm.state.zebraEnabled = true; vm.state.zebraThreshold = 0.70
                        }
                        hudChip("95%", active: vm.state.zebraEnabled && vm.state.zebraThreshold >= 0.90) {
                            vm.state.zebraEnabled = true; vm.state.zebraThreshold = 0.95
                        }
                    }
                }

            case .focus:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        hudChip("PEAKING", active: vm.state.peakingEnabled) { vm.state.peakingEnabled.toggle() }
                        ForEach(PeakingColor.allCases) { c in
                            hudChip(c.label, active: vm.state.peakingColor == c) { vm.state.peakingColor = c }
                        }
                        hudChip("◀", active: false) { vm.driveFocus(near: true, steps: 120) }
                        hudChip("▶", active: false) { vm.driveFocus(near: false, steps: 120) }
                    }
                }
                HStack {
                    Text("Sens")
                        .font(.system(size: 10))
                        .foregroundColor(SceneColors.mutedWhite)
                    Slider(value: $vm.state.peakingSensitivity, in: 0.1...0.95)
                        .tint(SceneColors.sceneOrange)
                }

            case .guides:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(AspectGuide.allCases) { g in
                            hudChip(g.label, active: vm.state.aspectGuide == g) { vm.state.aspectGuide = g }
                        }
                        hudChip("DUAL", active: vm.state.dualFormatGuide) { vm.state.dualFormatGuide.toggle() }
                        ForEach(GridMode.allCases) { g in
                            hudChip(g.label, active: vm.state.gridMode == g) { vm.state.gridMode = g }
                        }
                        hudChip("FLIP H", active: vm.state.flipHorizontal) { vm.state.flipHorizontal.toggle() }
                    }
                }

            case .scopes:
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        hudChip("HISTOGRAM", active: vm.state.showHistogram) { vm.state.showHistogram.toggle() }
                        hudChip("WAVEFORM", active: vm.state.showWaveform) { vm.state.showWaveform.toggle() }
                        hudChip("VECTOR", active: vm.state.showVectorscope) { vm.state.showVectorscope.toggle() }
                        hudChip("SPOT", active: vm.state.showSpotMeter) { vm.state.showSpotMeter.toggle() }
                    }
                }

            case .none:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(SceneColors.sceneOrange.opacity(0.45), lineWidth: 1))
        .cornerRadius(14)
    }

    private func dockBar(ar: Bool, camConnected: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if camConnected {
                    dockBtn(ar ? "الكاميرا" : "CAMERA", selected: vm.state.activePanel == .camera, dot: true) { vm.togglePanel(.camera) }
                }
                dockBtn(ar ? "المصدر" : "SOURCE", selected: vm.state.activePanel == .source, dot: vm.state.isConnected) { vm.togglePanel(.source) }
                dockBtn(ar ? "التعريض" : "EXPOSURE", selected: vm.state.activePanel == .exposure, dot: vm.state.zebraEnabled || vm.state.falseColorMode != .off) { vm.togglePanel(.exposure) }
                dockBtn(ar ? "الفوكس" : "FOCUS", selected: vm.state.activePanel == .focus, dot: vm.state.peakingEnabled) { vm.togglePanel(.focus) }
                dockBtn(ar ? "الخطوط" : "GUIDES", selected: vm.state.activePanel == .guides, dot: vm.state.aspectGuide != .off || vm.state.dualFormatGuide || vm.state.gridMode != .off) { vm.togglePanel(.guides) }
                dockBtn(ar ? "القياسات" : "SCOPES", selected: vm.state.activePanel == .scopes, dot: vm.state.showHistogram || vm.state.showWaveform || vm.state.showVectorscope) { vm.togglePanel(.scopes) }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(SceneColors.panelScrim)
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(SceneColors.pureWhite.opacity(0.14), lineWidth: 1))
        .cornerRadius(14)
    }

    private func propDial(_ label: String, _ prop: CameraProp?) -> some View {
        VStack(spacing: 4) {
            Text(label).font(.system(size: 8, weight: .bold)).foregroundColor(SceneColors.mutedWhite)
            Text(prop?.formatValue() ?? "—")
                .font(.system(size: 11, weight: .heavy))
                .foregroundColor(prop?.writable == true ? SceneColors.pureWhite : SceneColors.mutedWhite)
            HStack(spacing: 6) {
                Button("−") { if let p = prop { vm.stepProp(p, delta: -1) } }
                    .disabled(prop?.writable != true)
                    .frame(width: 26, height: 22)
                    .background(SceneColors.royalNavyMid)
                    .foregroundColor(SceneColors.pureWhite)
                    .cornerRadius(6)
                Button("+") { if let p = prop { vm.stepProp(p, delta: 1) } }
                    .disabled(prop?.writable != true)
                    .frame(width: 26, height: 22)
                    .background(SceneColors.royalNavyMid)
                    .foregroundColor(SceneColors.pureWhite)
                    .cornerRadius(6)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(SceneColors.royalNavy)
        .cornerRadius(10)
    }

    private func hudChip(_ title: String, active: Bool, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(enabled ? SceneColors.pureWhite : SceneColors.mutedWhite.opacity(0.4))
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(active ? SceneColors.sceneOrange : SceneColors.royalNavyMid.opacity(0.85))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(active ? SceneColors.sceneOrange : SceneColors.pureWhite.opacity(0.18), lineWidth: 1))
                .cornerRadius(10)
        }
        .disabled(!enabled)
    }

    private func dockBtn(_ title: String, selected: Bool, dot: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if dot && !selected {
                    Circle().fill(SceneColors.sceneOrange).frame(width: 6, height: 6)
                }
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(vm.state.touchLocked ? SceneColors.mutedWhite.opacity(0.4) : SceneColors.pureWhite)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(selected ? SceneColors.sceneOrange : SceneColors.royalNavyMid.opacity(0.75))
            .cornerRadius(10)
        }
        .disabled(vm.state.touchLocked)
    }

    private func ipBinding(for mode: SourceMode) -> Binding<String> {
        switch mode {
        case .nikonWifi: return $vm.state.nikonIp
        case .canonWifi: return $vm.state.canonIp
        case .sonyWifi: return $vm.state.sonyIp
        case .testCard: return .constant("")
        }
    }
}
