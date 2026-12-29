#pragma once
#include <BRepAlgoAPI_Defeaturing.hxx>
#include <BRepPrimAPI_MakeHalfSpace.hxx>

// Direct features are computed from the unmodified input body. A failed edit
// must leave the volume and the feature history at the last successful state.
namespace direct {
static Shape rib(D op){
    Plane pl(op);D p=op[@"p"];
    NSArray *ends=op[@"points"];
    need(ends.count==2 && [ends[0] count]==2 && [ends[1] count]==2,"请在平面上指定筋的两个端点。");
    auto pos2=[&](NSArray *a){return pl.pt([a[0] doubleValue],[a[1] doubleValue]);};
    P a=pos2(ends[0]),b=pos2(ends[1]);
    need(a.Distance(b)>.001,"筋的两个端点需要分开");
    V axis(a,b);axis.Normalize();
    V normal=pl.n,across=pl.n.Crossed(axis);
    if(val(p,@"reverse"))normal.Reverse();
    double h0=pos(p,@"height",10),h1=val(p,@"uneven")?pos(p,@"height2",5):h0;
    double w=pos(p,@"thickness",3);
    double degrees=val(p,@"ribDraft")?val(p,@"draftAngle",1):0;
    need(abs(degrees)<89,"筋的拔模角度须小于 89°");
    double slope=tan(degrees*M_PI/180.);
    if(val(p,@"flipDraft"))slope=-slope;
    int side=val(p,@"ribSide");
    double center=side==1?w*.5:side==2?-w*.5:0;
    auto section=[&](P origin,double h){
        P bottom=origin.Translated(center*across);
        P top=bottom.Translated(h*normal);
        double width=w*.5-h*slope;
        need(width>.0001,"筋的上边缘消失，请减小拔模角度或增加厚度");
        return polygon({bottom.Translated(-.5*w*across),bottom.Translated(.5*w*across),
                        top.Translated(width*across),top.Translated(-width*across)},true);
    };
    BRepOffsetAPI_ThruSections blend(true,true,1.e-7);
    blend.CheckCompatibility(false);
    blend.AddWire(section(a,h0));blend.AddWire(section(b,h1));blend.Build();
    need(blend.IsDone(),"筋构造失败");
    return blend.Shape();
}
static Shape joinRib(const Shape &source,D f){
    Shape tool=rib(f);
    auto result=booleanOp(source,tool,"union");
    need(countOf(result,TopAbs_SOLID)<=countOf(source,TopAbs_SOLID),"筋需要连接到所选实体的表面");
    need(vol(result)>vol(source)+1.e-6,"筋完全位于实体内，请检查方向");
    return result;
}

static Shape cap(const Shape &body,D f){
    D p=f[@"p"];
    auto face=TopoDS::Face(at(body,TopAbs_FACE,int(val(p,@"face",-1))));
    BRepAdaptor_Surface basis(face);
    need(basis.GetType()==GeomAbs_Plane && countOf(face,TopAbs_WIRE)==1,"圆顶需要无内孔的圆形平面");
    V normal=basis.Plane().Axis().Direction();if(face.Orientation()==TopAbs_REVERSED)normal.Reverse();
    if(val(p,@"lower"))normal.Reverse();
    P center;double radius=0;
    for(TopExp_Explorer ex(face,TopAbs_EDGE);ex.More();ex.Next()){
        BRepAdaptor_Curve edge(TopoDS::Edge(ex.Current()));
        need(edge.GetType()==GeomAbs_Circle,"圆顶需要圆形端面");
        auto c=edge.Circle();
        if(radius==0){center=c.Location();radius=c.Radius();}
        need(center.Distance(c.Location())<1.e-6 && abs(radius-c.Radius())<1.e-6,"请选择完整圆形端面");
    }
    need(radius>.001 && abs(area(face)-M_PI*radius*radius)<max(1.e-5,radius*radius*1.e-6),"请选择完整圆形端面");
    double h=pos(p,@"height",5);
    need(h<=radius+1.e-7,"当前圆顶高度不能大于端面半径");
    double r=(radius*radius+h*h)/(2*h);
    P origin=center.Translated((h-r)*normal);
    double angle=atan2(r-h,radius);
    return BRepPrimAPI_MakeSphere(gp_Ax2(origin,normal),r,angle,M_PI*.5).Shape();
}
static Shape dome(const Shape &source,D f){
    return booleanOp(source,cap(source,f),val(f[@"p"],@"lower")?"cut":"union");
}

static Shape heal(const Shape &source,D f){
    Shape base=BRepBuilderAPI_Copy(source,true,false).Shape();
    auto face=at(base,TopAbs_FACE,int(val(f[@"p"],@"face",-1)));
    need(countOf(base,TopAbs_SOLID)>0,"删除并修补面需要实体");
    BRepAlgoAPI_Defeaturing tool;
    tool.SetShape(base);tool.SetRunParallel(false);tool.AddFaceToRemove(face);
    tool.Build();
    need(tool.IsDone() && !tool.HasErrors() && !tool.Shape().IsNull() && tool.IsDeleted(face),"无法通过延伸相邻面修补，请选择其他面");
    auto result=tool.Shape();
    need(valid(result) && countOf(result,TopAbs_SOLID)==countOf(base,TopAbs_SOLID),"修补未得到闭合实体");
    return result;
}

static Shape thicken(const Shape &source,D f){
    need(countOf(source,TopAbs_SOLID)==0 && countOf(source,TopAbs_FACE)>0,"请选择开放曲面或曲面组");
    auto base=BRepBuilderAPI_Copy(source,true,false).Shape();
    auto shells=countOf(base,TopAbs_SHELL);
    need(shells==1 || (shells==0 && countOf(base,TopAbs_FACE)==1),"请选择单个相连曲面组");
    auto wall=at(base,shells?TopAbs_SHELL:TopAbs_FACE,0);
    double h=pos(f[@"p"],@"thickness",1);
    if(val(f[@"p"],@"reverse"))h=-h;
    BRepOffsetAPI_MakeThickSolid op;
    op.MakeThickSolidBySimple(wall,h);
    need(op.IsDone() && !op.Shape().IsNull(),"加厚失败，请减小厚度或反向");
    Shape result=op.Shape();
    need(valid(result) && countOf(result,TopAbs_SOLID)>0 && vol(result)>1e-7,"加厚后未形成有效实体，请更改厚度或方向");
    return result;
}

static pair<Shape,Shape> split(const Shape &source,D f){
    auto base=BRepBuilderAPI_Copy(source,true,false).Shape();
    D p=f[@"p"];Plane pl(f);V normal=pl.n;
    P origin=pl.o.Translated(val(p,@"distance")*normal);
    if(val(p,@"reverse"))normal.Reverse();
    auto plane=BRepBuilderAPI_MakeFace(gp_Pln(origin,normal)).Face();
    auto side=[&](int sign){
        auto limit=BRepPrimAPI_MakeHalfSpace(plane,origin.Translated(double(sign)*normal)).Solid();
        BRepAlgoAPI_Common op(base,limit);
        need(op.IsDone() && !op.Shape().IsNull() && countOf(op.Shape(),TopAbs_SOLID)>0,"分割平面没有穿过实体");
        auto result=clean(op.Shape());
        need(valid(result) && vol(result)>1.e-7,"分割后产生无效体或零厚度碎片");
        return result;
    };
    auto behind=side(-1),ahead=side(1);
    double volume=vol(base);
    need(abs(vol(behind)+vol(ahead)-volume)<max(1.e-5,1.e-7*volume),"分割前后体积不一致，已取消");
    return {behind,ahead};
}

static Shape change(const Shape &body,D f){
    auto kind=str(f[@"kind"]);
    if(kind=="heal")return heal(body,f);
    if(kind=="dome")return dome(body,f);
    if(kind=="thicken")return thicken(body,f);
    if(kind=="rib")return joinRib(body,f);
    if(kind=="split"){
        auto pair=split(body,f);
        return val(f[@"p"],@"keepSide")==1?pair.first:pair.second;
    }
    throw runtime_error("不支持的实体编辑命令");
}
}
