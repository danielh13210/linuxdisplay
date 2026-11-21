//
//  WindowManager.swift
//  linuxdisplay
//
//  Created by Tinkertanker on 7/11/26.
//

import Foundation
import CoreGraphics
import ApplicationServices

class WindowManager {
    var windows: [AXUIElement: X11Window] = [:]
    
    func has(key: AXUIElement) -> Bool {
        return windows[key] != nil
    }
    
    func put(key: AXUIElement, value: X11Window) {
        windows[key]=value
    }
    
    func get(key: AXUIElement) -> X11Window {
        return windows[key] ?? 0
    }
    
    func delete(key: AXUIElement) {
        if(has(key: key)){
            windows.removeValue(forKey: key)
        }
    }
}
