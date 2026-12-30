import SwiftUI
import AppKit

/// Positions are counterclockwise in viewport coordinates, starting at the right.
struct SketchGestures:Codable,Equatable {
    static let key="AxisSketchGestures"
    static let counts=[2,3,4,8,12]
    static let commands=["smart","line","rect","circle","centerRect","centerLine","arc","slot","polygon",
                         "ellipse","spline","trim","extend","sketchOffset","sketchFillet","construction",
                         "perimeterCircle","midpointLine","corner3","center3","parallelogram","centerSlot",
                         "addRelation","normal","fit","sketch"]
    static let keys:[UInt16]=[18,19,20,21,23,22,26,28,25,29,27,24]
    static let legends=["1","2","3","4","5","6","7","8","9","0","-","="]
    var enabled=true
    var count=4
    var vertical=false
    var assignments=[Int:[String]]()
    var normalOnly=false
    var angle:CGFloat{count==2 && vertical ? .pi/2:0}
    var step:CGFloat{2 * .pi / CGFloat(count)}
    var radius:CGFloat{count==12 ? 86:count==8 ? 68:51}
    var extent:CGFloat{radius+27}
    var items:[String]{
        if let list=assignments[count],list.count==count,list.allSatisfy(Self.commands.contains){return list}
        switch count {
        case 2:return ["smart","line"]
        case 3:return ["circle","smart","line"]
        case 8:return ["circle","centerRect","smart","arc","line","centerLine","rect","trim"]
        case 12:return ["circle","centerRect","slot","smart","arc","centerLine","line","spline","polygon","rect","trim","sketchFillet"]
        default:return ["circle","smart","line","rect"]
        }
    }
    static var current:Self{
        guard let data=CommandLayout.preferences.data(forKey:key),
              let g=try? JSONDecoder().decode(Self.self,from:data),counts.contains(g.count) else{return Self()}
        return g
    }
    func save(){
        if let data=try? JSONEncoder().encode(self){CommandLayout.preferences.set(data,forKey:Self.key)}
    }
    static func name(_ id:String)->String{
        switch id{
        case "fit":return "整屏显示全图"
        case "normal":return "正视于"
        case "sketch":return "退出草图"
        default:return tool(id).title
        }
    }
    func index(_ dx:CGFloat,_ dy:CGFloat)->Int{
        (Int(((atan2(dy,dx)-angle)/step).rounded())+count)%count
    }
    func position(_ i:Int,around p:CGPoint)->CGPoint{
        let a=angle+CGFloat(i)*step
        return CGPoint(x:p.x+cos(a)*radius,y:p.y+sin(a)*radius)
    }
    func draw(at p:CGPoint,active:Int?,keys:Bool){
        let ids=items
        let outer=radius+20,inner=radius-20
        func disk(_ r:CGFloat)->NSBezierPath{
            NSBezierPath(ovalIn:CGRect(x:p.x-r,y:p.y-r,width:r*2,height:r*2))
        }
        NSGraphicsContext.saveGraphicsState()
        let shadow=NSShadow()
        shadow.shadowBlurRadius=5;shadow.shadowOffset=NSSize(width:0,height:-1)
        shadow.shadowColor=NSColor.black.withAlphaComponent(0.22);shadow.set()
        NSColor.white.withAlphaComponent(0.97).setFill();disk(outer).fill()
        NSGraphicsContext.restoreGraphicsState()
        rgb("9BA8B4").setStroke();disk(outer).stroke()
        for (i,id) in ids.enumerated(){
            let a=(angle+step*(CGFloat(i)-0.5))*180 / .pi,b=a+360/CGFloat(count)
            let segment=NSBezierPath()
            segment.appendArc(withCenter:p,radius:outer,startAngle:a,endAngle:b)
            segment.appendArc(withCenter:p,radius:inner,startAngle:b,endAngle:a,clockwise:true)
            segment.close()
            (i==active ? rgb("CEE6FF"):rgb("F5F6F7")).setFill();segment.fill()
            (i==active ? rgb("5096D7"):rgb("B9C4CE")).setStroke();segment.stroke()
            let c=position(i,around:p)
            let symbol=["normal":"viewfinder","fit":"arrow.up.left.and.arrow.down.right"][id] ?? tool(id).symbol
            let image=CommandImages.lookup(id=="sketch" ? "exitSketch":id,23) ?? NSImage(systemSymbolName:symbol,accessibilityDescription:Self.name(id))
            image?.draw(in:CGRect(x:round(c.x)-11,y:round(c.y)-11,width:22,height:22))
        }
        let title=active.map{Self.name(ids[$0])} ?? (keys ? "草图":"")
        let label=active.map{keys ? "⌥"+Self.legends[$0]:""} ?? (keys ? "Esc":"")
        func text(_ str:String,_ y:CGFloat,_ size:CGFloat,_ ink:String){
            let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:rgb(ink)]
            let s=str as NSString,box=s.size(withAttributes:style)
            s.draw(at:CGPoint(x:round(p.x-box.width/2),y:round(p.y+y-box.height/2)),withAttributes:style)
        }
        let size=min(12,(inner*1.8)/CGFloat(max(1,title.count)))
        text(title,label.isEmpty ? 0:7,size,"202C37")
        if !label.isEmpty{text(label,-9,10,"526A80")}
    }
}

