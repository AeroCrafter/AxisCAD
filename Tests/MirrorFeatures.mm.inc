static void mirrorFeatureTests(){
    NSDictionary *right=@{@"axis":@2},*front=@{@"axis":@1};
    auto quadrant=op(@"a",@"pad",@{@"x":@20,@"y":@10,@"w":@40,@"h":@20,@"depth":@6});
    auto board=op(@"a",@"pad",@{@"w":@80,@"h":@50,@"depth":@8});
    auto seed=op(@"bore",@"hole",@{@"x":@-24,@"y":@12,@"d":@8,@"through":@1});
    auto unrelated=op(@"later",@"hole",@{@"y":@-15,@"d":@6,@"through":@1});
    auto boss=op(@"boss",@"pad",@{@"profile":@1,@"x":@-24,@"y":@12,@"z":@8,@"d":@12,@"depth":@4,@"merge":@1});
    auto make=[](NSString *kind,NSArray *planes,NSDictionary *options){
        NSMutableDictionary *f=[op(@"reflected",@"mirror",@{}) mutableCopy];
        NSMutableDictionary *spec=[options mutableCopy];spec[@"type"]=kind;spec[@"planes"]=planes;
        f[@"mirrorSpec"]=spec;
        return f;
    };
    auto tracked=[](NSArray *ops){return R(@{@"action":@"build",@"features":ops,@"trackSelections":@YES});};
    auto fail=[](NSArray *ops){
        double before=volume();
        return [engine request:@{@"action":@"build",@"features":ops,@"trackSelections":@YES}][@"error"] && abs(volume()-before)<1.e-6;
    };
    auto mass=[](NSArray *keys){return [R(@{@"action":@"mass",@"keys":keys})[@"volume"] doubleValue];};
    auto two=make(@"bodies",@[right,front],@{@"bodies":@[@"a"]});
    auto both=tracked(@[quadrant,two]);
    check([both[@"bodies"] count]==4 && abs(mass(@[@"a",@"reflected",@"reflected_1",@"reflected_2"])-19200)<1.e-5,
          "dual mirror makes three exact copies and keeps the seed");
    check(build(@[quadrant,make(@"bodies",@[right,front],@{@"bodies":@[@"a"],@"seedOnly":@YES})]).count==3,
          "perpendicular secondary plane can mirror only the seed");
    auto joined=make(@"bodies",@[right,front],@{@"bodies":@[@"a"],@"merge":@YES});
    check(build(@[quadrant,joined]).count==1 && abs(volume()-19200)<1.e-5,"merge four touching mirrored solids");
    auto other=op(@"b",@"pad",@{@"x":@25,@"y":@-7,@"w":@8,@"h":@4,@"depth":@3});
    auto pair=make(@"bodies",@[right],@{@"bodies":@[@"a",@"b"]});
    check(build(@[quadrant,other,pair]).count==4 && abs(mass(@[@"reflected",@"reflected_1"])-4896)<1.e-5,
          "two selected body seeds retain separate destination keys");
    auto shifted=make(@"bodies",@[@{@"basis":@[@5,@0,@0,@0,@1,@0,@0,@0,@1],@"offset":@2}],@{@"bodies":@[@"a"]});
    build(@[quadrant,shifted]);
    auto massInfo=R(@{@"action":@"mass",@"keys":@[@"reflected"]});
    check(abs([massInfo[@"center"][0] doubleValue]+6)<1e-5,"offset custom datum moves reflected centre analytically");
    check(fail(@[quadrant,make(@"bodies",@[right,right],@{@"bodies":@[@"a"]})]),"coincident mirror planes reject without publishing a partial result");
    check(fail(@[quadrant,make(@"bodies",@[@{@"axis":@2,@"offset":@-9}],@{@"bodies":@[@"a"],@"merge":@YES})]),
          "disjoint merge is not silently treated as another body");
    auto bore=@{@"index":@1,@"id":@"bore"};
    auto repeat=make(@"features",@[right],@{@"members":@[bore]});
    auto reflected=make(@"features",@[right],@{@"members":@[bore],@"geometry":@YES});
    auto applied=tracked(@[board,seed,unrelated,repeat]);
    const double pairVolume=32000-8*M_PI*(16*2+9);
    check([applied[@"bodies"] count]==1 && abs(volume()-pairVolume)<1e-4,"mirror only first hole, keep a later hole single");
    auto preview=R(@{@"action":@"mirrorPreview",@"before":@3,@"feature":reflected});
    check([preview[@"mesh"][@"solids"] intValue]==1 && [preview[@"mesh"][@"newFaces"] count]==1 && abs(volume()-pairVolume)<1.e-4,"mirrored feature preview from a historical stage leaves committed geometry intact");
    tracked(@[board,seed,unrelated,reflected]);
    check(abs(volume()-pairVolume)<1e-4,"feature geometry difference excludes unrelated downstream cuts");
    auto dual=make(@"features",@[right,front],@{@"members":@[bore],@"geometry":@YES});
    tracked(@[board,seed,unrelated,dual]);
    check(abs(volume()-(32000-8*M_PI*(16*4+9)))<1e-4,"two-plane mirror creates four bores plus the independent bore");
    auto twoFeatures=make(@"features",@[right],@{@"members":@[@{@"index":@1,@"id":@"boss"},@{@"index":@2,@"id":@"bore"}],@"geometry":@YES});
    tracked(@[board,boss,seed,twoFeatures]);
    check(abs(volume()-(32000+2*4*36*M_PI-2*12*16*M_PI))<1e-4,"mirror a merged boss and its coaxial through hole in history order");
    check(fail(@[board,boss,reflected]),"mismatched feature identity rejects a stale slot");
    auto holeModel=tracked(@[board,seed]);
    int cylinder=-1,xFace=-1;
    for(int i=0;i<[holeModel[@"bodies"][0][@"mesh"][@"ends"] count];i++){
        auto r=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@0]});
        if(r[@"diameter"])cylinder=i;
        if(r[@"basis"] && abs([r[@"basis"][0] doubleValue]-40)<1e-4)xFace=i;
    }
    check(cylinder>=0 && xFace>=0,"find real cylindrical feature face and planar mirror reference");
    NSDictionary *curved=@{@"action":@"referencePick",@"id":@"a",@"before":@2,@"face":@(cylinder),@"point":@[@-20,@12,@6]};
    NSMutableDictionary *wallPick=[curved mutableCopy];wallPick[@"featureFace"]=@YES;
    check([engine request:curved][@"error"] && [R(wallPick)[@"face"] intValue]==cylinder,
          "curved face allowed as a mirrored feature but not as a reference plane");
    auto face=make(@"faces",@[right],@{@"faces":@[@{@"id":@"cylinder",@"face":@(cylinder)}]});
    auto holes=tracked(@[board,seed,face]);
    check(abs(volume()-(32000-256*M_PI))<1e-4 && holes[@"shapeLinks"][@"reflected"][@"mirrorFace.cylinder"],
          "heal and reapply a cylindrical cut selected only by its face");
    auto plane=make(@"bodies",@[@{@"id":@"side",@"body":@"a",@"face":@(xFace)}],@{@"bodies":@[@"a"],@"merge":@YES});
    auto merge=tracked(@[board,seed,plane]);
    check(abs(volume()-2*(32000-128*M_PI))<1e-4 && merge[@"shapeLinks"][@"reflected"][@"mirrorPlane.side"],
          "merge a mirrored body across a selected flat face and record the plane link");
    plane[@"shapeLinks"]=merge[@"shapeLinks"][@"reflected"];
    auto wider=op(@"a",@"pad",@{@"w":@92,@"h":@50,@"depth":@8});
    tracked(@[wider,seed,plane]);
    check(abs(volume()-2*(36800-128*M_PI))<1e-4,"selected plane follows a wider plate");
    check(fail(@[board,seed,make(@"bodies",@[@{@"id":@"hole",@"body":@"a",@"face":@(cylinder)}],@{@"bodies":@[@"a"]})]),
          "nonplanar mirror reference rejected");
    check(build(@[board,op(@"old",@"mirror",@{@"axis":@1})]).count==2,"legacy body mirror remains readable");
}
