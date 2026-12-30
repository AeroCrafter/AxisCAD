import AppKit
import SwiftUI
import SceneKit
import UniformTypeIdentifiers

extension OrbitView {
    func drawPartAnnotations(){
        guard let s=studio,!s.sketching,s.showMarks,let items=s.doc.marks else{return}
        let projection=self.projection
        let ink=rgb("183D68")
        let style:[NSAttributedString.Key:Any]=[.font:NSFont.systemFont(ofSize:12.5,weight:.medium),.foregroundColor:ink]
        func stroke(_ a:CGPoint,_ b:CGPoint,_ arrow:Bool=false){
            let p=NSBezierPath()
            p.move(to:a);p.line(to:b);ink.setStroke();p.lineWidth=1.1;p.stroke()
            if arrow {
                let direction=atan2(b.y-a.y,b.x-a.x)
                let triangle=NSBezierPath();triangle.move(to:b)
                for angle in [direction-0.30,direction+0.30]{
                    triangle.line(to:CGPoint(x:b.x-8*cos(angle),y:b.y-8*sin(angle)))
                }
                triangle.close();ink.setFill();triangle.fill()
            }
        }
        var busy=[CGRect]()
        for item in items where !item.hidden{
            guard let part=renderMemo[item.body],let node=partNodes[part.id] else{continue}
            let pos=node.position
            let shift=SIMD3<Double>(pos.x,pos.y,pos.z)
            let text=item.label(in:part) as NSString
            let size=text.size(withAttributes:style)
            func label(_ a:CGPoint,_ boxed:Bool=false){
                let box=CGRect(x:a.x-size.width/2-5,y:a.y-size.height/2-3,width:size.width+10,height:size.height+6)
                let shape=item.kind=="balloon" ? NSBezierPath(ovalIn:box):NSBezierPath(rect:box)
                NSColor.white.withAlphaComponent(0.94).setFill();shape.fill()
                if boxed{ink.setStroke();shape.lineWidth=1;shape.stroke()}
                text.draw(at:CGPoint(x:a.x-size.width/2,y:a.y-size.height/2),withAttributes:style)
                busy.append(box)
            }
            if let axis=item.axis{
                let a=part.lo,b=part.hi
                var u=SIMD3(a[0],a[1],a[2])
                if axis==1{u.x=b[0]}
                var v=u;v[axis]=b[axis]
                let p=projection.project(u+shift),q=projection.project(v+shift)
                let center=projection.project(SIMD3((a[0]+b[0])/2,(a[1]+b[1])/2,(a[2]+b[2])/2)+shift)
                let distance=hypot(q.x-p.x,q.y-p.y);if distance<0.1{continue}
                var nx=(q.y-p.y)/distance,ny=(p.x-q.x)/distance
                if (center.x-p.x)*nx+(center.y-p.y)*ny>0 {nx = -nx;ny = -ny}
                func extend(_ r:CGPoint,_ amount:CGFloat)->CGPoint{CGPoint(x:r.x+nx*amount,y:r.y+ny*amount)}
                stroke(extend(p,3),extend(p,38));stroke(extend(q,3),extend(q,38))
                let p1=extend(p,32),q1=extend(q,32)
                var centerLine=CGPoint(x:(p1.x+q1.x)/2,y:(p1.y+q1.y)/2)
                stroke(centerLine,p1,true);stroke(centerLine,q1,true)
                if distance<size.width+24{centerLine=extend(centerLine,18)}
                label(centerLine)
            }else{
                let p=projection.project(item.anchor(in:part)+shift)
                let side:CGFloat=p.x>bounds.width*0.62 ? -1:1
                var center=CGPoint(x:min(bounds.width-size.width/2-12,max(size.width/2+12,p.x+side*(66+size.width/2))),
                                   y:min(bounds.height-44,max(25,p.y+62)))
                let dy:CGFloat=center.y>bounds.midY ? -26:26
                for _ in 0..<16 where busy.contains(where:{$0.insetBy(dx:-7,dy:-5).contains(center)}){
                    center.y+=dy
                }
                let elbow=CGPoint(x:center.x-side*(size.width/2+25),y:center.y)
                stroke(elbow,p,true);stroke(elbow,center)
                label(center,["datumTag","balloon"].contains(item.kind))
            }
        }
    }
    func showFacets(_ node:SCNNode,enabled:Bool){
        let key="AxisCAD.Facets"
        let existing=node.childNode(withName:key,recursively:false)
        guard enabled,let body=node.geometry else{existing?.removeFromParentNode();return}
        guard existing==nil,let geo=body.copy() as? SCNGeometry else{return}
        let pen=SCNMaterial();pen.fillMode = .lines;pen.lightingModel = .constant
        pen.diffuse.contents=rgb("014D82");pen.writesToDepthBuffer=false;pen.isDoubleSided=true
        geo.materials=[pen];let overlay=SCNNode(geometry:geo);overlay.name=key;overlay.renderingOrder=45
        overlay.castsShadow=false
        overlay.position=cameraNode.convertVector(SCNVector3(0,0,radius*0.0005),to:nil)
        node.addChildNode(overlay)
    }
}
extension Studio{
    func exportLabeledView(){
        guard let stage=orbit,!parts.isEmpty else{notice("请先打开零件。");return}
        func save(_ file:URL){
            var bounds=stage.bounds
            let pixels=stage.snapshot()
            let stream=NSMutableData()
            guard let consumer=CGDataConsumer(data:stream),
                  let context=CGContext(consumer:consumer,mediaBox:&bounds,nil) else{
                notice("无法生成 PDF。");return
            }
            context.beginPDFPage(nil)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current=NSGraphicsContext(cgContext:context,flipped:false)
            pixels.draw(in:bounds);stage.drawPartAnnotations()
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage();context.closePDF()
            do{try (stream as Data).write(to:file,options:.atomic);show("已输出当前标注视图 · "+file.lastPathComponent)}
            catch{notice(error.localizedDescription)}
        }
        #if AXIS_TEST
        if let file=auditDestination{save(file);return}
        #endif
        let prompt=NSSavePanel()
        prompt.nameFieldStringValue=basename+" 3D 视图.pdf"
        prompt.allowedContentTypes=[.pdf]
        if prompt.runModal() == .OK,let out=prompt.url{save(out)}
    }
}
struct DimensionManager:View {
    @ObservedObject var s:Studio
    var body:some View{
        ScrollView{
            VStack(alignment:.leading,spacing:7){
                Caption("DimXpert")
                Button("包围框尺寸"){s.trigger("boxDims")}
                Toggle("显示注解",isOn:$s.showMarks)
                ForEach(s.doc.marks ?? []){mark in
                    let piece=s.parts.first{$0.id==mark.body}
                    HStack(spacing:5){
                        Button{s.editMark(mark.id)}label:{Image(systemName:mark.hidden ? "eye.slash":"eye")}
                            .buttonStyle(.plain).help("显示或隐藏注解")
                        Text(tool(mark.kind).title+" · "+(piece.map{mark.label(in:$0)} ?? "缺少参考")).lineLimit(2)
                        Spacer()
                        Button{s.editMark(mark.id,delete:true)}label:{Image(systemName:"xmark")}.buttonStyle(.plain).help("删除")
                    }.padding(.vertical,3)
                }
                Divider()
                Caption("3D 视图")
                Button("捕获 3D 视图"){s.capturePartView()}
                ForEach(s.doc.views3D ?? []){item in
                    HStack{
                        Button{s.presentPartView(item)}label:{
                            HStack{CommandIcon(id:"capture3D",size:16);Text(item.name+" · "+item.configuration)}
                        }.buttonStyle(.plain).help("恢复视角和显示状态")
                        Spacer()
                        Button{
                            var next=s.doc;next.views3D?.removeAll{$0.id==item.id}
                            if next.views3D?.isEmpty==true{next.views3D=nil}
                            s.rebuild(next){s.manager=4}
                        }label:{Image(systemName:"xmark")}.buttonStyle(.plain).help("删除视图")
                    }
                }
                Divider()
                Button("发布当前视图到 PDF…"){s.exportLabeledView()}
            }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
        }.font(.system(size:12)).controlSize(.small)
    }
}
