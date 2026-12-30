#pragma once
#include <BRepBuilderAPI_Sewing.hxx>
#include <BRepBuilderAPI_MakeSolid.hxx>
#include <BRepBuilderAPI_FindPlane.hxx>
#include <BRepOffsetAPI_MakeFilling.hxx>
#include <ShapeAnalysis_FreeBounds.hxx>
#include <TopTools_HSequenceOfShape.hxx>
#include <TopTools_IndexedDataMapOfShapeListOfShape.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <TopoDS_Shell.hxx>

namespace surfaceOps {
static Shape isolated(const vector<Shape> &parts){
    need(!parts.empty(),"没有选中曲面。");
    Shape src=parts.size()==1?parts.front():Shape(compound(parts));
    return BRepBuilderAPI_Copy(src,true,false).Shape();
}
static vector<Shape> freeEdges(const Shape &source){
    TopTools_IndexedMapOfShape edges;
    vector<int> uses;
    for(TopExp_Explorer f(source,TopAbs_FACE);f.More();f.Next()){
        for(TopExp_Explorer e(f.Current(),TopAbs_EDGE);e.More();e.Next()){
            if(BRep_Tool::Degenerated(TopoDS::Edge(e.Current())))continue;
            int index=edges.Add(e.Current());
            if(index>uses.size())uses.push_back(0);
            ++uses[index-1];
        }
    }
    vector<Shape> free;
    for(int i=1;i<=edges.Extent();i++)if(uses[i-1]==1)free.push_back(edges(i));
    return free;
}
static vector<TopoDS_Wire> closedLoops(const vector<Shape> &edges,double tolerance,bool requireAll=true){
    need(!edges.empty(),"未找到开口边界，请选择闭合边线或开放曲面。");
    need(edges.size()<=4096,"曲面边界过多，请分组处理。");
    Handle(TopTools_HSequenceOfShape) input=new TopTools_HSequenceOfShape();
    Handle(TopTools_HSequenceOfShape) wires=new TopTools_HSequenceOfShape();
    for(auto &edge:edges)input->Append(edge);
    ShapeAnalysis_FreeBounds::ConnectEdgesToWires(input,tolerance,false,wires);
    vector<TopoDS_Wire> result;
    for(int i=1;i<=wires->Length();i++){
        auto w=TopoDS::Wire(wires->Value(i));
        if(!BRep_Tool::IsClosed(w)){
            need(!requireAll,"边界没有闭合，请检查端点和选择范围。");
            continue;
        }
        result.push_back(w);
    }
    need(!result.empty() && result.size()<=128,"找不到闭合的边线环，或环的数量过多。");
    return result;
}
static Shape enclose(const Shape &skin){
    need(!skin.IsNull() && countOf(skin,TopAbs_SHELL)==1 && freeEdges(skin).empty(),
         "曲面没有完全封闭。请先补齐开口，或取消形成实体。");
    auto shell=TopoDS::Shell(at(skin,TopAbs_SHELL,0));
    need(countOf(shell,TopAbs_FACE)==countOf(skin,TopAbs_FACE) && BRep_Tool::IsClosed(shell),
         "曲面组包含独立的面或未封闭的边。");
    BRepBuilderAPI_MakeSolid builder(shell);
    need(builder.IsDone(),"不能从这个曲面组生成实体。");
    auto body=builder.Solid();
    need(BRepLib::OrientClosedSolid(body) && valid(body) && vol(body)>1.e-8,"表面方向不一致或未形成有效体积。");
    return body;
}
static Shape knit(const vector<Shape> &parts,double tolerance,bool solid,bool merge,bool connected=true){
    need(tolerance>=1.e-7 && tolerance<=1.,"缝合公差应在 0.0000001 至 1 mm 之间。");
    auto input=isolated(parts);
    int count=countOf(input,TopAbs_FACE);
    need(count>0,"请选择一个或多个曲面实体。");
    BRepBuilderAPI_Sewing sew(tolerance,true,true,true,false);
    sew.Add(input);sew.Perform();
    auto result=sew.SewedShape();
    need(!result.IsNull() && !sew.NbMultipleEdges() && countOf(result,TopAbs_FACE)==count,
         "曲面缝合失败。请检查重叠面、短边和缝隙。");
    if(connected && count>1){
        need(countOf(result,TopAbs_SHELL)==1 && countOf(at(result,TopAbs_SHELL,0),TopAbs_FACE)==count,
             "曲面未沿公共边连接，检查开口或更改缝合公差。");
    }
    if(solid)result=enclose(result);
    if(merge)result=clean(result);
    need(valid(result) && countOf(result,TopAbs_FACE)>0,"缝合后曲面无效。");
    return result;
}
static Shape patch(const TopoDS_Wire &wire,bool allowCurved,double tolerance){
    // Prefer an exact support plane. The plate solver is reserved for a
    // genuinely spatial loop, preserving analytic line/arc caps in STEP.
    BRepBuilderAPI_MakeFace cap(wire,true);
    if(cap.IsDone() && valid(cap.Face()) && area(cap.Face())>1.e-9)return cap.Face();
    need(allowCurved,"这些边不共面，不能生成平面区域。可改用填充曲面。");
    BRepOffsetAPI_MakeFilling fill;
    fill.SetConstrParam(1.e-6,tolerance,0.01,0.1);
    int n=0;
    for(BRepTools_WireExplorer it(wire);it.More();it.Next()){
        need(++n<=128,"单个填充边界不能多于 128 条边。");
        fill.Add(it.Current(),GeomAbs_C0,true);
    }
    need(n>1,"当前边界无法形成连续曲面。");
    fill.Build();
    need(fill.IsDone() && !fill.Shape().IsNull() && valid(fill.Shape()) && area(fill.Shape())>1.e-9 &&
         fill.G0Error()<=max(tolerance*5,1.e-5),"填充曲面没有满足边界公差。");
    return fill.Shape();
}
static Shape fromBoundary(const Model &state,D f,bool curved){
    D spec=f[@"surfaceSpec"];
    NSArray *refs=spec[@"edges"];
    vector<Shape> edges;
    TopTools_IndexedMapOfShape used;
    string owner=str(f[@"target"]);
    for(D ref in refs){
        auto body=get(state,str(ref[@"body"])).s;
        auto edge=edgeOf(body,int(val(ref,@"edge")));
        need(!used.Contains(edge),"边界中存在重复边线。");
        used.Add(edge);edges.push_back(edge);
    }
    double tolerance=val(f[@"p"],@"sewTolerance",1.e-5);
    need(tolerance>=1.e-7 && tolerance<=1.,"曲面边界公差超出范围。");
    if([spec[@"loop"] boolValue]){
        need(refs.count<=1,"自动选择开口只需一条边。");
        auto body=get(state,owner).s;
        auto loops=closedLoops(freeEdges(body),tolerance,false);
        if(edges.empty()){
            need(loops.size()==1,"有多个开口，请在所需开口上选择一条边。");
            return patch(loops.front(),curved,tolerance);
        }
        for(const auto &loop:loops){
            for(TopExp_Explorer it(loop,TopAbs_EDGE);it.More();it.Next())
                if(it.Current().IsSame(edges[0]))return patch(loop,curved,tolerance);
        }
        throw runtime_error("所选边不在开放曲面的闭合边界上。");
    }
    auto loops=closedLoops(edges,tolerance);
    need(loops.size()==1,"请选择一个闭合环。有内孔的平面区域可选择完整草图。");
    return patch(loops.front(),curved,tolerance);
}
static vector<Shape> faces(const Shape &source,NSArray *refs){
    vector<Shape> result;
    std::set<int> used;
    for(D ref in refs){
        const int i=int(val(ref,@"face",-1));
        need(used.insert(i).second,"请勿重复选择同一个面。");
        result.push_back(at(source,TopAbs_FACE,i));
    }
    return result;
}
static Shape erase(const Shape &source,D f){
    D spec=f[@"surfaceSpec"];
    auto copy=isolated({source});
    auto removed=faces(copy,spec[@"faces"]);
    need(!removed.empty() && removed.size()<countOf(copy,TopAbs_FACE),"至少选一个要删除的面，并保留一部分原始曲面。");
    NSString *method=spec[@"method"];
    if([method isEqual:@"repair"]){
        int solids=countOf(copy,TopAbs_SOLID);
        need(solids>0,"删除并修补需要实体，请在开放曲面上选择直接删除。");
        BRepAlgoAPI_Defeaturing tool;
        tool.SetShape(copy);tool.SetRunParallel(false);
        for(auto &part:removed)tool.AddFaceToRemove(part);
        tool.Build();
        need(tool.IsDone() && !tool.HasErrors() && !tool.Shape().IsNull() && valid(tool.Shape()) &&
             countOf(tool.Shape(),TopAbs_SOLID)==solids,"不能延伸相邻面修补，请补选相关的面。");
        for(auto &part:removed)need(tool.IsDeleted(part),"部分面无法修补，未更改模型。");
        return tool.Shape();
    }
    vector<Shape> keep;
    TopTools_IndexedMapOfShape drop;
    for(auto &part:removed)drop.Add(part);
    for(TopExp_Explorer it(copy,TopAbs_FACE);it.More();it.Next())if(!drop.Contains(it.Current()))keep.push_back(it.Current());
    double gap=val(f[@"p"],@"sewTolerance",1.e-5);
    if([method isEqual:@"remove"])return knit(keep,gap,false,false,false);
    need([method isEqual:@"fill"] && countOf(source,TopAbs_SOLID)==1,"删除并填充需要单个闭合实体。");
    auto openings=closedLoops(freeEdges(compound(keep)),gap);
    for(auto &loop:openings)keep.push_back(patch(loop,true,gap));
    return knit(keep,gap,true,[spec[@"merge"] boolValue]);
}
static Shape offset(const Shape &source,D f){
    D spec=f[@"surfaceSpec"],p=f[@"p"];
    auto picked=faces(source,spec[@"faces"]);
    if(picked.empty()){
        need(countOf(source,TopAbs_SOLID)==0,"请先选择要复制或等距的实体面。");
        for(TopExp_Explorer it(source,TopAbs_FACE);it.More();it.Next())picked.push_back(it.Current());
    }
    double h=val(p,@"t",1);
    need(h>=0,"等距距离不能为负，可单击反向。");
    auto original=knit(picked,1.e-6,false,false,h>0);
    if(h==0)return original;
    if(val(p,@"reverse"))h=-h;
    if(picked.size()==1){
        auto face=TopoDS::Face(at(original,TopAbs_FACE,0));
        BRepAdaptor_Surface s(face);
        if(s.GetType()==GeomAbs_Plane){
            V normal=s.Plane().Axis().Direction();
            if(face.Orientation()==TopAbs_REVERSED)normal.Reverse();
            return move(face,h*normal);
        }
    }
    BRepOffsetAPI_MakeOffsetShape result;
    result.PerformByJoin(original,h,1.e-6,BRepOffset_Skin,false,false,GeomAbs_Intersection,true);
    need(result.IsDone() && !result.Shape().IsNull() && countOf(result.Shape(),TopAbs_FACE)>0 &&
         countOf(result.Shape(),TopAbs_SOLID)==0 && valid(result.Shape()),"等距失败，请减小距离或调整方向。");
    return result.Shape();
}
static Shape thick(const Shape &source,D f){
    if([f[@"surfaceSpec"][@"solid"] boolValue])return enclose(isolated({source}));
    need(countOf(source,TopAbs_SOLID)==0,"请选择曲面实体。");
    bool both=[f[@"surfaceSpec"][@"both"] boolValue];
    if(countOf(source,TopAbs_FACE)==1){
        auto face=TopoDS::Face(at(source,TopAbs_FACE,0));
        BRepAdaptor_Surface s(face);
        if(s.GetType()==GeomAbs_Plane){
            V n=s.Plane().Axis().Direction();
            if((face.Orientation()==TopAbs_REVERSED)!=bool(val(f[@"p"],@"reverse")))n.Reverse();
            double h=pos(f[@"p"],@"thickness",1);
            auto base=both?move(face,-h*n):Shape(face);
            return BRepPrimAPI_MakePrism(base,(both?2:1)*h*n,true).Shape();
        }
    }
    if(!both)return direct::thicken(source,f);
    // Both sides receive the entered value. The common source sheet vanishes
    // in the union, so the result has no internal coincident face.
    auto a=direct::thicken(source,f);
    NSMutableDictionary *op=[f mutableCopy],*p=[f[@"p"] mutableCopy];
    p[@"reverse"]=@(!val(p,@"reverse"));op[@"p"]=p;
    auto b=direct::thicken(source,op);
    auto first=TopoDS::Solid(at(a,TopAbs_SOLID,0)),second=TopoDS::Solid(at(b,TopAbs_SOLID,0));
    need(BRepLib::OrientClosedSolid(first) && BRepLib::OrientClosedSolid(second),"无法确定加厚面的方向。");
    auto out=booleanOp(first,second,"union");
    need(valid(out) && countOf(out,TopAbs_SOLID)==1 && abs(vol(out)-vol(a)-vol(b))<max(1.e-5,vol(out)*1.e-6),
         "两侧加厚的实体相交或不连通。");
    return out;
}
static Shape apply(Model &state,D f){
    D spec=f[@"surfaceSpec"],p=f[@"p"];
    string kind=str(f[@"kind"]),key=str(f[@"id"]),target=str(f[@"target"]),other=str(f[@"other"]);
    string output=key;
    vector<string> remove;
    bool preserve=[spec[@"keep"] boolValue];
    Shape shape;
    if(kind=="planar" || kind=="fillSurface"){
        if(f[@"sketchSource"]){
            need(kind=="planar","填充曲面需要闭合边线。");
            shape=makeShape(@"planar",f);
        }else shape=fromBoundary(state,f,kind=="fillSurface");
    }else if(kind=="offsetSurface"){
        shape=offset(get(state,target).s,f);
    }else if(kind=="heal"){
        shape=erase(get(state,target).s,f);output=target;
    }else if(kind=="knit"){
        NSArray *sources=spec[@"bodies"];
        need(sources.count>0 && sources.count<=128,"请选取 1 至 128 个待缝合曲面。");
        vector<Shape> parts;
        std::set<string> used;
        for(NSString *k in sources){
            auto id=str(k);
            need(used.insert(id).second,"重复的缝合曲面。");
            auto s=get(state,id).s;
            need(countOf(s,TopAbs_SOLID)==0 && countOf(s,TopAbs_FACE)>0,"缝合仅适用于曲面实体。");
            parts.push_back(s);
            if(!preserve)remove.push_back(id);
        }
        shape=knit(parts,val(p,@"sewTolerance",1.e-5),[spec[@"solid"] boolValue],[spec[@"merge"] boolValue]);
    }else if(kind=="thicken" || kind=="thickCut"){
        shape=thick(get(state,target).s,f);
        if(kind=="thickCut"){
            need(other!=target,"请选择要切除的实体。");
            shape=booleanOp(get(state,other).s,shape,"cut");
            output=other;
            if(!preserve)remove.push_back(target);
        }else if(!preserve)output=target;
    }else throw runtime_error("未知曲面操作。");
    need(!shape.IsNull() && countOf(shape,TopAbs_FACE)>0 && valid(shape),"曲面无效，已保留原模型。");
    if(output==key)state[key]={shape,str(f[@"name"]),str(f[@"color"])};
    else state.at(output).s=shape;
    for(auto &id:remove)state.erase(id);
    return shape;
}
}
