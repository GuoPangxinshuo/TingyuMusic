// Offline-only film renderer. Nothing in this file runs while the app plays.
#include <metal_stdlib>
using namespace metal;
constant float PI2=6.28318530718;

struct Background {float4 position [[position]];float2 uv;};
vertex Background backdrop(uint i [[vertex_id]]) {
    float2 q=float2(float((i<<1)&2),float(i&2));
    return {float4(q.x*2-1,1-q.y*2,0.999,1),q};
}
float hash2(float2 p) {
    float3 p3=fract(p.xyx*float3(.1031,.103,.0973));
    p3+=dot(p3,p3.yzx+33.33);
    return fract((p3.x+p3.y)*p3.z);
}
float noise(float2 p) {
    float2 q=floor(p),t=fract(p);t=t*t*(3-2*t);
    return mix(mix(hash2(q),hash2(q+float2(1,0)),t.x),
               mix(hash2(q+float2(0,1)),hash2(q+1),t.x),t.y);
}
// Directional ocean swell. theta spans one complete loop, the integer
// temporal harmonics keep the shot continuous at the last-to-first edit.
float swell(thread float2& grad,float2 p,float2 k,float amplitude,float phase) {
    float c;float s=sincos(dot(p,k)-phase,c);
    grad+=k*(amplitude*c);
    return amplitude*s;
}
fragment float4 shore(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                      constant float &time [[buffer(0)]]) {
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float3 original=photo.sample(tex,uv).rgb;
    float y=uv.y-0.433-0.012*uv.x;
    if(y<=0.0) return float4(original,1);
    float t=PI2*time;
    float margin=smoothstep(0.0,.019,y);
    // Project the viewing ray onto the sea plane. Wave spacing contracts
    // with depth, and the shallows catch the reflected bank of clouds.
    float2 p=float2((uv.x-.5)*1.5,-.86)/max(.03,y+.028);
    float2 normal=float2(0.);
    float h=swell(normal,p,float2(.92,3.66),.042,t*7.);
    h+=swell(normal,p,float2(1.64,6.83),.021,t*10.+2.);
    h+=swell(normal,p,float2(-.85,5.22),.015,t*9.+1.);
    h+=swell(normal,p,float2(2.4,12.5),.009,t*14.);
    h+=swell(normal,p,float2(-3.6,18.6),.004,t*17.);
    h+=swell(normal,p,float2(5.1,31.),.002,t*22.+1.);
    float2 slope=normal*margin;
    // Smooth wet sand to the right, breaking wave crests on the left.
    float coast=.50-.44*pow(max(.001,uv.x),.68)+.01*cos(uv.x*23.0);
    float shallows=smoothstep(.02,.10,y)*(1.-smoothstep(coast-.07,coast+.03,y));
    float deep=1.-smoothstep(.09,.22,y);
    float breakers=max(deep,shallows);
    float light=dot(normalize(float3(-slope.x,1.0,-slope.y)),normalize(float3(-.28,.82,-.49)));
    float3 surface=original*(.80+.25*light);
    float2 ray=float2(uv.x+slope.x*.035,clamp(.866+.024*uv.x-uv.y+slope.y*.17,.02,.428));
    float3 reflection=photo.sample(tex,ray).rgb;
    float3 sea=mix(float3(.018,.123,.229),reflection*float3(.34,.60,.78),saturate(light*.65+normal.y*.43));
    surface=mix(surface,sea,.35*breakers*margin);
    float glint=pow(saturate(1.-abs(normal.y-.33)*3.6-abs(normal.x+.025)*3.),9.);
    float ripple=noise(p*float2(11.,16.)+float2(cos(12*t),sin(12*t)));
    float foam=smoothstep(.044,.089,h+.022*(ripple-.5))*smoothstep(.01,.06,y);
    float lace=smoothstep(.30,.86,ripple+.13*sin(p.x*7.-t*8.));
    // A second, shallow wave train shoals along the receding shore.
    float beach=coast-y + .016*sin(uv.x*9.+t*3.)+.0025*sin(uv.x*49.-t*6.);
    float wet=smoothstep(-.015,.035,beach);
    float swash=(1.-smoothstep(.001,.025,abs(beach)))*smoothstep(.085,.19,y);
    float fleck=noise(p*float2(42.,83.)+float2(sin(3.*t),cos(4.*t)));
    float wash=swash*(.08+.38*lace)*(.64+.24*cos(3.*t+.7))*(.16+.92*fleck)*smoothstep(.13,.25,uv.x);
    float3 tint=float3(.89,.955,1.);
    surface=mix(surface,tint,breakers*margin*foam*(.22+.53*lace)*(.22+.85*fleck));
    surface+=float3(1.,.99,.92)*(.53*glint*breakers+.025*light)*margin;
    surface=mix(surface,tint,wash);
    surface=mix(surface,reflection,.105*(1.-wet)*margin*(.68+normal.y));
    surface+=.04*(1.-wet)*slope.y;
    return float4(mix(original,surface,margin),1.);
}

