#pragma once
#include <GProp_PrincipalProps.hxx>

// OCCT measures length in document millimetres. Each component contributes
// its own exact volume integrals, shifted into a common frame by GProp.
namespace physical {
static NSArray *tensor(const gp_Mat &m) {
    NSMutableArray *rows=[NSMutableArray array];
    for(int i=1;i<=3;i++)[rows addObject:@[@(m.Value(i,1)),@(m.Value(i,2)),@(m.Value(i,3))]];
    return rows;
}
static NSArray *vectorValue(const V &v){return @[@(v.X()),@(v.Y()),@(v.Z())];}
static D properties(const Model &model,D query){
    double volume=0,areaSum=0;
    gp_XYZ firstMoment(0,0,0);
    D densities=query[@"densities"];
    GProp_GProps weighted;
    NSMutableArray *components=[NSMutableArray array];
    NSMutableArray *missing=[NSMutableArray array];
    NSMutableSet *seen=[NSMutableSet set];
    int solids=0;
    for(NSString *key in query[@"keys"]){
        if([seen containsObject:key])continue;
        [seen addObject:key];
        auto shape=get(model,str(key)).s;
        double density=0,local=0;
        if(densities[key]){
            density=val(densities,key);
            need(density>0 && density<1.e5,"密度应为有限正值，请重新指定材质");
        }
        for(TopExp_Explorer ex(shape,TopAbs_SOLID);ex.More();ex.Next()){
            GProp_GProps props;
            BRepGProp::VolumeProperties(ex.Current(),props,1e-6,true);
            if(props.Mass()<0){
                props=GProp_GProps();
                BRepGProp::VolumeProperties(ex.Current().Reversed(),props,1e-6,true);
            }
            double v=props.Mass();
            if(v<=1e-12)continue;
            if(solids==0)weighted=GProp_GProps(props.CentreOfMass());
            solids++;local+=v;volume+=v;
            firstMoment+=props.CentreOfMass().XYZ()*v;
            areaSum+=area(ex.Current());
            if(density>0)weighted.Add(props,density/1000.);
        }
        if(local>0){
            NSMutableDictionary *entry=[@{@"key":key,@"volume":@(local)} mutableCopy];
            if(density>0){entry[@"mass"]=@(density*local/1000.);entry[@"density"]=@(density);}
            else [missing addObject:key];
            [components addObject:entry];
        }
    }
    need(volume>1.e-9,"请选择具有体积的实体");
    auto volumeCenter=vec(P(firstMoment/volume));
    NSMutableDictionary *result=[@{@"volume":@(volume),@"area":@(areaSum),@"solidCount":@(solids),
        @"center":volumeCenter,@"volumeCenter":volumeCenter,@"components":components,@"missing":missing} mutableCopy];
    if(missing.count==0 && weighted.Mass()>0){
        result[@"mass"]=@(weighted.Mass());
        result[@"center"]=vec(weighted.CentreOfMass());
        result[@"inertia"]=tensor(weighted.MatrixOfInertia());
        auto principal=weighted.PrincipalProperties();
        double a,b,c;principal.Moments(a,b,c);
        result[@"principal"]=@[@(a),@(b),@(c)];
        result[@"axes"]=@[vectorValue(principal.FirstAxisOfInertia()),vectorValue(principal.SecondAxisOfInertia()),vectorValue(principal.ThirdAxisOfInertia())];
    }
    return result;
}
static D section(const Model &model,D query) {
    auto body=get(model,str(query[@"id"])).s;
    auto face=TopoDS::Face(at(body,TopAbs_FACE,int(val(query,@"face",-1))));
    BRepAdaptor_Surface surf(face);
    need(surf.GetType()==GeomAbs_Plane,"截面属性需要平面，请改选一个平面。");
    V n=surf.Plane().Axis().Direction();if(face.Orientation()==TopAbs_REVERSED)n.Reverse();
    V guide=abs(n.X())<.93?V(1,0,0):V(0,1,0);
    V v=n.Crossed(guide).Normalized(),u=v.Crossed(n);
    Shape region=face;
    if(D other=query[@"other"]){
        auto otherBody=get(model,str(other[@"id"])).s;
        auto extra=TopoDS::Face(at(otherBody,TopAbs_FACE,int(val(other,@"face",-1))));
        BRepAdaptor_Surface plane(extra);
        need(plane.GetType()==GeomAbs_Plane &&
             plane.Plane().Axis().Direction().IsParallel(surf.Plane().Axis().Direction(),1.e-8) &&
             surf.Plane().Distance(plane.Plane().Location())<=1.e-6,
             "截面属性需要两个共面的平面。");
        // Unify first so coincident areas and internal seams do not contribute
        // twice to either the area or the total boundary length.
        BRepAlgoAPI_Fuse joined(face,extra);
        need(joined.IsDone() && !joined.Shape().IsNull(),"所选面无法合并为截面。");
        region=clean(joined.Shape());
    }
    GProp_GProps areaProps,edgeProps;
    BRepGProp::SurfaceProperties(region,areaProps,1e-7);
    BRepGProp::LinearProperties(region,edgeProps);
    double a=areaProps.Mass();
    need(a>1.e-10,"截面面积过小");
    auto m=areaProps.MatrixOfInertia();
    double uu=u.XYZ().Dot(m*u.XYZ()),vv=v.XYZ().Dot(m*v.XYZ()),uv=u.XYZ().Dot(m*v.XYZ());
    double avg=.5*(uu+vv),rad=hypot(.5*(uu-vv),uv);
    double direction=rad>1.e-10*avg?.5*atan2(2*uv,uu-vv)*180./M_PI:0;
    return @{@"isSection":@YES,@"area":@(a),@"perimeter":@(edgeProps.Mass()),
        @"center":vec(areaProps.CentreOfMass()),@"u":vectorValue(u),@"v":vectorValue(v),
        @"normal":vectorValue(n),@"iu":@(uu),@"iv":@(vv),@"iuv":@(-uv),@"polar":@(uu+vv),
        @"principal":@[@(avg+rad),@(max(0.,avg-rad))],@"hasDirection":@(rad>1.e-10*avg),
        @"angle":@(direction),@"radii":@[@(sqrt(max(0.,uu/a))),@(sqrt(max(0.,vv/a)))]};
}
}
