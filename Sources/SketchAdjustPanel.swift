import SwiftUI

extension Studio {
    var displaySketch:Feature?{
        guard var f=draft else{return nil}
        do{
            try f.resolveOffsets()
            if adjustment.active{return try adjustment.applying(to:f)}
        }catch{ /* Keep the last drawable contour while the field is edited. */ }
        return f
    }

    func startAdjustment(_ command:String){
        guard sketching,!sketchBlank,sketchAnchor==nil,!slotSizing,let f=displaySketch else{
            notice("请先在草图中绘制或选择一个轮廓。");return
        }
        guard !f.isPointProfile || f.points.count>=3 else{notice("请先完成轮廓。");return}
        if command=="construction" {
            var copy=f,detail=f.detail ?? SketchDetail()
            detail.construction.toggle();copy.detail=detail
            rememberSketch();draft=copy;sketchTool="";smartDimension=false
            show(copy.construction ? "构造几何体，不参与拉伸。":"已恢复为普通几何体。");return
        }
        guard !f.linkedOffset else{notice("请选原始轮廓，或先解除等距关系。");return}
        var edit=SketchAdjustment(command:command)
        if edit.rounding{
            guard (3...512).contains(f.corners.count) else{notice("选择矩形、正多边形或闭合折线。");return}
            if let d=f.detail{
                edit.selected=Set(d.radii.keys);edit.individualRadii=d.radii
                edit.virtualCorners=d.virtualCorners;edit.individual=d.individual
                edit.radius=d.radii.values.min() ?? edit.radius
            }
        }else{
            guard [0,1,6,7].contains(f.profileIndex) else{notice("选择矩形、圆、直槽口或正多边形。");return}
            edit.baseConstruction=f.construction
        }
        adjustment=edit;treeVisible=true;manager=1;quick=false;smartDimension=false;sketchTool=""
        show(edit.rounding ? "点选轮廓顶点，再次单击可取消选择。":"预览等距轮廓，按 Enter 确认。")
    }
    func endAdjustment(){
        adjustment=SketchAdjustment()
        show("编辑草图 · "+planeName)
    }
    func commitAdjustment(){
        guard adjustment.active,var f=draft else{return}
        do{
            try f.resolveOffsets()
            let result=try adjustment.applying(to:f)
            rememberSketch();draft=result;endAdjustment()
        }catch{notice(error.localizedDescription)}
    }
    func pickCorner(_ pt:CGPoint,_ scale:Double,_ mid:CGPoint){
        guard let f=draft,adjustment.rounding else{return}
        let p=CGPoint(x:(pt.x-mid.x)/scale-f.sketchOffset.x,y:(mid.y-pt.y)/scale-f.sketchOffset.y)
        let vertices=f.corners
        let preview=try? displaySketch?.cornerGeometry()
        func distance(_ a:CGPoint)->Double{hypot(a.x-p.x,a.y-p.y)}
        var nearest:Int?,best=16/scale
        for i in vertices.indices{
            let d=min(distance(vertices[i]),preview?[i].arcDistance(p) ?? .infinity)
            if d<best{nearest=i;best=d}
        }
        if let nearest {adjustment.toggle(nearest);show("已选 \(adjustment.selected.count) 个角")}
        else{notice("请点选标记的顶点。")}
    }
    func editOffset(_ distance:Double?){
        guard var f=draft,f.linkedOffset else{return}
        do{
            try f.changeOffset(distance)
            rememberSketch();draft=f;show(distance==nil ? "等距关系已解除":"等距距离已更新")
        }catch{notice(error.localizedDescription)}
    }
}

struct SketchAdjustPanel:View{
    @ObservedObject var s:Studio
    private var count:Int{s.draft?.corners.count ?? 0}
    private var error:String?{
        guard let f=s.draft else{return nil}
        if s.adjustment.rounding && s.adjustment.selected.isEmpty && !f.hasRounds{return nil}
        do{_=try s.adjustment.applying(to:f);return nil}catch{return error.localizedDescription}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{
                CommandIcon(id:s.adjustment.command,size:19)
                Text(tool(s.adjustment.command).title).bold()
                Spacer()
            }.padding(9).background(barColor)
            HStack{AcceptCancel(s:s);Spacer();Text("mm").foregroundStyle(infoGray)}.padding(.horizontal,9).frame(height:32)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    if s.adjustment.rounding{roundPanel}else{offsetPanel}
                    if let error{Text(error).foregroundStyle(.red).fixedSize(horizontal:false,vertical:true)}
                }.padding(12).frame(maxWidth:.infinity,alignment:.leading)
            }
        }.toggleStyle(.checkbox).font(.system(size:12))
    }
    @ViewBuilder var offsetPanel:some View{
        Caption("参数")
        Scalar(title:"等距距离",value:$s.adjustment.distance)
        Toggle("添加尺寸",isOn:$s.adjustment.addDimension)
        Toggle("反向",isOn:$s.adjustment.reverse).disabled(s.adjustment.both)
        Toggle("双向",isOn:$s.adjustment.both)
        Divider()
        Caption("构造几何体")
        Toggle("原始几何体",isOn:$s.adjustment.baseConstruction)
        Toggle("等距几何体",isOn:$s.adjustment.offsetConstruction)
    }
    @ViewBuilder var roundPanel:some View{
        Caption("要圆角化的实体")
        HStack{
            Text("已选 \(s.adjustment.selected.count) / \(count)").monospacedDigit()
            Spacer()
            Button("全选"){s.adjustment.selected=Set(0..<count)}
            Button("清除"){s.adjustment.selected=[]}
        }.controlSize(.small)
        LazyVGrid(columns:Array(repeating:GridItem(.flexible(),spacing:3),count:5),spacing:3){
            ForEach(0..<count,id:\.self){i in
                Button{s.adjustment.toggle(i)}label:{Text("\(i+1)").frame(maxWidth:.infinity,minHeight:23)}
                    .buttonStyle(ToolButtonStyle(active:s.adjustment.selected.contains(i))).border(lineColor)
            }
        }
        Divider()
        Caption("参数")
        if !s.adjustment.individual || s.adjustment.selected.isEmpty{
            Scalar(title:"半径",value:$s.adjustment.radius)
        }
        Toggle("显示虚拟交点",isOn:$s.adjustment.virtualCorners)
        Toggle("分别标注每个圆角",isOn:$s.adjustment.individual)
        if s.adjustment.individual{
            ForEach(s.adjustment.selected.sorted(),id:\.self){i in
                Scalar(title:"圆角 \(i+1)  R",value:Binding(get:{s.adjustment.individualRadii[i] ?? s.adjustment.radius},set:{s.adjustment.individualRadii[i]=$0}))
            }
        }
        if s.draft?.relations?.isEmpty==false{Text("保留原顶点上的几何关系").font(.caption).foregroundStyle(infoGray)}
    }
}

