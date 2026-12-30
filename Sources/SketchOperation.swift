import SwiftUI
import AppKit

extension Studio {
    // A completed two-point primitive is still the current command. Its
    // successor is only created on the next click, never on confirmation.
    var sketchCommand:String { sketchTool.isEmpty ? repeatSketchTool : sketchTool }
    var editingEntity:Bool {
        sketching && (smartDimension || quick || !sketchCommand.isEmpty || slotSizing)
    }
    var editingSketchOperation:Bool{
        editingEntity || trimming || adjustment.active || floatingBar=="relations" || transformEdit != nil
    }
    var entityTitle:String{
        if smartDimension{return "智能尺寸"}
        switch sketchCommand {
        case "rect","centerRect","corner3","center3","parallelogram":return "矩形"
        case "slot","centerSlot":return "槽口"
        case "line","centerLine","midpointLine":return curves.line.tangent ? "相切圆弧":draft?.net?.edges.isEmpty==false ? "直线属性":"插入直线"
        case "circle","perimeterCircle":return "圆"
        case "":return "编辑草图"
        default:return tool(sketchCommand).title
        }
    }
    func completedPrimitive(){
        if displayOptions.singleCommand {endEntity();return}
        repeatSketchTool=sketchTool
        sketchTool=""
        show("单击继续绘制，或点绿色勾结束当前工具。")
    }
    func confirmOperation(){
        guard editingEntity,!trimming,!adjustment.active,floatingBar != "relations" else{apply();return}
        if sketchAnchor != nil || slotSizing{
            show(slotSizing ? "请先指定槽宽，或按 Esc 取消当前槽口。":(rectangleSecond==nil && curves.perimeterPoint==nil ? "请先指定第二点，或按 Esc 取消当前轮廓。":"请先指定第三点。"))
            return
        }
        if !sketchBlank && !checkSketch(){return}
        endEntity()
    }
    func endEntity(){
        if sketchAnchor != nil || slotSizing{undoSketch(false)}
        if sketchBlank,let i=draft?.contours?.indices.last{activateContour(i)}
        curves.clear();repeatSketchTool="";sketchTool="";sketchAnchor=nil;slotSizing=false
        rectangleSecond=nil;rectangleCursor=nil
        smartDimension=false;quick=false;manager=0
        show("编辑草图 · S 快捷栏 · ⇧S 手势轮盘 · 右键拖动选择工具")
        orbit?.window?.makeFirstResponder(orbit)
    }
    func cancelOperation(){
        if transformEdit != nil{endTransform(cancel:true);return}
        if trimming{finishTrim(cancel:true)}
        else if floatingBar=="relations"{escapeCommand()}
        else if adjustment.active{endAdjustment()}
        else if editingEntity{endEntity()}
        else{cancel()}
    }
}

struct SketchPlaneMessage:View {
    @ObservedObject var s:Studio
    var body:some View {
        VStack(alignment:.leading,spacing:0){
            HStack{
                Spacer()
                Text("编辑草图").fontWeight(.semibold)
                Spacer()
                Button{if let u=Bundle.main.url(forResource:"Guide",withExtension:"txt"){NSWorkspace.shared.open(u)}}label:{
                    DeskGlyph("help","questionmark.circle",15)
                }.buttonStyle(.plain).help("草图帮助")
            }.padding(.horizontal,9).frame(height:30)
            HStack{AcceptCancel(s:s);Spacer()}.padding(.horizontal,7).frame(height:30)
            Divider()
            DisclosureGroup(isExpanded:$expanded){
                Text(s.parts.isEmpty ? "选择一个基准面，在其上绘制草图。":"选择一个基准面或平面，在其上绘制草图。")
                    .lineSpacing(2).padding(5).frame(maxWidth:.infinity,alignment:.leading)
                    .background(Color(nsColor:rgb("FFFFA4")))
            }label:{Text("信息").fontWeight(.semibold)}
            .padding(.horizontal,6).padding(.top,7)
            Spacer()
        }.font(.system(size:12)).background(Color(nsColor:rgb("F6F6F6")))
    }
    @State private var expanded=true
}

struct SketchPlaneTree:View{
    @ObservedObject var s:Studio
    @State private var open=false
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            Button{open.toggle()}label:{
                HStack(spacing:4){
                    Image(systemName:open ? "chevron.down":"chevron.right").font(.system(size:9,weight:.bold))
                    DeskGlyph("part","cube",15)
                    Text(s.basename+" (默认)").lineLimit(1)
                }.frame(height:22)
            }.buttonStyle(.plain).help("展开特征管理器设计树")
            if open{
                ForEach(ReferencePlane.allCases){plane in
                    Button{s.choosePlane(plane)}label:{
                        HStack(spacing:5){DeskGlyph("plane","square",16);Text(plane.title)}
                            .padding(.horizontal,12).frame(height:23)
                    }.buttonStyle(ToolButtonStyle(active:s.orbit?.planeHover==plane))
                    .onHover{inside in s.orbit?.planeHover=inside ? plane:nil;s.orbit?.guides.needsDisplay=true}
                }
            }
        }.font(.system(size:12)).padding(.leading,6).padding(.top,2)
    }
}

extension Studio {
    var sketchToolGroup:[String]{
        switch sketchCommand{
        case "rect","centerRect","corner3","center3","parallelogram":return rectangleTools
        case "slot","centerSlot":return ["slot","centerSlot"]
        case "line","centerLine","midpointLine","arc":return lineCommands+["arc"]
        case "circle","perimeterCircle":return circleCommands
        default:return ["line","rect","centerRect","circle","ellipse","arc","spline"]
        }
    }
}
