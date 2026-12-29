import simd
import Cocoa
import SwiftUI

struct Scalar:View {
    var title:String
    @Binding var value:Double
    var small=false
    @State private var buffer=""
    @FocusState private var focused:Bool
    var body:some View{
        HStack(spacing:5){
            if !title.isEmpty{Text(title).font(.system(size:12)).foregroundColor(infoGray).lineLimit(1);Spacer(minLength:1)}
            TextField("",text:Binding(get:{focused ? buffer:fmt(value,5)},set:{t in
                buffer=t
                if let x=Double(t.replacingOccurrences(of:",",with:".")),x.isFinite,abs(x)<1e6{value=x}
            }))
            .font(.system(size:12,design:.monospaced)).multilineTextAlignment(.trailing)
            .textFieldStyle(.plain).frame(minWidth:30,maxWidth:small ? .infinity:94)
            .padding(.vertical,5).padding(.horizontal,6)
            .background(.white,in:RoundedRectangle(cornerRadius:5))
            .overlay(RoundedRectangle(cornerRadius:5).stroke(focused ? teal:Color.gray.opacity(0.23)))
            .focused($focused).onChange(of:focused){_,v in if v{buffer=fmt(value,5)}}
            .onSubmit{focused=false}
        }
    }
}
struct SketchView:View {
    @ObservedObject var s:Studio
    var zoom:Double{get{s.sketchZoom} nonmutating set{s.sketchZoom=newValue}}
    @State private var dimensionKey=""
    @State private var input=""
    @State private var dimensionPoint=CGPoint.zero
    @FocusState private var editingDimension:Bool
    @State private var started=false
    @State private var controlPoint:Int?
    @State private var reference=Path()
    var snap:Bool{s.snap}
    @State var pointDrag:Int?
    func update(_ p:CGPoint,_ start:CGPoint,_ end:Bool,_ scale:Double,_ mid:CGPoint){
        guard var f=s.draft else{return}
        let mode=Int(f.p["profile"] ?? 0)
        func coord(_ q:CGPoint)->[Double]{
            let grid=snap ? 1.0:0.01
            return [((q.x-mid.x)/scale/grid).rounded()*grid,((mid.y-q.y)/scale/grid).rounded()*grid]
        }
        var a=coord(start),b=coord(p)
        if s.slotSizing && mode==6{
            let local=f.localXY(b[0]-f.sketchOffset.x,b[1]-f.sketchOffset.y)
            let radius=hypot(max(abs(local.x)-f.slotHalfLength,0),local.y)
            f.p["d"]=max(0.1,radius*2)
            s.draft=f
            return
        }
        if f.isPointProfile{
            let offset=f.sketchOffset
            a[0]-=offset.x;a[1]-=offset.y;b[0]-=offset.x;b[1]-=offset.y
        }
        let centered=mode==1 || f.p["center"]==1
        s.sketchBlank=false
        if f.isPointProfile {
            if pointDrag==nil {
                pointDrag=f.points.firstIndex(where:{hypot($0[0]-a[0],$0[1]-a[1])*scale<10}) ?? f.points.count
            }
            let i=pointDrag!
            if i<f.points.count{f.points[i]=b}else if mode != 5 || i<3{f.points.append(b)}
            if end{pointDrag=nil}
        }else{
            if f.basis.isEmpty{
                let ax=Int(f.p["axis"] ?? 0),h=ax==2 ? "y":"x",v=ax==0 ? "y":"z"
                f.p[h]=centered ? a[0]:(a[0]+b[0])/2;f.p[v]=centered ? a[1]:(a[1]+b[1])/2
            }else{f.p["du"]=centered ? a[0]:(a[0]+b[0])/2;f.p["dv"]=centered ? a[1]:(a[1]+b[1])/2}
            if mode==6 || mode==7{
                let dx=b[0]-a[0],dy=b[1]-a[1]
                f.p["rotation"]=atan2(dy,dx)*180 / .pi
                if mode==6{f.p["span"]=max(0.1,hypot(dx,dy)*(centered ? 2:1))}
                else{f.p["d"]=max(0.1,2*hypot(dx,dy))}
            }else if mode==1 {f.p["d"]=max(0.1,hypot(b[0]-a[0],b[1]-a[1])*2)}
            else{f.p["w"]=max(0.1,abs(b[0]-a[0])*(centered ? 2:1));f.p["h"]=max(0.1,abs(b[1]-a[1])*(centered ? 2:1))}
        }
        s.draft=f;s.sketchFreedom=nil
        if end && !(f.relations ?? []).isEmpty{s.solveDraft()}
    }
    func sheet(_ g:inout GraphicsContext,_ size:CGSize,_ f:Feature,scale:Double,mid:CGPoint,inactive:Bool=false){
        let mode=Int(f.p["profile"] ?? 0),ax=Int(f.p["axis"] ?? 0)
        let shiftX=f.basis.isEmpty ? f.p[ax==2 ? "y":"x"] ?? 0:(f.p["du"] ?? 0)
        let shiftY=f.basis.isEmpty ? f.p[ax==0 ? "y":"z"] ?? 0:(f.p["dv"] ?? 0)
        let x=mid.x+shiftX*scale,y=mid.y-shiftY*scale
        func segment(_ a:CGPoint,_ b:CGPoint,_ c:Color){
            var q=Path();q.move(to:a);q.addLine(to:b);g.stroke(q,with:.color(c),lineWidth:1)
        }
        if !inactive {
        let pitch=scale*(scale<3 ? 10:5)
        var grid=Path()
        for xx in stride(from:mid.x.truncatingRemainder(dividingBy:pitch),to:size.width,by:pitch){
            grid.move(to:CGPoint(x:xx,y:0));grid.addLine(to:CGPoint(x:xx,y:size.height))
        }
        for yy in stride(from:mid.y.truncatingRemainder(dividingBy:pitch),to:size.height,by:pitch){
            grid.move(to:CGPoint(x:0,y:yy));grid.addLine(to:CGPoint(x:size.width,y:yy))
        }
        if s.grid {g.stroke(grid,with:.color(.gray.opacity(0.14)),lineWidth:0.65)}
        segment(CGPoint(x:0,y:mid.y),CGPoint(x:size.width,y:mid.y),.red.opacity(0.4))
        segment(CGPoint(x:mid.x,y:0),CGPoint(x:mid.x,y:size.height),teal.opacity(0.48))
        for contour in f.contours ?? []{
            sheet(&g,size,contour.feature(f.basis),scale:scale,mid:mid,inactive:true)
        }
        guard !s.sketchBlank else{return}
        }
        let w=(mode==1 ? f.p["d"] ?? 20:f.p["w"] ?? 45)*scale,h=mode==1 ? w:(f.p["h"] ?? 28)*scale
        let rect=CGRect(x:x-w/2,y:y-h/2,width:w,height:h)
        var path=Path()
        let marked = !inactive && s.adjustment.rounding
        if (f.hasRounds || marked),let corners=try? f.cornerGeometry(){
            drawCorners(f,corners,center:CGPoint(x:x,y:y),scale:scale,marked:marked,inactive:inactive,path:&path,g:&g)
        }else if mode==6 || mode==7{
            drawProfile(f,inactive,CGPoint(x:x,y:y),scale,&path,&g)
        }else if mode<3{
            if mode==0{path.addRect(rect)}else{path.addEllipse(in:rect)}
            if inactive{strokeContour(f,path,inactive,&g);return}
            segment(CGPoint(x:rect.minX,y:rect.minY-20),CGPoint(x:rect.maxX,y:rect.minY-20),teal)
            for q in [rect.minX,rect.maxX]{segment(CGPoint(x:q,y:rect.minY-26),CGPoint(x:q,y:rect.minY-4),teal)}
            let txt=(mode==1 ? "Ø ":"")+fmt(w/scale)
            g.draw(Text(txt).font(.system(size:14,weight:.medium,design:.monospaced)).foregroundColor(teal),at:CGPoint(x:x,y:rect.minY-33))
            if mode != 1{g.draw(Text(fmt(h/scale)).font(.system(size:13,design:.monospaced)).foregroundColor(teal),at:CGPoint(x:rect.maxX+23,y:y))}
        }else{
            let pts=f.points.map{CGPoint(x:x+$0[0]*scale,y:y-$0[1]*scale)}
            if let a=pts.first{
                path.move(to:a)
                if mode==4 && pts.count>2{
                    let n=pts.count
                    for i in 0..<n{
                        let a=pts[(i+n-1)%n],b=pts[i],c=pts[(i+1)%n],d=pts[(i+2)%n]
                        path.addCurve(to:c,control1:CGPoint(x:b.x+(c.x-a.x)/6,y:b.y+(c.y-a.y)/6),control2:CGPoint(x:c.x-(d.x-b.x)/6,y:c.y-(d.y-b.y)/6))
                    }
                }else if mode==5 && pts.count==3{
                    let u=pts[1],v=pts[2]
                    let k=2*(a.x*(u.y-v.y)+u.x*(v.y-a.y)+v.x*(a.y-u.y))
                    func mag(_ p:CGPoint)->Double{p.x*p.x+p.y*p.y}
                    if abs(k)>0.01{
                        let cx=(mag(a)*(u.y-v.y)+mag(u)*(v.y-a.y)+mag(v)*(a.y-u.y))/k
                        let cy=(mag(a)*(v.x-u.x)+mag(u)*(a.x-v.x)+mag(v)*(u.x-a.x))/k
                        path.addArc(center:CGPoint(x:cx,y:cy),radius:hypot(a.x-cx,a.y-cy),startAngle:.radians(atan2(a.y-cy,a.x-cx)),endAngle:.radians(atan2(v.y-cy,v.x-cx)),clockwise:k<0)
                    }
                }else{for p in pts.dropFirst(){path.addLine(to:p)}}
                if pts.count>=3{path.closeSubpath()}
                for (i,pt) in pts.enumerated(){
                    g.fill(Path(ellipseIn:CGRect(x:pt.x-4,y:pt.y-4,width:8,height:8)),with:.color(teal))
                    g.draw(Text("\(i+1)").font(.system(size:11)).foregroundColor(infoGray),at:CGPoint(x:pt.x+10,y:pt.y-11))
                }
            }
        }
        strokeContour(f,path,inactive,&g)
        if inactive{return}
        if f.isPointProfile {
            let pts=f.points.map{CGPoint(x:x+$0[0]*scale,y:y-$0[1]*scale)}
            var blocked=pts.map{CGRect(x:$0.x-6,y:$0.y-20,width:30,height:28)}
            let bounds=CGRect(origin:.zero,size:size).insetBy(dx:4,dy:4)
            for r in f.relations ?? [] where [3,4,5,9].contains(r.type) && pts.indices.contains(r.a) && pts.indices.contains(r.b) {
                let a=pts[r.a],b=pts[r.b],dx=b.x-a.x,dy=b.y-a.y,len=max(1,hypot(dx,dy))
                let text=Text(fmt(r.goal)+(r.type==9 ? "°":"")).font(.system(size:13,weight:.bold,design:.monospaced)).foregroundColor(teal)
                let label=g.resolve(text)
                let w=label.measure(in:size).width+12
                for t in [21.0,-21,47,-47,73,-73] {
                    let pos=CGPoint(x:(a.x+b.x)/2-t*dy/len,y:(a.y+b.y)/2+t*dx/len)
                    let box=CGRect(x:pos.x-w/2,y:pos.y-10,width:w,height:20)
                    guard bounds.contains(box), !blocked.contains(where:{$0.intersects(box)}) else{continue}
                    blocked.append(box.insetBy(dx:-2,dy:-2))
                    let shape=Path(roundedRect:box,cornerRadius:6)
                    g.fill(shape,with:.color(.white))
                    g.stroke(shape,with:.color(teal.opacity(0.36)))
                    g.draw(label,at:pos)
                    break
                }
            }
        }
    }
    func startDimension(_ pt:CGPoint,_ scale:Double,_ mid:CGPoint){
        s.selectNearestContour(pt,scale,mid)
        guard let f=s.draft,!s.sketchBlank else{return}
        if f.linkedOffset{s.manager=1;s.treeVisible=true;s.show("在等距关系中更改距离，或选择原始轮廓修改尺寸。");return}
        let mode=Int(f.p["profile"] ?? 0),axis=Int(f.p["axis"] ?? 0)
        let u=f.p[f.basis.isEmpty ? (axis==2 ? "y":"x"):"du"] ?? 0
        let v=f.p[f.basis.isEmpty ? (axis==0 ? "y":"z"):"dv"] ?? 0
        let x=pt.x-mid.x-u*scale,y=mid.y-pt.y-v*scale
        if f.hasRounds,let corners=try? f.cornerGeometry(){
            let q=CGPoint(x:x/scale,y:y/scale)
            if let i=corners.indices.min(by:{corners[$0].arcDistance(q)<corners[$1].arcDistance(q)}),
               corners[i].arcDistance(q)*scale<10{
                dimensionKey="cornerRadius";controlPoint=i;dimensionPoint=pt;input=fmt(corners[i].radius,5)
                DispatchQueue.main.async{editingDimension=true};return
            }
        }
        var key="d"
        if mode==0 || mode==2{
            let dx=abs(abs(x)-(f.p["w"] ?? 45)*scale/2)
            let dy=abs(abs(y)-(f.p["h"] ?? 28)*scale/2)
            key=dy<dx ? "w":"h"
        }
        if mode==6 {
            let pt=f.localXY(x/scale,y/scale)
            key=abs(pt.x)<=f.slotHalfLength ? "span":"d"
        }
        if f.isPointProfile {
            guard mode==3,f.points.count>=3 else{s.trigger("dim");return}
            var distance=Double.infinity,index=0
            for i in f.points.indices{
                let a=f.points[i],b=f.points[(i+1)%f.points.count]
                let dx=b[0]-a[0],dy=b[1]-a[1],vx=x/scale-a[0],vy=y/scale-a[1]
                let t=max(0,min(1,(vx*dx+vy*dy)/max(1e-12,dx*dx+dy*dy)))
                let d=hypot(vx-dx*t,vy-dy*t)
                if d<distance{distance=d;index=i}
            }
            let a=f.points[index],b=f.points[(index+1)%f.points.count]
            input=fmt(hypot(b[0]-a[0],b[1]-a[1]),5)
            key="segment";controlPoint=index
        }else{input=fmt(f.p[key] ?? 0,5)}
        dimensionPoint=pt
        dimensionKey=key
        DispatchQueue.main.async{editingDimension=true}
    }
    func setDimension(){
        guard let d=Double(input.replacingOccurrences(of:",",with:".")),d.isFinite,d>0,d<1e6,var f=s.draft else{s.notice("尺寸必须大于零且小于 1000000 mm。");return}
        if dimensionKey=="cornerRadius",let i=controlPoint, var data=f.detail,data.radii[i] != nil{
            if data.individual{data.radii[i]=d}else{data.radii=data.radii.mapValues{_ in d}}
            f.detail=data
        }else if dimensionKey=="segment",let i=controlPoint,f.points.indices.contains(i){
            let j=(i+1)%f.points.count
            var relations=f.relations ?? []
            if let k=relations.firstIndex(where:{$0.a==i && $0.b==j && [3,4,5].contains($0.type)}){
                relations[k].goal=relations[k].goal<0 ? -d:d
            }else{relations.append(Relation(type:3,a:i,b:j,goal:d))}
            f.relations=relations
            do {s.sketchFreedom=try f.solveSketch()}catch{s.notice(error.localizedDescription);return}
        }else{f.p[dimensionKey]=d}
        do{try f.resolveOffsets()}catch{s.notice(error.localizedDescription);return}
        s.rememberSketch();s.draft=f
        dimensionKey="";s.show("尺寸已更新")
    }
    func inputEvent(_ first:CGPoint,_ current:CGPoint,_ end:Bool,_ scale:Double,_ mid:CGPoint){
        if !dimensionKey.isEmpty{return}
        if s.adjustment.active{if end{s.pickCorner(current,scale,mid)};return}
        if s.slotSizing {
            update(current,first,end,scale,mid)
            if end{s.slotSizing=false;s.sketchTool="";s.show("直槽口已完成")}
            return
        }
        if !started {
            started=true
            if !s.smartDimension && !s.sketchTool.isEmpty && s.sketchAnchor==nil{s.rememberSketch()}
        }
        defer{if end{started=false}}
        if s.smartDimension {if end{startDimension(current,scale,mid)};return}
        if s.sketchTool.isEmpty && pointDrag==nil {
            if !end{s.selectNearestContour(first,scale,mid)}
            guard let f=s.draft,f.isPointProfile else{return}
            let o=f.sketchOffset
            let pt=first
            guard f.points.contains(where:{hypot(mid.x+($0[0]+o.x)*scale-pt.x,mid.y-($0[1]+o.y)*scale-pt.y)<10}) else{return}
            if pointDrag==nil{s.rememberSketch()}
        }
        let distance=hypot(current.x-first.x,current.y-first.y)
        guard let f=s.draft else{return}
        let mode=f.profileIndex
        if !f.isPointProfile && s.sketchAnchor==nil && distance<3{
            if end{s.sketchAnchor=first;s.show("指定第二点。")}
            return
        }
        let start=s.sketchAnchor ?? first
        update(current,start,end,scale,mid)
        if end{
            s.sketchAnchor=nil
            if mode==6{s.slotSizing=true;s.show("移动指针设置槽宽，单击完成。");return}
            if !f.isPointProfile || (mode==5 && s.draft?.points.count==3){s.sketchTool=""}
            s.show("编辑草图 · "+s.planeName)
        }
    }
    @ViewBuilder func dimensionEditor(_ size:CGSize)->some View{
        if !dimensionKey.isEmpty{
            HStack(spacing:5){
                Text(dimensionKey=="cornerRadius" ? "R":dimensionKey=="d" ? "Ø":dimensionKey=="span" ? "中心距":"D1")
                TextField("尺寸",text:$input).frame(width:75).focused($editingDimension).onSubmit(setDimension).onExitCommand{dimensionKey=""}
                Text("mm")
                Button(action:setDimension){Image(systemName:"checkmark").foregroundStyle(.green)}
                Button{dimensionKey=""}label:{Image(systemName:"xmark").foregroundStyle(.red)}
            }.buttonStyle(.plain).padding(7).background(barColor).border(lineColor).shadow(radius:4)
            .position(x:max(98,min(size.width-98,dimensionPoint.x)),y:max(25,min(size.height-25,dimensionPoint.y-35)))
        }
    }
    var body:some View{
        GeometryReader{g in
            let scale=max(0.1,min(g.size.width/144,g.size.height/118)*zoom)
            let mid=CGPoint(x:g.size.width/2,y:g.size.height/2)
            ZStack(alignment:.top){
                LinearGradient(colors:[Color(nsColor:rgb("DCE6F1")),.white],startPoint:.top,endPoint:.bottom)
                Canvas{ctx,sz in
                    ctx.stroke(reference,with:.color(.gray.opacity(0.65)),lineWidth:1)
                    if let f=s.displaySketch{sheet(&ctx,sz,f,scale:scale,mid:mid)}
                }
                .onChange(of:s.sketchTool){_,_ in dimensionKey="";pointDrag=nil;started=false}
                .onChange(of:s.smartDimension){_,v in if !v{dimensionKey=""}}
                .onChange(of:scale,initial:true){_,_ in reference=s.projectEdges(scale,mid)}
                .onChange(of:mid){_,_ in reference=s.projectEdges(scale,mid)}
                .onChange(of:s.planeName){_,_ in reference=s.projectEdges(scale,mid)}
                .allowsHitTesting(false)
                SketchPointer(s:s,point:{a,b,end in
                    inputEvent(a,b,end,scale,mid)
                },hover:{point in
                    if s.slotSizing{update(point,point,false,scale,mid)}
                    else if let a=s.sketchAnchor,!started{update(point,a,false,scale,mid)}
                }).frame(width:g.size.width,height:g.size.height)
                if s.ribbonVisible {
                    HStack(spacing:7){
                        Text(s.planeName)
                        Divider().frame(height:16)
                        Toggle("捕捉",isOn:$s.snap).toggleStyle(.checkbox)
                        Button("−"){zoom=max(0.05,zoom/1.4)};Button("＋"){zoom=min(40,zoom*1.4)}
                        Button(s.adjustment.active ? "确定":"退出草图"){s.apply()}
                    }.padding(6).background(.white.opacity(0.85)).border(lineColor).padding(.top,5).font(.callout)
                }
                AcceptCancel(s:s,corner:true).frame(maxWidth:.infinity,alignment:.trailing).padding(5)
                dimensionEditor(g.size)
            }.clipped()
        }.padding(.trailing,30)
    }
}

