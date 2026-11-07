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

var windowMonitor: GlobalWindowMonitor?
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

private func requestAccessibilityPermission() {
    // 1. Create the options dictionary telling macOS to actively show the prompt if access is denied
    let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    
    // 2. Check status (this triggers the system dialog automatically if false)
    let isTrusted = AXIsProcessTrustedWithOptions(options)
    
    if isTrusted {
        print("✅ Access already granted. Initializing window monitor...")
        windowMonitor = GlobalWindowMonitor() { window in
            Task {
                var windowTitle=""
                if let rawTitleObject = getElementAttribute(element: window, attr: kAXTitleAttribute) {
                    windowTitle=(rawTitleObject as? String ?? "")
                }

                var size = CGSize.zero
                if let rawSizeObject = getElementAttribute(element: window, attr: kAXSizeAttribute), CFGetTypeID(rawSizeObject) == AXValueGetTypeID() {
                    guard AXValueGetValue(rawSizeObject as! AXValue, .cgSize, &size) else { return }
                }
                
                let recorder:ScreenRecorderViewModel = await ScreenRecorderViewModel(windowTitle: windowTitle)
                await recorder.startCapture()
                guard let window=createX11Window(display: display, width: UInt32(size.width) as UInt32, height: UInt32(size.height) as UInt32, title: windowTitle) else { return }
                let gc=getX11GraphicsContext(display: display, window: window)
                while true {
                    if let frame = await recorder.currentFrame {
                        drawCGImageToX11(display: display, window: window, gc: gc, cgImage: frame)
                    }
                }
            }
        } closeWindow: { windowTitle in
            
        }
    } else {
        print("⚠️ Access denied. macOS has displayed the system settings popup.")
        print("The user must enable the app in System Settings and restart the app.")
    }
}

requestAccessibilityPermission()

RunLoop.main.run()
