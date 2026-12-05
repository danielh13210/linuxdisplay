import AppKit
import ApplicationServices

class GlobalWindowMonitor {
    private var observers: [pid_t: AXObserver] = [:]
    private var element_close_observers: [AXUIElement: AXObserver] = [:]
    private var openWindow: (AXUIElement)->Void
    private var closeWindow: (AXUIElement)->Void
    
    init(openWindow: @escaping (AXUIElement)->Void, closeWindow: @escaping (AXUIElement)->Void) {
        self.openWindow=openWindow
        self.closeWindow=closeWindow
        
        // 1. Observe already running applications
        let runningApps = NSWorkspace.shared.runningApplications
        for app in runningApps {
            if app.activationPolicy == .regular { // Only UI apps
                observeApp(pid: app.processIdentifier)
            }
        }
        
        // 2. Watch for new applications launching in the future
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(appDidLaunch(_:)),
            name: NSWorkspace.didLaunchApplicationNotification,
            object: nil
        )
    }
    
    @objc private func appDidLaunch(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        guard app.activationPolicy == .regular else { return }
        observeApp(pid: app.processIdentifier)
    }
    
    func observeApp(pid: pid_t) {
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        var observer: AXObserver?
        
        // 1. Check observer creation status
        let createResult = AXObserverCreate(pid, { (observer, element, notification, refcon) in
            guard let pointer = refcon else { return }
            let monitorInstance = Unmanaged<GlobalWindowMonitor>.fromOpaque(pointer).takeUnretainedValue()
            var pid: pid_t = 0
            AXUIElementGetPid(element, &pid)
            monitorInstance.handleWindowCreation(element: element, pid: pid)
        } as @convention(c) (AXObserver, AXUIElement, CFString, UnsafeMutableRawPointer?) -> Void, &observer)
        
        guard createResult == .success, let obs = observer else {
            print("❌ Failed to create AXObserver for PID \(pid): Error \(createResult.rawValue)")
            return
        }
        
        let appElement = AXUIElementCreateApplication(pid)
        
        // 2. Check notification registration status
        let addResult = AXObserverAddNotification(obs, appElement, kAXWindowCreatedNotification as CFString, selfPointer)
        guard addResult == .success else {
            // Common culprit: kAXErrorNotificationUnsupported (1003) means the app rejects accessibility hooks
            print("❌ Failed to add notification for PID \(pid): Error \(addResult.rawValue)")
            return
        }
        
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observers[pid] = obs
        print("✅ Successfully observing windows for PID: \(pid)")
    }

    
    func handleWindowCreation(element: AXUIElement, pid: pid_t){
        openWindow(element)
        let selfPointer = Unmanaged.passUnretained(self).toOpaque()
        var observer: AXObserver?
        let createResult = AXObserverCreate(pid, { (observer, element, notification, refcon) in
            guard let pointer = refcon else { return }
            let monitorInstance = Unmanaged<GlobalWindowMonitor>.fromOpaque(pointer).takeUnretainedValue()
            monitorInstance.closeWindow(element)
        } as @convention(c) (AXObserver, AXUIElement, CFString, UnsafeMutableRawPointer?) -> Void, &observer)
        
        guard createResult == .success, let obs = observer else {
            print("❌ Failed to create AXObserver for closing of window ",element)
            return
        }
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        print("Subscribing destroyed on element:", element, "role:", role ?? "nil")
        let success=AXObserverAddNotification(obs, element, kAXUIElementDestroyedNotification as CFString, selfPointer)
        guard success == .success else {
            print("Failed to watch window close: error \(success.rawValue)")
            return
        }
        element_close_observers[element] = obs
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
    }
}

@discardableResult
func focusWindow(_ window: AXUIElement) -> Bool {
    // 1. Get the PID of the application owning this window
    var pid: pid_t = 0
    guard AXUIElementGetPid(window, &pid) == .success,
          let app = NSRunningApplication(processIdentifier: pid) else {
        return false
    }

    // 2. If the window is minimized to the Dock, unminimize it first
    var minimizedRef: CFTypeRef?
    if AXUIElementCopyAttributeValue(window, kAXMinimizedAttribute as CFString, &minimizedRef) == .success,
       let isMinimized = minimizedRef as? Bool, isMinimized {
        AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
    }

    // 3. Mark the window as main/focused within its application
    AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
    AXUIElementSetAttributeValue(window, kAXFocusedAttribute as CFString, kCFBooleanTrue)

    // 4. Raise the specific window to the top of the app's window stack
    let raiseResult = AXUIElementPerformAction(window, kAXRaiseAction as CFString)

    // 5. Bring the owning application itself to the foreground
    // (In macOS 14+, activate() brings the app frontmost without options)
    let config=NSWorkspace.OpenConfiguration()
    config.activates=true
    config.createsNewApplicationInstance=false
    guard let bundleURL=app.bundleURL else { return false }
    NSWorkspace.shared.openApplication(at: bundleURL, configuration: config)

    return raiseResult == .success
}

func getElementPosition(_ element: AXUIElement) -> CGPoint? {
    var rawPos: CFTypeRef?
    let result = AXUIElementCopyAttributeValue(
        element,
        kAXPositionAttribute as CFString,
        &rawPos
    )
    
    guard result == .success,
          let valueRef = rawPos,
          CFGetTypeID(valueRef) == AXValueGetTypeID() else {
        return nil
    }
    
    var point = CGPoint.zero
    guard AXValueGetValue(valueRef as! AXValue, .cgPoint, &point) else {
        return nil
    }
    
    return point
}

func unfocusByActivatingDesktop() -> Bool {
    // due to macOS restrictions, this is not currently possible.
    // Return failure as it always fails
    return false
}



func getElementAttribute(element: AXUIElement, attr: String) -> AnyObject?{
    var attributeValue: AnyObject?
    AXUIElementCopyAttributeValue(
        element,
        attr as CFString,
        &attributeValue
    )
    return attributeValue
}

@discardableResult
func moveWindow(_ window: AXUIElement, to point: CGPoint) -> Bool {
    var mutablePoint = point
    guard let positionValue = AXValueCreate(.cgPoint, &mutablePoint) else {
        return false
    }
    
    let result = AXUIElementSetAttributeValue(
        window,
        kAXPositionAttribute as CFString,
        positionValue
    )
    
    return result == .success
}

@discardableResult
func resizeWindow(_ window: AXUIElement, to size: CGSize) -> Bool {
    var mutableSize = size
    guard let sizeValue = AXValueCreate(.cgSize, &mutableSize) else {
        return false
    }
    
    let result = AXUIElementSetAttributeValue(
        window,
        kAXSizeAttribute as CFString,
        sizeValue
    )
    
    return result == .success
}

