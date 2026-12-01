Shader "DesktopFish/Cel Illustration"
{
    Properties
    {
        _MainTex ("Costume, lock detail and cutouts", 2D) = "white" {}
        _Artwork ("Hair wrap, iris and skin illustration", 2D) = "white" {}
        _ExpressionLayer ("Expression layer", Float) = 0
        _KeyDirection ("Character light", Vector) = (-0.52, 0.72, 0.45, 0)
    }
    SubShader
    {
        Tags { "RenderType"="TransparentCutout" "Queue"="AlphaTest" }
        Pass
        {
            Name "CEL"
            Cull Off
            ZWrite On
            CGPROGRAM
            #pragma target 3.0
            #pragma vertex vert
            #pragma fragment frag
            #include "UnityCG.cginc"

            sampler2D _MainTex, _Artwork;
            half4 _KeyDirection;
            half _ExpressionLayer;

            struct Vertex {
                float4 position : POSITION;
                float3 normal : NORMAL;
                float4 pigment : COLOR;
                float2 uv : TEXCOORD0;
                float4 illustration : TEXCOORD1;
            };
            struct Surface {
                float4 position : SV_POSITION;
                float4 uv : TEXCOORD0;
                half3 normal : TEXCOORD1;
                half3 pigment : COLOR0;
                half2 region : TEXCOORD2;
            };

            Surface vert(Vertex v)
            {
                Surface o;
                o.position = UnityObjectToClipPos(v.position);
                o.normal = UnityObjectToWorldNormal(v.normal);
                o.uv = float4(v.uv, v.illustration.xy);
                o.region = v.illustration.zw;
                o.pigment = v.pigment.rgb;
                #ifndef UNITY_COLORSPACE_GAMMA
                o.pigment = GammaToLinearSpace(o.pigment);
                #endif
                return o;
            }

            half4 frag(Surface i, float facing : VFACE) : SV_Target
            {
                half4 fabric = tex2D(_MainTex, i.uv.xy);
                // The two outer rear cards back the temples. Close their upper
                // overlap from the inside while keeping their free tips cut out.
                if (i.region.x > 1.5h && abs(i.uv.x - .5h) > .17h)
                {
                    half across = frac(i.uv.x * 3);
                    if (i.uv.x < .5h) across = 1 - across;
                    half2 root = (half2(across, i.uv.y) - half2(.56h, .86h)) * half2(3.55h, 6.35h);
                    fabric.a = max(fabric.a, 1 - smoothstep(.92h, 1.08h, dot(root, root)));
                }
                clip(fabric.a - .5h);
                half3 original = fabric.rgb * i.pigment;
                half3 art = tex2D(_Artwork, i.uv.zw).rgb;
                half hair = saturate(i.region.x);
                half skirt = saturate(1 - abs(i.region.x + 1));
                half lace = saturate(-i.region.x - 1);
                half cheek = saturate(i.region.y);
                half iris = saturate(-i.region.y);

                // Use the sea-glass shape from the old cutout, with the value
                // variation of the brushwork continuing through the coloured ends.
                half ends = smoothstep(.28h, .58h, (1 - i.uv.w) * (1024.0h / 600.0h));
                half aqua = smoothstep(.04h, .22h, original.g - original.r)
                          * smoothstep(.10h, .32h, original.g) * ends;
                half value = smoothstep(.022h, .42h, dot(art, half3(.21h, .66h, .13h)));
                half3 sea = lerp(half3(.035h, .17h, .30h), half3(.37h, .72h, .74h), value);
                half3 locks = lerp(art, sea, aqua * .52h);
                half dx = frac(i.uv.z - .59h + .5h) - .5h;
                half2 sheenUV = half2(dx * 8.8h, (1 - i.uv.w - .14h + dx * .20h) * 9.5h);
                half sheen = 1 - smoothstep(0, 1, dot(sheenUV, sheenUV));
                locks *= 1 + .33h * sheen;
                half3 pigment = lerp(original, locks, hair);
                pigment = lerp(pigment, art, .91h * skirt);
                pigment = lerp(pigment, art * lerp(half3(1,1,1), original, .29h), lace);
                pigment = lerp(pigment, art, iris);
                pigment = lerp(pigment, art * lerp(half3(1,1,1), original, .13h), cheek);

                half3 n = normalize(i.normal) * (facing < 0 ? -1 : 1);
                half light = dot(n, normalize(_KeyDirection.xyz));
                half width = clamp(fwidth(light) * .9h, .018h, .16h);
                half transition = width + .072h * hair;
                half lit = smoothstep(-.10h - transition, -.10h + transition, light);
                half3 shadow = lerp(half3(.66h, .66h, .86h), half3(.94h, .83h, .86h), cheek);
                half3 tone = lerp(shadow, half3(1.04h, 1.025h, 1.01h), lit);
                // Paint supplies the divisions inside a lock. A broad light on the
                // double-sided hair sheets keeps small changes of normal quiet.
                half3 hairTone = lerp(half3(.84h,.85h,.96h), half3(1.12h,1.09h,1.05h),
                                      smoothstep(-.65h,.62h,light));
                tone = lerp(tone, hairTone, hair);
                pigment *= lerp(tone, half3(1,1,1), max(_ExpressionLayer, .82h * cheek));

                // A coloured inner edge and the brushwork fit in the same surface pass.
                half edge = 1 - smoothstep(.065h, .24h, abs(dot(n, UNITY_MATRIX_V[2].xyz)));
                pigment *= 1 - edge * (1 - .66h * lit) * (.24h - .11h * hair)
                              * (1 - cheek) * (1 - _ExpressionLayer);
                return half4(pigment, 1);
            }
            ENDCG
        }
    }
}
