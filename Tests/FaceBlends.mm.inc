static void faceBlendsTests(){
    auto stock=op(@"a",@"pad",@{@"w":@80,@"h":@20,@"depth":@24});
    R(@{@"action":@"build",@"features":@[stock]});
    auto faceAt=[&](double x,double y,double z){
        for(int i=0;i<6;i++){
            auto d=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@(x),@(y),@(z)]});
            NSArray *b=d[@"basis"];if(!b)continue;
            if(abs([b[0] doubleValue]-x)+abs([b[1] doubleValue]-y)+abs([b[2] doubleValue]-z)<1.e-5)return i;
        }
        return -1;
    };
    int top=faceAt(0,0,24),bottom=faceAt(0,0,0),end=faceAt(40,0,12),rear=faceAt(-40,0,12);
    printf("FACE upper %d lower %d right %d left %d\n",top,bottom,end,rear);
    auto full=op(@"round",@"fillet",@{@"blendStyle":@2,@"sideA":@(top),@"sideB":@(bottom),@"middleFace":@(end)});
    auto preview=R(@{@"action":@"edgePreview",@"feature":full,@"before":@1});
    check([preview[@"mesh"][@"newFaces"] count]==1 && abs(volume()-38400)<1.e-6,"full-round preview exposes the generated cylindrical face without changing history");
    auto state=R(@{@"action":@"build",@"trackSelections":@YES,@"features":@[stock,full]});
    const auto expected=[](double thickness){return 20*(80*thickness-(2-M_PI/2)*pow(thickness/2,2));};
    check(abs(volume()-expected(24))<1.e-5,"full-round analytic semicylinder is tangent to both sides");
    NSMutableDictionary *bound=[full mutableCopy];
    bound[@"shapeLinks"]=state[@"shapeLinks"][@"round"];
    auto resized=op(@"a",@"pad",@{@"w":@80,@"h":@20,@"depth":@30});
    build(@[resized,bound]);
    check(abs(volume()-expected(30))<1.e-5,"full-round radius follows new thickness");
    auto reverse=op(@"round",@"fillet",@{@"blendStyle":@2,@"sideA":@(bottom),@"sideB":@(top),@"middleFace":@(end)});
    build(@[stock,reverse]);
    check(abs(volume()-expected(24))<1.e-5,"side order is immaterial for full rounds");
    auto pair=op(@"join",@"fillet",@{@"blendStyle":@1,@"sideA":@(top),@"sideB":@(rear),@"r":@3});
    build(@[stock,pair]);
    check(abs(volume()-38400+20*9*(1-M_PI/4))<1.e-5,"adjacent face fillet finds the correct common edge");
    auto bad=op(@"bad",@"fillet",@{@"blendStyle":@1,@"sideA":@(top),@"sideB":@(bottom),@"r":@3});
    auto duplicate=op(@"bad",@"fillet",@{@"blendStyle":@2,@"sideA":@(top),@"sideB":@(bottom),@"middleFace":@(top)});
    auto skew=op(@"bad",@"fillet",@{@"blendStyle":@2,@"sideA":@(top),@"sideB":@(end),@"middleFace":@(rear)});
    auto oldVolume=volume();
    for(NSDictionary *invalid in @[bad,duplicate,skew]){
        check([engine request:@{@"action":@"build",@"features":@[stock,invalid]}][@"error"] && abs(volume()-oldVolume)<1e-6,"invalid face combination preserves the previous body");
    }
    NSMutableDictionary *rotated=[stock mutableCopy];
    rotated[@"basis"]=@[@12,@13,@14,@0.8,@0.6,@0,@-0.6,@0.8,@0];
    build(@[rotated,full]);
    check(abs(volume()-expected(24))<1.e-5,"full round also works off principal axes");
}
