// Included in the same test executable; model datum is XY, units mm.
static void relationTests(){
    NSArray *pts=@[@[@0.2,@0.3],@[@9.6,@0.5],@[@10.4,@6.1],@[@0.2,@5.9]];
    auto rel=[](int type,int a,int b,int c,int d,double v){
        return @{@"type":@(type),@"a":@(a),@"b":@(b),@"c":@(c),@"d":@(d),@"goal":@(v)};
    };
    NSArray *dim=@[rel(0,0,0,0,0,0),rel(1,0,1,0,0,0),rel(2,1,2,0,0,0),rel(1,2,3,0,0,0),rel(2,3,0,0,0,0),rel(4,0,1,0,0,12),rel(5,1,2,0,0,6)];
    auto solve=[&](NSArray*c){return [engine request:@{@"action":@"sketch",@"points":pts,@"relations":c}];};
    auto q=solve(dim);check(!q[@"error"] && [q[@"status"][@"dof"] intValue]==0 && abs([q[@"points"][2][0] doubleValue]-12)<1.e-6,"constrained sketch reaches rank 8");
    check(solve([dim arrayByAddingObject:rel(3,0,1,0,0,13)])[@"error"]!=nil,"contradictory dimensions rejected");
    auto equal=solve(@[rel(7,0,1,3,2,0),rel(6,0,1,3,2,0),rel(8,0,1,1,2,0)]);
    check(!equal[@"error"]&&[equal[@"status"][@"dof"] intValue]==5&&[equal[@"status"][@"residual"] doubleValue]<1.e-6,"parallel perpendicular equal-length");
    auto turn=solve(@[rel(9,0,1,1,2,45),rel(3,0,1,0,0,11)]);
    check(!turn[@"error"]&&[turn[@"status"][@"dof"] intValue]==6,"oriented angle and distance");
    NSDictionary *a=op(@"a",@"pad",@{@"w":@40,@"h":@20,@"depth":@2}),*b=op(@"b",@"pad",@{@"w":@30,@"h":@15,@"depth":@2,@"z":@7}),*c=op(@"c",@"pad",@{@"w":@24,@"h":@12,@"depth":@2,@"z":@20});
    auto link=[](NSString*k,NSString*m,NSString*r,double gap){return op(k,@"mate",@{@"face":@4,@"ref":@5,@"gap":@(gap)},@[],m,r);};
    auto ab=link(@"m1",@"b",@"a",2),bc=link(@"m2",@"c",@"b",3);
    auto sys=R(@{@"action":@"build",@"features":@[a,b,c,ab,bc,link(@"m3",@"c",@"a",7)]});
    check([sys[@"mates"][@"stats"][@"dof"] intValue]==6 && fabs([sys[@"bodies"][2][@"mesh"][@"lo"][2] doubleValue]-9)<.0001,"three-body closed planar loop with six free coordinates");
    auto bad=[engine request:@{@"action":@"build",@"features":@[a,b,c,ab,bc,link(@"m4",@"c",@"a",8)]}];
    check(bad[@"error"]!=nil,"inconsistent closed loop rejected");
    auto chain=R(@{@"action":@"build",@"features":@[a,b,c,ab,bc,link(@"m5",@"c",@"a",7)]});
    check([chain[@"mates"][@"fixed"] intValue]==1,"implicit assembly anchor");
    NSArray *pose=chain[@"placements"][@"c"];
    check(pose.count==12,"solved component exposes a rigid placement");
    auto fixedPose=R(@{@"action":@"build",@"features":@[a,b,c],@"fixed":@{@"c":pose}});
    check(fabs([fixedPose[@"bodies"][2][@"mesh"][@"lo"][2] doubleValue]-9)<.0001,"fix at solved pose survives removal of mate");
    auto anchored=R(@{@"action":@"build",@"features":@[a,b,ab],@"fixed":@{@"a":@[]}});
    check(fabs([anchored[@"bodies"][1][@"mesh"][@"lo"][2] doubleValue]-4)<.0001,"first inserted part grounded in assembly");
    auto conflict=[engine request:@{@"action":@"build",@"features":@[a,b,ab],@"fixed":@{@"a":@[],@"b":@[]}}];
    check(conflict[@"error"]!=nil,"two incompatible fixed poses reject a mate");
    auto c1=op(@"a",@"pad",@{@"d":@20,@"profile":@1,@"depth":@8});
    auto c2=op(@"b",@"pad",@{@"d":@12,@"profile":@1,@"x":@14,@"depth":@12});
    auto coax=R(@{@"action":@"build",@"features":@[c1,c2,op(@"k",@"mate",@{@"face":@0,@"ref":@0},@[],@"b",@"a")]});
    check([coax[@"mates"][@"stats"][@"dof"] intValue]==2&&fabs([coax[@"bodies"][1][@"mesh"][@"lo"][0] doubleValue]+6)<.0001,"cylinder alignment and axial/roll freedom");
}

