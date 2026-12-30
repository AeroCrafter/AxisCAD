import SwiftUI

struct TrimPanel:View {
    @ObservedObject var s:Studio
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{Image(systemName:"scissors");Text(s.curves.trim.mode == .extend ? "延伸实体":"剪裁实体").bold();Spacer();AcceptCancel(s:s)}
                .padding(9).background(barColor)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    Caption("选项")
                    Picker("剪裁方式",selection:Binding(get:{s.curves.trim.mode},set:s.changeTrimMode)){
                        ForEach(TrimMode.allCases,id:\.self){mode in Text(mode.rawValue).tag(mode)}
                    }.pickerStyle(.radioGroup).labelsHidden()
                    Divider()
                    if s.curves.trim.mode != .extend{
                        Toggle("剪掉的部分保留为构造线",isOn:$s.curves.trim.keep)
                    }
                    Toggle("忽略构造几何体",isOn:$s.curves.trim.ignoreGuides)
                    if !s.curves.trim.limits.isEmpty {
                        Button("重新选择边界"){s.changeTrimMode(s.curves.trim.mode)}
                    }
                    Text(s.curves.trim.mode.prompt).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
                    if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
                    HStack{
                        Button("撤销"){s.undoSketch(false)}.disabled(s.sketchUndo.count<=s.curves.trim.history.count)
                        Button("重做"){s.undoSketch(true)}.disabled(s.sketchRedo.isEmpty)
                    }.controlSize(.small)
                }.toggleStyle(.checkbox).padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.font(.system(size:12))
    }
}

struct CurveRelationsPanel:View {
    @ObservedObject var s:Studio
    let g:SketchNetwork
    @State private var mode:LinkKind?
    @State private var target=0.0
    @State private var editing=[SketchPick]()
    @State private var selectedOnly=false
    var visible:[SketchLink]{
        g.links.filter{link in !selectedOnly || link.picks.contains(where:s.curves.picks.contains)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:9){
            Caption("所选实体")
            Text(s.curves.picks.isEmpty ? "依次点选端点、圆心或曲线，再选择几何关系。":s.curves.picks.map(\.title).joined(separator:"、"))
                .frame(maxWidth:.infinity,alignment:.leading).padding(7).background(selectionBlue).border(blueInk)
                .fixedSize(horizontal:false,vertical:true)
            if !s.curves.picks.isEmpty{
                Button("清除选择"){s.curves.picks=[];mode=nil}
                let options=g.options(s.curves.picks)
                LazyVGrid(columns:[GridItem(.flexible()),GridItem(.flexible())],spacing:4){
                    ForEach(options,id:\.self){kind in
                        Button{
                            if kind.dimensional,let item=try? g.link(kind,s.curves.picks){
                                mode=kind;target=item.value;editing=s.curves.picks
                            }else{s.applyLink(kind)}
                        }label:{Text(kind.rawValue).frame(maxWidth:.infinity,minHeight:22)}
                            .buttonStyle(ToolButtonStyle(active:mode==kind)).border(lineColor)
                    }
                }
                if let mode,editing==s.curves.picks{
                    Scalar(title:mode.rawValue+(mode == .angle ? " °":" mm"),value:$target)
                    Button("应用尺寸"){s.applyLink(mode,to:editing,value:target)}
                }
            }
            if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
            Divider()
            Toggle("自动添加几何关系",isOn:$s.automaticRelations)
            Toggle("仅显示所选实体的关系",isOn:$selectedOnly)
            Caption("几何关系  \(visible.count)")
            ForEach(visible){link in
                HStack{
                    Button{
                        s.curves.picks=link.picks
                        if link.kind.dimensional{mode=link.kind;target=link.value;editing=link.picks}
                    }label:{
                        Text(link.title+(link.kind.dimensional ? "   "+fmt(link.value):"")).multilineTextAlignment(.leading)
                    }.buttonStyle(.plain)
                    Spacer()
                    Button{s.unlink(link.id)}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).help("删除"+link.title)
                }.padding(.vertical,3)
            }
            if !selectedOnly,let rules=g.pointRules,!rules.isEmpty {
                Caption("原有点约束")
                ForEach(rules){r in
                    HStack{
                        Text(r.description+(r.dimensional ? "  "+fmt(r.goal):""))
                        Spacer()
                        Button{s.unlinkPoint(r.id)}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain)
                    }
                }
            }
            if visible.isEmpty && (selectedOnly || g.pointRules?.isEmpty != false){Text("没有匹配的关系").foregroundStyle(.secondary)}
        }.toggleStyle(.checkbox).controlSize(.small)
    }
}

