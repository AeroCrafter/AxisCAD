#pragma once

// Intersections are solved against the current upstream B-reps in model space.
// Angles are positive in the local travel direction of each side of the sketch.
namespace turn {
struct Axis{
    P pivot;
    V direction,radial;
};
struct Extent{
    double radians;
    bool trim=false;
    P point;
    V inside;
};
static Shape linked(const Model *model,D ref){
    need(model && ref && [ref[@"body"] length],"请先选择旋转参考。");
    return get(*model,str(ref[@"body"])).s;
}
static Axis axisFrom(D p,D ref,const Model *model,const Plane &pl,const Shape &seed,bool radialRequired){
    double tilt=val(p,@"axisAngle")*M_PI/180.;
    V along=sin(tilt)*pl.u+cos(tilt)*pl.v;
    V across=cos(tilt)*pl.u-sin(tilt)*pl.v;
    P pivot=pl.o.Translated(val(p,@"pivot")*across);
    if(ref){
        auto edge=TopoDS::Edge(edgeOf(linked(model,ref),int(val(ref,@"edge"))));
        BRepAdaptor_Curve curve(edge);
        need(curve.GetType()==GeomAbs_Line,"旋转轴需要一条直线边。");
        P a=curve.Value(curve.FirstParameter()),b=curve.Value(curve.LastParameter());
        need(a.Distance(b)>1.e-6,"旋转轴长度为零。");
        along=V(a,b).Normalized();
        if((edge.Orientation()==TopAbs_REVERSED)!=[ref[@"axisReverse"] boolValue])along.Reverse();
        need(abs(along.Dot(pl.n))<1.e-7 && abs(V(pl.o,a).Dot(pl.n))<1.e-5,
             "所选直线边必须在草图平面内。");
        // Keep the pivot close to the sketch even when the driving edge is far away.
        pivot=a.Translated(V(a,pl.o).Dot(along)*along);
        across=along.Crossed(pl.n).Normalized();
    }
    if(radialRequired || ref){
        auto limits=termination::span(seed,pivot,across);
        need(limits.first>=-1.e-6 || limits.second<=1.e-6,"旋转轴穿过截面，请选择轮廓一侧的轴。");
        if(abs(limits.second)<abs(limits.first))across.Reverse();
    }
    if(val(p,@"flipRev"))along.Reverse();
    return {pivot,along,across};
}
static double sweepTo(const Axis &axis,P target){
    V radial(axis.pivot,target);
    radial-=radial.Dot(axis.direction)*axis.direction;
    need(radial.Magnitude()>1.e-6,"所选顶点在旋转轴上，不能确定终止角。");
    radial.Normalize();
    double angle=atan2(radial.Dot(axis.direction.Crossed(axis.radial)),radial.Dot(axis.radial));
    need(abs(angle)>1.e-8,"参考与起始截面重合。整周旋转请指定 360°。");
    return angle<0 ? angle+2*M_PI:angle;
}
static Extent limit(const Shape &seed,const Axis &axis,const Model *model,D ref,double blind){
    if(!ref)return {blind};
    Shape reference=linked(model,ref);
    if([ref[@"kind"] isEqual:@"vertex"]){
        TopTools_IndexedMapOfShape vertices;
        TopExp::MapShapes(reference,TopAbs_VERTEX,vertices);
        const double index=val(ref,@"vertex");
        need(index>0 && index==floor(index) && index<=vertices.Extent(),"旋转终止顶点已改变。");
        auto v=TopoDS::Vertex(vertices(int(index)));
        if(val(ref,@"face",-1)>=0){
            TopTools_IndexedMapOfShape ends;
            TopExp::MapShapes(at(reference,TopAbs_FACE,int(val(ref,@"face"))),TopAbs_VERTEX,ends);
            need(ends.Contains(v),"原终止顶点已离开所选面，请重新选择。");
        }
        return {sweepTo(axis,BRep_Tool::Pnt(v))};
    }
    const bool offset=[ref[@"kind"] isEqual:@"offset"];
    need(offset || [ref[@"kind"] isEqual:@"plane"],"无法识别旋转终止类型。");
    auto face=TopoDS::Face(at(reference,TopAbs_FACE,int(val(ref,@"face",-1))));
    BRepAdaptor_Surface surface(face);
    need(surface.GetType()==GeomAbs_Plane,"请选择一个平面作为旋转终止面。");
    auto plane=surface.Plane();
    V n(plane.Axis().Direction());
    P point=plane.Location();
    const double along=n.Dot(axis.direction);
    need(abs(along)<1.-1e-10,"终止面垂直于旋转轴，无法截断整个截面。");
    const double gap=offset?val(ref,@"gap"):0;
    need(gap>=0,"等距距离不能为负。");
    // A plane through the axis defines two possible rays. The selected
    // face's side disambiguates a long (>180 degree) sweep from a short one.
    if(abs(along)<1.e-8 && plane.Distance(axis.pivot)<1.e-6 && gap<1.e-9){
        GProp_GProps props;BRepGProp::SurfaceProperties(face,props,1.e-7);
        P center=props.CentreOfMass();
        V centerRay(axis.pivot,center);
        if(centerRay.Crossed(axis.direction).Magnitude()<1.e-6){
            V ray=n.Crossed(axis.direction).Normalized();
            if(ray.Dot(axis.direction.Crossed(axis.radial))<0)ray.Reverse();
            center=axis.pivot.Translated(ray);
        }
        return {sweepTo(axis,center)};
    }
    auto distances=termination::span(seed,point,n);
    need(distances.first>1.e-6 || distances.second< -1.e-6,"指定的终止面穿过起始轮廓。");
    if(distances.second<0)n.Reverse();
    point=point.Translated(([ref[@"reverse"] boolValue]?-gap:gap)*n);
    need(termination::span(seed,point,n).first>1.e-6,"等距面与起始轮廓相交。");
    const double a=n.Dot(axis.radial),b=n.Dot(axis.direction.Crossed(axis.radial));
    // For points on one side of the axis the extrema occur at the same
    // angular station. The first minimum bounds the first intersection of
    // every circular path. If it still misses the plane no complete end exists.
    double stop=atan2(b,a)+M_PI;
    if(stop<1.e-10)stop+=2*M_PI;
    auto farthest=[&](double angle){
        V rotated=n.Rotated(gp_Ax1(axis.pivot,axis.direction),-angle);
        return termination::span(seed,axis.pivot,rotated).second+V(point,axis.pivot).Dot(n);
    };
    need(farthest(stop)<-1.e-6,"终止面不能截断每一条旋转轨迹。");
    double lo=0,hi=stop;
    for(int j=0;j<28;j++){
        const double mid=(lo+hi)*.5;
        if(farthest(mid)>0)lo=mid;else hi=mid;
    }
    return {min(stop,hi+1.e-5),true,point,n};
}
static Shape revolve(const Shape &seed,D f,const Model *model,const Plane &pl){
    D p=f[@"p"],refs=f[@"revolveRefs"];
    const bool mid=val(p,@"revMid"),two=val(p,@"revTwo")&&!mid;
    D forward=mid?nil:refs[@"forward"],reverse=two?refs[@"back"]:nil;
    const Axis axis=axisFrom(p,refs[@"axis"],model,pl,seed,forward||reverse);
    const double angle=(forward ? 0.:pos(p,@"angle",360))*M_PI/180.;
    Axis opposite=axis;opposite.direction.Reverse();
    auto first=limit(seed,axis,model,forward,mid ? angle*.5:angle);
    auto second=limit(seed,opposite,model,reverse,mid?angle*.5:two&&!reverse?pos(p,@"angle2",45)*M_PI/180.:0.);
    const double total=first.radians+second.radians;
    need(total<=2*M_PI+1.e-10,"两个方向的旋转发生重叠或超过 360°。");
    auto make=[](const Shape &profile,const Axis &a,double sweep){
        BRepPrimAPI_MakeRevol body(profile,gp_Ax1(a.pivot,a.direction),min(2*M_PI,sweep),true);
        need(body.IsDone(),"旋转失败，请检查轴线是否穿过轮廓。");
        return body.Shape();
    };
    if(!first.trim && !second.trim){
        auto start=second.radians>0?rotate(seed,axis.pivot,axis.direction,-second.radians):seed;
        return make(start,axis,total);
    }
    auto side=[&](const Axis &a,const Extent &end){
        auto body=make(seed,a,end.radians);
        if(!end.trim)return body;
        auto tool=termination::positiveSide(body,end.point,end.inside);
        BRepAlgoAPI_Common split(body,tool);
        need(split.IsDone() && valid(split.Shape()) &&
             countOf(split.Shape(),val(p,@"solid",1)?TopAbs_SOLID:TopAbs_FACE)>0,"终止面裁剪旋转体失败。");
        return split.Shape();
    };
    auto result=side(axis,first);
    if(second.radians>0){
        auto back=side(opposite,second);
        BRepAlgoAPI_Fuse join(result,back);
        need(join.IsDone() && valid(join.Shape()),"旋转两侧无法连接。");
        return clean(join.Shape());
    }
    return result;
}
}