struct SketchGestureSettings:View {
    @Binding var draft:SketchGestures
    @State private var slot=0
    var body:some View{
        VStack(alignment:.leading,spacing:10){
            HStack{
                Toggle("启用草图右键手势",isOn:$draft.enabled)
                Picker("方向数",selection:$draft.count){
                    ForEach(SketchGestures.counts,id:\.self){n in Text(String(n)).tag(n)}
                }.frame(width:118)
                if draft.count==2{Toggle("垂直排列",isOn:$draft.vertical)}
                Spacer()
                Button("恢复默认方向"){draft.assignments[draft.count]=nil;draft.vertical=false}
            }
            HStack(spacing:20){
                GestureSample(settings:draft,focused:min(slot,draft.count-1)).frame(width:228,height:232)
                ScrollView{
                    VStack(spacing:4){
                        ForEach(Array(draft.items.enumerated()),id:\.offset){i,id in
                            HStack{
                                Image(systemName:"arrow.right").rotationEffect(.radians(-draft.angle-draft.step*CGFloat(i))).frame(width:22)
                                Text("⌥"+SketchGestures.legends[i]).monospacedDigit().frame(width:28)
                                CommandIcon(id:id,size:17)
                                Picker("方向 "+String(i+1),selection:Binding(get:{id},set:{value in
                                    var list=draft.items
                                    guard list.indices.contains(i) else{return}
                                    list[i]=value;draft.assignments[draft.count]=list;slot=i
                                })){
                                    ForEach(SketchGestures.commands,id:\.self){key in Text(SketchGestures.name(key)).tag(key)}
                                }.labelsHidden()
                            }.padding(.horizontal,6).frame(height:25)
                                .background(i==slot ? selectionBlue:Color.clear).onHover{if $0{slot=i}}
                        }
                    }
                }.frame(maxWidth:.infinity,maxHeight:230)
            }
            Text("草图中按 ⇧S 点选工具，或按 ⌥ 加对应键。按住右键划过图标执行，圈内松开取消。")
                .foregroundStyle(.secondary)
            Toggle("双击基准面时仅正视，不新建草图",isOn:$draft.normalOnly)
        }.toggleStyle(.checkbox).onChange(of:draft.count){_,_ in slot=0}
    }
    private struct GestureSample:NSViewRepresentable{
        let settings:SketchGestures
        let focused:Int
        final class Sample:NSView{
            var settings=SketchGestures()
            var focused=0
            override func draw(_ dirtyRect:NSRect){
                settings.draw(at:CGPoint(x:bounds.midX,y:bounds.midY),active:focused,keys:true)
            }
        }
        func makeNSView(context:Context)->Sample{Sample()}
        func updateNSView(_ view:Sample,context:Context){
            view.settings=settings;view.focused=focused;view.needsDisplay=true
        }
    }
}
