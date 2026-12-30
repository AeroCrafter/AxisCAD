// Open CASCADE 7.8.1. All model geometry is double precision and in millimetres.
// OCCT operations run serially. The view receives immutable snapshots, never OCCT pointers.
#import "Kernel.h"
#include <TopoDS.hxx>
#include <BRepLib.hxx>
#include <gp_Lin.hxx>
#include <TopoDS_Compound.hxx>
#include <TopoDS_Solid.hxx>
#include <TopExp.hxx>
#include <TopExp_Explorer.hxx>
#include <BRep_Builder.hxx>
#include <BRep_Tool.hxx>
#include <BRepTools.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRepGProp.hxx>
#include <GProp_GProps.hxx>
#include <BRepBndLib.hxx>
#include <BRepCheck_Analyzer.hxx>
#include <BRepMesh_IncrementalMesh.hxx>
#include <BRepBuilderAPI_Transform.hxx>
#include <BRepBuilderAPI_MakePolygon.hxx>
#include <BRepBuilderAPI_MakeWire.hxx>
#include <BRepBuilderAPI_MakeEdge.hxx>
#include <BRepBuilderAPI_MakeVertex.hxx>
#include <BRepBuilderAPI_MakeFace.hxx>
#include <BRepPrimAPI_MakePrism.hxx>
#include <BRepPrimAPI_MakeRevol.hxx>
#include <BRepPrimAPI_MakeBox.hxx>
#include <BRepPrimAPI_MakeCylinder.hxx>
#include <BRepPrimAPI_MakeCone.hxx>
#include <BRepPrimAPI_MakeSphere.hxx>
#include <BRepOffsetAPI_ThruSections.hxx>
#include <BRepOffsetAPI_MakePipe.hxx>
#include <BRepOffsetAPI_MakeOffsetShape.hxx>
#include <BRepOffsetAPI_MakeThickSolid.hxx>
#include <BRepOffsetAPI_MakeFilling.hxx>
#include <BRepAlgoAPI_Cut.hxx>
#include <BRepClass_FaceClassifier.hxx>
#include <BRepAlgoAPI_Fuse.hxx>
#include <BRepAlgoAPI_Common.hxx>
#include <BRepAlgoAPI_Section.hxx>
#include <BRepExtrema_DistShapeShape.hxx>
#include <BRepFilletAPI_MakeFillet.hxx>
#include <BRepFilletAPI_MakeChamfer.hxx>
#include <BRepAdaptor_Curve.hxx>
#include <BRepAdaptor_Surface.hxx>
#include <BRepClass3d_SolidClassifier.hxx>
#include <GC_MakeArcOfCircle.hxx>
#include <GCPnts_TangentialDeflection.hxx>
#include <GeomAPI_Interpolate.hxx>
#include <Geom_BSplineCurve.hxx>
#include <Geom_TrimmedCurve.hxx>
#include <TopTools_IndexedMapOfShape.hxx>
#include <gp_Circ.hxx>
#include <gp_Elips.hxx>
#include <gp_Pln.hxx>
#include <Bnd_Box.hxx>
#include <STEPControl_Reader.hxx>
#include <StepData_StepModel.hxx>
#include <StepRepr_NextAssemblyUsageOccurrence.hxx>
#include <STEPControl_Writer.hxx>
#include <IGESControl_Reader.hxx>
#include <IGESControl_Writer.hxx>
#include <StlAPI_Writer.hxx>
#include <Interface_Static.hxx>
#include <HLRAlgo_Projector.hxx>
#include <HLRBRep_Algo.hxx>
#include <HLRBRep_HLRToShape.hxx>
#include <ShapeUpgrade_UnifySameDomain.hxx>
#include <algorithm>
#include <cmath>
#include <map>
#include <vector>
#include <string>
#include <stdexcept>
#include <sstream>
#include <unordered_map>
#include <fstream>
using namespace std;
using Shape=TopoDS_Shape;
using D=NSDictionary*;
using P=gp_Pnt;
using V=gp_Vec;
static string str(NSString*s){return s?string(s.UTF8String):"";}
static NSString* ns(const string&s){return [NSString stringWithUTF8String:s.c_str()]?:@"?";}
static void need(bool ok, const char*why){if(!ok)throw runtime_error(why);}
static double val(D p,NSString*k,double d=0){double a=p[k]?[p[k] doubleValue]:d;need(isfinite(a)&&abs(a)<1e7,"尺寸过大或无效");return a;}
static double pos(D p,NSString*k,double d=1){double a=val(p,k,d);need(a>=.0005,"该尺寸必须为正数");return a;}
static NSArray* vec(P p){return @[@(p.X()),@(p.Y()),@(p.Z())];}
static NSArray* dir(gp_Dir p){return @[@(p.X()),@(p.Y()),@(p.Z())];}
static P point(NSArray *a){need(a.count>=3,"没有坐标");return P([a[0] doubleValue],[a[1] doubleValue],[a[2] doubleValue]);}
// The adaptive estimator can stop too early on periodic elliptic side
// faces. OCCT's fixed-order analytic quadrature is both faster and more
// accurate for simple elliptic prisms. Use tightened quadrature if such a
// face is part of a more complex shape with fillets or freeform surfaces.
static void volumeIntegrals(const Shape&s,GProp_GProps&g){
    bool elliptic=false,simple=true;
    for(TopExp_Explorer it(s,TopAbs_FACE);it.More();it.Next()){
        BRepAdaptor_Surface surface(TopoDS::Face(it.Current()),false);
        switch(surface.GetType()){
        case GeomAbs_Plane:case GeomAbs_Cylinder:break;
        case GeomAbs_SurfaceOfExtrusion:
            if(surface.BasisCurve()->GetType()==GeomAbs_Ellipse)elliptic=true;
            else simple=false;
            break;
        default:simple=false;
        }
    }
    if(simple && elliptic)BRepGProp::VolumeProperties(s,g,true);
    else BRepGProp::VolumeProperties(s,g,elliptic?1.e-12:1.e-6,true);
}
static double vol(const Shape&s){GProp_GProps g;volumeIntegrals(s,g);return abs(g.Mass());}
static double area(const Shape&s){GProp_GProps g;BRepGProp::SurfaceProperties(s,g,1.e-6);return g.Mass();}
static int countOf(const Shape&s,TopAbs_ShapeEnum t){int j=0;for(TopExp_Explorer i(s,t);i.More();i.Next())j++;return j;}
static Shape at(const Shape&s,TopAbs_ShapeEnum t,int k){
    if(k>=0)for(TopExp_Explorer i(s,t);i.More();i.Next())if(k--==0)return i.Current();
    throw runtime_error("选中的面或边已改变，请重新选取");
}
static TopoDS_Compound compound(const vector<Shape>&v){
    BRep_Builder b;TopoDS_Compound c;b.MakeCompound(c);for(auto&s:v)b.Add(c,s);return c;
}
static Bnd_Box boxOf(const Shape&s){Bnd_Box b;BRepBndLib::AddOptimal(s,b,false,false);need(!b.IsVoid(),"几何为空");return b;}
static Shape move(const Shape&s,V v){gp_Trsf t;t.SetTranslation(v);return BRepBuilderAPI_Transform(s,t,false).Shape();}
static Shape rotate(const Shape&s,P c,gp_Dir a,double d){if(abs(d)<1.e-9)return s;gp_Trsf t;t.SetRotation(gp_Ax1(c,a),d);return BRepBuilderAPI_Transform(s,t,false).Shape();}
static Shape clean(const Shape&s){
    ShapeUpgrade_UnifySameDomain u(s,true,true,false);u.Build();return u.Shape();
}
static Shape booleanOp(const Shape&a,const Shape&b,string type){
    need(countOf(a,TopAbs_SOLID)>0&&countOf(b,TopAbs_SOLID)>0,"布尔运算需要两个实体");
    Shape o;
    if(type=="union")o=BRepAlgoAPI_Fuse(a,b).Shape();
    else if(type=="common")o=BRepAlgoAPI_Common(a,b).Shape();
    else o=BRepAlgoAPI_Cut(a,b).Shape();
    need(!o.IsNull()&&countOf(o,TopAbs_SOLID)>0,"没有剩余实体，请调整位置或深度");
    if(type=="cut")need(vol(o)+.00000001<vol(a),"刀具没有切到选中实体，请检查平面、方向和位置");
    return clean(o);
}
struct Plane{
    P o;V u,v,n;
    Plane(D f){
        D p=f[@"p"];int ax=val(p,@"axis");o=P(val(p,@"x"),val(p,@"y"),val(p,@"z"));
        u=ax==2?V(0,1,0):V(1,0,0);v=ax==0?V(0,1,0):V(0,0,1);
        if([f[@"basis"] count]==9){
            NSArray*b=f[@"basis"];
            o=point([b subarrayWithRange:NSMakeRange(0,3)]).Translated(V(o.X(),o.Y(),o.Z()));
            u=V(point([b subarrayWithRange:NSMakeRange(3,3)]).XYZ());v=V(point([b subarrayWithRange:NSMakeRange(6,3)]).XYZ());
        }
        n=u.Crossed(v);need(n.Magnitude()>.001,"无效草图基准");n.Normalize();u.Normalize();v=n.Crossed(u);o=o.Translated(val(p,@"du")*u+val(p,@"dv")*v);
    }
    P pt(double a,double b,double z=0)const{return o.Translated(a*u+b*v+z*n);}
};
static TopoDS_Wire circle(P c,V n,double r){
    need(r>.0002,"半径必须大于零");
    return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(gp_Circ(gp_Ax2(c,n),r)).Edge()).Wire();
}
static TopoDS_Wire polygon(vector<P>ps,bool close){
    BRepBuilderAPI_MakePolygon b;for(auto&p:ps)b.Add(p);if(close)b.Close();need(b.IsDone(),"无效轮廓");return b.Wire();
}
static TopoDS_Wire pathOf(Plane pl,NSArray*path,int mode,bool close){
    vector<P> ps;
    for(NSArray*t in path){
        need(t.count>=2,"缺少轮廓坐标");P a=pl.pt([t[0] doubleValue],[t[1] doubleValue],t.count>2?[t[2] doubleValue]:0);
        if(ps.empty()||ps.back().Distance(a)>1e-6)ps.push_back(a);
    }
    if(ps.size()>1&&ps.back().Distance(ps[0])<1.e-6)ps.pop_back();
    need(ps.size()>=(close?3:2),"请补充不同的草图点");
    if(mode==1&&ps.size()>2){
        Handle(TColgp_HArray1OfPnt) a=new TColgp_HArray1OfPnt(1,int(ps.size()));
        for(int i=1;i<=int(ps.size());i++)a->SetValue(i,ps[i-1]);
        GeomAPI_Interpolate cr(a,close,1e-7);cr.Perform();need(cr.IsDone(),"样条插值失败");
        return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(cr.Curve()).Edge()).Wire();
    }
    if(mode==2){
        need(ps.size()==3,"圆弧需要起点、弧上点、终点");GC_MakeArcOfCircle a(ps[0],ps[1],ps[2]);need(a.IsDone(),"圆弧三点不可共线");
        BRepBuilderAPI_MakeWire w;w.Add(BRepBuilderAPI_MakeEdge(a.Value()).Edge());
        if(close)w.Add(BRepBuilderAPI_MakeEdge(ps[2],ps[0]).Edge());return w.Wire();
    }
    return polygon(ps,close);
}
#include "TrimCurves.hpp"
static TopoDS_Wire profile(Plane pl,D f){
    D p=f[@"p"];int type=val(p,@"profile");
    NSArray *rounds=f[@"rounds"];
    if(type==8){
        NSArray *chain=f[@"chain"];
        need(chain.count>0 && chain.count<=4096,"无效的草图线段链");
        BRepBuilderAPI_MakeWire wire;
        for(NSArray *e in chain){
            if(e.count>=7){
                wire.Add(trimcurve::edge(pl,e));
                need(wire.IsDone(),"剪裁曲线端点没有连接");
                continue;
            }
            need(e.count==4 || e.count==6 || e.count==3,"草图曲线数据无效");
            for(NSNumber *x in e)need(isfinite(x.doubleValue)&&abs(x.doubleValue)<1e7,"无效的草图点");
            auto atPoint=[&](int k){return pl.pt([e[k] doubleValue],[e[k+1] doubleValue]);};
            if(e.count==3){
                need(chain.count==1 && [e[2] doubleValue]>1e-6,"无效的草图整圆");
                return circle(atPoint(0),pl.n,[e[2] doubleValue]);
            }
            if(e.count==4){
                need(atPoint(0).Distance(atPoint(2))>1e-7,"不能构造零长度直线");
                wire.Add(BRepBuilderAPI_MakeEdge(atPoint(0),atPoint(2)).Edge());
            }else{
                GC_MakeArcOfCircle arc(atPoint(0),atPoint(2),atPoint(4));
                need(arc.IsDone(),"圆弧三点不构成圆");
                wire.Add(BRepBuilderAPI_MakeEdge(arc.Value()).Edge());
            }
            need(wire.IsDone(),"草图线段没有首尾相接");
        }
        return wire.Wire();
    }
    if(rounds.count){
        need(rounds.count>=3 && rounds.count<=512,"无效的圆角轮廓");
        BRepBuilderAPI_MakeWire w;
        for(NSUInteger i=0;i<rounds.count;i++){
            NSArray *a=rounds[i],*b=rounds[(i+1)%rounds.count];
            need(a.count==7 && b.count==7,"圆角数据不完整");
            auto tangent=[&](NSArray *item,int k){return pl.pt([item[k] doubleValue],[item[k+1] doubleValue]);};
            P end=tangent(a,4);
            if([a[6] doubleValue]>0){
                GC_MakeArcOfCircle arc(tangent(a,0),tangent(a,2),end);
                need(arc.IsDone(),"圆角构造失败");w.Add(BRepBuilderAPI_MakeEdge(arc.Value()).Edge());
            }
            w.Add(BRepBuilderAPI_MakeEdge(end,tangent(b,0)).Edge());
        }
        need(w.IsDone() && w.Wire().Closed(),"圆角轮廓未闭合");
        return w.Wire();
    }
    if(type==6 || type==7){
        double angle=val(p,@"rotation")*M_PI/180;
        double r=pos(p,@"d",10)/2;
        V x=cos(angle)*pl.u+sin(angle)*pl.v,y=pl.n.Crossed(x);
        if(type==7){
            double sides=val(p,@"sides",6);
            need(sides>=3 && sides<=100 && sides==floor(sides),"多边形边数须为 3 至 100 的整数");
            vector<P> vertices;
            for(int i=0;i<sides;i++){
                double t=i*2*M_PI/sides;
                vertices.push_back(pl.o.Translated(r*(cos(t)*x+sin(t)*y)));
            }
            return polygon(vertices,true);
        }
        double h=pos(p,@"span",20)/2;
        P left=pl.o.Translated(-h*x),right=pl.o.Translated(h*x);
        P a=left.Translated(-r*y),b=right.Translated(-r*y),c=right.Translated(r*y),d=left.Translated(r*y);
        BRepBuilderAPI_MakeWire slot;
        slot.Add(BRepBuilderAPI_MakeEdge(a,b).Edge());
        slot.Add(BRepBuilderAPI_MakeEdge(GC_MakeArcOfCircle(b,right.Translated(r*x),c).Value()).Edge());
        slot.Add(BRepBuilderAPI_MakeEdge(c,d).Edge());
        slot.Add(BRepBuilderAPI_MakeEdge(GC_MakeArcOfCircle(d,left.Translated(-r*x),a).Value()).Edge());
        need(slot.IsDone(),"槽口尺寸无效");return slot.Wire();
    }
    need(type>=0 && type<=5,"不支持的草图轮廓");
    if(type>=3)return pathOf(pl,f[@"points"],type-3,true);
    if(type==1)return circle(pl.o,pl.n,pos(p,@"d",20)/2);
    double a=pos(p,@"w",60)/2,b=pos(p,@"h",40)/2;
    if(type==2){
        auto e=gp_Elips(gp_Ax2(pl.o,pl.n,(a>=b?pl.u:pl.v)),max(a,b),min(a,b));
        return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(e).Edge()).Wire();
    }
    return polygon({pl.pt(-a,-b),pl.pt(a,-b),pl.pt(a,b),pl.pt(-a,b)},true);
}
static Shape sheet(Plane pl,D p){
    double l=pos(p,@"w",50),w=pos(p,@"h",35),t=pos(p,@"t",1.5),r=pos(p,@"r",2),fl=pos(p,@"leg",18);
    double a=pos(p,@"angle",90)*M_PI/180, k=val(p,@"k",.4);
    need(a<M_PI-.00001&&k>=0&&k<=1,"折弯角须小于 180°，K 系数应在 0 到 1 之间");
    int bends=val(p,@"bends",1)>1?2:1;double len=l+bends*(fl+a*(r+k*t));
    if(val(p,@"flat")&&bends==1)pl.o=pl.o.Translated((len-l)*.5*pl.u);
    if(val(p,@"flat"))return BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(polygon({pl.pt(-len/2,-w/2),pl.pt(len/2,-w/2),pl.pt(len/2,w/2),pl.pt(-len/2,w/2)},true)).Face(),t*pl.n).Shape();
    BRepBuilderAPI_MakeWire wr;
    auto line=[&](P x,P y){wr.Add(BRepBuilderAPI_MakeEdge(x,y).Edge());};
    auto arc=[&](P x,P y,P z){wr.Add(BRepBuilderAPI_MakeEdge(GC_MakeArcOfCircle(x,y,z).Value()).Edge());};
    auto q=[&](double hand,double rad,double phi,double add){return pl.pt(hand*(l/2+rad*sin(phi)+add*cos(phi)),-w/2,r+t-rad*cos(phi)+add*sin(phi));};
    line(q(-1,r+t,0,0),q(1,r+t,0,0));
    auto bend=[&](int s){
        double R=s>0?r+t:r,S=s>0?r:r+t;
        arc(q(s,R,0,0),q(s,R,a/2,0),q(s,R,a,0));line(q(s,R,a,0),q(s,R,a,fl));
        line(q(s,R,a,fl),q(s,S,a,fl));line(q(s,S,a,fl),q(s,S,a,0));
        arc(q(s,S,a,0),q(s,S,a/2,0),q(s,S,0,0));
    };
    bend(1);line(q(1,r,0,0),q(-1,r,0,0));
    if(bends==2)bend(-1);else line(q(-1,r,0,0),q(-1,r+t,0,0));
    return BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(wr.Wire()).Face(),w*pl.v).Shape();
}
static bool valid(const Shape&);
#include "Fold.hpp"
#include "GuidedShapes.hpp"
// Keep the temporary through tool just outside the targeted part. The
// committed operation still uses the full through distance in both directions.
static pair<double,double> throughSpan(D f,P origin,V direction){
    NSArray *bounds=f[@"previewBounds"];
    if(bounds.count!=2)return {-50000.,50000.};
    P a=point(bounds[0]),b=point(bounds[1]);
    double lo=0,hi=0,margin=clamp(a.Distance(b)*.008,.2,3.);
    for(double x:{a.X(),b.X()})for(double y:{a.Y(),b.Y()})for(double z:{a.Z(),b.Z()}){
        double d=V(origin,P(x,y,z)).Dot(direction);
        lo=min(lo,d);hi=max(hi,d);
    }
    return {lo-margin,hi+margin};
}
#include "Machining.hpp"
#include "DirectFeatures.hpp"
#include "EndConditions.hpp"
struct Item{Shape s;string name;string color;bool assembly=false;};
using Model=map<string,Item>;
static Item get(const Model&m,const string&key){
    auto it=m.find(key);need(it!=m.end(),"请先在视图中选中目标实体，或恢复上游特征");return it->second;
}
static TopTools_IndexedMapOfShape allEdges(const Shape&s){
    TopTools_IndexedMapOfShape es;TopExp::MapShapes(s,TopAbs_EDGE,es);return es;
}
static Shape edgeOf(const Shape&s,int k){
    auto es=allEdges(s);need(k>=1&&k<=es.Extent(),"请在边附近单击选择一条边");return es(k);
}
#include "RevolveLimits.hpp"
static vector<P> samples(const TopoDS_Edge&e);
static Shape makeShape(NSString *kind,D f,const Shape &limit=Shape(),const Model *history=nullptr,
                       NSMutableArray *outline=nil){
    string type=str(kind);D p=f[@"p"];Plane pl(f);
    double depth=val(p,@"depth",5);
    if(type=="rib")return direct::rib(f);
    if(type=="helix")return guides::helix(f);
    if(type=="loft" && f[@"sections"])return guides::loft(f);
    if(type=="sweep" && (f[@"rail"] || f[@"section"]))return guides::sweep(f);
    if(type=="sphere")return BRepPrimAPI_MakeSphere(pl.o,pos(p,@"d",20)/2).Shape();
    if(type=="sheet")return sheet(pl,p);
    if(type=="strip")return foldedStrip(pl,f);
    if(type=="loft"){
        BRepOffsetAPI_ThruSections b(val(p,@"solid",1)!=0,val(p,@"ruled")!=0,1e-6);
        b.CheckCompatibility(true);double last=-1.e15;int count=0;
        for(NSArray*a in f[@"points"]){
            need(a.count>=5,"放样截面数据不完整");double z=[a[0] doubleValue],x=[a[1] doubleValue],y=[a[2] doubleValue];
            double w=[a[3] doubleValue],h=[a[4] doubleValue];
            need(z>last&&w>0&&h>0,"放样高度应递增，截面长宽需为正");last=z;
            Plane sec=pl;sec.o=pl.pt(x,y,z);
            int form=a.count>5?[a[5] intValue]:2;
            if(form==0)b.AddWire(profile(sec,@{@"p":@{@"w":@(w),@"h":@(h)}}));
            else if(abs(w-h)<.000001)b.AddWire(circle(sec.o,sec.n,w/2));
            else b.AddWire(profile(sec,@{@"p":@{@"profile":@2,@"w":@(w),@"h":@(h)}}));
            count++;
        }
        need(count>=2,"放样需至少两个截面");b.Build();need(b.IsDone(),"截面无法放样");return b.Shape();
    }
    if(type=="sweep"||type=="curve"){
        TopoDS_Wire w=pathOf(pl,f[@"points"],val(p,@"spline",1),false);
        if(type=="curve")return w;
        BRepAdaptor_Curve curve(TopoDS::Edge(at(w,TopAbs_EDGE,0)));P a;V tangent;curve.D1(curve.FirstParameter(),a,tangent);
        auto sec=circle(a,tangent,pos(p,@"d",4)/2);
        Shape prof=val(p,@"solid",1)?Shape(BRepBuilderAPI_MakeFace(sec).Face()):Shape(sec);
        return BRepOffsetAPI_MakePipe(w,prof).Shape();
    }
    if(type=="hole"){
        Shape support;
        if(history && p[@"farBore"])support=get(*history,str(f[@"target"])).s;
        auto tools=machining::holes(f,support);
        if(tools.size()==1)return tools.front();
        return compound(tools);
    }
    NSArray *loops=f[@"contours"];
    need(loops.count<=(type=="sketch" ? 4096:100),"草图线段或闭合轮廓数超出上限");
    // The first contour can itself be construction geometry. Retain the
    // original sketch frame for the feature's axis and depth in that case.
    vector<Shape> wires,refs;
    NSMutableArray<NSString *> *keys=[NSMutableArray array];
    if(type=="sketch" && [f[@"layoutPoints"] count]){
        need([f[@"layoutPoints"] count]<=512,"草图点数量超限");
        Plane base(@{@"basis":f[@"basis"] ?: @[],@"p":@{@"axis":@(val(p,@"axis"))}});
        for(NSArray *xy in f[@"layoutPoints"]){
            need(xy.count==2,"无效的草图点");
            refs.push_back(BRepBuilderAPI_MakeVertex(base.pt([xy[0] doubleValue],[xy[1] doubleValue])).Vertex());
        }
    }
    NSArray *all=[@[f] arrayByAddingObjectsFromArray:loops?:@[]];
    for(D loop in all){
            if(val(loop[@"p"],@"profile")==9){
                need(type=="sketch","独立的草图点不能拉伸。");continue;
            }
            if(type=="sketch" && loop[@"chain"]){
                refs.push_back(profile(Plane(loop),loop));
                continue;
            }
            if([loop[@"construction"] boolValue]){
                if(type=="sketch")refs.push_back(profile(Plane(loop),loop));
                continue;
            }
            Plane frame(loop);
            need(frame.n.IsEqual(pl.n,1e-7,1e-7) && abs(V(pl.o,frame.o).Dot(pl.n))<1e-6,"轮廓必须在同一平面上");
            auto next=profile(frame,loop);
            if(loop[@"chain"])need(next.Closed(),"存在未闭合的草图，请补齐端点或设为构造几何体");
            for(auto &other:wires){
                BRepExtrema_DistShapeShape gap(other,next);
                need(gap.IsDone() && gap.Value()>1e-6,"轮廓相交或相切，请分开绘制");
            }
            wires.push_back(next);
            [keys addObject:loop[@"boundaryKey"] ?: @""];
    }
    if(wires.empty()){
        need(type=="sketch" && !refs.empty(),"只有构造几何体，无法生成特征。请保留至少一个普通闭合轮廓。");
        return compound(refs);
    }
    Shape wire=wires.size()==1?wires.front():Shape(compound(wires));
    Shape face;
    NSArray *chosen=f[@"selectedRegions"];
    if(wires.size()>1 || chosen || outline){
        // Disjoint boundaries form a containment forest. Use one common plane
        // to normalize winding. Even depths are filled, odd depths are holes.
        const gp_Pln support(pl.o,pl.n);
        vector<TopoDS_Face> regions;
        vector<double> sizes;
        for(auto &item:wires){
            auto region=BRepBuilderAPI_MakeFace(support,TopoDS::Wire(item),true).Face();
            need(valid(region),"无效的闭合轮廓");
            regions.push_back(region);
            sizes.push_back(area(region));
        }
        int n=int(wires.size());
        vector<int> parent(n,-1);
        for(int i=0;i<n;i++){
            P sample=BRep_Tool::Pnt(TopoDS::Vertex(at(wires[i],TopAbs_VERTEX,0)));
            for(int j=0;j<n;j++){
                if(sizes[j]<=sizes[i] || (parent[i]!=-1 && sizes[parent[i]]<=sizes[j]))continue;
                BRepClass_FaceClassifier test(regions[j],sample,1e-7);
                if(test.State()==TopAbs_IN)parent[i]=j;
            }
        }
        // A region is the interior of a boundary minus its immediate children.
        // Only transitions between selected and unselected material make edges.
        // Adjacent selected cells thus form one prism without coincident walls.
        if(outline){
            for(int i=0;i<n;i++){
                NSMutableArray *poly=[NSMutableArray array];
                for(BRepTools_WireExplorer it(TopoDS::Wire(wires[i]));it.More();it.Next()){
                    const auto &edge=it.Current();
                    auto pts=samples(edge);
                    if(edge.Orientation()==TopAbs_REVERSED)std::reverse(pts.begin(),pts.end());
                    for(auto &p:pts)[poly addObject:vec(p)];
                }
                double net=sizes[i];
                for(int j=0;j<n;j++)if(parent[j]==i)net-=sizes[j];
                [outline addObject:@{@"key":keys[i],@"parent":@(parent[i]),@"area":@(net),@"path":poly}];
            }
            return wire;
        }
        vector<bool> keep(n,false);
        if(chosen){
            need((type=="pad" || type=="cut") && chosen.count && chosen.count<=keys.count,
                 "请至少选择一个拉伸区域。");
            for(NSString *key in chosen){
                auto i=[keys indexOfObject:key];
                need(i!=NSNotFound && !keep[i],"所选轮廓已更改，请重新选择拉伸区域。");
                keep[i]=true;
            }
        }else{
            for(int i=0;i<n;i++){
                int depth=0;
                for(int j=parent[i];j>=0;j=parent[j])++depth;
                keep[i]=depth%2==0;
            }
        }
        vector<Shape> filled;
        for(int i=0;i<n;i++){
            if(!keep[i] || (parent[i]>=0 && keep[parent[i]]))continue;
            BRepBuilderAPI_MakeFace builder(regions[i]);
            for(int j=0;j<n;j++)if(!keep[j] && parent[j]>=0 && keep[parent[j]]){
                int owner=parent[j];
                while(parent[owner]>=0 && keep[parent[owner]])owner=parent[owner];
                if(owner!=i)continue;
                auto hole=TopoDS::Wire(at(regions[j],TopAbs_WIRE,0));
                hole.Reverse();builder.Add(hole);
            }
            filled.push_back(builder.Face());
        }
        need(!filled.empty(),"无法识别草图轮廓");
        face=filled.size()==1?filled[0]:Shape(compound(filled));
    }else face=BRepBuilderAPI_MakeFace(TopoDS::Wire(wire)).Face();
    need(BRepCheck_Analyzer(face).IsValid(),"轮廓自交或未闭合");
    if(type=="sketch"){
        if(refs.empty())return wire;
        refs.push_back(wire);return compound(refs);
    }
    if(type=="planar")return face;
    if(type=="revolve")return turn::revolve(val(p,@"solid",1)?face:wire,f,history,pl);
    need(abs(depth)>.0001,"拉伸长度不能为零");
    Shape seed=type=="surface"?Shape(wire):Shape(face);
    double start=val(p,@"startOffset"),sign=depth<0 ? -1.:1.;
    if(val(p,@"limitPlane")){
        if(abs(start)>1.e-10)seed=move(seed,start*pl.n);
        if(val(p,@"limitPlane")>=4){
            return termination::toBody(seed,pl.pt(0,0,start),sign*pl.n,limit,
                                       val(p,@"limitPlane")==5,type=="surface");
        }
        return termination::toPlane(seed,pl,p,start,type=="surface");
    }
    else if(val(p,@"midplane"))start-=depth/2;
    else if(type=="cut" && val(p,@"through",1)){
        // Old projects use "through" for both directions.
        auto [lo,hi]=throughSpan(f,pl.pt(0,0,start),pl.n);
        if(val(p,@"oneWay"))depth=sign<0 ? lo:hi;
        else{start+=lo;depth=hi-lo;}
    }else if(val(p,@"secondDir")){
        double back=sign*pos(p,@"depth2",5);
        start-=back;depth+=back;
    }
    if(abs(start)>1.e-10)seed=move(seed,start*pl.n);
    return BRepPrimAPI_MakePrism(seed,depth*pl.n).Shape();
}