#include "../Sources/Euler3D.hpp"
static void test3D(){
    double prior=1;
    for(int n:{80,160,320,640}){
        double e=gas::sodTest(n);printf("SOD %d %.9f\n",n,e);check(e<prior&&e<.02,"Sod density L1 convergence");prior=e;
    }
    check(prior<.005,"Sod 640 error bound");
    gas::Grid uniform(18,10,10,1.8);
    uniform.run(16,.65);
    check(uniform.residual.back()<1e-12,"uniform 3D field preserved");
    auto u=gas::state(1,1.7,.2,-.6,1);
    for(int j=0;j<3;j++){
        auto f=gas::wall(u,gas::primitive(u),j,true);
        check(f[0]==0&&f[4]==0,"impermeable slip wall");
    }
    build(@[op(@"a",@"sphere",@{@"d":@20})]);
    NSDictionary* out=R(@{@"action":@"flow3",@"id":@"a",@"mach":@1.8,@"steps":@140,@"cells":@10});
    check([out[@"field"] length]==50*30*30*6*4,"3D field payload");
    const float *f=(const float*)[out[@"field"] bytes];float high=0;double diff=0;
    for(int z=0;z<30;z++)for(int y=0;y<30;y++)for(int x=0;x<50;x++){
        int a=x+50*(y+30*z),b=x+50*(29-y+30*z);
        diff=std::max(diff,std::abs(double(f[a*6+4]-f[b*6+4])));if(x<10)high=std::max(high,f[a*6+4]);
    }
    printf("FLOW3 upstream pressure %.6g, symmetry %.6g, voxel error %.5g\n",high,diff,[out[@"volumeError"] doubleValue]);
    check(high>1.4&&diff<1e-4,"supersonic sphere pressure and mirror symmetry");
}

static void testStrip(){
    NSArray *rows=@[@[@90,@2,@20],@[@-90,@3,@25],@[@60,@2,@17]];
    double hole=2*M_PI*4+4*2*3;
    for(int flatten:{0,1}){
        NSMutableDictionary*f=[op(@"a",@"strip",@{@"w":@50,@"h":@30,@"t":@2,@"k":@.4,@"flat":@(flatten)},rows) mutableCopy];
        f[@"openings"]=@[@[@0,@12,@0,@4,@0],@[@2,@15,@2,@4,@10]];
        build(@[f]);
        double tk=flatten?.8:1;
        double L=112+M_PI*((2+tk)*.5+(3+tk)*.5+(2+tk)/3.);
        check(fabs(volume()-2*(30*L-hole))<.0005,flatten?"multi bend K-factor, slot and hole flat":"signed three bend solid with slot and hole");
        f[@"openings"]=@[@[@1,@1,@0,@5,@0]];
        auto invalid=[engine request:@{@"action":@"build",@"features":@[f]}];
        check(invalid[@"error"]!=nil,"bend crossing hole refused");
    }
}
