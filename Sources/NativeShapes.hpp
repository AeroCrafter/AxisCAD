// Accept only solids whose analytic surfaces, extents and mass agree with the
// complete extrusion. Never infer a rectangular solid from a display mesh.
static D native2025Shape(const Shape &s) {
    constexpr double tol = 1.e-6; // mm
    auto bounds = boxOf(s);
    P lo = bounds.CornerMin(), hi = bounds.CornerMax();
    double x = hi.X()-lo.X(), y = hi.Y()-lo.Y(), z = hi.Z()-lo.Z();
    need(countOf(s, TopAbs_SOLID)==1 && countOf(s, TopAbs_SHELL)==1 &&
         min({x,y,z})>=.01 && max({x,y,z})<=10000.,
         "Mac 直写仅支持单个闭合实体，各方向尺寸须在 0.01 至 10000 mm 之间。");
    const char *unsupported="此实体超出 Mac 直写范围。仅支持轴对齐的长方体、Z 向圆柱和同轴圆管，无法保留其他切除、倒角或曲面。";
    bool sides[3][2]={};
    int planes=0;
    vector<double> radii;
    const double centreX=(lo.X()+hi.X())/2, centreY=(lo.Y()+hi.Y())/2;
    for(TopExp_Explorer i(s,TopAbs_FACE); i.More(); i.Next()) {
        BRepAdaptor_Surface f(TopoDS::Face(i.Current()));
        if (f.GetType()==GeomAbs_Plane) {
            auto plane=f.Plane();
            auto n=plane.Axis().Direction();
            int axis=0;
            for(int a=1; a<=3; ++a) if(abs(n.Coord(a))>1.-1.e-13) axis=a;
            need(axis!=0,unsupported);
            double v=plane.Location().Coord(axis);
            bool upper=abs(v-hi.Coord(axis))<tol;
            need((upper || abs(v-lo.Coord(axis))<tol) && !sides[axis-1][upper],unsupported);
            sides[axis-1][upper]=true;
            ++planes;
        } else if(f.GetType()==GeomAbs_Cylinder) {
            auto c=f.Cylinder();
            need(abs(c.Axis().Direction().Z())>1.-1.e-13 &&
                 hypot(c.Location().X()-centreX,c.Location().Y()-centreY)<tol,unsupported);
            radii.push_back(c.Radius());
        } else need(false,unsupported);
    }
    NSString *kind=@"box";
    double inner=0, v=x*y*z, surface=2*(x*y+x*z+y*z);
    if(radii.empty()) {
        need(planes==6 && allEdges(s).Extent()==12,unsupported);
    } else {
        need(planes==2 && sides[2][0] && sides[2][1] && radii.size()<=2 && abs(x-y)<tol,unsupported);
        sort(radii.begin(),radii.end());
        double outer=radii.back();
        need(abs(2*outer-x)<tol,unsupported);
        if(radii.size()==2) {
            inner=radii.front();
            need(inner>=.005 && outer-inner>=.005,unsupported);
        }
        kind=inner>0 ? @"tube" : @"cylinder";
        v=M_PI*(outer*outer-inner*inner)*z;
        surface=2*(v/z+M_PI*(outer+inner)*z);
    }
    need(abs(vol(s)-v)<max(1.e-10,v*1.e-8) &&
         abs(area(s)-surface)<max(1.e-9,surface*1.e-8),unsupported);
    return @{@"kind":kind,@"low":vec(lo),@"high":vec(hi),@"inner":@(inner),@"volume":@(v)};
}

#include <BRepBuilderAPI_Copy.hxx>
#include <GeomLib_IsPlanarSurface.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_BezierCurve.hxx>

// Ruled sections often have exact planes and straight segments represented
// as splines. Check the underlying surface and all poles, not the display.
static bool nativeSegment(const BRepAdaptor_Curve &c){
    if(c.GetType()==GeomAbs_Line)return true;
    if(c.GetType()!=GeomAbs_BSplineCurve && c.GetType()!=GeomAbs_BezierCurve)return false;
    P a=c.Value(c.FirstParameter()), b=c.Value(c.LastParameter());
    if(a.Distance(b)<1e-7)return false;
    gp_Lin line(a,gp_Dir(V(a,b)));
    auto straight=[&](const auto &curve){
        for(int i=1;i<=curve->NbPoles();++i)if(line.Distance(curve->Pole(i))>1.e-7)return false;
        return true;
    };
    return c.GetType()==GeomAbs_BSplineCurve ? straight(c.BSpline()):straight(c.Bezier());
}

