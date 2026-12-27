// The display, the isolated preview and the movie export use the same
// program. There is no dependence on an Xcode-only shader build step.
import Foundation
enum WallShader {
    static let source="""
    #include <metal_stdlib>
    using namespace metal;

    struct Tile {
        float4 rect;         // centre and size, in points
        float4 canvas;       // viewport, display scale, jacket opacity
        float4 tint;         // light direction, focus, level of detail
        float4 badges;       // status, heart, selected/playing ring, hover
        float4 paper;        // catalog only, opaque, button scale, tint texture
        float4 crop;         // image UV scale and translation
    };
    struct Vertex {
        float4 position [[position]];
        float2 p;
        float2 edge;
        float4 tint [[flat]];
        float4 badges [[flat]];
        float4 paper [[flat]];
        float4 crop [[flat]];
        float4 screen [[flat]];
    };

    vertex Vertex jacketVertex(uint id [[vertex_id]], constant Tile &t [[buffer(0)]]) {
        // Include the transparent area for the shadow. Avoid a separate
        // blur pass or a private intermediate surface for each record.
        float2 uv=float2(float(id&1),float((id>>1)&1));
        float2 local=(uv-0.5)*1.18;
        float2 point=t.rect.xy+local*t.rect.zw;
        Vertex v;
        v.position=float4(point/t.canvas.xy*float2(2,-2)+float2(-1,1),0,1);
        v.p=local*256.0+128.0;
        v.edge=point;
        v.tint=t.tint;
        v.badges=t.badges;
        v.paper=t.paper;
        v.crop=t.crop;
        float px=256.0/max(1.0,min(t.rect.z,t.rect.w)*t.canvas.z);
        v.screen=float4(t.canvas.xy,px,t.canvas.w);
        return v;
    }
    constexpr sampler linearTex(coord::normalized, address::clamp_to_edge, filter::linear);
    inline float boxDistance(float2 v,float2 halfSize,float radius) {
        float2 d=abs(v)-halfSize+radius;
        return length(max(d,0.0))+min(max(d.x,d.y),0.0)-radius;
    }
    inline float maskAt(float d,float px) {
        return saturate(0.5-d/px);
    }
    inline float textCoverage(texture2d<float> text,float2 p,float y,float zoom,float band) {
        float2 st=(p-float2(128,y))/(float2(212,29)*zoom)+0.5;
        if (any(st<0.0) || any(st>=1.0)) return 0.0;
        return text.sample(linearTex,float2(st.x,(st.y+band)*0.5)).r;
    }
    inline float3 chip(float3 base,texture2d<float> icons,float icon,float2 offset,
                       float radius,float px,bool current,bool loved) {
        float d=length(offset)-radius;
        if (d>px) return base;
        float3 seafoam=float3(0.68,1.0,0.92);
        float3 face=current ? float3(0.15,0.10,0.15):float3(0.064,0.052,0.134);
        float3 skin=mix(base,face,current ? 0.88:0.75);
        float3 light=current ? seafoam:float3(1.0,0.98,1.0);
        skin=mix(skin,light,(1.0-maskAt(d+1.47,px))*(current ? 0.89:0.58));
        float2 uv=offset/(radius*1.05)+0.5;
        if (all(uv>=0.0) && all(uv<1.0)) {
            float a=icons.sample(linearTex,float2((icon+uv.x)*0.125,uv.y)).a;
            float3 ink=loved ? float3(1.0,0.56,0.62):(current ? seafoam:float3(1,0.97,0.92));
            skin=mix(skin,ink,a);
        }
        return mix(base,skin,maskAt(d,px));
    }

    fragment float4 jacketFragment(Vertex v [[stage_in]],
                        texture2d<float> cover [[texture(0)]],
                        texture2d<float> words [[texture(1)]],
                        texture2d<float> icons [[texture(2)]],
                        texture2d<float> fog [[texture(3)]]) {
        float2 p=v.p;
        float px=max(0.21,v.screen.z);
        float2 border=max(float2(0),min(v.edge,v.screen.xy-v.edge));
        float2 feather=saturate(border/float2(55,35));
        float2 falloff=feather*(2.0-feather);
        float alpha=v.screen.w*falloff.x*falloff.y;
        float d=boxDistance(p-128.0,float2(128.0),29.0);
        float shadow=0.0;
        if (d>-px) {
            float shadowD=boxDistance(p-float2(128,133),float2(128.0),29.0);
            shadow=(1.0-smoothstep(-8.0,17.0,shadowD))*(0.29+0.18*v.badges.w);
        }
        float3 shadowInk=float3(0.046,0.024,0.105);
        if (d>=px) return float4(shadowInk,1.0)*(shadow*alpha);
        float2 uv=p/256.0;
        float2 st=uv*v.crop.xy+v.crop.zw;
        float4 texel=cover.sample(linearTex,st);
        float3 color=texel.rgb+float3(0.155,0.13,0.218)*(1.0-texel.a);
        if (v.paper.x>0.5) color=mix(float3(0.138,0.109,0.205),color,0.56);
        // Shallow diagonal reflection shifting independently of the art.
        float stripe=dot(uv,float2(0.48,0.52))-dot(v.tint.xy,float2(0.052,0.038));
        float shine=saturate(1.0-stripe*2.38);
        float glow=0.215*shine*shine
                   +0.039*(1.0-smoothstep(0.0,0.10,abs(stripe-0.405)));
        color=mix(color,float3(1.0,0.989,1.0),glow);
        color=mix(color,float3(0.070,0.049,0.115),smoothstep(0.54,1.09,stripe)*0.145);
        bool current=v.badges.z>0.5;
        if (v.tint.z>0.001 && p.y>125.0) {
            float f=v.tint.z,detail=v.tint.w;
            float height=54.0+17.0*detail;
            float y0=246.0-height;
            color=mix(color,float3(0.055,0.045,0.114),f*smoothstep(128.0,263.0,p.y)*0.92);
            float plaque=boxDistance(p-float2(128,246-height*0.5),float2(118,height*0.5),21.0);
            if (plaque<px) {
                float q=saturate((p.y-y0)/height);
                float3 tint=float3(0.19,0.154,0.253);
                if (v.paper.w>0.5 && v.paper.y<0.5) {
                    tint=fog.sample(linearTex,st).rgb;
                }
                float3 base=mix(tint,float3(0.071,0.048,0.137),0.535+0.22*q);
                if (v.paper.y>0.5) base=float3(0.13,0.103,0.20);
                base=mix(base,float3(0.88,0.93,1.0),0.255*exp(-23.0*q));
                base=mix(base,float3(1.0,0.93,0.86),0.48*(1.0-maskAt(plaque+1.19,px)));
                float title=textCoverage(words,p,219-21.5*detail,1.0+0.075*(1.0-detail),0.0);
                base=mix(base,float3(1.0,0.977,0.943),title);
                if (detail>0.01) {
                    float artist=textCoverage(words,p,224.5,1.0,1.0);
                    base=mix(base,float3(0.962,0.908,0.978),0.94*artist*detail);
                }
                color=mix(color,base,f*maskAt(plaque,px));
            }
        }
        if (v.badges.x>=0.0 && p.y<71.0 && p.x<71.0)
            color=chip(color,icons,v.badges.x,p-float2(37.5),24.5*v.paper.z,px,current,false);
        if (v.badges.y>=0.0 && p.y<71.0 && p.x>185.0)
            color=chip(color,icons,v.badges.y,p-float2(218.5,37.5),24.5*v.paper.z,px,false,v.badges.y>6.5);
        float top=saturate(1.0-dot(uv,float2(0.37,0.63)));
        float width=current ? 2.82:(1.58+v.badges.w*0.86);
        float rim=current ? 0.99:mix(0.234+0.38*top,0.96,v.badges.w);
        color=mix(color,current ? float3(0.58,0.99,0.91):float3(1,0.962,0.945),rim*(1.0-maskAt(d+width,px)));
        float inside=maskAt(d,px);
        float shade=shadow*(1.0-inside);
        return float4(color*inside+shadowInk*shade,inside+shade)*alpha;
    }
    """
}
