// The sea. The vertex shader runs the same seven-wave field WaveField.cs runs on the CPU, so
// what the board rides and what you see are one surface. The fragment is the web game's water
// brought across: deep-to-shallow colour by height, the sky REFLECTED off a chopped normal with
// the sun's halo on it, a glitter track, light through the crests, and foam where the water is
// high AND steep rather than merely high.
Shader "Surf/Ocean"
{
    Properties
    {
        _Deep ("Deep", Vector) = (0.027, 0.298, 0.506, 1)
        _Shallow ("Shallow", Vector) = (0.153, 0.573, 0.769, 1)
        _SkyLo ("Sky horizon", Vector) = (0.56, 0.82, 0.96, 1)
        _SkyHi ("Sky zenith", Vector) = (0.25, 0.56, 0.84, 1)
        _Glow ("Sun glow", Vector) = (1, 0.95, 0.84, 1)
        _SunDir ("Sun direction", Vector) = (-0.45, 0.75, -0.5, 0)
        _Light ("Daylight", Float) = 1
        _Amp ("Swell amplitude", Float) = 1.35
        _Run ("Run travel", Float) = 0
        _Grid ("Sea grid: x spacing, z spacing per unit of row slope (Ocean.cs)", Vector) = (0.75, 2.8235, 0, 0)
        _Peak ("Peak height", Float) = 2.85
        _Dist ("Field offset", Float) = 0
        _SX ("Swell carried across", Float) = 0
        _T ("Time", Float) = 0
        _WakeX ("Wake x", Float) = 0
        _WakeZ ("Wake z", Float) = 0
        _WakeA ("Wake amount", Float) = 0
        _Lift ("Sea level", Float) = 0
        _Calm ("Swell calm", Float) = 1
        _FallW ("Chute", Float) = 0
        _FallZF ("Chute origin", Float) = 0
        _FallT ("Chute travel", Float) = 0
        _FallLane ("Chute lane", Float) = 9
        _HullS ("Hull half width, half length, bottom, on", Vector) = (0, 0, 0, 0)
        _SwA ("Set wave height", Float) = 0
        _SwX ("Set wave crest x", Float) = 0
        _SwS ("Set wave side", Float) = 1
        _WhX ("Whirl x", Float) = 0
        _WhZ ("Whirl z (field)", Float) = 0
        _WhA ("Whirl depth", Float) = 0
        _SkiX ("Jet ski wake x", Float) = 0
        _SkiZ ("Jet ski wake z (field)", Float) = 0
        _SkiA ("Jet ski wake height", Float) = 0
        _BtX ("Boat stern x", Float) = 0
        _BtZ ("Boat stern z", Float) = 0
        _BtSn ("Boat heading sin", Float) = 0
        _BtCs ("Boat heading cos", Float) = 1
        _BtA ("Boat wake amount", Float) = 0
        _Chop ("Chop normals", 2D) = "bump" {}
        _ChopK ("Chop from texture", Float) = 0
        _Shore ("Shore line (-z)", Float) = 100000
        _ShoreW ("Shore taper width", Float) = 60
        _CloudShadeTex ("Cloud shadow noise (linear, tiling)", 2D) = "black" {}
        _CloudShade ("Cloud shadows: drift offset xy, strength, scale", Vector) = (0, 0, 0, 0.0016)
    }
    SubShader
    {
        // drawn after the solid world (but still writing depth) so the depth texture holds what is
        // UNDER the water: that is how the foam finds where a buoy, a rock or the board meets it
        Tags { "RenderType"="Opaque" "Queue"="Transparent-100" "RenderPipeline"="UniversalPipeline" }
        Pass
        {
            Name "Forward"
            Cull Off
            HLSLPROGRAM
            #pragma vertex vert
            #pragma fragment frag
            #pragma target 3.0
            #pragma multi_compile _ _MAIN_LIGHT_SHADOWS _MAIN_LIGHT_SHADOWS_CASCADE
            #pragma multi_compile_fragment _ _SHADOWS_SOFT _SHADOWS_SOFT_LOW _SHADOWS_SOFT_MEDIUM _SHADOWS_SOFT_HIGH
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Core.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/DeclareDepthTexture.hlsl"
            #include "Packages/com.unity.render-pipelines.universal/ShaderLibrary/Shadows.hlsl"
            // the reflection (PlanarReflection.cs), set globally
            TEXTURE2D(_ReflTex); SAMPLER(sampler_ReflTex); float4x4 _ReflVP; float _ReflOn, _ReflY;

            CBUFFER_START(UnityPerMaterial)
            float4 _Deep, _Shallow, _SkyLo, _SkyHi, _Glow, _SunDir;
            float _Light, _Amp, _Peak, _Dist, _SX, _T, _WakeX, _WakeZ, _WakeA, _Lift, _Shore, _ShoreW, _Calm, _SwA, _SwX, _SwS, _WhX, _WhZ, _WhA, _FallW, _FallZF, _FallT, _FallLane;
            float4 _HullS, _HullC; float4x4 _HullW2L; float _HullTail;   // _HullTail: which end of the board (local z sign) is the tail      // _HullC: the plan's centre (x, z) and the rocker (how far the underside rises to the ends), in the board's frame
            float _BtX, _BtZ, _BtSn, _BtCs, _BtA;           // the tow boat's stern, heading and how hard it is making way (Boat.cs)
            float _SkiX, _SkiZ, _SkiA;                      // the jet ski's wake: lateral centre, centre in field z, height (JetSki.cs)
            float4 _CloudShade;                             // the cloud layer's shadows: drift offset (xy), strength, scale per foot (DayCycle.cs)
            float4 _Grid;                                   // the sea mesh's spacing (Ocean.cs): across, and along per unit of the rows' slope
            float _Run;                                     // the run's travel in feet (Bootstrap): a point fixed in the water sits at z - _Run
            CBUFFER_END
            TEXTURE2D(_Chop); SAMPLER(sampler_Chop); float _ChopK;
            TEXTURE2D(_CloudShadeTex); SAMPLER(sampler_CloudShadeTex);
            float4 _WaveA[7];   // dx, dz, k, a
            float4 _WaveB[7];   // ek, ep, w, -

            struct A { float4 pos : POSITION; float2 uv : TEXCOORD0; };
            struct V { float4 pos : SV_POSITION; float3 w : TEXCOORD0; float3 n : TEXCOORD1; float h : TEXCOORD2; float4 sw : TEXCOORD3; float4 sp : TEXCOORD4; float2 gs : TEXCOORD5; float pk : TEXCOORD6; };

            // the field: height and its two slopes at a field point p (x, dist*drift+z)
            // the chute: the web's fallDip, the lane tipping down a fall, anchored at the rider
            float fallH(float2 q)
            {
                if (_FallW <= 0.002) return 0.0;
                float d = clamp(_FallZF - q.y, _FallT - 6.0, _FallT + 140.0);
                float u = min(1.6, abs(q.x) / max(0.001, _FallLane));
                float wob = sin(q.x * 0.37) * 3.2;
                float A = -0.47 * _FallT;
                return _FallW * (-0.47 * d - A) + 1.1 * _FallW * u * u;
            }

            // The board's wake: a V, as a hull's is. The water the rails push aside stands up along
            // them from where the board sits in the sea (a foot and a half up from the tail, hugging
            // the rails) and peels off the tail as two ridges that open and settle behind him, with
            // the water drawn in a little straight behind the tail. (A single hump across the lane
            // read as an arc drawn on the sea; switched on AT the tail it lifted the water over it.)
            // The rings a splash sends out through the water (Fx.Hit): from the OUTLINE of what hit
            // it (the board's own, half width x half length on its heading, as a rounded stadium; a
            // small circle for anything else), a crest running out at three feet a second with a
            // trough and a smaller crest behind, gone within about five feet and a second and a half,
            // and the dent it punched, filling back in fast. In the sea's own height and slope, so
            // they are lit like water and not drawn on it.
            float4 _Rip[4];      // x, field z, age, height
            float4 _RipS[4];     // half width, half length, sin and cos of the heading
            float ripH(float2 p)
            {
                float h = 0.0;
                [unroll] for (int k = 0; k < 4; k++)
                {
                    float4 R = _Rip[k];
                    if (R.w > 0.0)
                    {
                        float4 S = _RipS[k];
                        float2 q = p - R.xy;
                        float2 lq = float2(q.x * S.w - q.y * S.z, q.x * S.z + q.y * S.w);    // into the shape's own frame
                        float hw = max(S.x, 0.05), hl = max(S.y, hw);
                        float r = max(0.0, length(float2(lq.x, max(abs(lq.y) - (hl - hw), 0.0))) - hw);   // feet out from the outline
                        float age = R.z;
                        float d = r - (0.25 + 3.2 * age);
                        float env = R.w * exp(-age * 2.4) * saturate(1.2 - r / 5.0);
                        h += env * (exp(-d * d / 0.14) - 0.55 * exp(-(d + 0.65) * (d + 0.65) / 0.18) + 0.30 * exp(-(d + 1.3) * (d + 1.3) / 0.24));
                        h -= R.w * 1.2 * exp(-r * r / 0.25) * exp(-age * 6.0);
                    }
                }
                return h;
            }
            bool ripOn() { return _Rip[0].w + _Rip[1].w + _Rip[2].w + _Rip[3].w > 0.0; }

            // The wake is the path the board drew through the water, not a fixed V behind where it
            // is now: _WakeP holds where the board was across the lane when it passed the water that
            // is now 0, 3, 6 ... 21 feet behind the tail, so a carve bends the trail back to where he
            // came from. _WakeC is the carve (-1..1): the arm on the side he is moving toward stands
            // taller, so the two catch the light differently through a turn.
            float _WakeP[8]; float _WakeC;
            // the editor's diagnostic shots (SurfShots) switch one thing off at a time: 1 the rails' foam, wash
            // and slick, 2 the wake's ridges and trough, 3 the reflection. Always 0 in the game.
            float _SurfDebug;
            // The water a leaning board shoves aside: carving, the rail that is down drives into the sea
            // and the water heaps up against it in a swell that runs over that rail, deepest toward the
            // tail. Only on the low side and only as he leans; 0 riding flat. In feet, on the sea's height.
            // how much of that swell stands here, 0..1 (its shape across and along the board, without its falloff outward)
            float leanLow(float3 w, out float d)
            {
                d = 9.0;
                if (_HullS.w < 0.5) return 0.0;
                float3 r0 = float3(_HullW2L[0][0], _HullW2L[0][1], _HullW2L[0][2]);   // the board's across, in the world
                float lean = abs(r0.y) / max(1e-4, length(r0));                        // sine of how far it leans
                float k = smoothstep(0.12, 0.50, lean);
                if (k < 0.001) return 0.0;
                float3 lq = mul(_HullW2L, float4(w, 1.0)).xyz; lq.xz -= _HullC.xy;
                float low = smoothstep(-0.15, 0.35, -sign(r0.y) * lq.x / max(0.01, _HullS.x));   // the down rail's side
                float fzQ = abs(lq.z) / max(0.01, _HullS.y), fzC = saturate(fzQ);
                float halfQ = _HullS.x * sqrt(saturate(1.0 - fzC * fzC * fzC * fzC));
                d = abs(lq.x) - halfQ;
                // all along the down rail, nose to tail (weighted to the nose, its underside showed)
                float tailW = 0.7 + 0.3 * smoothstep(-0.4, 0.8, lq.z * _HullTail / max(0.01, _HullS.y));
                // and ending with the board: carried past the nose and tail, its edge where the low side
                // meets the high one ran on out of each end as a straight hard line across the sea
                float endF = 1.0 - smoothstep(0.88, 1.06, fzQ);
                // heaped against the rail from outside it, not under the board: rising from its middle,
                // the water ran across the deck and drew its line down the board's centre
                float outF = smoothstep(0.0, 0.25, d);     // from the rail outward: reaching inside it, it flooded the deck's low half
                return k * low * tailW * endF * outF;
            }
            float bulgeH(float3 w)
            {
                float d; float s = leanLow(w, d);
                return s * 0.5 * exp(-max(d, 0.0) / 1.1);    // up to 6 inches, spreading a foot and more
            }

            // Widths across the track are measured square to it, not straight across the lane: in a carve the
            // board runs sideways, the track lies nearly across the screen, and a width taken across the
            // lane was a sliver square to it -- every ridge, line and churn drawn as one razor-sharp
            // line running out sideways from the board. This scales a distance across the lane to one
            // square to the track there.
            float wakeK(float dz)
            {
                float u = clamp(dz / 5.0, 0.0, 6.999); int i0 = (int)u;
                float g = (_WakeP[i0 + 1] - _WakeP[i0]) / 5.0;
                return rsqrt(1.0 + g * g);
            }
            float wakeCx(float dz)
            {
                float u = clamp(dz / 5.0, 0.0, 6.999); int i0 = (int)u;      // samples 5 ft apart (Bootstrap)
                return lerp(_WakeP[i0], _WakeP[i0 + 1], u - i0);
            }
            float wakeH(float2 p)
            {
                float dz = p.y - (_Dist + _WakeZ);              // feet behind the tail; negative is along the board
                float sx = (p.x - wakeCx(dz)) * wakeK(dz), ax = abs(sx);
                float arm = 0.55 + 0.30 * max(dz, 0.0);
                float da = ax - arm;
                float wide = 0.60 + 0.12 * max(dz, 0.0);        // each ridge a broad swell, broadening as it travels (narrower read as a drawn line)
                // settling over 8 ft rather than 18: left standing that long, a low sun glinted along both
                // crests all the way down the screen and drew two dashed lines like road markings
                float ridge = exp(-da * da / wide) * smoothstep(-1.6, -0.2, dz) * exp(-max(dz, 0.0) / 8.0)
                            // in a carve the water the outside rail pushes aside stands up as a bulge on that side,
                            // and the inside one settles: riding straight both stay low
                            * (1.0 + 0.8 * saturate(_WakeC * (sx >= 0.0 ? 1.0 : -1.0)) - 0.4 * saturate(-_WakeC * (sx >= 0.0 ? 1.0 : -1.0)));
                float trough = exp(-ax * ax / 0.35) * smoothstep(-0.2, 0.9, dz) * exp(-max(dz, 0.0) / 6.0);
                return _WakeA * (0.24 * ridge - 0.06 * trough);   // barely a hollow: a board leaves smoothed water, not a trench   // lower: at noon their slopes caught the high sun as two bright streaks
            }

            // The jet ski's wake (web wakeBump 3782-3794, and its copy in the web's sea 4255-4266):
            // a broad ridge across the lane, a gaussian 18 ft deep along it, eased off over 64 ft
            // either side of where the ski crossed, the same as WaveField.SkiWakeH. In the field like
            // the rider's wake and the rings, its slope taken per pixel in frag the same way, so it
            // is lit, foamed and fogged as the sea it is.
            float skiH(float2 p)
            {
                float sdz = p.y - _SkiZ;
                float sez = exp(-(sdz * sdz) / (2.0 * 18.0 * 18.0));
                float sax = saturate(1.0 - abs(p.x - _SkiX) / 64.0);
                return _SkiA * sez * sax * sax * (3.0 - 2.0 * sax);
            }

            // ---- how much of a wave the mesh can carry ----
            // The sea's rows are packed toward the rider and stretched toward the horizon: under half a
            // foot apart at the near edge, two to three feet out in the middle distance. A wave a couple
            // of feet long, sampled that coarsely, is drawn as a false coarser pattern (aliasing) that
            // races about far faster than any real wave -- the thing seen "moving super fast" across the
            // water. So each wave is carried by the mesh only where it gets five or more vertices along
            // its length, faded out by three; what the mesh drops, the pixels add back as slope (frag).
            float GridFade(float4 a, float2 gs)
            {
                float sAlong = sqrt(a.x * a.x * gs.x * gs.x + a.y * a.y * gs.y * gs.y);
                return saturate(((6.2831853 / a.z) / max(sAlong, 1e-3) - 3.0) * 0.5);
            }

            void field(float2 p, float2 gs, out float h, out float dhx, out float dhz)
            {
                h = 0; dhx = 0; dhz = 0;
                [unroll] for (int i = 0; i < 7; i++)
                {
                    float4 a = _WaveA[i], b = _WaveB[i];
                    float u = a.x * (p.x - _SX) + a.y * p.y;
                    float e = 0.32 + 0.68 * sin(u * a.z * b.x - _T * b.z * b.x * 0.5 + b.y);
                    float ph = u * a.z - _T * b.z;
                    e *= GridFade(a, gs);
                    h += a.w * e * sin(ph);
                    float c = a.w * e * a.z * cos(ph);
                    dhx += c * a.x; dhz += c * a.y;
                }
                h *= _Amp * _Calm; dhx *= _Amp * _Calm; dhz *= _Amp * _Calm;
                if (_FallW > 0.002)
                {
                    h += fallH(p);
                    dhx += (fallH(p + float2(0.6, 0)) - fallH(p - float2(0.6, 0))) / 1.2;
                    dhz += (fallH(p + float2(0, 0.6)) - fallH(p - float2(0, 0.6))) / 1.2;
                }
                // the whirlpool: a dip with a steep eye, its slope folded into the normal
                if (_WhA > 0.001)
                {
                    float2 wd = float2(p.x - _WhX, p.y - _WhZ);
                    float r = length(wd);
                    if (r < 20.0)
                    {
                        float k = 1.0 - r / 20.0;
                        float k7 = pow(k, 7.0);
                        float f = k * k * (3.0 - 2.0 * k) * (1.0 + 2.1 * k7);
                        h -= _WhA * f;
                        if (r > 1e-4)
                        {
                            float dsm = 6.0 * k * (1.0 - k);
                            float dfdk = dsm * (1.0 + 2.1 * k7) + k * k * (3.0 - 2.0 * k) * 14.7 * pow(k, 6.0);
                            float dfdr = dfdk * (-1.0 / 20.0);
                            dhx -= _WhA * dfdr * (wd.x / r); dhz -= _WhA * dfdr * (wd.y / r);
                        }
                    }
                }
                // the rider's wake: a ridge in the water itself, so it is lit and foamed like a wave
                // (the rider's wake is NOT built into the sea's shape: at three quarters of a foot between
                // vertices its ridges and trough came out as a faceted trench with hard walls cut along
                // his track. It is shaded per pixel in frag instead, as the shallow, smoothed water a
                // real board leaves.)
                if (ripOn()) h += ripH(p);     // the splash rings, the same way
                if (_SkiA > 0.001) h += skiH(p);   // and the jet ski's wake
            }

            V vert(A i)
            {
                V o;
                float3 wp = TransformObjectToWorld(i.pos.xyz);
                float h, dhx, dhz;
                // this vertex's grid spacing: across fixed, along the rows' own slope at this row (uv.y
                // is the row's place from near to far, the rows laid by a quadratic in it, Ocean.cs)
                float2 gs = float2(_Grid.x, _Grid.y * (1.7 * i.uv.y + 0.15));
                o.gs = gs;
                field(float2(wp.x, wp.z + _Dist), gs, h, dhx, dhz);
                // How sharply the sea is peaking here: where the bigger waves crest at the same spot
                // the water piles up into a peak, and that -- not mere height -- is where a real sea
                // whitecaps and where its top is thin enough to glow. The swell and the mid waves
                // only (the chop would speckle it), each crest's lobe drawn out a little behind it so
                // the foam trails the moving crest rather than sitting on it.
                {
                    float pk = 0.0;
                    [unroll] for (int w = 0; w < 5; w++)
                    {
                        float4 a = _WaveA[w], b = _WaveB[w];
                        float u = a.x * (wp.x - _SX) + a.y * (wp.z + _Dist);
                        float e = (0.32 + 0.68 * sin(u * a.z * b.x - _T * b.z * b.x * 0.5 + b.y)) * GridFade(a, gs);
                        float ph = u * a.z - _T * b.z;
                        pk += a.w * e * a.z * a.z * max(sin(ph), 0.75 * sin(ph + 0.9));
                    }
                    o.pk = pk;
                }
                // the set wave: steep front face, long shoulder, its height falling away behind
                // the break into whitewater. sw = (face 0..1, broken 0..1, thrown 0..1, metres out)
                o.sw = float4(0, 0, 0, 999);
                if (_SwA > 0.0015)
                {
                    float d = (wp.x - _SwX) * _SwS, f, dfdd;
                    if (d <= 0.0) { float k = saturate(1.0 + d / 10.0); f = pow(k, 3.2); dfdd = (k > 0.0) ? (3.2 * pow(k, 2.2) / 10.0) : 0.0; }
                    else { float k = saturate(1.0 - d / 34.0); f = 0.34 + 0.66 * k * k * (3.0 - 2.0 * k); dfdd = (k > 0.0 && k < 1.0) ? (-0.66 * 6.0 * k * (1.0 - k) / 34.0) : 0.0; }
                    float wz = wp.z;
                    float ub = saturate((wz - 30.0) / 26.0); float b = ub * ub * (3.0 - 2.0 * ub);
                    float dbdz = (ub > 0.0 && ub < 1.0) ? (6.0 * ub * (1.0 - ub) / 26.0) : 0.0;
                    float m = 1.0 - 0.55 * b;
                    h += _SwA * m * f; dhx += _SwA * m * dfdd * _SwS; dhz += _SwA * (-0.55 * dbdz) * f;
                    float ua = saturate((wz - (30.0 - 78.0)) / (78.0 - 26.0));
                    o.sw = float4(f, b, ua * ua * (3.0 - 2.0 * ua), d);
                }
                // the swell dies as it shoals: full out at sea, nothing at the waterline
                float st = saturate((_Shore - wp.z) / _ShoreW); st = st * st * (3.0 - 2.0 * st);
                h *= st; dhx *= st; dhz *= st;
                wp.y = h + _Lift;
                wp.y += bulgeH(wp);     // the swell against a carving board's down rail (in its shape, not its colour)
                // ---- the board is a solid thing on the water: no crest comes up through the hull ----
                // Inside the board's own outline (a rounded plan, narrowing to nose and tail) the
                // surface is held just under its bottom, eased in over the last few inches of rail
                // so it still sits IN the water rather than on a flat patch of it.
                if (_HullS.w > 0.5)
                {
                    float3 lp = mul(_HullW2L, float4(wp, 1.0)).xyz; lp.xz -= _HullC.xy;
                    float upY = _HullW2L[1][1];                       // how a world rise moves along the board's own up
                    // only while the board is the right way up: upside down in a flip the sign of upY
                    // turned the push into a pull and drew the sea up after it in a spike
                    if (upY > 0.3)
                    {
                        // held down only to just under the deck, not to the underside: held to the underside,
                        // the vertices under the board were pulled down and the ones a grid step outside it
                        // were not, so the sea sloped away all round it and the whole hull stood out of it
                        float fz0 = saturate(abs(lp.z) / max(0.01, _HullS.y));
                        float floor0 = _HullS.z + _HullC.z * fz0 * fz0 + max(0.10, 0.6 * _HullC.w);
                        float drop = min((lp.y - floor0) / upY, 1.0);   // how far down this water must go to clear the deck
                        if (drop > 0.0)
                        {
                            // Inside the outline or not is asked where the water would meet the deck,
                            // straight below it, not where it is now: on a leaning board the water beside
                            // the down rail, standing higher than the rail, maps across into the outline,
                            // and was pushed down into a hole beside the board that showed its buried half.
                            // (Not pushing it down at all on a lean let the sea run through the deck.)
                            float3 lt = lp - drop * float3(_HullW2L[0][1], _HullW2L[1][1], _HullW2L[2][1]);
                            // fzR is NOT clamped: clamped at 1 it never passed the end of the board, so every
                            // bit of sea in line with the board counted as partly inside it (divots up the lane)
                            float fzR = abs(lt.z) / max(0.01, _HullS.y), fz = saturate(fzR);
                            float halfW = _HullS.x * sqrt(saturate(1.0 - fz * fz * fz * fz));   // not "half": a type in HLSL
                            float inside = (1.0 - smoothstep(halfW - 0.12, halfW + 0.10, abs(lt.x))) * (1.0 - smoothstep(0.97, 1.04, fzR));
                            inside *= step(0.0001, halfW + 0.10 - abs(lt.x)) * step(fzR, 1.04);
                            wp.y -= drop * inside;
                        }
                    }
                }
                o.w = wp;
                o.n = normalize(float3(-dhx, 1.0, -dhz));
                o.h = h;
                o.pos = TransformWorldToHClip(wp);
                o.sp = ComputeScreenPos(o.pos);
                return o;
            }

            float h21(float2 p){ p = frac(p * float2(123.34, 345.45)); p += dot(p, p + 34.345); return frac(p.x * p.y); }
            float vn(float2 p){ float2 i = floor(p), f = frac(p); f = f*f*(3.0-2.0*f);
                return lerp(lerp(h21(i), h21(i+float2(1,0)), f.x), lerp(h21(i+float2(0,1)), h21(i+float2(1,1)), f.x), f.y); }
            float fbm(float2 p){ float v = 0, a = 0.5; float2x2 m = float2x2(1.62, 1.18, -1.18, 1.62);
                [unroll] for (int k = 0; k < 3; k++){ v += a * vn(p); p = mul(m, p); a *= 0.5; } return v / 0.875; }

            // feet out from the board's outline seen from above (negative inside it), and how high this
            // water stands over the board's underside there; dQ is 9 with no board on the water
            void hullAt(float3 w, out float dQ, out float overU, out float fzC, out float3 lq)
            {
                dQ = 9.0; overU = 0.0; fzC = 1.0; lq = 0.0;
                if (_HullS.w > 0.5)
                {
                    lq = mul(_HullW2L, float4(w, 1.0)).xyz; lq.xz -= _HullC.xy;
                    float fzQ = abs(lq.z) / max(0.01, _HullS.y); fzC = saturate(fzQ);
                    float halfQ = _HullS.x * sqrt(saturate(1.0 - fzC * fzC * fzC * fzC));
                    dQ = max(abs(lq.x) - halfQ, (fzQ - 1.0) * _HullS.y);
                    overU = lq.y - (_HullS.z + _HullC.z * fzC * fzC);
                }
            }

            half4 frag(V i) : SV_Target
            {
                // ---- and per pixel: no water inside the hull ----
                // The sea's vertices are a foot or two apart, so the vertex push above cannot hold a
                // crest out of the whole outline; between them the water still showed through the
                // deck. Any bit of sea inside the board's plan and above its bottom is simply not
                // drawn: the board itself is what is seen there, as it would be.
                if (_HullS.w > 0.5 && _HullW2L[1][1] > 0.3)
                {
                    float3 hq = mul(_HullW2L, float4(i.w, 1.0)).xyz; hq.xz -= _HullC.xy;
                    // Only water lying ON the deck goes: water straight above the deck, a few inches deep,
                    // with the deck itself right behind it as the lens sees it. Asked as "above the deck
                    // along the board's own up", a leaning board's zone reached out sideways over the open
                    // sea, and a board-shaped patch of sea beside it was cut away down to the sky -- the
                    // pale peach "plate" lying flat beside a carving board.
                    float qz0 = saturate(abs(hq.z) / max(0.01, _HullS.y));
                    float qd = _HullS.z + _HullC.z * qz0 * qz0 + _HullC.w * 0.8;
                    float upQ = _HullW2L[1][1];
                    float dropQ = (hq.y - qd) / upQ;                        // feet straight down to the deck
                    if (dropQ > 0.0 && dropQ < 0.5)
                    {
                        float3 lt = hq - dropQ * float3(_HullW2L[0][1], _HullW2L[1][1], _HullW2L[2][1]);
                        float tz = abs(lt.z) / max(0.01, _HullS.y * 0.94);
                        bool over = tz < 1.0 && abs(lt.x) < _HullS.x * 0.92 * sqrt(saturate(1.0 - tz * tz * tz * tz));
                        float3 dl = mul((float3x3)_HullW2L, normalize(i.w - _WorldSpaceCameraPos));
                        bool behind = false;
                        if (dl.y < -1e-3)
                        {
                            float3 hh = hq + dl * ((qd - hq.y) / dl.y);           // where the lens's line meets the deck
                            float hz = abs(hh.z) / max(0.01, _HullS.y * 0.94);
                            behind = hz < 1.0 && abs(hh.x) < _HullS.x * 0.92 * sqrt(saturate(1.0 - hz * hz * hz * hz));
                        }
                        if (over && behind) discard;
                    }
                }
                float3 N = normalize(i.n);
                // ---- the short waves the mesh could not carry, per pixel ----
                // Their slope is added to the normal here instead, at the pixel's own resolution, and
                // faded out in turn once a wave is shorter than a few pixels: near the board the water
                // keeps every ripple it had, and nothing anywhere aliases into a racing pattern.
                {
                    float2 fp = float2(i.w.x, i.w.z + _Dist);
                    float pf = max(max(fwidth(i.w.x), fwidth(i.w.z)), 1e-3);
                    float sx = 0.0, sz = 0.0;
                    [unroll] for (int kw = 3; kw < 7; kw++)
                    {
                        float4 a = _WaveA[kw], b = _WaveB[kw];
                        // only a faint share, and only near the board: a short wave drawn exactly is a pure
                        // sine, a set of perfectly straight even stripes across the sea, and no real sea has
                        // that; the chop map below carries the fine texture, and is not a sine
                        float wgt = (1.0 - GridFade(a, i.gs)) * saturate(((6.2831853 / a.z) / pf - 3.0) / 3.0)
                                  * 0.30 * (1.0 - smoothstep(8.0, 30.0, length(i.w - _WorldSpaceCameraPos)));
                        float u = a.x * (fp.x - _SX) + a.y * fp.y;
                        float e = 0.32 + 0.68 * sin(u * a.z * b.x - _T * b.z * b.x * 0.5 + b.y);
                        float c = a.w * e * a.z * cos(u * a.z - _T * b.z) * wgt;
                        sx += c * a.x; sz += c * a.y;
                    }
                    sx *= _Amp * _Calm; sz *= _Amp * _Calm;
                    N = normalize(N + float3(-sx, 0.0, -sz));
                }
                // the wake's slope, per pixel: lit as water standing up along the rails and peeling off
                // the tail, not painted on a flat sea
                if (_WakeA > 0.001 && _SurfDebug != 2.0)
                {
                    float2 pw = float2(i.w.x, i.w.z + _Dist); const float we = 0.05;
                    float gx = (wakeH(pw + float2(we, 0)) - wakeH(pw - float2(we, 0))) / (2.0 * we);
                    float gz = (wakeH(pw + float2(0, we)) - wakeH(pw - float2(0, we))) / (2.0 * we);
                    N = normalize(N + float3(-gx, 0.0, -gz));
                }
                if (_HullS.w > 0.5)
                {
                    const float be = 0.08;
                    float bx = bulgeH(i.w + float3(be, 0, 0)) - bulgeH(i.w - float3(be, 0, 0));
                    float bz = bulgeH(i.w + float3(0, 0, be)) - bulgeH(i.w - float3(0, 0, be));
                    N = normalize(N + float3(-bx, 0.0, -bz) / (2.0 * be));
                }
                // churned water: along the rails and behind the tail the sea is broken into small choppy,
                // tumbling facets rather than left glassy and flat, pinned to the water and carried back
                // with it, the chop settling as it falls behind. Lit per pixel, so it shades and glints
                // as disturbed water does.
                if (_WakeA > 0.001)
                {
                    float2 pc = float2(i.w.x, i.w.z + _Dist);
                    float dzc = pc.y - (_Dist + _WakeZ);
                    float axc = abs(pc.x - wakeCx(dzc)) * wakeK(dzc);
                    float wdt = 1.0 + 0.16 * max(dzc, 0.0) + 0.6 * abs(_WakeC);
                    float alongC = smoothstep(-5.5, -1.0, dzc) * (0.45 + 0.55 * smoothstep(-1.5, 0.5, dzc)) * exp(-max(dzc, 0.0) / 16.0);
                    float chopK = alongC * (1.0 - smoothstep(wdt * 0.55, wdt * 1.35, axc)) * saturate(_WakeA * 2.6);
                    // and over the swell a carving rail heaps up: smooth, it mirrored the low sun as one
                    // flat orange slab along the rail, like a plate under the board
                    float dSw; float sw = leanLow(i.w, dSw) * exp(-max(dSw, 0.0) / 1.1);
                    chopK = max(chopK, sw * 1.4);
                    if (chopK > 0.01)
                    {
                        float2 qc = float2(i.w.x, i.w.z - _Run) * 2.4 + float2(0.0, _T * 0.7);
                        const float ce = 0.07;
                        float c0 = fbm(qc), c1 = fbm(qc + float2(ce, 0.0)), c2 = fbm(qc + float2(0.0, ce));
                        float2 qd = float2(i.w.x, i.w.z - _Run) * 6.0 - float2(0.0, _T * 1.1);
                        float d0 = fbm(qd), d1 = fbm(qd + float2(ce, 0.0)), d2 = fbm(qd + float2(0.0, ce));
                        float2 g = float2(c1 - c0, c2 - c0) / ce * 0.22 + float2(d1 - d0, d2 - d0) / ce * 0.08;
                        N = normalize(N + float3(-g.x, 0.0, -g.y) * chopK);
                    }
                }
                if (ripOn())
                {
                    float2 pr = float2(i.w.x, i.w.z + _Dist); const float re = 0.06;
                    float rx = (ripH(pr + float2(re, 0)) - ripH(pr - float2(re, 0))) / (2.0 * re);
                    float rz = (ripH(pr + float2(0, re)) - ripH(pr - float2(0, re))) / (2.0 * re);
                    N = normalize(N + float3(-rx, 0.0, -rz));
                }
                if (_SkiA > 0.001)
                {
                    float2 pk = float2(i.w.x, i.w.z + _Dist); const float ke = 0.25;
                    float kx = (skiH(pk + float2(ke, 0)) - skiH(pk - float2(ke, 0))) / (2.0 * ke);
                    float kz = (skiH(pk + float2(0, ke)) - skiH(pk - float2(0, ke))) / (2.0 * ke);
                    N = normalize(N + float3(-kx, 0.0, -kz));
                }
                float3 L = normalize(_SunDir.xyz);
                float3 V = normalize(_WorldSpaceCameraPos - i.w);
                float dCam = length(_WorldSpaceCameraPos - i.w);
                float diff = max(dot(N, L), 0.0);
                float3 H = normalize(L + V);
                // chop: a centimetre-scale tilt on the normal, at three scales, the finest only close in
                float2 gp = float2(i.w.x - _SX, i.w.z + _Dist * 0.22);
                float2 wob;
                if (_ChopK > 0.5)
                {
                    // The web's tiled chop map at three scales, the finest only close in. Out in the
                    // middle distance, at this grazing angle, the ripple's little crests are drawn out
                    // into long thin streaks, and as they slide in toward the lens the eye reads them as
                    // racing sideways across the sea (the barber's-pole effect) -- the "thing moving left
                    // super fast". So: the sharpened lookup is kept only for the fine layer close to the
                    // board, the middle layer fades out past about thirty feet, and the whole ripple
                    // calms with distance, leaving the far sea smooth water with soft glints.
                    // No tile may show. Each layer is read at its own angle (so the three grids never
                    // line up into a lattice), through a slow large warp (so even one layer's repeat is
                    // bent out of true), and the sea's roughness itself wanders in broad soft patches,
                    // the gusts and slicks a real sea has -- a single map read straight at one scale
                    // laid a regular mottled grid over the water, and the sun's glitter drew it again.
                    float2 wq = gp * 0.0105;
                    float2 warp = float2(vn(wq + 3.1), vn(wq * 1.37 + 7.7)) - 0.5;
                    float patch = vn(gp * 0.0062 + 11.3);
                    float2 gw = gp + warp * 22.0;
                    float2 ra = float2(gw.x * 0.921 - gw.y * 0.391, gw.x * 0.391 + gw.y * 0.921);     // turned 23 degrees
                    float2 rb = float2(gw.x * 0.799 + gw.y * 0.602, -gw.x * 0.602 + gw.y * 0.799);    // turned -37 degrees
                    float2 ca = SAMPLE_TEXTURE2D(_Chop, sampler_Chop, ra*0.055 + float2( _T*0.0063, -_T*0.0052)).xy * 2.0 - 1.0;
                    float2 cb = SAMPLE_TEXTURE2D(_Chop, sampler_Chop, rb*0.168 + float2(-_T*0.0116,  _T*0.0097)).xy * 2.0 - 1.0;
                    // the layers were drawn for the map's own axes; turned back, their slopes point true
                    ca = float2(ca.x * 0.921 + ca.y * 0.391, -ca.x * 0.391 + ca.y * 0.921);
                    cb = float2(cb.x * 0.799 - cb.y * 0.602, cb.x * 0.602 + cb.y * 0.799);
                    wob = ca + cb * 0.78 * (1.0 - 0.75 * smoothstep(25.0, 80.0, dCam));
                    float2 cc = SAMPLE_TEXTURE2D_BIAS(_Chop, sampler_Chop, gw*0.52 + float2( _T*0.021, -_T*0.017), -1.0).xy * 2.0 - 1.0;
                    wob += cc * 0.45 * (1.0 - smoothstep(6.0, 42.0, dCam));
                    wob *= lerp(1.0, 0.55, smoothstep(30.0, 140.0, dCam)) * lerp(0.84, 1.12, smoothstep(0.25, 0.75, patch));      // gusts and slicks, gently: wider swings read as blotches
                }
                else
                {
                    wob = float2(fbm(gp*1.85 + float2(_T*0.21, -_T*0.17)) - 0.5,
                                 fbm(gp*2.30 + float2(-_T*0.19, _T*0.23)) - 0.5)
                        + float2(fbm(gp*6.40 + float2(_T*0.44, _T*0.31)) - 0.5,
                                 fbm(gp*7.90 + float2(-_T*0.37, _T*0.41)) - 0.5) * 0.55;
                }
                float3 Nr = normalize(N + float3(wob.x, 0, wob.y) * 0.20);
                float spec = pow(max(dot(Nr, H), 0.0), 140.0) * 0.9;
                float fres = pow(1.0 - max(dot(Nr, V), 0.0), 3.0);
                // the glitter track, keyed to a roughened normal, a long path when the sun is low
                float3 Ng = normalize(N + float3(wob.x, 0, wob.y) * 0.44);
                float lowSun = smoothstep(0.46, 0.04, L.y);
                float gl = pow(max(dot(Ng, H), 0.0), lerp(78.0, 22.0, lowSun)) * 0.62;
                // with the sun high the glitter lies right in front of him, over a wide patch, and at the
                // old 0.55 it blew out to white blotches at noon: far less of it up there; low sun unchanged
                gl *= smoothstep(-0.10, 0.05, L.y) * lerp(0.30, 1.0, lowSun);
                // the cumulus overhead throw big soft shadows that drift with them: a tiling noise read
                // very blurred at a few hundred feet a tile and scrolled with the cloud layer's wind
                // (DayCycle). Where one lies, the sun's glint and sparkle mostly go and the water and
                // the sky in it dim a little; faded out before the haze, and nothing after dark.
                float2 cn2 = SAMPLE_TEXTURE2D_LOD(_CloudShadeTex, sampler_CloudShadeTex, i.w.xz * _CloudShade.w + _CloudShade.xy, 1.5).rg;
                float cshd = smoothstep(0.48, 0.68, lerp(cn2.x, cn2.y, 0.35)) * _CloudShade.z * (1.0 - smoothstep(90.0, 260.0, dCam));
                spec *= 1.0 - cshd * 0.80;
                gl *= 1.0 - cshd * 0.85;
                float hS = i.h - i.sw.x * _SwA;      // the swell's own height, the wall taken out
                float3 base = lerp(_Deep.rgb, _Shallow.rgb, saturate(hS * 0.28 + 0.5));
                // what stands between the sun and this bit of sea: the rider, the palm, the buoys, the lip
                // No sun shadows on the open sea. Water is not a diffuse surface and barely shows one,
                // and with the sun low (most of this game) every log's and buoy's shadow was thrown tens
                // of feet across the water as a dark slab. Only the board's own contact shade is kept.
                float shade = 1.0;
                // and the board's own contact shadow: the water right under and round the hull darkens,
                // most when the board sits on it, gone once it is a couple of feet up
                if (_HullS.w > 0.5)
                {
                    float3 hp = mul(_HullW2L, float4(i.w, 1.0)).xyz; hp.xz -= _HullC.xy;
                    float hz = saturate(abs(hp.z) / max(0.01, _HullS.y));
                    float hw = _HullS.x * sqrt(saturate(1.0 - hz * hz * hz * hz));
                    float2 out2 = float2(max(0.0, abs(hp.x) - hw), max(0.0, abs(hp.z) - _HullS.y));
                    float gap = max(0.0, _HullS.z - hp.y);
                    float hug = exp(-dot(out2, out2) / (0.18 + 0.30 * gap));
                    shade = min(shade, 1.0 - hug * 0.38 * (1.0 - smoothstep(0.15, 2.4, gap)));
                }
                float sunLit = lerp(0.52, 1.0, shade);
                float3 lit = base * (0.38 + 0.72 * diff * shade) * lerp(0.86, 1.0, shade);
                // the sky reflected off the ripple, with the sun's halo laid into the dome
                float3 R = reflect(-V, Nr);
                float ry = saturate(R.y);
                float3 skyRefl = lerp(_SkyLo.rgb, _SkyHi.rgb, smoothstep(0.0, 0.62, ry));
                // the world in the water: the mirrored point looked up in the reflection, bent by the
                // ripple; the painted sky gradient stays underneath it as the web's fallback
                if (_ReflOn > 0.5 && _SurfDebug != 3.0)
                {
                    // The ripple bends it by a small, fixed amount (it grew with distance before, and along
                    // the view that read as a gap).
                    // looked up on the mean level: the floating things were each moved, for the reflection's
                    // own render, so their waterline sits there (PlanarReflection.beforeRender), which puts
                    // every reflection's start at its own waterline and mirrors nothing from under the sea
                    float3 mw = float3(i.w.x, _ReflY, i.w.z);
                    mw.xz += (Nr.xz + float2(wob.x, wob.y) * 0.05) * 0.55;
                    float4 rc = mul(_ReflVP, float4(mw, 1.0));
                    float2 ruv = rc.xy / max(1e-4, rc.w) * 0.5 + 0.5;
                    // faded only at the sides: water close to the lens looks its reflection up below the
                    // bottom of the picture (it is mirrored about its own height now), and fading there
                    // drew a straight line across the sea behind the board; clamped, it just continues
                    float inside = smoothstep(0.0, 0.04, ruv.x) * smoothstep(1.0, 0.96, ruv.x);
                    // a choppy sea breaks a reflection up and draws it out down the water: bent by the
                    // ripple in the picture itself (more up and down than across), softened from the
                    // picture's mips, and gathered from three taps down the line
                    ruv += float2(Nr.x * 0.010 + wob.x * 0.002, Nr.z * 0.024 + wob.y * 0.004);
                    float lod = 0.6 + 0.9 * saturate(dCam / 90.0);
                    float4 rs4 = SAMPLE_TEXTURE2D_LOD(_ReflTex, sampler_ReflTex, saturate(ruv), lod) * 0.5
                               + SAMPLE_TEXTURE2D_LOD(_ReflTex, sampler_ReflTex, saturate(ruv + float2(0.0, 0.007)), lod) * 0.25
                               + SAMPLE_TEXTURE2D_LOD(_ReflTex, sampler_ReflTex, saturate(ruv - float2(0.0, 0.007)), lod) * 0.25;
                    // the mirror holds only what stands in it, over nothing (PlanarReflection clears to
                    // transparent): laid over the painted sky by how much of the pixel it covers
                    float3 rs = pow(max(rs4.rgb, 0.0), 1.0 / 2.2);           // back to the plain numbers this shader works in
                    // and an empty pixel is black as well as clear: should the pipeline hand the mirror
                    // back with its alpha forced to 1, black still reads as nothing there, rather than
                    // turning the open sea black (only a near-black object is lost from the mirror)
                    float rsA = min(saturate(rs4.a), saturate(max(rs4.r, max(rs4.g, rs4.b)) * 40.0));
                    float3 seen = rs + skyRefl * (1.0 - rsA);
                    skyRefl = lerp(skyRefl, seen, inside * (rc.w > 0.0 ? 0.94 : 0.0));
                }
                skyRefl += _Glow.rgb * pow(max(dot(R, L), 0.0), 40.0) * 0.55 * smoothstep(-0.12, 0.06, L.y);
                // under a cloud's shadow the sky in the water and the water itself are a shade duller
                skyRefl *= 1.0 - cshd * 0.18;
                lit *= 1.0 - cshd * 0.14;
                float3 col = lerp(lit, skyRefl, fres * 0.88) + spec * shade;
                col += _Glow.rgb * gl * lerp(1.0, shade, 0.5);
                // how far the water here is peaking (vert), stronger the bigger the sea
                float peak = smoothstep(0.075, 0.16, i.pk * sqrt(max(_Amp, 0.1) / 1.35) * _Calm);
                // ---- light through the wave tops ----
                // A wave's top is thin water. With the sun behind it, the face turned toward you lights
                // up sea-green from inside, tinted by the sun's own colour (gold low, white high); the
                // rest of the time there is only a faint green in the crests from the sky. Thinnest
                // where the water is high or peaking, and lit on the face leaning away from the sun.
                float thin = max(smoothstep(0.20 * _Peak, 0.90 * _Peak, hS) * (0.6 + 0.4 * smoothstep(0.04, 0.20, 1.0 - saturate(N.y))), peak * 0.8);
                float2 lh = normalize(L.xz + float2(1e-4, 0.0));
                float away = saturate(dot(N.xz, -lh) * 6.0 + 0.5);                      // flat water reads as half
                float behind = pow(saturate(dot(V, -L) * 0.5 + 0.5), 5.0) * smoothstep(-0.06, 0.10, L.y);   // looking toward a risen sun
                float3 glowC = float3(0.07, 0.50, 0.44) * lerp(float3(1.0, 1.0, 1.0), saturate(_Glow.rgb * 1.25), 0.45);
                float sss = thin * (0.22 + 1.5 * behind * away) * (1.0 - fres * 0.55);
                col += glowC * sss * 0.30 * sunLit;
                // foam: high AND steep, torn by drifting noise
                float2 fpC = float2(i.w.x - _SX, i.w.z + _Dist * 0.55);
                float2 fpM = float2(i.w.x - _SX, i.w.z + _Dist * 0.30);
                float2 fpF = float2(i.w.x - _SX, i.w.z + _Dist * 0.12);
                float shimmer = fbm(fpC * 0.55 + float2(_T*0.05, -_T*0.04)) * 2.0 - 1.0;
                float steep = smoothstep(0.09, 0.28, 1.0 - saturate(N.y));
                float crest = smoothstep(0.62 * _Peak, 0.92 * _Peak, hS + shimmer * 0.10) * (0.30 + 0.70 * steep);
                // and whitecaps where the sea peaks, broken up by the same lace and flecks below
                crest = max(crest, peak * (0.55 + 0.45 * steep) * (0.75 + 0.25 * shimmer));
                float lace = smoothstep(0.40, 0.84, fbm(fpM * 1.45 + float2(-_T*0.07, _T*0.06))) * crest;
                float fleck = smoothstep(0.56, 0.93, fbm(fpF * 3.90 + float2(_T*0.11, _T*0.09))) * crest;
                float slope = 1.0 - saturate(N.y);
                float lip = smoothstep(0.16, 0.34, slope) * smoothstep(0.25 * _Peak, 0.55 * _Peak, hS);
                float foam = saturate(crest * 0.42 + lace * 0.52 + fleck * 0.24 + lip * 0.55);
                // the rider's wake foams where it ridges
                if (_WakeA > 0.001)
                {
                    float dz = (i.w.z + _Dist) - (_Dist + _WakeZ);
                    // fading in off the tail rather than switched on along a line there (which drew a
                    // straight edge across the water behind the board), and following the wake's V: a
                    // churned strip straight behind, and foam along the two arms as they open
                    float ax = abs(i.w.x - wakeCx(dz)) * wakeK(dz), armF = 0.55 + 0.30 * max(dz, 0.0);
                    float along = smoothstep(-1.6, -0.2, dz) * exp(-max(dz, 0.0) / 8.0);    // from where the rails meet the water, as the ridges do
                    float churn = saturate(1.0 - ax / (0.45 + 0.08 * max(dz, 0.0))) * 0.6 * smoothstep(-0.3, 0.8, dz);
                    float arms = exp(-(ax - armF) * (ax - armF) / (0.30 + 0.07 * max(dz, 0.0)));
                    // the arms are mostly glassy ridges, the light off their shape; the foam is the churn
                    // close behind the board, with only a little lace out along the arms
                    // (the arms' own faint foam is gone: at half strength it drew two grey stripes, like ski
                    // tracks, beside the rails' foam; the arms stay as ridges, lit by their shape)
                    float2 qw = float2(i.w.x, i.w.z - _Run);
                    float mot = smoothstep(0.38, 0.72, fbm(qw * 1.6) * 0.6 + fbm(qw * 5.5 + 4.1) * 0.4);
                    float wf = along * churn * _WakeA * 2.2;
                    foam = max(foam, wf * mot);
                }
                float hdQ, hOver, hFz; float3 hLq; hullAt(i.w, hdQ, hOver, hFz, hLq);
                float clearOver = smoothstep(-0.02, 0.10, hdQ);     // 0 over the board, 1 off it
                foam *= clearOver;
                col = lerp(col, float3(0.94, 0.97, 1.0), foam * 0.66);
                // ---- the rails' foam, as a real board leaves it ----
                // From reference footage: a thin, crisp, bright line off each rail that runs a long way
                // back and frays into pieces as it ages; torn lace round it, the outside rail of a hard
                // turn a broad churned band; bubbles and droplets scattered about the lines; and between
                // them the slick the board leaves, darker and calmer than the sea either side. Drawn into
                // the water and pinned to it (z - _Run), streaked along the track rather than blotted,
                // and worked out only near the track, not over the whole sea.
                if (_WakeA > 0.001 && _SurfDebug != 1.0)
                {
                    float dzr = (i.w.z + _Dist) - (_Dist + _WakeZ);
                    float back = max(dzr, 0.0);
                    float cxr = wakeCx(dzr), kr = wakeK(dzr);
                    if (dzr > -4.0 && dzr < 60.0 && abs(i.w.x - cxr) * kr < 3.6 + back * 0.25)
                    {
                        // (worked out in a browser test bed of this same code, from the chase camera's
                        // view, against reference footage: two thin crisp lines, and off the outside of
                        // each the wash the rail throws, fine and streaky, fading outward -- wide on the
                        // outside of a turn. Big holes cut through a broad band read as camouflage.)
                        float age = saturate(back / 45.0);
                        float2 q = float2(i.w.x, i.w.z - _Run);
                        float nC = fbm(float2(q.x, q.y * 0.25) * 1.1);                 // broad, drawn out along the track
                        float nF = fbm(float2(q.x * 7.0, q.y * 2.0) + 3.1);            // fine streaks along it
                        float nB = fbm(q * 16.0 + 1.7);                                // bubbles
                        float startF = smoothstep(-1.2, 0.3, dzr), wk = saturate(_WakeA * 2.6);
                        float lineF = 0.0, washF = 0.0;
                        [unroll] for (int sd = 0; sd < 2; sd++)
                        {
                            float sgn = sd == 0 ? -1.0 : 1.0;
                            float outside = saturate(sgn * _WakeC);
                            float rx = cxr + sgn * (0.58 + back * 0.06 * (1.0 + 1.6 * outside));
                            float ax = abs(i.w.x - rx) * kr;
                            // the line: thin and crisp, right on the rail's track
                            float cw = 0.045 + back * 0.003;     // thin, and staying thin (it widened into two painted stripes)
                            lineF = max(lineF, 1.0 - smoothstep(cw * 0.5, cw, ax + (nF - 0.5) * 0.05));
                            // the wash off its outer side, fading outward, widest off the outside of a turn
                            float side = sgn * (i.w.x - rx) * kr;
                            float ww = (0.22 + back * 0.05) * (0.5 + 2.6 * outside);
                            float wash = smoothstep(-0.30, 0.30, side) * exp(-max(side, 0.0) / ww);   // a soft inner edge, not a hard bar
                            washF = max(washF, wash * (0.04 + 0.96 * outside));   // a turn's (riding straight it drew two dashed lines down the screen)
                        }
                        // the lines fray into pieces at once and are gone within a dozen feet: broken by the
                        // fine streaks and the bubbles rather than the long drawn-out noise (which left them
                        // whole for forty feet, two solid white ski tracks down the screen)
                        float brkT = 0.40 + 0.25 * saturate(back / 14.0);
                        float brk = smoothstep(brkT, brkT + 0.22, nF * 0.6 + nB * 0.4);
                        float lineV = 0.22 * lineF * brk * exp(-back / 3.0);   // faint and short: crisp and long they were two drawn stripes    // gone within a board length or two: further back, on dark water, they read as road markings
                        // the turn's wash: streaky, gentler and shorter -- with its hard inner edge and blotchy
                        // breakup it read as a bright bar with camouflage beside it whenever he carved
                        float washV = 0.6 * washF * smoothstep(0.40, 0.80, nF * 0.6 + nB * 0.25 + nC * 0.15) * exp(-back / 14.0);   // brighter and smoother it was a solid white bar
                        float speck = smoothstep(0.82, 0.92, nB) * washF * exp(-back / 10.0) * 0.4;
                        // in a carve the outside rail is buried from the middle of the board back, and the
                        // water it shoves aside boils white all along it, not only off the tail
                        float startW = lerp(startF, smoothstep(-3.6, -0.8, dzr), saturate(abs(_WakeC) * 1.5));
                        float rf = saturate(max(lineV * startF, (washV + speck) * startW)) * wk * clearOver;
                        float halfL = 0.58 + back * 0.06;
                        float slick = (1.0 - smoothstep(halfL - 0.6, halfL + 0.3, abs(i.w.x - cxr) * kr)) * smoothstep(2.0, 6.0, back) * exp(-back / 12.0) * wk;
                        col = lerp(col, col * float3(0.82, 0.88, 0.90), slick * 0.08);   // barely: stronger, it ran back as a dark road between the dashes
                        col = lerp(col, float3(0.95, 0.975, 1.0) * lerp(0.80, 1.0, saturate(_Light)), rf * 0.92);
                        foam = max(foam, rf);
                    }
                }
                // ---- where the sea meets the board ----
                // Real water never stops at a rail in a clean line: it piles against the rail in the water
                // and boils white along it, thickest toward the tail. A soft, broken band just outside the
                // board's outline, only where the water stands up at the rail's underside (the rail the
                // board leans onto, not one lifted clear of the sea).
                if (_HullS.w > 0.5)
                {
                    float3 lq = hLq; float dQ = hdQ;
                    if (dQ > 0.0 && dQ < 1.3)
                    {
                        // where the water meets the rail; once it stands over the deck the board is under
                        // the sea there, and plain water lies over it with no white ring round it
                        float wet = smoothstep(-0.30, 0.02, hOver) * (1.0 - smoothstep(0.45 * _HullC.w, 0.9 * _HullC.w, hOver));
                        // carving, the rail driven under churns the swell it heaps up white along it
                        float dL; float carveLow = leanLow(i.w, dL);
                        wet = max(wet, carveLow);
                        float tailW = 0.35 + 0.65 * smoothstep(-0.3, 0.8, lq.z * _HullTail / max(0.01, _HullS.y));
                        float2 qn = float2(i.w.x, i.w.z - _Run);
                        float n1 = fbm(qn * 5.0 + float2(0.0, _T * 0.8)), n2 = fbm(qn * 13.0 + 2.3);
                        float band = exp(-max(dQ, 0.0) / (0.22 + 0.28 * tailW)) * smoothstep(0.0, 0.06, dQ);
                        // solid white against the rail, breaking up only at its outer edge (broken all
                        // through, it read as fragments)
                        float boil = band * wet * tailW * smoothstep(0.20, 0.60, n1 * 0.65 + n2 * 0.35 + 0.45 * band);
                        col = lerp(col, float3(0.95, 0.975, 1.0) * lerp(0.80, 1.0, saturate(_Light)), saturate(boil) * 0.85);
                        foam = max(foam, boil);
                    }
                }
                // the set wave's face: a darker band low on the wall, green light through it, foam
                // along the crest, and the sections behind the break collapsed to whitewater
                if (_SwA > 0.0015)
                {
                    float vSw = i.sw.x, vBrk = i.sw.y, vPa = i.sw.z, vDx = i.sw.w;
                    float laceR = smoothstep(0.40, 0.84, fbm(fpM * 1.45 + float2(-_T*0.07, _T*0.06)));
                    float fleckR = smoothstep(0.56, 0.93, fbm(fpF * 3.90 + float2(_T*0.11, _T*0.09)));
                    col = lerp(col, _Deep.rgb * 0.86, smoothstep(0.05, 0.42, vSw) * (1.0 - smoothstep(0.52, 0.95, vSw)) * 0.34);
                    col += float3(0.10, 0.60, 0.62) * smoothstep(0.14, 0.86, vSw) * 0.30;
                    float swFoam = smoothstep(0.62, 1.0, vSw) * (0.45 + 0.55 * laceR + 0.35 * fleckR);
                    col = lerp(col, float3(0.96, 0.99, 1.0), saturate(swFoam) * 0.40);
                    float ww = vBrk * smoothstep(0.04, 0.34, vSw);
                    col = lerp(col, float3(0.90, 0.95, 0.97), saturate(ww * (0.52 + 0.34 * laceR + 0.30 * fleckR)) * 0.88);
                    // the whitewater at the foot of the thrown section, where the lip lands
                    float land = smoothstep(-19.0, -13.0, vDx) * (1.0 - smoothstep(-3.0, -0.2, vDx));
                    land *= vPa * (0.80 + 0.50 * vBrk);
                    col = lerp(col, float3(0.93, 0.97, 0.99), saturate(land * (0.72 + 0.55 * laceR + 0.40 * fleckR)) * 0.96);
                    float core = smoothstep(-11.0, -6.5, vDx) * (1.0 - smoothstep(-5.0, -1.8, vDx));
                    core *= vPa;
                    col = lerp(col, float3(0.97, 0.99, 1.00), saturate(core * (0.80 + 0.40 * laceR + 0.30 * fleckR)) * 0.92);
                }
                // ---- and the tow boat's V (web 4795-4813) ----
                // The one part of the boat's wake the web kept when the ribbons and the foam cloud
                // were switched off: along and across the hull's heading, arms opening at 0.35 a foot
                // astern from 2.2 ft off the stern, and the propeller's churn straight behind it.
                if (_BtA > 0.001)
                {
                    float2 bd = float2(i.w.x - _BtX, i.w.z - _BtZ);
                    float av = bd.x * _BtSn + bd.y * _BtCs;     // along, astern positive
                    float cv = bd.x * _BtCs - bd.y * _BtSn;     // across
                    if (av > -4.0 && av < 150.0)
                    {
                        float laceB = smoothstep(0.40, 0.84, fbm(fpM * 1.45 + float2(-_T*0.07, _T*0.06)));
                        float fleckB = smoothstep(0.56, 0.93, fbm(fpF * 3.90 + float2(_T*0.11, _T*0.09)));
                        float ac = abs(cv);
                        float arm = 2.2 + max(av, 0.0) * 0.35;
                        float ridge = 1.0 - smoothstep(1.5, 4.6, abs(ac - arm));
                        float churn = (1.0 - smoothstep(2.2, 6.5, ac)) * exp(-max(av, 0.0) * 0.026);
                        float fadeB = 1.0 - smoothstep(0.0, 132.0, max(av, 0.0));
                        float fB = saturate(ridge * fadeB + churn) * _BtA;
                        col = lerp(col, float3(0.96, 0.99, 1.0), saturate(fB * (0.92 + 0.28 * laceB + 0.20 * fleckB)) * 0.97);
                    }
                }
                col += pow(max(dot(N, H), 0.0), 480.0) * 0.6 * shade;
                // ---- where things meet the water: a ring of foam round every buoy, log, rock and the
                // hull, and the water going clear and turquoise as it shoals against the beach ----
                {
                    float2 suv = i.sp.xy / max(1e-4, i.sp.w);
                    float scene = LinearEyeDepth(SampleSceneDepth(suv), _ZBufferParams);
                    float under = scene - i.sp.w;                              // feet of water between the surface and whatever is beneath it
                    if (under > 0.0 && under < 40.0)
                    {
                        float tear = fbm(fpF * 2.6 + float2(_T * 0.13, -_T * 0.10));
                        float ring = (1.0 - smoothstep(0.0, 0.55 + 0.45 * tear, under)) * smoothstep(0.30, 0.65, tear + 0.25);
                        float shallow = 1.0 - smoothstep(0.0, 5.0, under);
                        // not over or round a board that is under the sea: it took the hull below as a
                        // rock in the shallows and turned the water over the tail and its pad white and
                        // pale, with a white ring round the outline. Riding on the water, its ring stays.
                        float subB = smoothstep(0.45 * _HullC.w, 0.9 * _HullC.w, hOver);
                        float boardK = 1.0 - (1.0 - smoothstep(0.3, 0.8, hdQ)) * max(1.0 - clearOver, subB);
                        ring *= boardK; shallow *= boardK;
                        col = lerp(col, col * float3(0.82, 1.06, 1.04) + float3(0.02, 0.10, 0.09), shallow * 0.45);
                        col = lerp(col, float3(0.95, 0.98, 1.0), saturate(ring) * 0.85 * (1.0 - smoothstep(60.0, 140.0, dCam)));
                    }
                }
                // aerial perspective: into the horizon's own colour
                float fog = smoothstep(70.0, 230.0, dCam);
                col = lerp(col, _SkyLo.rgb, fog);
                // the maths above runs in plain sRGB numbers, as the web's does; to linear here
                col = pow(saturate(col), 2.2);
                // the brightest glints go past white, so bloom picks out the sparkle and leaves the rest of the sea alone
                col += pow(_Glow.rgb, 2.2) * max(0.0, (spec + gl) * shade - lerp(0.60, 0.30, lowSun)) * 2.6 * (1.0 - fog);   // only the brightest pin-points bloom with the sun high
                return half4(col * _Light, 1);
            }
            ENDHLSL
        }
    }
}
