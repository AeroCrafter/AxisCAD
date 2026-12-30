// Location-only OCCT instances have the same topology and triangle order.
// A cache lives for one successful rebuild only. Never re-use a float stream as
// the input for another transformation, or change the exact shapes used by CAD.
struct MeshInstances{
    struct Source{ Shape shape; D mesh; };
    unordered_map<const void*,Source> sources;
    void remember(const Shape &s,D mesh){
        sources.try_emplace(s.TShape().get(),Source{s,mesh});
    }
    D find(const Shape &s)const{
        auto found=sources.find(s.TShape().get());
        if(found==sources.end())return nil;
        const Source &base=found->second;
        if(!base.shape.IsPartner(s) || base.shape.Orientation()!=s.Orientation())return nil;
        if(base.shape.IsEqual(s))return base.mesh;
        auto t=s.Location().Transformation()*base.shape.Location().Transformation().Inverted();
        if(t.IsNegative() || abs(t.ScaleFactor()-1)>1.e-12)return nil;
        // In large world coordinates a float stream loses sub-millimetre
        // precision. Fall back to direct double-precision tessellation there.
        P lo=point(base.mesh[@"lo"]),hi=point(base.mesh[@"hi"]);
        if(lo.Distance(P(0,0,0))>8192 || hi.Distance(P(0,0,0))>8192)return nil;
        const auto &m=t.VectorialPart();
        bool translation=true;
        for(int i=1;i<=3;i++)for(int j=1;j<=3;j++)if(m.Value(i,j)!=(i==j?1.:0.))translation=false;
        auto transform=[&](NSData *bytes,bool directions)->NSData*{
            if(directions && translation)return bytes;
            auto *dest=[NSMutableData dataWithLength:bytes.length];
            const float *src=static_cast<const float *>(bytes.bytes);
            float *out=static_cast<float *>(dest.mutableBytes);
            const gp_XYZ d=directions?gp_XYZ(0,0,0):t.TranslationPart();
            for(NSUInteger i=0;i<bytes.length/sizeof(float);i+=3){
                gp_XYZ v(src[i],src[i+1],src[i+2]);
                if(!translation)v.Multiply(m);
                v.Add(d);out[i]=v.X();out[i+1]=v.Y();out[i+2]=v.Z();
            }
            return dest;
        };
        if(translation){lo.Transform(t);hi.Transform(t);}
        else{auto box=boxOf(s);lo=box.CornerMin();hi=box.CornerMax();}
        return @{@"verts":transform(base.mesh[@"verts"],false),@"lines":transform(base.mesh[@"lines"],false),
                 @"normals":transform(base.mesh[@"normals"],true),@"ends":base.mesh[@"ends"],
                 @"faceEdges":base.mesh[@"faceEdges"],@"edgeEnds":base.mesh[@"edgeEnds"],
                 @"lo":vec(lo),@"hi":vec(hi),@"solids":base.mesh[@"solids"]};
    }
};
