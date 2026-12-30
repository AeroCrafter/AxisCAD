#pragma once
#include <BRepAlgoAPI_Defeaturing.hxx>
#include <set>

// Inputs identify the feature stage rather than its final mesh. This keeps a
// selected cut independent of later operations on the same solid.
namespace mirrorFeature {
struct Tool {
    Shape body;
    bool remove;
};
static gp_Pln plane(const Model &model,D ref){
    if(NSString *key=ref[@"body"]){
        auto face=TopoDS::Face(at(get(model,str(key)).s,TopAbs_FACE,int(val(ref,@"face",-1))));
        BRepAdaptor_Surface geom(face);
        need(geom.GetType()==GeomAbs_Plane,"镜向参考必须是平面。");
        auto base=geom.Plane();gp_Dir n=base.Axis().Direction();
        if(face.Orientation()==TopAbs_REVERSED)n.Reverse();
        return gp_Pln(base.Location().Translated(V(n)*val(ref,@"offset")),n);
    }
    if(ref[@"basis"])need([ref[@"basis"] count]==9,"缺少镜向基准面的坐标系。");
    double axis=val(ref,@"axis");
    need(axis>=0 && axis<=2 && floor(axis)==axis,"镜向基准面的方向无效。");
    Plane p(@{@"p":@{@"axis":@(axis)},@"basis":ref[@"basis"] ?: @[]});
    return gp_Pln(p.o.Translated(p.n*val(ref,@"offset")),p.n);
}
static vector<gp_Trsf> transformations(const Model &model,D spec){
    NSArray *refs=spec[@"planes"];
    need(refs.count==1 || refs.count==2,"请选择一个或两个镜向基准面。");
    vector<gp_Trsf> result;
    auto first=plane(model,refs[0]);
    gp_Trsf a;a.SetMirror(gp_Ax2(first.Location(),first.Axis().Direction()));result.push_back(a);
    if(refs.count==2){
        auto second=plane(model,refs[1]);
        auto n=first.Axis().Direction(),m=second.Axis().Direction();
        need(!n.IsParallel(m,1.e-8) || first.Distance(second.Location())>1.e-6,"两个镜向参考面重合。");
        gp_Trsf b;b.SetMirror(gp_Ax2(second.Location(),m));result.push_back(b);
        if([spec[@"seedOnly"] boolValue])need(abs(n.Dot(m))<1.e-7,"仅镜向源项需要两个垂直平面。");
        else result.push_back(b.Multiplied(a));
    }
    return result;
}
static Shape transform(const Shape &source,const gp_Trsf &t){
    BRepBuilderAPI_Transform copy(source,t,true);
    need(copy.IsDone() && valid(copy.Shape()),"镜向后几何无效。");
    return copy.Shape();
}
static void difference(vector<Tool> &tools,const Shape &before,const Shape &after){
    auto extract=[&](const Shape &a,const Shape &b,bool remove){
        BRepAlgoAPI_Cut delta(a,b);
        need(delta.IsDone() && !delta.HasErrors(),"无法分离所选特征的几何。");
        Shape material=delta.Shape();
        if(!material.IsNull() && countOf(material,TopAbs_SOLID)>0 && vol(material)>1.e-9)
            tools.push_back({material,remove});
    };
    auto n=tools.size();
    extract(after,before,false);extract(before,after,true);
    need(tools.size()>n,"所选特征未产生可镜向的实体变化。");
}
static vector<Tool> faceChanges(const Shape &source,NSArray *faces){
    need(faces.count>0 && faces.count<=256,"请选择一组可修补的特征面。");
    Shape base=BRepBuilderAPI_Copy(source,true,false).Shape();
    BRepAlgoAPI_Defeaturing heal;heal.SetShape(base);heal.SetRunParallel(false);
    vector<Shape> removed;
    std::set<int> seen;
    for(D ref in faces){
        int i=int(val(ref,@"face",-1));
        need(seen.insert(i).second,"同一个面只能镜向一次。");
        removed.push_back(at(base,TopAbs_FACE,i));
        heal.AddFaceToRemove(removed.back());
    }
    heal.Build();
    need(heal.IsDone() && !heal.HasErrors() && valid(heal.Shape()) &&
         countOf(heal.Shape(),TopAbs_SOLID)==countOf(base,TopAbs_SOLID),"所选面不能独立修补，请补选属于同一特征的相邻面。");
    for(const auto &face:removed)need(heal.IsDeleted(face),"部分所选面不能独立修补。");
    vector<Tool> result;difference(result,heal.Shape(),source);return result;
}
static vector<Tool> featureChanges(NSArray *members,const vector<Model>&history,NSArray *records,
                                   size_t before,bool geometry){
    need(members.count>0 && members.count<=128,"请选择一个或多个上游特征。");
    vector<Tool> result;
    int previous=-1;
    for(D input in members){
        const int index=int(val(input,@"index",-1));
        need(index>0 && index>previous && index<before && index<history.size() && index<records.count,
             "特征顺序无效，或源特征已回退。");
        previous=index;
        D seed=records[index],p=seed[@"p"];
        need([seed[@"id"] isEqual:input[@"id"]] && ![seed[@"skip"] boolValue],"源特征缺失或已压缩。");
        string owner=str(seed[@"target"]),kind=str(seed[@"kind"]);
        auto original=get(history[index-1],owner).s,changed=get(history[index],owner).s;
        need(countOf(original,TopAbs_SOLID)>0 && countOf(changed,TopAbs_SOLID)>0,"所选特征不能形成实体变化。");
        if(geometry){difference(result,original,changed);continue;}
        const bool cut=kind=="hole" || kind=="cut" || val(p,@"subtract");
        need((cut || val(p,@"merge")) && !val(p,@"limitPlane") &&
             (kind=="hole" || kind=="cut" || kind=="pad" || kind=="revolve" || kind=="sweep" || kind=="loft"),
             "此特征需要使用几何体阵列。");
        if(kind=="hole" && val(p,@"positions")){
            for(const auto &tool:machining::holes(seed,original))result.push_back({tool,true});
        }else result.push_back({terminatedShape(history[index-1],seed),cut});
    }
    return result;
}
static Shape join(const Shape &base,const Shape &newBody,bool pattern=false){
    int count=countOf(base,TopAbs_SOLID);
    auto out=booleanOp(base,newBody,"union");
    need(valid(out) && countOf(out,TopAbs_SOLID)<=count,
         pattern?"阵列凸台没有与目标实体相连，请调整间距或方向。":"镜向体没有与原实体相连，取消合并实体后重试。");
    need(vol(out)>vol(base)+1.e-8,pattern?"阵列结果与已有实体重合。":"镜向结果与已有实体重合。");
    return out;
}
// A cut changes the boundary of the old support plane as well as adding
// a wall. Colour only the new supporting surfaces. This is strictly a display
// classification and never feeds back into topology or selection.
static NSArray *previewFaces(const Shape &source,const Shape &result){
    NSMutableArray *changed=[NSMutableArray array];
    if(countOf(source,TopAbs_FACE)>400 || countOf(result,TopAbs_FACE)>1200)return changed;
    vector<TopoDS_Face> existing;
    for(TopExp_Explorer it(source,TopAbs_FACE);it.More();it.Next())existing.push_back(TopoDS::Face(it.Current()));
    int i=0;
    for(TopExp_Explorer it(result,TopAbs_FACE);it.More();it.Next(),++i){
        auto face=TopoDS::Face(it.Current());
        BRepAdaptor_Surface f(face,false);
        bool original=any_of(existing.begin(),existing.end(),[&](const TopoDS_Face &prior){
            if(face.IsSame(prior))return true;
            BRepAdaptor_Surface other(prior,false);
            if(f.GetType()!=other.GetType())return false;
            if(f.GetType()==GeomAbs_Plane){
                auto a=f.Plane(),b=other.Plane();
                return a.Axis().Direction().IsParallel(b.Axis().Direction(),1.e-8) && a.Distance(b.Location())<1.e-6;
            }
            if(f.GetType()==GeomAbs_Cylinder){
                auto a=f.Cylinder(),b=other.Cylinder();
                return abs(a.Radius()-b.Radius())<1.e-6 &&
                       a.Axis().Direction().IsParallel(b.Axis().Direction(),1.e-8) &&
                       gp_Lin(a.Axis()).Distance(b.Location())<1.e-6;
            }
            return BRep_Tool::Surface(face)==BRep_Tool::Surface(prior);
        });
        if(!original)[changed addObject:@(i)];
    }
    return changed;
}
static vector<Shape> apply(Model &model,D f,const vector<Model> &history,NSArray *records,size_t before){
    D spec=f[@"mirrorSpec"];
    need([f[@"kind"] isEqual:@"mirror"] && spec,"镜向定义缺失。");
    auto moves=transformations(model,spec);
    string id=str(f[@"id"]),target=str(f[@"target"]),title=str(f[@"name"]);
    vector<Shape> changed;
    const auto mode=str(spec[@"type"]);
    if(mode=="bodies"){
        NSArray *sources=spec[@"bodies"];
        need(sources.count>0 && sources.count<=256,"请选择要镜向的实体或曲面。");
        std::set<string> used;
        for(NSString *name in sources){
            string key=str(name);
            need(used.insert(key).second,"已选择该实体。");
            Item seed=get(model,key);
            need(countOf(seed.s,TopAbs_FACE)>0,"只能镜向实体或曲面。");
            if([spec[@"merge"] boolValue]){
                need(countOf(seed.s,TopAbs_SOLID)>0,"合并实体只适用于封闭实体。");
                Shape result=seed.s;
                for(auto &t:moves)result=join(result,transform(seed.s,t));
                model[key].s=result;changed.push_back(result);
            }else{
                for(auto &t:moves){
                    auto shape=transform(seed.s,t);
                    auto suffix=changed.empty()?"":"_"+to_string(changed.size());
                    string keyOut=id+suffix;
                    need(!model.count(keyOut),"镜向输出的实体标识冲突。");
                    string label=sources.count*moves.size()>1?title+" · "+to_string(changed.size()+1):title;
                    string color=[spec[@"copyAppearance"] boolValue]?seed.color:str(f[@"color"]);
                    model[keyOut]={shape,label,color};changed.push_back(shape);
                }
            }
        }
    }else{
        need(mode=="faces" || mode=="features","镜向类型无效。");
        auto original=get(model,target);
        need(countOf(original.s,TopAbs_SOLID)>0,"请指定接收镜向结果的实体。");
        auto tools=mode=="faces"?faceChanges(original.s,spec[@"faces"]):
            featureChanges(spec[@"members"],history,records,before,[spec[@"geometry"] boolValue]);
        need(!tools.empty() && tools.size()*moves.size()<=1024,"镜向项目过多或无有效几何。");
        Shape result=original.s;
        for(auto &t:moves)for(const auto &tool:tools){
            Shape reflected=transform(tool.body,t);
            if(tool.remove)result=booleanOp(result,reflected,"cut");
            else result=join(result,reflected);
        }
        need(valid(result),"镜向结果无效。");
        model[target].s=result;changed.push_back(result);
    }
    return changed;
}
}
