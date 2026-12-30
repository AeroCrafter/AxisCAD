import simd
import Cocoa
import SwiftUI

struct Scalar:View {
    var title:String
    @Binding var value:Double
    var small=false
    var submit:(()->Void)?=nil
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
            .onSubmit{
                guard let x=Double(buffer.replacingOccurrences(of:",",with:".")),x.isFinite,abs(x)<1e6 else{
                    if submit==nil{focused=false}else{NSSound.beep()}
                    return
                }
                focused=false
                submit?()
            }
        }
    }
}
private struct SketchCursorLayer:View{
    @ObservedObject var cursor:SketchCursor
    let draw:(inout GraphicsContext,UV?)->Void
    var body:some View{
        let point=cursor.point
        Canvas{ctx,_ in draw(&ctx,point)}.allowsHitTesting(false)
    }
}

struct SketchView:View {
    @ObservedObject var s:Studio
    @ObservedObject var camera:SketchCamera
    init(s:Studio){self.s=s;self.camera=s.sketchCamera}
    var projection:SketchProjection{camera.projection}
    func projected(_ p:CGPoint)->CGPoint{p.applying(projection.transform)}
    func projected(_ p:Path)->Path{p.applying(projection.transform)}
    @State private var dimensionKey=""
    @State private var input=""
    @State private var netDimension:SketchPick?
    @State private var dimensionPoint=CGPoint.zero
    @FocusState private var editingDimension:Bool
    @State private var started=false
    @State private var controlPoint:Int?
    @State var pointDrag:Int?
    @State var contourDrag:ContourDrag?
    func update(_ p:CGPoint,_ start:CGPoint,_ end:Bool,_ scale:Double,_ mid:CGPoint){
        guard var f=s.draft else{return}
        let mode=Int(f.p["profile"] ?? 0)
        func coord(_ q:CGPoint)->[Double]{
            let grid=s.sketchStep
            return [((q.x-mid.x)/scale/grid).rounded()*grid,((mid.y-q.y)/scale/grid).rounded()*grid]
        }
        var a=coord(start),b=coord(p)
        if mode==0 && s.squareModifier{
            let edge=max(abs(b[0]-a[0]),abs(b[1]-a[1]))
            for i in 0...1{b[i]=a[i]+(b[i]<a[i] ? -edge:edge)}
        }
        if s.slotSizing && mode==6{
            let local=f.localXY(b[0]-f.sketchOffset.x,b[1]-f.sketchOffset.y)
            let radius=hypot(max(abs(local.x)-f.slotHalfLength,0),local.y)
            f.p["d"]=max(0.1,radius*2)
            if s.draft != f{s.draft=f}
            return
        }
        if f.isPointProfile{
            let offset=f.sketchOffset
            a[0]-=offset.x;a[1]-=offset.y;b[0]-=offset.x;b[1]-=offset.y
        }
        let centered=mode==1 || f.p["center"]==1
        if s.sketchBlank{s.sketchBlank=false}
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
        if s.draft != f{s.draft=f}
        if s.sketchFreedom != nil{s.sketchFreedom=nil}
        if end && !(f.relations ?? []).isEmpty{s.solveDraft()}
    }
    func sheet(_ g:inout GraphicsContext,_ size:CGSize,_ f:Feature,scale:Double,mid:CGPoint,inactive:Bool=false){
        let mode=Int(f.p["profile"] ?? 0),ax=Int(f.p["axis"] ?? 0)
        let shiftX=f.basis.isEmpty ? f.p[ax==2 ? "y":"x"] ?? 0:(f.p["du"] ?? 0)
        let shiftY=f.basis.isEmpty ? f.p[ax==0 ? "y":"z"] ?? 0:(f.p["dv"] ?? 0)
        let x=mid.x+shiftX*scale,y=mid.y-shiftY*scale
        func segment(_ a:CGPoint,_ b:CGPoint,_ c:Color){
            var q=Path();q.move(to:projected(a));q.addLine(to:projected(b));g.stroke(q,with:.color(c),lineWidth:1)
        }
        if !inactive {
        drawSketchGrid(&g,size)
        if let preview=s.curves.preview{drawNetwork(preview,&g);return}
        for contour in f.contours ?? []{
            sheet(&g,size,contour.feature(f.basis),scale:scale,mid:mid,inactive:true)
        }
        guard !s.sketchBlank else{drawRectangleStart(&g);return}
        }
        for pin in f.sketchPins ?? []{
            let pos=projected(CGPoint(x:pin.x*scale,y:-pin.y*scale))
            let symbol=Path(ellipseIn:CGRect(x:pos.x-3,y:pos.y-3,width:6,height:6))
            g.fill(symbol,with:.color(blueInk))
        }
        if mode==9{return}
        drawRectangleDetails(f,inactive,&g)
        if let net=f.net{drawNetwork(net,&g,inactive:inactive);return}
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
            if inactive || (mode==0 && f.p["rectDim"]==0) || (mode==1 && f.p["circleDim"]==0){strokeContour(f,projected(path),inactive,&g);return}
            segment(CGPoint(x:rect.minX,y:rect.minY-20),CGPoint(x:rect.maxX,y:rect.minY-20),teal)
            for q in [rect.minX,rect.maxX]{segment(CGPoint(x:q,y:rect.minY-26),CGPoint(x:q,y:rect.minY-4),teal)}
            let txt=mode==1 && f.p["circleDia"]==0 ? "R "+fmt(w/(2*scale)):(mode==1 ? "Ø ":"")+fmt(w/scale)
            g.draw(Text(txt).font(.system(size:14,weight:.medium,design:.monospaced)).foregroundColor(teal),at:projected(CGPoint(x:x,y:rect.minY-33)))
            if mode != 1{g.draw(Text(fmt(h/scale)).font(.system(size:13,design:.monospaced)).foregroundColor(teal),at:projected(CGPoint(x:rect.maxX+23,y:y)))}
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
                for (i,p) in pts.enumerated() where !f.drawnRectangle{
                    let pt=projected(p)
                    g.fill(Path(ellipseIn:CGRect(x:pt.x-4,y:pt.y-4,width:8,height:8)),with:.color(teal))
                    g.draw(Text("\(i+1)").font(.system(size:11)).foregroundColor(infoGray),at:CGPoint(x:pt.x+10,y:pt.y-11))
                }
            }
        }
        strokeContour(f,projected(path),inactive,&g)
        if inactive{return}
        if !f.isPointProfile && !s.adjustment.active && !f.linkedOffset {
            let center=projected(CGPoint(x:x,y:y))
            let marker=Path(ellipseIn:CGRect(x:center.x-3,y:center.y-3,width:6,height:6))
            g.fill(marker,with:.color(.white));g.stroke(marker,with:.color(blueInk),lineWidth:1.3)
        }
        if f.isPointProfile {
            let pts=f.points.map{projected(CGPoint(x:x+$0[0]*scale,y:y-$0[1]*scale))}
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
        let pick=CGPoint(x:(pt.x-mid.x)/scale,y:(mid.y-pt.y)/scale)
        if let net=f.net{
            guard let edge=s.selectCurve(UV(pick),in:net,edgeOnly:true),case .edge(let i)=edge else{s.show("请选择线段或圆弧。");return}
            let c=net.curve(net.edges[i])
            guard c.source==nil else{s.show("曲线片段保留原有参数，暂不支持直接标注曲线长度。");return}
            netDimension=edge
            dimensionKey=c.center==nil ? "netLength":"netRadius"
            input=fmt(c.center==nil ? c.length:c.radius,5);dimensionPoint=pick
            DispatchQueue.main.async{editingDimension=true};return
        }
        if !f.isPointProfile && f.sketchDistance(pick)*scale>18{s.show("请点选要标注的边线或圆弧。");return}
        if f.linkedOffset{s.manager=1;s.treeVisible=true;s.show("在等距关系中更改距离，或选择原始轮廓修改尺寸。");return}
        let mode=Int(f.p["profile"] ?? 0),axis=Int(f.p["axis"] ?? 0)
        let u=f.p[f.basis.isEmpty ? (axis==2 ? "y":"x"):"du"] ?? 0
        let v=f.p[f.basis.isEmpty ? (axis==0 ? "y":"z"):"dv"] ?? 0
        let x=pt.x-mid.x-u*scale,y=mid.y-pt.y-v*scale
        if f.hasRounds,let corners=try? f.cornerGeometry(){
            let q=CGPoint(x:x/scale,y:y/scale)
            if let i=corners.indices.min(by:{corners[$0].arcDistance(q)<corners[$1].arcDistance(q)}),
               corners[i].arcDistance(q)*scale<10{
                dimensionKey="cornerRadius";controlPoint=i;dimensionPoint=CGPoint(x:(pt.x-mid.x)/scale,y:(mid.y-pt.y)/scale);input=fmt(corners[i].radius,5)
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
        dimensionPoint=CGPoint(x:(pt.x-mid.x)/scale,y:(mid.y-pt.y)/scale)
        dimensionKey=key
        DispatchQueue.main.async{editingDimension=true}
    }
    func setDimension(){
        guard let d=Double(input.replacingOccurrences(of:",",with:".")),d.isFinite,d>0,d<1e6,var f=s.draft else{s.notice("尺寸必须大于零且小于 1000000 mm。");return}
        if ["netLength","netRadius"].contains(dimensionKey),let pick=netDimension,var net=f.net{
            do{
                let n=try net.constrain(dimensionKey=="netLength" ? .length:.radius,[pick],goal:d)
                s.rememberSketch();f.net=net;s.draft=f;s.sketchFreedom=n
                dimensionKey="";netDimension=nil;s.show("尺寸已更新")
            }catch{s.notice(error.localizedDescription)}
            return
        }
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
        if f.drawnRectangle{f.p["rectDim"]=1}
        s.rememberSketch();s.draft=f
        dimensionKey="";s.show("尺寸已更新")
    }
    func inputEvent(_ startUV:CGPoint,_ nowUV:CGPoint,_ end:Bool){
        if s.transformEdit != nil{return}
        if s.sketchTool=="sketchPoint"{if end{s.placePin(UV(nowUV))};return}
        let scale=projection.scale,mid=CGPoint.zero
        func local(_ uv:CGPoint)->CGPoint{CGPoint(x:uv.x*scale,y:-uv.y*scale)}
        let first=local(startUV),current=local(nowUV)
        if !dimensionKey.isEmpty{return}
        if s.trimming{s.trimInput(UV(startUV),UV(nowUV),end:end);return}
        if s.pickingLinks{if end{s.linkPick(UV(nowUV))};return}
        if s.sketchTool=="perimeterCircle"{s.perimeterInput(UV(nowUV),commit:end);return}
        if s.drawingAngledRectangle{s.angledRectangle(UV(startUV),UV(nowUV),end:end);return}
        if s.drawingCurve{s.placeCurve(UV(startUV),UV(nowUV),end:end);return}
        if s.adjustment.active{if end{s.pickCorner(current,scale,mid)};return}
        if s.slotSizing {
            update(current,first,end,scale,mid)
            if end{s.slotSizing=false;s.completedPrimitive()}
            return
        }
        if !started {
            started=true
            if !s.smartDimension && !s.sketchTool.isEmpty && s.sketchAnchor==nil{s.rememberSketch()}
        }
        defer{if end{started=false}}
        if s.smartDimension {if end{startDimension(current,scale,mid)};return}
        if s.sketchTool.isEmpty && pointDrag==nil {
            if !end && first==current{s.selectNearestContour(first,scale,mid,centers:true)}
            guard let f=s.draft else{return}
            if f.net != nil{s.networkInput(UV(startUV),UV(nowUV),end:end);return}
            if !f.isPointProfile{dragContour(startUV,nowUV,end);return}
            let o=f.sketchOffset
            let pt=first
            guard f.points.contains(where:{hypot(mid.x+($0[0]+o.x)*scale-pt.x,mid.y-($0[1]+o.y)*scale-pt.y)<10}) else{return}
            if pointDrag==nil{s.rememberSketch()}
        }
        let distance=hypot(current.x-first.x,current.y-first.y)
        guard let f=s.draft else{return}
        let mode=f.profileIndex
        if !f.isPointProfile && s.sketchAnchor==nil && distance<3{
            if end{s.sketchAnchor=startUV;s.show("指定第二点。")}
            return
        }
        let start=local(s.sketchAnchor ?? startUV)
        update(current,start,end,scale,mid)
        if end{
            s.sketchAnchor=nil
            if mode==6{s.slotSizing=true;s.show("移动指针设置槽宽，单击完成。");return}
            if !f.isPointProfile || (mode==5 && s.draft?.points.count==3){s.completedPrimitive()}
            else{s.show("编辑草图 · "+s.planeName)}
        }
    }
    @ViewBuilder func dimensionEditor(_ size:CGSize)->some View{
        if !dimensionKey.isEmpty{
            let position=projection.screen(dimensionPoint)
            HStack(spacing:5){
                Text(["cornerRadius","netRadius"].contains(dimensionKey) ? "R":dimensionKey=="d" ? "Ø":dimensionKey=="span" ? "中心距":"D1")
                TextField("尺寸",text:$input).frame(width:75).focused($editingDimension).onSubmit(setDimension).onExitCommand{dimensionKey=""}
                Text("mm")
                Button(action:setDimension){Image(systemName:"checkmark").foregroundStyle(.green)}
                Button{dimensionKey=""}label:{Image(systemName:"xmark").foregroundStyle(.red)}
            }.buttonStyle(.plain).padding(7).background(barColor).border(lineColor).shadow(radius:4)
            .position(x:max(98,min(size.width-98,position.x)),y:max(25,min(size.height-25,position.y-35)))
        }
    }
    var body:some View{
        GeometryReader{g in
            ZStack(alignment:.top){
                Canvas{ctx,sz in
                    if let f=s.displaySketch{sheet(&ctx,sz,f,scale:projection.scale,mid:.zero);overlayCurves(&ctx)}
                }
                .id(camera.frameNumber)
                .onChange(of:s.sketchTool){_,_ in dimensionKey="";pointDrag=nil;contourDrag=nil;started=false}
                .onChange(of:s.smartDimension){_,v in if !v{dimensionKey=""}}
                .allowsHitTesting(false)
                if (s.drawingCurve && !s.curves.placing.isEmpty) || (s.sketchTool=="perimeterCircle" && s.sketchAnchor != nil){
                    SketchCursorLayer(cursor:s.curves.pointer,draw:drawCursor).id(camera.frameNumber)
                }
                SketchPointer(s:s,point:inputEvent,hover:{point in
                    let scale=projection.scale
                    let q=CGPoint(x:point.x*scale,y:-point.y*scale)
                    if s.drawingAngledRectangle,let anchor=s.sketchAnchor{s.angledRectangle(UV(anchor),UV(point),end:false)}
                    else if s.sketchTool=="perimeterCircle"{s.perimeterInput(UV(point),commit:false)}
                    else if s.drawingCurve && !s.curves.placing.isEmpty{s.curveHover(UV(point))}
                    else if s.slotSizing{update(q,q,false,scale,.zero)}
                    else if let a=s.sketchAnchor,!started{update(q,CGPoint(x:a.x*scale,y:-a.y*scale),false,scale,.zero)}
                }).frame(width:g.size.width,height:g.size.height)
                if !projection.editable {
                    Button("草图接近侧视，点此正视  ⌘8"){s.goView(8)}.padding(.top,50)
                }
                dimensionEditor(g.size)
            }.clipped()
        }
    }
}
