//
//  NSScreen.swift
//
//  Created by Wojciech Kulik on 18/03/2025.
//  Copyright © 2025 Wojciech Kulik. All rights reserved.
//

import AppKit
import ColorSync

extension NSScreen {
    /// Returns the screen's frame where (x,y) is top-left corner relative
    /// to the main screen's top-left corner.
    var normalizedFrame: CGRect {
        let mainScreen = NSScreen.screens[0]
        return NSRect(
            x: frame.origin.x,
            y: mainScreen.frame.height - frame.origin.y - frame.height,
            width: frame.width,
            height: frame.height
        )
    }

    var normalizedVisibleFrame: CGRect {
        let bounds = normalizedFrame
        return CGRect(
            x: visibleFrame.minX,
            y: bounds.minY + frame.maxY - visibleFrame.maxY,
            width: visibleFrame.width,
            height: visibleFrame.height
        )
    }

    var layoutDisplayID: String? {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue() else {
            return nil
        }
        return CFUUIDCreateString(nil, uuid) as String
    }

    var isExternal: Bool {
        guard let number = deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
            return false
        }
        return CGDisplayIsBuiltin(number.uint32Value) == 0
    }

    static func isConnected(_ display: DisplayName) -> Bool {
        NSScreen.screens.contains { $0.localizedName == display }
    }

    static func screen(_ display: DisplayName?) -> NSScreen? {
        NSScreen.screens.first { $0.localizedName == display }
    }
}
