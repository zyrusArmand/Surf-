// A glassed surfboard: the paint lives in the vertex colours, lit by the sun with a tight
// resin highlight and a sky-tinted fresnel at the rails, so the pour reads as a finish on a
// shaped object rather than a flat decal.
Shader "Surf/Glass"
{
    Properties
    {
        _Gloss ("Gloss", Float) = 0.82
        _Spec ("Specular", Float) = 0.55
        _Fresnel ("Rail sheen", Float) = 0.35
    }
    SubShader
    {
        Tags { "RenderType"="Opaque" "Queue"="Geometry" "RenderPipeline"="UniversalPipeline" }
        Pass
        {
            Name "Forward"
            Tags { "LightMode"="UniversalForward" }
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Lighting.hlsl"

            CBUFFER_START(UnityPerMaterial)
            float _Gloss, _Spec, _Fresnel;
            CBUFFER_END

            struct A { float4 pos : POSITION; float3 n : NORMAL; float4 col : COLOR; };
            struct V { float4 pos : SV_POSITION; float3 w : TEXCOORD0; float3 n : TEXCOORD1; float4 col : COLOR; };

            V vert(A i)
            {
                V o;
                o.w = TransformObjectToWorld(i.pos.xyz);
                o.n = TransformObjectToWorldNormal(i.n);
                o.col = i.col;
                o.pos = TransformWorldToHClip(o.w);
                return o;
            }

            half4 frag(V i) : SV_Target
            {
                float3 N = normalize(i.n);
                float3 V = normalize(_WorldSpaceCameraPos - i.w);
                Light L = GetMainLight(TransformWorldToShadowCoord(i.w));
                float3 ld = normalize(L.direction);
                float diff = saturate(dot(N, ld));
                float3 amb = SampleSH(N);
                // a face turned down to the sea is lit by the water under it, not the sky: on the water
                // the board's rail and underside caught the bright sunset horizon and glowed as a pale
                // peach wedge along the raised rail
                amb *= lerp(1.0, 0.45, saturate(-N.y * 1.5));
                float3 col = i.col.rgb * (amb + L.color * diff * 1.1);   // no self-shadow: the caster pass has no bias of its own
                float3 H = normalize(ld + V);
                float sp = pow(saturate(dot(N, H)), lerp(16.0, 160.0, _Gloss)) * _Spec;
                float fr = pow(1.0 - saturate(dot(N, V)), 4.0) * _Fresnel;
                col += L.color * sp + amb * fr;
                // the sky in the gloss, as the web's boards carry it (an environment map on a glossy
                // coat): a little face-on, most of it at a glancing angle. Without it a board with the
                // sun behind it went dark on the water, lit only by the ambient
                float3 R = reflect(-V, N);
                float F = 0.04 + 0.96 * pow(1.0 - saturate(dot(N, V)), 5.0);
                float3 env = GlossyEnvironmentReflection(R, 1.0 - _Gloss * 0.85, 1.0);
                // and what a down-turned face mirrors is the sea: dark blue-green, a shade of the sky's
                // brightness, rather than the horizon the sky map holds below its middle
                float3 seaEnv = float3(0.035, 0.075, 0.095) * (0.4 + 0.6 * saturate(dot(SampleSH(float3(0, 1, 0)), float3(0.3, 0.6, 0.1)) * 1.5));
                env = lerp(env, seaEnv, smoothstep(0.05, -0.30, R.y));
                col = col * (1.0 - F * 0.35) + env * lerp(0.12, 0.85, F);
                // the web's boards are tone mapped (ACES, exposure 1.02) while its sea is not; the
                // global curve is off for the sea's sake, so the board carries its own
                col *= 1.02;
                col = saturate((col * (2.51 * col + 0.03)) / (col * (2.43 * col + 0.59) + 0.14));
                return half4(col, 1);
            }
            ENDHLSL
        }
    }
}
