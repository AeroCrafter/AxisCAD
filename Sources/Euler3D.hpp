// 3D inviscid, ideal-gas finite-volume solver in nondimensional variables.
// Conservative update and HLLC flux. Unresolved corners are staircase slip walls.
#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <vector>
#include <stdexcept>
#include <atomic>
namespace gas {
using namespace std;
constexpr double gammaGas=1.4,gm=gammaGas-1;
struct U {
    double q[5]={};
    double& operator[](int i){return q[i];}
    double operator[](int i)const{return q[i];}
    U operator+(U b)const{for(int i=0;i<5;i++)b[i]+=q[i];return b;}
    U operator-(U b)const{U a=*this;for(int i=0;i<5;i++)a[i]-=b[i];return a;}
    U operator*(double x)const{U a=*this;for(double &v:a.q)v*=x;return a;}
};
struct Primitive {double d,u[3],p,c;};
inline U state(double d,double a,double b,double c,double p){
    return U{{d,d*a,d*b,d*c,p/gm+.5*d*(a*a+b*b+c*c)}};
}
inline Primitive primitive(const U&s){
    double d=s[0];double p=gm*(s[4]-.5*(s[1]*s[1]+s[2]*s[2]+s[3]*s[3])/d);
    if(!(d>1e-8 && p>1e-9 && p<1e5 && d<1e5))throw runtime_error("流场密度或压力异常，已停止。请减小 CFL 或降低马赫数。");
    return {d,{s[1]/d,s[2]/d,s[3]/d},p,sqrt(gammaGas*p/d)};
}
inline U physical(const U&q,const Primitive&p,int k){
    auto f=q*p.u[k];f[1+k]+=p.p;f[4]+=p.p*p.u[k];return f;
}
inline U flux(const U&l,const Primitive&a,const U&r,const Primitive&b,int k){
    const double u=a.u[k],v=b.u[k];
    const double lo=min(u-a.c,v-b.c),hi=max(u+a.c,v+b.c);
    if(lo>=0)return physical(l,a,k);
    if(hi<=0)return physical(r,b,k);
    const double al=a.d*(lo-u),ar=b.d*(hi-v);
    const double star=(b.p-a.p+al*u-ar*v)/(al-ar);
    if(star<=lo+1e-10||star>=hi-1e-10||a.p+al*(star-u)<1e-8)
        return (physical(l,a,k)*hi-physical(r,b,k)*lo+(r-l)*(lo*hi))*(1./(hi-lo));
    const U&x=star>=0?l:r;const Primitive&q=star>=0?a:b;
    const double S=star>=0?lo:hi,w=q.u[k],beta=(S-w)/(S-star);
    U y=x*beta;
    y[k+1]=y[0]*star;
    y[4]=y[0]*(x[4]/q.d+(star-w)*(star+q.p/(q.d*(S-w))));
    return physical(x,q,k)+(y-x)*S;
}
inline U wall(const U&x,const Primitive&p,int k,bool lowSide){
    // Reflect the normal momentum to impose zero mass and energy transfer.
    U r=x;r[1+k]=-r[1+k];Primitive q=p;q.u[k]=-q.u[k];
    U f=lowSide?flux(r,q,x,p,k):flux(x,p,r,q,k);
    U w;w[1+k]=f[1+k];return w;
}
struct Grid{
    int nx,ny,nz,n;
    vector<U> u,du;vector<Primitive>w;
    vector<unsigned char> mask;
    vector<double> residual;
    double dt=0,time=0,dx=1;
    U inlet;double origin[3]={};
    Grid(int x,int y,int z,double mach):nx(x),ny(y),nz(z),n(x*y*z),u(n),du(n),w(n),mask(n),inlet(state(1,mach,0,0,1/gammaGas)){
        fill(u.begin(),u.end(),inlet);
    }
    int index(int i,int j,int k)const{return i+nx*(j+ny*k);}
    void run(int steps,double cfl,atomic_bool*stop=nullptr){
        const auto ref=primitive(inlet);
        const int stride[3]={1,nx,nx*ny};
        const int dim[3]={nx,ny,nz};
        for(int iteration=0;iteration<steps;iteration++){
            if(stop && stop->load())throw runtime_error("计算已取消");
            double vmax=0,err=0,scale=0;
            for(int i=0;i<n;i++){
                if(mask[i])continue;
                w[i]=primitive(u[i]);du[i]=U{};
                const auto&p=w[i];
                vmax=max(vmax,abs(p.u[0])+abs(p.u[1])+abs(p.u[2])+3*p.c);
            }
            if(!(vmax>0))throw runtime_error("没有流体网格");
            dt=cfl*dx/vmax;
            for(int z=0;z<nz;z++)for(int y=0;y<ny;y++)for(int x=0;x<nx;x++){
                int i=index(x,y,z);if(mask[i])continue;
                const int coord[]={x,y,z};
                for(int k=0;k<3;k++){
                    if(coord[k]==0)du[i]=du[i]+flux(inlet,ref,u[i],w[i],k);
                    else if(mask[i-stride[k]])du[i]=du[i]+wall(u[i],w[i],k,true);
                    if(coord[k]+1==dim[k]){
                        du[i]=du[i]-(k==0?physical(u[i],w[i],k):flux(u[i],w[i],inlet,ref,k));
                    }else{
                        int j=i+stride[k];
                        if(mask[j])du[i]=du[i]-wall(u[i],w[i],k,false);
                        else{
                            U f=flux(u[i],w[i],u[j],w[j],k);
                            du[i]=du[i]-f;du[j]=du[j]+f;
                        }
                    }
                }
            }
            for(int i=0;i<n;i++)if(!mask[i]){
                auto dq=du[i]*(dt/dx);
                for(int k=0;k<5;k++){err+=abs(dq[k]);scale+=abs(u[i][k]);}
                u[i]=u[i]+dq;
            }
            residual.push_back(err/max(scale,1.e-20));time+=dt;
        }
        for(int i=0;i<n;i++)if(!mask[i])w[i]=primitive(u[i]);
    }
};
// Analytical ideal-gas Riemann solution to the classical Sod data, discontinuity at x=0.5.
inline double sodRho(double xi){
    const double a=sqrt(1.4),p=.303130178050647,u=.92745262004895;
    double leftStar=pow(p,1./1.4),aStar=a*pow(p,gm/(2*gammaGas)),b=gm/(gammaGas+1);
    if(xi<-a)return 1.;
    if(xi<u-aStar)return pow(2./(gammaGas+1)*(1.-.5*gm*xi/a),2./gm);
    if(xi<u)return leftStar;
    if(xi<sqrt((p+.1*b)/(.125*(1.-b))))return .125*(p/.1+b)/(b*p/.1+1);
    return .125;
}
inline double sodTest(int n){
    vector<U> u(n),d(n);vector<Primitive>w(n);
    for(int i=0;i<n;i++)u[i]=i<n/2?state(1,0,0,0,1):state(.125,0,0,0,.1);
    double t=0;
    while(t<.2){
        double maxspeed=0;
        for(int i=0;i<n;i++){w[i]=primitive(u[i]);maxspeed=max(maxspeed,w[i].c+abs(w[i].u[0]));d[i]=U{};}
        const double dt=min(.2-t,.72/(n*maxspeed));
        d.front()=physical(u.front(),w.front(),0);d.back()=physical(u.back(),w.back(),0)*-1;
        for(int i=1;i<n;i++){
            U f=flux(u[i-1],w[i-1],u[i],w[i],0);d[i-1]=d[i-1]-f;d[i]=d[i]+f;
        }
        for(int i=0;i<n;i++)u[i]=u[i]+d[i]*(dt*n);
        t+=dt;
    }
    double e=0;for(int i=0;i<n;i++)e+=abs(u[i][0]-sodRho(((i+.5)/n-.5)/.2));return e/n;
}
}
