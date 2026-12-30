import SwiftUI
import simd

let rectangleTools=["rect","centerRect","corner3","center3","parallelogram"]

extension Feature {
    var rectangleLines:[(UV,UV)]{
        guard let style=p["rectGuides"],style>0,corners.count==4 else{return []}
        let pts=corners.map{UV($0)}
        if style==1{return [(pts[0],pts[2]),(pts[1],pts[3])]}
        let mids=pts.indices.map{(pts[$0]+pts[($0+1)%4])/2}
        return [(mids[0],mids[2]),(mids[1],mids[3])]
    }
    var drawnRectangle:Bool{p["rectType"] != nil && (profileIndex==0 || profileIndex==3 && points.count==4)}
    var rectangleCenter:UV{
        let pts=corners.map{UV($0)}
        return UV(sketchOffset)+(pts.count==4 ? (pts[0]+pts[2])/2:.zero)
    }
    mutating func setRectanglePoint(_ i:Int,_ axis:Int,_ value:Double){
        guard value.isFinite,abs(value)<1e6,(0...1).contains(axis),corners.count==4,corners.indices.contains(i) else{return}
        let origin=UV(sketchOffset)
        if profileIndex==0{
            let a=origin+UV(corners[i]),b=origin+UV(corners[(i+2)%4])
            let distance=abs(b[axis]-value)
            guard distance>0.0001,(a[axis]-b[axis])*(value-b[axis])>0 else{return}
            let plane=Int(p["axis"] ?? 0)
            let key=axis==0 ? (basis.isEmpty ? (plane==2 ? "y":"x"):"du"):(basis.isEmpty ? (plane==0 ? "y":"z"):"dv")
            p[key]=(value+b[axis])/2
            p[axis==0 ? "w":"h"]=distance
        }else if profileIndex==3 && points.count==4{
            // Resolve the picked corner against the fixed opposite one, keeping
            // the original directions of both pairs of parallel edges.
            let pts=corners.map{UV($0)}
            let o=pts[(i+2)%4],u=pts[(i+1)%4]-o,v=pts[(i+3)%4]-o
            var delta=pts[i]-o;delta[axis]=value-origin[axis]-o[axis]
            let det=u.cross2(v)
            guard abs(det)>1e-7 else{return}
            let x=delta.cross2(v)/det,y=u.cross2(delta)/det
            guard x>0.0001,y>0.0001 else{return}
            for (k,p) in [(i,o+delta),((i+1)%4,o+u*x),((i+3)%4,o+v*y)]{points[k]=[p.x,p.y]}
        }
    }
}

extension Studio {
    var drawingAngledRectangle:Bool{rectangleTools.dropFirst(2).contains(sketchTool)}
    func prepareRectangle(_ id:String,feature f:inout Feature){
        let sameType=f.p["rectType"]==rectangleTools.firstIndex(of:id).map(Double.init)
        let style=sameType ? f.p["rectGuides"]:nil
        let dims=sameType ? f.p["rectDim"]:nil
        for key in ["rectType","rectGuides","rectDim"]{f.p[key]=nil}
        guard let type=rectangleTools.firstIndex(of:id) else{return}
        f.p["rectType"]=Double(type)
        f.p["rectGuides"]=style ?? (type==1 || type==3 ? 1:0)
        f.p["rectDim"]=dims ?? 1
    }
    func angledRectangle(_ start:UV,_ point:UV,end:Bool){
        guard var f=draft else{return}
        let grid=snap ? 1.0:0.01
        func snapped(_ p:UV)->UV{(p/grid).rounded(.toNearestOrAwayFromZero)*grid}
        let center=sketchTool=="center3",skew=sketchTool=="parallelogram"
        let a=snapped(sketchAnchor.map(UV.init) ?? start)
        let q=snapped(point)
        if sketchAnchor==nil{
            rememberSketch();sketchAnchor=a.cg
            show(center ? "指定边的中点。":"指定第一条边的终点。")
        }
        guard let second=rectangleSecond else{
            rectangleCursor=q
            if end && (q-a).mag*curveScale>3{
                rectangleSecond=q;show("指定第三点。")
            }
            return
        }
        let u=second-a
        guard u.mag>0.0001 else{return}
        let normal=u.turn/u.mag
        let height=simd_dot(q-second,normal)
        let width=center ? 2*u.mag:u.mag
        let delta=skew ? q-second:normal*(squareModifier ? (height<0 ? -u.mag:u.mag):height)
        guard abs(delta.cross2(u))>1e-6 else{
            if end{show("第三点不能在第一条边上。")}
            return
        }
        let pts=center ? [a-u-delta,a+u-delta,a+u+delta,a-u+delta]:[a,second,second+delta,a+delta]
        f.setPlaneOrigin();f.points=pts.map{[$0.x,$0.y]}
        f.p["w"]=width;f.p["h"]=delta.mag*(center ? 2:1)
        f.relations=[Relation(type:7,a:0,b:1,c:3,d:2),Relation(type:7,a:0,b:3,c:1,d:2)]
        if !skew{f.relations?.append(Relation(type:8,a:0,b:1,c:1,d:2))}
        sketchBlank=false;draft=f
        if end{
            rectangleSecond=nil;rectangleCursor=nil;sketchAnchor=nil;completedPrimitive()
        }
    }
}

