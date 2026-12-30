#pragma once
#include <BRepOffsetAPI_DraftAngle.hxx>
#include <BRepBuilderAPI_Copy.hxx>
#include <gp_Pln.hxx>
#include <IntCurvesFace_ShapeIntersector.hxx>

// All offsets and depths for a hole series are measured from its placement
// plane. A drill-point depth may include the apex or stop at the shoulder.
namespace machining {
static Shape prism(const Plane &frame,double radius,double distance,double angle,V direction,double height) {
    need(height>1.e-6 && radius>1.e-5,"孔深及孔径必须为正");
    if(distance<=0)return BRepPrimAPI_MakeCylinder(gp_Ax2(frame.o,direction),radius,height).Shape();
    auto loop=profile(frame,@{@"p":@{@"profile":@6,@"span":@(distance),@"d":@(2*radius),@"rotation":@(angle)}});
    return BRepPrimAPI_MakePrism(BRepBuilderAPI_MakeFace(loop).Face(),height*direction).Shape();
}
static Shape taper(const Plane &frame,double r0,double r1,double distance,double angle,V direction,double height) {
    need(height>1.e-6 && r0>r1 && r1>=0,"锥孔尺寸无效");
    if(distance<=0)return BRepPrimAPI_MakeCone(gp_Ax2(frame.o,direction),r0,r1,height).Shape();
    BRepOffsetAPI_ThruSections skin(true,true,1.e-7);
    Plane bottom=frame;bottom.o=frame.o.Translated(height*direction);
    auto section=[&](Plane plane,double radius){
        return profile(plane,@{@"p":@{@"profile":@6,@"span":@(distance),@"d":@(2*radius),@"rotation":@(angle)}});
    };
    skin.AddWire(section(frame,r0));skin.AddWire(section(bottom,r1));skin.Build();
    need(skin.IsDone(),"锥形沉头槽口构造失败");
    return skin.Shape();
}
struct Flare{
    double outer=0,height=0,slope=0;
    Flare(D p,NSString *key,double inner){
        NSString *size=[key stringByAppendingString:@"Bore"];
        if(!p[size])return;
        outer=pos(p,size)/2;
        double angle=pos(p,[key stringByAppendingString:@"Angle"],90);
        need(angle>=10 && angle<=179,"锥形沉头夹角应为 10° 至 179°。");
        need(outer>inner+1.e-5,"锥形沉头直径须大于相接直径。");
        slope=tan(angle*M_PI/360.);
        height=(outer-inner)/slope;
    }
};

// Work in a signed coordinate along the drilling axis. Resolve the actual
// second wall at every station, including stepped plates and tilted workplanes.
static double exitDepth(IntCurvesFace_ShapeIntersector &tester,P start,V direction,double reach){
    const double tol=1.e-5;
    tester.Perform(gp_Lin(start,gp_Dir(direction)),-tol,reach);
    need(tester.IsDone() && tester.NbPnt()==2,"远端锥形沉头需要穿过一段连续的材料。请检查所选面和开孔方向。");
    double a=tester.WParameter(1),b=tester.WParameter(2);
    if(a>b)swap(a,b);
    need(abs(a)<tol && b>tol,"请在开孔一侧的实体表面定位。");
    for(int i=1;i<=2;i++){
        BRepAdaptor_Surface surface(tester.Face(i));
        need(tester.State(i)==TopAbs_IN && surface.GetType()==GeomAbs_Plane &&
             surface.Plane().Axis().Direction().IsParallel(gp_Dir(direction),1.e-6),
             "远端锥形沉头仅支持与钻孔轴垂直的一对平面。");
    }
    return b;
}
static vector<Shape> holes(D f,const Shape &support=Shape()) {
    D p=f[@"p"];Plane placement(f);
    const double r=pos(p,@"d",4)/2,outer=val(p,@"head")/2;
    double span=val(p,@"slotHole")?pos(p,@"span",12):0;
    double angle=val(p,@"rotation");
    V n=val(p,@"reverse")?placement.n:-placement.n;
    bool through=val(p,@"through",1);
    bool pointed=!through && span==0 && val(p,@"drillPoint");
    double tip=0;
    if(pointed){
        double opening=pos(p,@"pointAngle",118);
        need(opening>=10 && opening<=179,"钻尖夹角应为 10° 至 179°");
        tip=r/tan(opening*M_PI/360.);
    }
    double blind=through?0:pos(p,@"depth",5)-(val(p,@"tipIncluded")?tip:0);
    need(through || blind>.001,"给定深度须大于钻尖高度");
    need(outer==0 || outer>r+.0001,"沉头直径必须大于孔径");
    double depth=0,slope=0;
    if(outer>0){
        if(val(p,@"cone")){
            double opening=pos(p,@"sinkAngle",90);
            need(opening>=10 && opening<=179,"沉头夹角应为 10° 至 179°");
            slope=tan(opening*M_PI/360.);depth=(outer-r)/slope;
        }else{
            depth=pos(p,@"recess",2)+val(p,@"headGap");
            need(depth>1.e-5,"头部间隙使沉头深度无效。");
        }
        need(through || depth<blind-1.e-6,"沉头深度必须小于直孔深度");
    }
    Flare near(p,@"near",outer>0?outer:r),under(p,@"bottom",r),far(p,@"far",r);
    need(!p[@"headGap"] || (outer>0 && !slope),"头部间隙需要柱形沉头孔。");
    need(!span || !(near.height || under.height || far.height),"直槽口不支持附加锥形沉头。");
    need(!near.height || !slope,"同一入口不能有两个锥形沉头。");
    need(!under.height || (!slope && outer>under.outer),"肩部锥孔应小于柱形沉头。");
    need(!near.height || outer==0 || near.height<depth-1.e-6,"近端锥形沉头过深。");
    double front=max(near.height,depth+under.height);
    need(through || front<blind-1.e-6,"锥形沉头超过底孔深度。");
    IntCurvesFace_ShapeIntersector tester;
    double reach=0;
    if(far.height){
        need(through && !support.IsNull(),"远端锥形沉头需要贯穿实体。");
        auto b=boxOf(support);
        reach=b.CornerMin().Distance(b.CornerMax())+.1;
        tester.Load(support,1.e-7);
    }
    vector<P> centers;
    if(val(p,@"positions")){
        NSArray *items=f[@"points"];
        need(items.count>0 && items.count<=256,"请指定 1 至 256 个孔位置");
        for(NSArray *pair in items){
            need(pair.count==2,"孔位置需要两个平面坐标");
            auto pt=placement.pt([pair[0] doubleValue],[pair[1] doubleValue]);
            for(const auto &other:centers)need(pt.Distance(other)>1.e-5,"孔位置重复");
            centers.push_back(pt);
        }
    }else if(val(p,@"four")){
        for(int i:{-1,1})for(int j:{-1,1})centers.push_back(placement.pt(i*pos(p,@"px",37)/2,j*pos(p,@"py",17)/2));
    }else centers.push_back(placement.o);
    vector<Shape> result;
    for(auto center:centers){
        auto [lo,hi]=throughSpan(f,center,n);
        const double margin=.01;
        double exit=0;
        if(far.height){
            exit=exitDepth(tester,center,n,reach);
            need(exit>front+far.height+1.e-5,"近端和远端加工之间没有剩余直孔。");
            lo=-margin;hi=exit+margin;
        }
        double start=(through && !val(p,@"oneWayHole"))?lo:-margin;
        Plane frame=placement;
        frame.o=center.Translated(start*n);
        Shape tool=prism(frame,r,span,angle,n,(through?hi:blind)-start);
        if(pointed){
            frame.o=center.Translated(blind*n);
            auto pointTool=taper(frame,r,0,0,0,n,tip);
            tool=booleanOp(tool,pointTool,"union");
        }
        if(outer>0){
            frame.o=center.Translated(-margin*n);
            auto head=slope>0?taper(frame,outer+margin*slope,r,span,angle,n,depth+margin)
                             :prism(frame,outer,span,angle,n,depth+margin);
            tool=booleanOp(tool,head,"union");
        }
        auto countersink=[&](Flare flare,double station,V direction,double inner){
            if(!flare.height)return;
            frame.o=center.Translated(station*n-margin*direction);
            auto bevel=taper(frame,flare.outer+margin*flare.slope,inner,0,0,direction,flare.height+margin);
            tool=booleanOp(tool,bevel,"union");
        };
        countersink(near,0,n,outer>0?outer:r);
        countersink(under,depth,n,r);
        countersink(far,exit,-n,r);
        result.push_back(tool);
    }
    return result;
}

static Shape draft(const Shape &source,D f) {
    D p=f[@"p"];
    double angle=pos(p,@"draftAngle",3);
    need(angle>=.001 && angle<89,"拔模角度应为 0.001° 至 89° 之间");
    // Work on a private copy. DraftAngle can update same-parameter information
    // on edges. The history and any displayed mesh must remain untouched.
    Shape body=BRepBuilderAPI_Copy(source,true,false).Shape();
    vector<TopoDS_Face> faces;
    for(TopExp_Explorer ex(body,TopAbs_FACE);ex.More();ex.Next())faces.push_back(TopoDS::Face(ex.Current()));
    int neutralIndex=int(val(p,@"neutralFace",-1));
    Plane basis(f);
    P origin=basis.o;
    V axis=basis.n;
    if(neutralIndex>=0){
        need(neutralIndex<int(faces.size()),"中性面已改变，请重新选择");
        auto ref=faces[neutralIndex];BRepAdaptor_Surface surf(ref);
        need(surf.GetType()==GeomAbs_Plane,"中性面必须是平面");
        origin=surf.Plane().Location();axis=V(surf.Plane().Axis().Direction());
        if(ref.Orientation()!=TopAbs_REVERSED)axis.Reverse();
    }else{
        need(val(p,@"useBasePlane"),"请先指定拔模中性面");
        origin=origin.Translated(val(p,@"neutralOffset")*axis);
    }
    if(val(p,@"flipDraft"))axis.Reverse();
    gp_Pln neutral(origin,axis);
    BRepOffsetAPI_DraftAngle op(body);
    vector<int> indices;
    if(val(p,@"allSides")){
        for(int i=0;i<int(faces.size());++i){
            if(i==neutralIndex)continue;
            BRepAdaptor_Surface surf(faces[i]);
            if((surf.GetType()==GeomAbs_Plane && abs(axis.Dot(surf.Plane().Axis().Direction()))<1.e-7) ||
               (surf.GetType()==GeomAbs_Cylinder && abs(axis.Dot(surf.Cylinder().Axis().Direction()))>1.-1.e-7)){
                indices.push_back(i);
            }
        }
    }else{
        NSArray *selected=f[@"draftFaces"];
        need(selected.count<=512,"请减少本次选择的拔模面数量");
        for(NSNumber *num in selected){
            int i=num.intValue;
            need(i>=0 && i<int(faces.size()) && i!=neutralIndex,"拔模面已改变或与中性面重合");
            if(find(indices.begin(),indices.end(),i)==indices.end())indices.push_back(i);
        }
    }
    need(!indices.empty(),"请选择要拔模的侧面");
    bool started=false;
    for(int i:indices){
        const auto &face=faces[i];
        BRepAdaptor_Surface surf(face);
        need(surf.GetType()==GeomAbs_Plane || surf.GetType()==GeomAbs_Cylinder || surf.GetType()==GeomAbs_Cone,"只支持平面、圆柱面和圆锥面拔模");
        if(surf.GetType()==GeomAbs_Plane)
            need(abs(axis.Dot(surf.Plane().Axis().Direction()))<1.-1.e-8,"拔模面不能平行于中性面");
        bool propagated=false;
        if(started)for(const auto &record:op.ModifiedFaces())if(record.IsSame(face)){propagated=true;break;}
        if(propagated)continue;
        op.Add(face,axis,angle*M_PI/180,neutral,true);started=true;
        need(op.AddDone(),"拔模失败，请检查相切面或减小角度");
    }
    op.Build();
    need(op.IsDone() && !op.Shape().IsNull() && valid(op.Shape()),"拔模失败，请减小角度或重新选择面");
    need(vol(op.Shape())>1.e-7 && countOf(source,TopAbs_SOLID)==countOf(op.Shape(),TopAbs_SOLID),"拔模会使实体消失，请减小角度");
    return op.Shape();
}
}
