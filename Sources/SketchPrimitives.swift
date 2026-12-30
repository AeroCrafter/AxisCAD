import SwiftUI
import simd

let lineCommands=["line","centerLine","midpointLine"]
let circleCommands=["circle","perimeterCircle"]

struct LineSettings{
    enum Direction:Int,CaseIterable{
        case free,horizontal,vertical,angle
        var title:String{["按绘制原样","水平","竖直","角度"][rawValue]}
    }
    var direction=Direction.free
    var length=0.0
    var angle=45.0
    var construction=false
    var infinite=false
    var midpoint=false
    var dimension=false
    var tangent=false
    var away=false

    func segment(from a:UV,to b:UV)->PlanarCurve{
        var d=b-a
        switch direction{
        case .free:break
        case .horizontal:d.y=0
        case .vertical:d.x=0
        case .angle:
            let theta=angle*Double.pi/180,axis=UV(cos(theta),sin(theta))
            d=axis*(simd_dot(axis,d)<0 ? -d.mag:d.mag)
        }
        if direction != .free && !infinite && length>0 && d.mag>1e-8{d *= length/d.mag/(midpoint ? 2:1)}
        return PlanarCurve(a:midpoint ? a-d:a,b:a+d,infinite:infinite)
    }
}

extension Studio {
    var drawingLine:Bool{lineCommands.contains(sketchTool)}
    func tangentSource(_ a:UV,in graph:SketchNetwork)->Int?{
        graph.edges.indices.reversed().first{ i in
            let edge=graph.edges[i]
            return edge.source==nil && !edge.circle && (graph.nodes[edge.b]-a).mag<1e-6
        }
    }
    @discardableResult func toggleTangent()->Bool{
        guard drawingLine,!curves.line.infinite,let a=curves.placing.first,let g=draft?.net,
              tangentSource(a,in:g) != nil else{return false}
        curves.line.tangent.toggle();curves.line.away=false
        show(curves.line.tangent ? "指定相切圆弧的终点 · A 返回直线":"指定直线终点 · A 切换相切圆弧")
        return true
    }
    func curveHover(_ p:UV){
        guard let a=curves.placing.first else{return}
        if drawingLine && curves.inferRelations{
            let dx=(a-p).mag*curveScale
            if dx>16 && !curves.line.away{curves.line.away=true}
            if dx<4 && curves.line.away{curves.line.away=false;toggleTangent()}
        }
        curves.cursor=p
    }
    /// The arc centre lies on the normal at the shared endpoint and on the
    /// perpendicular bisector of the chord. Use the same arc for preview and solve.
    func nextSegment(_ a:UV,_ q:UV,in g:SketchNetwork)throws->PlanarCurve{
        if sketchTool=="arc",curves.placing.count==2{return try .arc(a,curves.placing[1],q)}
        guard curves.line.tangent else{return curves.line.segment(from:a,to:q)}
        guard let i=tangentSource(a,in:g) else{throw StatusError("请先绘制相连的直线或圆弧。")}
        let previous=g.curve(g.edges[i])
        let axis=previous.center.map{(a-$0).turn*(previous.clockwise ? -1:1)} ?? (previous.b-previous.a)
        let normal=axis.turn/axis.mag,chord=q-a
        let den=2*simd_dot(chord,normal)
        guard abs(den)>1e-6 else{throw StatusError("终点在切线上，请移开指针或按 A 返回直线。")}
        let r=simd_length_squared(chord)/den
        guard abs(r)<1e6 else{throw StatusError("圆弧半径过大。")}
        return PlanarCurve(a:a,b:q,center:a+normal*r,clockwise:r<0)
    }
    func perimeterInput(_ p:UV,commit:Bool){
        guard var f=draft else{return}
        let step=sketchStep
        let q=(p/step).rounded(.toNearestOrAwayFromZero)*step
        guard let a=sketchAnchor.map(UV.init) else{
            if commit{rememberSketch();sketchAnchor=q.cg;show("指定圆周上的第二点。")}
            return
        }
        guard let b=curves.perimeterPoint else{
            curves.cursor=q
            if commit && (q-a).mag>1e-6{curves.perimeterPoint=q;show("指定圆周上的第三点。")}
            return
        }
        guard let arc=try? PlanarCurve.arc(a,b,q),let c=arc.center,arc.radius>0.0002,
              arc.radius<500000,abs(c.x)<1e6,abs(c.y)<1e6 else{
            if commit{show("第三点须与前两点不同，且不能共线。")}
            return
        }
        let axes=f.sketchParameterKeys
        f.p[axes.0]=c.x;f.p[axes.1]=c.y;f.p["d"]=2*arc.radius
        if draft != f{draft=f}
        if sketchBlank{sketchBlank=false}
        if sketchFreedom != nil{sketchFreedom=nil}
        if commit{curves.perimeterPoint=nil;curves.cursor=nil;sketchAnchor=nil;completedPrimitive()}
    }
    func changeLastLineLength(_ length:Double){
        guard var f=draft,var g=f.net,let edge=g.edges.last,edge.center==nil,length>0 else{return}
        do{
            let i=g.edges.count-1
            let d=g.nodes[edge.b]-g.nodes[edge.a]
            guard d.mag>0.0001 else{return}
            let old=g.nodes[edge.b]
            let mid=(old+g.nodes[edge.a])/2
            let delta=d*(length/d.mag)
            if curves.line.midpoint{
                g.nodes[edge.a]=mid-delta/2;g.nodes[edge.b]=mid+delta/2
            }else{g.nodes[edge.b]=g.nodes[edge.a]+delta}
            let freedom=try g.constrain(.length,[.edge(i)],goal:length)
            rememberSketch();f.net=g;draft=f;sketchFreedom=freedom
            if let p=curves.placing.first,(p-old).mag<1e-6{curves.placing=[g.nodes[edge.b]]}
            show("直线长度 "+fmt(length)+" mm")
        }catch{notice(error.localizedDescription)}
    }
}

