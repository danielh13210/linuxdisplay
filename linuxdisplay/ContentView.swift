import SwiftUI

// 3. The SwiftUI View
struct ContentView: View {
    var windowTitle: String
    @StateObject private var recorder:ScreenRecorderViewModel
    init(windowTitle: String) {
        self.windowTitle = windowTitle
        
        // Under the hood, a @StateObject property wrapper is backed by an '_wrappedValue' object.
        // We use StateObject(wrappedValue:) to initialize it safely using the passed argument.
        self._recorder = StateObject(wrappedValue: ScreenRecorderViewModel(windowTitle: windowTitle))
    }
    
    var body: some View {
        VStack(spacing: 20) {
            if let currentFrame = recorder.currentFrame {
                Image(currentFrame, scale: 1.0, label: Text("Preview"))
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .ignoresSafeArea()
            }
        }
        .frame(width: 300, height: 200)
        // Using task instead of onAppear gracefully handles async initialization safely
        .task {
            await recorder.startCapture()
        }
    }
}