static vector<P> samples(const TopoDS_Edge&e){
    vector<P> a;if(BRep_Tool::Degenerated(e))return a;BRepAdaptor_Curve c(e);
    if(c.GetType()==GeomAbs_Line){a.push_back(c.Value(c.FirstParameter()));a.push_back(c.Value(c.LastParameter()));return a;}
    try{GCPnts_TangentialDeflection g(c,.13,.025,4);for(int i=1;i<=g.NbPoints();i++)a.push_back(g.Value(i));}catch(...){}
    return a;
}
#include "FilletControl.hpp"
#include "FaceBlends.hpp"
#include "WallShell.hpp"
static Shape adjust(Shape s,NSString*what,D f,NSMutableArray *markers=nil,NSMutableArray *created=nil){
    D p=f[@"p"];string kind=str(what);Plane pl(f);
    if(kind=="push"||kind=="resize"){
        auto face=TopoDS::Face(at(s,TopAbs_FACE,val(p,@"face",-1)));
        BRepAdaptor_Surface a(face);
        need(countOf(s,TopAbs_SOLID)>0,"直接改面需要一个实体");
        if(kind=="push"){
            need(a.GetType()==GeomAbs_Plane,"请在三维模型上选择一个平面");
            V n(a.Plane().Axis().Direction());if(face.Orientation()==TopAbs_REVERSED)n.Reverse();
            double h=val(p,@"distance",1);need(abs(h)>.00001,"偏移量不能为零");
            Shape ext=BRepPrimAPI_MakePrism(face,h*n,true).Shape();
            return booleanOp(s,ext,h>0?"union":"cut");
        }
        need(a.GetType()==GeomAbs_Cylinder,"请在完整圆柱形孔壁或外壁上选取");
        double u0,u1,v0,v1;BRepTools::UVBounds(face,u0,u1,v0,v1);
        need(abs(u1-u0-2*M_PI)<1.e-4,"只支持完整圆柱面。分割面建议重新打孔。");
        gp_Cylinder c=a.Cylinder();V n(c.Axis().Direction());
        P base=c.Location().Translated(n*v0);
        double radius=c.Radius(),r=pos(p,@"d")/2.0;
        need(abs(r-radius)>1.e-5,"请输入新的直径");
        gp_Ax2 ax(base,n);
        Shape hi=BRepPrimAPI_MakeCylinder(ax,max(radius,r),v1-v0).Shape();
        Shape lo=BRepPrimAPI_MakeCylinder(ax,min(radius,r),v1-v0).Shape();
        Shape ring=BRepAlgoAPI_Cut(hi,lo).Shape();
        bool inner=face.Orientation()==TopAbs_REVERSED;
        return booleanOp(s,ring,(r>radius)==inner?"cut":"union");
    }
    if(kind=="scale"){
        auto box=boxOf(s);
        P c=val(p,@"fromOrigin")?P(0,0,0):box.CornerMin().Translated(.5*V(box.CornerMin(),box.CornerMax()));
        double factor=pos(p,@"factor");
        need(factor<=1000,"缩放比例过大");
        gp_Trsf tr;tr.SetScale(c,factor);
        return BRepBuilderAPI_Transform(s,tr,true).Shape();
    }
    if(kind=="move"){
        Bnd_Box b=boxOf(s);P c=b.CornerMin().Translated(.5*V(b.CornerMin(),b.CornerMax()));
        for(auto kv:{make_pair(@"rx",gp::DX()),make_pair(@"ry",gp::DY()),make_pair(@"rz",gp::DZ())})
            s=rotate(s,c,kv.second,val(p,kv.first)*M_PI/180.);
        return move(s,V(pl.o.XYZ()));
    }
    if(kind=="mirror"){gp_Trsf t;t.SetMirror(gp_Ax2(pl.o,pl.n));return BRepBuilderAPI_Transform(s,t,true).Shape();}
    if(kind=="offset"){
        BRepOffsetAPI_MakeOffsetShape o;o.PerformByJoin(s,val(p,@"t",1.),1e-5);need(o.IsDone(),"曲面偏移失败");return o.Shape();
    }
    if(kind=="shell"){
        if(f[@"shellFaces"])return wallShell::make(s,f);
        TopTools_ListOfShape list;list.Append(at(s,TopAbs_FACE,val(p,@"face",-1)));
        BRepOffsetAPI_MakeThickSolid tool;tool.MakeThickSolidByJoin(s,list,-pos(p,@"t"),1e-4);
        need(tool.IsDone(),"抽壳失败，请减小厚度");return tool.Shape();
    }
    if(kind=="section"){
        BRepAlgoAPI_Section tool(s,gp_Pln(pl.o,pl.n),false);tool.Approximation(true);tool.Build();need(tool.IsDone()&&countOf(tool.Shape(),TopAbs_EDGE)>0,"剖切面没有穿过模型");return tool.Shape();
    }
    if(kind=="fillet" && val(p,@"blendStyle")){
        const double mode=val(p,@"blendStyle");
        need((mode==1 || mode==2) && !val(p,@"variable") && ![f[@"extraEdges"] count],"请先选择一种圆角类型。");
        if(mode==1)return faceBlend::join(s,p,created);
        return faceBlend::full(s,p,created);
    }
    auto es=allEdges(s);vector<TopoDS_Edge> selected;int selector=val(p,@"edges");
    NSArray *extra=f[@"extraEdges"];
    need(!extra || ([extra isKindOfClass:NSArray.class] && extra.count<256),"单个特征最多可选 256 条边。");
    if(extra.count)need(selector==0 && !val(p,@"variable") && !val(p,@"chamferMode"),
                         "多条边仅适用于等半径、多半径圆角或等距离倒角。");
    if(selector==0){
        TopTools_IndexedMapOfShape chosen;
        auto addEdge=[&](D item){
            double index=val(item,@"edge");
            need(index>=1 && index<=es.Extent() && index==floor(index),"请选择一条有效的实体边线。");
            auto edge=TopoDS::Edge(es(int(index)));
            need(!chosen.Contains(edge) && !BRep_Tool::Degenerated(edge),"所选边线重复或已经退化。");
            chosen.Add(edge);selected.push_back(edge);
        };
        addEdge(p);
        for(D item in extra)addEdge(item);
    }
    else if(selector==2){
        for(TopExp_Explorer j(at(s,TopAbs_FACE,val(p,@"face",-1)),TopAbs_EDGE);j.More();j.Next())selected.push_back(TopoDS::Edge(j.Current()));
    }else for(int j=1;j<=es.Extent();j++){
        auto e=TopoDS::Edge(es(j));
        if(selector==1){
            BRepAdaptor_Curve c(e);
            if(c.GetType()!=GeomAbs_Line||!c.Line().Direction().IsParallel(pl.n,1.e-5))continue;
        }
        selected.push_back(e);
    }
    need(!selected.empty(),"没有匹配的边");double r=pos(p,@"r",1);
    if(kind=="fillet"){
        BRepFilletAPI_MakeFillet a(s);
        map<int,double> radii;
        for(size_t i=0;i<selected.size();++i){
            auto &e=selected[i];
            if(val(p,@"variable")){
                need(selector==0 && !BRep_Tool::IsClosed(e),"变半径圆角需选取一条非闭合边");
                variableFillet(a,e,f,r,markers);
            }else{
                double radius=extra.count && i>0 && val(p,@"multipleRadius") ? pos(extra[i-1],@"radius",0):r;
                if(markers && extra.count && val(p,@"multipleRadius")){
                    BRepAdaptor_Curve curve(e);
                    auto at=curve.Value((curve.FirstParameter()+curve.LastParameter())*.5);
                    [markers addObject:@{@"edge":@(es.FindIndex(e)),@"radius":@(radius),@"point":vec(at)}];
                }
                int contour=a.Contour(e);
                if(!contour){
                    a.Add(radius,e);contour=a.Contour(e);
                    if(extra.count)need(contour>0,"无法为所选边线创建圆角。");
                    if(contour)radii[contour]=radius;
                }else if(extra.count){
                    need(radii.count(contour) && abs(radii.at(contour)-radius)<1.e-7,
                         "同一相切边链不能使用不同半径，请统一半径。");
                }
            }
        }
        a.Build();need(a.IsDone(),"圆角失败，请减小半径或改选边");return finishEdges(a,selected,created);
    }
    BRepFilletAPI_MakeChamfer a(s);
    for(auto &e:selected){
        int mode=val(p,@"chamferMode");
        if(!mode){
            if(a.Contour(e)==0)a.Add(r,e);
            if(extra.count)need(a.Contour(e)>0,"无法为所选边线创建倒角。");
            continue;
        }
        need(selector==0 || selector==2,"不对称倒角需先选择面和边。");
        auto base=TopoDS::Face(at(s,TopAbs_FACE,val(p,@"face",-1)));
        need(allEdges(base).Contains(e),"所选边不在基准面上。");
        if(val(p,@"flipEnds")){
            bool found=false;
            for(TopExp_Explorer ex(s,TopAbs_FACE);ex.More();ex.Next()){
                if(!ex.Current().IsSame(base)&&allEdges(ex.Current()).Contains(e)){
                    base=TopoDS::Face(ex.Current());found=true;break;
                }
            }
            need(found,"所选边没有另一相邻面。");
        }
        if(mode==1)a.Add(r,pos(p,@"r2",2),e,base);
        else{
            double angle=pos(p,@"chamferAngle",45);need(angle<90,"倒角角度需在 0° 和 90° 之间。");
            a.AddDA(r,angle*M_PI/180.,e,base);
        }
    }
    a.Build();need(a.IsDone(),"倒角失败，请减小尺寸或改选边");return finishEdges(a,selected,created);
}
static Shape mate(const Shape&sh,const Shape&ref,D p){
    auto f1=TopoDS::Face(at(sh,TopAbs_FACE,val(p,@"face",-1))),f2=TopoDS::Face(at(ref,TopAbs_FACE,val(p,@"ref",-1)));
    BRepAdaptor_Surface a(f1),b(f2);gp_Dir u,v;P o,r;bool cyl=false;
    if(a.GetType()==GeomAbs_Plane&&b.GetType()==GeomAbs_Plane){
        u=a.Plane().Axis().Direction();v=b.Plane().Axis().Direction();o=a.Plane().Location();r=b.Plane().Location();
        if(f1.Orientation()==TopAbs_REVERSED)u.Reverse();if(f2.Orientation()==TopAbs_REVERSED)v.Reverse();
    }else if(a.GetType()==GeomAbs_Cylinder&&b.GetType()==GeomAbs_Cylinder){
        cyl=true;u=a.Cylinder().Axis().Direction();v=b.Cylinder().Axis().Direction();
        o=a.Cylinder().Location();r=b.Cylinder().Location();
    }else throw runtime_error("配合需两个平面或两个圆柱面");
    gp_Dir target=cyl?(u.Dot(v)<0?v.Reversed():v):v.Reversed();if(val(p,@"flip"))target.Reverse();
    if(!cyl){
        GProp_GProps cg;BRepGProp::SurfaceProperties(f1,cg);o=cg.CentreOfMass();
    }
    Shape out=sh;
    if(!u.IsEqual(target,1e-7)){
        V axis=V(u).Crossed(V(target));
        if(axis.Magnitude()<1e-7)axis=V(u).Crossed(abs(u.X())<.8?V(1,0,0):V(0,1,0));
        out=rotate(sh,o,axis,u.Angle(target));
    }
    V dr(o,r);double along=dr.Dot(V(v));double gap=val(p,@"gap");
    return move(out,cyl?dr-along*V(v)+gap*V(v):(along+gap)*V(v));
}
static Shape readCAD(NSString *file,bool *assembly=nullptr){
    const char*path=file.fileSystemRepresentation;
    NSString *ext=file.pathExtension.lowercaseString;Shape s;
    if([ext isEqual:@"brep"]){
        BRep_Builder bb;need(BRepTools::Read(s,path,bb),"BREP 读取失败");
    }else if([ext hasPrefix:@"ig"]){
        IGESControl_Reader in;need(in.ReadFile(path)==IFSelect_RetDone,"IGES 读取失败");in.TransferRoots();s=in.OneShape();
    }else{
        STEPControl_Reader in;need(in.ReadFile(path)==IFSelect_RetDone,"STEP 读取失败，检查格式与文件完整性");
        if(assembly){
            auto model=in.StepModel();
            for(int i=1;i<=model->NbEntities();++i){
                if(model->Value(i)->IsKind(STANDARD_TYPE(StepRepr_NextAssemblyUsageOccurrence))){
                    *assembly=true;break;
                }
            }
        }
        in.TransferRoots();s=in.OneShape();
    }
    need(!s.IsNull(),"导入文件中没有实体");return s;
}
static bool valid(const Shape&s){return !s.IsNull()&&BRepCheck_Analyzer(s).IsValid();}
// A feature pattern reuses the resolved cutter of the original operation.
// A body pattern keeps the old behavior of creating distinct selectable bodies.
static vector<Shape> instances(D f,const Shape& shape){
    bool linear=[f[@"kind"] isEqual:@"linear"];D p=f[@"p"];Plane pl(f);
    double nx=val(p,@"count",4),ny=linear?val(p,@"rows",1):1;
    need(nx==floor(nx)&&ny==floor(ny)&&nx>=2&&nx<=300&&ny>=1&&nx*ny<=400,"请检查阵列数量，实例上限为 400");
    double angle=val(p,@"angle",360)*M_PI/180.;
    V step(val(p,@"dx",30),val(p,@"dy"),val(p,@"dz"));
    double pitch=val(p,@"pitch",25);
    if(linear)need(step.Magnitude()>1e-6 && (ny==1 || (abs(pitch)>1e-6 && step.Crossed(pl.v).Magnitude()>1e-6)),"阵列步距不能为零，两个方向不能平行");
    else need(abs(angle)>1e-8 && abs(angle)<=2*M_PI+1e-9,"阵列角度应在一周以内且不能为零");
    vector<Shape> result;
    for(int y=0;y<ny;y++)for(int x=0;x<nx;x++){
        if(!x&&!y)continue;
        result.push_back(linear?move(shape,x*step+y*pl.v*pitch):
            rotate(shape,pl.o,pl.n,angle*x/(abs(abs(angle)-2*M_PI)<1.e-9?nx:nx-1)));
    }
    return result;
}
static vector<Shape> patternTools(D f){
    D source=f[@"seed"];
    need(source && [source[@"target"] isEqual:f[@"target"]] && ![source[@"skip"] boolValue] &&
        [source[@"id"] isEqual:f[@"other"]] && ([source[@"kind"] isEqual:@"hole"] || [source[@"kind"] isEqual:@"cut"]),
        "找不到阵列源孔或切除特征，请恢复源特征");
    return instances(f,makeShape(source[@"kind"],source));
}
// Resolve against the stage just before the edited feature. A missing reference
// must abort the rebuild. The dialog's last displayed distance is only a preview.
static D endReference(const Model &model,D f){
    D p=f[@"p"];
    const double mode=val(p,@"limitPlane");
    if(!mode || mode>=4)return f;
    auto s=get(model,str(f[@"other"])).s;
    Plane plane(f);
    NSMutableDictionary *copy=[f mutableCopy],*settings=[p mutableCopy];
    copy[@"p"]=settings;
    [settings removeObjectsForKeys:@[@"endNX",@"endNY",@"endNZ"]];
    if(mode==3){
        TopTools_IndexedMapOfShape vertices;
        TopExp::MapShapes(s,TopAbs_VERTEX,vertices);
        double v=val(p,@"endVertex");
        need(v>0 && v==floor(v) && v<=vertices.Extent(),"终止顶点已不存在，请重新选择。");
        const auto vertex=TopoDS::Vertex(vertices(int(v)));
        if(p[@"endFace"] && val(p,@"endFace")>=0){
            auto support=at(s,TopAbs_FACE,int(val(p,@"endFace")));
            TopTools_IndexedMapOfShape ends;
            TopExp::MapShapes(support,TopAbs_VERTEX,ends);
            need(ends.Contains(vertex),"终止顶点已不在所选面上，请重新选择。");
        }
        auto q=BRep_Tool::Pnt(vertex);
        settings[@"endStation"]=@(V(q.XYZ()).Dot(plane.n));
        return copy;
    }
    auto face=TopoDS::Face(at(s,TopAbs_FACE,val(p,@"endFace",-1)));
    BRepAdaptor_Surface adaptor(face);
    need(adaptor.GetType()==GeomAbs_Plane,"终止面已改变。曲面请使用「成形到实体」。");
    const auto ref=adaptor.Plane();
    V n(ref.Axis().Direction());if(face.Orientation()==TopAbs_REVERSED)n.Reverse();
    const double axial=n.Dot(plane.n);
    need(abs(axial)>1.e-7 && axial*val(p,@"endSense",1)>0,"终止面方向已改变或与拉伸方向平行。");
    if(!val(p,@"followPlane")) {
        // Pre-v13 references were explicitly parallel. Preserve that constraint.
        need(n.IsParallel(plane.n,1e-6),"原平行终止面已改变，请重新选择。");
        n=plane.n;
    }
    settings[@"endStation"]=@(V(ref.Location().XYZ()).Dot(n));
    settings[@"endNX"]=@(n.X());settings[@"endNY"]=@(n.Y());settings[@"endNZ"]=@(n.Z());
    return copy;
}