extension Studio {
    // Orthogonal reference edges from the displayed part, in the same U/V frame as OCCT.
    func projectEdges(_ scale:Double,_ mid:CGPoint)->Path{
        var path=Path()
        guard let f=draft else{return path}
        let ax=Int(f.p["axis"] ?? 0)
        var u=ax==2 ? SIMD3<Double>(0,1,0):SIMD3(1,0,0)
        var v=ax==0 ? SIMD3<Double>(0,1,0):SIMD3(0,0,1)
        var origin=SIMD3<Double>.zero
        let b=f.basis
        if b.count==9{
            origin=SIMD3(b[0],b[1],b[2])
            u=SIMD3(b[3],b[4],b[5]);v=SIMD3(b[6],b[7],b[8])
        }
        for piece in showing where f.target.isEmpty || piece.id==f.target {
            guard let data=piece.surf["lines"] as? Data else{continue}
            data.withUnsafeBytes{raw in
                for i in stride(from:0,to:raw.count-11,by:12){
                    let q=raw.loadUnaligned(fromByteOffset:i,as:SIMD3Packed.self)
                    let point=SIMD3(Double(q.x),Double(q.y),Double(q.z))-origin
                    let p=CGPoint(x:mid.x+simd_dot(u,point)*scale,y:mid.y-simd_dot(v,point)*scale)
                    if i%24==0{path.move(to:p)}else{path.addLine(to:p)}
                }
            }
        }
        return path
    }
}
