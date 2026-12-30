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

struct MousePreferences:View {
    @AppStorage("AxisReverseWheel") private var reverse=false
    @AppStorage("AxisCenterZoom") private var centered=false
    @AppStorage("AxisRotationSpeed") private var speed=1.0
    @AppStorage("AxisDisableComponentDrag") private var disableDrag=false
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Text("鼠标").font(.headline)
            Toggle("反转滚轮缩放方向",isOn:$reverse)
            Toggle("绕屏幕中心缩放",isOn:$centered)
            Toggle("通过拖动移动零部件",isOn:Binding(get:{!disableDrag},set:{disableDrag = !$0}))
            HStack{
                Text("旋转速度")
                Slider(value:$speed,in:0.2...3,step:0.1)
                Text(speed,format:.percent.precision(.fractionLength(0))).monospacedDigit().frame(width:46)
                Button("重置"){speed=1}
            }
        }.controlSize(.small)
    }
}
