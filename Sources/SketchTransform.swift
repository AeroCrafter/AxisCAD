import SwiftUI
import simd

// Geometric copies use the actual lines and arcs of the editable sketch.
// Keep indices of existing geometry so original dimensions keep their targets.
enum SketchTransform:String,CaseIterable {
    case mirror="mirrorSketch",linear="linearSketch",polar="polarSketch",move="moveSketch"
    case copy="copySketch",rotate="rotateSketch",scale="scaleSketch",repair="repairSketch"
    var title:String{
        switch self{
        case .mirror:return "镜向实体"
        case .linear:return "线性草图阵列"
        case .polar:return "圆周草图阵列"
        case .move:return "移动实体"
        case .copy:return "复制实体"
        case .rotate:return "旋转实体"
        case .scale:return "缩放实体"
        case .repair:return "修复草图"
        }
    }
    var icon:String{
        switch self{
        case .mirror:return "arrow.left.and.right.righttriangle.left.righttriangle.right"
        case .linear:return "square.grid.3x2"
        case .polar:return "circle.dotted"
        case .move:return "arrow.up.and.down.and.arrow.left.and.right"
        case .copy:return "square.on.square"
        case .rotate:return "rotate.right"
        case .scale:return "arrow.up.left.and.arrow.down.right"
        case .repair:return "wrench.and.screwdriver"
        }
    }
}

