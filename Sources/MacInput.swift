import AppKit
import SwiftUI

extension NSEvent.ModifierFlags {
    var cadModifier:Bool{!intersection([.control,.command]).isEmpty}

    // Normalize Command only inside the CAD event router. Keep system
    // shortcuts, text editing and Control-click event types untouched.
    var cadKeys:Self{
        var keys=intersection([.control,.command,.shift,.option])
        if keys.contains(.command) && !keys.contains(.control){
            keys.remove(.command);keys.insert(.control)
        }
        return keys
    }
}