// Obtain a consistently oriented triangle soup in model units without ever
// changing the active document's triangulation. SWBody2025 joins coplanar
// regions, validates two opposite uses per edge and constructs a closed shell.
static D nativeImportedShape(const Shape &shape,bool allowFacets){
    need(countOf(shape,TopAbs_SOLID)==1 && countOf(shape,TopAbs_SHELL)==1,
         "导入实体需要单一闭合外壳。多个实体请分为独立装配组件。");
    auto solid=at(shape,TopAbs_SOLID,0);
    need(countOf(solid,TopAbs_FACE)==countOf(shape,TopAbs_FACE) &&
         countOf(solid,TopAbs_EDGE)==countOf(shape,TopAbs_EDGE),
         "导出对象含游离曲线或曲面。");
    auto bb=boxOf(solid);
    bool curves=false;
    NSMutableArray *cylinders=[NSMutableArray array], *rounds=[NSMutableArray array];
    for(TopExp_Explorer it(solid,TopAbs_FACE);it.More();it.Next()){
        auto face=TopoDS::Face(it.Current());
        BRepAdaptor_Surface surf(face);
        if(surf.GetType()==GeomAbs_Plane)continue;
        if((surf.GetType()==GeomAbs_BSplineSurface || surf.GetType()==GeomAbs_BezierSurface) &&
           GeomLib_IsPlanarSurface(BRep_Tool::Surface(face),1.e-7).IsPlanar())continue;
        if(surf.GetType()==GeomAbs_Cylinder){
            auto cyl=surf.Cylinder();
            vector<P> ends,arcEnds;
            for(TopExp_Explorer ex(face,TopAbs_EDGE);ex.More();ex.Next()){
                BRepAdaptor_Curve c(TopoDS::Edge(ex.Current()));
                if(c.GetType()==GeomAbs_Circle && abs(c.LastParameter()-c.FirstParameter()-2*M_PI)<1.e-8)
                    ends.push_back(c.Circle().Location());
                else if(c.GetType()==GeomAbs_Circle && c.LastParameter()-c.FirstParameter()<M_PI &&
                        abs(c.Circle().Radius()-cyl.Radius())<1.e-7 &&
                        abs(cyl.Axis().Direction().Z())>1.-1.e-12)
                    arcEnds.push_back(c.Circle().Location());
            }
            if(!allowFacets && arcEnds.size()==2 && arcEnds[0].Distance(arcEnds[1])>1.e-6){
                [rounds addObject:@{@"start":vec(arcEnds[0]),@"end":vec(arcEnds[1]),@"radius":@(cyl.Radius())}];
                continue;
            }
            if(ends.size()==2 && ends[0].Distance(ends[1])>1.e-6){
                [cylinders addObject:@{@"start":vec(ends[0]),@"end":vec(ends[1]),@"radius":@(cyl.Radius())}];
                continue;
            }
        }
        curves=true;
    }
    for(TopExp_Explorer it(solid,TopAbs_EDGE);it.More();it.Next()){
        BRepAdaptor_Curve curve(TopoDS::Edge(it.Current()));
        if(nativeSegment(curve))continue;
        if(rounds.count && curve.GetType()==GeomAbs_Circle && curve.LastParameter()-curve.FirstParameter()<M_PI)continue;
        if(curve.GetType()==GeomAbs_Circle && cylinders.count &&
           abs(curve.LastParameter()-curve.FirstParameter()-2*M_PI)<1.e-8)continue;
        curves=true;
    }
    need(allowFacets || !curves,
         "曲面需要分面后写入导入实体。请在「另存为」中选择允许曲面分面，或在 CLI 指定 curves=facet。");
    Shape copy=BRepBuilderAPI_Copy(solid,true,false).Shape();
    BRepMesh_IncrementalMesh mesher(copy,.008,false,.085,false);
    need(mesher.IsDone(),"实体三角化失败。");
    vector<double> triangles;
    for(TopExp_Explorer it(copy,TopAbs_FACE);it.More();it.Next()){
        auto face=TopoDS::Face(it.Current());
        TopLoc_Location loc;
        auto mesh=BRep_Tool::Triangulation(face,loc);
        need(!mesh.IsNull() && mesh->NbTriangles()>0,"存在无法分面的面。");
        const auto &tr=loc.Transformation();
        for(int i=1;i<=mesh->NbTriangles();++i){
            int a,b,c;
            mesh->Triangle(i).Get(a,b,c);
            if(face.Orientation()==TopAbs_REVERSED)swap(b,c);
            for(int j:{a,b,c}){
                P p=mesh->Node(j).Transformed(tr);
                triangles.insert(triangles.end(),{p.X(),p.Y(),p.Z()});
            }
        }
    }
    need(!triangles.empty() && triangles.size()<9ull*250000,"实体分面过多，未写出低精度替代品。");
    NSData *bytes=[NSData dataWithBytes:triangles.data() length:triangles.size()*sizeof(double)];
    return @{@"kind":@"polyhedron",@"volume":@(vol(solid)),@"inner":@0,@"faceted":@(curves),@"cylinders":cylinders,@"rounds":rounds,
             @"low":vec(bb.CornerMin()),@"high":vec(bb.CornerMax()),
             @"triangles":[bytes base64EncodedStringWithOptions:0]};
}

