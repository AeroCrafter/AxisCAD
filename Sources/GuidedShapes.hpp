// Parametric guide curves and sections. All curves live on the source sketch's
// local frame. Only the path references and dimensions persist in the document.
#pragma once
#include <Geom_CylindricalSurface.hxx>
#include <Geom_ConicalSurface.hxx>
#include <GCE2d_MakeSegment.hxx>
#include <BRepLib.hxx>
#include <BRepOffsetAPI_MakePipeShell.hxx>
#include <BRepTools_WireExplorer.hxx>
#include <BRepBuilderAPI_TransitionMode.hxx>

namespace guides {
struct PitchZone {
    double start, end, z, p0, p1, r0, r1;
    double rise(double t)const{
        double a=t-start;
        return z+a*(p0+(p1-p0)*a/(2*(end-start)));
    }
    double radius(double t)const{
        double u=(t-start)/(end-start);
        // Smooth change of diameter with continuous radial derivative at joins.
        return r0+(r1-r0)*u*u*(3-2*u);
    }
};

static TopoDS_Wire helix(D f) {
    D p=f[@"p"],base=f[@"circle"] ?: f;
    Plane frame(base);
    double radius=pos(base[@"p"],@"d",32)*0.5;
    double start=val(p,@"startAngle")*M_PI/180;
    double sign=val(p,@"clockwise")?-1:1;
    double dir=val(p,@"reverse")?-1:1;
    int mode=val(p,@"helixMode");
    need(mode>=0 && mode<=4,"螺旋线定义方式无效");
    double turns=mode==2?1:pos(p,@"turns",4);
    double pitch=mode==1?1:pos(p,@"pitch",6);
    if(mode==1)pitch=pos(p,@"height",24)/turns;
    if(mode==2)turns=pos(p,@"height",24)/pitch;
    double taper=val(p,@"tapered")?val(p,@"taperAngle"):0;
    vector<PitchZone> zones;
    if(mode==4){
        NSArray *rows=f[@"regions"];
        need(rows.count>=1 && rows.count<=64,"变螺距需要 1 至 64 个区段");
        double t=0,h=0,r=radius,prev=pitch;
        for(NSArray *row in rows){
            need(row.count==3,"变螺距区段数据缺失");
            double end=[row[0] doubleValue],next=[row[1] doubleValue],endR=[row[2] doubleValue]*0.5;
            need(end>=t+.001 && end<=100 && next>=.001 && next<1e5 && endR>=.001 && endR<1e5,"区段圈数须递增，螺距和直径须为正");
            zones.push_back({t,end,h,prev,next,r,endR});
            h=zones.back().rise(end);t=end;r=endR;prev=next;
        }
        turns=t;
    }
    need(turns>=.001 && turns<=100 && radius>.001 && pitch>=.001,"圈数应在 0.001 至 100 之间，直径和螺距须为正");
    double span=sign*2*M_PI*turns;
    if(mode<3) {
        double h=pitch*turns;
        need(abs(taper)<89 && h>1.e-5 && h<=1.e6,"高度或锥度超出有效范围");
        double angle=(val(p,@"taperIn")?-1:1)*taper*M_PI/180.;
        gp_Ax3 axis(frame.o,frame.n,frame.u);
        Handle(Geom_Surface) surface;
        if(abs(angle)<1e-9)surface=new Geom_CylindricalSurface(axis,radius);
        else{
            need(radius+h*tan(angle)>.001,"锥形螺旋线不能穿过轴线");
            surface=new Geom_ConicalSurface(axis,angle*dir,radius);
        }
        // A straight line in the cylinder/cone UV space describes the exact
        // constant-pitch curve, including fractional turns and either direction.
        auto uv=GCE2d_MakeSegment(gp_Pnt2d(start,0),gp_Pnt2d(start+span,dir*h/cos(angle))).Value();
        BRepBuilderAPI_MakeEdge builder(uv,surface);
        need(builder.IsDone(),"无法构造螺旋线");
        TopoDS_Edge e=builder.Edge();
        need(BRepLib::BuildCurve3d(e,1.e-7,GeomAbs_C1,14,2048),"无法生成螺旋线的空间曲线");
        return BRepBuilderAPI_MakeWire(e).Wire();
    }
    if(mode==3)need(radius+dir*pitch*turns>.001,"反向涡状线末端半径须大于零");
    // Interpolate in angle, preserving every station and both analytical tangents.
    vector<P> points;
    vector<double> stations;
    auto sample=[&](double t,double r,double z){
        double a=start+sign*2*M_PI*t;
        points.push_back(frame.pt(r*cos(a),r*sin(a),z));
        stations.push_back(t);
    };
    if(mode==3){
        int n=max(12,int(ceil(turns*64)));
        for(int i=0;i<=n;++i){
            double t=turns*i/n;sample(t,radius+dir*pitch*t,0);
        }
    }else{
        for(auto &zone:zones){
            int n=max(12,int(ceil((zone.end-zone.start)*64)));
            for(int i=points.empty()?0:1;i<=n;++i){
                double t=zone.start+(zone.end-zone.start)*i/n;
                sample(t,zone.radius(t),dir*zone.rise(t));
            }
        }
    }
    int n=int(points.size());
    Handle(TColgp_HArray1OfPnt) xyz=new TColgp_HArray1OfPnt(1,n);
    Handle(TColStd_HArray1OfReal) ts=new TColStd_HArray1OfReal(1,n);
    for(int i=1;i<=n;++i){xyz->SetValue(i,points[i-1]);ts->SetValue(i,stations[i-1]);}
    auto tangent=[&](bool last){
        double a=start+(last?span:0);
        double r=last?(mode==3?radius+dir*pitch*turns:zones.back().r1):radius;
        double dr=mode==3?dir*pitch:0;
        double dz=mode==3?0:dir*(last?zones.back().p1:pitch);
        double w=2*M_PI*sign*r;
        return (dr*cos(a)-w*sin(a))*frame.u+(dr*sin(a)+w*cos(a))*frame.v+dz*frame.n;
    };
    GeomAPI_Interpolate interp(xyz,ts,false,1.e-8);
    interp.Load(tangent(false),tangent(true),false);
    interp.Perform();
    need(interp.IsDone(),"无法生成变螺距路径");
    return BRepBuilderAPI_MakeWire(BRepBuilderAPI_MakeEdge(interp.Curve()).Edge()).Wire();
}

static TopoDS_Wire trace(D f){
    if([f[@"kind"] isEqual:@"helix"])return helix(f);
    if([f[@"kind"] isEqual:@"sketch"]){
        int type=val(f[@"p"],@"profile");
        if(type==3 || type==4 || type==5){
            if(val(f[@"p"],@"openGuide"))return pathOf(Plane(f),f[@"points"],type==5?2:type==4?1:0,false);
        }
        return profile(Plane(f),f);
    }
    return pathOf(Plane(f),f[@"points"],val(f[@"p"],@"spline",1),false);
}

static Shape sweep(D f) {
    D p=f[@"p"],guide=f[@"rail"] ?: f;
    TopoDS_Wire w=trace(guide);
    if(val(p,@"guideFlip"))w.Reverse();
    BRepTools_WireExplorer walk(w);
    need(walk.More(),"扫描需要有效路径");
    TopoDS_Edge edge=walk.Current();
    BRepAdaptor_Curve curve(edge);
    bool reversed=edge.Orientation()==TopAbs_REVERSED;
    P a;V tangent;
    curve.D1(reversed?curve.LastParameter():curve.FirstParameter(),a,tangent);
    if(reversed)tangent.Reverse();
    need(tangent.Magnitude()>1.e-7,"路径起点的切线无效");
    tangent.Normalize();
    D sketch=f[@"section"];
    TopoDS_Wire sec;
    if(sketch){
        Plane plane(sketch);
        sec=profile(plane,sketch);
        if(val(p,@"onPath",1)){
            V u=plane.u-tangent.Dot(plane.u)*tangent;
            if(u.Magnitude()<1.e-6)u=plane.v-tangent.Dot(plane.v)*tangent;
            gp_Trsf toPath;
            toPath.SetDisplacement(gp_Ax3(plane.o,plane.n,plane.u),gp_Ax3(a,tangent,u));
            sec=TopoDS::Wire(BRepBuilderAPI_Transform(sec,toPath,true).Shape());
        }else{
            need(abs(V(plane.o,a).Dot(plane.n))<1.e-5,"轮廓平面未通过路径起点，请选择自动对齐。");
        }
    }else{
        double diameter=pos(p,@"d",4);
        if([guide[@"kind"] isEqual:@"helix"]){
            D gp=guide[@"p"];
            int mode=val(gp,@"helixMode");
            double turns=mode==2?pos(gp,@"height",24)/pos(gp,@"pitch",6):val(gp,@"turns",4);
            double pitch=mode==1?pos(gp,@"height",24)/turns:val(gp,@"pitch",6);
            if(mode<4 && turns>1 && !val(gp,@"tapered"))need(diameter<pitch,"扫描直径须小于螺距，避免相邻圈相交。");
        }
        sec=circle(a,tangent,diameter*.5);
    }
    need(sec.Closed(),"请选择单一闭合扫描轮廓");
    BRepOffsetAPI_MakePipeShell pipe(w);
    pipe.SetMode(val(p,@"frenet")!=0);
    pipe.SetTransitionMode(BRepBuilderAPI_RightCorner);
    pipe.Add(sec,false,false);
    need(pipe.IsReady(),"扫描截面无法附着到路径");
    pipe.Build();
    need(pipe.IsDone(),"扫描失败，请检查轮廓尺寸、转角和曲率");
    if(val(p,@"solid",1))need(pipe.MakeSolid(),"扫描曲面不能封闭成实体");
    return pipe.Shape();
}

static Shape loft(D f) {
    NSArray *sections=f[@"sections"];
    need(sections.count>=2 && sections.count<=64,"请按顺序选择 2 至 64 个截面");
    D p=f[@"p"];
    BRepOffsetAPI_ThruSections loft(val(p,@"solid",1)!=0,val(p,@"ruled")!=0,1.e-6);
    loft.CheckCompatibility(true);
    D prev=nil;
    for(D record in sections){
        Plane pl(record);
        if(prev){
            Plane prior(prev);
            need(abs(pl.n.Dot(prior.n))<1.-1.e-9 || abs(V(prior.o,pl.o).Dot(pl.n))>1.e-6,"相邻放样截面不能在同一平面上");
        }
        auto section=profile(pl,record);
        need(section.Closed(),"放样需要闭合轮廓");
        loft.AddWire(section);prev=record;
    }
    loft.Build();
    need(loft.IsDone(),"截面无法放样，请检查顺序和轮廓");
    return loft.Shape();
}
}