struct SketchTransformEdit {
    let kind:SketchTransform
    let original:Feature
    let input:SketchNetwork
    let selected:Set<Int>
    var x=0.0,y=0.0,dx=25.0,dy=20.0,turn=0.0,factor=1.5
    var horizontal=false,keepSource=false
    var count=3,rows=1,axisIndex = -1
    var tolerance=0.01
    init(kind:SketchTransform,feature:Feature,graph:SketchNetwork,picks:[SketchPick]){
        self.kind=kind;original=feature;input=graph
        selected=Set(picks.compactMap{if case .edge(let i)=$0{return i};return nil})
        keepSource=[.mirror,.linear,.polar,.copy].contains(kind)
        if kind == .copy || kind == .move{dy=0}
        if kind == .rotate{turn=45}
        if kind == .polar{turn=360;count=6}
        if kind == .mirror,let g=graph.edges.firstIndex(where:{$0.guide && $0.center==nil && $0.source==nil}){
            axisIndex=g
        }
        if let i=picks.compactMap({if case .vertex(let i)=$0{return i};return nil}).first,graph.nodes.indices.contains(i){
            x=graph.nodes[i].x;y=graph.nodes[i].y
        }
    }
    var axes:[Int]{input.edges.indices.filter{input.edges[$0].center==nil && input.edges[$0].source==nil}}
    var ids:[Int]{
        input.edges.indices.filter{ index in
            let include=selected.isEmpty ? !input.edges[index].guide:selected.contains(index)
            return include && (kind != .mirror || index != axisIndex)
        }
    }
    var total:Int{kind == .linear ? count*rows:kind == .polar ? count:2}
    private func position(_ p:UV,_ copy:Int)->UV{
        let o=UV(x,y),r=p-o
        var angle=turn
        switch kind{
        case .mirror:
            if input.edges.indices.contains(axisIndex){
                let edge=input.edges[axisIndex],a=input.nodes[edge.a]
                let u=simd_normalize(input.nodes[edge.b]-a)
                return a+(u*(2*simd_dot(p-a,u)))-(p-a)
            }
            return horizontal ? UV(p.x,2*y-p.y):UV(2*x-p.x,p.y)
        case .move,.copy:return p+UV(dx,dy)
        case .linear:
            let a=angle*Double.pi/180
            let step=UV(dx*Double(copy%count),dy*Double(copy/count))
            return p+step*cos(a)+step.turn*sin(a)
        case .polar:
            angle=turn*Double(copy)/Double(abs(abs(turn)-360)<1e-8 ? count:count-1)
        case .scale:return o+r*factor
        case .rotate:break
        case .repair:return p
        }
        let a=angle*Double.pi/180
        return o+r*cos(a)+r.turn*sin(a)
    }
    func result()throws->Feature{
        guard [x,y,dx,dy,turn,factor,tolerance].allSatisfy({$0.isFinite && abs($0)<1e6}),
              count>=2,count<=500,rows>=1,rows<=500 else{throw StatusError("请检查距离和实例数量。")}
        if kind == .repair{return try repaired()}
        let chosen=ids
        guard !chosen.isEmpty else{throw StatusError("请选择需要变换的草图实体。")}
        guard (kind != .scale || factor>0.00001),kind != .polar || (abs(turn)>1e-7 && abs(turn)<=360),
              kind != .linear || (abs(dx)>1e-7 && (rows==1 || abs(dy)>1e-7)) else{
            throw StatusError("间距或缩放比例无效。圆周阵列角度应在 ±360° 以内。")
        }
        let n=keepSource ? total-1:0
        guard input.edges.count+n*chosen.count<=4096 else{throw StatusError("阵列超过 4096 段，请减小数量。")}
        let vertices=Set(chosen.flatMap{input.edges[$0].indices})
        func mapped(_ source:CurveSpan?,_ i:Int)throws->CurveSpan?{
            try source?.transformed(by:{position($0,i)},scale:kind == .scale ? factor:1,reflected:kind == .mirror)
        }
        var graph=input
        if keepSource{
            for k in 1..<total{
                for index in chosen{
                    let edge=input.edges[index]
                    let c=input.curve(edge)
                    let a=position(c.a,k),b=position(c.b,k),centre=c.center.map{position($0,k)}
                    if c.isCircle,let originalCentre=c.center,let centre,(centre-originalCentre).mag<1e-7{
                        throw StatusError("复制的圆与种子圆重合，请调整中心或间距。")
                    }
                    // A semicircle reflected in its chord keeps both ends
                    // fixed while the middle of the arc changes sides.
                    if (a-c.a).mag+(b-c.b).mag<1e-7 &&
                       [0.25,0.5,0.75].allSatisfy({t in (position(c.at(t),k)-c.at(t)).mag<1e-7}){continue}
                    let source=try mapped(c.source,k)
                    graph.append(PlanarCurve(a:a,b:b,center:centre,clockwise:kind == .mirror ? !c.clockwise:c.clockwise,source:source,infinite:c.infinite),guide:edge.guide)
                }
            }
            guard graph.edges.count>input.edges.count else{throw StatusError("请调整距离、角度或镜向轴，避免重合。")}
        }else{
            // Moving a partial contour could accidentally pull an arc or undo a fixed dimension.
            guard (input.pointRules ?? []).isEmpty,
                  !input.edges.indices.contains(where:{ !chosen.contains($0) && !Set(input.edges[$0].indices).isDisjoint(with:vertices)}) else{
                throw StatusError("存在共用端点或点约束，请选择完整轮廓或勾选复制。")
            }
            for i in input.links.indices{
                let link=input.links[i]
                let touches=link.picks.contains{pick in switch pick{
                case .vertex(let p):return vertices.contains(p)
                case .edge(let e):return chosen.contains(e)}}
                if !touches{continue}
                let all=link.picks.allSatisfy{pick in switch pick{
                case .vertex(let p):return vertices.contains(p)
                case .edge(let e):return chosen.contains(e)}}
                guard all,link.kind != .fixed,link.kind != .symmetric,
                      !(link.kind.dimensional && (kind == .scale || kind == .rotate)) else{
                    throw StatusError("变换会改变已有约束，请使用复制或先编辑相关几何关系。")
                }
                if kind == .rotate && [.horizontal,.vertical].contains(link.kind){
                    guard abs(turn.truncatingRemainder(dividingBy:90))<1e-8 else{
                        throw StatusError("存在水平或垂直关系。请用 90° 的整数倍旋转，或勾选复制。")
                    }
                    if abs(turn.truncatingRemainder(dividingBy:180))>1e-8{
                        graph.links[i].kind=link.kind == .horizontal ? .vertical:.horizontal
                    }
                }
            }
            for i in vertices{graph.nodes[i]=position(input.nodes[i],1)}
            for i in chosen {
                graph.edges[i].source=try mapped(input.edges[i].source,1)
                if kind == .mirror{graph.edges[i].clockwise.toggle()}
            }
        }
        try graph.validate()
        var edited=original;edited.adopt(graph);return edited
    }

