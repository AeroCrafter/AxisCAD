#pragma once

// Layout, preview and committed geometry share the same transform set. The
// stable (column,row) keys survive skipped cells and changing row length.
namespace featureArray {
using mirrorFeature::Tool;
using Cell=pair<int,int>;
struct Frame {P origin;V axis;};
struct Instance {Cell cell;gp_Trsf motion;bool skip;};
static Frame reference(const Model &m,D ref,Plane source){
    P origin=source.o;
    V axis;
    if(NSString *key=ref[@"body"]){
        auto shape=get(m,str(key)).s;
        if(ref[@"edge"]){
            auto ed=TopoDS::Edge(edgeOf(shape,int(val(ref,@"edge"))));
            BRepAdaptor_Curve c(ed);
            if(c.GetType()==GeomAbs_Line){
                origin=c.Value(c.FirstParameter());
                axis=V(origin,c.Value(c.LastParameter()));
                if(ed.Orientation()==TopAbs_REVERSED)axis.Reverse();
            }else if(c.GetType()==GeomAbs_Circle){
                auto ring=c.Circle();origin=ring.Location();axis=ring.Axis().Direction();
            }else throw runtime_error("请选择直线边或圆形边。");
            if([ref[@"linkReverse"] boolValue])axis.Reverse();
        }else{
            auto face=TopoDS::Face(at(shape,TopAbs_FACE,int(val(ref,@"face",-1))));
            BRepAdaptor_Surface s(face);
            if(s.GetType()==GeomAbs_Cylinder){
                auto c=s.Cylinder();origin=c.Location();axis=c.Axis().Direction();
            }else if(s.GetType()==GeomAbs_Cone){
                auto c=s.Cone();origin=c.Location();axis=c.Axis().Direction();
            }else if(s.GetType()==GeomAbs_Plane){
                auto pl=s.Plane();origin=pl.Location();axis=pl.Axis().Direction();
                if(face.Orientation()==TopAbs_REVERSED)axis.Reverse();
            }else throw runtime_error("请选择平面、圆柱面或圆锥面。");
        }
    }else if(ref[@"basis"]){
        need([ref[@"basis"] count]==9,"方向基准面缺少坐标系。");
        Plane pl(ref);axis=pl.n;origin=pl.o;
    }else if(ref[@"vector"]){
        axis=V(point(ref[@"vector"]).XYZ());
    }else{
        double n=val(ref,@"axis",-1);need(n>=0 && n<=2 && floor(n)==n,"请选择阵列方向。");
        axis=V(n==0,n==1,n==2);
    }
    need(axis.Magnitude()>1e-9,"阵列方向向量不能为零。");
    axis.Normalize();
    if([ref[@"reverse"] boolValue])axis.Reverse();
    return {origin,axis};
}
static vector<Instance> layout(const Model &m,D f){
    D p=f[@"p"],spec=f[@"arraySpec"];
    const bool linear=[f[@"kind"] isEqual:@"linear"],second=[spec[@"second"] boolValue];
    need(linear || [f[@"kind"] isEqual:@"radial"],"阵列类型无效。");
    NSArray *refs=spec[@"directions"];
    need(refs.count==(linear && second ? 2:1),"请选择阵列的方向或轴线。");
    Plane plane(f);
    Frame first=reference(m,refs[0],plane),next=first;
    auto count=[&](NSString *key){
        double n=val(p,key);
        need(n>=2 && n<=400 && n==floor(n),"每个方向的实例数应为 2 至 400 的整数。");
        return int(n);
    };
    int n=count(@"count");
    const bool symmetric=!linear && [spec[@"symmetric"] boolValue];
    const int rows=second?(symmetric?n:count(@"rows")):1;
    const bool seed=linear && [spec[@"seedOnly"] boolValue];
    need((linear && !seed ? n*rows:n+rows-1)<=400,"本次阵列最多放置 400 个位置。");
    if(linear && second){
        next=reference(m,refs[1],plane);
        need(first.axis.Crossed(next.axis).Magnitude()>1.e-7,"两个阵列方向不能平行。");
    }
    const bool equal=[spec[@"equal"] boolValue];
    auto angle=[&](NSString *key,int number){
        double amount=pos(p,key,360);
        need(amount<=360+1.e-9,"总角度不能超过 360°。");
        double step=equal ? amount/(abs(amount-360)<1.e-8?number:number-1):amount;
        need(step*(number-1)<360-1.e-8,"相邻角度与数量会重复圆周位置。");
        return step;
    };
    double a=linear?pos(p,@"spacing",35):angle(@"angle",n);
    double b=second?(linear?pos(p,@"pitch",30):symmetric?a:angle(@"angle2",rows)):0;
    if(!linear && second)need(a*(n-1)+b*(rows-1)<360-1.e-8,"两个方向的阵列范围重叠，请减小角度或数量。");
    map<Cell,D> changes;
    NSArray *overrides=spec[@"changes"];
    need(overrides.count<=399,"实例例外过多。");
    for(D detail in overrides){
        double i=val(detail,@"i"),j=val(detail,@"j");
        need(i==floor(i) && j==floor(j) && (i!=0 || j!=0),"源实例不可跳过或修改。");
        need(changes.emplace(Cell(int(i),int(j)),detail).second,"同一位置只能修改一次。");
    }
    vector<Instance> result;
    vector<V> placed;
    vector<double> angles;
    auto put=[&](int i,int j){
        if(!i && !j)return;
        Cell id={i,j};
        D change=nil;
        if(auto it=changes.find(id);it!=changes.end()){change=it->second;changes.erase(it);}
        bool skipped=[change[@"skip"] boolValue];
        gp_Trsf t;
        need((linear && second) || !val(change,@"second"),"未启用方向 2，不能再设置横向偏移。");
        double x=i*a+val(change,@"first"),y=j*b+val(change,@"second");
        if(linear){
            V delta=first.axis*x+next.axis*y;
            if(!skipped){
                need(delta.Magnitude()>1.e-6,"修改后的阵列位置与源重合。");
                for(const auto &q:placed)need((q-delta).Magnitude()>1.e-6,"阵列位置重合。");
                placed.push_back(delta);
            }
            t.SetTranslation(delta);
        }else{
            double degrees=x-y;
            if(!skipped){
                need(abs(remainder(degrees,360.))>1.e-7 && abs(degrees)<360,"圆周实例与源重合或超出一周。");
                for(double q:angles)need(abs(remainder(q-degrees,360.))>1.e-7,"圆周阵列位置重合。");
                angles.push_back(degrees);
            }
            t.SetRotation(gp_Ax1(first.origin,first.axis),degrees*M_PI/180.);
        }
        result.push_back({id,t,skipped});
    };
    for(int i=1;i<n;i++)put(i,0);
    for(int j=1;j<rows;j++)for(int i=0;i<(linear && !seed?n:1);i++)put(i,j);
    need(changes.empty(),"实例修改已超出范围，请先清除这些修改。");
    return result;
}
static string key(const string &id,Cell cell,int source,int legacy){
    if(legacy>=2 && legacy<=400 && !source && cell.first<legacy)
        return id+"_"+to_string(cell.second*legacy+cell.first);
    auto base=id+"_"+(legacy?"n":"")+to_string(cell.first);
    if(cell.second)base+="r"+to_string(cell.second);
    if(source)base+="b"+to_string(source);
    return base;
}
static Shape copy(const Shape &s,const gp_Trsf &t){
    return BRepBuilderAPI_Transform(s,t,false).Shape();
}
static vector<Shape> apply(Model &m,D f,const vector<Model> &history,NSArray *records,size_t before,NSMutableArray *marks=nil){
    D spec=f[@"arraySpec"];
    auto instances=layout(m,f);
    auto mode=str(spec[@"type"]),id=str(f[@"id"]),target=str(f[@"target"]),title=str(f[@"name"]);
    vector<Shape> changed;
    vector<Tool> tools;
    vector<pair<string,Item>> seeds;
    if(mode=="bodies"){
        NSArray *sources=spec[@"bodies"];
        need(sources.count>0 && sources.count*instances.size()<=1600,"请选择源实体，单次最多生成 1600 个副本。");
        std::set<string> used;
        for(NSString *name in sources){
            auto key=str(name);
            need(used.insert(key).second,"重复的阵列源。");
            auto item=get(m,key);
            need(countOf(item.s,TopAbs_FACE)>0,"只能阵列实体或曲面。");
            seeds.push_back({key,item});
        }
    }else if(mode=="features"){
        tools=mirrorFeature::featureChanges(spec[@"members"],history,records,before,[spec[@"geometry"] boolValue]);
    }else if(mode=="faces"){
        tools=mirrorFeature::faceChanges(get(m,target).s,spec[@"faces"]);
    }else throw runtime_error("阵列对象无效。");
    need((tools.empty() || tools.size()*instances.size()<=2000) && (!seeds.empty() || !tools.empty()),"阵列工具数量无效。");
    if(marks){
        Bnd_Box bounds;
        for(auto &s:seeds)bounds.Add(boxOf(s.second.s));
        for(auto &tool:tools)bounds.Add(boxOf(tool.body));
        P center((bounds.CornerMin().XYZ()+bounds.CornerMax().XYZ())*.5);
        if(!tools.empty()){
            Bnd_Box cover=boxOf(get(m,target).s);
            for(int i=1;i<=3;i++){
                const double left=cover.CornerMin().Coord(i),right=cover.CornerMax().Coord(i);
                if(bounds.CornerMin().Coord(i)<left && bounds.CornerMax().Coord(i)>right)center.SetCoord(i,(left+right)/2);
            }
        }
        // Project the near end of a bore on either side of the workpiece.
        // Compute this once in the seed's axial frame, never from tessellation.
        P base=center,tip=center;
        if(tools.size()==1){
            V axis;
            if([spec[@"members"] count]==1){
                D seed=records[[spec[@"members"][0][@"index"] unsignedIntegerValue]];
                NSString *k=seed[@"kind"];
                if([k isEqual:@"hole"] || [k isEqual:@"cut"] || [k isEqual:@"pad"])axis=Plane(seed).n;
            }else if([spec[@"faces"] count]==1){
                int index=int(val(spec[@"faces"][0],@"face",-1));
                BRepAdaptor_Surface face(TopoDS::Face(at(get(m,target).s,TopAbs_FACE,index)));
                if(face.GetType()==GeomAbs_Cylinder)axis=face.Cylinder().Axis().Direction();
                if(face.GetType()==GeomAbs_Cone)axis=face.Cone().Axis().Direction();
            }
            if(axis.SquareMagnitude()>.99){
                gp_Trsf local;
                local.SetTransformation(gp_Ax3(center,gp_Dir(axis)));
                auto limits=boxOf(copy(tools[0].body,local));
                P a=limits.CornerMin(),b=limits.CornerMax();
                double lo=a.Z(),hi=b.Z();
                if(tools[0].remove){
                    auto span=boxOf(copy(get(m,target).s,local));
                    lo=max(lo,span.CornerMin().Z());hi=min(hi,span.CornerMax().Z());
                }
                if(hi>lo){
                    const double u=(a.X()+b.X())*.5,v=(a.Y()+b.Y())*.5;
                    base=P(u,v,lo).Transformed(local.Inverted());
                    tip=P(u,v,hi).Transformed(local.Inverted());
                }
            }
        }
        for(auto &entry:instances){
            [marks addObject:@{@"i":@(entry.cell.first),@"j":@(entry.cell.second),@"skip":@(entry.skip),
                               @"base":vec(base.Transformed(entry.motion)),@"tip":vec(tip.Transformed(entry.motion)),
                               @"point":vec(center.Transformed(entry.motion))}];
        }
    }
    need(any_of(instances.begin(),instances.end(),[](const Instance &x){return !x.skip;}),"不能跳过所有副本。");
    if(!seeds.empty()){
        int seq=1;
        for(int si=0;si<seeds.size();si++){
            auto &[original,item]=seeds[si];
            for(const auto &entry:instances){
                if(entry.skip)continue;
                auto body=copy(item.s,entry.motion);
                auto out=key(id,entry.cell,si,int(val(spec,@"legacyColumns")));
                need(!m.count(out),"阵列副本的实体标识已被使用。");
                auto color=[spec[@"copyAppearance"] boolValue]?item.color:str(f[@"color"]);
                m[out]={body,title+" · "+to_string(++seq),color};
                changed.push_back(body);
            }
        }
    }else{
        Shape current=get(m,target).s;
        const bool subtract=all_of(tools.begin(),tools.end(),[](const Tool &t){return t.remove;});
        vector<Shape> cutters;
        for(const auto &entry:instances)if(!entry.skip){
            for(const auto &tool:tools){
                auto part=copy(tool.body,entry.motion);
                if(subtract)cutters.push_back(part);
                else if(tool.remove)current=booleanOp(current,part,"cut");
                else current=mirrorFeature::join(current,part,true);
            }
        }
        if(subtract)current=patternCut(current,cutters);
        need(valid(current),"阵列后实体无效。");
        m[target].s=current;changed.push_back(current);
    }
    return changed;
}
}
