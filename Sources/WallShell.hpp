#pragma once
#include <BRepOffset_MakeOffset.hxx>

// Every removed face and every thickness exception is a reference to the
// body immediately before the shell, never a face of a preview.
namespace wallShell {
struct PlaneStop {
    V normal;
    P anchor;
    double allowance;
};
static void checkClearance(const Shape &base,const vector<TopoDS_Face> &faces,
                           const vector<double> &thickness,bool outside){
    vector<PlaneStop> walls;
    Bnd_Box bounds;
    BRepBndLib::AddOptimal(base,bounds,false,false);
    need(!bounds.IsVoid() && !bounds.IsOpen(),"实体范围无效。");
    P lo=bounds.CornerMin(),hi=bounds.CornerMax();
    for(size_t i=0;i<faces.size();i++){
        BRepAdaptor_Surface c(faces[i],false);
        const bool reverse=faces[i].Orientation()==TopAbs_REVERSED;
        if(c.GetType()==GeomAbs_Cylinder && (reverse==outside)){
            need(thickness[i]<c.Cylinder().Radius()-1.e-6,"壁厚达到圆柱半径，请减小厚度。");
        }
        if(outside || c.GetType()!=GeomAbs_Plane)continue;
        V normal(c.Plane().Axis().Direction());
        if(reverse)normal.Reverse();
        P far(normal.X()>0?hi.X():lo.X(),normal.Y()>0?hi.Y():lo.Y(),normal.Z()>0?hi.Z():lo.Z());
        P anchor=c.Plane().Location();
        // Use only exterior support planes. Blind pockets should not limit
        // an unrelated wall on the other side of the part.
        if(abs(normal.Dot(V(anchor,far)))>1.e-5)continue;
        for(const auto &wall:walls){
            if(normal.Dot(wall.normal)>-1+1.e-9)continue;
            const double gap=normal.Dot(V(wall.anchor,anchor));
            if(gap>1.e-6)
                need(thickness[i]+wall.allowance<gap-1.e-6,"相对壁厚合计已达到可用间距，请减小厚度。");
        }
        walls.push_back({normal,anchor,thickness[i]});
    }
}
static Shape make(const Shape &s,D f) {
    D p=f[@"p"];
    double t=pos(p,@"t");
    const bool outward=[p[@"outward"] boolValue];
    need(countOf(s,TopAbs_SOLID)==1,"请选择单个封闭实体进行抽壳。");
    const Shape base=at(s,TopAbs_SOLID,0);
    vector<TopoDS_Face> faces;
    for(TopExp_Explorer it(base,TopAbs_FACE);it.More();it.Next())faces.push_back(TopoDS::Face(it.Current()));
    need(!faces.empty() && faces.size()==countOf(s,TopAbs_FACE),"无法区分实体和独立曲面。");
    NSArray *selection=f[@"shellFaces"];
    need([selection isKindOfClass:NSArray.class] && selection.count<=512,"抽壳面列表无效。");
    const double sign=outward?1:-1;
    vector<double> thickness(faces.size(),t);
    vector<bool> selected(faces.size(),false);
    int openings=0;
    for(D item in selection){
        double raw=val(item,@"face",-1);
        need(raw>=0 && floor(raw)==raw && raw<faces.size(),"抽壳参考面已改变，请重新选择。");
        int i=int(raw);
        need(!selected[i],"同一面只能选择一次，移除的面不能设置壁厚。");
        selected[i]=true;
        if(item[@"thickness"])thickness[i]=pos(item,@"thickness");
        else {thickness[i]=0;openings++;}
    }
    need(openings<faces.size(),"不能移除全部面。");
    checkClearance(base,faces,thickness,outward);
    BRepOffset_MakeOffset offset;
    offset.Initialize(base,t*sign,1.e-5,BRepOffset_Skin,false,false,GeomAbs_Intersection);
    for(size_t i=0;i<faces.size();i++){
        if(!thickness[i])offset.AddFace(faces[i]);
        else if(selected[i] && abs(thickness[i]-t)>1.e-10)offset.SetOffsetOnFace(faces[i],thickness[i]*sign);
    }
    if(openings)offset.MakeThickSolid();else offset.MakeOffsetShape();
    need(offset.IsDone() && !offset.Shape().IsNull(),"偏移面无法相交，请减小厚度或更换移除面。");
    Shape out=offset.Shape();
    const double initial=vol(base);
    if(!openings){
        // No faces to remove means a closed internal cavity. A plain offset
        // alone would incorrectly fill the original body with solid material.
        need(valid(out) && countOf(out,TopAbs_SOLID)==1,"无法构造封闭内腔。");
        const double delta=outward?vol(out)-initial:initial-vol(out);
        need(delta>1.e-9,"壁厚使内腔消失。");
        BRepAlgoAPI_Cut hollow(outward?out:base,outward?base:out);
        need(hollow.IsDone(),"无法从外壁扣除封闭内腔。");
        out=hollow.Shape();
        need(valid(out) && countOf(out,TopAbs_SHELL)>=2 &&
            abs(vol(out)-delta)<max(1.e-4,1.e-5*initial),"内外壁交叉，请减小厚度。");
    }
    need(valid(out) && countOf(out,TopAbs_SOLID)==1,"抽壳产生了断开或无效的实体。");
    GProp_GProps props;volumeIntegrals(out,props);
    const double v=props.Mass();
    need(isfinite(v) && v>1.e-9 && (outward || v<initial-1.e-9),"抽壳后无有效壁厚，请检查开口和尺寸。");
    return out;
}
}
