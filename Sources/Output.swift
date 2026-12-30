import Cocoa
import SwiftUI
import UniformTypeIdentifiers
typealias Drawing = [[[Double]]]

func saveURL(_ name:String,_ ext:String)->URL?{
    let p=NSSavePanel()
    p.nameFieldStringValue=name+"."+ext
    if let t=UTType(filenameExtension:ext){p.allowedContentTypes=[t]}
    p.canCreateDirectories=true
    guard p.runModal() == .OK else{return nil}
    return p.url
}
func dxf(_ lines:[[Double]],_ bends:[[Double]]=[])->String{
    var s="0\nSECTION\n2\nHEADER\n9\n$ACADVER\n1\nAC1015\n9\n$INSUNITS\n70\n4\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n"
    for (tag,paths) in [("PROFILE",lines),("BEND",bends)]{
        for a in paths where a.count>=4 && a[0]==0{
            if a.count==6{
                s+="0\nARC\n8\n\(tag)\n10\n\(a[1])\n20\n\(a[2])\n40\n\(a[3])\n50\n\(a[4])\n51\n\(a[5])\n"
            }else if a.count==4{
                s+="0\nCIRCLE\n8\n\(tag)\n10\n\(a[1])\n20\n\(a[2])\n40\n\(a[3])\n"
            }else{
                for i in stride(from:1,to:a.count-2,by:2){
                    s+="0\nLINE\n8\n\(tag)\n10\n\(a[i])\n20\n\(a[i+1])\n11\n\(a[i+2])\n21\n\(a[i+3])\n"
                }
            }
        }
    }
    return s+"0\nENDSEC\n0\nEOF\n"
}
func printViews(_ views:Drawing,_ docTitle:String,_ dim:[Double],_ output:URL,_ properties:DocumentProperties=DocumentProperties())throws{
    var bounds=CGRect(x:0,y:0,width:842,height:595)
    let data=NSMutableData()
    guard let consumer=CGDataConsumer(data:data),let ctx=CGContext(consumer:consumer,mediaBox:&bounds,nil) else{throw StatusError("无法生成 PDF")}
    ctx.beginPDFPage(nil);ctx.setFillColor(NSColor.white.cgColor);ctx.fill(bounds);NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current=NSGraphicsContext(cgContext:ctx,flipped:false)
    let black=rgb("18374B"),accent=rgb("077D74")
    func text(_ s:String,_ x:Double,_ y:Double,_ size:Double=10,_ c:NSColor=rgb("26445B")){
        (s as NSString).draw(at:NSPoint(x:x,y:y),withAttributes:[.font:NSFont.systemFont(ofSize:size,weight:.medium),.foregroundColor:c])
    }
    func line(_ a:CGPoint,_ b:CGPoint,_ c:NSColor){ctx.beginPath();ctx.move(to:a);ctx.addLine(to:b);ctx.setStrokeColor(c.cgColor);ctx.setLineWidth(0.55);ctx.strokePath()}
    ctx.setStrokeColor(black.cgColor);ctx.stroke(bounds.insetBy(dx:18,dy:18),width:1)
    text("AXIS   /   CAD",35,545,15,accent);text(docTitle,174,544,16,black)
    text("正投影    /    mm    /    校核图",640,547,10)
    line(CGPoint(x:18,y:530),CGPoint(x:824,y:530),black)
    let factor=min(305/max(dim[0],dim[1],0.01),157/max(dim[1],dim[2],0.01))
    for (i,paths) in views.prefix(3).enumerated(){
        // First angle puts the right view left of the front and the top
        // view below it. Keep each projection in its own true orientation.
        let left=properties.firstAngle ? i==2:i != 2
        let upper=properties.firstAngle ? i != 0:i==0
        let ox=left ? 222.0:597.0,oy=upper ? 416.0:194.0
        var xs=[Double](),ys=[Double]()
        for p in paths where p.count>=4{
            if p.count==4{xs += [p[1]-p[3],p[1]+p[3]];ys += [p[2]-p[3],p[2]+p[3]]}
            else if p.count==6 {
                // An arc can cross 0°. Only include extrema on the trimmed sweep.
                let start=p[4], end=p[5] < start ? p[5]+360 : p[5]
                func include(_ degrees:Double) {
                    let angle=degrees * .pi / 180
                    xs.append(p[1]+p[3]*cos(angle))
                    ys.append(p[2]+p[3]*sin(angle))
                }
                include(start)
                include(end)
                for angle in stride(from:ceil(start/90)*90,through:end,by:90) { include(angle) }
            }
            else{for j in stride(from:1,to:p.count-1,by:2){xs.append(p[j]);ys.append(p[j+1])}}
        }
        guard let xmin=xs.min(),let xmax=xs.max(),let ymin=ys.min(),let ymax=ys.max() else{continue}
        let w=(xmax-xmin)*factor,h=(ymax-ymin)*factor
        func q(_ x:Double,_ y:Double)->CGPoint{CGPoint(x:ox+(x-(xmin+xmax)/2)*factor,y:oy+(y-(ymin+ymax)/2)*factor)}
        for p in paths where p.count>=4{
            if p[0]>0 && !properties.hiddenLines{continue}
            ctx.setStrokeColor((p[0]>0 ? rgb("879BAA"):black).cgColor);ctx.setLineDash(phase:0,lengths:p[0]>0 ? [3,2]:[]);ctx.setLineWidth(p[0]>0 ? 0.45:0.88)
            ctx.beginPath()
            if p.count==4{ctx.addEllipse(in:CGRect(origin:q(p[1]-p[3],p[2]-p[3]),size:CGSize(width:2*p[3]*factor,height:2*p[3]*factor)))}
            else if p.count==6 {
                ctx.addArc(center:q(p[1],p[2]),radius:p[3]*factor,
                           startAngle:p[4] * .pi / 180,endAngle:p[5] * .pi / 180,clockwise:false)
            }
            else{ctx.move(to:q(p[1],p[2]));for j in stride(from:3,to:p.count-1,by:2){ctx.addLine(to:q(p[j],p[j+1]))}}
            ctx.strokePath()
        }
        ctx.setLineDash(phase:0,lengths:[])
        let y=oy-h/2-13,x=ox+w/2+12
        line(.init(x:ox-w/2,y:y),.init(x:ox+w/2,y:y),accent)
        for x in [ox-w/2,ox+w/2]{line(.init(x:x,y:y-4),.init(x:x,y:y+9),accent)}
        text(fmt(xmax-xmin,properties.lengthDigits),ox-12,y-15,10,accent)
        line(.init(x:x,y:oy-h/2),.init(x:x,y:oy+h/2),accent)
        for yy in [oy-h/2,oy+h/2]{line(.init(x:x-8,y:yy),.init(x:x+4,y:yy),accent)}
        text(fmt(ymax-ymin,properties.lengthDigits),x+5,oy-6,10,accent)
        if properties.viewNames{text(["俯视","正视","右视"][i],ox-186,oy+84,10)}
    }
    let x=properties.firstAngle ? 85.0:460.0,y=properties.firstAngle ? 242.0:464.0
    text("外形尺寸",x,y,14,black)
    for (i,label) in ["X","Y","Z"].enumerated(){
        text(label,x+5,y-34-Double(i*24),12)
        text(fmt(dim[i],properties.lengthDigits)+" mm",x+52,y-34-Double(i*24),12,accent)
    }
    text("孔径、公差与表面要求另行标注。",x,y-124,10)
    text("投影尺寸按模型计算，切勿直接量图下料。",x,y-142,10)
    line(.init(x:18,y:62),.init(x:824,y:62),black)
    text("比例  \(fmt(factor*25.4/72,4)) : 1      /      "+(properties.firstAngle ? "第一角法":"第三角法"),35,34)
    text("A4     /     01",737,34)
    NSGraphicsContext.restoreGraphicsState();ctx.endPDFPage();ctx.closePDF()
    try (data as Data).write(to:output,options:.atomic)
}
extension Studio {
    var visibleSize:[Double]{
        let ps=showing
        if ps.isEmpty{return [0,0,0]}
        return (0..<3).map{ i -> Double in
            let a=ps.map{$0.lo[i]}.min() ?? 0,b=ps.map{$0.hi[i]}.max() ?? 0
            return b-a
        }
    }
    private func exportURL(_ name:String,_ ext:String)->URL?{
        #if AXIS_TEST
        if let auditDestination{return auditDestination}
        #endif
        return saveURL(name,ext)
    }
    func flatExport(_ op:Feature){
        guard let dest=exportURL(basename+"-Flat","dxf") else{return}
        if op.kind=="strip"{
            if doc.features.contains(where:{!$0.skip && $0.target==op.id && $0.kind != "paint"}) && !NSAlert.ask("此图只含折弯表中的孔槽","独立的后续加工未映射。","导出校核图"){return}
            do{try op.stripDXF().write(to:dest,atomically:true,encoding:.utf8);show("已展开，BEND 层不切穿")}catch{notice(error.localizedDescription)}
            return
        }
        let w=op.flatLength,h=op.p["h"] ?? 42,leg=op.p["leg"] ?? 18,ang=op.allowance
        let bend=w/2-leg-ang/2
        var bends=[[0.0,bend,-h/2,bend,h/2]]
        if op.p["bends"]==2{bends.append([0,-bend,-h/2,-bend,h/2])}
        var contour=[[0.0,-w/2,-h/2,w/2,-h/2,w/2,h/2,-w/2,h/2,-w/2,-h/2]]
        var omitted=0
        for f in doc.features where !f.skip && f.target==op.id{
            guard f.kind=="hole",f.p["through"]==1,f.basis.isEmpty,(f.p["axis"] ?? 0)==0,(op.p["axis"] ?? 0)==0 else{omitted+=1;continue}
            let u=(f.p["x"] ?? 0)-(op.p["x"] ?? 0)-(op.p["bends"]==2 ? 0:(leg+ang)/2)
            let v=(f.p["y"] ?? 0)-(op.p["y"] ?? 0),r=(f.p["d"] ?? 4)/2
            let dirs:[Double]=f.p["four"]==1 ? [-1,1]:[0]
            for sx in dirs{for sy in dirs{
                let x=u+sx*(f.p["px"] ?? 0)/2,y=v+sy*(f.p["py"] ?? 0)/2
                if abs(x)+r<=w/2 && abs(y)+r<=h/2{contour.append([0,x,y,r])}else{omitted+=1}
            }}
            if (f.p["head"] ?? 0)>0{omitted+=1}
        }
        if omitted>0 && !NSAlert.ask("此展开图会省略 \(omitted) 处后续加工","仅保留基本折弯轮廓、折线和可映射的底面通孔。请核对开料图。","导出参考图"){return}
        do{try dxf(contour,bends).write(to:dest,atomically:true,encoding:.utf8);show("展开图已保存 · BEND 图层不可切穿")}catch{notice(error.localizedDescription)}
    }
    func export(_ kind:String,to destination:URL?=nil){
        let ps=showing
        guard !ps.isEmpty else{notice("没有可见几何");return}
        if kind=="bom" {
            guard let dst=exportURL(basename+"-BOM","csv") else{return}
            var rows="\u{feff}序号,名称,数量,外形_mm,颜色,实体数\r\n"
            for (i,v) in ps.enumerated(){
                let title=v.name.replacingOccurrences(of:"\"",with:"\"\"")
                rows+="\(i+1),\"\(title)\",1,\"\(v.dims)\",\(v.color),\(v.surf["solids"] ?? 0)\r\n"
            }
            do{try rows.write(to:dst,atomically:true,encoding:.utf8);show("已保存可见几何体清单")}catch{notice(error.localizedDescription)}
            return
        }
        if kind=="drawing"{projectViews(wholeModel:false);return}
        let keys=ps.map{$0.id}
        let ext=kind=="assembly" ? "step":kind
        guard let dest=destination ?? exportURL(basename+(kind=="assembly" ? "-Assembly":""),ext) else{return}
        let tempFile=temp.appendingPathComponent(UUID().uuidString+"."+ext)
        run(["action":"export","keys":keys,"format":kind,"name":basename,"file":tempFile.path],"写入可见几何并检查文件…"){[self] r in
            do{
                defer{try? FileManager.default.removeItem(at:tempFile)}
                try Data(contentsOf:tempFile).write(to:dest,options:.atomic)
                let note=(r["verified"] as? Int).map{"已回读 \($0) 个实体 · "} ?? "已导出 "
                show(note+dest.lastPathComponent)
                #if AXIS_TEST
                if self.auditDestination != nil{return}
                #endif
                NSWorkspace.shared.activateFileViewerSelecting([dest])
            }catch{notice(error.localizedDescription)}
        }
    }
}