static Shape terminatedShape(const Model &model,D f){
    D p=f[@"p"];
    const double mode=val(p,@"limitPlane");
    need(mode>=0 && mode<=5 && floor(mode)==mode,"无法识别拉伸终止条件。");
    if(mode>=4){
        NSString*style=f[@"kind"];
        const bool next=mode==5;
        need(!next || [style isEqual:@"cut"],"成形到下一面需要先选择切除实体。");
        auto key=str(f[next?@"target":@"other"]);
        need(next || key!=str(f[@"target"]) || (!val(p,@"merge") && ![style isEqual:@"cut"]),
             "请另选一个终止实体，或用「成形到下一面」切除。");
        auto shape=get(model,key).s;
        return makeShape(style,f,shape);
    }
    return makeShape(f[@"kind"],endReference(model,f),Shape(),&model);
}
#include "PatternKernel.hpp"
#include "MirrorFeatures.hpp"
#include "FeatureArray.hpp"
#include "SurfaceFeatures.hpp"
static Shape placed(const Shape&shape,NSArray*values){
        if(!values.count)return shape;
        need(values.count==12,"固定位置数据不完整");
        double a[12];
        for(int i=0;i<12;i++){
            a[i]=[values[i] doubleValue];
            need(isfinite(a[i])&&abs(a[i])<1.e8,"固定位置超出范围");
        }
        gp_Trsf t;
        t.SetValues(a[0],a[1],a[2],a[3],a[4],a[5],a[6],a[7],a[8],a[9],a[10],a[11]);
        need(!t.IsNegative()&&abs(t.ScaleFactor()-1)<1.e-8,"固定位置必须为刚体变换");
        return BRepBuilderAPI_Transform(shape,t,false).Shape();
}
static void build(Model&m,D f){
    string key=str(f[@"id"]),kind=str(f[@"kind"]),a=str(f[@"target"]),b=str(f[@"other"]);
    D p=f[@"p"];if([f[@"skip"] boolValue])return;
    auto put=[&](string id,Shape s,string name,string c){need(!s.IsNull(),"运算没有返回实体");m[id]={s,name,c};};
    string title=str(f[@"name"]),col=str(f[@"color"]);
    if(f[@"surfaceSpec"]){surfaceOps::apply(m,f);return;}
    if(kind=="import"){
        bool assembly=false;
        Shape all=readCAD(f[@"file"],&assembly);
        // Inserted files are rigid components, including multi-solid parts.
        if(val(p,@"component")==1){
            need(countOf(all,TopAbs_SOLID)>0,"装配零部件需要封闭实体");
            put(key,all,title,col);return;
        }
        int j=0;
        // Keep separately selectable solids and all surface / curve components.
        for(auto typ:{TopAbs_SOLID,TopAbs_SHELL,TopAbs_FACE,TopAbs_WIRE,TopAbs_EDGE}){
            TopAbs_ShapeEnum skip=typ==TopAbs_SOLID?TopAbs_SHAPE:TopAbs_ShapeEnum(int(typ)-1);
            for(TopExp_Explorer e(all,typ,skip);e.More();e.Next()){
                string id=j?key+"_"+to_string(j):key;
                put(id,e.Current(),title+" · "+to_string(j+1),col);++j;
                need(j<=15000,"单次导入限制为 15000 个体");
            }
        }
        need(j>0,"未读到曲面或实体");m.at(key).assembly=assembly;return;
    }
    if(kind=="reference"){
        Plane frame(f);double d=val(p,@"distance");
        put(key,polygon({frame.pt(-55,-40,d),frame.pt(55,-40,d),frame.pt(55,40,d),frame.pt(-55,40,d)},true),title,col);
        return;
    }
    if(kind=="delete"){get(m,a);m.erase(a);return;}
    if(kind=="paint"){
        Item old=get(m,a);
        if(val(p,@"faceOnly")==1)at(old.s,TopAbs_FACE,int(val(p,@"face",-1)));
        else put(a,old.s,old.name,col);
        return;
    }
    if(kind=="linear"||kind=="radial"){
        Item old=get(m,a);
        if(val(p,@"patternFeature")){
            Shape result=patternCut(old.s,patternTools(f));
            need(valid(result),"切除阵列无效");put(a,result,old.name,old.color);
        }else{
            int i=0;
            for(auto &v:instances(f,old.s)){
                ++i;put(key+"_"+to_string(i),v,title+" · "+to_string(i+1),old.color);
            }
        }
        return;
    }
    Shape out;bool replace=false;
    if(kind=="split"){
        auto old=get(m,a);
        auto halves=direct::split(old.s,f);
        int keep=val(p,@"keepSide");
        put(a,keep==2?halves.second:halves.first,old.name,old.color);
        if(keep==0)put(key,halves.second,title,col);
        return;
    }
    if(kind=="heal" || kind=="dome" || kind=="thicken" || kind=="rib"){
        out=direct::change(get(m,a).s,f);
        replace=kind!="thicken" || !val(p,@"copy");
    }else if(kind=="draft"){
        out=machining::draft(get(m,a).s,f);replace=true;
    }else if(kind=="hole" && val(p,@"positions")){
        auto support=get(m,a).s;
        out=patternCut(support,machining::holes(f,support));replace=true;
    }else if(kind=="mate"){out=mate(get(m,a).s,get(m,b).s,p);replace=true;}
    else if(kind=="boolean"){
        need(a!=b,"请选择两个不同的实体");
        int op=val(p,@"op");out=booleanOp(get(m,a).s,get(m,b).s,op==0?"union":op==1?"cut":"common");m.erase(b);replace=true;
    }else if(kind=="scale"||kind=="push"||kind=="resize"||kind=="move"||kind=="mirror"||kind=="offset"||kind=="shell"||kind=="section"||kind=="fillet"||kind=="chamfer"){
        Shape source=get(m,a).s;
        if(kind=="move"&&val(p,@"copy"))source=placed(source,f[@"sourcePose"]);
        out=adjust(source,f[@"kind"],f);
        replace=kind!="section"&&!(kind=="mirror"||val(p,@"copy"));
    }else{
        out=terminatedShape(m,f);
        bool subtract=kind=="cut"||kind=="hole"||val(p,@"subtract");
        if(subtract||val(p,@"merge")){
            out=booleanOp(get(m,a).s,out,subtract?"cut":"union");replace=true;
        }
    }
    need(valid(out),"几何无效，请检查相交、曲率和特征尺寸");
    if(replace){Item old=get(m,a);put(a,out,old.name,old.color);}else put(key,out,title,col);
}
struct Vertex{float x,y,z;Vertex(P p):x(p.X()),y(p.Y()),z(p.Z()){}};
static NSData* stream(const vector<Vertex>&v){return [NSData dataWithBytes:v.data() length:v.size()*sizeof(Vertex)];}
static D tessellate(const Shape&s){
    Bnd_Box bb=boxOf(s);
    BRepMesh_IncrementalMesh mesh(s,.045,false,.24,false);
    vector<Vertex> tri,norm,edge;NSMutableArray*ends=[NSMutableArray array];
    // Reuse the sampled topological edges for picking outlines, including
    // inner loops. Triangle diagonals and periodic seams are not outlines.
    auto es=allEdges(s);
    NSMutableArray *faceEdges=[NSMutableArray array],*edgeEnds=[NSMutableArray arrayWithObject:@0];
    for(TopExp_Explorer ex(s,TopAbs_FACE);ex.More();ex.Next()){
        auto f=TopoDS::Face(ex.Current());TopLoc_Location l;auto t=BRep_Tool::Triangulation(f,l);
        NSMutableArray *ids=[NSMutableArray array];
        for(TopExp_Explorer it(f,TopAbs_EDGE);it.More();it.Next()){
            const auto &e=TopoDS::Edge(it.Current());
            if(!BRep_Tool::IsClosed(e,f) && !BRep_Tool::Degenerated(e))
                [ids addObject:@(es.FindIndex(e))];
        }
        [faceEdges addObject:ids];
        if(!t.IsNull()){
            if(!t->HasNormals())t->ComputeNormals();
            const auto&xf=l.Transformation();bool rev=f.Orientation()==TopAbs_REVERSED;
            for(int j=1;j<=t->NbTriangles();j++){
                int a,b,c;t->Triangle(j).Get(a,b,c);if(rev)swap(b,c);
                for(int k:{a,b,c}){
                    tri.emplace_back(t->Node(k).Transformed(xf));
                    auto n=t->Normal(k).Transformed(xf);if(rev)n.Reverse();
                    norm.emplace_back(P(n.XYZ()));
                }
            }
        }
        [ends addObject:@(tri.size()/3)];
    }
    for(int i=1;i<=es.Extent();i++){
        auto pts=samples(TopoDS::Edge(es(i)));
        for(size_t j=1;j<pts.size();j++){edge.emplace_back(pts[j-1]);edge.emplace_back(pts[j]);}
        [edgeEnds addObject:@(edge.size())];
    }
    return @{@"verts":stream(tri),@"normals":stream(norm),@"lines":stream(edge),@"ends":ends,
             @"faceEdges":faceEdges,@"edgeEnds":edgeEnds,
             @"lo":vec(bb.CornerMin()),@"hi":vec(bb.CornerMax()),@"solids":@(countOf(s,TopAbs_SOLID))};
}
#include "MeshInstances.hpp"
#include "ConvertEntities.hpp"
static D nearestElement(const Shape &s,D q){
    auto f=at(s,TopAbs_FACE,val(q,@"face",-1));
    P cursor=point(q[@"point"]),nearest;
    auto type=[q[@"vertex"] boolValue]?TopAbs_VERTEX:TopAbs_EDGE;
    TopTools_IndexedMapOfShape table;TopExp::MapShapes(s,type,table);
    int index=0;double distance=1.e12;
    auto probe=BRepBuilderAPI_MakeVertex(cursor).Vertex();
    for(TopExp_Explorer it(f,type);it.More();it.Next()){
        if(type==TopAbs_EDGE && BRep_Tool::Degenerated(TopoDS::Edge(it.Current())))continue;
        BRepExtrema_DistShapeShape ext(probe,it.Current());
        if(ext.IsDone() && ext.Value()<distance){
            nearest=ext.PointOnShape2(1);index=table.FindIndex(it.Current());distance=ext.Value();
        }
    }
    need(index>0,"没有匹配的顶点或边");
    return @{@"index":@(index),@"point":vec(nearest),@"distance":@(distance)};
}
static Shape measuredShape(const Shape &s,int face,int edge,int vertex){
    if(edge>0)return edgeOf(s,edge);
    if(vertex>0){
        TopTools_IndexedMapOfShape table;TopExp::MapShapes(s,TopAbs_VERTEX,table);
        need(vertex<=table.Extent(),"顶点引用已改变");return table(vertex);
    }
    return face<0?s:at(s,TopAbs_FACE,face);
}
static D details(const Shape&s,int face,P p){
    NSMutableDictionary*d=[NSMutableDictionary dictionary];d[@"volume"]=@(vol(s));d[@"area"]=@(area(s));
    if(face<0)return d;
    auto f=TopoDS::Face(at(s,TopAbs_FACE,face));BRepAdaptor_Surface a(f);
    if(a.GetType()==GeomAbs_Plane){
        gp_Dir n=a.Plane().Axis().Direction();if(f.Orientation()==TopAbs_REVERSED)n.Reverse();
        V guide=abs(n.X())<.93?V(1,0,0):V(0,1,0);
        V v=V(n).Crossed(guide).Normalized();V u=v.Crossed(V(n));
        GProp_GProps cg;BRepGProp::SurfaceProperties(f,cg);P q=cg.CentreOfMass();
        NSMutableArray *ax=[vec(q) mutableCopy];[ax addObjectsFromArray:dir(u)];[ax addObjectsFromArray:dir(v)];
        d[@"basis"]=ax;d[@"type"]=@"平面";
    }else if(a.GetType()==GeomAbs_Cylinder){
        d[@"diameter"]=@(a.Cylinder().Radius()*2);d[@"type"]=@"圆柱面";
    }else if(a.GetType()==GeomAbs_Sphere){
        d[@"diameter"]=@(a.Sphere().Radius()*2);d[@"type"]=@"球面";
    }else d[@"type"]=@"曲面";
    d[@"faceArea"]=@(area(f));
    auto es=allEdges(s);double best=1e100;int pick=0;
    for(TopExp_Explorer e(f,TopAbs_EDGE);e.More();e.Next()){
        if(BRep_Tool::Degenerated(TopoDS::Edge(e.Current())))continue;
        BRepExtrema_DistShapeShape b(BRepBuilderAPI_MakeVertex(p).Vertex(),e.Current());
        if(b.IsDone()&&b.Value()<best){pick=es.FindIndex(e.Current());best=b.Value();}
    }
    if(pick){
        d[@"edge"]=@(pick);auto e=TopoDS::Edge(es(pick));GProp_GProps g;BRepGProp::LinearProperties(e,g);d[@"length"]=@(g.Mass());
        vector<Vertex>edge;auto pts=samples(e);
        for(size_t i=1;i<pts.size();i++){edge.emplace_back(pts[i-1]);edge.emplace_back(pts[i]);}
        d[@"edgeData"]=stream(edge);
    }
    return d;
}

