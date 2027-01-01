import Foundation

enum SourceMode: String, CaseIterable, Identifiable {
    case nikonWifi
    case canonWifi
    case sonyWifi
    case testCard

    var id: String { rawValue }

    var labelEn: String {
        switch self {
        case .nikonWifi: return "Nikon Wi-Fi"
        case .canonWifi: return "Canon Wi-Fi"
        case .sonyWifi: return "Sony Wi-Fi"
        case .testCard: return "Test Card"
        }
    }

    var labelAr: String {
        switch self {
        case .nikonWifi: return "واي فاي نيكون"
        case .canonWifi: return "واي فاي كانون"
        case .sonyWifi: return "واي فاي سوني"
        case .testCard: return "بطاقة اختبار"
        }
    }

    var isCameraControl: Bool {
        self != .testCard
    }

    var brandTitle: String {
        switch self {
        case .nikonWifi: return "NIKON"
        case .canonWifi: return "CANON"
        case .sonyWifi: return "SONY"
        case .testCard: return ""
        }
    }
}

enum HudVisibilityMode: String, CaseIterable {
    case full
    case shoot
    case pure

    var labelEn: String {
        switch self {
        case .full: return "HUD"
        case .shoot: return "HIDE"
        case .pure: return "SHOW"
        }
    }

    var labelAr: String {
        switch self {
        case .full: return "قوائم"
        case .shoot: return "إخفاء"
        case .pure: return "إظهار"
        }
    }

    var filledDots: Int {
        switch self {
        case .full: return 3
        case .shoot: return 2
        case .pure: return 1
        }
    }

    func next() -> HudVisibilityMode {
        switch self {
        case .full: return .shoot
        case .shoot: return .pure
        case .pure: return .full
        }
    }
}

enum ActivePanel: String, CaseIterable {
    case none
    case source
    case camera
    case exposure
    case focus
    case guides
    case scopes
}

enum FalseColorMode: String, CaseIterable, Identifiable {
    case off
    case classic
    case elZone

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "OFF"
        case .classic: return "CLASSIC"
        case .elZone: return "EL ZONE"
        }
    }
}

enum PeakingColor: String, CaseIterable, Identifiable {
    case orange
    case white
    case green
    case red

    var id: String { rawValue }

    var label: String {
        rawValue.uppercased()
    }

    var rgb: (UInt8, UInt8, UInt8) {
        switch self {
        case .orange: return (240, 100, 35)
        case .white: return (250, 250, 255)
        case .green: return (40, 209, 124)
        case .red: return (239, 59, 59)
        }
    }
}

enum AspectGuide: String, CaseIterable, Identifiable {
    case off
    case cine239
    case hd169
    case vert916
    case ig45
    case square11

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "OFF"
        case .cine239: return "2.39:1"
        case .hd169: return "16:9"
        case .vert916: return "9:16"
        case .ig45: return "4:5"
        case .square11: return "1:1"
        }
    }

    var ratio: Double? {
        switch self {
        case .off: return nil
        case .cine239: return 2.39
        case .hd169: return 16.0 / 9.0
        case .vert916: return 9.0 / 16.0
        case .ig45: return 4.0 / 5.0
        case .square11: return 1.0
        }
    }
}

enum GridMode: String, CaseIterable, Identifiable {
    case off
    case thirds
    case center
    case diagonals

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: return "OFF"
        case .thirds: return "3×3"
        case .center: return "CROSS"
        case .diagonals: return "DIAG"
        }
    }
}

struct CameraProp: Equatable {
    let code: Int
    let dataType: Int
    let writable: Bool
    let current: Int
    let options: [Int]
    let displayOverride: String?

    init(
        code: Int,
        dataType: Int,
        writable: Bool,
        current: Int,
        options: [Int],
        displayOverride: String? = nil
    ) {
        self.code = code
        self.dataType = dataType
        self.writable = writable
        self.current = current
        self.options = options
        self.displayOverride = displayOverride
    }

