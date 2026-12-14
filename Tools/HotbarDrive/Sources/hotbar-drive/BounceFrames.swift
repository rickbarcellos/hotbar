import AppKit
import CoreMedia
import ScreenCaptureKit
import Synchronization

nonisolated final class BounceFrames: NSObject, SCStreamOutput, @unchecked Sendable {
    struct Frame: Sendable {
        let at: UInt64
        let width: Int
        let height: Int
        let stride: Int
        let bgra: Data

        var image: CGImage? {
            guard let provider = CGDataProvider(data: bgra as CFData) else { return nil }
            let format = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
            return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                           space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: format),
                           provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        }
    }

    private let capture: SCStream
    private let frames = Mutex<[Frame]>([])
    private let clockOffset: UInt64

    private init(display: SCDisplay, area: CGRect) {
        let absolute = mach_absolute_time()
        clockOffset = mach_continuous_time() - absolute
        let config = SCStreamConfiguration()
        let origin = CGDisplayBounds(display.displayID).origin
        config.sourceRect = area.offsetBy(dx: -origin.x, dy: -origin.y)
        config.width = Int(area.width)
        config.height = Int(area.height)
        config.showsCursor = false
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        capture = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: nil)
        super.init()
    }

    @MainActor static func start(in area: CGRect) throws -> BounceFrames? {
        guard Shots.allowed else { return nil }
        let ready = Box<BounceFrames>()
        SCShareableContent.getExcludingDesktopWindows(false, onScreenWindowsOnly: true) { @Sendable content, _ in
            if let display = content?.displays.first(where: { CGDisplayBounds($0.displayID).contains(area) }) {
                ready.set(BounceFrames(display: display, area: area))
            }
        }
        guard try waitUntil(5, { ready.value != nil }), let output = ready.value else {
            throw DriveError.setup("No capturable display contains the bounce region")
        }
        try output.capture.addStreamOutput(output, type: .screen, sampleHandlerQueue: DispatchQueue(label: "hotbar.bounce.frames"))
        let started = Box<Bool>()
        output.capture.startCapture { @Sendable error in started.set(error == nil) }
        do {
            guard try waitUntil(5, { started.value != nil }), started.value == true else {
                throw DriveError.setup("Screen capture did not start before the click")
            }
        } catch {
            output.stop()
            throw error
        }
        return output
    }

    func stop() {
        capture.stopCapture { _ in }
        try? capture.removeStreamOutput(self, type: .screen)
    }

    func samples() -> [Frame] { frames.withLock { $0 } }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, let buffer = CMSampleBufferGetImageBuffer(sample),
              let info = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let displayTime = info.first?[.displayTime] as? UInt64, displayTime > 0,
              let status = info.first?[.status] as? Int, status == SCFrameStatus.complete.rawValue,
              CVPixelBufferLockBaseAddress(buffer, .readOnly) == kCVReturnSuccess else { return }
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return }
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let at = (displayTime + clockOffset) * UInt64(timebase.numer) / UInt64(timebase.denom)
        let stride = CVPixelBufferGetBytesPerRow(buffer), height = CVPixelBufferGetHeight(buffer)
        let shot = Frame(at: at, width: CVPixelBufferGetWidth(buffer), height: height, stride: stride,
                         bgra: Data(bytes: base, count: stride * height))
        frames.withLock { $0.append(shot) }
    }
}
