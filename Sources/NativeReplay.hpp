#pragma once

// Read-only geometric proof for native feature replay. Build in a local model
// so a failed inference never replaces the user's last successful rebuild.
namespace nativeReplay {
static bool sameSupport(const TopoDS_Face &face,NSArray *records){
    BRepAdaptor_Surface s(face,false);
    for(NSArray *item in records){
        need(item.count==8,"面参考不完整。");
        P p([item[1] doubleValue],[item[2] doubleValue],[item[3] doubleValue]);
        gp_Dir d([item[4] doubleValue],[item[5] doubleValue],[item[6] doubleValue]);
        if([item[0] intValue]==0 && s.GetType()==GeomAbs_Plane){
            auto plane=s.Plane();
            if(d.IsParallel(plane.Axis().Direction(),1e-7) && plane.Distance(p)<1.e-5)return true;
        }
        if([item[0] intValue]==1 && s.GetType()==GeomAbs_Cylinder){
            auto cylinder=s.Cylinder();
            if(d.IsParallel(cylinder.Axis().Direction(),1.e-7) &&
               gp_Lin(cylinder.Axis()).Distance(p)<1.e-5 &&
               abs(cylinder.Radius()-[item[7] doubleValue])<1.e-5)return true;
        }
    }
    return false;
}

// Source face numbers index the original Parasolid partition, *not* the
// reconstructed topology. Recover each selected edge at its own history step
// by the intersection of the two original supporting surfaces.
static NSArray *edges(const Shape &body,NSArray *pairs){
    need(pairs.count && pairs.count<=256,"没有可识别的圆角或倒角边。");
    TopTools_IndexedMapOfShape all=allEdges(body);
    vector<vector<TopoDS_Face>> adjacent(all.Extent()+1);
    for(TopExp_Explorer f(body,TopAbs_FACE);f.More();f.Next()){
        for(TopExp_Explorer e(f.Current(),TopAbs_EDGE);e.More();e.Next())
            adjacent[all.FindIndex(e.Current())].push_back(TopoDS::Face(f.Current()));
    }
    NSMutableArray *indices=[NSMutableArray array];
    for(NSArray *pair in pairs){
        need(pair.count==2,"缺少边的两个相邻面。");
        int index=0;
        for(int i=1;i<=all.Extent();++i){
            const auto &f=adjacent[i];
            if(f.size()!=2 || f[0].IsSame(f[1]))continue;
            if(!(sameSupport(f[0],pair[0]) && sameSupport(f[1],pair[1])) &&
               !(sameSupport(f[0],pair[1]) && sameSupport(f[1],pair[0])))continue;
            need(index==0,"圆角或倒角的相邻面对应多条边。");
            index=i;
        }
        need(index && ![indices containsObject:@(index)],"找不到唯一对应的原始边。");
        [indices addObject:@(index)];
    }
    return indices;
}

static double volume(const Shape &s){
    need(!s.IsNull() && countOf(s,TopAbs_SOLID)>0,"缺少重合实体。");
    GProp_GProps g;
    const double error=BRepGProp::VolumeProperties(s,g,1.e-10,true,false);
    need(error>=0 && error<1.e-7 && g.Mass()>1.e-9,"体积计算未收敛。");
    return g.Mass();
}
static double checkedArea(const Shape &s){
    GProp_GProps g;
    BRepGProp::SurfaceProperties(s,g,1.e-10,false);
    need(g.Mass()>0,"无法读取实体表面积。");
    return g.Mass();
}
static D compare(const Shape &candidate,NSString *path){
    Shape original;
    BRep_Builder reader;
    need([path.pathExtension isEqual:@"brep"] && BRepTools::Read(original,path.fileSystemRepresentation,reader)
         && valid(original) && valid(candidate) && countOf(original,TopAbs_SOLID)==1 &&
         countOf(candidate,TopAbs_SOLID)==1,"原始或重建实体不完整。");
    const double v=volume(original),a=checkedArea(original);
    const double tol=max(1.e-7,1.e-8*v);
    need(abs(volume(candidate)-v)<=tol && abs(checkedArea(candidate)-a)<=max(1.e-6,1.e-8*a),
         "重建体积或表面积与原始实体不符。");
    TopTools_ListOfShape items,tools;
    items.Append(original);tools.Append(candidate);
    BRepAlgoAPI_Common common;
    common.SetNonDestructive(true);common.SetArguments(items);common.SetTools(tools);common.Build();
    need(common.IsDone() && !common.HasErrors(),"无法验证原始实体交集。");
    double overlap=volume(common.Shape());
    need(abs(overlap-v)<=tol,"重建实体与原件没有完全重合。");
    return @{@"volume":@(v),@"area":@(a),@"overlap":@(overlap)};
}

static D verify(D args){
    Model live;
    NSMutableDictionary *resolved=[NSMutableDictionary dictionary];
    D selections=args[@"pairs"];
    NSArray *operations=args[@"features"];
    need(operations.count && operations.count<=160,"原始特征数量不在验证范围内。");
    for(D submitted in operations){
        @autoreleasepool{
            NSString *key=submitted[@"id"];
            D f=submitted;
            try{
                if(NSArray *pairs=selections[key]){
                    NSArray *indices=edges(get(live,str(f[@"target"])).s,pairs);
                    NSMutableDictionary *next=[f mutableCopy],*p=[f[@"p"] mutableCopy];
                    p[@"edge"]=indices[0];next[@"p"]=p;
                    NSMutableArray *rest=[NSMutableArray array];
                    for(NSUInteger i=1;i<indices.count;++i)
                        [rest addObject:@{@"edge":indices[i],@"radius":p[@"r"]}];
                    next[@"extraEdges"]=rest;resolved[key]=indices;f=next;
                }
                if(f[@"shapeLinks"] || f[@"supportID"])f=sketchSupport::mount(linkedShape::bind(live,f),f);
                build(live,f);
            }catch(const runtime_error &e){
                throw runtime_error(str(submitted[@"name"])+" · "+e.what());
            }
        }
    }
    Shape candidate;
    for(const auto &entry:live){
        if(!countOf(entry.second.s,TopAbs_SOLID))continue;
        need(candidate.IsNull(),"重建后多出了实体。");
        candidate=entry.second.s;
    }
    need(!candidate.IsNull(),"重建后缺少实体。");
    NSMutableDictionary *result=[compare(candidate,args[@"proof"]) mutableCopy];
    result[@"resolved"]=resolved;
    return result;
}
}
