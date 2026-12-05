//
//  linuxdisplayApp.swift
//  linuxdisplay
//
//  Created by Tinkertanker on 31/10/26.
//

import SwiftUI
import Accessibility
import CoreGraphics
import Foundation
import Combine

var windowMonitor: GlobalWindowMonitor?
var windowManager: WindowManager=WindowManager()
var display: OpaquePointer
guard let display: OpaquePointer = XOpenDisplay(nil) else {
    print("Failed to open X11 display")
    exit(1)
}

private func requestAccessibilityPermission(trustedCallback: @escaping () -> Void) {
    let permissionManager=AccessibilityPermissionManager()
    var permissionSubscription: AnyCancellable? = nil
    permissionSubscription=permissionManager.$isAccessibilityGranted.sink { isTrusted in
        if isTrusted {
            trustedCallback()
            permissionSubscription?.cancel()
        }
    }
}

requestAccessibilityPermission() {
    print("✅ Access already granted. Initializing window monitor...")
    windowMonitor = GlobalWindowMonitor(
        openWindow: { window in
            Task {
                var windowTitle=""
                guard let rawTitleObject = getElementAttribute(element: window, attr: kAXTitleAttribute) else { return }
                windowTitle=(rawTitleObject as? String ?? "")
                
                var size = CGSize.zero
                guard let rawSizeObject = getElementAttribute(element: window, attr: kAXSizeAttribute), CFGetTypeID(rawSizeObject) == AXValueGetTypeID() else { return }
                guard AXValueGetValue(rawSizeObject as! AXValue, .cgSize, &size) else { return }
                
                let recorder:ScreenRecorderViewModel = await ScreenRecorderViewModel(windowTitle: windowTitle)
                await recorder.startCapture()
                guard let X11window=createX11Window(display: display, width: UInt32(size.width) as UInt32, height: UInt32(size.height) as UInt32, title: windowTitle) else { return }
                let gc=getX11GraphicsContext(display: display, window: X11window)
                setupHandlers(display: display, window: X11window, close: {
                    // 1. Grab the window's close button sub-element
                    var closeButtonRef: CFTypeRef?
                    let copyResult = AXUIElementCopyAttributeValue(
                        window,
                        kAXCloseButtonAttribute as CFString,
                        &closeButtonRef
                    )

                    guard copyResult == .success,
                          let closeButton = closeButtonRef as! AXUIElement? else {
                        return
                    }

                    // 2. Simulate clicking the close button
                    AXUIElementPerformAction(
                        closeButton,
                        kAXPressAction as CFString
                    )
                },visibilityChange: { visible in
                    if visible {
                        await recorder.startCapture()
                    } else {
                        await recorder.stopCapture()
                    }
                },focusChanged: { X11window, focused in
                    print(focused)
                    if focused {
                        guard let window = windowManager.getX11Window(key: X11window) else { return }
                        focusWindow(window)
                    } else {
                        unfocusByActivatingDesktop()
                    }
                })
                makeWindowUndecorated(display: display, window: X11window)
                windowManager.put(key: window,value: X11window)
                while windowManager.has(key: window) {
                    if let frame = await recorder.currentFrame {
                        drawCGImageToX11(display: display, window: X11window, gc: gc, cgImage: frame)
                    }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        },closeWindow: { window in
            print("closing \(window)")
            if windowManager.has(key: window) {
                let X11window=windowManager.get(key: window)
                XDestroyWindow(display, X11window)
                XFlush(display)
                windowManager.delete(key: window)
            }
        }
    )
}

RunLoop.main.run()