extension SketchView {
    func drawRectangleStart(_ g:inout GraphicsContext){
        guard s.drawingAngledRectangle,let a=s.sketchAnchor,let cursor=s.rectangleCursor else{return}
        let b=s.rectangleSecond ?? cursor
        var line=Path()
        line.move(to:projection.screen(a));line.addLine(to:projection.screen(b.cg))
        g.stroke(line,with:.color(blueInk),lineWidth:1.3)
    }
    func drawRectangleDetails(_ f:Feature,_ inactive:Bool,_ g:inout GraphicsContext){
        guard f.drawnRectangle else{return}
        let origin=UV(f.sketchOffset)
        func project(_ p:UV)->CGPoint{projection.screen((origin+p).cg)}
        for (a,b) in f.rectangleLines{
            var line=Path();line.move(to:project(a));line.addLine(to:project(b))
            g.stroke(line,with:.color(blueInk),style:StrokeStyle(lineWidth:0.9,dash:[10,4,2,4]))
        }
        if inactive{return}
        let pts=f.corners.map{UV($0)}
        for p in pts{
            let q=project(p)
            g.fill(Path(CGRect(x:q.x-2,y:q.y-2,width:4,height:4)),with:.color(blueInk))
        }
        if f.profileIndex==3,f.p["rectDim"] != 0,pts.count==4{
            for i in 0...1{
                let a=pts[i],b=pts[i+1],mid=(a+b)/2
                let dir=UV(project(mid))-UV(projection.screen(f.rectangleCenter.cg))
                let pos=UV(project(mid))+dir/max(0.01,dir.mag)*17
                g.draw(Text(fmt((a-b).mag)).font(.system(size:12)).foregroundColor(teal),at:pos.cg)
            }
        }
    }
}

struct RectangleManager:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    private var placed:Bool{!s.sketchBlank && s.sketchAnchor==nil}
    private func option(_ key:String,_ value:Double)->Binding<Bool>{
        Binding(get:{f.p[key]==value},set:{enable in
            if placed{s.rememberSketch()}
            f.p[key]=enable ? value:0
        })
    }
    private func dimension(_ key:String)->Binding<Double>{
        Binding(get:{f.p[key] ?? 0},set:{v in
            guard v>0,v != f.p[key] else{return}
            s.rememberSketch();f.p[key]=v
        })
    }
    private func point(_ index:Int,_ axis:Int)->Binding<Double>{
        Binding(get:{
            guard f.corners.indices.contains(index) else{return 0}
            return (UV(f.corners[index])+UV(f.sketchOffset))[axis]
        },set:{v in
            var next=f;next.setRectanglePoint(index,axis,v)
            if f != next{s.rememberSketch();f=next}
        })
    }
    private func typeButton(_ id:String)->some View{
        Button{s.chooseTool(id)}label:{
            CommandIcon(id:id,size:24).frame(width:36,height:33).contentShape(Rectangle())
        }.buttonStyle(ToolButtonStyle(active:s.sketchCommand==id))
            .help(tool(id).title).accessibilityLabel(tool(id).title)
    }
    var body:some View{
        PropertySection("矩形类型"){
            HStack(spacing:8){ForEach(rectangleTools.prefix(2),id:\.self){typeButton($0)}}
            HStack(spacing:8){ForEach(rectangleTools.suffix(3),id:\.self){typeButton($0)}}
            Toggle("添加尺寸",isOn:option("rectDim",1))
            Toggle("添加构造性直线",isOn:Binding(get:{(f.p["rectGuides"] ?? 0)>0},set:{on in
                if placed{s.rememberSketch()};f.p["rectGuides"]=on ? 1:0
            }))
            if (f.p["rectGuides"] ?? 0)>0{
                Picker("",selection:Binding(get:{f.p["rectGuides"] ?? 1},set:{value in
                    if placed{s.rememberSketch()};f.p["rectGuides"]=value
                })){
                    Text("从边角").tag(1.0);Text("从中点").tag(2.0)
                }.labelsHidden().pickerStyle(.radioGroup).padding(.leading,18)
            }
        }
        if placed{
            PropertySection("现有几何关系"){
                if f.profileIndex==0{
                    Text("水平 × 2     垂直 × 2")
                }else{
                    ForEach(f.relations ?? []){relation in Text(relation.description)}
                }
                Text(s.sketchFreedom==0 ? "完全定义":"欠定义").foregroundStyle(.secondary)
            }
            PropertySection("添加几何关系",open:false){
                if f.profileIndex==0{
                    Button("固定尺寸和位置"){
                        s.rememberSketch();f.rectangleRelations();s.solveDraft();s.endEntity()
                    }
                }
                Button("添加几何关系…"){s.trigger("addRelation")}
            }
        }
        PropertySection("选项"){
            Toggle("作为构造线",isOn:Binding(get:{f.construction},set:{flag in
                var copy=f,meta=copy.detail ?? SketchDetail()
                meta.construction=flag;copy.detail=meta
                if placed{s.rememberSketch()};f=copy
            }))
        }
        if !s.sketchBlank{
            PropertySection("参数"){
                if f.profileIndex==0{
                    Scalar(title:"宽度",value:dimension("w"))
                    Scalar(title:"高度",value:dimension("h"))
                }
                ForEach(0..<4,id:\.self){i in
                    HStack(spacing:6){
                        Text("\(i+1)").foregroundStyle(.secondary)
                        Scalar(title:"X",value:point(i,0),small:true)
                        Scalar(title:"Y",value:point(i,1),small:true)
                    }
                }
            }.disabled(!placed)
            if !(f.contours ?? []).isEmpty{ContourList(s:s,f:f)}
        }
    }
}
