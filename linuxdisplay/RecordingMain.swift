import ScreenCaptureKit
import CoreMedia
import VideoToolbox

// 1. Create a State Object to manage the recorder off the main thread
@MainActor
class ScreenRecorderViewModel: NSObject, ObservableObject, SCStreamOutput {
    @Published var currentFrame: CGImage?
    private var windowTitle: String
    
    private var stream: SCStream?
    
    init(windowTitle: String){
        self.windowTitle=windowTitle
    }
    
    func startCapture() async {
        do {
            if(stream==nil) {
                // 1. Fetch all open, shareable windows currently on screen
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                
                // 2. Find the specific window you want to capture
                // Example: Finding the Safari window
                guard let targetWindow = content.windows.first(where: { window in
                    return window.title == windowTitle
                }) else {
                    print("❌ Target window not found.")
                    return
                }
                let filter = SCContentFilter(desktopIndependentWindow: targetWindow)
                
                let config = SCStreamConfiguration()
                config.showsCursor = false
                config.width = Int(targetWindow.frame.width)
                config.height = Int(targetWindow.frame.height)
                config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
                config.queueDepth = 5
                
                stream = SCStream(filter: filter, configuration: config, delegate: nil)
                
                // The frames processing happens on this background queue, keeping UI smooth
                let queue = DispatchQueue(label: "com.swiftui.capture.queue", qos: .userInteractive)
                try stream?.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            }
            try await stream?.startCapture()
            
            
        } catch {
            print("❌ Capture error: \(error.localizedDescription)")
        }
    }
    
    func stopCapture() async {
        try? await stream?.stopCapture()
    }
    
    // 2. Delegate callback (Runs entirely on the background queue)
    nonisolated func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen else { return }
        
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
                
                // 2. Convert the CVPixelBuffer straight to a CGImage using VideoToolbox
                var cgImage: CGImage?
                VTCreateCGImageFromCVPixelBuffer(imageBuffer, options: nil, imageOut: &cgImage)
                
                // 3. Dispatch back to the Main Actor to update the UI frame binding
                if let frame = cgImage {
                    DispatchQueue.main.async {
                        self.currentFrame = frame
                    }
                }
    }
    
    func updateSize(newWidth: Int, newHeight: Int) async {
        let config = SCStreamConfiguration()
        config.showsCursor = false
        config.width = Int(newWidth)
        config.height = Int(newHeight)
        config.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        config.queueDepth = 5
        guard let stream=stream else { return }
        do {
            try await stream.updateConfiguration(config)
        } catch {
            return
        }
    }
}
