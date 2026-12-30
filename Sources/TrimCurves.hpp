// Only the source geometry and the normalized parameter interval are saved.
// Rebuild the exact same periodic curve for selection, intersections and OCCT.
#include <GeomAPI.hxx>
#include <GeomAPI_ProjectPointOnCurve.hxx>
#include <Geom2dAPI_InterCurveCurve.hxx>
#include <Geom_Ellipse.hxx>
#include <Geom_BezierCurve.hxx>
#include <TColgp_Array1OfPnt.hxx>
#include <Geom_Circle.hxx>
#include <Geom_Line.hxx>
#include <TColStd_Array1OfReal.hxx>
#include <TColStd_Array1OfInteger.hxx>
#include <GC_MakeSegment.hxx>

namespace trimcurve {
static Handle(Geom_Curve) source(const Plane &plane,NSArray *a){
    need(a.count>=7 && a.count<=8195,"无效的剪裁曲线");
    for(NSNumber *v in a)need(isfinite(v.doubleValue)&&abs(v.doubleValue)<1e7,"曲线坐标无效");
    if([a[0] intValue]==10){
        need(a.count==10,"缺少椭圆方向和轴长。");
        const double x=[a[5] doubleValue],y=[a[6] doubleValue],major=[a[7] doubleValue],
                     minor=[a[8] doubleValue],sense=[a[9] doubleValue];
        need(abs(hypot(x,y)-1)<1.e-7 && major>=minor && minor>1.e-7 && abs(sense)==1,"椭圆参数无效。");
        P center=plane.pt([a[3] doubleValue],[a[4] doubleValue]);
        return new Geom_Ellipse(gp_Ax2(center,plane.n*sense,plane.u*x+plane.v*y),major,minor);
    }
    if([a[0] intValue]==11){
        auto integer=[&](int i){
            double v=[a[i] doubleValue];
            need(v>0 && v<8192 && v==floor(v),"样条控制点或节点数量无效。");
            return int(v);
        };
        const int degree=integer(3),n=integer(4),k=integer(5);
        need(degree<=Geom_BSplineCurve::MaxDegree() && n>degree && k>=2 &&
             6+3*n+2*k==a.count,"样条数据长度无效。");
        TColgp_Array1OfPnt poles(1,n);
        TColStd_Array1OfReal weights(1,n),knots(1,k);
        TColStd_Array1OfInteger mults(1,k);
        int offset=6;
        for(int i=1;i<=n;i++,offset+=3){
            poles.SetValue(i,plane.pt([a[offset] doubleValue],[a[offset+1] doubleValue]));
            double w=[a[offset+2] doubleValue];
            need(w>1.e-14,"样条权重无效。");
            weights.SetValue(i,w);
        }
        int sum=0;
        for(int i=1;i<=k;i++,offset+=2){
            double t=[a[offset] doubleValue];
            const int m=integer(offset+1);
            need((i==1 || t>knots(i-1)) && m<=degree+int(i==1||i==k),"样条节点顺序或重数无效。");
            knots.SetValue(i,t);mults.SetValue(i,m);sum+=m;
        }
        need(sum==n+degree+1 && knots(1)==0 && knots(k)==1,"样条节点总数或区间无效。");
        return new Geom_BSplineCurve(poles,weights,knots,mults,degree,false);
    }
    if([a[0] intValue]==9){
        need(a.count==9 || a.count==11,"文字曲线控制点不完整");
        TColgp_Array1OfPnt poles(1,int((a.count-3)/2));
        for(int i=1;i<=poles.Upper();i++)poles.SetValue(i,plane.pt([a[1+2*i] doubleValue],[a[2+2*i] doubleValue]));
        return new Geom_BezierCurve(poles);
    }
    if([a[0] intValue]==2){
        need(a.count==7,"椭圆参数缺失");
        double x=[a[5] doubleValue],y=[a[6] doubleValue];
        need(x>1e-6 && y>1e-6,"椭圆半轴太小");
        const P center=plane.pt([a[3] doubleValue],[a[4] doubleValue]);
        return new Geom_Ellipse(gp_Ax2(center,plane.n,x>=y?plane.u:plane.v),max(x,y),min(x,y));
    }
    need([a[0] intValue]==4 && a.count>=9 && a.count%2,"样条控制点无效");
    const int n=int((a.count-3)/2);
    Handle(TColgp_HArray1OfPnt) points=new TColgp_HArray1OfPnt(1,n);
    for(int i=0;i<n;i++)points->SetValue(i+1,plane.pt([a[3+2*i] doubleValue],[a[4+2*i] doubleValue]));
    GeomAPI_Interpolate interpolation(points,true,1.e-7);
    interpolation.Perform();need(interpolation.IsDone(),"样条插值失败");
    return interpolation.Curve();
}
static double parameter(const Handle(Geom_Curve)&curve,double t){
    return curve->FirstParameter()+(curve->LastParameter()-curve->FirstParameter())*t;
}
static TopoDS_Edge edge(const Plane &plane,NSArray *data){
    auto c=source(plane,data);
    double lo=[data[1] doubleValue],hi=[data[2] doubleValue];
    const bool reverse=lo>hi;
    if(reverse)swap(lo,hi);
    need(hi-lo>1e-10 && hi-lo<1+1e-8,"剪裁区间无效");
    BRepBuilderAPI_MakeEdge edge(c,parameter(c,lo),parameter(c,hi));
    need(edge.IsDone(),"无法构造裁剪后的曲线");
    TopoDS_Edge result=edge.Edge();
    if(reverse)result.Reverse();
    return result;
}
static Handle(Geom_Curve) geometry(const Plane&plane,NSArray *a){
    if(a.count>=7)return source(plane,a);
    need(a.count==3||a.count==4||a.count==6,"相交曲线参数不完整");
    auto pt=[&](int i){return plane.pt([a[i] doubleValue],[a[i+1] doubleValue]);};
    if(a.count==3)return new Geom_Circle(gp_Ax2(pt(0),plane.n),[a[2] doubleValue]);
    if(a.count==4)return GC_MakeSegment(pt(0),pt(2)).Value();
    return GC_MakeArcOfCircle(pt(0),pt(2),pt(4)).Value();
}
static D query(D args){
    Plane plane(@{@"p":@{}});
    NSArray *data=args[@"source"];
    auto c=source(plane,data);
    const double start=[data[1] doubleValue],end=[data[2] doubleValue];
    if(NSArray *other=args[@"other"]){
        gp_Pln xy(gp::XOY());
        Geom2dAPI_InterCurveCurve hits(GeomAPI::To2d(c,xy),GeomAPI::To2d(geometry(plane,other),xy),1e-9);
        NSMutableArray *out=[NSMutableArray array];
        for(int i=1;i<=hits.NbPoints();i++){
            auto p=hits.Point(i);
            [out addObject:@[@(p.X()),@(p.Y())]];
        }
        return @{@"hits":out};
    }
    if(NSArray *pick=args[@"pick"]){
        need(pick.count==2,"需要拾取位置");
        GeomAPI_ProjectPointOnCurve projection(plane.pt([pick[0] doubleValue],[pick[1] doubleValue]),c);
        need(projection.NbPoints()>0,"无法定位到曲线");
        return @{@"t":@((projection.LowerDistanceParameter()-c->FirstParameter())/(c->LastParameter()-c->FirstParameter()))};
    }
    if(args[@"t"]){
        auto p=c->Value(parameter(c,val(args,@"t")));
        return @{@"point":@[@(p.X()),@(p.Y())]};
    }
    int count=min(2048,max(128,int(data.count)*8));
    NSMutableArray *out=[NSMutableArray array];
    for(int i=0;i<=count;i++){
        auto p=c->Value(parameter(c,start+(end-start)*double(i)/count));
        [out addObject:@[@(p.X()),@(p.Y())]];
    }
    return @{@"samples":out};
}
}
