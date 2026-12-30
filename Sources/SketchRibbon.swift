import SwiftUI

/// The part workspace keeps the frequently used sketch entities in four
/// three-row flyouts. A user's explicit button order still takes precedence.
struct SketchRibbon:View {
    @ObservedObject var s:Studio
    let size:CGFloat
    let available:CGFloat
    @State private var recent=[String:String]()
    private let columns=[
        [lineCommands,rectangleTools,["slot","centerSlot"]],
        [circleCommands,["arc"],["polygon"]],
        [["spline"],["ellipse"],["sketchFillet"]],
        [["construction","addRelation"],["sketchText"],["sketchPoint"]]
    ]
    private var pacing:CGFloat{min(size,max(0,(available-905)/115))}
    private var row:CGFloat{22+3*pacing}
    private var ready:Bool{s.sketching && !s.sketchBlank && s.transformEdit==nil}
    private var canConvert:Bool{s.info["basis"] != nil && (!s.sketching || s.sketchBlank)}
    private var compact:Bool{available<990}
    private func enabled(_ id:String)->Bool{
        switch id{
        case "sketchFillet","trim","extend","moveSketch","copySketch","rotateSketch","scaleSketch",
             "mirrorSketch","linearSketch","polarSketch","repairSketch","relations","addRelation",
             "sketchOffset","solve":return ready
        case "convert","convertAll":return canConvert
        case "surfaceSketchOffset":return ready || canConvert
        case "sketchText","sketchPoint","construction","shadedSketch":return s.sketching
        case "smart":return s.sketching || !s.parts.isEmpty
        default:return true
        }
    }
    private func options(_ choices:[String],key:String,vertical:Bool)->some View{
        Menu{
            ForEach(choices,id:\.self){id in
                Button(tool(id).title){
                    if !vertical{recent[key]=id}
                    s.trigger(id)
                }.disabled(!enabled(id))
            }
        }label:{
            Image(systemName:"arrowtriangle.down.fill").resizable().scaledToFit().frame(width:5,height:4)
                .foregroundStyle(ink).frame(width:vertical ? 21:8,height:vertical ? 8:row)
        }.menuIndicator(.hidden).menuStyle(.borderlessButton).controlSize(.mini).tint(ink).fixedSize()
            .accessibilityLabel(tool(key).title+"选项").help(tool(key).title+"选项")
    }
    private func flyout(_ choices:[String])->some View{
        let key=choices[0]
        let id=choices.contains(s.sketchCommand) ? s.sketchCommand:recent[key] ?? key
        return HStack(spacing:0){
            Button{if id=="sketchPoint"{s.startPins()}else{s.trigger(id)}}label:{
                CommandIcon(id:id=="construction" ? "lineCenter":id,size:17+3*pacing).frame(width:row,height:row)
            }.buttonStyle(ToolButtonStyle(active:s.sketchCommand==id))
                .disabled(!enabled(id)).help(tool(id).title).accessibilityLabel(tool(id).title).flowTarget("tool."+id)
            if key=="sketchPoint"{
                Menu{
                    Button("点"){s.startPins()}
                    Button("输入坐标…"){s.trigger("sketchPoint")}
                }label:{Image(systemName:"arrowtriangle.down.fill").resizable().frame(width:5,height:4)}
                .menuIndicator(.hidden).menuStyle(.borderlessButton).controlSize(.mini)
                .tint(ink).fixedSize().frame(width:9,height:row).disabled(!s.sketching)
            }else if choices.count>1{options(choices,key:key,vertical:false)}
            else{Color.clear.frame(width:9,height:row)}
        }
    }
    private func button(_ id:String,_ label:String,width:CGFloat=35,active:Bool=false,menu:[String]=[])->some View{
        VStack(spacing:0){
            Button{
                if id=="smart" && !s.sketching {s.trigger("dim")}else{s.trigger(id)}
            }label:{
                VStack(spacing:2){
                    CommandIcon(id:id=="sketch" && s.sketching ? "exitSketch":id,size:19+4*pacing)
                    Text(label).multilineTextAlignment(.center).lineLimit(3)
                        .minimumScaleFactor(0.87).fixedSize(horizontal:false,vertical:true)
                    Spacer(minLength:0)
                }.padding(.top,2).frame(width:width+5*pacing,height:3*row-(menu.isEmpty ? 0:9))
            }.buttonStyle(ToolButtonStyle(active:active)).disabled(!enabled(id))
                .accessibilityLabel(label.replacingOccurrences(of:"\n",with:"")).help(tool(id).title).flowTarget("tool."+id)
            if !menu.isEmpty{options(menu,key:id,vertical:true).frame(height:9)}
        }
    }
    private func stackItem(_ id:String,options choices:[String]=[])->some View{
        HStack(spacing:1){
            Button{s.trigger(id)}label:{
                HStack(spacing:4){
                    CommandIcon(id:id,size:17+pacing*3)
                    Text(tool(id).title).lineLimit(1).minimumScaleFactor(0.89)
                    Spacer(minLength:0)
                }.frame(width:compact ? 101:111+size*3,height:row)
            }.buttonStyle(ToolButtonStyle(active:s.transformEdit?.kind.rawValue==id)).disabled(!enabled(id))
                .help(tool(id).title)
            if !choices.isEmpty{options(choices,key:id,vertical:false)}
        }
    }
    var body:some View{
        HStack(spacing:1){
            button("sketch",s.sketching ? "退出\n草图":"草图\n绘制",width:32,active:s.choosingPlane,menu:["sketch","pad","cut","revolve"])
            button("smart","智能\n尺寸",width:32,active:s.smartDimension,menu:["smart","dim"])
            Divider()
            ForEach(columns.indices,id:\.self){i in
                VStack(spacing:0){ForEach(columns[i],id:\.self){group in flyout(group)}}
            }
            button("trim","剪裁\n实体",width:37,active:s.trimming,menu:["trim","extend"])
            button("convert","转换实体\n引用",width:52,menu:["convert","convertAll"])
            button("sketchOffset","等距\n实体",active:s.adjustment.command=="sketchOffset")
            button("surfaceSketchOffset","曲面上\n偏移",width:41)
            VStack(alignment:.leading,spacing:0){
                stackItem("mirrorSketch")
                stackItem("linearSketch",options:["linearSketch","polarSketch"])
                stackItem("moveSketch",options:["moveSketch","copySketch","rotateSketch","scaleSketch"])
            }
            Divider()
            button("relations","显示/删除\n几何关系",width:61,active:s.floatingBar=="relations",menu:["relations","addRelation","autoRelations","solve"])
            button("repairSketch","修复\n草图",width:33)
            button("snap","快速\n捕捉",width:33,active:s.snap,menu:["snap","autoRelations"])
            button("rapidSketch","快速\n草图",width:33,active:s.rapidSketch)
            button("instant2D","Instant2D",width:59,active:s.instant2D)
            button("shadedSketch","上色草图\n轮廓",width:51,active:s.shadeProfiles && s.sketching)
            Spacer(minLength:0)
        }.padding(.horizontal,5).font(.system(size:compact ? 11.5:12))
    }
}
