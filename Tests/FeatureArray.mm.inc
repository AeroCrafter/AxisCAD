static void featureArrayTests(){
    auto plate=op(@"a",@"pad",@{@"w":@100,@"h":@70,@"depth":@8});
    auto bore=op(@"bore",@"hole",@{@"x":@-30,@"y":@-16,@"through":@1,@"d":@6});
    auto member=@[@{@"id":@"bore",@"index":@1}];
    NSDictionary *x=@{@"axis":@0},*y=@{@"axis":@1},*z=@{@"axis":@2};
    auto make=[](bool linear,NSDictionary *parameters,NSDictionary *spec){
        NSMutableDictionary *r=[op(@"copies",linear?@"linear":@"radial",parameters) mutableCopy];r[@"arraySpec"]=spec;return r;
    };
    auto requireV=[](int n,double height=8){return abs(volume()-height*(7000-9*n*M_PI))<1.e-4;};
    auto tracked=[](NSArray *ops){return R(@{@"action":@"build",@"features":ops,@"trackSelections":@YES});};
    auto fail=[](NSArray *ops){
        double before=volume();
        return [engine request:@{@"action":@"build",@"features":ops,@"trackSelections":@YES}][@"error"] && abs(volume()-before)<1.e-6;
    };
    auto p=@{@"count":@4,@"spacing":@20,@"rows":@3,@"pitch":@16};
    auto grid=@{@"type":@"features",@"directions":@[x,y],@"second":@YES,@"members":member};
    auto a=make(true,p,grid);
    tracked(@[plate,bore,a]);
    check(requireV(12),"four by three driving hole array with both perpendicular directions");
    NSMutableDictionary *changed=[grid mutableCopy];
    changed[@"changes"]=@[@{@"i":@2,@"j":@1,@"skip":@YES},@{@"i":@1,@"j":@2,@"first":@3,@"second":@2}];
    auto edited=make(true,p,[changed copy]);
    auto preview=R(@{@"action":@"arrayPreview",@"feature":edited,@"before":@2});
    NSArray *marks=preview[@"mesh"][@"instanceMarkers"];
    bool skip=false,moved=false,onSurface=true;
    for(NSDictionary *mark in marks){
        onSurface&=abs([mark[@"base"][2] doubleValue])<1e-5 && abs([mark[@"tip"][2] doubleValue]-8)<1e-5;
        if([mark[@"skip"] boolValue])skip=[mark[@"i"] intValue]==2 && [mark[@"j"] intValue]==1;
        if([mark[@"i"] intValue]==1 && [mark[@"j"] intValue]==2){
            NSArray *q=mark[@"point"];
            moved=abs([q[0] doubleValue]+7)<1e-5 && abs([q[1] doubleValue]-18)<1e-5;
        }
    }
    check(marks.count==11 && moved && skip && requireV(12),"all nonseed instance markers, local shift, skipped station and preview isolation");
    check(marks.count && onSurface,"pattern handles use entry and exit surfaces rather than tool centre");
    tracked(@[plate,bore,edited]);check(requireV(11),"skipping one grid station leaves eleven physical bores");
    changed[@"geometry"]=@YES;tracked(@[plate,bore,make(true,p,changed)]);
    check(requireV(11),"geometry array and replayed tool occupy the same measured volume");
    changed[@"changes"]=@[];changed[@"seedOnly"]=@YES;
    tracked(@[plate,bore,make(true,p,changed)]);
    check(requireV(6),"second direction seed only makes an L shaped pattern");
    check(fail(@[plate,bore,make(true,@{@"count":@2,@"spacing":@20,@"pitch":@16,@"rows":@2},edited[@"arraySpec"])]),"out of range edit rejected");
    auto independent=@{@"type":@"bodies",@"directions":@[x,y],@"second":@YES,@"bodies":@[@"a"],
                       @"changes":@[@{@"i":@1,@"skip":@YES}]};
    auto stock=op(@"a",@"pad",@{@"w":@8,@"h":@6,@"depth":@3});
    NSArray *solids=build(@[stock,make(true,p,independent)]);
    NSMutableSet *identifiers=[NSMutableSet set];
    for(NSDictionary *r in solids)[identifiers addObject:r[@"key"]];
    check(solids.count==11 && ![identifiers containsObject:@"copies_1"] && [identifiers containsObject:@"copies_1r2"],
          "body array keeps station identities despite skipped cells");
    auto boss=op(@"bore",@"pad",@{@"profile":@1,@"x":@-30,@"y":@-16,@"z":@8,@"depth":@4,@"d":@6,@"merge":@1});
    tracked(@[plate,boss,a]);
    check(abs(volume()-(56000+12*4*9*M_PI))<1.e-4,"array merged additive bosses and join each to the support");
    auto board=tracked(@[plate,bore]);
    int wall=-1,side=-1;
    for(int i=0;i<[board[@"bodies"][0][@"mesh"][@"ends"] count];i++){
        auto q=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@8]});
        if(q[@"diameter"])wall=i;
        if(q[@"basis"] && abs([q[@"basis"][0] doubleValue]-50)<1.e-6)side=i;
    }
    auto sel=@{@"type":@"faces",@"directions":@[@{@"body":@"a",@"face":@(side),@"id":@"dir"}],
               @"faces":@[@{@"id":@"pick",@"face":@(wall)}]};
    auto only=tracked(@[plate,bore,make(true,p,sel)]);
    check(requireV(4) && [only[@"shapeLinks"][@"copies"] count]==2,"repeat a cylindrical face using the normal of a selected side wall");
    auto raw=@{@"type":@"features",@"members":member,@"directions":@[x]};
    NSMutableDictionary *orphan=[raw mutableCopy];
    orphan[@"changes"]=@[@{@"i":@1,@"second":@2}];
    check(fail(@[plate,bore,make(true,p,orphan)]),"hidden second axis offset cannot leak into the main pitch");
    check(fail(@[plate,bore,make(true,@{@"count":@5,@"spacing":@30},raw)]),"array with missed cutters preserves the last part");
    auto failed=[engine request:@{@"action":@"arrayPreview",@"feature":make(true,@{@"count":@5,@"spacing":@30},raw),@"before":@2}];
    check(failed[@"error"] && [failed[@"mesh"][@"instanceMarkers"] count]==4,"invalid cut preview retains selectable stations");
    auto start=op(@"bore",@"hole",@{@"x":@23,@"d":@6,@"through":@1});
    auto radial=@{@"type":@"features",@"members":member,@"directions":@[z],@"equal":@YES};
    tracked(@[plate,start,make(false,@{@"count":@6,@"angle":@360},radial)]);
    check(requireV(6),"circular equal spacing omits duplicate at 360 degrees");
    tracked(@[plate,start,make(false,@{@"count":@3,@"angle":@120},radial)]);
    check(requireV(3),"equal angular stations include partial arc endpoints");
    NSMutableDictionary *angles=[radial mutableCopy];angles[@"equal"]=@NO;angles[@"second"]=@YES;
    auto two=make(false,@{@"count":@3,@"angle":@45,@"rows":@4,@"angle2":@30},angles);
    tracked(@[plate,start,two]);check(requireV(6),"circular pitch in two directions with different counts");
    angles[@"symmetric"]=@YES;
    tracked(@[plate,start,make(false,@{@"count":@3,@"angle":@45},angles)]);
    check(requireV(5),"symmetric circular pitch shares the original seed");
    check(fail(@[plate,start,make(false,@{@"count":@3,@"angle":@90},angles)]),"reject a duplicate opposite station");
    auto centered=op(@"bore",@"hole",@{@"x":@0,@"y":@0,@"d":@6,@"through":@1});
    auto pair=tracked(@[plate,centered]);
    int top=-1;
    for(int i=0;i<[pair[@"bodies"][0][@"mesh"][@"ends"] count];i++){
        auto q=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@8]});
        if(q[@"basis"] && abs([q[@"basis"][2] doubleValue]-8)<1.e-6)top=i;
    }
    auto edge=R(@{@"action":@"nearest",@"id":@"a",@"face":@(top),@"point":@[@0,@-35,@8]});
    auto guide=@{@"type":@"features",@"directions":@[@{@"body":@"a",@"edge":edge[@"index"],@"id":@"line"}],@"members":member};
    auto guided=make(true,@{@"count":@4,@"spacing":@14},guide);
    auto linked=tracked(@[plate,centered,guided]);
    check(requireV(4) && linked[@"shapeLinks"][@"copies"][@"arrayAxis.line"],"linear hole series on a selected straight edge");
    auto thicker=op(@"a",@"pad",@{@"w":@100,@"h":@70,@"depth":@17});
    tracked(@[thicker,centered,guided]);
    check(requireV(4,17),"all patterned through holes cross thicker stock");
    auto shifted=op(@"a",@"pad",@{@"profile":@1,@"x":@3,@"y":@-6,@"d":@72,@"depth":@8});
    auto hole=op(@"bore",@"hole",@{@"x":@23,@"y":@-6,@"d":@6,@"through":@1});
    auto circle=tracked(@[shifted,hole]);
    int surface=-1;
    for(int i=0;i<[circle[@"bodies"][0][@"mesh"][@"ends"] count];i++)
        if([R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@8]})[@"diameter"] doubleValue]>70)surface=i;
    auto axis=@{@"id":@"axis",@"body":@"a",@"face":@(surface)};
    auto circleSpec=@{@"type":@"features",@"directions":@[axis],@"members":member,@"equal":@YES};
    auto last=tracked(@[shifted,hole,make(false,@{@"count":@8,@"angle":@360},circleSpec)]);
    check(abs(volume()-8*M_PI*(1296-72))<1e-4 && last[@"shapeLinks"][@"copies"][@"arrayAxis.axis"],
          "cylinder-driven circular array rotates about a translated axis");
}
