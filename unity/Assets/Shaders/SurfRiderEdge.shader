// The rider's contours, drawn over him as a second pass (Bootstrap.Edges): where his surface
// turns away from the lens -- the rim of an arm lying across his body, his flank, his ears -- it
// is shaded a little darker, so the limbs read as shapes against the body instead of one pale
// mass. A multiply over the finished colour, never brighter than what is under it, so it adds no
// glow and nothing for the bloom to smear. Same mesh, same depth, drawn after the opaque pass.
Shader "Surf/RiderEdge"
{
    Properties
    {
        _Dark ("Edge darkness (1 = none)", Range(0, 1)) = 0.55
        _Pow ("Edge width (higher = thinner)", Range(0.5, 8)) = 2.6
    }
    SubShader
    {
        Tags { "RenderType"="Transparent" "Queue"="Transparent-10" "RenderPipeline"="UniversalPipeline" }
        Blend DstColor Zero
        ZWrite Off
        ZTest LEqual
        Cull Back
        Pass
        {
            Name "RiderEdge"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            CBUFFER_START(UnityPerMaterial)
            float _Dark, _Pow;
            CBUFFER_END
            struct A { float4 pos : POSITION; float3 nrm : NORMAL; };
            struct V { float4 pos : SV_POSITION; float3 n : TEXCOORD0; float3 v : TEXCOORD1; };
            V vert(A i)
            {
                V o;
                float3 w = TransformObjectToWorld(i.pos.xyz);
                o.pos = TransformWorldToHClip(w);
                o.n = TransformObjectToWorldNormal(i.nrm);
                o.v = GetWorldSpaceViewDir(w);
                return o;
            }
            half4 frag(V i) : SV_Target
            {
                float facing = saturate(dot(normalize(i.n), normalize(i.v)));
                float edge = pow(1.0 - facing, _Pow);
                return half4(lerp(1.0, _Dark, edge).xxx, 1.0);
            }
            ENDHLSL
        }
    }
}
