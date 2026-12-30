#pragma once

namespace faceBlend {
static vector<TopoDS_Edge> sharedEdges(const Shape &first,const Shape &second) {
    auto a=allEdges(first),b=allEdges(second);
    vector<TopoDS_Edge> result;
    for(int i=1;i<=a.Extent();++i){
        const auto e=TopoDS::Edge(a(i));
        if(b.Contains(e) && !BRep_Tool::Degenerated(e))result.push_back(e);
    }
    return result;
}
static TopoDS_Face selected(const Shape &body,D p,NSString *field){
    double index=val(p,field,-1);
    need(index>=0 && floor(index)==index,"请选择所有圆角参考面。");
    return TopoDS::Face(at(body,TopAbs_FACE,int(index)));
}
static Shape join(const Shape &body,D p,NSMutableArray *created){
    auto first=selected(body,p,@"sideA"),second=selected(body,p,@"sideB");
    need(!first.IsSame(second),"面圆角需要两个不同的面。");
    auto edges=sharedEdges(first,second);
    need(!edges.empty(),"两个面没有共同的边线，请选取两个相邻面。");
    BRepFilletAPI_MakeFillet blend(body);
    const double radius=pos(p,@"r");
    bool used=false;
    for(const auto &e:edges){
        if(!blend.Contour(e))blend.Add(radius,e);
        used|=blend.Contour(e)>0;
    }
    need(used,"两个面已相切，未找到可以圆角化的棱边。");
    blend.Build();
    need(blend.IsDone(),"面圆角失败，请减小半径或改选相邻面。");
    return finishEdges(blend,edges,created);
}
struct OrientedPlane{
    P origin;
    V n;
    explicit OrientedPlane(const TopoDS_Face &face){
        BRepAdaptor_Surface a(face);
        need(a.GetType()==GeomAbs_Plane,"完整圆角目前需要三个平面。");
        n=a.Plane().Axis().Direction();origin=a.Plane().Location();
        if(face.Orientation()==TopAbs_REVERSED)n.Reverse();
    }
};
// Cut one continuous half-cylinder tangent to the two original side planes.
// Two constant-radius fillets at exactly half thickness would leave a zero-
// width face. Intersecting a closed section also retains pre-existing bores.
static Shape full(const Shape &body,D p,NSMutableArray *created){
    auto a=selected(body,p,@"sideA"),b=selected(body,p,@"sideB"),mid=selected(body,p,@"middleFace");
    need(!a.IsSame(b) && !mid.IsSame(a) && !mid.IsSame(b),"完整圆角的三个面必须各不相同。");
    need(countOf(body,TopAbs_SOLID)==1,"完整圆角需要单一封闭实体。");
    auto side1=sharedEdges(a,mid),side2=sharedEdges(b,mid);
    need(!side1.empty() && !side2.empty(),"中心面必须同时与两个侧面相邻。");
    OrientedPlane first(a),second(b),center(mid);
    need(first.n.Dot(second.n)<-1.+1.e-10 && abs(first.n.Dot(center.n))<1.e-8,
         "请选择一对相对的平行侧面，以及与它们垂直的中心面。");
    const double radius=V(second.origin,first.origin).Dot(first.n)/2;
    need(radius>.0005,"两个侧面必须在实体的相对外侧。");
    const V u=center.n,v=first.n,w=u.Crossed(v).Normalized();
    const P front=center.origin.Translated(v*(V(center.origin,first.origin).Dot(v)-radius));
    auto depth=termination::span(body,front,u);
    auto width=termination::span(body,front,v);
    auto length=termination::span(body,front,w);
    const double tol=1.e-5;
    need(depth.first < -radius-tol && abs(depth.second)<tol && abs(width.first+radius)<tol &&
         abs(width.second-radius)<tol,"选中面未包围实体的整个端部，或实体深度不足。");
    const double span=length.second-length.first;
    need(span>tol && countOf(mid,TopAbs_WIRE)==1 &&
         abs(area(mid)-span*2*radius)<max(tol,span*radius*1.e-8),
         "请选择覆盖整个宽度、没有开孔的矩形端面。");
    // Do not remove material from a separate projection behind a short side wall.
    for(const auto &side:{a,b}){
        const auto reach=termination::span(side,front,u);
        need(reach.first <= -radius+tol && abs(reach.second)<tol,"侧面的长度小于圆角半径。");
    }
    auto pointOn=[&](double x,double y){return front.Translated(x*u+y*v+(length.first-1)*w);};
    P low=pointOn(-radius,-radius),high=pointOn(-radius,radius);
    P leftLow=pointOn(depth.first-1,-radius),leftHigh=pointOn(depth.first-1,radius);
    GC_MakeArcOfCircle round(low,pointOn(0,0),high);
    need(round.IsDone(),"无法创建相切的完整圆弧。");
    BRepBuilderAPI_MakeWire contour;
    contour.Add(BRepBuilderAPI_MakeEdge(leftLow,low).Edge());
    contour.Add(BRepBuilderAPI_MakeEdge(round.Value()).Edge());
    contour.Add(BRepBuilderAPI_MakeEdge(high,leftHigh).Edge());
    contour.Add(BRepBuilderAPI_MakeEdge(leftHigh,leftLow).Edge());
    need(contour.IsDone(),"完整圆角截面未闭合。");
    auto prism=termination::prism(BRepBuilderAPI_MakeFace(contour.Wire()).Face(),w*(span+2));
    auto result=booleanOp(body,prism,"common");
    need(countOf(result,TopAbs_SOLID)==1,"完整圆角将实体切成了多个部分。");
    int i=0;double lateralArea=0;
    const auto axisPoint=front.Translated(-radius*u);
    for(TopExp_Explorer it(result,TopAbs_FACE);it.More();it.Next(),++i){
        BRepAdaptor_Surface s(TopoDS::Face(it.Current()));
        if(s.GetType()!=GeomAbs_Cylinder)continue;
        const auto c=s.Cylinder();
        if(abs(c.Radius()-radius)>tol || !w.IsParallel(c.Axis().Direction(),1.e-7) ||
            V(axisPoint,c.Location()).Crossed(w).Magnitude()>tol)continue;
        lateralArea+=area(it.Current());
        if(created)[created addObject:@(i)];
    }
    const double expected=M_PI*radius*span;
    need(abs(lateralArea-expected)<max(tol,expected*1.e-7),
         "圆角面被孔或局部缺口截断。请在完整圆角之后再创建这些特征。");
    return result;
}
}