struct Feather {float4 local;float4 color;};
struct Bird {float4 center;float4 angles;float4 feather;float4 value;};
struct Vary {float4 position [[position]];float4 tint;float reflected;};
float2 rotate2(float2 p,float angle) {
    float c;float s=sincos(angle,c);return float2(c*p.x-s*p.y,s*p.x+c*p.y);
}

vertex Vary flight(uint vi [[vertex_id]],uint instance [[instance_id]],
                   const device Feather *mesh [[buffer(0)]],const device Bird *flock [[buffer(1)]]) {
    Bird bird=flock[instance]; Feather f=mesh[vi];
    float3 p=f.local.xyz;
    float3 shade=f.color.xyz;
    float side=sign(p.z);
    float tip=abs(p.z),wing=f.local.w;
    if(wing>.5) {
        float arm=bird.feather.x,hand=bird.feather.y,fold=bird.feather.z;
        float a=clamp(tip-.054,0.,.295);
        float b=max(0.,tip-.349);
        float distal=smoothstep(.335,.80,tip);
        float bend=sin(arm)*a+sin(hand)*b;
        // Lift off a fixed shoulder, then sweep the wrist back on recovery.
        // Distal feathers flex under load, the trailing edge lags the wrist.
        p.x-=fold*b*.32+.052*b*abs(sin(hand));
        p.y+=bend+(.018+.031*fold)*distal*(p.x*3.-.65);
        p.z=side*(.054+cos(arm)*a+cos(hand)*b*(1.-.19*fold));
        float angle=mix(arm,hand,smoothstep(.27,.47,tip))+side*bird.angles.z;
        float under=smoothstep(-.14,.18,sin(angle)+.11*side*sin(bird.angles.y));
        float sky=.76+.21*cos(angle)-.045*under;
        float rim=f.color.r>.5?(1.-smoothstep(.0,.36,abs(p.x+.14)))*.042:0.;
        float shadeNear=side>0.?1.:.85;
        shade=mix(shade,float3(.85,.886,.934),under*.74*step(.48,shade.r));
        shade=shade*(sky*shadeNear)+rim;
    }
    p.zy=rotate2(p.zy,bird.angles.z);
    // Keep head attitude steadier than the tail.
    p.xy=rotate2(p.xy,bird.angles.x*(1.-.43*smoothstep(.11,.32,p.x)));
    p.xz=rotate2(p.xz,bird.angles.y);
    p.x*=bird.angles.w;
    float perspective=1./max(.80,1.-p.z*bird.center.z*.67);
    float2 q=bird.center.xy+float2(p.x,-1.50*p.y)*(bird.center.z*perspective);
    float z=bird.center.w-p.z*.007;
    float3 lit=mix(shade*float3(1.02,1.01,1.)*bird.value.x,float3(.55,.725,.91),bird.value.y);
    float alpha=1.;
    if(bird.value.z>.5) {
        q.y=bird.value.z-q.y;
        q.y+=.0045*sin(q.x*79.+bird.value.w*11.);
        q.x+=.003*sin(q.y*198.-bird.value.w*7.);
        z=.96-p.z*.006;
        alpha=smoothstep(.55,.73,q.y)*(.145+.055*sin(175.*q.y+bird.value.w*6.));
        lit=mix(lit,float3(.27,.54,.76),.25);
    }
    return {float4(q.x*2.-1.,1.-2.*q.y,z,1.),float4(lit,alpha),bird.value.z};
}
fragment float4 plumage(Vary in [[stage_in]]) {
    if(in.reflected>.5 && (fract(in.position.y*.392)<.21 || in.position.y<523.)) discard_fragment();
    return in.tint;
}
