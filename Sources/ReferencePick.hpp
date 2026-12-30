#pragma once
// Editing an early feature while later features remain displayed can change
// topology indices. Resolve the hit against the actual pre-feature shape.
static D referencePick(const Shape &shown,const Shape &prior,D args){
    auto cursor=point(args[@"point"]);
    int face=int(val(args,@"face",-1)),edge=int(val(args,@"edge")),vertex=int(val(args,@"vertex"));
    auto picked=measuredShape(shown,face,edge,vertex);
    if(vertex>0){
        auto target=BRep_Tool::Pnt(TopoDS::Vertex(picked));
        TopTools_IndexedMapOfShape vertices;TopExp::MapShapes(prior,TopAbs_VERTEX,vertices);
        int found=vertices.FindIndex(picked);
        if(!found){
            for(int i=1;i<=vertices.Extent();i++){
                auto match=BRep_Tool::Pnt(TopoDS::Vertex(vertices(i)));
                if(match.Distance(target)<1.e-6){
                    need(found==0,"早期特征中有重合的顶点，请回退后选取。");found=i;
                }
            }
        }
        need(found>0,"该顶点由后续特征生成，请选择上游顶点。");
        int surface=0,match=-1;
        for(TopExp_Explorer it(prior,TopAbs_FACE);it.More();it.Next(),surface++){
            TopTools_IndexedMapOfShape ends;TopExp::MapShapes(it.Current(),TopAbs_VERTEX,ends);
            if(ends.Contains(vertices(found))){
                if(match<0)match=surface;
                if(surface==face){match=surface;break;}
            }
        }
        return @{@"vertex":@(found),@"face":@(match),@"point":vec(target)};
    }
    if(edge>0){
        auto original=TopoDS::Edge(picked);
        BRepAdaptor_Curve source(original);
        need(source.GetType()==GeomAbs_Line,"只能选择直线边作为旋转轴。");
        auto edges=allEdges(prior);
        int found=edges.FindIndex(original);
        if(!found){
            for(int i=1;i<=edges.Extent();i++){
                const auto candidate=TopoDS::Edge(edges(i));
                if(BRep_Tool::Degenerated(candidate))continue;
                BRepAdaptor_Curve curve(candidate);
                if(curve.GetType()!=GeomAbs_Line || !curve.Line().Direction().IsParallel(source.Line().Direction(),1.e-7))continue;
                BRepExtrema_DistShapeShape dist(BRepBuilderAPI_MakeVertex(cursor).Vertex(),candidate);
                if(dist.IsDone() && dist.Value()<1e-5){
                    need(found==0,"上游有重合直线边，请先回退后再选取。");found=i;
                }
            }
        }
        need(found>0,"旋转轴边线在当前特征之前不存在。");
        return @{@"edge":@(found)};
    }
    need(face>=0,"请选择一个平面。");
    BRepAdaptor_Surface surface(TopoDS::Face(picked));
    need(surface.GetType()==GeomAbs_Plane,"请选择平面。");
    const auto plane=surface.Plane();
    int index=0,found=-1;
    double best=1.e10;
    for(TopExp_Explorer it(prior,TopAbs_FACE);it.More();it.Next(),index++){
        if(it.Current().IsSame(picked)){found=index;break;}
        BRepAdaptor_Surface old(TopoDS::Face(it.Current()));
        if(old.GetType()!=GeomAbs_Plane || !old.Plane().Axis().Direction().IsParallel(plane.Axis().Direction(),1e-8) ||
           old.Plane().Distance(plane.Location())>1.e-6)continue;
        BRepExtrema_DistShapeShape distance(BRepBuilderAPI_MakeVertex(cursor).Vertex(),it.Current());
        if(distance.IsDone() && distance.Value()<min(best,1.e-4)){found=index;best=distance.Value();}
    }
    need(found>=0,"该平面在当前特征之前不存在。请回退后重新选取。");
    return @{@"face":@(found),@"basis":details(prior,found,cursor)[@"basis"]};
}
