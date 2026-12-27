// Build-time landscape films. UV matches the uncropped photograph, origin at
// top left. Integer harmonics of turn preserve both pose and speed at the cut.

// Two overlapping parcels of vapour reset at zero weight. Wind shear along
// the tops and a slowly turning eddy reshape the soft cloud edges.
float3 vlyClouds(texture2d<float> photo, float2 uv, float turn, float speed) {
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 gust=float2(cos(turn),sin(turn));
    float2 curl=float2(noise(uv*float2(5.,7.)+.72*gust),
                       noise(uv*float2(8.,9.)-.59*gust.yx))-.5;
    float phase=turn/PI2;
    float a=fract(phase)-.5, b=fract(phase+.5)-.5;
    float2 wind=float2(speed*(.74+.10*sin(uv.y*21.)),.004);
    float2 p=uv+curl*float2(.015,.01)
             -float2(.33*speed*sin(turn+uv.y*2.),.004*cos(turn+uv.x*5.));
    float3 first=photo.sample(tex,p-wind*a).rgb;
    float3 next=photo.sample(tex,p-wind*b).rgb;
    return mix(first,next,.5+.5*cos(turn));
}

fragment float4 meadow(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                       constant float &time [[buffer(0)]]) {
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float turn=PI2*time;
    float3 src=photo.sample(tex,uv).rgb;
    float edge=smoothstep(0.,.045,min(uv.x,1.-uv.x));
    if (uv.y<.51) {
        float air=edge*(1.-smoothstep(.415,.506,uv.y))*smoothstep(0.,.022,uv.y);
        return float4(mix(src,vlyClouds(photo,uv,turn,.049),air),1.);
    }

    // A first gust arrives over the crest; the taller blades trail it with
    // their own shorter recovery. Varying the phase across patches keeps the
    // grass from moving like a single hinged sheet.
    float d=saturate((uv.y-.515)/.485);
    float ridge=smoothstep(.542,.594,uv.y);
    float2 p=float2(uv.x,d);
    float clump=noise(p*float2(6.,4.));
    float wind=sin(10.*p.x-2.5*d-2.*turn+1.7*clump);
    float gust=.5+.5*wind;
    float sway=sin(18.2*p.x-3.4*d-5.*turn+2.*clump);
    float flutter=sin(42.*p.x+5.*d-9.*turn+3.*noise(p*float2(15.,8.)));
    float bend=.58*wind+(.35+.23*gust)*sway+.14*flutter;
    float height=(.20+.8*smoothstep(.03,.64,d))*(1.-.66*smoothstep(.68,1.,d));
    float travel=.0125*height*ridge*edge;
    float2 sampleAt=uv+travel*float2(-bend,-.23*bend*bend);
    float3 grass=photo.sample(tex,sampleAt).rgb;
    // The exposed sides catch warmer light just behind the leading edge.
    float shine=smoothstep(.16,.91,bend)*(.56+.44*clump);
    float light=smoothstep(.545,.61,uv.y);
    grass*=1.+light*(.085*wind+.045*sway);
    grass+=float3(.052,.054,.012)*shine*light*smoothstep(.07,.53,grass.g);
    return float4(grass,1.);
}

// Clearance from the far shore and the front ledge in the original 3:2
// composition. Key the water inside the boundaries a second time to keep
// individual pine branches, the canoe, and stony inlets fixed in the frame.
float vlyWater(float2 uv,float3 c) {
    float x=uv.x,y=uv.y;
    float west=.62-.67*min(x,.18)-.064*max(x-.18,0.);
    float east=.504+.158*(x-.58)+.033*smoothstep(.84,1.,x);
    float farBank=max(west,mix(.469,east,smoothstep(.57,.604,x)));
    float rocks=.966-.039*smoothstep(.31,.45,x)-.071*smoothstep(.48,.645,x)
               -.070*smoothstep(.64,.812,x)+.032*smoothstep(.814,.872,x);
    float shore=smoothstep(farBank+.002,farBank+.022,y)
                *(1.-smoothstep(rocks-.045,rocks-.008,y));
    float water=smoothstep(.057,.14,c.b-c.r)*smoothstep(.013,.078,c.g-c.r);
    return water*shore;
}

fragment float4 lake(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                     constant float &time [[buffer(0)]]) {
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float3 src=photo.sample(tex,uv).rgb;
    float mask=vlyWater(uv,src);
    if (mask<=0.) return float4(src,1.);
    float t=time*PI2;
    // Perspective shortens the wave trains near the opposite shore. Crossed
    // slopes displace the mountain reflections, with small capillary crests
    // riding the longer waves. The water is sheltered by the valley walls.
    float2 p=float2(.94*(uv.x-.49),-.34)/(uv.y-.12);
    float gust=noise(p*float2(5.,8.)+.61*float2(cos(t),sin(t)));
    float swell=sin(dot(p,float2(18.,112.))-5.*t+2.*gust);
    float crossWind=sin(dot(p,float2(-54.,213.))-8.*t+2.3*gust);
    float chop=sin(dot(p,float2(83.,324.))-10.*t+.67*swell);
    float capillary=sin(dot(p,float2(-137.,458.))-13.*t+.84*crossWind);
    float ripple=sin(dot(p,float2(171.,650.))-15.*t+.63*chop);
    float slope=.43*swell+.28*crossWind+.25*chop+.19*capillary+.14*ripple;
    float reach=(.36+.64*smoothstep(.466,.84,uv.y))*(.55+.69*gust);
    float2 refraction=reach*float2(.0019*(crossWind-chop),.009*slope);
    float2 q=uv+refraction;
    float3 reflection=photo.sample(tex,q).rgb;
    // A ray falling on a foreground tree must never duplicate its silhouette.
    reflection=mix(src,reflection,vlyWater(q,reflection));
    float glint=smoothstep(.64,1.15,slope)*(.35+.65*gust);
    float3 water=reflection*(1.+.078*slope*reach)
                +float3(.19,.20,.17)*glint*reach+float3(.008,.023,.026)*slope*reach;
    return float4(mix(src,water,mask),1.);
}

fragment float4 road(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                     constant float &time [[buffer(0)]]) {
    constexpr sampler tex(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float3 src=photo.sample(tex,uv).rgb;
    float t=time*PI2;
    if (uv.y<.333) {
        float sky=(1.-smoothstep(.253,.333,uv.y))*smoothstep(0.,.025,uv.y);
        sky*=smoothstep(0.,.052,min(uv.x,1.-uv.x));
        return float4(mix(src,vlyClouds(photo,uv,t,.086),sky),1.);
    }
    // A break in the overcast sends soft shafts across the snow and then
    // across the flat valley floor. No motion of the road or fence posts.
    float floorMask=smoothstep(.563,.593,uv.y);
    float ridge=smoothstep(.333,.425,uv.y);
    float depth=max(0.,uv.y-.568);
    float x=(uv.x-.435)/(1.+2.7*depth);
    float broad=sin(7.6*x+3.3*uv.y-t+.41*sin(12.*x-2.*t));
    float soft=sin(16.*x-4.*uv.y-2.*t+1.9*noise(uv*5.));
    float beam=smoothstep(-.29,.96,broad+.36*soft);
    float band=(uv.y-.682)*24.;
    float evening=exp(-band*band);
    float warm=ridge*(.56+.44*floorMask)*(beam-.38);
    float3 light=src*(1.+warm*float3(.235,.162,.092));
    light+=float3(.095,.061,.019)*evening*warm;
    return float4(light,1.);
}
