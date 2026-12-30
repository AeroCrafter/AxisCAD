import SwiftUI

struct Relation:Codable,Identifiable,Equatable {
    var id=UUID().uuidString
    var type:Int
    var a=0,b=0,c=0,d=0
    var goal=0.0,aux=0.0
    static let titles=["固定点","水平","垂直","长度","水平有向距离","垂直有向距离","等长","平行","垂直相交","有向夹角","重合","中点","关于 U=常量对称","关于 V=常量对称","固定 U","固定 V"]
    var item:Dict{["type":type,"a":a,"b":b,"c":c,"d":d,"goal":goal,"aux":aux]}
    func remapped(_ map:(Int)->Int?)->Relation?{
        guard let first=map(a) else{return nil}
        var r=self
        r.a=first;r.b=0;r.c=0;r.d=0
        if ![0,14,15].contains(type){guard let i=map(b) else{return nil};r.b=i}
        if (6...9).contains(type) || type==11{guard let i=map(c) else{return nil};r.c=i}
        if (6...9).contains(type){guard let i=map(d) else{return nil};r.d=i}
        return r
    }
    var dimensional:Bool{[3,4,5,9,12,13,14,15].contains(type)}
    var description:String{
        let ref=[0,14,15].contains(type) ? "\(a+1)":(6...9).contains(type) ? "\(a+1)–\(b+1) / \(c+1)–\(d+1)":type==11 ? "\(a+1) / \(b+1)–\(c+1)":"\(a+1)–\(b+1)"
        return (Self.titles.indices.contains(type) ? Self.titles[type]:"?")+"  "+ref
    }
}
extension Feature{
    var constrained:Bool{(isProfile && (3...5).contains(Int(p["profile"] ?? 0)))||kind=="curve"||kind=="sweep"}
    mutating func solveSketch()throws->Int{
        if var g=net{let n=try g.solve();net=g;return n}
        guard constrained,let r=relations,!r.isEmpty else{return points.count*2}
        let out=AxisKernel().request(["action":"sketch","points":points,"relations":r.map{$0.item}])
        if let problem=out["error"] as? String{throw StatusError(problem)}
        guard let result=out["points"] as? [[Double]],let stats=out["status"] as? Dict,let n=stats["dof"] as? Int else{throw StatusError("草图求解失败")}
        points=result;return n
    }
    mutating func rectangleRelations(){
        let x=(p["w"] ?? 45)/2,y=(p["h"] ?? 28)/2
        p["profile"]=3;points=[[-x,-y],[x,-y],[x,y],[-x,y]]
        relations=[Relation(type:1,a:0,b:1),Relation(type:2,a:1,b:2),Relation(type:1,a:2,b:3),Relation(type:2,a:3,b:0),Relation(type:4,a:0,b:1,goal:2*x),Relation(type:5,a:1,b:2,goal:2*y),Relation(type:12,a:0,b:1),Relation(type:13,a:1,b:2)]
    }
}
extension Studio{
    func solveDraft(){
        guard var f=draft else{return}
        if f.convertInner != nil && displayedFreedom==0{
            show("在边线上 · 轮廓由原面完全定义。")
            return
        }
        if sketching && f.net==nil && (sketchBlank || !f.constrained || f.points.isEmpty) {
            sketchFreedom=nil
            if sketchBlank {show("请先绘制草图实体。")}
            else if f.linkedOffset {show("该轮廓由原始轮廓和等距距离驱动。")}
            else {show("当前轮廓由参数控制。几何关系求解适用于带控制点的轮廓。")}
            return
        }
        do{
            let n=try f.solveSketch()
            sketchFreedom=n;draft=f;show(n==0 ? "草图完全约束":"草图尚有 \(n) 个平面自由度")
        }catch{sketchFreedom = -1;notice(error.localizedDescription)}
    }
}
struct RelationInspector:View{
    @ObservedObject var s:Studio
    @Binding var f:Feature
    @State private var kind=3
    @State private var ids=[0,1,1,2]
    @State private var goal=10.0
    private var count:Int{[0,14,15].contains(kind) ? 1:(6...9).contains(kind) ? 4:kind==11 ? 3:2}
    func binding(_ i:Int)->Binding<Double>{Binding(get:{
        guard let r=f.relations,r.indices.contains(i) else{return 0}
        return r[i].goal
    },set:{v in if f.relations?.indices.contains(i)==true{f.relations?[i].goal=v;s.sketchFreedom=nil}})}
    func add(){
        guard f.points.count>=count || (count==4 && f.points.count>=3) else{s.notice("请先增加控制点。");return}
        let v=ids.map{min($0,f.points.count-1)}
        let target=kind==0 ? f.points[v[0]][0]:goal
        let r=Relation(type:kind,a:v[0],b:v[1],c:v[2],d:v[3],goal:target,aux:f.points[v[0]][1])
        var copy=f,list=f.relations ?? []
        list.append(r);copy.relations=list
        do{
            let n=try copy.solveSketch()
            s.rememberSketch();f=copy;s.sketchFreedom=n;s.show("已添加"+r.description)
        }catch{s.notice(error.localizedDescription)}
    }
    var body:some View{
        VStack(alignment:.leading,spacing:7){
            if f.isProfile && (f.p["profile"] ?? 0)==0{
                Button("转为全约束矩形"){s.rememberSketch();f.rectangleRelations();s.solveDraft();s.sketching=true}.controlSize(.small)
            }else if f.constrained{
                HStack{
                    Text("几何约束").font(.system(size:12,weight:.semibold));Spacer()
                    if let n=s.sketchFreedom{Text(n<0 ? "冲突":n==0 ? "完全约束":"自由度 \(n)").foregroundStyle(n<0 ? Color.orange:teal).font(.caption.bold())}
                }
                if let list=f.relations{
                    ForEach(Array(list.enumerated()),id:\.element.id){i,r in
                        HStack(spacing:3){
                            Text(r.description).font(.system(size:11)).lineLimit(2);Spacer(minLength:0)
                            if r.dimensional{Scalar(title:"",value:binding(i),small:true).frame(width:66)}
                            Button{s.removeRelation(r.id)}label:{Image(systemName:"minus.circle")}.buttonStyle(.plain).help("删除"+r.description)
                        }
                    }
                }
                Picker("",selection:$kind){ForEach(Relation.titles.indices,id:\.self){j in Text(Relation.titles[j]).tag(j)}}.labelsHidden()
                if !f.points.isEmpty{
                    Text(count==4 ? "依次选两条边的首、尾点":kind==11 ? "中点、起点、终点":"控制点编号").font(.caption).foregroundStyle(infoGray)
                    HStack(spacing:1){ForEach(0..<count,id:\.self){i in
                        Picker("",selection:Binding(get:{min(ids[i],max(0,f.points.count-1))},set:{ids[i]=$0})){
                            ForEach(f.points.indices,id:\.self){j in Text("\(j+1)").tag(j)}
                        }.labelsHidden().controlSize(.small).frame(maxWidth:.infinity)
                    }}
                    if Relation(type:kind).dimensional{Scalar(title:kind==9 ? "角度 °":"尺寸 mm",value:$goal)}
                    HStack{Button("＋ 添加"){add()};Spacer();Button("求解"){s.solveDraft()}.tint(teal)}.controlSize(.small)
                }
                Text("修改 U、V 标注后重新求解。").font(.caption).foregroundStyle(infoGray)
            }
        }.padding(8).background(paper,in:RoundedRectangle(cornerRadius:7))
    }
}