extension Feature{
    var sketchParameterKeys:(String,String){
        let axis=Int(p["axis"] ?? 0)
        return basis.isEmpty ? (axis==2 ? "y":"x",axis==0 ? "y":"z"):("du","dv")
    }
}

struct LineManager:View{
    @ObservedObject var s:Studio
    private var latest:PlanarCurve?{
        guard let g=s.draft?.net,let e=g.edges.last else{return nil}
        return g.curve(e)
    }
    @State private var length=""
    var body:some View{
        VStack(alignment:.leading,spacing:3){
            if let curve=latest{
                PropertySection("现有几何关系"){
                    if let g=s.draft?.net{
                        ForEach(g.links.filter{$0.picks.contains(.edge(g.edges.count-1))}){link in
                            HStack{
                                Text(link.title);Spacer()
                                Button{s.unlink(link.id)}label:{Image(systemName:"xmark").font(.system(size:10))}.buttonStyle(.plain).help("删除关系")
                            }
                        }
                    }
                    Text(s.displayedFreedom==0 ? "完全定义":"欠定义").foregroundStyle(.secondary)
                }
                PropertySection("参数"){
                    if curve.infinite{Text("无限长构造线")}else if curve.center==nil{
                        HStack{
                            Text("长度");Spacer()
                            TextField("长度",text:$length)
                                .multilineTextAlignment(.trailing).frame(width:100).flowTarget("line.length")
                                .onChange(of:curve.length,initial:true){_,v in length=fmt(v,5)}
                                .onSubmit{
                                    guard let v=Double(length.replacingOccurrences(of:",",with:".")),v.isFinite,v>0,v<1e6 else{length=fmt(curve.length,5);return}
                                    s.changeLastLineLength(v);s.ownerWindow?.makeFirstResponder(s.orbit)
                                }
                            Text("mm")
                        }
                        LabeledContent("角度",value:fmt(atan2(curve.b.y-curve.a.y,curve.b.x-curve.a.x)*180 / .pi,2)+"°")
                    }else{LabeledContent("半径",value:fmt(curve.radius)+" mm")}
                }
            }
            PropertySection("方向"){
                Picker("方向",selection:$s.curves.line.direction){
                    ForEach(LineSettings.Direction.allCases,id:\.self){d in Text(d.title).tag(d)}
                }.labelsHidden().pickerStyle(.radioGroup).disabled(s.curves.line.tangent)
                if s.curves.line.direction == .angle{Scalar(title:"角度 °",value:$s.curves.line.angle)}
                if s.curves.line.direction != .free && !s.curves.line.infinite{
                    Scalar(title:"长度",value:$s.curves.line.length).help("设为 0 可用指针决定长度")
                }
            }
            PropertySection("选项"){
                Toggle("作为构造线",isOn:Binding(get:{s.curves.line.construction || s.curves.line.infinite},set:{s.curves.line.construction=$0})).disabled(s.curves.line.infinite).flowTarget("line.construction")
                Toggle("无限长度",isOn:$s.curves.line.infinite)
                    .disabled(s.curves.line.tangent)
                    .help("将参考线延伸到绘图区边界，不参加实体拉伸").flowTarget("line.infinite")
                Toggle("中点线",isOn:$s.curves.line.midpoint).disabled(s.curves.line.tangent).flowTarget("line.midpoint")
                Toggle("添加尺寸",isOn:$s.curves.line.dimension).disabled(s.curves.line.infinite)
                if let last=s.curves.placing.first,let g=s.draft?.net,s.tangentSource(last,in:g) != nil{
                    Toggle("相切圆弧    A",isOn:Binding(get:{s.curves.line.tangent},set:{_ in s.toggleTangent()}))
                }
            }
            if !s.curves.placing.isEmpty{Button("结束链"){s.endChain()}}
        }.padding(8)
    }
}

