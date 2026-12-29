// Small dense, damped least squares. Residuals in mm, directions scaled by a reference length.
// Count instantaneous mobility from the Jacobian at the accepted solution.
#include <numeric>
#include <set>
namespace solve {
using Vec=std::vector<double>;
using Mat=std::vector<Vec>;
struct Report {Vec x;int rank=0,rows=0,iterations=0;double residual=0.;};
static double norm2(const Vec&v){return inner_product(v.begin(),v.end(),v.begin(),0.);}
static double largest(const Vec&v){double e=0;for(double x:v){need(isfinite(x),"约束产生非有限数值");e=max(e,abs(x));}return e;}
static int rank(Mat a){
    if(a.empty())return 0;
    int r=0;
    for(int j=0;j<int(a[0].size())&&r<int(a.size());j++){
        int k=r;
        for(int i=r+1;i<int(a.size());i++)if(abs(a[i][j])>abs(a[k][j]))k=i;
        if(abs(a[k][j])<2e-6)continue;
        swap(a[k],a[r]);
        for(int i=r+1;i<int(a.size());i++){
            double f=a[i][j]/a[r][j];
            for(int l=j;l<int(a[0].size());l++)a[i][l]-=f*a[r][l];
        }
        r++;
    }
    return r;
}
static Vec linear(Mat a,Vec b){
    int n=int(b.size());
    for(int j=0;j<n;j++){
        int pivot=j;
        for(int k=j+1;k<n;k++)if(abs(a[k][j])>abs(a[pivot][j]))pivot=k;
        swap(a[pivot],a[j]);swap(b[pivot],b[j]);
        need(abs(a[j][j])>1.e-20,"约束矩阵奇异");
        for(int k=j+1;k<n;k++){
            double f=a[k][j]/a[j][j];
            if(!f)continue;
            for(int r=j+1;r<n;r++)a[k][r]-=f*a[j][r];
            b[k]-=f*b[j];
        }
    }
    for(int j=n-1;j>=0;--j){
        for(int k=j+1;k<n;k++)b[j]-=a[j][k]*b[k];
        b[j]/=a[j][j];
    }
    return b;
}
template<class F> static Report leastSquares(Vec x,F calc){
    int n=int(x.size());need(n<=240,"单次求解上限为 240 个变量，请拆分草图或子装配");
    double lambda=.00001;
    Report s;
    for(int it=0;it<=90;it++){
        Vec r=calc(x);int m=int(r.size());need(m<=1200,"约束过多，请分组");
        double err=largest(r);double obj=norm2(r);
        Mat jac(m,Vec(n));auto tmp=x;
        for(int j=0;j<n;j++){
            double delta=2e-6*max(1.,abs(x[j]));tmp[j]=x[j]+delta;auto hi=calc(tmp);
            tmp[j]=x[j]-delta;auto lo=calc(tmp);tmp[j]=x[j];
            for(int i=0;i<m;i++)jac[i][j]=(hi[i]-lo[i])/(2*delta);
        }
        s={x,0,m,it,err};
        if(err<2e-7 || it==90 || n==0){s.rank=rank(jac);return s;}
        Mat A(n,Vec(n));Vec rhs(n);
        for(int i=0;i<m;i++)for(int j=0;j<n;j++)if(jac[i][j]!=0){
            rhs[j]-=jac[i][j]*r[i];for(int k=0;k<n;k++)A[j][k]+=jac[i][j]*jac[i][k];
        }
        for(int j=0;j<n;j++)A[j][j]+=lambda*(1+abs(A[j][j]));
        auto dx=linear(A,rhs);auto candidate=x;for(int j=0;j<n;j++)candidate[j]+=dx[j];
        Vec test=calc(candidate);
        if(norm2(test)<obj){
            x=std::move(candidate);lambda=max(1.e-12,lambda*.3);
        }else{lambda*=12;if(lambda>1.e12){s.rank=rank(jac);return s;}}
    }
    return s;
}
static D stats(const Report&s){
    return @{@"dof":@(int(s.x.size())-s.rank),@"rank":@(s.rank),@"rows":@(s.rows),@"residual":@(s.residual),@"iterations":@(s.iterations)};
}
struct Relation{int type,a,b,c,d;double goal,aux;};
static D sketch(D f){
    Vec raw;vector<Relation>rels;
    NSArray *points=f[@"points"];
    for(NSArray *p in points){need(p.count>=2,"控制点坐标缺失");raw.push_back([p[0] doubleValue]);raw.push_back([p[1] doubleValue]);}
    int N=int(raw.size()/2);
    for(D c in f[@"relations"]){
        auto idx=[&](NSString*k)->int{int i=int(val(c,k));need(i>=0&&i<N,"约束指向已删除的控制点");return 2*i;};
        Relation rel{int(val(c,@"type")),idx(@"a"),idx(@"b"),idx(@"c"),idx(@"d"),val(c,@"goal"),val(c,@"aux")};
        need(rel.type>=0&&rel.type<=22,"未知约束");
        // Select the nearest signed angular branch once, not again at each
        // Jacobian sample. The residual has unit slope at 0 and 90 degrees.
        if(rel.type==7 || rel.type==8 || rel.type==16){
            double u=raw[rel.b]-raw[rel.a],v=raw[rel.b+1]-raw[rel.a+1];
            double i=raw[rel.d]-raw[rel.c],j=raw[rel.d+1]-raw[rel.c+1];
            rel.aux=rel.type==8 ? (u*j-v*i<0?-M_PI/2:M_PI/2):(u*i+v*j<0?M_PI:0.);
        }
        rels.push_back(rel);
    }
    auto fn=[&](const Vec&x){
        Vec r;
        for(auto&l:rels){
            int a=l.a,b=l.b,c=l.c,d=l.d;
            double u=x[b]-x[a],v=x[b+1]-x[a+1],i=x[d]-x[c],j=x[d+1]-x[c+1];
            double h=hypot(u,v),k=hypot(i,j),g=l.goal;
            double den=max(1e-12,h*k),dot=(u*i+v*j)/den,cross=(u*j-v*i)/den;
            switch(l.type){
            case 0:r.push_back(x[a]-g);r.push_back(x[a+1]-l.aux);break; // anchor
            case 1:r.push_back(v);break;
            case 2:r.push_back(u);break;
            case 3:r.push_back(h-g);break;
            case 4:r.push_back(u-g);break;
            case 5:r.push_back(v-g);break;
            case 6:r.push_back(h-k);break;
            case 7:case 8:r.push_back(10*remainder(atan2(cross,dot)-l.aux,2*M_PI));break;
            case 9:r.push_back(10*(dot-cos(g*M_PI/180)));r.push_back(10*(cross-sin(g*M_PI/180)));break;
            case 10:r.push_back(u);r.push_back(v);break; // coincident
            case 11:r.push_back(x[a]-(x[b]+x[c])/2);r.push_back(x[a+1]-(x[b+1]+x[c+1])/2);break;
            case 12:r.push_back(x[a]+x[b]-2*g);r.push_back(v);break;
            case 13:r.push_back(x[a+1]+x[b+1]-2*g);r.push_back(u);break;
            case 14:r.push_back(x[a]-g);break;
            case 15:r.push_back(x[a+1]-g);break;
            case 16: // infinite lines AB and CD are collinear
                r.push_back(10*remainder(atan2(cross,dot)-l.aux,2*M_PI));
                r.push_back(((x[c]-x[a])*v-(x[c+1]-x[a+1])*u)/max(1e-12,h));break;
            case 17: // C lies on AB
                r.push_back(((x[c]-x[a])*v-(x[c+1]-x[a+1])*u)/max(1e-12,h));break;
            case 18: // C lies on the circle of center A through B
                r.push_back(hypot(x[c]-x[a],x[c+1]-x[a+1])-h);break;
            case 19: // preserve side of tangency while solving
                r.push_back(((x[c]-x[a])*v-(x[c+1]-x[a+1])*u)/max(1e-12,h)-g*k);break;
            case 20: // external, or internal with larger circle first
                r.push_back(hypot(x[c]-x[a],x[c+1]-x[a+1])-h-g*k);break;
            case 21: // point pair reflected about line CD
                r.push_back(((x[a]+x[b]-2*x[c])*j-(x[a+1]+x[b+1]-2*x[c+1])*i)/max(1e-12,k));
                r.push_back((u*i+v*j)/max(1e-12,k));break;
            case 22: // signed distance from C to line AB
                r.push_back(((x[c]-x[a])*v-(x[c+1]-x[a+1])*u)/max(1e-12,h)-g);break;
            }
        }
        return r;
    };
    Report s=leastSquares(raw,fn);
    if(s.residual>=1.e-5)throw runtime_error("草图约束不相容，最大残差 "+to_string(s.residual)+"。请修改标注或删除冲突项");
    for(auto&l:rels)if(l.type==7||l.type==8||l.type==9||l.type==16||l.type==19||l.type==20){
        need(hypot(s.x[l.a]-s.x[l.b],s.x[l.a+1]-s.x[l.b+1])>.0001&&hypot(s.x[l.c]-s.x[l.d],s.x[l.c+1]-s.x[l.d+1])>.0001,"方向约束不能作用于零长线段");
    }
    for(auto&l:rels){
        if(l.type==17||l.type==18||l.type==22)
            need(hypot(s.x[l.a]-s.x[l.b],s.x[l.a+1]-s.x[l.b+1])>1.e-6,"约束引用的直线或半径不能为零");
        if(l.type==21)need(hypot(s.x[l.d]-s.x[l.c],s.x[l.d+1]-s.x[l.c+1])>1.e-6,"对称轴长度不能为零");
    }
    NSMutableArray*result=[NSMutableArray array];
    for(int i=0;i<N;i++){
        NSMutableArray*a=[points[i] mutableCopy];a[0]=@(s.x[2*i]);a[1]=@(s.x[2*i+1]);[result addObject:a];
    }
    return @{@"points":result,@"status":stats(s)};
}
struct Anchor {P o;V n;bool cylinder;};
static Anchor anchor(const Shape&s,int face){
    auto f=TopoDS::Face(at(s,TopAbs_FACE,face));
    BRepAdaptor_Surface a(f);
    if(a.GetType()==GeomAbs_Cylinder){auto c=a.Cylinder();return {c.Location(),V(c.Axis().Direction()),true};}
    need(a.GetType()==GeomAbs_Plane,"请选择平面或圆柱面");
    auto pl=a.Plane();V dir(pl.Axis().Direction());
    if(f.Orientation()==TopAbs_REVERSED)dir.Reverse();
    GProp_GProps g;BRepGProp::SurfaceProperties(f,g);return {g.CentreOfMass(),dir,false};
}
struct Pair{string i,j;Anchor a,b;int type;double dir,gap,angle;};
static gp_Trsf pose(const Vec&x,int k,P center){
    gp_Trsf t;if(k<0)return t;
    V omega(x[k+3]/20,x[k+4]/20,x[k+5]/20);
    double a=omega.Magnitude();
    if(a>1.e-10)t.SetRotation(gp_Ax1(center,omega),a);
    gp_Trsf dt;dt.SetTranslation(V(x[k],x[k+1],x[k+2]));return dt*t;
}
static D assembly(Model&m,NSArray*features,NSDictionary*locks){
    set<string> fixed,done;
    for(NSString*key in locks){
        string id=str(key);
        if(!m.count(id))continue; // a feature can be suppressed in this configuration
        NSArray*values=locks[key];
        fixed.insert(id);
        m.at(id).s=placed(m.at(id).s,values);
    }
    vector<NSDictionary*> links;
    for(D f in features)if([f[@"kind"] isEqual:@"mate"]&&![f[@"skip"] boolValue])links.push_back(f);
    if(links.empty())return @{};
    map<string,set<string>> graph;
    for(D f:links){
        string i=str(f[@"target"]),j=str(f[@"other"]);
        need(i!=j,"不能将一个实体与自身配合");get(m,i);get(m,j);
        graph[i].insert(j);graph[j].insert(i);
        if(val(f[@"p"],@"pin")==1)fixed.insert(j);
    }
    for(auto it=fixed.begin();it!=fixed.end();){
        if(graph.count(*it))++it;else it=fixed.erase(it);
    }
    // Each disconnected mechanism needs one ground body.
    for(D f:links){
        string root=str(f[@"other"]);if(done.count(root))continue;
        bool anchored=false;vector<string> nodes{root};
        while(!nodes.empty()){
            string k=nodes.back();nodes.pop_back();if(done.count(k))continue;
            done.insert(k);anchored|=fixed.count(k)>0;
            for(auto&n:graph[k])nodes.push_back(n);
        }
        if(!anchored)fixed.insert(root);
    }
    // A rigid initial alignment avoids the stationary point at antiparallel normals.
    set<string> known=fixed;
    for(size_t step=0;step<graph.size();step++){
        size_t size=known.size();
        for(D f:links){
            string i=str(f[@"target"]),j=str(f[@"other"]);D p=f[@"p"];
            if(known.count(i)||!known.count(j))continue;
            if(val(p,@"mode")==0)m[i].s=mate(m[i].s,m[j].s,p);
            known.insert(i);
        }
        if(size==known.size())break;
    }
    vector<Pair> pairs;
    map<string,int> index;map<string,P> centers;
    Vec raw;
    for(auto &[key,n]:graph){
        index[key]=fixed.count(key)?-1:int(raw.size());
        if(index[key]>=0)raw.resize(raw.size()+6);
        auto b=boxOf(m.at(key).s);centers[key]=b.CornerMin().Translated(.5*V(b.CornerMin(),b.CornerMax()));
    }
    for(D f:links){
        string i=str(f[@"target"]),j=str(f[@"other"]);D p=f[@"p"];
        Anchor a=anchor(m[i].s,int(val(p,@"face",-1))),b=anchor(m[j].s,int(val(p,@"ref",-1)));
        int mode=val(p,@"mode");need(mode>=0&&mode<=4,"未知配合方式");
        if(mode==0)need(a.cylinder==b.cylinder,"贴合需两个平面或两个圆柱面");
        double dir=mode==0&&!a.cylinder?-1:(a.n.Dot(b.n)<0?-1:1);
        if(val(p,@"flip")&&mode==0&&!a.cylinder)dir*=-1;
        if(a.cylinder && mode==0)dir=a.n.Dot(b.n)<0?-1:1;
        pairs.push_back({i,j,a,b,mode,dir,val(p,@"gap"),val(p,@"angle",90)*M_PI/180.});
    }
    auto fn=[&](const Vec&x){
        map<string,gp_Trsf> poses;for(auto &[id,k]:index)poses[id]=pose(x,k,centers[id]);
        Vec r;
        auto add=[&](V v){r.push_back(v.X());r.push_back(v.Y());r.push_back(v.Z());};
        for(auto &pair:pairs){
            const auto&t=poses[pair.i],&u=poses[pair.j];
            V a=pair.a.n.Transformed(t),b=pair.b.n.Transformed(u);
            V dr(pair.b.o.Transformed(u),pair.a.o.Transformed(t));
            switch(pair.type){
            case 0:
                add(20.*(a-pair.dir*b));
                if(pair.a.cylinder){
                    add(dr.Crossed(b)); // free axial translation and free rotation
                }else r.push_back(dr.Dot(b)-pair.gap);
                break;
            case 1:add(20.*(a-pair.dir*b));break;
            case 2:r.push_back(20*a.Dot(b));break;
            case 3:r.push_back(20*(a.Dot(b)-cos(pair.angle)));break;
            case 4:r.push_back(dr.Magnitude()-abs(pair.gap));break;
            }
        }
        return r;
    };
    // Give perpendicular and angle mates a nonzero derivative at parallel starting poses.
    for(auto&p:pairs)if((p.type==2||p.type==3)&&abs(p.a.n.Dot(p.b.n))>.999999){
        int k=index[p.i]>=0?index[p.i]:index[p.j];
        if(k>=0){raw[k+3]+=.011;raw[k+4]-=.029;raw[k+5]+=.047;}
    }
    Report s=leastSquares(raw,fn);
    if(s.residual>=1.e-5)throw runtime_error("配合冲突或未收敛，最大等效残差 "+to_string(s.residual)+"。上一次有效装配已保留");
    for(auto&[key,k]:index)if(k>=0&&norm2(s.x)>1.e-18)m[key].s=BRepBuilderAPI_Transform(m[key].s,pose(s.x,k,centers[key]),false).Shape();
    return @{@"stats":stats(s),@"bodies":@(graph.size()),@"mates":@(links.size()),@"fixed":@(fixed.size())};
}
}
