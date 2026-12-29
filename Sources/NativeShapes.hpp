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

static D native2025Parts(const Model &m,NSArray *keys,bool assembly) {
    need(keys.count>0 && (assembly ? keys.count<=2 : keys.count==1),
         assembly ? "Mac 直写当前支持一件或两件的装配体，不会省略其他组件。"
                  : "Mac 直写当前支持单实体零件。请仅显示一个实体。");
    NSMutableArray *solids=[NSMutableArray array];
    for (NSString *key in keys) [solids addObject:native2025Shape(get(m,str(key)).s)];
    return @{@"parts":solids,@"assembly":@(assembly)};
}
