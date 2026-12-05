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
    var reverse_windows: [X11Window: AXUIElement] = [:]
    
    func has(key: AXUIElement) -> Bool {
        return windows[key] != nil
    }
    
    func hasX11Window(key: X11Window) -> Bool {
        return reverse_windows[key] != nil
    }
    
    func put(key: AXUIElement, value: X11Window) {
        windows[key]=value
        reverse_windows[value]=key
    }
    
    func get(key: AXUIElement) -> X11Window {
        return windows[key] ?? 0
    }
    
    func getX11Window(key: X11Window) -> AXUIElement? {
        return reverse_windows[key]
    }
    
    func delete(key: AXUIElement) {
        if(has(key: key)){
            let X11window=get(key: key)
            windows.removeValue(forKey: key)
            reverse_windows.removeValue(forKey: X11window)
        }
    }
}
