import SwiftUI

struct NativeManagerTabs:View {
    @ObservedObject var model:NativeDocument
    private func pane(_ index:Int,_ glyph:String,_ fallback:String,_ name:String)->some View{
        Button{model.pane=index}label:{
            DeskGlyph(glyph,fallback,18).frame(width:31,height:24)
                .background(model.pane==index ? Color.white:Color(nsColor:rgb("E5E5E5"))).border(lineColor)
        }.buttonStyle(.plain).help(name).accessibilityLabel(name)
    }
    var body:some View{
        HStack(spacing:0){
            if model.kind == .assembly {
                pane(0,"tree","list.bullet.indent","装配树").disabled(model.driveEdited)
                pane(1,"mate","link","配合")
            }else{
                pane(1,"tree","list.bullet.indent","特征")
                pane(0,"bodyFolder","cube","零件").disabled(model.driveEdited)
            }
            pane(3,"smart","ruler","原生尺寸").disabled(!model.changes.isEmpty || model.driveEdited)
            pane(2,"properties","list.bullet.rectangle","属性").disabled(model.hasNativeEdits)
            Spacer()
            Button{model.owner?.treeVisible=false}label:{
                Image(systemName:"chevron.left").frame(width:20,height:22)
            }.buttonStyle(.plain).help("隐藏设计树  F9")
        }.disabled(!model.treeInputs.isEmpty || model.busy).background(barColor)
    }
}

struct NativeVisibility:View{
    @ObservedObject var model:NativeDocument
    var body:some View{
        Button("临时显示基准面    Q"){
            model.owner?.peekPlanes.toggle();model.mouseView?.guides.needsDisplay=true
        }
        if model.kind == .assembly{
            Toggle("包括隐藏零部件",isOn:$model.showHidden)
            if model.isolated != nil{
                Button("退出隔离"){model.isolated=nil;model.treeInstance=nil}
                    .disabled(!model.treeInputs.isEmpty || model.editor != nil)
            }
        }
        if let display=model.display,display.image != nil,!display.nodes.isEmpty{
            Toggle("显示文件内嵌预览",isOn:$model.original)
        }
        Button("还原视角和可见零件"){
            if model.treeInputs.isEmpty && model.editor==nil{model.treeInstance=nil;model.isolated=nil}
            model.original=false;model.showHidden=false;model.saved=true
            model.mouseView?.standardView(0)
        }
    }
}