    func formatValue() -> String {
        if let displayOverride, !displayOverride.isEmpty { return displayOverride }
        switch code {
        case 0x500F: // ISO
            return "ISO \(current)"
        case 0x5007: // F-number (x100)
            return String(format: "f/%.1f", Double(current) / 100.0)
        case 0x500D: // Exposure time (0.1ms units)
            if current <= 0 { return "—" }
            if current >= 10000 {
                return String(format: "%.1f\"", Double(current) / 10000.0)
            }
            let denom = Int((10000.0 / Double(current)).rounded())
            return "1/\(max(1, denom))"
        case 0x5010: // Exposure bias (milli-EV)
            let ev = Double(current) / 1000.0
            return String(format: "%+.1f EV", ev)
        case 0x5005: // WB
            switch current {
            case 2: return "AUTO"
            case 4: return "DAY"
            case 5: return "FLUOR"
            case 6: return "TUNG"
            case 7: return "FLASH"
            case 0x8010: return "CLOUD"
            case 0x8011: return "SHADE"
            case 0x8012: return "KELVIN"
            default: return "WB \(current)"
            }
        default:
            return "\(current)"
        }
    }
}

struct CameraControlState: Equatable {
    var supported: Bool = false
    var supportsFocusDrive: Bool = false
    var hostPcMode: Bool = true
    var isMovieMode: Bool = false
    var isRecordingMovie: Bool = false
    var recordingSeconds: Int = 0
    var focusBusy: Bool = false
    var iso: CameraProp? = nil
    var aperture: CameraProp? = nil
    var shutter: CameraProp? = nil
    var evBias: CameraProp? = nil
    var whiteBalance: CameraProp? = nil
}

struct ScopeData: Equatable {
    var lumaHist: [Float] = Array(repeating: 0, count: 64)
    var redHist: [Float] = Array(repeating: 0, count: 64)
    var greenHist: [Float] = Array(repeating: 0, count: 64)
    var blueHist: [Float] = Array(repeating: 0, count: 64)
    /// Compact 48x24 normalized luma density grid for fast SwiftUI waveform rendering
    var waveformCols: [[Float]] = Array(repeating: Array(repeating: 0, count: 24), count: 48)
    /// Normalized Cb/Cr points in [-1, 1] sampled from frame for vectorscope
    var vectorPoints: [(Float, Float)] = []
    var centerIre: Float = 50.0
    var centerEv: Float = 0.0

    static func == (lhs: ScopeData, rhs: ScopeData) -> Bool {
        lhs.centerIre == rhs.centerIre &&
            lhs.centerEv == rhs.centerEv &&
            lhs.lumaHist == rhs.lumaHist
    }
}

struct MonitorState {
    var arabicUi: Bool = false
    var sourceMode: SourceMode = .testCard
    var nikonIp: String = "192.168.1.1"
    var canonIp: String = "192.168.1.2"
    var sonyIp: String = "192.168.122.1"

    var isConnected: Bool = false
    var statusText: String = "Ready — choose Wi-Fi camera or Test Card"
    var cameraModel: String = ""
    var cameraFirmware: String = ""
    var inputWidth: Int = 0
    var inputHeight: Int = 0
    var fpsEstimate: Float = 0
    var transportMs: Float = 0

    var camera: CameraControlState = CameraControlState()

    var falseColorMode: FalseColorMode = .off
    var zebraEnabled: Bool = false
    var zebraThreshold: Float = 0.92
    var peakingEnabled: Bool = false
    var peakingColor: PeakingColor = .orange
    var peakingSensitivity: Float = 0.50

    var aspectGuide: AspectGuide = .off
    var gridMode: GridMode = .off
    var dualFormatGuide: Bool = false
    var flipHorizontal: Bool = false

    var showHistogram: Bool = true
    var showWaveform: Bool = false
    var showVectorscope: Bool = false
    var showSpotMeter: Bool = false

    var hudMode: HudVisibilityMode = .full
    var activePanel: ActivePanel = .none
    var touchLocked: Bool = false
    var maxBrightness: Bool = false
    var showCompatSheet: Bool = false
    var lastToast: String? = nil

    var showMenus: Bool { hudMode == .full }
    var showShootingTools: Bool { hudMode != .pure }
    var cleanHudMode: Bool { hudMode != .full }
}