    private func repaired()throws->Feature{
        guard tolerance>0 && tolerance<=5 else{throw StatusError("修复间隙须大于 0 且不超过 5 mm。")}
        var graph=input
        var joins=[Int:Int]()
        var discarded=Set<Int>()
        func inverse(_ a:SketchEdge,_ b:SketchEdge)->Bool {
            guard a.guide==b.guide,a.source==nil,b.source==nil else{return false}
            let first=graph.curve(a),second=graph.curve(b)
            let same=(first.a-second.a).mag+(first.b-second.b).mag
            let rev=(first.a-second.b).mag+(first.b-second.a).mag
            if a.circle && b.circle,let ca=first.center,let cb=second.center{
                return (ca-cb).mag+abs(first.radius-second.radius)<1e-7
            }
            return min(same,rev)<1e-7 && (first.at(0.5)-second.at(0.5)).mag<1e-7
        }
        for i in graph.edges.indices{
            if discarded.contains(i){continue}
            for j in graph.edges.indices where j>i && inverse(graph.edges[i],graph.edges[j]){discarded.insert(j)}
        }
        var degree=[Int:Int]()
        for i in graph.edges.indices where !discarded.contains(i){
            let e=graph.edges[i]
            if e.circle || e.guide || e.source != nil {continue}
            degree[e.a,default:0]+=1;degree[e.b,default:0]+=1
        }
        let free=degree.filter{$0.value==1}.keys.sorted()
        for i in free where joins[i]==nil && !joins.values.contains(i){
            let possible=free.filter{j in j>i && joins[j]==nil && (graph.nodes[i]-graph.nodes[j]).mag<=tolerance}
            if possible.count==1,let j=possible.first,
               !graph.edges.contains(where:{$0.indices.contains(i) && $0.indices.contains(j)}){
                joins[j]=i
            }
        }
        if !joins.isEmpty || !discarded.isEmpty {
            guard graph.links.isEmpty,(graph.pointRules ?? []).isEmpty else{
                throw StatusError("待合并的草图带有约束。请先检查相关几何关系。")
            }
            let kept=graph.edges.indices.filter{!discarded.contains($0)}.map{graph.edges[$0].reindexed{joins[$0] ?? $0}}
            let used=Set(kept.flatMap(\.indices)).sorted()
            let map=Dictionary(uniqueKeysWithValues:used.enumerated().map{($0.element,$0.offset)})
            graph.nodes=used.map{input.nodes[$0]};graph.edges=kept.map{$0.reindexed{map[$0]!}}
        }
        try graph.validate()
        var result=original
        if graph != input{result.adopt(graph)}
        return result
    }
}

extension Studio {
    func beginTransform(_ kind:SketchTransform){
        guard sketching,let feature=draft,!sketchBlank,!adjustment.active,!trimming,
              sketchAnchor==nil,!slotSizing,transformEdit==nil else{
            notice("请先完成当前草图实体。");return
        }
        do{
            let graph=try feature.unifiedNetwork()
            let edit=SketchTransformEdit(kind:kind,feature:feature,graph:graph,picks:curves.picks)
            sketchTool="";repeatSketchTool="";smartDimension=false;quick=false;floatingBar=""
            transformEdit=edit;treeVisible=true;manager=1;previewTransform()
        }catch{notice(error.localizedDescription)}
    }
    func previewTransform(){
        guard let edit=transformEdit else{return}
        do{
            let f=try edit.result()
            draft=f;sketchFreedom=nil
            if edit.kind == .repair{
                let result=try f.unifiedNetwork()
                let count=edit.input.edges.count-result.edges.count
                let closed=(try? result.paths(allowOpen:false)) != nil
                show("移除重复曲线 "+String(count)+" 条 · "+(closed ? "轮廓已闭合":"仍存在开放或分支端点"))
            }else{show(edit.kind.title+" · "+String(edit.ids.count)+" 个草图实体")}
        }catch{draft=edit.original;notice(error.localizedDescription)}
    }
    func endTransform(cancel:Bool){
        guard let edit=transformEdit else{return}
        if cancel{draft=edit.original}
        else{
            do{
                let changed=try edit.result()
                draft=edit.original
                if changed != edit.original{rememberSketch();draft=changed}
            }catch{notice(error.localizedDescription);return}
        }
        transformEdit=nil;curves.clear();manager=0;sketchFreedom=nil
        show(cancel ? "已取消"+edit.kind.title:"已完成"+edit.kind.title)
    }
}

