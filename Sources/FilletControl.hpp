#pragma once
#include <TColgp_Array1OfPnt2d.hxx>
#include <GCPnts_AbscissaPoint.hxx>

// Coordinates stored in the document are measured from the user's start
// vertex. OCCT expects increasing normalized distance along its fillet spine.
static void variableFillet(BRepFilletAPI_MakeFillet &builder,const TopoDS_Edge &edge,
                           D feature,double first,NSMutableArray *markers){
    D params=feature[@"p"];
    const bool reverse=val(params,@"flipEnds")!=0;
    const double last=pos(params,@"r2",2);
    NSArray *points=feature[@"blendPoints"] ?: @[];
    need([points isKindOfClass:NSArray.class] && points.count<=16,"每条边最多支持 16 个圆角控制点。");
    vector<pair<double,double>> stops{{0.,first}};
    for(D item in points){
        need([item isKindOfClass:NSDictionary.class],"圆角控制点格式不正确。");
        double u=val(item,@"percent")/100.;
        need(u>0 && u<1,"控制点位置应在 0% 与 100% 之间。");
        stops.emplace_back(u,pos(item,@"radius",0));
    }
    stops.emplace_back(1.,last);
    sort(stops.begin(),stops.end());
    for(size_t i=1;i<stops.size();++i)
        need(stops[i].first-stops[i-1].first>=0.000099999,"相邻圆角控制点之间至少留出 0.01%。");
    if(points.count){
        const int count=(int)stops.size();
        TColgp_Array1OfPnt2d law(1,count);
        for(int i=0;i<count;++i){
            const auto [u,r]=stops[reverse ? count-1-i : i];
            law.SetValue(i+1,gp_Pnt2d(reverse ? 1.-u : u,r));
        }
        builder.Add(law,edge);
        need(builder.NbContours()==1 && builder.NbEdges(1)==1,"带控制点的变半径圆角需选取单条边，暂不支持相切边链。");
    }else builder.Add(reverse ? last:first,reverse ? first:last,edge);

    if(!markers || builder.NbContours()!=1 || builder.NbEdges(1)!=1)return;
    BRepAdaptor_Curve curve(edge);
    const double length=GCPnts_AbscissaPoint::Length(curve);
    const auto a=curve.Value(curve.FirstParameter()),b=curve.Value(curve.LastParameter());
    const auto start=BRep_Tool::Pnt(reverse ? builder.LastVertex(1):builder.FirstVertex(1));
    const bool reversed=start.Distance(a)>start.Distance(b);
    for(const auto &[u,r]:stops){
        double t=reversed ? 1.-u:u;
        P location=t<.5 ? a:b;
        if(t>0 && t<1){
            GCPnts_AbscissaPoint sample(curve,length*t,curve.FirstParameter());
            if(!sample.IsDone())continue;
            location=curve.Value(sample.Parameter());
        }
        [markers addObject:@{@"point":vec(location),@"percent":@(u*100.),@"radius":@(r)}];
    }
}

// Sample by distance so moving a point follows the same fractions as the law,
// including along non-uniformly parameterized curves.
static NSArray *blendPath(const Shape &source,D feature,NSArray *marks){
    if(marks.count<3)return @[];
    auto edge=TopoDS::Edge(edgeOf(source,int(val(feature[@"p"],@"edge"))));
    BRepAdaptor_Curve c(edge);
    const auto start=point(marks[0][@"point"]);
    const double length=GCPnts_AbscissaPoint::Length(c);
    const bool reverse=start.Distance(c.Value(c.FirstParameter()))>start.Distance(c.Value(c.LastParameter()));
    const int n=c.GetType()==GeomAbs_Line ? 1:64;
    NSMutableArray *path=[NSMutableArray arrayWithObject:marks[0][@"point"]];
    for(int i=1;i<n;i++){
        double fraction=(reverse ? n-i:i)/double(n);
        GCPnts_AbscissaPoint sample(c,length*fraction,c.FirstParameter());
        if(!sample.IsDone())return @[];
        [path addObject:vec(c.Value(sample.Parameter()))];
    }
    [path addObject:[marks lastObject][@"point"]];
    return path;
}

template<typename Builder>
static Shape finishEdges(Builder &builder,const vector<TopoDS_Edge> &edges,NSMutableArray *faces){
    Shape shape=builder.Shape();
    if(faces){
        TopTools_IndexedMapOfShape generated;
        for(const auto &edge:edges){
            for(const auto &face:builder.Generated(edge))generated.Add(face);
            for(TopExp_Explorer it(edge,TopAbs_VERTEX);it.More();it.Next()){
                for(const auto &patch:builder.Generated(it.Current()))generated.Add(patch);
            }
        }
        int index=0;
        for(TopExp_Explorer it(shape,TopAbs_FACE);it.More();it.Next(),++index){
            if(generated.Contains(it.Current()))[faces addObject:@(index)];
        }
    }
    return shape;
}
