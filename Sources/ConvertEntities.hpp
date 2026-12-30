#pragma once
#include <GeomConvert.hxx>
#include <Geom_TrimmedCurve.hxx>

// Projection is only permitted on a coplanar face. The B-rep curves are
// already in world space, including placements on imported component shapes.
// Traversal follows the oriented wire, even for inner loops or the back face.
namespace convertEntities {
static NSArray *spline(const Plane &plane,const TopoDS_Edge &edge,bool reverse){
    double lo,hi;
    Handle(Geom_Curve) source=BRep_Tool::Curve(edge,lo,hi);
    need(!source.IsNull() && hi>lo,"找不到模型曲线。");
    Handle(Geom_TrimmedCurve) segment=new Geom_TrimmedCurve(source,lo,hi);
    auto s=GeomConvert::CurveToBSplineCurve(segment);
    if(s->IsPeriodic())s->SetNotPeriodic();
    const int n=s->NbPoles(),k=s->NbKnots();
    need(3*n+2*k+3<=8192,"单条样条的控制点过多。");
    const double left=s->Knot(1),range=s->Knot(k)-left;
    need(range>1.e-14,"样条区间无效。");
    NSMutableArray *out=[@[@11,@(reverse?1:0),@(reverse?0:1),@(s->Degree()),@(n),@(k)] mutableCopy];
    for(int i=1;i<=n;i++){
        V d(plane.o,s->Pole(i));
        [out addObjectsFromArray:@[@(d.Dot(plane.u)),@(d.Dot(plane.v)),@(s->Weight(i))]];
    }
    for(int i=1;i<=k;i++)
        [out addObjectsFromArray:@[@((s->Knot(i)-left)/range),@(s->Multiplicity(i))]];
    return out;
}
static D boundary(const Shape&s,D args){
    auto face=TopoDS::Face(at(s,TopAbs_FACE,val(args,@"face",-1)));
    BRepAdaptor_Surface surf(face);Plane plane(args);
    need(surf.GetType()==GeomAbs_Plane && abs(plane.n.Dot(V(surf.Plane().Axis().Direction())))>1-1e-8 &&
         surf.Plane().Distance(plane.o)<1e-6,"请选择草图所在的平面");
    auto outer=BRepTools::OuterWire(face);
    need(!outer.IsNull(),"未找到外轮廓");
    NSMutableArray *loops=[NSMutableArray array];
    auto uv=[&](P p){
        V d(plane.o,p);
        return @[@(d.Dot(plane.u)),@(d.Dot(plane.v))];
    };
    auto convert=[&](const TopoDS_Wire &wire){
        NSMutableArray *points=[NSMutableArray array],*chain=[NSMutableArray array];
        double minX=1.e20,maxX=-1.e20,minY=1.e20,maxY=-1.e20;
        int lines=0,arcs=0;double radius=0,angle=0;P center;
        bool sameCircle=true;
        const int count=countOf(wire,TopAbs_EDGE);
        need(count>0 && count<=4096,"轮廓需要 1 至 4096 条边。");
        for(BRepTools_WireExplorer it(wire,face);it.More();it.Next()){
            auto edge=it.Current();BRepAdaptor_Curve c(edge);
            bool reverse=edge.Orientation()==TopAbs_REVERSED;
            double start=c.FirstParameter(),end=c.LastParameter();
            if(reverse)swap(start,end);
            NSArray *a=uv(c.Value(start)),*b=uv(c.Value(end));
            switch(c.GetType()){
            case GeomAbs_Line:{
                double x=[a[0] doubleValue],y=[a[1] doubleValue];
                minX=min(minX,x);maxX=max(maxX,x);minY=min(minY,y);maxY=max(maxY,y);
                [points addObject:a];lines++;
                [chain addObject:[a arrayByAddingObjectsFromArray:b]];
                break;
            }
            case GeomAbs_Circle:{
                auto circle=c.Circle();
                if(!arcs){center=circle.Location();radius=circle.Radius();}
                sameCircle&=center.Distance(circle.Location())<1e-7 && abs(radius-circle.Radius())<1e-7;
                arcs++;angle+=abs(end-start);
                NSArray *mid=uv(c.Value((start+end)*.5));
                [chain addObject:@[a[0],a[1],mid[0],mid[1],b[0],b[1]]];
                break;
            }
            case GeomAbs_Ellipse:{
                auto ellipse=c.Ellipse();
                NSArray *o=uv(ellipse.Location());
                V axis(ellipse.XAxis().Direction());
                double orientation=plane.n.Dot(V(ellipse.Axis().Direction()))<0?-1:1;
                [chain addObject:@[@10,@(start/(2*M_PI)),@(end/(2*M_PI)),o[0],o[1],
                    @(axis.Dot(plane.u)),@(axis.Dot(plane.v)),@(ellipse.MajorRadius()),@(ellipse.MinorRadius()),@(orientation)]];
                break;
            }
            case GeomAbs_BezierCurve:case GeomAbs_BSplineCurve:
            case GeomAbs_Parabola:case GeomAbs_Hyperbola:
                [chain addObject:spline(plane,edge,reverse)];
                break;
            default:throw runtime_error("该面包含无法精确转换的边线。");
            }
        }
        need(chain.count==count,"轮廓不连续");
        if(arcs==count && sameCircle && abs(angle-2*M_PI)<1e-7){
            auto pos=uv(center);
            [loops addObject:@{@"p":@{@"profile":@1,@"d":@(2*radius),@"du":pos[0],@"dv":pos[1]}}];
        }else if(lines==count && lines>=3 && lines<=512){
            bool rect=lines==4;
            for(NSArray *xy in points){
                double x=[xy[0] doubleValue],y=[xy[1] doubleValue];
                rect=rect&&min(abs(x-minX),abs(x-maxX))<1e-7&&min(abs(y-minY),abs(y-maxY))<1e-7;
            }
            if(rect)[loops addObject:@{@"p":@{@"profile":@0,@"du":@((minX+maxX)/2),@"dv":@((minY+maxY)/2),@"w":@(maxX-minX),@"h":@(maxY-minY)}}];
            else [loops addObject:@{@"p":@{@"profile":@3},@"points":points}];
        }else{
            [loops addObject:@{@"p":@{@"profile":@8},@"chain":chain}];
        }
    };
    convert(outer);
    if([args[@"inner"] boolValue])for(TopExp_Explorer ex(face,TopAbs_WIRE);ex.More();ex.Next()){
        if(!outer.IsSame(ex.Current())){
            need(loops.count<101,"面上轮廓过多，请只转换外轮廓");
            convert(TopoDS::Wire(ex.Current()));
        }
    }
    return @{@"loops":loops};
}
}