// For SOLIDWORKS mate references, identify geometry in component
// coordinates. Exported components have identity rotation and local origin
// at the lower centre of the primitive or the imported body's box centre.
static D nativeMateFace(const Model &m,NSArray *keys,NSArray *items,NSString *key,int number){
    NSUInteger index=[keys indexOfObject:key];
    need(index!=NSNotFound && number>=0,"配合引用了未导出的零件或缺少选面。");
    const auto &s=get(m,str(key)).s;
    auto face=TopoDS::Face(at(s,TopAbs_FACE,number));
    BRepAdaptor_Surface surface(face);
    bool cylinder=surface.GetType()==GeomAbs_Cylinder;
    need(cylinder || surface.GetType()==GeomAbs_Plane,"配合选面仅支持平面和整圆柱面。");
    auto bb=boxOf(s);
    P lo=bb.CornerMin(),hi=bb.CornerMax();
    P origin((lo.X()+hi.X())/2,(lo.Y()+hi.Y())/2,
             [items[index][@"kind"] isEqual:@"polyhedron"] ? (lo.Z()+hi.Z())/2 : lo.Z());
    auto axis=cylinder ? surface.Cylinder().Axis():surface.Plane().Axis();
    V radial(origin,axis.Location());
    auto direction=axis.Direction();
    return @{@"index":@(index),@"axis":dir(direction),@"point":vec(P(radial.XYZ()/1000.)),
             @"radius":@(cylinder ? surface.Cylinder().Radius()/1000.:0.),@"area":@(area(face)*1.e-6)};
}

static NSArray *nativeMateRecipes(const Model &m,NSArray *keys,NSArray *items,NSArray *links){
    NSMutableArray *out=[NSMutableArray array];
    for(D link in links){
        D p=link[@"p"];
        int mode=int(val(p,@"mode"));
        need(mode>=0&&mode<=3,"配合记录暂不支持质心距离。可使用随文档保存的 AxisCAD 历史。");
        D a=nativeMateFace(m,keys,items,link[@"target"],int(val(p,@"face",-1)));
        D b=nativeMateFace(m,keys,items,link[@"other"],int(val(p,@"ref",-1)));
        double gap=fabs(val(p,@"gap"))/1000.;
        bool cylinder=[a[@"radius"] doubleValue]>0;
        int type=mode==1?3:mode==2?2:mode==3?6:cylinder?1:gap>1.e-10?5:0;
        [out addObject:@{@"left":a,@"right":b,@"type":@(type),
                         @"distance":@(type==5?gap:0.),@"angle":@(type==6?val(p,@"angle",90)*M_PI/180.:0.)}];
    }
    return out;
}

// Save solved contours in sketch order. Restrict straight-wire programs to
// actual line entities. A sampled arc must never become a driving polygon.
static NSArray *nativeWire(const TopoDS_Wire&wire){
    if(!wire.Closed())return nil;
    NSMutableArray *points=[NSMutableArray array];
    for(BRepTools_WireExplorer it(wire);it.More();it.Next()){
        if(BRepAdaptor_Curve(it.Current()).GetType()!=GeomAbs_Line)return nil;
        [points addObject:vec(BRep_Tool::Pnt(it.CurrentVertex()))];
    }
    return points.count>=3 && points.count==countOf(wire,TopAbs_EDGE) ? points:nil;
}
static D nativeSections(D f){
    D p=f[@"p"];Plane base(f);
    NSMutableArray *paths=[NSMutableArray array];
    if([f[@"kind"] isEqual:@"revolve"]){
        if(f[@"revolveRefs"] || [f[@"contours"] count] || val(p,@"axisAngle") || val(p,@"secondDir"))return nil;
        auto wire=profile(base,f);
        auto points=nativeWire(wire);
        if(!points || abs(base.v.Z()-1)>1e-9 || abs(base.u.X()-1)>1e-9)return nil;
        P pivot=base.pt(val(p,@"pivot"),0);
        return @{@"pivot":vec(pivot),@"meridian":points};
    }
    if(f[@"sections"]){
        for(D section in f[@"sections"]){
            auto points=nativeWire(profile(Plane(section),section));
            if(!points)return nil;
            [paths addObject:points];
        }
    }else{
        for(NSArray *a in f[@"points"]){
            if(a.count<6 || [a[5] intValue]!=0)return nil;
            Plane frame=base;
            frame.o=base.pt([a[1] doubleValue],[a[2] doubleValue],[a[0] doubleValue]);
            auto points=nativeWire(profile(frame,@{@"p":@{@"w":a[3],@"h":a[4]}}));
            if(!points)return nil;
            [paths addObject:points];
        }
    }
    return paths.count>=2 ? @{@"profiles":paths}:nil;
}

