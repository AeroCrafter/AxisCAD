static void physicalTests() {
    auto a=op(@"a",@"pad",@{@"w":@10,@"h":@10,@"depth":@10});
    auto b=op(@"b",@"pad",@{@"w":@10,@"h":@10,@"depth":@10,@"x":@30,@"y":@40});
    build(@[a,b]);
    auto r=R(@{@"action":@"mass",@"keys":@[@"a",@"b",@"a"],@"densities":@{@"a":@1,@"b":@3}});
    auto checkNumber=[](NSNumber *x,double expected){return x && fabs(x.doubleValue-expected)<1.e-5;};
    check(checkNumber(r[@"mass"],4) && checkNumber(r[@"area"],1200) && checkNumber(r[@"volume"],2000),"mixed density mass, volume and area ignore duplicate selection");
    check(checkNumber(r[@"center"][0],22.5) && checkNumber(r[@"center"][1],30) && checkNumber(r[@"center"][2],5) &&
          checkNumber(r[@"volumeCenter"][0],15),"mass and volume centroids use different weights");
    NSArray *t=r[@"inertia"];
    check(checkNumber(t[0][0],400./6+1200) && checkNumber(t[1][1],400./6+675) &&
          checkNumber(t[2][2],400./6+1875) && checkNumber(t[1][0],-900) && checkNumber(t[0][1],-900),"parallel axis shift and signed off-diagonal inertia");
    NSArray *moments=[r[@"principal"] sortedArrayUsingSelector:@selector(compare:)];
    check(checkNumber(moments[0],400./6) && checkNumber(moments[1],400./6+1875) && checkNumber(moments[2],400./6+1875),"principal inertia of two offset cubes");
    auto partial=R(@{@"action":@"mass",@"keys":@[@"a",@"b"],@"densities":@{@"a":@1}});
    check(!partial[@"mass"] && !partial[@"inertia"] && [partial[@"missing"] isEqual:@[@"b"]] && checkNumber(partial[@"center"][0],15),"missing density never produces partial mass");
    check([engine request:@{@"action":@"mass",@"keys":@[@"a"],@"densities":@{@"a":@-1}}][@"error"]!=nil,"reject negative density");
    auto block=op(@"a",@"pad",@{@"w":@40,@"h":@20,@"depth":@6,@"x":@16});
    auto bore=op(@"hole",@"hole",@{@"d":@10,@"through":@1,@"x":@16,@"z":@6});
    build(@[block,bore]);int top=-1,cyl=-1;
    for(int i=0;i<7;i++){
        auto value=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@16,@0,@6]});
        if(value[@"basis"] && checkNumber(value[@"basis"][2],6))top=i;
        if(value[@"diameter"])cyl=i;
    }
    auto props=R(@{@"action":@"faceSection",@"id":@"a",@"face":@(top)});
    check(checkNumber(props[@"area"],800-25*M_PI) && checkNumber(props[@"perimeter"],120+10*M_PI) &&
          checkNumber(props[@"center"][0],16),"section subtracts the hole and includes the inner perimeter");
    double iu=40*8000./12-625*M_PI/4,iv=20*64000./12-625*M_PI/4;
    check(checkNumber(props[@"iu"],iu) && checkNumber(props[@"iv"],iv) && checkNumber(props[@"iuv"],0) &&
          checkNumber(props[@"polar"],iu+iv),"area moments about centroidal axes and polar moment");
    check([engine request:@{@"action":@"faceSection",@"id":@"a",@"face":@(cyl)}][@"error"]!=nil,"section rejects a curved face");
    auto coplanar=[](int face,NSString *key,int second){
        return @{@"action":@"faceSection",@"id":@"a",@"face":@(face),@"other":@{@"id":key,@"face":@(second)}};
    };
    auto planeIndex=[](NSString *key,double z){
        for(int i=0;i<6;i++){
            auto d=R(@{@"action":@"info",@"id":key,@"face":@(i),@"point":@[@0,@0,@(z)]});
            if(d[@"basis"] && fabs([d[@"basis"][2] doubleValue]-z)<1.e-8)return i;
        }
        return -1;
    };
    auto tile=op(@"t",@"pad",@{@"w":@10,@"h":@10,@"depth":@10,@"x":@10});
    auto overlap=op(@"o",@"pad",@{@"w":@10,@"h":@10,@"depth":@10,@"x":@6});
    build(@[a,b,tile,overlap]);
    int f=planeIndex(@"a",10);
    auto adjacent=R(coplanar(f,@"t",planeIndex(@"t",10)));
    check(checkNumber(adjacent[@"area"],200) && checkNumber(adjacent[@"perimeter"],60) && checkNumber(adjacent[@"center"][0],5),
          "section discards the interior seam of two adjacent faces");
    auto covered=R(coplanar(f,@"o",planeIndex(@"o",10)));
    check(checkNumber(covered[@"area"],160) && checkNumber(covered[@"perimeter"],52),
          "coplanar overlapping regions are counted once");
    auto separated=R(coplanar(f,@"b",planeIndex(@"b",10)));
    check(checkNumber(separated[@"area"],200) && checkNumber(separated[@"perimeter"],80) &&
          checkNumber(separated[@"iuv"],60000) && checkNumber(separated[@"principal"][1],20000./12),
          "separate coplanar faces use a joint centroid and signed product of inertia");
    check([engine request:coplanar(f,@"a",planeIndex(@"a",0))][@"error"]!=nil,"reject parallel noncoplanar faces");
}