extension SketchView {
    func netPath(_ c:PlanarCurve)->Path{
        var p=Path()
        if c.infinite{
            let a=UV(projection.screen(c.a.cg)),b=UV(projection.screen(c.b.cg)),axis=b-a
            guard axis.mag>1e-6 else{return p}
            let size=s.orbit?.bounds.size ?? .zero
            let d=axis/axis.mag*(hypot(size.width,size.height)+a.mag)
            p.move(to:(a-d).cg);p.addLine(to:(a+d).cg)
            return p
        }
        if let span=c.source{p.addLines(span.samples.map(\.cg))}
        else if let center=c.center {
            if c.isCircle {
                let r=c.radius
                p.addEllipse(in:CGRect(x:center.x-r,y:center.y-r,width:2*r,height:2*r))
            }else{
                let start=atan2(c.a.y-center.y,c.a.x-center.x)
                p.addArc(center:center.cg,radius:c.radius,startAngle:.radians(start),endAngle:.radians(start+c.sweep),clockwise:c.clockwise)
            }
        }else{p.move(to:c.a.cg);p.addLine(to:c.b.cg)}
        return p.applying(projection.transform.scaledBy(x:projection.scale,y:-projection.scale))
    }
    func drawNetwork(_ g:SketchNetwork,_ ctx:inout GraphicsContext,inactive:Bool=false){
        var vertices=Set<Int>()
        for (i,e) in g.edges.enumerated(){
            let curve=g.curve(e),path=netPath(curve)
            let active = !inactive && (s.curves.trim.limits.contains(i) || s.curves.picks.contains(.edge(i)))
            let color:Color=active ? .orange:(inactive && s.draft?.convertInner==nil) || e.guide ? blueInk:s.displayedFreedom==0 ? .black:Color(nsColor:rgb("1452EA"))
            ctx.stroke(path,with:.color(color),style:StrokeStyle(lineWidth:active ? 2.8:e.guide ? 1:1.6,lineCap:.round,dash:e.guide ? [9,4,2,4]:[]))
            if !e.circle && !curve.infinite{vertices.formUnion([e.a,e.b])}
            if let j=e.center{vertices.insert(j)}
        }
        if inactive{return}
        for i in vertices{
            let q=projection.screen(g.nodes[i].cg),on=s.curves.picks.contains(.vertex(i))
            let r=on ? 4.5:2.5
            let dot=Path(ellipseIn:CGRect(x:q.x-r,y:q.y-r,width:2*r,height:2*r))
            ctx.fill(dot,with:.color(on ? .orange:.white))
            ctx.stroke(dot,with:.color(blueInk),lineWidth:1.15)
        }
        if !s.trimming{
            var occupied=[CGRect]()
            for link in g.links where link.kind.dimensional || s.pickingLinks {
                if link.labelAt != nil && link.kind.dimensional && !s.pickingLinks{continue}
                guard let first=link.picks.first else{continue}
                let loc:UV
                switch first{
                case .vertex(let i):loc=g.nodes[i]
                case .edge(let i):loc=g.curve(g.edges[i]).at(0.42)
                }
                let q=projection.screen(loc.cg)
                let name=link.kind.dimensional ? (link.kind == .radius ? "R ":"")+fmt(link.value)+(link.kind == .angle ? "°":""):link.kind.rawValue
                let label=ctx.resolve(Text(name).foregroundStyle(teal).font(.system(size:11,weight:.medium)))
                let width=label.measure(in:CGSize(width:180,height:30)).width+9
                for y in [-18.0,18,-39,39]{
                    let box=CGRect(x:q.x-width/2,y:q.y+y-9,width:width,height:18)
                    if occupied.contains(where:{$0.intersects(box)}){continue}
                    occupied.append(box);ctx.fill(Path(roundedRect:box,cornerRadius:3),with:.color(.white.opacity(0.92)))
                    ctx.draw(label,at:CGPoint(x:box.midX,y:box.midY));break
                }
            }
        }
    }
    func drawCursor(_ ctx:inout GraphicsContext,_ cursor:UV?){
        if s.sketchTool=="perimeterCircle",let first=s.sketchAnchor{
            var line=Path()
            line.move(to:projection.screen(first))
            if let q=s.curves.perimeterPoint ?? cursor{line.addLine(to:projection.screen(q.cg))}
            ctx.stroke(line,with:.color(blueInk),style:StrokeStyle(lineWidth:1,dash:[5,3]))
            for p in [first,s.curves.perimeterPoint?.cg].compactMap({$0}){
                let q=projection.screen(p)
                ctx.fill(Path(ellipseIn:CGRect(x:q.x-3,y:q.y-3,width:6,height:6)),with:.color(.orange))
            }
        }
        let points=s.curves.placing
        if s.drawingCurve,let a=points.first{
            if let hover=cursor {
                let q=s.drawPoint(hover,in:s.drawingNetwork,from:a)
                let path=(try? s.nextSegment(a,q,in:s.draft?.net ?? SketchNetwork())).map(netPath) ?? Path()
                ctx.stroke(path,with:.color(blueInk),style:StrokeStyle(lineWidth:1.4,dash:[6,3]))
            }
            for p in points{
                let q=projection.screen(p.cg)
                ctx.fill(Path(ellipseIn:CGRect(x:q.x-3,y:q.y-3,width:6,height:6)),with:.color(.orange))
            }
        }
    }
    func overlayCurves(_ ctx:inout GraphicsContext){
        drawSelectedCurves(&ctx)
        if s.trimming && s.curves.trim.mode == .power{
            var path=Path()
            path.addLines(s.curves.trim.stroke.map{projection.screen($0.cg)})
            ctx.stroke(path,with:.color(.orange),style:StrokeStyle(lineWidth:2,lineCap:.round))
        }
    }
}

struct CurveDimensionRow:View {
    @ObservedObject var s:Studio
    let item:SketchLink
    @State private var value=0.0
    var body:some View{
        HStack{
            Scalar(title:item.title,value:$value,small:true,submit:{s.applyLink(item.kind,to:item.picks,value:value)})
            Button{ s.applyLink(item.kind,to:item.picks,value:value) }label:{Image(systemName:"checkmark")}
                .help("应用并求解")
        }.onChange(of:item.value,initial:true){_,v in value=v}
    }
}