struct LinkedDistanceEditor:View{
    @ObservedObject var s:Studio
    let distance:Double
    @State private var input=0.0
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            Caption("等距关系")
            Scalar(title:"有向距离",value:$input)
            HStack{
                Button("更新"){s.editOffset(input)}
                Button("解除关系"){s.editOffset(nil)}
            }.controlSize(.small)
        }.onAppear{input=distance}.onChange(of:distance){_,new in input=new}
    }
}

extension SketchView {
    func strokeContour(_ f:Feature,_ path:Path,_ inactive:Bool,_ g:inout GraphicsContext){
        let preview=s.adjustment.active && (!inactive || (f.linkedOffset && s.adjustment.both))
        let ink=preview ? Color(nsColor:rgb("D47D00")) : (inactive && s.draft?.convertInner==nil) ? blueInk : s.displayedFreedom==0 ? .black:Color(nsColor:rgb("1452EA"))
        if s.shadeProfiles && !inactive && !f.construction && !s.adjustment.active && !f.linkedOffset{
            g.fill(path,with:.color(Color(nsColor:rgb("707CCE")).opacity(0.13)))
        }
        let style=StrokeStyle(lineWidth:preview ? 2:inactive ? 1.25:1.6,lineJoin:.round,dash:f.construction ? [10,4,2,4]:[])
        g.stroke(path,with:.color(ink),style:style)
        if !inactive,let d=f.detail,d.source != nil,d.showDistance{
            let label=Text("等距  "+fmt(d.distance)+" mm").font(.system(size:12,design:.monospaced)).foregroundColor(ink)
            g.draw(label,at:CGPoint(x:path.boundingRect.midX,y:path.boundingRect.maxY+22))
        }
    }

    func drawCorners(_ f:Feature,_ corners:[SketchCorner],center:CGPoint,scale:Double,marked:Bool,inactive:Bool,path:inout Path,g:inout GraphicsContext){
        func screen(_ p:CGPoint)->CGPoint{CGPoint(x:center.x+p.x*scale,y:center.y-p.y*scale)}
        guard let first=corners.first else{return}
        path.move(to:screen(first.entry))
        var labelled=false
        for (i,c) in corners.enumerated(){
            let v=screen(c.vertex)
            if i>0{path.addLine(to:screen(c.entry))}
            if c.radius>0{
                path.addArc(tangent1End:v,tangent2End:screen(c.exit),radius:c.radius*scale)
                if !inactive && f.detail?.virtualCorners==true{
                    var guides=Path();guides.addLines([screen(c.entry),v,screen(c.exit)])
                    g.stroke(projected(guides),with:.color(infoGray),style:StrokeStyle(lineWidth:1,dash:[3,3]))
                }
                if !inactive && (!labelled || f.detail?.individual==true){
                    let label=Text("R "+fmt(c.radius)).font(.system(size:12,weight:.medium,design:.monospaced)).foregroundColor(teal)
                    g.draw(label,at:projected(CGPoint(x:v.x+(v.x>center.x ? 20:-20),y:v.y+(v.y>center.y ? 21:-21))))
                    labelled=true
                }
            }
            if marked{
                let v=projected(v)
                let dot=Path(ellipseIn:CGRect(x:v.x-4,y:v.y-4,width:8,height:8))
                g.fill(dot,with:.color(s.adjustment.selected.contains(i) ? .orange:.white))
                g.stroke(dot,with:.color(blueInk),lineWidth:1)
                g.draw(Text(String(i+1)).font(.system(size:11)).foregroundColor(blueInk),at:CGPoint(x:v.x+(v.x>projected(center).x ? 13:-13),y:v.y))
            }
        }
        path.closeSubpath()
    }
}
