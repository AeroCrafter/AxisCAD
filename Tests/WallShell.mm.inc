static void wallShellTests(){
    auto box=op(@"a",@"pad",@{@"w":@80,@"h":@40,@"depth":@12});
    auto cylinder=op(@"a",@"pad",@{@"profile":@1,@"d":@40,@"depth":@12});
    auto make=[](NSArray *picks,bool outside=false,double thickness=2){
        NSMutableDictionary *f=[op(@"shell",@"shell",@{@"t":@(thickness),@"outward":@(outside)}) mutableCopy];
        f[@"shellFaces"]=picks;return f;
    };
    for(bool round:{false,true}){
        auto stock=round?cylinder:box;
        NSArray *ends=build(@[stock])[0][@"mesh"][@"ends"];
        int upper=-1,lower=-1,sideWall=-1;
        for(int i=0;i<ends.count;i++){
            auto detail=R(@{@"action":@"info",@"id":@"a",@"face":@(i),@"point":@[@0,@0,@12]});
            NSArray *frame=detail[@"basis"];
            if(!frame && round && detail[@"diameter"])sideWall=i;
            if(!frame)continue;
            if(abs([frame[0] doubleValue]-40)<1e-5)sideWall=i;
            if(abs([frame[5] doubleValue])+abs([frame[8] doubleValue])>1e-6)continue;
            if(abs([frame[2] doubleValue]-12)<1e-6)upper=i;
            else if(abs([frame[2] doubleValue])<1e-6)lower=i;
        }
        check(upper>=0 && lower>=0 && sideWall>=0,round?"identify both caps and cylinder":"identify both caps and X wall of extruded plate");
        for(int local:{0,1})for(int n:{0,1,2})for(int side:{-1,1}){
            NSMutableArray *picks=[NSMutableArray array];
            if(n)[picks addObject:@{@"id":@"up",@"face":@(upper)}];
            if(n==2)[picks addObject:@{@"id":@"down",@"face":@(lower)}];
            if(local)[picks addObject:@{@"id":@"side",@"face":@(sideWall),@"thickness":@3}];
            auto shell=make(picks,side==1);
            double oldV=(round?400*M_PI:3200)*12;
            double area=round?pow(20+(2+local)*side,2)*M_PI:(80+(4+local)*side)*(40+side*4);
            double expected=abs(area*(12+(2-n)*2*side)-oldV);
            auto result=R(@{@"action":@"build",@"features":@[stock,shell],@"trackSelections":@YES});
            NSDictionary *mesh=result[@"bodies"][0][@"mesh"];
            NSString *msg=[NSString stringWithFormat:@"%@ shell, %d openings, %@, %@",round?@"round":@"box",n,side<0?@"inside":@"outside",local?@"different thickness":@"uniform"];
            check(abs(volume()-expected)<1e-4 && [mesh[@"solids"] intValue]==1 &&
                  [result[@"shapeLinks"][@"shell"] count]==picks.count &&
                  abs([mesh[@"hi"][2] doubleValue]-(12+(side>0 && n==0?2:0)))<1e-4,msg.UTF8String);
        }
    }
    auto top=@{@"id":@"top",@"face":@5};
    auto left=@{@"id":@"right",@"face":@1,@"thickness":@4};
    auto bottom=@{@"id":@"bottom",@"face":@4,@"thickness":@3};
    auto open=make(@[top,left,bottom]);
    auto result=R(@{@"action":@"build",@"features":@[box,open],@"trackSelections":@YES});
    double expected=80*40*12-74*36*9;
    check(abs(volume()-expected)<1e-5,"box, two independently thickened sides");
    open[@"shapeLinks"]=result[@"shapeLinks"][@"shell"];
    auto bigger=op(@"a",@"pad",@{@"w":@88,@"h":@40,@"depth":@16});
    R(@{@"action":@"build",@"features":@[bigger,open],@"trackSelections":@YES});
    expected=88*40*16-82*36*13;
    check(abs(volume()-expected)<1e-5,"three shell references follow changes in width and height");
    auto preview=R(@{@"action":@"shellPreview",@"feature":make(@[],true),@"before":@1});
    check(abs([preview[@"volume"] doubleValue]-(92*44*20-88*40*16))<1e-5 && abs(volume()-expected)<1e-5,
          "closed outward shell preview from pre-feature shape never mutates final body");
    auto bad=[&](NSDictionary *shell){
        auto failed=[engine request:@{@"action":@"build",@"features":@[box,shell],@"trackSelections":@YES}];
        return failed[@"error"]!=nil && abs(volume()-expected)<1e-5;
    };
    check(bad(make(@[top,@{@"id":@"other",@"face":@5,@"thickness":@2}])) &&
          bad(make(@[top,top])),"duplicated and remove-plus-thicken faces rejected");
    check(bad(make(@[@{@"id":@"left",@"face":@40}])) && bad(make(@[@{@"id":@"left",@"face":@1,@"thickness":@0}])),
          "missing reference and non-positive exception preserve last valid shell");
    check(bad(make(@[],false,6)) && bad(make(@[top],false,12)) && bad(make(@[top,@{@"id":@"floor",@"face":@4,@"thickness":@13}])),
          "collapsed closed cavity, floor through opening and oversized local wall rejected");
    NSMutableDictionary *missing=[open mutableCopy];missing[@"target"]=@"removed";
    check(bad(missing),"deleted source cannot redirect shell to another solid");
    auto legacy=op(@"shell",@"shell",@{@"face":@5,@"t":@2});
    build(@[box,legacy]);
    check(abs(volume()-11040)<1e-5,"legacy single-face inward shell remains readable");
}
