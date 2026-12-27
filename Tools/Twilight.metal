// Built into the offline render only. Two overlapping parcels carry the
// photographed details downwind. Each resets while its weight and slope
// are both zero, so even fine cloud streaks never have to change direction.
float3 twWind(texture2d<float> plate, float2 uv, float2 travel, float age) {
    constexpr sampler s(coord::normalized,address::mirrored_repeat,filter::linear);
    float a=fract(age), b=fract(age+.5f);
    float3 p=plate.sample(s,uv+(.5f-a)*travel).rgb;
    float3 q=plate.sample(s,uv+(.5f-b)*travel).rgb;
    return mix(p,q,.5f+.5f*cos(PI2*a));
}

// The cool, diffuse fog is considerably lighter and bluer than the ochre
// scree and shrubs in front of it. Test both the original and advected ray.
float twFog(float3 rgb) {
    return smoothstep(.265f,.41f,rgb.b)*(1.f-smoothstep(.14f,.235f,rgb.r-rgb.b));
}

fragment float4 clouds(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                       constant float &time [[buffer(0)]]) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float3 plate=photo.sample(s,uv).rgb;
    float x=uv.x,y=uv.y;
    if(y<.495f || x<.345f) return float4(plate,1.f);

    // The distant ridge runs diagonally into the mist. A second, lower
    // bank spills into the notch above the footpath, behind the thicket.
    float depth=saturate((y-.497f)*2.35f);
    float ridge=min(.661f,.503f+(y-.5f)*1.03f);
    float farBank=smoothstep(.5f,.517f,y)*smoothstep(ridge-.007f,ridge+.024f,x);
    float saddle=.708f+.038f*smoothstep(.51f,.61f,x)+.046f*(1.f-smoothstep(.36f,.47f,x));
    float nearBank=smoothstep(saddle-.022f,saddle+.025f,y)*smoothstep(.35f,.41f,x);
    float plants=smoothstep(.755f,.823f,y)*(1.f-smoothstep(.094f,.181f,abs(x-.602f)));
    float bank=max(farBank,nearBank)*(1.f-plants)*twFog(plate);
    if(bank<.001f) return float4(plate,1.f);

    float t=time*PI2;
    float2 curl=float2(cos(t),sin(t));
    float2 field=float2(x*9.f,y*29.f);
    float broad=noise(field+.47f*curl)-.5f;
    float fine=noise(2.45f*field+float2(.93f*broad,.68f*broad)+.57f*curl.yx)-.5f;
    float lift=(.018f*broad+.009f*fine+.005f*sin(19.f*x+41.f*y+t))*(.24f+depth);
    // Foreground wisps overtake the cloud deck. Spread the phase of the
    // replacement across depth so neighbouring banks retain their texture.
    float age=time+1.72f*depth+.085f*broad;
    float speed=.032f+.128f*depth;
    float2 drift=float2(-speed,.008f-.037f*depth);
    float2 p=uv+bank*float2(.01f*fine,lift);
    float3 air=twWind(photo,p,drift*bank,age);
    float weight=bank*twFog(air);
    float3 lit=air+float3(1.f,.84f,.76f)*(.072f*broad+.038f*fine)*(.5f+depth);
    float veil=smoothstep(.70f,.835f,y+lift)*smoothstep(.02f,.58f,broad+.65f*fine);
    lit=mix(lit,float3(.91f,.706f,.68f),.29f*veil);
    return float4(mix(plate,lit,weight),1.f);
}

fragment float4 sunset(Background in [[stage_in]],texture2d<float> photo [[texture(0)]],
                       constant float &time [[buffer(0)]]) {
    constexpr sampler s(coord::normalized,address::clamp_to_edge,filter::linear);
    float2 uv=in.uv;
    float3 plate=photo.sample(s,uv).rgb;
    float x=uv.x,y=uv.y,t=PI2*time;
    float sun=x-.668f;
    float cloudPhase=sin(t+1.25f)+.36f*sin(2.f*t-1.15f);
    if(y<.641f) {
        // Keep the sun and the two headlands locked to the exposure.
        float skyline=min(.629f,.415f+.72f*x);
        float sky=smoothstep(.354f,.527f,y)*(1.f-smoothstep(skyline-.025f,skyline,y));
        sky*=1.f-smoothstep(.909f,.967f,x)*smoothstep(.54f,.602f,y);
        float radius=length(float2(sun*1.5f,y-.636f));
        float freeSky=sky*smoothstep(.025f,.078f,radius);
        if(freeSky>0.f) {
            float alt=saturate((.63f-y)*7.5f);
            float2 wind=float2(.026f+.046f*alt,-.005f-.012f*sun);
            float eddy=.0026f*sin(13.f*x+37.f*y-t)+.0016f*cos(29.f*x-2.f*t);
            float3 cloud=twWind(photo,uv+float2(0.f,eddy*freeSky),wind*freeSky,time+2.1f*y);
            plate=mix(plate,cloud,.92f*freeSky);
        }
        float halo=exp(-radius*10.f)*smoothstep(.12f,.65f,plate.r);
        plate+=float3(.044f,.029f,.012f)*halo*cloudPhase;
        return float4(saturate(plate),1.f);
    }

    // Two shallow reflecting channels, separated by the dry sand bar.
    // Keep the ridge and trees along the far bank still.
    float d=y-(.662f+.014f*x);
    float water=smoothstep(.005f,.014f,d)*(1.f-smoothstep(.035f,.066f,d));
    float pool=smoothstep(.745f,.907f,y-.070f*sun);
    float laneWet=exp(-pow(abs(sun+.007f*sin(31.f*y+2.f*t))/.084f,2.0f));
    float breeze=sin(551.f*y-4.f*t+5.f*sin(x*42.f+3.f*t))*.5f+.5f;
    float glimmer=noise(uv*float2(134.,435.)+float2(cos(t*3.f),sin(t*3.f)));
    plate+=pool*laneWet*float3(.17,.127,.072)*smoothstep(.44,.92,breeze*glimmer);
    if(water<.001f) return float4(plate,1.f);
    float2 p=float2(sun*1.5f,-.68f)/(.042f+d);
    float a=dot(p,float2(.72f,3.9f))-4.f*t;
    float b=dot(p,float2(-1.8f,7.4f))-6.f*t+1.9f;
    float c=dot(p,float2(3.1f,12.6f))-8.f*t+.52f*sin(a);
    float chop=noise(p*float2(3.8f,4.4f)+.63f*float2(cos(3.f*t),sin(3.f*t)));
    float slope=.49f*cos(a)+.32f*cos(b)+.19f*cos(c);
    float rise=.0033f*sin(a)+.0019f*sin(b)+.00095f*sin(c);
    float2 offset=float2(.0018f*slope,rise)*water;
    float3 ripple=photo.sample(s,uv+offset).rgb;
    // The reflection broadens into short broken strokes towards the viewer.
    float lane=(sun+.008f*sin(b))/(.03f+1.59f*d);
    float light=exp(-lane*lane)*(.91f+.09f*cloudPhase);
    float spark=smoothstep(.33f,.84f,slope+.46f*(chop-.5f));
    ripple*=1.f+.066f*slope+.018f*cloudPhase;
    ripple+=float3(1.f,.506f,.148f)*light*(.015f+.31f*spark)*(.22f+.96f*chop);
    return float4(saturate(mix(plate,ripple,water)),1.f);
}