extension Studio {
    func removeRelation(_ id:String) {
        guard var copy=draft,let i=copy.relations?.firstIndex(where:{$0.id==id}) else{return}
        rememberSketch()
        copy.relations?.remove(at:i)
        draft=copy
        solveDraft()
    }
}

struct SketchRelationsManager:View {
    @ObservedObject var s:Studio
    @Binding var f:Feature
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            HStack{
                Text("显示/删除几何关系").font(.headline)
                Spacer()
                Button("完成"){s.escapeCommand()}
            }.padding(9).background(barColor)
            Divider()
            ScrollView{
                VStack(alignment:.leading,spacing:10){
                    if let inner=f.convertInner {
                        Caption("现有几何关系")
                        Label(inner ? "在边线上 · 所有环":"在边线上 · 外环",systemImage:"link")
                        Text(s.currentSupport).foregroundStyle(teal)
                        Text("轮廓由所选面驱动。删除关系后保留当前形状和草图平面。").foregroundStyle(infoGray)
                        Button("删除关系"){s.unlinkBoundary()}
                    }else if let net=s.curves.preview{CurveRelationsPanel(s:s,g:net)}else if s.sketchBlank{
                        Text("当前草图没有轮廓。")
                    }else{
                        Text(SketchContour(f).name+"  ·  "+String(f.relations?.count ?? 0)+" 项点约束").bold()
                        if f.linkedOffset{
                            LinkedDistanceEditor(s:s,distance:f.detail?.distance ?? 0).id(f.detail?.id)
                        }else if f.constrained || f.profileIndex==0{
                            RelationInspector(s:s,f:$f)
                        }else{
                            Text("未添加几何关系。可在草图属性中修改尺寸和位置。")
                        }
                        if let loops=f.contours,!loops.isEmpty{ContourList(s:s,f:s.displaySketch ?? f)}
                        if !s.problem.isEmpty{Text(s.problem).foregroundStyle(.red)}
                    }
                }.frame(maxWidth:.infinity,alignment:.leading).padding(12)
            }
        }.font(.system(size:12))
    }
}
