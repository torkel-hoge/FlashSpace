//
//  AXUIElement+Actions.swift
//
//  Created by Wojciech Kulik on 16/02/2025.
//  Copyright © 2025 Wojciech Kulik. All rights reserved.
//

import AppKit

extension AXUIElement {
    /// Position is in window coordinates where (0,0) is top-left corner
    /// and it is relative to the main screen.
    @discardableResult
    func setPosition(_ position: CGPoint) -> Bool {
        var position = position
        guard let value = AXValueCreate(.cgPoint, &position) else { return false }
        return AXUIElementSetAttributeValue(self, NSAccessibility.Attribute.position as CFString, value) == .success
    }

    @discardableResult
    func restoreFrame(_ target: CGRect, in bounds: CGRect) -> Bool {
        guard let original = frame else { return false }
        let tolerance = bounds.insetBy(dx: -1, dy: -1)
        if original == target { return true }

        let wantsResize = original.size != target.size
        if wantsResize {
            var settable: DarwinBoolean = false
            let attribute = NSAccessibility.Attribute.size as CFString
            guard AXUIElementIsAttributeSettable(self, attribute, &settable) == .success,
                  settable.boolValue else { return false }
        }

        // Bring the window to the destination before asking the app to size it for that display.
        setPosition(target.origin)
        let resized = !wantsResize || setSize(target.size)
        if frame?.origin != target.origin {
            setPosition(target.origin)
        }
        if resized, let result = frame, tolerance.contains(result) { return true }

        if let result = frame, result.size != original.size {
            _ = setSize(original.size)
        }
        if frame?.origin != original.origin {
            setPosition(original.origin)
        }
        return false
    }

    private func setSize(_ size: CGSize) -> Bool {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return false }
        return AXUIElementSetAttributeValue(self, NSAccessibility.Attribute.size as CFString, value) == .success
    }

    func focus() {
        AXUIElementPerformAction(self, NSAccessibility.Action.raise as CFString)
    }

    func minimize(_ minimized: Bool) {
        setAttribute(.minimized, value: minimized)
    }
}