// Keep projected circles and trimmed arcs analytic for drawing and DXF export.
#include "ReferencePick.hpp"
static NSArray* projections(const Shape&s){
    NSMutableArray *views=[NSMutableArray array];
    for(int i=0;i<3;i++){
        Handle(HLRBRep_Algo) algo=new HLRBRep_Algo();
        algo->Add(s);
        gp_Ax2 ax(P(0,0,0),i==0?gp::DZ():i==1?gp_Dir(0,-1,0):gp::DX(),i==2?gp::DY():gp::DX());
        algo->Projector(HLRAlgo_Projector(ax));algo->Update();algo->Hide();HLRBRep_HLRToShape hl(algo);
        NSMutableArray *paths=[NSMutableArray array];int pass=0;
        for(auto q:{hl.VCompound(),hl.OutLineVCompound(),hl.HCompound(),hl.OutLineHCompound()}){
            if(!q.IsNull()){
                BRepLib::BuildCurves3d(q);
                for(TopExp_Explorer j(q,TopAbs_EDGE);j.More();j.Next()){
                    auto e=TopoDS::Edge(j.Current());if(BRep_Tool::Degenerated(e))continue;
                    BRepAdaptor_Curve curve(e);
                    NSMutableArray*pts=[NSMutableArray arrayWithObject:@(pass>1?1:0)];
                    if(curve.GetType()==GeomAbs_Circle){
                        const auto c=curve.Circle();
                        const auto center=c.Location();
                        [pts addObjectsFromArray:@[@(center.X()),@(center.Y()),@(c.Radius())]];
                        double first=curve.FirstParameter(),last=curve.LastParameter();
                        if(last-first<2*M_PI-1.e-9){
                            // DXF uses counterclockwise angles from +X, independent of the curve frame.
                            if(c.Axis().Direction().Z()<0)std::swap(first,last);
                            for(double t:{first,last}){
                                const auto p=curve.Value(t);
                                double degrees=atan2(p.Y()-center.Y(),p.X()-center.X())*180/M_PI;
                                [pts addObject:@(degrees<0 ? degrees+360 : degrees)];
                            }
                        }
                    }else for(auto a:samples(e)){[pts addObject:@(a.X())];[pts addObject:@(a.Y())];}
                    if(pts.count>=4)[paths addObject:pts];
                }
            }
            pass++;
        }
        [views addObject:paths];
    }
    return views;
}
static Shape united(const Model&m,NSArray *keys){
    vector<Shape> group;for(NSString*k in keys)group.push_back(get(m,str(k)).s);need(!group.empty(),"没有可导出的可见几何");
    return group.size()==1?group[0]:compound(group);
}
#include "Exchange.hpp"
static D writeOut(const Model&m,D args){
    NSString *file=args[@"file"],*type=args[@"format"];NSArray *keys=args[@"keys"];Shape body=united(m,keys);
    if([type isEqual:@"drawing"]){
        need(countOf(body,TopAbs_FACE)<3500,"工程图请先选择单件或少量实体");
        return @{@"views":projections(body)};
    }
    if([type isEqual:@"native"])return exchangeParts(m,args);
    if([type isEqual:@"stl"]){
        BRepMesh_IncrementalMesh mesh(body,.035,false,.17,false);StlAPI_Writer w;w.ASCIIMode()=false;need(w.Write(body,file.fileSystemRepresentation),"STL 导出失败");
    }else if([type isEqual:@"brep"]){
        need(BRepTools::Write(body,file.fileSystemRepresentation),"BREP 导出失败");
    }else if([type isEqual:@"iges"]){
        IGESControl_Writer w("MM",0);w.AddShape(body);need(w.Write(file.fileSystemRepresentation),"IGES 导出失败");
    }else {
        int count=exportChecked(m,keys,args[@"name"],file,[type isEqual:@"assembly"]);
        return @{@"ok":@YES,@"verified":@(count)};
    }
    return @{@"ok":@YES};
}
// D2Q9 isothermal BGK, lattice units. Periodic outer sides, Zou-He velocity inlet,
// copied downstream populations at outlet, link bounce-back at stationary solids.
static D flow(const Shape&body,D args){
    int nx=276,ny=132,N=nx*ny,loops=clamp(int(val(args,@"steps",1000)),100,6000);
    double re=val(args,@"re",30);need(re>=2&&re<=100,"雷诺数范围 2 至 100");
    auto bb=boxOf(body);auto a=bb.CornerMin(),b=bb.CornerMax();
    int plane=int(val(args,@"plane",0));int ix=plane==2?1:0,iy=plane==0?1:2,iz=3-ix-iy;
    double size=max(b.Coord(ix+1)-a.Coord(ix+1),b.Coord(iy+1)-a.Coord(iy+1));need(size>1e-5,"截面太小");
    double mid[3];for(int k=0;k<3;k++)mid[k]=.5*(a.Coord(k+1)+b.Coord(k+1));
    mid[iz]+=(val(args,@"fraction",.5)-.5)*(b.Coord(iz+1)-a.Coord(iz+1));
    double dx=size/34.;vector<uint8_t> is(N,0);int occupied=0;
    need(countOf(body,TopAbs_SOLID)>0&&countOf(body,TopAbs_FACE)<1800,"截面分析请选取单个封闭实体");
    BRepClass3d_SolidClassifier cls(body);
    for(int y=ny/2-18;y<=ny/2+18;y++)for(int x=55;x<=91;x++){
        double xyz[3]={mid[0],mid[1],mid[2]};
        xyz[ix]+=(x-73+.5)*dx;xyz[iy]+=(y-ny/2+.5)*dx;
        cls.Perform(P(xyz[0],xyz[1],xyz[2]),1e-7);
        if(cls.State()==TopAbs_IN||cls.State()==TopAbs_ON){is[x+y*nx]=1;occupied++;}
    }
    need(occupied>4,"该平面未穿过有效实体，请改截面或位置");
    const int qx[]={0,1,0,-1,0,1,-1,-1,1},qy[]={0,0,1,0,-1,1,1,-1,-1},opp[]={0,3,4,1,2,7,8,5,6};
    const float w[]={4.f/9,1.f/9,1.f/9,1.f/9,1.f/9,1.f/36,1.f/36,1.f/36,1.f/36};
    const float u0=.045,omega=1./(.5+3*u0*34./re);vector<float> f(N*9),g(N*9),speed(N);
    vector<int> next(N*9);
    for(int i=0;i<N;i++)for(int k=0;k<9;k++){
        int x=i%nx+qx[k],y=(i/nx+qy[k]+ny)%ny;int j=(x+nx)%nx+y*nx;
        next[9*i+k]=is[j]?9*i+opp[k]:9*j+k;
        float dot=qx[k]*u0;f[i*9+k]=w[k]*(1+3*dot+4.5*dot*dot-1.5*u0*u0);
    }
    double change=0,peak=0;
    for(int it=0;it<loops;it++){
        double diff=0,norm=0;peak=0;
        for(int i=0;i<N;i++){
            if(is[i]){speed[i]=-1;continue;}
            auto z=&f[i*9];float rho=z[0]+z[1]+z[2]+z[3]+z[4]+z[5]+z[6]+z[7]+z[8];
            float u=(z[1]-z[3]+z[5]-z[6]-z[7]+z[8])/rho,v=(z[2]-z[4]+z[5]+z[6]-z[7]-z[8])/rho;
            float vv=u*u+v*v;
            if(!(rho>.6f&&rho<1.4f&&vv<.25f))throw runtime_error("流场发散，请降低 Re 或调整截面");
            if(it%50==0||it==loops-1){
                float cur=sqrtf(vv)/u0;diff+=abs(cur-speed[i]);norm+=cur;speed[i]=cur;peak=max(peak,double(cur));
            }
            for(int k=0;k<9;k++){
                float dot=qx[k]*u+qy[k]*v,eq=rho*w[k]*(1+3*dot+4.5f*dot*dot-1.5f*vv);
                g[next[i*9+k]]=z[k]+omega*(eq-z[k]);
            }
        }
        for(int y=0;y<ny;y++){
            float* r=&g[y*nx*9];float rho=(r[0]+r[2]+r[4]+2*(r[3]+r[6]+r[7]))/(1-u0);
            r[1]=r[3]+rho*u0*2/3;r[5]=r[7]+.5f*(r[4]-r[2])+rho*u0/6;r[8]=r[6]+.5f*(r[2]-r[4])+rho*u0/6;
            float* e=&g[(nx-1+y*nx)*9];for(int k:{3,6,7})e[k]=e[k-9];
        }
        if(norm>0)change=diff/norm;
        swap(f,g);
    }
    vector<unsigned char> pix(N*4);
    int stops[][3]={{25,38,76},{29,76,158},{11,156,175},{95,197,157},{247,211,111},{237,103,64}};
    for(int i=0;i<N;i++){
        auto c=&pix[((ny-1-i/nx)*nx+i%nx)*4];double a=clamp(2.65*speed[i],0.,4.999);int k=int(a);
        for(int j=0;j<3;j++)c[j]=is[i]?247:stops[k][j]+(a-k)*(stops[k+1][j]-stops[k][j]);c[3]=255;
    }
    return @{@"pixels":[NSData dataWithBytes:pix.data() length:pix.size()],@"speed":[NSData dataWithBytes:speed.data() length:speed.size()*4],@"width":@(nx),@"height":@(ny),@"peak":@(peak),@"delta":@(change),@"cell":@(dx),@"occupied":@(occupied)};
}
#include "PhysicalProperties.hpp"
#include "ShapeLinks.hpp"
#include "SketchSupport.hpp"
#include "NativeReplay.hpp"
#include "Constraints.hpp"
#include "VolumeFlow.hpp"
// A derived sketch needs the body immediately before the sketch, not the
// final body with downstream cuts. Cache the prefix privately until the next
// stage or full build. Only exact input matches can reuse these transient steps.
struct BoundaryStage {
    vector<string> input;
    vector<D> resolved;
    vector<Model> steps;
};
@implementation AxisKernel {
    BoundaryStage _stage;
    NSArray *_records;
    Model _current;
    std::atomic_bool _stopFlow;
    vector<string> _keys;
    vector<Model> _steps;
    map<string,pair<Shape,NSDictionary*>> _mesh;
}
- (void)cancelFlow {_stopFlow.store(true);}
- (NSDictionary<NSString*,id>*)request:(NSDictionary<NSString*,id>*)args {
    @autoreleasepool {
        try{
            NSString* action=args[@"action"];
            if([action isEqual:@"verifyNativeHistory"])return nativeReplay::verify(args);
            if([action isEqual:@"trimCurve"])return trimcurve::query(args);
            if([action isEqual:@"sketch"])return solve::sketch(args);
            if([action isEqual:@"referencePick"]){
                const int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"当前特征之前没有可用的参考。");
                auto id=str(args[@"id"]);
                if([args[@"featureEdge"] boolValue])
                    return @{@"edge":@(linkedShape::priorEdge(get(_current,id).s,get(_steps[before-1],id).s,int(val(args,@"edge",0))))};
                if([args[@"featureFace"] boolValue])
                    return @{@"face":@(linkedShape::priorFace(get(_current,id).s,get(_steps[before-1],id).s,int(val(args,@"face",-1))))};
                return referencePick(get(_current,id).s,get(_steps[before-1],id).s,args);
            }
            if([action isEqual:@"endPreview"]){
                D f=args[@"feature"];
                const int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"请先选择上游终止参考。");
                auto result=terminatedShape(_steps[before-1],f);
                need(valid(result),"请检查终止条件。");
                return @{@"mesh":tessellate(result)};
            }
            if([action isEqual:@"pickEdgeBefore"] || [action isEqual:@"edgeSource"]){
                int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"特征之前没有可用实体。");
                auto shape=get(_steps[before-1],str(args[@"id"])).s;
                if([action isEqual:@"pickEdgeBefore"])return nearestElement(shape,args);
                NSMutableDictionary *mesh=[tessellate(shape) mutableCopy];
                mesh[@"edgeSource"]=@YES;
                auto es=allEdges(shape);
                vector<Vertex> lines;
                NSArray *selected=args[@"indices"];
                need(selected.count<=256,"选择数量过多。");
                for(NSNumber *n in selected){
                    int index=n.intValue;
                    if(index<1 || index>es.Extent())continue;
                    auto pts=samples(TopoDS::Edge(es(index)));
                    for(size_t j=1;j<pts.size();++j){lines.emplace_back(pts[j-1]);lines.emplace_back(pts[j]);}
                }
                mesh[@"selectedEdges"]=stream(lines);
                return @{@"mesh":mesh};
            }
            if([action isEqual:@"arrayPreview"]){
                const int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"阵列之前没有可用实体。");
                Model trial=_steps[before-1];
                D f=linkedShape::bind(trial,args[@"feature"]);
                NSMutableArray *markers=[NSMutableArray array];
                try{
                    auto changed=featureArray::apply(trial,f,_steps,_records,before,markers);
                    auto out=compound(changed);
                    NSMutableDictionary *mesh=[tessellate(out) mutableCopy];
                    mesh[@"instanceMarkers"]=markers;
                    if(![f[@"arraySpec"][@"type"] isEqual:@"bodies"]){
                        auto base=get(_steps[before-1],str(f[@"target"])).s;
                        mesh[@"newFaces"]=mirrorFeature::previewFaces(base,out);
                    }
                    return @{@"mesh":mesh};
                }catch(const exception &e){
                    // Keep selectable stations even if a tool misses the
                    // body, so the user can skip that station in the view.
                    return @{@"mesh":@{@"instanceMarkers":markers},@"error":ns(e.what())};
                }
            }
            if([action isEqual:@"mirrorPreview"]){
                const int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"镜向之前没有可用实体。");
                Model trial=_steps[before-1];
                D f=linkedShape::bind(trial,args[@"feature"]);
                auto changed=mirrorFeature::apply(trial,f,_steps,_records,before);
                Shape preview=compound(changed);
                NSMutableDictionary *mesh=[tessellate(preview) mutableCopy];
                if(![f[@"mirrorSpec"][@"type"] isEqual:@"bodies"]){
                    auto base=get(_steps[before-1],str(f[@"target"])).s;
                    mesh[@"newFaces"]=mirrorFeature::previewFaces(base,preview);
                }
                return @{@"mesh":mesh,@"count":@(changed.size())};
            }
            if([action isEqual:@"surfacePreview"]){
                const int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"请选择已有草图、曲面或实体。");
                Model trial=_steps[before-1];
                D f=linkedShape::bind(trial,args[@"feature"]);
                auto surface=surfaceOps::apply(trial,f);
                NSMutableDictionary *mesh=[tessellate(surface) mutableCopy];
                auto kind=str(f[@"kind"]);
                if(kind=="heal" || kind=="thickCut"){
                    auto previous=get(_steps[before-1],str(f[kind=="heal"?@"target":@"other"])).s;
                    mesh[@"newFaces"]=mirrorFeature::previewFaces(previous,surface);
                }
                return @{@"mesh":mesh,@"free":@(surfaceOps::freeEdges(surface).size()),
                         @"faces":@(countOf(surface,TopAbs_FACE)),@"area":@(area(surface)),
                         @"volume":@(countOf(surface,TopAbs_SOLID)?vol(surface):0)};
            }
            if([action isEqual:@"holePreview"]){
                D input=args[@"feature"];
                const int before=int(val(args,@"before"));
                need([input[@"kind"] isEqual:@"hole"] && before>0 && before<=int(_steps.size()),"请先选择要钻孔的实体。");
                const auto &prior=_steps[before-1];
                auto base=get(prior,str(input[@"target"])).s;
                D f=sketchSupport::mount(linkedShape::bind(prior,input),input);
                Shape result=patternCut(base,machining::holes(f,base));
                need(valid(result),"异型孔预览失败，请检查尺寸和孔位。");
                NSMutableDictionary *mesh=[tessellate(result) mutableCopy];
                mesh[@"newFaces"]=mirrorFeature::previewFaces(base,result);
                return @{@"mesh":mesh,@"volume":@(vol(result))};
            }
            if([action isEqual:@"shellPreview"]){
                D f=args[@"feature"];
                const int before=int(val(args,@"before"));
                need([f[@"kind"] isEqual:@"shell"] && before>0 && before<=int(_steps.size()),"请选择抽壳的实体。");
                const auto &shape=get(_steps[before-1],str(f[@"target"])).s;
                auto result=adjust(shape,@"shell",f);
                need(valid(result),"抽壳预览失败，请检查壁厚。");
                return @{@"mesh":tessellate(result),@"volume":@(vol(result))};
            }
            if([action isEqual:@"edgePreview"]){
                D f=args[@"feature"];
                need([f[@"kind"] isEqual:@"fillet"] || [f[@"kind"] isEqual:@"chamfer"],"请选择圆角或倒角。");
                int before=int(val(args,@"before"));
                need(before>0 && before<=int(_steps.size()),"请选择要加工的实体边线。");
                auto shape=get(_steps[before-1],str(f[@"target"])).s;
                NSMutableArray *markers=[NSMutableArray array];
                NSMutableArray *created=[NSMutableArray array];
                auto result=adjust(shape,f[@"kind"],f,markers,created);
                need(valid(result),"边线加工失败，请检查尺寸或控制点。");
                NSMutableDictionary *mesh=[tessellate(result) mutableCopy];
                mesh[@"blendMarkers"]=markers;
                mesh[@"newFaces"]=created;
                if(val(f[@"p"],@"variable"))mesh[@"blendPath"]=blendPath(shape,f,markers);
                return @{@"mesh":mesh};
            }
            if([action isEqual:@"draftPreview"] || [action isEqual:@"directPreview"]){
                D f=args[@"feature"];
                int before=[args[@"before"] intValue];
                const Model *model=&_current;
                if(before>0 && before<=int(_steps.size()))model=&_steps[before-1];
                auto shape=get(*model,str(f[@"target"])).s;
                if([action isEqual:@"directPreview"])return @{@"mesh":tessellate(direct::change(shape,f))};
                return @{@"mesh":tessellate(machining::draft(shape,f))};
            }
            // Tessellate the tool alone. Never touch the committed shape or rebuild cache.
            if([action isEqual:@"sketchRegions"]){
                D f=args[@"feature"];
                NSMutableArray *regions=[NSMutableArray array];
                makeShape(f[@"kind"],f,Shape(),nullptr,regions);
                return @{@"regions":regions};
            }
            if([action isEqual:@"preview"]){
                D f=args[@"feature"];
                Shape shape=f[@"seed"] ? Shape(compound(patternTools(f))) : makeShape(f[@"kind"],f);
                need(valid(shape),"请检查预览尺寸");
                return @{@"mesh":tessellate(shape)};
            }
            bool derive=[action isEqual:@"deriveBoundary"];
            if(derive || [action isEqual:@"build"]){
                BoundaryStage prior,partial;
                swap(prior,_stage);
                bool staged=true;
                NSArray*fs=args[@"features"];
                NSMutableArray *resolved=[NSMutableArray arrayWithCapacity:fs.count];
                vector<string> k;vector<Model> steps;size_t i=0;
                bool same=true,capture=[args[@"trackSelections"] boolValue];
                NSMutableDictionary *links=[NSMutableDictionary dictionary];
                NSMutableDictionary *frames=[NSMutableDictionary dictionary];
                auto serialized=[&](D feature){
                    NSData *js=[NSJSONSerialization dataWithJSONObject:feature options:NSJSONWritingSortedKeys error:nullptr];
                    need(js!=nil,"特征参数无效");
                    return string(capture ? "L":"U")+string((const char*)js.bytes,js.length);
                };
                for(D submitted in fs){
                    D f=sketchSupport::follow(submitted,frames);
                    auto code=serialized(f);
                    staged=staged && i<prior.input.size() && prior.input[i]==code;
                    same=same&&i<_keys.size()&&_keys[i]==code;
                    if(derive)partial.input.push_back(code);
                    if(same)steps.push_back(_steps[i]);
                    else if(staged){
                        f=prior.resolved[i];
                        steps.push_back(std::move(prior.steps[i]));
                        code=serialized(f);
                    }else{
                        Model m=i?steps.back():Model{};
                        if(capture || f[@"shapeLinks"] || f[@"supportID"]){
                            try{f=sketchSupport::mount(linkedShape::bind(m,f),f);}
                            catch(const runtime_error &error){
                                throw runtime_error(str(submitted[@"name"])+" · "+error.what());
                            }
                            if(f!=submitted)code=serialized(f);
                        }
                        if(f[@"arraySpec"])featureArray::apply(m,f,steps,resolved,i);
                        else if(f[@"mirrorSpec"])mirrorFeature::apply(m,f,steps,resolved,i);
                        else if(![f[@"kind"] isEqual:@"mate"])build(m,f);
                        steps.push_back(std::move(m));
                    }
                    if(derive)partial.resolved.push_back(f);
                    [resolved addObject:f];
                    sketchSupport::remember(f,frames);
                    if(f[@"shapeLinks"] && f[@"id"])links[f[@"id"]]=f[@"shapeLinks"];
                    k.push_back(std::move(code));i++;
                }
                if(derive){
                    D sketch=args[@"boundary"];
                    need(i && [sketch[@"kind"] isEqual:@"sketch"] && sketch[@"supportID"] &&
                         ![sketch[@"skip"] boolValue],"转换实体引用的支撑面已丢失。");
                    const Model &prefix=steps.back();
                    D mounted=sketchSupport::mount(linkedShape::bind(prefix,sketch),sketch);
                    D curves=convertEntities::boundary(get(prefix,str(mounted[@"supportID"])).s,
                        @{@"basis":mounted[@"basis"],@"face":mounted[@"p"][@"supportFace"],
                          @"inner":@([args[@"inner"] boolValue])});
                    partial.steps.swap(steps);
                    swap(_stage,partial);
                    return @{@"loops":curves[@"loops"],@"basis":mounted[@"basis"],@"links":mounted[@"shapeLinks"]};
                }
                NSMutableArray* bodies=[NSMutableArray array];
                map<string,pair<Shape,NSDictionary*>> next;
                Model adjusted=i?steps.back():Model{};
                D report=solve::assembly(adjusted,fs,args[@"fixed"]);
                NSMutableDictionary *placements=[NSMutableDictionary dictionary];
                bool importedAssembly=false;
                MeshInstances instances;
                if(i)for(auto &[id,entry]:adjusted){
                    importedAssembly|=entry.assembly;
                    // Rigid moves use TopLoc_Location, relative to the un-mated model.
                    const auto& base=steps.back().at(id).s;
                    if(!entry.s.Location().IsEqual(base.Location())){
                        gp_Trsf delta=entry.s.Location().Transformation()*base.Location().Transformation().Inverted();
                        NSMutableArray *values=[NSMutableArray array];
                        for(int row=1;row<=3;row++)for(int col=1;col<=4;col++)[values addObject:@(delta.Value(row,col))];
                        placements[ns(id)]=values;
                    }
                    auto old=_mesh.find(id);
                    D surf=(old!=_mesh.end()&&old->second.first.IsEqual(entry.s))?old->second.second:instances.find(entry.s);
                    if(!surf)surf=tessellate(entry.s);
                    instances.remember(entry.s,surf);
                    next[id]={entry.s,surf};
                    [bodies addObject:@{@"key":ns(id),@"name":ns(entry.name),@"color":ns(entry.color),@"mesh":surf}];
                }
                _records=resolved;
                _steps.swap(steps);_keys.swap(k);_mesh.swap(next);_current.swap(adjusted);
                return @{@"shapeLinks":links,@"resolvedBases":frames,@"bodies":bodies,@"mates":report,@"placements":placements,@"importedAssembly":@(importedAssembly)};
            }
            need(!_steps.empty(),"请先创建或打开模型");auto &m=_current;
            if([action isEqual:@"operationSections"])return operationSections(_keys);
            if([action isEqual:@"export"])return writeOut(m,args);
            if([action isEqual:@"clip"]){
                int axis=val(args,@"axis",1);
                need(axis>=0 && axis<3,"请选择有效的剖切方向");
                double offset=val(args,@"offset");
                bool flip=[args[@"flip"] boolValue];
                NSMutableArray *sections=[NSMutableArray array];
                for(NSString *key in args[@"keys"]){
                    Item object=get(m,str(key));
                    auto box=boxOf(object.s);
                    P minPt=box.CornerMin(),maxPt=box.CornerMax();
                    if(flip ? maxPt.Coord(axis+1)<=offset:minPt.Coord(axis+1)>=offset)continue;
                    Shape shape=object.s;
                    if(flip ? minPt.Coord(axis+1)<offset:maxPt.Coord(axis+1)>offset){
                        double margin=max(1.,minPt.Distance(maxPt)*.02);
                        minPt.Translate(V(-margin,-margin,-margin));maxPt.Translate(V(margin,margin,margin));
                        if(flip)minPt.SetCoord(axis+1,offset);else maxPt.SetCoord(axis+1,offset);
                        Shape half=BRepPrimAPI_MakeBox(minPt,maxPt).Shape();
                        TopTools_ListOfShape items,tools;items.Append(shape);tools.Append(half);
                        BRepAlgoAPI_Common clip;clip.SetNonDestructive(true);
                        clip.SetArguments(items);clip.SetTools(tools);clip.Build();
                        need(clip.IsDone(),"截面计算失败，请微调剖切位置。");
                        shape=clip.Shape();
                        if(shape.IsNull() || countOf(shape,TopAbs_FACE)==0)continue;
                    }
                    [sections addObject:@{@"key":key,@"name":ns(object.name),@"color":ns(object.color),@"mesh":tessellate(shape)}];
                }
                return @{@"sections":sections};
            }
            if([action isEqual:@"mass"])return physical::properties(m,args);
            if([action isEqual:@"faceSection"])return physical::section(m,args);
            auto a=get(m,str(args[@"id"])).s;
            if([action isEqual:@"nearest"])return nearestElement(a,args);
            if([action isEqual:@"convert"])return convertEntities::boundary(a,args);
            if([action isEqual:@"info"])return details(a,val(args,@"face",-1),point(args[@"point"]));
            if([action isEqual:@"flow3"]){_stopFlow.store(false);return volumeFlow(a,args,_stopFlow);}
            if([action isEqual:@"flow"])return flow(a,args);
            auto b=get(m,str(args[@"other"])).s;
            if([action isEqual:@"measure"]){
                int x=val(args,@"face",-1),y=val(args,@"ref",-1);
                a=measuredShape(a,x,val(args,@"edge"),val(args,@"vertex"));
                b=measuredShape(b,y,val(args,@"refEdge"),val(args,@"refVertex"));
                BRepExtrema_DistShapeShape dist(a,b);need(dist.IsDone(),"不能确定最小距离");
                NSMutableDictionary *info=[@{@"distance":@(dist.Value()),@"a":vec(dist.PointOnShape1(1)),@"b":vec(dist.PointOnShape2(1))} mutableCopy];
                if(a.ShapeType()==TopAbs_FACE && b.ShapeType()==TopAbs_FACE){
                    BRepAdaptor_Surface f(TopoDS::Face(a)),g(TopoDS::Face(b));
                    if(f.GetType()==GeomAbs_Cylinder&&g.GetType()==GeomAbs_Cylinder)
                        info[@"axisDistance"]=@(gp_Lin(f.Cylinder().Axis()).Distance(gp_Lin(g.Cylinder().Axis())));
                    if(f.GetType()==GeomAbs_Plane&&g.GetType()==GeomAbs_Plane){
                        double angle=f.Plane().Axis().Direction().Angle(g.Plane().Axis().Direction())*180/M_PI;
                        info[@"angle"]=@(min(angle,180-angle));
                    }
                }
                return info;
            }
            if([action isEqual:@"collision"]){
                need(countOf(a,TopAbs_SOLID)&&countOf(b,TopAbs_SOLID),"请选择两个实体");
                BRepAlgoAPI_Common overlap(a,b);need(overlap.IsDone(),"干涉计算失败");
                return @{@"volume":@(vol(overlap.Shape()))};
            }
            throw runtime_error("未知指令");
        }catch(const Standard_Failure&e){return @{@"error":ns(e.GetMessageString()?e.GetMessageString():"OCCT error")};}
        catch(const exception&e){return @{@"error":ns(e.what())};}catch(...){return @{@"error":@"内核未完成操作"};}
    }
}
@end