struct CircleManager:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    func scalar(_ key:String,_ factor:Double=1)->Binding<Double>{
        Binding(get:{(f.p[key] ?? 0)/factor},set:{n in
            guard n.isFinite,key != "d" || (n>0 && n*factor<1e6),f.p[key] != n*factor else{return}
            s.rememberSketch();f.p[key]=n*factor
        })
    }
    func option(_ key:String)->Binding<Bool>{
        Binding(get:{f.p[key] != 0},set:{on in
            if !s.sketchBlank{s.rememberSketch()}
            f.p[key]=on ? 1:0
        })
    }
    var body:some View{
        VStack(alignment:.leading,spacing:3){
            PropertySection("圆类型"){
                HStack(spacing:8){
                    ForEach(circleCommands,id:\.self){id in
                        Button{s.chooseTool(id)}label:{CommandIcon(id:id,size:24).frame(width:36,height:33)}
                            .buttonStyle(ToolButtonStyle(active:s.sketchCommand==id)).help(tool(id).title).flowTarget("circle."+id)
                    }
                }
                Toggle("添加尺寸",isOn:option("circleDim"))
                Toggle("直径尺寸",isOn:option("circleDia")).disabled(f.p["circleDim"]==0)
            }
            if !s.sketchBlank{
                PropertySection("现有几何关系"){
                    Text(f.linkedOffset ? "等距":s.displayedFreedom==0 ? "完全定义":"欠定义").foregroundStyle(.secondary)
                }
                PropertySection("添加几何关系",open:false){
                    Button("选择对象并添加关系…"){s.trigger("addRelation")}
                }
            }
            PropertySection("选项"){
                Toggle("作为构造线",isOn:Binding(get:{f.construction},set:{enabled in
                    var d=f.detail ?? SketchDetail()
                    d.construction=enabled
                    if !s.sketchBlank{s.rememberSketch()}
                    f.detail=d
                }))
            }
            if !s.sketchBlank{
                PropertySection("参数"){
                    let axes=f.sketchParameterKeys
                    Scalar(title:"X",value:scalar(axes.0))
                    Scalar(title:"Y",value:scalar(axes.1))
                    Scalar(title:"半径",value:scalar("d",2)).flowTarget("circle.radius")
                    Scalar(title:"直径",value:scalar("d")).flowTarget("circle.diameter")
                }.disabled(s.sketchAnchor != nil)
                if !(f.contours ?? []).isEmpty{ContourList(s:s,f:f)}
            }
        }.padding(8)
    }
}
