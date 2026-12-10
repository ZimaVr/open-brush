// Copyright 2026 The Open Brush Authors
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//      http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

// Soft Lowlighter: the darkening counterpart of Brush/Special/SoftHighlighter.
//
// SoftHighlighter is additive (Blend SrcAlpha One): every overlapping pass adds
// colour, so values only go up. This shader is multiplicative (Blend DstColor Zero):
// every overlapping pass multiplies what is behind it by a factor in [0, 1], so
// values only go down.
//
//   factor = lerp(1, brushColor, k)     k = texAlpha * vertexAlpha * _Opacity * _Strength
//   result = framebuffer * factor
//
// With a black brush colour each pass removes a fraction k of the light behind it.
// With a coloured brush each pass tints towards that hue and darkens. Repeated passes
// converge towards black. A white brush colour has no effect at all.
//
// Why multiply and not reverse-subtract (BlendOp RevSub): subtraction can write
// negative values into a signed half-float HDR target, which then show up as
// artifacts through bloom/post. Multiplying by [0, 1] can never leave [0, dst].
Shader "Brush/Special/SoftLowlighter" {
Properties {
  _MainTex ("Texture", 2D) = "white" {}
  _Opacity ("Opacity", Range(0, 1)) = 1
  // Fraction of darkening applied per pass at the centre of the stroke.
  // Lower = softer build-up (more passes to reach dark tones).
  _Strength ("Strength Per Pass", Range(0, 1)) = 0.35
  // Read by App.cs and the Lua API; see Stroke.SetShaderClipping.
  _Dissolve ("Dissolve", Range(0, 1)) = 1
  _ClipStart ("Clip Start", Float) = 0
  _ClipEnd ("Clip End", Float) = -1
}

Category {
  Tags { "Queue"="Transparent" "IgnoreProjector"="True" "RenderType"="Transparent" "DisableBatching"="True" }
  Blend DstColor Zero
  AlphaTest Greater .01
  // RGB only: writing alpha would multiply the framebuffer alpha down, and on Quest the
  // compositor treats eye-buffer alpha < 1 as a hole showing passthrough (same as Brush/Darken).
  ColorMask RGB
  Cull Off Lighting Off ZWrite Off Fog { Color (0,0,0,0) }

  SubShader {
    Pass {

      CGPROGRAM
      #pragma multi_compile __ SHADER_SCRIPTING_ON
      #pragma vertex vert
      #pragma fragment frag
      #pragma multi_compile __ ODS_RENDER ODS_RENDER_CM
      #include "UnityCG.cginc"
      #include "Packages/com.icosa.open-brush-unity-tools/Runtime/Shaders/Include/Brush.cginc"

      sampler2D _MainTex;
      float4 _MainTex_ST;

      uniform half _ClipStart;
      uniform half _ClipEnd;
      uniform half _Dissolve;
      uniform half _Opacity;
      uniform half _Strength;

      struct appdata_t {
        float4 vertex : POSITION;
        fixed4 color : COLOR;
        float3 normal : NORMAL;
        float2 texcoord : TEXCOORD0;
        uint id : SV_VertexID;

        UNITY_VERTEX_INPUT_INSTANCE_ID
      };

      struct v2f {
        float4 pos : POSITION;
        fixed4 color : COLOR;
        float2 texcoord : TEXCOORD0;
        float2 id : TEXCOORD2;

        UNITY_VERTEX_OUTPUT_STEREO
      };

      v2f vert (appdata_t v)
      {
        PrepForOds(v.vertex);

        v2f o;

        UNITY_SETUP_INSTANCE_ID(v);
        UNITY_INITIALIZE_OUTPUT(v2f, o);
        UNITY_INITIALIZE_VERTEX_OUTPUT_STEREO(o);

        o.texcoord = TRANSFORM_TEX(v.texcoord, _MainTex);
        o.color = TbVertToNative(v.color);
        o.pos = UnityObjectToClipPos(v.vertex);
        o.id = (float2)v.id;
        return o;
      }

      fixed4 frag (v2f i) : COLOR
      {
        #ifdef SHADER_SCRIPTING_ON
        if (_ClipEnd > 0 && !(i.id.x > _ClipStart && i.id.x < _ClipEnd)) discard;
        if (_Dissolve < 1 && Dither8x8(i.pos.xy) >= _Dissolve) discard;
        #endif

        // Same soft-edged mask texture as SoftHighlighter; only its alpha is used.
        half mask = tex2D(_MainTex, i.texcoord).a;
        half k = saturate(mask * i.color.a * _Opacity * _Strength);

        // Multiplicative factor: 1 = no change, brush colour = full darkening.
        half3 factor = lerp(half3(1, 1, 1), saturate(i.color.rgb), k);
        return half4(factor, 1);
      }
      ENDCG
    }
  }
}
}
