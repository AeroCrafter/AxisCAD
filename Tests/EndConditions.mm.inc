static void endConditionTests(){
    auto roof=[](double center,double size=60){
        NSMutableDictionary *f=[op(@"roof",@"pad",@{@"w":@(size),@"h":@50,@"depth":@2},@[],@"") mutableCopy];
        f[@"basis"]=@[@0,@0,@(center),@0.8,@0,@0.6,@0,@1,@0];
        return f;
    };
    auto volumeOf=[](NSString *key){return [R(@{@"action":@"info",@"id":key,@"face":@(-1),@"point":@[@0,@0,@0]})[@"volume"] doubleValue];};
    auto close=[](double a,double b){return abs(a-b)<1e-4;};
    auto wall=roof(10);
    build(@[wall]);
    int bottom=-1;
    for(int i=0;i<6;i++){
        auto ref=R(@{@"action":@"info",@"id":@"roof",@"face":@(i),@"point":@[@0,@0,@10]});
        if(close([ref[@"basis"][2] doubleValue],10))bottom=i;
    }
    check(bottom>=0,"identify inclined support plane");
    auto end=[&](NSDictionary *extra,NSString *kind=@"pad",NSString *target=@""){
        NSMutableDictionary *p=[@{@"w":@4,@"h":@3,@"x":@2,@"limitPlane":@1,@"endFace":@(bottom),
                                   @"followPlane":@1,@"endSense":@(-1),@"depth":@1} mutableCopy];
        [p addEntriesFromDictionary:extra];
        return op(@"result",kind,p,@[],target,@"roof");
    };
    auto ref=end(@{});
    build(@[wall,ref]);
    check(close(volumeOf(@"result"),138),"inclined termination volume and correct side");
    auto preview=R(@{@"action":@"endPreview",@"before":@1,@"feature":ref});
    check(preview[@"mesh"] && close([preview[@"mesh"][@"hi"][2] doubleValue],13),"inclined preview matches extreme corner");
    build(@[roof(14),ref]);
    check(close(volumeOf(@"result"),186),"inclined end follows upstream face");
    build(@[wall,end(@{@"limitPlane":@2,@"surfaceGap":@2,@"startOffset":@2})]);
    check(close(volumeOf(@"result"),84),"inclined normal offset and start offset");
    build(@[wall,end(@{@"limitPlane":@2,@"surfaceGap":@2,@"startOffset":@2,@"translateGap":@1})]);
    check(close(volumeOf(@"result"),90),"inclined offset measured along extrusion");
    build(@[wall,end(@{@"limitPlane":@2,@"surfaceGap":@2,@"startOffset":@2,@"flipGap":@1})]);
    check(close(volumeOf(@"result"),144),"inclined reverse offset");
    build(@[wall,end(@{@"z":@20})]);
    check(close(volumeOf(@"result"),102),"inclined reference below sketch reverses automatically");
    auto rejected=[&](NSArray *history){return [engine request:@{@"action":@"build",@"features":history}][@"error"]!=nil;};
    check(rejected(@[wall,end(@{@"z":@11})]) && close(volumeOf(@"result"),102),"crossing the sketch plane cannot leave a partial solid");
    check(rejected(@[wall,end(@{@"limitPlane":@2,@"surfaceGap":@9})]),"offset cannot cross an edge of the profile");
    auto blank=op(@"stock",@"pad",@{@"w":@24,@"h":@22,@"depth":@20},@[],@"");
    build(@[wall,blank,end(@{@"z":@20,@"through":@0},@"cut",@"stock")]);
    check(close(volumeOf(@"stock"),24*22*20-102),"cut to angled plane removes exact wedge");
    auto surfaces=build(@[wall,end(@{},@"surface")]);
    check(surfaces.count==2,"surface extrusion clips to angled plane");
    build(@[wall,end(@{@"limitPlane":@4})]);
    check(close(volumeOf(@"result"),138),"up to body stops at first inclined contact");
    check(rejected(@[roof(10,2),end(@{@"limitPlane":@4})]) && close(volumeOf(@"result"),138),"body that intercepts only part of the sketch is rejected");
    check(rejected(@[wall,end(@{@"limitPlane":@4,@"depth":@(-1)})]),"body termination respects selected direction");
    auto sphere=op(@"ball",@"sphere",@{@"d":@20,@"z":@20},@[],@"");
    auto toBall=op(@"post",@"pad",@{@"profile":@1,@"d":@12,@"limitPlane":@4,@"depth":@5},@[],@"",@"ball");
    build(@[sphere,toBall]);
    const double expected=M_PI*(20*36-2.*(1000-512)/3.);
    check(close(volumeOf(@"post"),expected),"cylindrical boss to sphere keeps analytic spherical cap");
    auto refbox=op(@"roof",@"pad",@{@"w":@20,@"h":@20,@"depth":@12},@[],@"");
    build(@[refbox]);
    auto snap=R(@{@"action":@"nearest",@"id":@"roof",@"face":@5,@"point":@[@10,@10,@12],@"vertex":@YES});
    auto toPoint=end(@{@"limitPlane":@3,@"endVertex":snap[@"index"],@"endFace":@5});
    build(@[refbox,toPoint]);
    check(close(volumeOf(@"result"),144),"up to vertex uses plane through model vertex");
    build(@[op(@"roof",@"pad",@{@"w":@20,@"h":@20,@"depth":@18},@[],@""),toPoint]);
    check(close(volumeOf(@"result"),216),"up to vertex follows supporting feature");
    check(rejected(@[refbox,end(@{@"limitPlane":@3,@"endVertex":@100})]) && close(volumeOf(@"result"),216),
          "missing vertex fails without replacing previous model");
    auto pocket=op(@"pocket",@"cut",@{@"w":@16,@"h":@12,@"z":@5,@"through":@0,@"depth":@10},@[],@"stock");
    auto next=op(@"next",@"cut",@{@"w":@4,@"h":@3,@"z":@20,@"depth":@(-5),@"limitPlane":@5},@[],@"stock");
    build(@[blank,pocket,next]);
    check(close(volumeOf(@"stock"),24*22*20-16*12*10-4*3*5),"up to next cuts the near wall and preserves the far wall");
    check(rejected(@[blank,op(@"bad",@"cut",@{@"w":@4,@"h":@3,@"z":@20,@"depth":@5,@"limitPlane":@5},@[],@"stock")]),"up to next rejects an outward cut");
}
