#include "Euler3D.hpp"
#include <BRepClass3d_SolidClassifier.hxx>
#include <BRepClass3d.hxx>
static D volumeFlow(const Shape&s,D args,atomic_bool &stop){
    const int d=int(val(args,@"cells",14)),steps=int(val(args,@"steps",220));
    double mach=val(args,@"mach",1.6),cfl=val(args,@"cfl",.62);
    need(mach>=.15&&mach<=3.0&&steps>=10&&steps<=750&&d>=8&&d<=22&&d%2==0&&cfl>=.1&&cfl<=.8,"请检查马赫数、格数、步数和 CFL");
    need(countOf(s,TopAbs_SOLID)==1&&countOf(s,TopAbs_FACE)<=1200,"三维求解请选一个封闭实体，面数不超过 1200");
    need(valid(s),"实体无效，不能离散");
    Bnd_Box box=boxOf(s);
    auto lo=box.CornerMin(),hi=box.CornerMax();
    double size=max({hi.X()-lo.X(),hi.Y()-lo.Y(),hi.Z()-lo.Z()});
    need(size>1e-5,"外形太小");
    gas::Grid g(5*d,3*d,3*d,mach);
    g.dx=size/d;
    int center[3]={3*d/2,3*d/2,3*d/2};
    for(int j=0;j<3;j++)g.origin[j]=(lo.Coord(j+1)+hi.Coord(j+1))/2-(center[j]-.5)*g.dx;
    BRepClass3d_SolidClassifier cls(s);int n=0;
    for(int k=d;k<2*d;k++)for(int j=d;j<2*d;j++){
        need(!stop.load(),"已取消三维求解");
        for(int i=d;i<2*d;i++){
            P p(g.origin[0]+i*g.dx,g.origin[1]+j*g.dx,g.origin[2]+k*g.dx);
            cls.Perform(p,1.e-7);
            if(cls.State()==TopAbs_IN||cls.State()==TopAbs_ON){n++;g.mask[g.index(i,j,k)]=1;}
        }
    }
    need(n>8,"网格没有稳定捕获实体。请选择较厚的实体或增加格数。");
    double actual=vol(s),voxel=n*pow(g.dx,3);
    need(actual>0,"非正体积");
    g.run(steps,cfl,&stop);
    vector<float> field(6*g.n,0);
    double peak=0;
    for(int i=0;i<g.n;i++){
        float *out=&field[6*i];auto &p=g.w[i];
        if(g.mask[i]){out[0]=-1;continue;}
        out[0]=p.d;out[1]=p.u[0];out[2]=p.u[1];out[3]=p.u[2];out[4]=p.p*gas::gammaGas;
        out[5]=sqrt(p.u[0]*p.u[0]+p.u[1]*p.u[1]+p.u[2]*p.u[2])/p.c;
        peak=max(peak,double(out[5]));
    }
    NSMutableArray *history=[NSMutableArray array];for(double t:g.residual)[history addObject:@(t)];
    return @{@"field":[NSData dataWithBytes:field.data() length:field.size()*sizeof(float)],@"dims":@[@(g.nx),@(g.ny),@(g.nz)],
        @"origin":@[@(g.origin[0]),@(g.origin[1]),@(g.origin[2])],@"dx":@(g.dx),@"time":@(g.time*mach/size),
        @"peak":@(peak),@"residual":history,@"mach":@(mach),@"volumeError":@(fabs(voxel/actual-1)),@"count":@(n),@"cfl":@(cfl)};
}
