import SwiftUI

/// The stock Sketch tab uses three rows of icon flyouts. Explicitly
/// customized layouts still go through the configurable CommandManager.
struct SketchRibbon:View {
    @ObservedObject var s:Studio
    let size:CGFloat
    let available:CGFloat
    private let columns = [
        [["line","construction"],["rect","centerRect"],["slot","centerSlot"]],
        [["circle","ellipse"],["arc"],["polygon"]],
        [["spline"],["ellipse"],["construction"]]
    ]
    @State private var recent=[String:String]()
    private func flyout(_ choices:[String])->some View{
        let key=choices[0]
        let id=s.sketchCommand==key ? key:recent[key] ?? key
        return HStack(spacing:0){
            Button{s.trigger(id)}label:{
                CommandIcon(id:id,size:17+size*3).frame(width:23+size*3,height:22+size*3)
            }.buttonStyle(ToolButtonStyle(active:s.sketchCommand==id)).help(tool(id).title).accessibilityLabel(tool(id).title)
            if choices.count>1{
                Menu{
                    ForEach(choices,id:\.self){choice in
                        Button(tool(choice).title){recent[key]=choice;s.trigger(choice)}
                    }
                }label:{Image(systemName:"arrowtriangle.down.fill").font(.system(size:6)).foregroundStyle(ink).frame(width:10,height:20)}
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help(tool(key).title+"选项")
            }else{Color.clear.frame(width:11,height:1)}
        }
    }
    private func large(_ id:String,_ label:String,_ active:Bool=false,_ enabled:Bool=true)->some View{
        Button{s.trigger(id)}label:{
            VStack(spacing:3){
                CommandIcon(id:id=="sketch" && s.sketching ? "exitSketch":id,size:22+size*5)
                Text(label).multilineTextAlignment(.center).lineLimit(2).frame(height:31,alignment:.top)
            }.frame(width:58+size*4,height:66+9*size)
        }.buttonStyle(ToolButtonStyle(active:active)).disabled(!enabled)
            .accessibilityLabel(label.replacingOccurrences(of:"\n",with:"")).help(label.replacingOccurrences(of:"\n",with:""))
    }
    var body:some View{
        let ready=s.sketching && !s.sketchBlank
        let wide=available>=1000+size*65
        HStack(spacing:3){
            large("sketch",s.sketching ? "退出草图":"草图绘制",s.choosingPlane)
            large("smart","智能尺寸",s.smartDimension,s.sketching)
            Divider().padding(.vertical,3)
            ForEach(columns.indices,id:\.self){i in
                VStack(spacing:0){
                    ForEach(columns[i],id:\.self){group in flyout(group)}
                }
            }
            Divider().padding(.vertical,3)
            large("trim","剪裁实体",s.trimming,ready)
            large("convert","转换实体\n引用",false,s.sketching || s.focus != nil)
            large("sketchOffset","等距实体",s.adjustment.command=="sketchOffset",ready)
            VStack(alignment:.leading,spacing:0){
                ForEach(["extend","sketchFillet","convertAll"],id:\.self){id in
                    Button{s.trigger(id)}label:{
                        HStack(spacing:3){CommandIcon(id:id,size:17+size*3);Text(tool(id).title).lineLimit(1);Spacer(minLength:0)}
                            .frame(width:99+size*3,height:22+size*3)
                    }.buttonStyle(ToolButtonStyle()).disabled(!ready && id != "convertAll")
                }
            }
            Divider().padding(.vertical,3)
            large("relations","显示/删除\n几何关系",s.floatingBar=="relations",ready)
            large("addRelation","添加几何\n关系",false,ready)
            if wide{large("solve","求解草图",false,ready)}
            Divider().padding(.vertical,3)
            VStack(alignment:.leading,spacing:0){
                ForEach(["snap","autoRelations","shaded"],id:\.self){id in
                    let label=id=="shaded" ? "上色草图轮廓":tool(id).title
                    let on=id=="shaded" ? s.shadeProfiles:id=="snap" ? s.snap:s.curves.automatic
                    Button{if id=="shaded"{s.shadeProfiles.toggle()}else{s.trigger(id)}}label:{
                        HStack(spacing:3){CommandIcon(id:id,size:17+size*3);Text(label).lineLimit(1);Spacer(minLength:0)}
                            .frame(width:103+size*3,height:22+size*3)
                    }.buttonStyle(ToolButtonStyle(active:on)).accessibilityLabel(label)
                }
            }
            if wide{
                Divider().padding(.vertical,3)
                large("pad","拉伸\n凸台/基体")
                large("cut","拉伸切除")
            }else{
                Menu{
                    ForEach(["pad","cut","solve"],id:\.self){id in Button(tool(id).title){s.trigger(id)}}
                }label:{Image(systemName:"chevron.right.2").frame(width:20)}
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("更多命令")
            }
            Spacer(minLength:0)
        }.padding(.horizontal,6).font(.system(size:12))
    }
}
