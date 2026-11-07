//
//  AccessibilityPermissionManager.swift
//  linuxdisplay
//
//  Created by Tinkertanker on 7/11/26.
//

import Foundation
import ApplicationServices
import Combine

class AccessibilityPermissionManager: ObservableObject {
    @Published var isAccessibilityGranted: Bool
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isAccessibilityGranted = AXIsProcessTrustedWithOptions(options)
        // DistributedNotificationCenter lives in Foundation, not Cocoa
        DistributedNotificationCenter.default()
            .publisher(for: Notification.Name("com.apple.accessibility.api"))
            .delay(for: .milliseconds(150), scheduler: RunLoop.main)
            .map { _ in AXIsProcessTrustedWithOptions(options) }
            .removeDuplicates()
            .assign(to: \.isAccessibilityGranted, on: self)
            .store(in: &cancellables)
    }
}