// Read the exact wires used by each operation, before its boolean changes
// the contour. The kernel cache already includes solved dimensions and the
// sketch frame. Do not approximate curves as segments or emit source paths.
static D operationSections(const vector<string> &records){
    NSMutableDictionary *sections=[NSMutableDictionary dictionary];
    for(const auto &entry:records)@autoreleasepool{
        if(entry.size()<2)continue;
        NSData *bytes=[NSData dataWithBytesNoCopy:(void *)(entry.data()+1) length:entry.size()-1 freeWhenDone:NO];
        D f=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];
        if(!f || [f[@"skip"] boolValue] || !f[@"id"])continue;
        if([f[@"kind"] isEqual:@"loft"] || [f[@"kind"] isEqual:@"revolve"]){
            D result=nativeSections(f);
            if(result)sections[f[@"id"]]=result;
            continue;
        }
        if(![f[@"kind"] isEqual:@"pad"] && ![f[@"kind"] isEqual:@"cut"])continue;
        if(f[@"selectedRegions"] || f[@"supportID"])continue;
        NSMutableArray *rings=[NSMutableArray array];
        NSArray *others=f[@"contours"] ?: @[];
        bool exact=true;
        double height=0;
        for(D loop in [@[f] arrayByAddingObjectsFromArray:others]){
            if([loop[@"construction"] boolValue])continue;
            Plane frame(loop);
            if(frame.n.Z()<1-1e-12 || (rings.count && abs(frame.o.Z()-height)>1e-7)){exact=false;break;}
            height=frame.o.Z();
            auto wire=profile(frame,loop);
            if(!wire.Closed()){exact=false;break;}
            NSMutableArray *points=[NSMutableArray array];
            for(BRepTools_WireExplorer it(wire);it.More();it.Next()){
                BRepAdaptor_Curve line(it.Current());
                if(line.GetType()!=GeomAbs_Line){exact=false;break;}
                auto point=BRep_Tool::Pnt(it.CurrentVertex());
                if(abs(point.Z()-height)>1e-7){exact=false;break;}
                [points addObject:@[@(point.X()),@(point.Y())]];
            }
            if(!exact || points.count<3 || points.count!=countOf(wire,TopAbs_EDGE)){exact=false;break;}
            [rings addObject:points];
        }
        if(exact && rings.count)sections[f[@"id"]]=@{@"height":@(height),@"rings":rings};
    }
    return sections;
}

static D native2025Parts(const Model &m,NSArray *keys,bool assembly,bool allowFacets,NSArray *links) {
    need(keys.count>0 && (assembly || keys.count==1),"零件需要单个实体。请使用装配体分别保存多个实体。");
    NSMutableArray *solids=[NSMutableArray array];
    for(NSString *key in keys){
        const Shape &s=get(m,str(key)).s;
        D result=nil;
        try{
            result=native2025Shape(s);
            if(!assembly){
                NSArray *lo=result[@"low"],*hi=result[@"high"];
                if(abs([lo[2] doubleValue])>1.e-7 ||
                   (![result[@"kind"] isEqual:@"box"] &&
                    (abs([lo[0] doubleValue]+[hi[0] doubleValue])>1.e-7 ||
                     abs([lo[1] doubleValue]+[hi[1] doubleValue])>1.e-7)))result=nil;
            }
        }catch(const runtime_error &){ /* Non-primitive. Inspect the complete solid below. */ }
        if(result && ([result[@"kind"] isEqual:@"tube"] || [result[@"kind"] isEqual:@"cylinder"])){
            NSMutableDictionary *primitive=[result mutableCopy];
            primitive[@"analyticBoundary"]=nativeImportedShape(s,false);
            result=primitive;
        }
        [solids addObject:result ?: nativeImportedShape(s,allowFacets)];
    }
    if(assembly && links.count){
        return @{@"parts":solids,@"assembly":@YES,@"links":nativeMateRecipes(m,keys,solids,links)};
    }
    return @{@"parts":solids,@"assembly":@(assembly)};
}
