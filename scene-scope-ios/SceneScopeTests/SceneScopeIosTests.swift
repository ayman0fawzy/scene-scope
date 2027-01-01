import XCTest
@testable import SceneScope

final class SceneScopeIosTests: XCTestCase {
    func testHudCycleThreeStates() {
        XCTAssertEqual(HudVisibilityMode.full.next(), .shoot)
        XCTAssertEqual(HudVisibilityMode.shoot.next(), .pure)
        XCTAssertEqual(HudVisibilityMode.pure.next(), .full)
    }

    func testHudVisibilityFlags() {
        let full = MonitorState(hudMode: .full)
        XCTAssertTrue(full.showMenus)
        XCTAssertTrue(full.showShootingTools)
        XCTAssertFalse(full.cleanHudMode)

        let shoot = MonitorState(hudMode: .shoot)
        XCTAssertFalse(shoot.showMenus)
        XCTAssertTrue(shoot.showShootingTools)
        XCTAssertTrue(shoot.cleanHudMode)

        let pure = MonitorState(hudMode: .pure)
        XCTAssertFalse(pure.showMenus)
        XCTAssertFalse(pure.showShootingTools)
        XCTAssertTrue(pure.cleanHudMode)
    }

    func testCanonV412HandshakeRule() {
        XCTAssertFalse(CanonWifiSource.shouldRejectHandshake(openOk: true, eventCode: 0x2001))
        XCTAssertFalse(CanonWifiSource.shouldRejectHandshake(openOk: false, eventCode: 0x2001))
        XCTAssertFalse(CanonWifiSource.shouldRejectHandshake(openOk: true, eventCode: 0x2002))
        XCTAssertTrue(CanonWifiSource.shouldRejectHandshake(openOk: false, eventCode: 0x2002))
        XCTAssertEqual(CanonWifiSource.remoteModeSequence, [0, 1, 5, 2])
        XCTAssertEqual(CanonWifiSource.evfOutputOrder, [3, 2])
    }

    func testCanonWaitingFramesDiagnosticMessage() {
        XCTAssertEqual(
            CanonWifiSource.waitingFramesMessage(vfCode: 0xA102, vfBytes: 0, evfCode: 0x2001, remoteCode: 0x2002),
            "waiting frames (vf 0xa102, 0B, evf 0x2001, remote 0x2002)"
        )
    }

    func testPtpDeviceInfoParserAndDetectors() {
        func ptpString(_ s: String) -> Data {
            var d = Data()
            let units = Array((s + "\0").utf16)
            d.append(UInt8(units.count))
            for u in units { d.appendLE(u) }
            return d
        }
        var raw = Data()
        raw.appendLE(UInt16(100)) // standardVersion
        raw.appendLE(UInt32(6))   // vendorExtensionId
        raw.appendLE(UInt16(100)) // vendorExtensionVersion
        raw.append(ptpString("vendor"))
        raw.appendLE(UInt16(0))   // functionalMode
        raw.appendLE(UInt32(1))   // ops count
        raw.appendLE(UInt16(0x9428))
        raw.appendLE(UInt32(0))   // events
        raw.appendLE(UInt32(0))   // props
        raw.appendLE(UInt32(0))   // captureFormats
        raw.appendLE(UInt32(0))   // imageFormats
        raw.append(ptpString("Nikon Corporation"))
        raw.append(ptpString("Z6II"))
        raw.append(ptpString("1.60"))
        raw.append(ptpString("12345"))

        let info = PtpDeviceInfo.parse(raw)
        XCTAssertNotNil(info)
        XCTAssertEqual(info?.model, "Z6II")
        XCTAssertEqual(info?.deviceVersion, "1.60")
        XCTAssertTrue(info?.operationsSupported.contains(0x9428) ?? false)
        XCTAssertTrue(PtpDeviceInfo.isNikonZModel("Z6II"))
        XCTAssertFalse(PtpDeviceInfo.isNikonZModel("D7200"))
        XCTAssertTrue(PtpDeviceInfo.isCanonCinemaModel("EOS C50"))
        XCTAssertFalse(PtpDeviceInfo.isCanonCinemaModel("EOS R6 Mark III"))
    }

    func testJpegSoiFastPath() {
        var gen1 = Data(repeating: 0, count: 520)
        gen1[512] = 0xFF
        gen1[513] = 0xD8
        XCTAssertEqual(JpegHelpers.findJpegStart(in: gen1), 512)

        var gen3 = Data(repeating: 0, count: 1030)
        gen3[1024] = 0xFF
        gen3[1025] = 0xD8
        XCTAssertEqual(JpegHelpers.findJpegStart(in: gen3), 1024)
    }

    func testMiddleGrayEvIsNearZero() {
        let ev = ScopeAnalyzer.rec709Ev(luma: 0.461)
        XCTAssertLessThan(abs(ev), 0.06)
    }

    func testStableGuidIsDeterministic() {
        let g1 = PtpIpClient.stableGuid(for: "SceneScope")
        let g2 = PtpIpClient.stableGuid(for: "SceneScope")
        XCTAssertEqual(g1.count, 16)
        XCTAssertEqual(g1, g2)
    }
}
