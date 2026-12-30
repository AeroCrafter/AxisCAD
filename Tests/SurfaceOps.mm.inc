static void surfaceTests(){
    auto block=op(@"a",@"pad",@{@"w":@80,@"h":@40,@"depth":@10});
    auto create=[](NSString *name,NSString *kind,NSString *owner,NSDictionary *p,NSDictionary *spec){
        NSMutableDictionary *r=[op(name,kind,p,@[],owner) mutableCopy];r[@"surfaceSpec"]=spec;return r;
    };
    auto face=[](int n){return @{@"id":[@(n) stringValue],@"body":@"a",@"face":@(n)};};
    auto top=face(5);
    auto tracked=[](NSArray *ops){return R(@{@"action":@"build",@"features":ops,@"trackSelections":@YES});};
    auto report=[](NSString *key){return R(@{@"action":@"info",@"id":key,@"point":@[@0,@0,@0]});};
    auto rejected=[](NSArray *ops){return !![engine request:@{@"action":@"build",@"features":ops,@"trackSelections":@YES}][@"error"];};
    auto open=create(@"del",@"heal",@"a",@{},@{@"method":@"remove",@"faces":@[top]});
    auto first=tracked(@[block,open]);
    check([first[@"bodies"][0][@"mesh"][@"solids"] intValue]==0 && abs([report(@"a")[@"area"] doubleValue]-5600)<1e-5
          && first[@"shapeLinks"][@"del"][@"surface.5"],"delete end face creates a tracked open five-face shell");
    auto cap=create(@"lid",@"planar",@"a",@{},@{@"loop":@YES});
    auto preview=R(@{@"action":@"surfacePreview",@"before":@2,@"feature":cap});
    check([preview[@"free"] intValue]==4 && abs([preview[@"area"] doubleValue]-3200)<1e-5,"open rim forms an exact planar cap");
    auto knit=create(@"result",@"knit",@"a",@{},@{@"bodies":@[@"a",@"lid"],@"solid":@YES,@"merge":@YES});
    auto restored=tracked(@[block,open,cap,knit]);
    check([restored[@"bodies"] count]==1 && abs([report(@"result")[@"volume"] doubleValue]-32000)<1e-5,"sewing a separate cap restores 32000 cubic millimetres");
    auto skin=create(@"result",@"knit",@"a",@{},@{@"bodies":@[@"a",@"lid"]});
    auto close=create(@"solid",@"thicken",@"result",@{},@{@"solid":@YES});
    tracked(@[block,open,cap,skin,close]);
    check(abs([report(@"result")[@"volume"] doubleValue]-32000)<1e-5,"form enclosed volume from an existing closed sheet");
    auto filled=create(@"lid",@"fillSurface",@"a",@{},@{@"loop":@YES});
    tracked(@[block,open,filled,knit]);
    check(abs([report(@"result")[@"volume"] doubleValue]-32000)<1e-5,"surface fill detects a planar loop");
    auto holes=op(@"holes",@"hole",@{@"d":@6,@"through":@1,@"positions":@1},@[@[@-20,@0],@[@20,@0]]);
    auto prior=tracked(@[block,holes]);NSMutableArray *refs=[NSMutableArray array];
    for(int i=0;i<[prior[@"bodies"][0][@"mesh"][@"ends"] count];i++)
        if(R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@10]})[@"diameter"])[refs addObject:face(i)];
    check(refs.count==2,"two distinct bore walls");
    for(NSString *type in @[@"repair",@"fill"]){
        auto repair=create(@"seal",@"heal",@"a",@{},@{@"faces":refs,@"method":type,@"merge":@YES});
        tracked(@[block,holes,repair]);
        check(abs(volume()-32000)<1e-5,[type isEqual:@"repair"]?"repair both bore walls in one operation":"fill four free circular loops and merge adjacent planes");
    }
    auto copy=create(@"lid",@"offsetSurface",@"a",@{@"t":@0},@{@"faces":@[top]});
    tracked(@[block,copy]);check(abs([report(@"lid")[@"area"] doubleValue]-3200)<1e-5 && abs(volume()-32000)<1e-5,"zero offset copies a face without consuming the solid");
    auto raised=create(@"lid",@"offsetSurface",@"a",@{@"t":@3},@{@"faces":@[top]});
    auto up=tracked(@[block,raised]);
    for(NSDictionary *q in up[@"bodies"])if([q[@"key"] isEqual:@"lid"])check(abs([q[@"mesh"][@"lo"][2] doubleValue]-13)<1.e-5,"positive face offset along outward normal");
    auto sheet=create(@"wall",@"planar",@"",@{@"w":@20,@"h":@10,@"z":@5},@{});
    sheet[@"sketchSource"]=@"source";
    auto base=op(@"source",@"sketch",@{@"w":@20,@"h":@10,@"z":@5});
    auto both=create(@"two",@"thicken",@"wall",@{@"thickness":@1.5},@{@"both":@YES});
    tracked(@[base,sheet,both]);
    check(abs([report(@"wall")[@"volume"] doubleValue]-600)<1.e-5,"1.5 mm each side gives a three millimetre plate");
    auto cut=create(@"groove",@"thickCut",@"wall",@{@"thickness":@1.5},@{@"both":@YES});
    cut[@"other"]=@"a";tracked(@[block,base,sheet,cut]);
    check(abs(volume()-31400)<1.e-5,"two sided thickened cut removes an exact slab");
    auto tube=op(@"wall",@"surface",@{@"profile":@1,@"d":@16,@"depth":@20});
    tracked(@[tube,both]);
    check(abs([report(@"wall")[@"volume"] doubleValue]-20*M_PI*48)<1.e-4,"cylindrical wall offset symmetrically to radii 6.5 and 9.5");
    tracked(@[block,base,sheet,cut]);
    auto gap=create(@"bad",@"knit",@"a",@{},@{@"bodies":@[@"a"],@"solid":@YES});
    check(rejected(@[block,open,gap]) && abs(volume()-31400)<1.e-5,"open sheet cannot be silently closed");
    check(rejected(@[block,open,create(@"bad",@"knit",@"a",@{},@{@"bodies":@[@"a",@"a"]})]),"duplicate surfaces are rejected");
    check(rejected(@[block,create(@"bad",@"heal",@"a",@{},@{@"method":@"remove",@"faces":@[top,top]})]),"duplicate delete-face reference rejected");
}
