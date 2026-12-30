import Cocoa
import SwiftUI
import UniformTypeIdentifiers
import SceneKit

typealias Dict = [String:Any]
typealias Params = [String:Double]
let teal = Color(red:0.06,green:0.34,blue:0.64)
let ink = Color(nsColor:rgb("161616"))
let infoGray = Color(red:0.35,green:0.42,blue:0.49)
let paper = Color(red:0.959,green:0.967,blue:0.978)
let palette = [ModelShading.standard,"4E86AA","277F7C","D69344","C15F50","838EA5","364D61","93ADA9","B5C5CA"]
func fmt(_ x:Double,_ n:Int=3)->String {
    guard x.isFinite else {return "—"}
    let a = String(format:"%.*f",n,abs(x)<1e-8 ? 0:x)
    return n==0 ? a:a.replacingOccurrences(of:#"\.?0+$"#,with:"",options:.regularExpression)
}
func rgb(_ code:String) -> NSColor {
    let i = Int(code,radix:16) ?? 0x4E86AA
    return NSColor(srgbRed:CGFloat((i>>16)&255)/255,green:CGFloat((i>>8)&255)/255,blue:CGFloat(i&255)/255,alpha:1)
}
struct Tool: Identifiable {
    let id:String, title:String, symbol:String, key:String
    init(_ id:String,_ t:String,_ s:String,_ k:String=""){self.id=id;title=t;symbol=s;key=k}
}
let tabs = ["特征","曲面","钣金","装配体","评估","输出","草图","焊件","网格建模","标注","MBD Dimensions","SOLIDWORKS 插件","MBD"]
let tabOrder = partPages + [3,5]
let toolset:[[Tool]] = [
    [Tool("sketch","草图","pencil.and.outline"),Tool("pad","拉伸凸台/基体","cube","E"),Tool("cut","拉伸切除","cube.transparent","X"),Tool("push","移动面","arrow.up.and.down.square"),Tool("hole","异型孔向导","circle.circle","H"),Tool("fillet","圆角","skew"),Tool("chamfer","倒角","triangle"),Tool("shell","抽壳","shippingbox"),Tool("draft","拔模","trapezoid.and.line.vertical"),
     Tool("rib","筋","triangle"),Tool("split","分割","square.split.2x1"),Tool("dome","圆顶","circle.tophalf.filled"),
     Tool("intersect","相交","square.on.square.intersection"),Tool("heal","删除面","cube.transparent"),Tool("linear","线性阵列","rectangle.grid.3x2","P"),Tool("radial","圆周阵列","circle.hexagongrid"),Tool("mirror","镜像","rectangle.split.2x1"),Tool("boolean","组合","square.on.square"),Tool("revolveCut","旋转切除","arrow.triangle.2.circlepath"),
     Tool("sweepCut","扫描切除","point.topleft.down.to.point.bottomright.curvepath"),Tool("loftCut","放样切除","hurricane"),Tool("paint","编辑外观","paintpalette"),Tool("material","材质","cube.transparent"),Tool("scale","缩放比例","arrow.up.left.and.arrow.down.right"),Tool("instant","Instant3D","arrow.up.and.down"),Tool("reference","参考几何体","square.3.layers.3d")],
    [Tool("planar","平面区域","square.dashed"),Tool("fillSurface","填充曲面","square.on.circle"),Tool("offsetSurface","等距曲面","square.stack.3d.up"),Tool("knit","缝合曲面","square.grid.2x2"),Tool("heal","删除面","cube.transparent"),Tool("thickCut","加厚切除","square.split.2x1"),Tool("thicken","加厚","square.3.layers.3d"),Tool("helix","螺旋线/涡状线","tornado"),Tool("curve","曲线","scribble.variable","B"),Tool("loft","放样","hurricane","O"),Tool("sweep","扫描","point.topleft.down.to.point.bottomright.curvepath"),Tool("revolve","旋转凸台/基体","arrow.triangle.2.circlepath","V"),Tool("surface","拉伸曲面","square.stack.3d.up"),Tool("offset","偏移","square.stack"),Tool("sphere","球体","globe"),Tool("section","截线","scissors")],
    [Tool("strip","多道折弯","rectangle.on.rectangle.angled"),Tool("sheet","折弯板","rectangle.portrait.on.rectangle.portrait.angled"),Tool("flat","展开 / 折叠","map"),Tool("hole","打孔","circle.circle"),Tool("cut","切边","cube.transparent"),Tool("flatDXF","展开 DXF","ruler")],
    [Tool("insert","插入零部件","plus.square.on.square"),Tool("fix","固定 / 浮动","pin"),Tool("duplicate","复制零部件","plus.square.on.square"),Tool("move","移动旋转","move.3d","G"),Tool("mate","配合","link","J"),Tool("boolean","布尔","square.on.square"),Tool("linear","阵列","rectangle.grid.3x2"),Tool("explode","爆炸","arrow.up.left.and.arrow.down.right"),Tool("isolate","隔离","viewfinder"),Tool("collision","干涉","exclamationmark.triangle"),Tool("bom","清单","list.bullet.rectangle")],
    [Tool("dim","快捷尺寸","ruler","⇧D"),Tool("measure","测量","lines.measurement.horizontal","M"),Tool("mass","质量属性","scalemass"),Tool("sectionProps","截面属性","square.split.diagonal.2x2"),Tool("equations","方程式","function"),Tool("collision","干涉","square.on.square.dashed"),Tool("flow","二维流场","wind"),Tool("flow3","三维流场","tornado"),Tool("section","截线","scissors"),Tool("drawing","工程图","doc.text")],
    [Tool("group","SOLIDWORKS","shippingbox"),Tool("step","STEP","cube"),Tool("assembly","装配 STEP","square.stack.3d.up"),Tool("iges","IGES","point.3.connected.trianglepath.dotted"),Tool("stl","STL","triangle"),Tool("brep","BREP","cube.transparent"),Tool("drawing","工程图","doc.text"),Tool("flatDXF","展开 DXF","ruler"),Tool("bom","清单","list.bullet")],
    [Tool("sketch","草图绘制","pencil.and.outline"),Tool("smart","智能尺寸","ruler"),
     Tool("line","直线","line.diagonal","L"),Tool("centerLine","中心线","line.diagonal"),
     Tool("midpointLine","中点线","line.diagonal"),Tool("perimeterCircle","周边圆","circle"),Tool("rect","边角矩形","rectangle"),
     Tool("centerRect","中心矩形","rectangle.dashed"),
     Tool("corner3","3 点边角矩形","rectangle"),Tool("center3","3 点中心矩形","rectangle.dashed"),
     Tool("parallelogram","平行四边形","skew"),Tool("circle","圆","circle","C"),
     Tool("ellipse","椭圆","oval"),Tool("arc","三点圆弧","circle.bottomhalf.filled","A"),
     Tool("spline","样条曲线","scribble.variable","B"),Tool("slot","直槽口","capsule"),Tool("centerSlot","中心直槽口","capsule.inset.filled"),
     Tool("polygon","多边形","hexagon"),Tool("trim","剪裁实体","scissors"),Tool("extend","延伸实体","arrow.up.right"),Tool("addRelation","添加几何关系","link.badge.plus"),Tool("autoRelations","自动几何关系","point.3.connected.trianglepath.dotted"),Tool("convert","转换实体引用","square.on.circle"),Tool("convertAll","转换全部环","circle.square"),Tool("sketchOffset","等距实体","square.on.square"),Tool("sketchFillet","草图圆角","angle"),Tool("construction","构造线","line.diagonal"),Tool("relations","显示/删除几何关系","link"),
     Tool("solve","求解草图","checkmark.circle"),Tool("snap","网格捕捉","grid")]+sketchActions] + extraPartTools
func tool(_ k:String)->Tool {toolset.flatMap{$0}.first{$0.id==k} ?? Tool(k,k=="import" ? "导入":"特征","cube")}
let sections0:[[Double]]=[[0,0,0,62,62,2],[22,3,0,68,58,2],[48,7,0,45,37,2],[76,9,0,19,19,2]]
let sweep0:[[Double]]=[[-37,-18,0],[-23,8,4],[0,15,12],[24,-8,23],[36,6,33]]
struct Feature: Codable, Identifiable, Equatable {
    var id=UUID().uuidString, kind:String, name:String, p:Params
    var finish:Finish?
    var sourcePose:[Double]?
    // Assembly inserts keep their editable operation graph alongside the kernel solid.
    var componentDesign:Data?
    var draftFaces:[Int]?
    var shapeLinks:[String:ShapeLink]?
    var blendPoints:[FilletStation]?
    var extraEdges:[ExtraEdge]?
    var shellFaces:[ShellFace]?
    var mirrorSpec:MirrorDefinition?
    var arraySpec:InstancePattern?
    var wizardSize:WizardSize?
    var holeLocations:HoleLocations?
    var surfaceSpec:SurfaceRecipe?
    var revolveRefs:[String:RotationReference]?
    var guides:GuideLinks?
    var sketchID:String?
    var net:SketchNetwork?
    var planeID:String?
    var supportID:String?
    // nil = independent, false = on outer edges, true = all face loops.
    var convertInner:Bool?
    var sketchPins:[UV]?
    var contours:[SketchContour]?
    var selectedRegions:[String]?
    var extraSketchIDs:[String]?
    var detail:SketchDetail?
    var openings:[[Double]]?
    var relations:[Relation]?
    var points=[[Double]](), basis=[Double](), target="",other="",color=ModelShading.standard,skip=false,asset=""
    init(_ k:String,_ title:String="",_ params:Params=[:],_ base:String="",_ key:String=""){
        kind=k;name=title.isEmpty ? tool(k).title:title
        p=params;target=base;if !key.isEmpty{id=key}
    }
    func request(_ file:String)throws->Dict {
        var loops=[Dict]()
        for (i,loop) in ([self]+(contours ?? []).map{$0.feature(basis)}).enumerated(){
            var records=try loop.wireRecords(sketch:kind=="sketch")
            if supportsRegions {
                let tag=loop.detail?.id.uuidString ?? "#"+String(i)
                for j in records.indices{records[j]["boundaryKey"]=tag+"/"+String(j)}
            }
            loops+=records
        }
        guard !loops.isEmpty else{throw StatusError("构造几何体不能生成实体。")}
        var out=loops.removeFirst()
        // A guide-only first loop can disappear when making a solid. Retain
        // the operation parameters on the first actual machining contour.
        if hasNetwork {
            var params=p
            if let first=out["p"] as? Params{for key in profileKeys{params[key]=first[key]}}
            out["p"]=params
        }
        out["id"]=id;out["kind"]=kind;out["name"]=name;out["target"]=target
        out["other"]=other;out["skip"]=skip;out["color"]=color
        if let supportID,!skip {
            guard planeID==nil,sketchID==nil,basis.count==9,!supportID.isEmpty,
                  let face=p["supportFace"],face>=0,face.rounded()==face else {
                throw StatusError(name+" · 缺少支撑面，请重新选择草图平面。")
            }
            out["supportID"]=supportID
        }
        if kind=="sketch",let pins=sketchPins{
            guard pins.count<=512,pins.allSatisfy({abs($0.x)<1e6 && abs($0.y)<1e6}) else{throw StatusError("草图点无效。")}
            out["layoutPoints"]=pins.map{[$0.x,$0.y]}
        }
        if !skip{out["surfaceSpec"]=try surfaceSpec?.record(self)}
        out["sketchSource"]=holeLocations?.source ?? sketchID
        out["sourcePose"]=sourcePose
        out["draftFaces"]=draftFaces
        out["shapeLinks"]=try shapeLinkRecords()
        out["extraEdges"]=try selectionRecords()
        if !skip{out["shellFaces"]=try checkedShellFaces()}
        if variableBlend,let points=blendPoints,!points.isEmpty{
            if let error=blendError{throw StatusError(error)}
            out["blendPoints"]=points.map{["percent":$0.percent,"radius":$0.radius]}
        }
        if hasRotationRefs{out["revolveRefs"]=try turnRecord()}
        out["file"]=file;out["openings"]=openings ?? []
        if let selectedRegions,!skip {
            guard supportsRegions,p["thin"] != 1 else{throw StatusError("请先恢复整个草图，再开启薄壁特征。")}
            out["selectedRegions"]=selectedRegions
        }
        out["contours"]=loops
        return out
    }
    var summary:String {
        if let recipe=surfaceSpec{
            if kind=="knit"{return String(recipe.bodies.count)+" 组曲面"+(recipe.solid ? " · 形成实体":"")}
            if kind=="offsetSurface"{return "等距 "+fmt(p["t"] ?? 1)+" mm"}
            if kind=="thicken" || kind=="thickCut"{return recipe.solid ? "形成实体":(recipe.both ? "两侧 ":"厚度 ")+fmt(p["thickness"] ?? 1)+" mm"}
            return sketchID != nil ? "草图边界":recipe.items.isEmpty ? "自动选择开口":String(recipe.items.count)+" 项几何参考"
        }
        if kind=="sketch",let convertInner{return convertInner ? "在边线上 · 所有环":"在边线上 · 外环"}
        if kind=="sketch",let net{return "\(net.edges.count) 条曲线 · \(net.relationCount) 项关系"}
        if kind=="hole" && usesHoleSpec{return holeLabel}
        if arraySpec != nil{return String(arrayTotal)+" 个位置 · "+String(arraySpec?.changes.count ?? 0)+" 项修改"}
        if let spec=mirrorSpec{
            return spec.group.title+" "+String(spec.selectedCount)+" · "+String(spec.instances)+" 个镜向位置"
        }
        if kind=="shell",shellFaces != nil{
            let mode=shellOpenings.isEmpty ? "封闭":String(shellOpenings.count)+" 个开口"
            return mode+" · "+fmt(p["t"] ?? 1)+" mm"+(p["outward"]==1 ? " 向外":"")
        }
        if faceBlend{return fullRound ? "按侧面间距确定半径":"面圆角  R"+fmt(p["r"] ?? 1)}
        if hasExtraEdges{return String(edgeIndices.count)+" 条边  ·  "+(perEdgeRadii ? "多半径":fmt(p["r"] ?? 1)+" mm")}
        if variableBlend{return "R "+fmt(p["r"] ?? 1)+" → "+fmt(p["r2"] ?? 2)+"  ·  "+String(blendPoints?.count ?? 0)+" 个控制点"}
        if bodyOperation{return toolSummary}
        if kind=="sketch" && profileIndex==6{return "中心距 "+fmt(p["span"] ?? 20)+"   宽 "+fmt(p["d"] ?? 10)}
        if kind=="sketch" && profileIndex==7{return "\(polygonSides) 边   Ø "+fmt(p["d"] ?? 10)}
        if kind=="sheet"{return "展开 \(fmt(flatLength)) × \(fmt(p["h"] ?? 0))"}
        if kind=="loft"{return "\(guides?.sections?.count ?? points.count) 截面"}
        if kind=="helix"{return helixSummary}
        if kind=="import"{return "STEP / BREP"}
        return dims.prefix(3).compactMap{p[$0].map{fmt($0)}}.joined(separator:" × ")
    }
    var dims:[String] {
        let shape=["pad","cut","sketch","surface","revolve"].contains(kind)
        var a=[String]()
        if shape {
            let profile=Int(p["profile"] ?? 0)
            if profile==1{a=["d"]}else if profile<3{a=["w","h"]}
            else if profile==6{a=["span","d","rotation"]}
            else if profile==7{a=["sides","d","rotation"]}
            if kind=="revolve"{
                if revolveRefs?["forward"]==nil{a.append("angle")}
                if revolveRefs?["axis"]==nil{a.append("pivot")}
            }else if !limited && kind != "sketch" && !(kind=="cut" && p["through"]==1){a+=["depth"]}
        }else{
            switch kind {
            case "hole":a=["d"];if p["four"]==1{a+=["px","py"]};if p["through"] != 1{a+=["depth"]};a+=["head"];if (p["head"] ?? 0)>0 && p["cone"] != 1{a+=["recess"]}
                if wizardSize?.type == .tap && p["through"]==0{a+=["threadDepth"]}
                a+=["headGap","nearBore","nearAngle","farBore","farAngle","bottomBore","bottomAngle"].filter{p[$0] != nil}
            case "move":a=["x","y","z","rx","ry","rz"]
            case "linear":
                if let spec=arraySpec{a=["count","spacing"];if spec.second != nil{a+=["rows","pitch"]}}
                else{a=["count","dx","dy","dz","rows","pitch"]}
            case "radial":
                a=["count","angle"]
                if let spec=arraySpec,spec.second != nil,!spec.symmetric{a+=["rows","angle2"]}
            case "strip":a=["w","h","t","k"]
            case "sheet":a=["w","h","leg","t","r","angle","k"]
            case "sphere","resize":a=["d"]
            case "sweep":if guides?.profile==nil{a=["d"]}
            case "push","reference":a=["distance"]
            case "scale":a=["factor"]
            case "draft":a=["draftAngle"]
            case "fillet","chamfer":a=fullRound ? []:["r"]
            case "offset","shell","offsetSurface":a=["t"]
            case "thickCut":a=["thickness"]
            case "mate":a=(p["mode"]==3 ? ["angle"]:(p["mode"]==4 || (p["mode"] ?? 0)==0 ? ["gap"]:[]))
            default:break
            }
        }
        return a
    }
    var isProfile:Bool {["sketch","pad","cut","surface","revolve"].contains(kind)}
    var placed:Bool {isProfile || ["curve","hole","sweep","loft","sphere","radial","sheet","strip","mirror","section"].contains(kind)}
    var flatLength:Double {
        (p["w"] ?? 50)+(p["bends"] ?? 1)*((p["leg"] ?? 18)+(p["angle"] ?? 90)*Double.pi/180*((p["r"] ?? 2)+(p["t"] ?? 1.5)*(p["k"] ?? 0.4)))
    }
    var allowance:Double {(p["angle"] ?? 90)*Double.pi/180*((p["r"] ?? 2)+(p["t"] ?? 1.5)*(p["k"] ?? 0.4))}
}
let dimNames:[String:String]=["span":"槽口中心距","sides":"边数","rotation":"旋转角度 °","depth2":"反向深度","startOffset":"起始等距","factor":"比例因子","distance":"面偏移量","du":"面内 U","dv":"面内 V","w":"宽度","h":"高度","d":"直径 Ø","r":"半径 R","depth":"拉伸深度","pivot":"轴线偏距 U","angle":"角度 °","x":"X","y":"Y","z":"Z","rx":"绕 X °","ry":"绕 Y °","rz":"绕 Z °","dx":"步距 X","dy":"步距 Y","dz":"步距 Z","px":"横向孔距","py":"纵向孔距","head":"沉头 Ø，0 关闭","recess":"沉台深度","leg":"翻边直段","count":"总数","t":"厚度 / 偏距","k":"K 系数","gap":"配合偏距","pitch":"排距","rows":"排数"]
struct Project:Codable,Equatable{
    var features:[Feature]=[]
    var assets=[String:Data]()
    var hidden=Set<String>()
    var revision=1
    var assembly:Bool?
    var fixed:[String:[Double]]?
    var material:Material?
    var bodyMaterials:[String:Material]?
    var equations:[DesignRule]?
    var currentConfig:String?
    var configurations:[String:ModelConfig]?
    var rollbackBefore:String?
    var marks:[PartAnnotation]?
    var views3D:[CapturedView]?
    var properties:DocumentProperties?
    static func constrained()->Project{
        var a=Feature("pad","全约束矩形",["w":84,"h":58,"depth":6],"","base")
        a.rectangleRelations()
        return Project(features:[a,Feature("fillet","竖边圆角",["r":6,"edges":1],"base","arc"),Feature("hole","四孔",["d":5,"px":64,"py":38,"four":1,"through":1],"base","drill")])
    }
    static func closedLoop()->Project{
        var a=Feature("pad","底座",["w":78,"h":54,"depth":2],"","bottom")
        var b=Feature("pad","中间层",["w":62,"h":48,"depth":2,"z":31],"","middle")
        var c=Feature("pad","上盖",["w":53,"h":36,"depth":2,"z":58],"","cap")
        a.color="37596C";b.color="CA8840";c.color="288977"
        func link(_ i:String,_ j:String,_ h:Double)->Feature{
            var f=Feature("mate","层间距离",["gap":h,"face":4,"ref":5],i);f.other=j;return f
        }
        return Project(features:[a,b,c,link("middle","bottom",15),link("cap","middle",15),link("cap","bottom",32)],assembly:true)
    }
    static func demo()->Project{
        let a=Feature("pad","基板",["w":94,"h":66,"depth":7],"","base")
        let b=Feature("fillet","四角圆角",["edges":1,"r":10],"base","f1")
        let c=Feature("hole","安装孔组",["d":6,"four":1,"px":72,"py":46,"through":1,"head":10,"recess":2.6,"z":7],"base","four")
        let d=Feature("pad","中心凸台",["d":40,"profile":1,"depth":14,"z":7,"merge":1],"base","boss")
        let e=Feature("hole","轴孔",["d":22,"through":1,"head":29,"recess":3,"z":21],"base","shaft")
        return Project(features:[a,b,c,d,e])
    }
    static func skin()->Project{
        var f=Feature("loft","变截面放样",["solid":1]);f.points=sections0;f.color="228C87"
        return Project(features:[f])
    }
    static func sheet()->Project{
        var f=Feature("sheet","双边折弯",["w":68,"h":42,"t":1.5,"r":3,"leg":18,"angle":90,"k":0.4,"bends":2],"","plate");f.color="8095AE"
        return Project(features:[f,Feature("hole","底部安装孔",["d":5.5,"four":1,"px":42,"py":22,"through":1],"plate")])
    }
    static func fixture()->Project{
        let block=Feature("pad","底板",["w":70,"h":44,"depth":5],"","block")
        let bore=Feature("hole","中心通孔",["d":14,"through":1],"block")
        var pin=Feature("pad","定位轴",["d":13.8,"profile":1,"depth":28,"z":-2],"","pin")
        pin.color="D69344"
        let cap=Feature("pad","轴肩",["d":23,"profile":1,"depth":4,"z":5,"merge":1],"pin")
        return Project(features:[block,bore,pin,cap],assembly:true)
    }
}
struct Piece:Identifiable {
    let id:String,name:String,color:String,surf:Dict
    var lo:[Double]{surf["lo"] as? [Double] ?? [0,0,0]}
    var hi:[Double]{surf["hi"] as? [Double] ?? [0,0,0]}
    var dims:String{zip(hi,lo).map{fmt($0-$1,2)}.joined(separator:" × ")}
    init(_ o:Dict){id=o["key"] as! String;name=o["name"] as! String;color=o["color"] as! String;surf=o["mesh"] as! Dict}
}
struct Pick:Equatable{
    var id:String,face:Int = -1,point:[Double]=[0,0,0]
    var edge:Int=0,vertex:Int=0
}
struct StatusError:LocalizedError{
    let text:String
    init(_ t:String){text=t}
    var errorDescription:String?{text}
}
extension NSAlert {
    static func ask(_ title:String,_ note:String,_ ok:String="继续")->Bool {
        let a=NSAlert();a.messageText=title;a.informativeText=note
        a.addButton(withTitle:ok);a.addButton(withTitle:"取消");return a.runModal() == .alertFirstButtonReturn
    }
}
