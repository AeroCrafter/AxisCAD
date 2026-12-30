#pragma once
#include <array>

// A face in TopExp's traversal is zero-based in the UI. Vertices and edges
// use OCCT's one-based indexed map. Never assume either numbering is stable.
namespace linkedShape {
enum Kind { Vertex, Edge, Face };
struct Bounds {
    P lo,hi;
    explicit Bounds(const Shape &s) {
        const auto b=boxOf(s);
        lo=b.CornerMin(); hi=b.CornerMax();
    }
    Bounds(P a,P b):lo(a),hi(b){}
    P center()const{return P((lo.XYZ()+hi.XYZ())*.5);}
    P map(const P &p,const Bounds &to)const{
        P q;
        for(int i=1;i<=3;++i){
            double span=hi.Coord(i)-lo.Coord(i);
            double pos=abs(span)>1.e-8 ? (p.Coord(i)-lo.Coord(i))/span : .5;
            q.SetCoord(i,to.lo.Coord(i)+pos*(to.hi.Coord(i)-to.lo.Coord(i)));
        }
        return q;
    }
};
struct Description {
    int type=0;
    V direction{0,0,0};
    Bounds parent,part;
    P anchor;
    double radius=0;
    static P position(NSArray *data,int offset) {
        return P([data[offset] doubleValue],[data[offset+1] doubleValue],[data[offset+2] doubleValue]);
    }
    explicit Description(NSArray *data):type([data[0] intValue]),direction(position(data,1).XYZ()),
        parent(position(data,4),position(data,7)),part(position(data,10),position(data,13)),
        anchor(position(data,16)),radius([data[19] doubleValue]){}
    Description(const Shape &s,Kind what,const Bounds &whole):parent(whole),part(s),anchor(part.center()){
        if(what==Vertex)return;
        if(what==Edge){
            auto e=TopoDS::Edge(s);
            BRepAdaptor_Curve curve(e);
            type=1+int(curve.GetType());
            if(curve.GetType()==GeomAbs_Line){
                direction=curve.Line().Direction();
                if(e.Orientation()==TopAbs_REVERSED)direction.Reverse();
            }else if(curve.GetType()==GeomAbs_Circle){
                auto circle=curve.Circle();
                direction=circle.Axis().Direction();anchor=circle.Location();radius=circle.Radius();
            }
            return;
        }
        auto face=TopoDS::Face(s); BRepAdaptor_Surface surface(face);
        type=32+int(surface.GetType());
        if(surface.GetType()==GeomAbs_Plane){
            const gp_Pln plane=surface.Plane();
            direction=plane.Axis().Direction();
            if(face.Orientation()==TopAbs_REVERSED)direction.Reverse();
            anchor.Translate(direction*V(anchor,plane.Location()).Dot(direction));
        }else if(surface.GetType()==GeomAbs_Cylinder){
            auto cylinder=surface.Cylinder();
            direction=cylinder.Axis().Direction();radius=cylinder.Radius();
            auto center=cylinder.Location();
            anchor=center.Translated(direction*V(center,anchor).Dot(direction));
            if(face.Orientation()==TopAbs_REVERSED)radius=-radius;
        }else if(surface.GetType()==GeomAbs_Sphere){
            anchor=surface.Sphere().Location();radius=surface.Sphere().Radius();
        }
    }
    NSArray *record()const {
        NSMutableArray *a=[NSMutableArray arrayWithObject:@(type)];
        for(P p:{P(direction.XYZ()),parent.lo,parent.hi,part.lo,part.hi,anchor})[a addObjectsFromArray:vec(p)];
        [a addObject:@(radius)];
        return a;
    }
    // Exact old geometry has priority over the same geometry in resized stock.
    // A trimmed face is eligible only when the old support and anchor survive.
    int match(const Description &now,const Shape &candidate)const {
        if(type!=now.type)return 0;
        const bool plane=type==32+GeomAbs_Plane,line=type==1+GeomAbs_Line;
        const bool cylindrical=type==32+GeomAbs_Cylinder,circular=type==1+GeomAbs_Circle;
        if(direction.SquareMagnitude()>.5){
            const double dot=direction.Dot(now.direction);
            if((plane ? dot:abs(dot))<1.-1.e-8)return 0;
        }
        if(cylindrical && radius*now.radius<=0)return 0;
        double tol=max(2.e-6,now.parent.lo.Distance(now.parent.hi)*1.e-8);
        int best=0;
        for(bool resized:{false,true}){
            auto project=[&](const P &p){return resized ? parent.map(p,now.parent):p;};
            auto a=project(anchor),lo=project(part.lo),hi=project(part.hi);
            if(a.Distance(now.anchor)<tol && lo.Distance(now.part.lo)<tol && hi.Distance(now.part.hi)<tol){
                if(!resized && abs(now.radius-radius)>tol)continue;
                return resized ? 4:5;
            }
            if(plane || line){
                if(plane && abs(V(a,now.anchor).Dot(now.direction))>tol)continue;
                if(line && V(a,now.anchor).Crossed(now.direction).Magnitude()>tol)continue;
                BRepExtrema_DistShapeShape dist(BRepBuilderAPI_MakeVertex(a).Vertex(),candidate);
                if(dist.IsDone() && dist.Value()<tol)best=max(best,resized ? 1:2);
            }
            if(cylindrical || circular){
                if(a.Distance(now.anchor)<tol && abs(radius-now.radius)<tol)best=max(best,3);
            }
        }
        return best;
    }
};
// A mirror feature can copy a curved wall, although the mirror *plane*
// must always be planar. Prefer topological identity over geometric matching
// when editing an existing feature from a downstream view.
static int priorFace(const Shape &shown,const Shape &prior,int index){
    auto face=at(shown,TopAbs_FACE,index);
    if(shown.IsSame(prior))return index;
    int i=0;
    for(TopExp_Explorer ex(prior,TopAbs_FACE);ex.More();ex.Next(),i++)
        if(face.IsSame(ex.Current()))return i;
    const Bounds bounds(prior);
    const Description selected(face,Face,Bounds(shown));
    int best=0,found=-1;
    bool ambiguous=false;
    i=0;
    for(TopExp_Explorer ex(prior,TopAbs_FACE);ex.More();ex.Next(),i++){
        const auto &candidate=ex.Current();
        const Description field(candidate,Face,bounds);
        int score=selected.match(field,candidate);
        if(score>best){best=score;found=i;ambiguous=false;}
        else if(score && score==best)ambiguous=true;
    }
    need(found>=0 && !ambiguous,"无法唯一确定上游特征面，请先回退再选取。");
    return found;
}
static int priorEdge(const Shape &shown,const Shape &prior,int index){
    auto edge=edgeOf(shown,index);
    auto edges=allEdges(prior);
    if(int found=edges.FindIndex(edge))return found;
    const Description selected(edge,Edge,Bounds(shown));
    const Bounds bounds(prior);
    int best=0,found=0;bool ambiguous=false;
    for(int i=1;i<=edges.Extent();i++){
        const auto &candidate=edges(i);
        int score=selected.match(Description(candidate,Edge,bounds),candidate);
        if(score>best){best=score;found=i;ambiguous=false;}
        else if(score && score==best)ambiguous=true;
    }
    need(found>0 && !ambiguous,"阵列轴线无法唯一关联到上游边线。");
    return found;
}
struct Resolver {
    const Model &model;
    D stored;
    NSMutableDictionary *next;
    map<string,Bounds> sizes;
    Resolver(const Model &m,D f):model(m),stored(f[@"shapeLinks"]),next([NSMutableDictionary dictionary]){}
    int resolve(NSString *key,NSString *owner,Kind kind,int requested){
        auto bodyKey=str(owner);
        auto s=get(model,bodyKey).s;
        auto body=sizes.try_emplace(bodyKey,s).first;
        const auto &bounds=body->second;
        D link=stored[key];
        bool linked=link && [link[@"owner"] isEqual:owner] && [link[@"index"] intValue]==requested;
        NSArray *v=link[@"signature"];
        if(linked){
            need([v isKindOfClass:NSArray.class] && v.count==20,"损坏的几何参考，请重新选取。");
            for(id value in v)need([value isKindOfClass:NSNumber.class] && isfinite([value doubleValue]),"几何参考数据无效。");
        }
        Shape picked;
        int found=-1,best=0;
        bool ambiguous=false;
        auto attempt=[&](const Shape &part,int index){
            if(!linked){
                if(index==requested){found=index;picked=part;}
                return;
            }
            if(kind==Edge && BRep_Tool::Degenerated(TopoDS::Edge(part)))return;
            const Description old(v),candidate(part,kind,bounds);
            int score=old.match(candidate,part);
            if(score>best){picked=part;found=index;ambiguous=false;best=score;}
            else if(score && score==best && !part.IsSame(picked)){ambiguous=true;}
        };
        if(kind==Face){
            int i=0;
            for(TopExp_Explorer ex(s,TopAbs_FACE);ex.More();ex.Next(),++i)attempt(ex.Current(),i);
        }else{
            TopTools_IndexedMapOfShape shapes;
            TopExp::MapShapes(s,kind==Vertex ? TopAbs_VERTEX:TopAbs_EDGE,shapes);
            for(int i=1;i<=shapes.Extent();++i)attempt(shapes(i),i);
        }
        need(!ambiguous,"有多个匹配的几何参考，请回退到此特征前并重新选取。");
        need(found>=0 && !picked.IsNull(),kind==Face ? "所选面已改变或消失，请重新选取。" :
             kind==Edge ? "所选边线已改变或消失，请重新选取。" : "所选顶点已改变或消失，请重新选取。");
        Description current(picked,kind,bounds);
        bool flip=linked && [link[@"reversed"] boolValue];
        if(linked && kind==Edge && current.type==1+GeomAbs_Line &&
           current.direction.Dot(Description(v).direction)<0)flip=!flip;
        next[key]=@{@"index":@(found),@"owner":owner,@"signature":current.record(),@"reversed":@(flip)};
        return found;
    }
};
static D bind(const Model &m,D f){
    if([f[@"skip"] boolValue])return f;
    NSString *kind=f[@"kind"],*target=f[@"target"];
    D input=f[@"p"];
    Resolver r(m,f);
    NSMutableDictionary *p=[input mutableCopy],*out=[f mutableCopy];
    auto param=[&](NSString *name,NSString *owner,Kind type){
        int n=int(val(input,name,type==Face ? -1:0));
        if(n>=(type==Face ? 0:1))p[name]=@(r.resolve(name,owner,type,n));
    };
    if(NSString *support=f[@"supportID"]){
        need([support isKindOfClass:NSString.class] && support.length>0 &&
             !f[@"sketchSource"] && ([kind isEqual:@"sketch"] || [kind isEqual:@"hole"]),
             "无效的支撑面引用。");
        double index=val(input,@"supportFace",-1);
        need(isfinite(index) && index>=0 && index<10000000 && floor(index)==index,"支撑面编号无效。");
        param(@"supportFace",support,Face);
    }
    if(f[@"surfaceSpec"]){
        NSMutableDictionary *spec=[f[@"surfaceSpec"] mutableCopy];
        for(NSString *slot in @[@"faces",@"edges"]){
            bool edge=[slot isEqual:@"edges"];
            NSString *field=edge?@"edge":@"face";
            NSMutableArray *refs=[NSMutableArray array];
            for(D row in spec[slot]){
                NSMutableDictionary *ref=[row mutableCopy];
                NSString *key=[@"surface." stringByAppendingString:ref[@"id"] ?: @""];
                double n=val(ref,field,-1);
                need(n>=(edge?1:0) && floor(n)==n && ref[@"body"] && ref[@"id"],"曲面几何参考无效。");
                if(!edge)need([ref[@"body"] isEqual:target],"请选择同一对象的面。");
                ref[field]=@(r.resolve(key,ref[@"body"],edge?Edge:Face,int(n)));
                [refs addObject:ref];
            }
            spec[slot]=refs;
        }
        out[@"surfaceSpec"]=spec;
    }else if([kind isEqual:@"fillet"] && val(input,@"blendStyle")){
        param(@"sideA",target,Face);param(@"sideB",target,Face);
        if(val(input,@"blendStyle")==2)param(@"middleFace",target,Face);
    }else if([kind isEqual:@"fillet"] || [kind isEqual:@"chamfer"]){
        int selector=int(val(input,@"edges"));
        if(selector==0)param(@"edge",target,Edge);
        if([f[@"extraEdges"] count]){
            NSArray *more=f[@"extraEdges"];
            need(more.count<256,"单个特征最多可以选取 256 条边。");
            NSMutableArray *resolved=[NSMutableArray array];
            for(D entry in more){
                NSString *slot=[@"extra." stringByAppendingString:entry[@"id"] ?: @""];
                need([slot length]>6 && !r.next[slot],"多边选择记录无效。");
                NSMutableDictionary *m=[entry mutableCopy];
                m[@"edge"]=@(r.resolve(slot,target,Edge,int(val(entry,@"edge"))));
                [resolved addObject:m];
            }
            out[@"extraEdges"]=resolved;
        }
        if(selector==2 || (selector==0 && val(input,@"chamferMode")))param(@"face",target,Face);
    }else if([kind isEqual:@"pad"] || [kind isEqual:@"surface"] || [kind isEqual:@"cut"]){
        int end=int(val(input,@"limitPlane"));
        if(end>=1 && end<=3)param(@"endFace",f[@"other"],Face);
        if(end==3)param(@"endVertex",f[@"other"],Vertex);
    }else if([kind isEqual:@"revolve"] && f[@"revolveRefs"]){
        NSMutableDictionary *all=[f[@"revolveRefs"] mutableCopy];
        for(NSString *side in [all allKeys]){
            NSMutableDictionary *ref=[all[side] mutableCopy];
            bool axis=[side isEqual:@"axis"],vertex=[ref[@"kind"] isEqual:@"vertex"];
            for(NSString *field in (axis ? @[@"edge"]:(vertex ? @[@"vertex",@"face"]:@[@"face"]))){
                int n=int(val(ref,field,-1));
                if(n<0)continue;
                NSString *key=[NSString stringWithFormat:@"%@.%@",side,field];
                ref[field]=@(r.resolve(key,ref[@"body"],axis ? Edge:[field isEqual:@"face"] ? Face:Vertex,n));
                if(axis)ref[@"axisReverse"]=r.next[key][@"reversed"];
            }
            all[side]=ref;
        }
        out[@"revolveRefs"]=all;
    }else if([kind isEqual:@"draft"]){
        if(!val(input,@"useBasePlane"))param(@"neutralFace",target,Face);
        if(!val(input,@"allSides")){
            NSMutableArray *faces=[NSMutableArray array];
            for(NSNumber *n in f[@"draftFaces"]){
                NSString *key=[NSString stringWithFormat:@"draft.%lu",(unsigned long)faces.count];
                [faces addObject:@(r.resolve(key,target,Face,n.intValue))];
            }
            out[@"draftFaces"]=faces;
        }
    }else if(([kind isEqual:@"linear"] || [kind isEqual:@"radial"]) && f[@"arraySpec"]){
        NSMutableDictionary *spec=[f[@"arraySpec"] mutableCopy];
        for(NSString *slot in @[@"directions",@"faces"]){
            NSArray *rows=spec[slot];
            bool axis=[slot isEqual:@"directions"];
            need(rows.count<=(axis?2:256),"阵列参考数量无效。");
            NSMutableArray *result=[NSMutableArray array];
            for(D ref in rows){
                if(axis && !ref[@"body"]){[result addObject:ref];continue;}
                NSString *name=axis && ref[@"edge"]?@"edge":@"face";
                NSString *key=[(axis?@"arrayAxis.":@"arrayFace.") stringByAppendingString:ref[@"id"] ?: @""];
                bool edge=[name isEqual:@"edge"];
                double raw=val(ref,name,-1);
                need([ref[@"id"] length] && !r.next[key] && raw>=int(edge) && floor(raw)==raw,"阵列参考已失效。");
                NSMutableDictionary *item=[ref mutableCopy];
                item[name]=@(r.resolve(key,axis?ref[@"body"]:target,edge?Edge:Face,int(raw)));
                if(edge)item[@"linkReverse"]=r.next[key][@"reversed"];
                [result addObject:item];
            }
            if(rows)spec[slot]=result;
        }
        out[@"arraySpec"]=spec;
    }else if([kind isEqual:@"mirror"] && f[@"mirrorSpec"]){
        NSMutableDictionary *spec=[f[@"mirrorSpec"] mutableCopy];
        for(NSString *slot in @[@"planes",@"faces"]){
            NSArray *refs=spec[slot];
            bool plane=[slot isEqual:@"planes"];
            need(refs.count<=(plane?2:256),"镜向参考面数量无效。");
            NSMutableArray *bound=[NSMutableArray array];
            for(D ref in refs){
                if(plane && !ref[@"body"]){[bound addObject:ref];continue;}
                NSString *key=[(plane?@"mirrorPlane.":@"mirrorFace.") stringByAppendingString:ref[@"id"] ?: @""];
                double face=val(ref,@"face",-1);
                need([ref[@"id"] length] && !r.next[key] && face>=0 && floor(face)==face,"镜向参考面标识无效。");
                NSMutableDictionary *entry=[ref mutableCopy];
                entry[@"face"]=@(r.resolve(key,plane?ref[@"body"]:target,Face,int(face)));
                [bound addObject:entry];
            }
            if(refs)spec[slot]=bound;
        }
        out[@"mirrorSpec"]=spec;
    }else if([kind isEqual:@"shell"] && f[@"shellFaces"]){
        NSArray *rows=f[@"shellFaces"];
        need(rows.count<=512,"抽壳参考面过多。");
        NSMutableArray *bound=[NSMutableArray array];
        for(D item in rows){
            NSString *key=[@"wall." stringByAppendingString:item[@"id"] ?: @""];
            double face=val(item,@"face",-1);
            need(key.length>5 && !r.next[key] && face>=0 && face==floor(face),"抽壳面标识无效。");
            NSMutableDictionary *entry=[item mutableCopy];
            entry[@"face"]=@(r.resolve(key,target,Face,int(face)));
            [bound addObject:entry];
        }
        out[@"shellFaces"]=bound;
    }else if([kind isEqual:@"shell"] || [kind isEqual:@"dome"] || [kind isEqual:@"push"] ||
             [kind isEqual:@"resize"] || [kind isEqual:@"heal"] ||
             ([kind isEqual:@"paint"] && val(input,@"faceOnly")))param(@"face",target,Face);
    if(r.next.count==0 && !f[@"shapeLinks"])return f;
    out[@"p"]=p;out[@"shapeLinks"]=r.next;
    return out;
}
}
