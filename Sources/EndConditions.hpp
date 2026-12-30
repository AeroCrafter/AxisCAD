#pragma once
#include <BRepPrimAPI_MakeBox.hxx>

// All stations are expressed along a unit direction in millimetres, including
// for sketches on a transformed support. Bound the actual shape in that frame.
namespace termination {
static pair<double,double> span(const Shape &shape,const P &origin,const V &direction){
    gp_Trsf local;
    local.SetTransformation(gp_Ax3(origin,gp_Dir(direction)));
    auto bounds=boxOf(BRepBuilderAPI_Transform(shape,local,false).Shape());
    return {bounds.CornerMin().Z(),bounds.CornerMax().Z()};
}
static Shape prism(const Shape &seed,V step){
    BRepPrimAPI_MakePrism feature(seed,step,true);
    need(feature.IsDone(),"无法从轮廓创建拉伸。");
    return feature.Shape();
}
static Shape positiveSide(const Shape &tool,const P &onPlane,const V &inside){
    // A bounded tool works for both solids and sheet faces. Classifying
    // open shells against an unbounded half-space loses faces in OCCT 7.8.
    const auto envelope=boxOf(tool);
    const P low=envelope.CornerMin(),high=envelope.CornerMax();
    const double reach=low.Distance(onPlane)+low.Distance(high)+1.;
    gp_Ax2 frame(onPlane,gp_Dir(inside));
    frame.SetLocation(onPlane.Translated(-reach*(V(frame.XDirection())+V(frame.YDirection()))));
    return BRepPrimAPI_MakeBox(frame,2*reach,2*reach,reach).Shape();
}
static Shape toPlane(const Shape &seed,const Plane &pl,D p,double start,bool sheet){
    need(p[@"endStation"]!=nil,"请选择终止面或顶点。");
    const double station=val(p,@"endStation");
    const double gap=val(p,@"limitPlane")==2 ? val(p,@"surfaceGap"):0;
    need(gap>=0,"等距距离不能为负。");
    P origin=pl.o.Translated(start*pl.n);
    V n=pl.n;
    if(p[@"endNX"]){
        n=V(val(p,@"endNX"),val(p,@"endNY"),val(p,@"endNZ"));
        need(n.Magnitude()>1e-8,"终止面的法向无效。");
        n.Normalize();
    }
    const double cosine=n.Dot(pl.n);
    need(abs(cosine)>1e-7,"拉伸方向与目标平面平行，无法到达终止面。");
    const double distance=station-n.Dot(V(origin.XYZ()));
    const double offset=gap*(val(p,@"translateGap")?abs(cosine):1)*(val(p,@"flipGap")?-1.:1.);
    if(n.IsParallel(pl.n,1.e-8)){
        const double depth=(distance-copysign(1.,distance)*offset)/cosine;
        need(abs(distance)>1e-5 && abs(depth)>1.e-5 && depth*distance*cosine>0,
             "起始面和终止面重合，或等距值超过可拉伸的长度。");
        return prism(seed,depth*pl.n);
    }
    const auto bounds=span(seed,origin,n);
    const double a=distance-bounds.first,b=distance-bounds.second;
    need((a>1e-5 && b>1e-5)||(a< -1e-5 && b< -1e-5),
         "目标平面穿过起始轮廓。请更改草图、起始等距或终止面。");
    const double side=copysign(1.,a);
    const double target=distance-side*offset;
    const double first=(target-bounds.first)/cosine,last=(target-bounds.second)/cosine;
    need(side*(target-bounds.first)>1e-5 && side*(target-bounds.second)>1e-5,
         "等距后的终止面穿过起始轮廓。");
    const double length=max(abs(first),abs(last));
    need(isfinite(length)&&length<1.e6,"拉伸长度超出范围，请选择其他终止面。");
    auto tool=prism(seed,copysign(length+max(.1,length*.01),first)*pl.n);
    const P onPlane=origin.Translated(target*n);
    auto half=positiveSide(tool,onPlane,-side*n);
    BRepAlgoAPI_Common trim(tool,half);
    need(trim.IsDone() && valid(trim.Shape()),"斜面裁剪失败，请检查参考平面和轮廓。");
    Shape result=trim.Shape();
    need(countOf(result,sheet?TopAbs_FACE:TopAbs_SOLID)>0,"终止面未形成有效拉伸。");
    return result;
}

// Follow the connected portion of each prism originating at the sketch.
// A residual which reaches the far cap indicates incomplete coverage. The
// operation then fails atomically instead of keeping a stray long extrusion.
static Shape toBody(const Shape &seed,const P &origin,V direction,const Shape &stop,bool next,bool sheet){
    need(!stop.IsNull() && countOf(stop,TopAbs_SOLID)>0,"请选择封闭实体作为终止参考。");
    need(!sheet,"曲面拉伸请选择平面或顶点作为终止参考。");
    const auto bounds=span(stop,origin,direction);
    need(bounds.second>1e-5,"当前方向无法到达实体，请反向拉伸。");
    const double end=bounds.second+max(1.,.02*(bounds.second-bounds.first));
    need(end<1.e6,"拉伸长度超出范围。");
    auto tool=prism(seed,end*direction);
    auto clipped=[&](BRepAlgoAPI_BooleanOperation& op)->Shape{
        TopTools_ListOfShape args,tools;
        args.Append(tool);tools.Append(stop);
        op.SetArguments(args);op.SetTools(tools);op.SetNonDestructive(true);op.Build();
        need(op.IsDone() && !op.Shape().IsNull(),"无法确定实体终止位置。");
        return op.Shape();
    };
    BRepAlgoAPI_Common common;
    BRepAlgoAPI_Cut subtract;
    // For a cut up to next the first contiguous layer is material. For a
    // boss up to a body the first layer is empty space before the obstacle.
    Shape regions=next ? clipped(common):clipped(subtract);
    vector<Shape> parts;
    double baseArea=0;
    for(TopExp_Explorer it(regions,TopAbs_SOLID);it.More();it.Next()){
        auto part=it.Current();
        auto interval=span(part,origin,direction);
        if(interval.first>1e-5)continue;
        need(interval.second<end-1e-5 && interval.second>1e-5,
             "目标实体没有完全截断轮廓，请调整方向或改选实体。");
        for(TopExp_Explorer faces(part,TopAbs_FACE);faces.More();faces.Next()){
            const auto face=TopoDS::Face(faces.Current());
            BRepAdaptor_Surface adaptor(face);
            if(adaptor.GetType()!=GeomAbs_Plane)continue;
            auto plane=adaptor.Plane();
            if(plane.Axis().Direction().IsParallel(gp_Dir(direction),1e-7) && plane.Distance(origin)<1e-6)
                baseArea+=area(face);
        }
        parts.push_back(part);
    }
    need(!parts.empty(),next?"请从切除实体的表面或内部向材料方向拉伸。":"轮廓已经位于终止实体内，或终止实体在相反方向。");
    double expected=area(seed);
    need(abs(baseArea-expected)<max(1e-6,expected*1e-7),
         "起始轮廓只有一部分位于有效区域内，请检查轮廓与实体的位置。");
    Shape result=parts.size()==1?parts.front():Shape(compound(parts));
    need(valid(result) && vol(result)>1e-8,"终止条件未产生有效的封闭实体。");
    return result;
}
}
