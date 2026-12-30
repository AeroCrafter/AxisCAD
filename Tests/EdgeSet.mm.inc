static void edgeSetTests(){
    auto stock=op(@"a",@"pad",@{@"w":@80,@"h":@40,@"depth":@12});
    build(@[stock]);
    auto pick=[](double x,double y)->NSNumber*{
        return R(@{@"action":@"nearest",@"id":@"a",@"face":@5,@"point":@[@(x),@(y),@12]})[@"index"];
    };
    NSNumber *front=pick(0,-20),*back=pick(0,20),*end=pick(40,0);
    auto corner=[&](NSString *kind,NSNumber *index,NSNumber *r){
        NSMutableDictionary *f=[op(@"rounds",kind,@{@"edge":front,@"edges":@0,@"r":@2,@"multipleRadius":@1}) mutableCopy];
        f[@"extraEdges"]=@[@{@"id":@"side",@"edge":index,@"radius":r}];return f;
    };
    NSDictionary *f=corner(@"fillet",back,@4);
    auto queued=R(@{@"action":@"edgePreview",@"before":@1,@"feature":f});
    const double block=80*40*12;
    check([queued[@"mesh"][@"newFaces"] count]==2 && abs(volume()-block)<1e-5,"preview two radii without touching the part");
    auto changed=R(@{@"action":@"build",@"trackSelections":@YES,@"features":@[stock,f]});
    check(abs(volume()-block+80*(4+16)*(1-M_PI/4))<1.e-4,"different radii on two parallel edges in one feature");
    auto before=R(@{@"action":@"edgeSource",@"before":@1,@"indices":@[front,back],@"id":@"a"});
    check([before[@"mesh"][@"selectedEdges"] length]>0 && [before[@"mesh"][@"ends"] count]==6,"pre-feature view retains selectable original edges");
    NSDictionary *hit=R(@{@"action":@"pickEdgeBefore",@"before":@1,@"id":@"a",@"face":@5,@"point":@[@3,@19.99,@12]});
    check([hit[@"index"] intValue]==back.intValue && [hit[@"distance"] doubleValue]<.011,"reselect an edge removed by a later fillet");
    NSMutableDictionary *tracked=[f mutableCopy];
    tracked[@"shapeLinks"]=changed[@"shapeLinks"][@"rounds"];
    auto drill=op(@"bore",@"hole",@{@"d":@8,@"through":@1});
    auto linked=R(@{@"action":@"build",@"trackSelections":@YES,@"features":@[stock,drill,tracked]});
    check(![tracked[@"shapeLinks"][@"extra.side"][@"index"] isEqual:linked[@"shapeLinks"][@"rounds"][@"extra.side"][@"index"]] &&
          abs(volume()-block+80*20*(1-M_PI/4)+M_PI*16*12)<1.e-4,"each chosen edge rebinds independently after upstream drilling");
    build(@[stock,corner(@"chamfer",back,@5)]);
    check(abs(volume()-block+80*4)<1e-4,"two equal-distance chamfers created together");
    double keep=volume();
    check([engine request:@{@"action":@"build",@"features":@[stock,corner(@"fillet",front,@2)]}][@"error"] &&
          abs(volume()-keep)<1.e-5,"reject duplicate edges without losing the previous model");
    check([engine request:@{@"action":@"build",@"features":@[stock,corner(@"fillet",back,@0)]}][@"error"] &&
          abs(volume()-keep)<1.e-5,"reject an invalid second radius transactionally");
    build(@[stock,corner(@"fillet",end,@3)]);
    check(volume()<block && volume()>block-400,"adjoining edges accept independent radii");
}