struct TransformInspector:View{
    @ObservedObject var s:Studio
    let edit:SketchTransformEdit
    private func field<T>(_ key:WritableKeyPath<SketchTransformEdit,T>)->Binding<T>{
        Binding(get:{(s.transformEdit ?? edit)[keyPath:key]},set:{value in
            guard var state=s.transformEdit else{return}
            state[keyPath:key]=value;s.transformEdit=state;s.previewTransform()
        })
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{CommandIcon(id:edit.kind.rawValue,size:20);Text(edit.kind.title).bold()}.padding(9)
            HStack{AcceptCancel(s:s);Spacer();Text("mm").foregroundStyle(infoGray)}.padding(.horizontal,8)
            Divider().padding(.top,6)
            ScrollView{
                VStack(alignment:.leading,spacing:7){
                    Caption("要变换的实体")
                    Text(edit.selected.isEmpty ? "所有普通草图实体":"已选择 "+String(edit.ids.count)+" 项")
                        .frame(maxWidth:.infinity,alignment:.leading).padding(6).background(selectionBlue).border(blueInk)
                    if edit.kind == .mirror{
                        Caption("镜向点或基准线")
                        Picker("",selection:field(\.axisIndex)){
                            Text("坐标轴").tag(-1)
                            ForEach(edit.axes,id:\.self){i in Text("直线<"+String(i+1)+">").tag(i)}
                        }.labelsHidden()
                        if edit.axisIndex<0{
                            Toggle("水平轴",isOn:field(\.horizontal))
                            Scalar(title:edit.horizontal ? "Y":"X",value:field(edit.horizontal ? \.y:\.x))
                        }
                    }
                    if [.polar,.rotate,.scale].contains(edit.kind){
                        Caption("中心")
                        Scalar(title:"X",value:field(\.x));Scalar(title:"Y",value:field(\.y))
                    }
                    if [.linear,.polar].contains(edit.kind){
                        Caption("方向 1")
                        Stepper("实例数   "+String(edit.count),value:field(\.count),in:2...500)
                    }
                    if [.linear,.move,.copy].contains(edit.kind){
                        Scalar(title:"X 间距",value:field(\.dx))
                        if edit.kind == .linear{
                            Caption("方向 2");Stepper("实例数   "+String(edit.rows),value:field(\.rows),in:1...500)
                        }
                        if edit.kind != .linear || edit.rows>1 {Scalar(title:"Y 间距",value:field(\.dy))}
                    }
                    if [.polar,.linear,.rotate].contains(edit.kind){Scalar(title:"角度 °",value:field(\.turn))}
                    if edit.kind == .scale{Scalar(title:"比例因子",value:field(\.factor))}
                    if [.rotate,.scale].contains(edit.kind){Toggle("复制",isOn:field(\.keepSource))}
                    if edit.kind == .repair{Scalar(title:"最大间隙",value:field(\.tolerance))}
                    Text(s.problem.isEmpty ? s.status:s.problem).foregroundStyle(s.problem.isEmpty ? infoGray:Color.red)
                        .fixedSize(horizontal:false,vertical:true).font(.caption)
                }.padding(9)
            }
        }.font(.system(size:12))
    }
}
