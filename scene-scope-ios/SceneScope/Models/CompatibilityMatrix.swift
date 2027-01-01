import Foundation

enum CompatStatus: String {
    case betaIos
    case universal

    func label(ar: Bool) -> String {
        switch self {
        case .betaIos: return ar ? "بيتا iOS (غير مختبر بعد)" : "iOS Beta (Untested)"
        case .universal: return ar ? "يعمل مباشرة" : "Built-in"
        }
    }
}

struct CompatEntry: Identifiable {
    let id = UUID()
    let brand: String
    let models: String
    let transport: String
    let status: CompatStatus
    let noteEn: String
    let noteAr: String
}

/// Honest compatibility list for Scene Scope iOS v1.0.0-beta1 (Wi-Fi ONLY).
/// Android field tests (D7200 / Z6II / C50) validated the protocol logic over Wi-Fi,
/// but this iOS build itself has NOT yet been run on physical iPhone hardware.
enum CompatibilityMatrix {
    static let entries: [CompatEntry] = [
        CompatEntry(
            brand: "Nikon",
            models: "D7200 • Z6II",
            transport: "Wi-Fi PTP/IP 15740",
            status: .betaIos,
            noteEn: "Protocol verified on Android v4.1.x over Wi-Fi. iOS build awaits first physical iPhone + camera test.",
            noteAr: "البروتوكول مختبر على أندرويد عبر الواي فاي. نسخة الآيفون ما زالت بانتظار أول تجربة فعلية."
        ),
        CompatEntry(
            brand: "Nikon",
            models: "Other DSLRs & Z Series",
            transport: "Wi-Fi PTP/IP 15740",
            status: .betaIos,
            noteEn: "Z series uses GetLiveViewImageEx (0x9428) with fallback to 0x9203. Beta invitation!",
            noteAr: "كاميرات Z تستخدم 0x9428 مع الرجوع التلقائي إلى 0x9203. دعوة للتجربة!"
        ),
        CompatEntry(
            brand: "Canon",
            models: "EOS C50",
            transport: "Wi-Fi (CCAPI / PTP/IP)",
            status: .betaIos,
            noteEn: "Protocol verified on Android over Wi-Fi (C50). iOS build awaits physical iPhone test.",
            noteAr: "البروتوكول مختبر على أندرويد عبر الواي فاي (C50). نسخة الآيفون بانتظار التجربة الفعلية."
        ),
        CompatEntry(
            brand: "Canon",
            models: "EOS R / R5 / R6 II / R6 III / R7 / R8 / R50",
            transport: "Wi-Fi CCAPI 8080 first • EOS PTP/IP 15740",
            status: .betaIos,
            noteEn: "Includes v4.1.2 handshake (SetRemoteMode 0→1→5→2, non-fatal 0x2002 when event=0x2001). Beta!",
            noteAr: "يتضمن مصافحة v4.1.2 الآمنة (بدون إغلاق الاتصال لو remote=0x2002 مع event=0x2001). بيتا!"
        ),
        CompatEntry(
            brand: "Sony",
            models: "A7 / A7 II / A6000 / A6300 / A6500 / RX100",
            transport: "Wi-Fi Smart Remote HTTP (192.168.122.1)",
            status: .betaIos,
            noteEn: "Uses Sony Camera Remote JSON-RPC + binary liveview header parser. Beta invitation!",
            noteAr: "يستخدم Sony HTTP JSON-RPC مع محلل البث الثنائي. دعوة للتجربة!"
        ),
        CompatEntry(
            brand: "Test Card",
            models: "Offline Built-in Generator",
            transport: "Local CPU (no camera required)",
            status: .universal,
            noteEn: "Tests scopes, zebra, peaking, false color, EL Zone, guides, and 3-state HUD immediately.",
            noteAr: "لتجربة القياسات والزيبرا والبيكنج وEL Zone والخطوط وزر الإخفاء ثلاثي الحالات فورًا."
        )
    ]
}
