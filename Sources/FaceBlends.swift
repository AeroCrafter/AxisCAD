import AppKit
import SwiftUI
import SceneKit

enum FilletMode:Int,CaseIterable{
    case constant,variable,faces,full
    var title:String{["等半径","变半径","面圆角","完整圆角"][rawValue]}
}
extension Feature{
    var faceBlend:Bool{kind=="fillet" && (p["blendStyle"] ?? 0)>0}
    var fullRound:Bool{faceBlend && p["blendStyle"]==2}
    var filletMode:FilletMode{fullRound ? .full : faceBlend ? .faces : variableBlend ? .variable : .constant}
    var blendSides:[String]{fullRound ? ["sideA","middleFace","sideB"]:["sideA","sideB"]}
    func blendIndex(_ key:String)->Int{Int(exactly:p[key] ?? -1) ?? -1}
    var missingSide:String?{blendSides.first{blendIndex($0)<0}}
    func sideTitle(_ key:String)->String{
        if key=="middleFace"{return "中心面组"}
        return (fullRound ? "侧面面组 ":"面组 ")+(key=="sideA" ? "1":"2")
    }
    func switchFilletMode(_ mode:FilletMode)->Feature{
        var op=self
        if op.filletMode==mode{return op}
        if mode == .full || mode == .faces{
            let first=faceBlend ? blendIndex("sideA"):blendIndex("face")
            op.clearEdges();op.p["edges"]=0;op.p["variable"]=nil;op.blendPoints=nil
            op.p["blendStyle"]=mode == .full ? 2:1
            op.p["sideA"]=Double(first)
            op.p["middleFace"]=nil;op.p["sideB"]=nil
            op.shapeLinks=nil
        }else{
            if op.faceBlend{op.p["edges"]=0;op.shapeLinks=nil}
            for key in ["sideA","sideB","middleFace","blendStyle"]{op.p[key]=nil}
            op.p["variable"]=mode == .variable ? 1:0
            if mode == .variable{
                op.p["edges"]=0;op.p["r2"]=op.p["r2"] ?? 2
            }
        }
        return op
    }
}

extension Studio{
    func changeFilletMode(_ mode:FilletMode){
        guard let f=draft,f.kind=="fillet",mode != f.filletMode else{return}
        if f.hasExtraEdges && mode == .variable{show("变半径圆角只支持单条边，请先移除其他边。");return}
        let next=f.switchFilletMode(mode)
        edgeSetSnapshot=next.faceBlend ? f:nil
        blendFaceSlot=next.faceBlend ? next.missingSide:nil
        previewMesh=nil;draft=next
        if let slot=blendFaceSlot{show("请选择"+next.sideTitle(slot))}else{show(mode.title)}
    }
    func selectBlendSide(_ key:String,clear:Bool=false){
        guard var f=draft,f.faceBlend,f.blendSides.contains(key) else{return}
        if edgeSetSnapshot==nil{edgeSetSnapshot=f}
        if clear{f.p[key]=nil;f.shapeLinks?[key]=nil}
        blendFaceSlot=key;previewMesh=nil;draft=f
        show("请选择"+f.sideTitle(key))
    }
    func setBlendSide(_ hit:Pick?){
        guard var f=draft,f.faceBlend else{return}
        guard let slot=blendFaceSlot else{show("请先单击左侧要替换的面组。");return}
        guard let hit,hit.id==f.target,hit.face>=0 else{show("请在同一实体上选一个面。");return}
        guard !f.blendSides.contains(where:{$0 != slot && f.blendIndex($0)==hit.face}) else{
            show("每个面组需要使用不同的面。");return
        }
        f.p[slot]=Double(hit.face);f.shapeLinks?[slot]=nil
        blendFaceSlot=f.missingSide
        if blendFaceSlot==nil{edgeSetSnapshot=nil;previewMesh=nil}
        draft=f
        show(blendFaceSlot.map{"请选择"+f.sideTitle($0)} ?? "已选择全部参考面")
    }
    func previewEdges(_ mode:Int){
        guard (0...2).contains(mode) else{return}
        edgePreviewMode=mode;previewMesh=nil;refreshPreview()
    }
}

struct BlendTypeButtons:View{
    @ObservedObject var s:Studio
    let feature:Feature
    var body:some View{
        Caption("圆角类型")
        HStack(spacing:1){
            ForEach(FilletMode.allCases,id:\.rawValue){mode in
                let active=feature.filletMode==mode
                Button{s.changeFilletMode(mode)}label:{
                    VStack(spacing:2){
                        BlendGlyph(mode:mode).frame(width:26,height:25)
                        Text(mode.title).font(.system(size:11)).lineLimit(1).minimumScaleFactor(0.8)
                    }.frame(maxWidth:.infinity).padding(.vertical,4).contentShape(Rectangle())
                }
                .buttonStyle(ToolButtonStyle(active:active))
                .disabled(feature.hasExtraEdges && mode == .variable)
                .help(mode.title)
            }
        }
    }
}

// Small axonometric sections identify the surfaces being blended.
private struct BlendGlyph:View{
    let mode:FilletMode
    var body:some View{
        Canvas{ctx,size in
            ctx.scaleBy(x:size.width/28,y:size.height/26)
            let line=Color(nsColor:rgb("36546C"))
            func face(_ pts:[CGPoint],_ fill:String){
                var path=Path()
                path.move(to:pts[0]);path.addLines(Array(pts.dropFirst()));path.closeSubpath()
                ctx.fill(path,with:.color(Color(nsColor:rgb(fill))))
                ctx.stroke(path,with:.color(line),lineWidth:0.8)
            }
            func q(_ x:Double,_ y:Double)->CGPoint{CGPoint(x:x,y:y)}
            let full=mode == .full
            let radius=full ? 7.0:5.0
            let far=mode == .variable ? 2.0:radius
            func arc(_ r:Double,_ x:Double,_ y:Double)->[CGPoint]{
                (0...10).map{i in
                    let angle=Double(i)*Double.pi/(full ? 10:20)
                    return q(x+16-r+r*sin(angle),y+4+r-r*cos(angle))
                }
            }
            let a=arc(radius,1,6),b=arc(far,10,1)
            face([q(1,10),q(10,5),b[0],a[0]],mode == .faces ? "7CCBAB":"BEDAF0")
            if !full{face([a.last!,b.last!,q(26,19),q(17,24)],mode == .faces ? "D29AE1":"719DC0")}
            face(a+Array(b.reversed()),"F6C052")
            face([q(1,10)]+a+[q(17-radius*(full ? 1:0),24),q(1,24)],"94BCE0")
            if mode == .variable{
                for p in [a[4],b[4]]{ctx.fill(Path(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4)),with:.color(teal))}
            }
        }
    }
}

struct BlendFaceChoices:View{
    @ObservedObject var s:Studio
    let f:Feature
    var body:some View{
        Caption("圆角项目")
        ForEach(f.blendSides,id:\.self){slot in
            let index=f.blendIndex(slot)
            let active=s.blendFaceSlot==slot
            let shade=Color(nsColor:blendTint(slot))
            HStack(spacing:4){
                Rectangle().fill(shade).frame(width:5)
                Button{s.selectBlendSide(slot)}label:{
                    VStack(alignment:.leading,spacing:3){
                        Text(f.sideTitle(slot)).font(.system(size:11.5))
                        Text(index<0 ? "选择面":("面<"+String(index+1)+">"))
                            .font(.system(size:12.5,weight:active ? .medium:.regular))
                    }.frame(maxWidth:.infinity,alignment:.leading).padding(4).contentShape(Rectangle())
                }.buttonStyle(.plain)
                if index>=0{
                    Button{s.selectBlendSide(slot,clear:true)}label:{Image(systemName:"xmark").font(.system(size:10))}
                        .buttonStyle(.plain).padding(.trailing,6).help("清空面组")
                }
            }.frame(height:44).background(active ? shade.opacity(0.2):Color.white)
            .overlay(Rectangle().stroke(active ? shade:lineColor,lineWidth:active ? 1.5:1))
        }
        if let picking=s.blendFaceSlot{
            Text("在实体上选择"+f.sideTitle(picking)+"。按 Esc 恢复原选择。").font(.caption).foregroundStyle(infoGray)
        }else if let error=s.edgeError{Text(error).font(.caption).foregroundStyle(.red)}
        else if f.fullRound{Text("半径由两个平行侧面的间距自动确定。").font(.caption).foregroundStyle(infoGray)}
        else{Text("在共用边线上连接两个相邻面。").font(.caption).foregroundStyle(infoGray)}
    }
}
func blendTint(_ key:String)->NSColor{
    if key.hasPrefix("open."){return rgb("388BCF")}
    if key.hasPrefix("wall."){return rgb("DB9045")}
    return rgb(key=="sideA" ? "388BCF":key=="middleFace" ? "DA8457":"A55DB4")
}

struct BlendPreviewOption:View{
    @ObservedObject var s:Studio
    var body:some View{
        Picker("预览",selection:Binding(get:{s.edgePreviewMode},set:s.previewEdges)){
            Text("完整预览").tag(0);Text("部分预览").tag(1);Text("无预览").tag(2)
        }.pickerStyle(.radioGroup).labelsHidden().controlSize(.small).disabled(s.sourceEdgeMode)
    }
}

extension OrbitView{
    // Preserve the original order of the triangles when coloring the source.
    // A hit in SceneKit reports a local triangle index inside its material run.
    func coloredPickSource(_ base:SCNGeometry,ends:[Int],roles:[String:Int])->SCNGeometry{
        var materials=[SCNMaterial](),groups=[SCNGeometryElement]()
        var start=0
        previewOffsets=[]
        let selected=Set(roles.values.filter{ends.indices.contains($0)})
        for (face,end) in ends.enumerated(){
            if !selected.contains(face) && !selected.contains(face+1) && face != ends.count-1{continue}
            defer{start=end}
            if start>=end{continue}
            let group=SCNGeometryElement(indices:Array(UInt32(start*3)..<UInt32(end*3)),primitiveType:.triangles)
            let mat=SCNMaterial()
            let key=roles.first(where:{$0.value==face})?.key
            mat.diffuse.contents=key.map(blendTint) ?? rgb("B0C6D7")
            mat.lightingModel = .blinn;mat.isDoubleSided=false
            group.primitiveRange=NSRange(location:0,length:end-start)
            previewOffsets.append(start);groups.append(group);materials.append(mat)
        }
        let mesh=SCNGeometry(sources:base.sources,elements:groups)
        mesh.materials=materials;return mesh
    }
}
extension Project{
    static func roundLug()->Project{
        var blank=Feature("pad","耳板",["w":80,"h":20,"depth":24],"","ear")
        blank.color="91B6D2"
        let full=Feature("fillet","圆角1",["blendStyle":2,"sideA":5,"sideB":4,"middleFace":1],"ear","round")
        let pin=Feature("hole","销轴孔",["axis":1,"x":28,"z":12,"d":10,"through":1],"ear","pin")
        return Project(features:[blank,full,pin],revision:17)
    }
}
