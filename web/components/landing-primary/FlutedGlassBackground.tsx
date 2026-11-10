"use client";

import { useEffect, useRef } from "react";

interface FlutedGlassBackgroundProps {
  /** Array of hex colors for the refraction ramp, from darkest to lightest (2 to 5 colors). */
  colors?: string[];
  /** Number of vertical fluted glass ribs across the width. Default: 36 */
  flutes?: number;
  /** Strength of optical refraction bending. Default: 0.85 */
  distortion?: number;
  /** Sharpness of the specular gleam along flute ridges. Default: 0.9 */
  highlight?: number;
  /** Frosted glass diffusion blur. Default: 0.8 */
  blur?: number;
  /** Speed of wave animation drift. Default: 0.45 */
  speed?: number;
  /** Micro film grain to eliminate banding. Default: 0.02 */
  grain?: number;
  /** Internal render resolution scale (0.5 to 0.85). Default: 0.65 */
  quality?: number;
  /** Target max framerate (e.g. 60). Default: 60 */
  maxFps?: number;
  /** CSS class for wrapper */
  className?: string;
}

// Authentic AIDesigner fluted glass palette: pitch black -> deep midnight slate -> luxury dark indigo/charcoal
// Exactly matching data-aifx-colors="#000000,#212235,#0a0a0a"
const DEFAULT_BRAND_COLORS = [
  "#000000",
  "#121320",
  "#212235",
  "#3d3b4e",
  "#0a0a0a",
];

const DEFAULT_LIGHT_COLORS = [
  "#fff7ed",
  "#ffedd5",
  "#ffd0b0",
  "#ffe4d0",
  "#fffbf5",
];

function hexToRgb(hex: string): [number, number, number] {
  let clean = hex.replace("#", "").trim();
  if (clean.length === 3 || clean.length === 4) {
    clean = clean
      .split("")
      .map((c) => c + c)
      .join("");
  }
  if (clean.length >= 6) {
    clean = clean.slice(0, 6);
  }
  const val = parseInt(clean, 16);
  if (Number.isNaN(val)) return [0, 0, 0];
  return [
    ((val >> 16) & 255) / 255,
    ((val >> 8) & 255) / 255,
    (val & 255) / 255,
  ];
}

const VERTEX_SHADER_SRC = `
attribute vec2 a_pos;
varying vec2 v_uv;
void main() {
  v_uv = a_pos * 0.5 + 0.5;
  gl_Position = vec4(a_pos, 0.0, 1.0);
}
`;

/**
 * High-End Architectural Fluted Glass Shader (AIDesigner Pure Glass Optics):
 * - Authentic cylindrical lens refraction with true mirrored ray crossing
 * - Deep slate-indigo glass palette (#000000, #212235, #0a0a0a) — zero muddy brown stage curtains
 * - Smooth liquid caustics with natural title exclusion for pristine typography contrast
 * - High-speed 3-tap frosted diffusion with chromatic dispersion (locked 60/120fps)
 */
const FRAGMENT_SHADER_SRC = `
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif

varying vec2 v_uv;
uniform vec2 u_res;
uniform float u_time;
uniform float u_speed;
uniform float u_flutes;
uniform float u_distortion;
uniform float u_highlight;
uniform float u_blur;
uniform float u_grain;
uniform vec3 u_c0, u_c1, u_c2, u_c3, u_c4;

float hash(vec2 p) {
  return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453123);
}

// Gamma-aware color ramp through the user palette in order (dark -> light)
vec3 ramp(float t) {
  float x = clamp(t, 0.0, 1.0) * 4.0;
  float f = fract(x);
  f = f * f * (3.0 - 2.0 * f);
  int idx = int(floor(x));
  vec3 a = (idx <= 0) ? u_c0 : ((idx == 1) ? u_c1 : ((idx == 2) ? u_c2 : ((idx == 3) ? u_c3 : u_c4)));
  vec3 b = (idx <= 0) ? u_c1 : ((idx == 1) ? u_c2 : ((idx == 2) ? u_c3 : u_c4));
  return sqrt(mix(a * a, b * b, f));
}

// Fluid atmospheric light field behind the glass
float fieldLum(vec2 p, float t) {
  float aspect = u_res.x / max(u_res.y, 1.0);

  // Flow coordinates (15-degree drift)
  vec2 fdir = vec2(cos(0.26), sin(0.26));
  vec2 rp = vec2(dot(p, fdir), dot(p, vec2(-fdir.y, fdir.x)));
  vec2 w = vec2(rp.x * 0.55, rp.y * 1.3);
  w.x -= t * 0.25;

  // Liquid harmonic wave caustics
  float w1 = sin(w.x * 1.4 + w.y * 1.8 - t * 0.6);
  float w2 = cos(w.x * 2.1 - w.y * 1.5 + t * 0.45);
  float caustics = (w1 * 0.5 + w2 * 0.5) * 0.5 + 0.5;

  // Drifting luminous core (subtle overhead aurora)
  vec2 sun = vec2(0.5 * aspect, 0.85) + vec2(0.35 * sin(t * 0.35), 0.15 * cos(t * 0.28));
  float aurora = exp(-2.4 * length(p - sun)) * 0.55;

  float v = caustics * 0.55 + aurora * 0.65;

  // Title place clearance: calm, dark negative space for the headline
  vec2 titlePos = vec2(0.5 * aspect, 0.72);
  float titleDist = length(vec2(p.x - titlePos.x, (p.y - titlePos.y) * 1.8));
  float titleMask = smoothstep(0.18, 0.68, titleDist);
  v *= mix(0.12, 1.0, titleMask);

  return clamp(v * 1.15, 0.0, 1.0);
}

vec3 sceneCol(vec2 p, float t) {
  return ramp(fieldLum(p, t));
}

float lumOf(vec3 c) {
  return dot(c, vec3(0.299, 0.587, 0.114));
}

void main() {
  float aspect = u_res.x / max(u_res.y, 1.0);
  float t = u_time * u_speed * 0.5;
  vec2 p0 = vec2(v_uv.x * aspect, v_uv.y);

  // Cylindrical fluting geometry
  float ribW = aspect / u_flutes;
  float fx = p0.x / ribW;
  float cell = floor(fx);
  float local = fract(fx);
  float rnd = hash(vec2(cell, 7.31));
  float s = local - 0.5;

  // True cylindrical-lens curvature: steep at rims, near-linear at center
  float slope = clamp(s / sqrt(max(0.25 - s * s, 0.005)), -3.2, 3.2);
  float pull = u_distortion * ribW * 1.05;
  float shift = slope * pull + (rnd - 0.5) * ribW * 0.04 * u_distortion;
  vec2 base = vec2(p0.x - shift, p0.y);

  // Frosted transmission diffusion
  float bendAmt = clamp(abs(slope) * 0.45, 0.0, 1.0);
  float smear = u_blur * (0.003 + 0.024 * bendAmt) * aspect;

  vec3 col = sceneCol(base, t) * 0.46;
  vec3 cLeft = sceneCol(vec2(base.x - smear, base.y), t);
  vec3 cRight = sceneCol(vec2(base.x + smear, base.y), t);
  col += (cLeft + cRight) * 0.27;

  // Chromatic dispersion follows bend angle
  float disp = 0.5 * bendAmt;
  col.r = mix(col.r, cLeft.r, disp);
  col.b = mix(col.b, cRight.b, disp);

  float L = lumOf(col);

  // Specular gleam along flute ridges (proportional to refracted contrast)
  float edge = smoothstep(0.34, 0.5, abs(s));
  float diff = abs(lumOf(cLeft) - lumOf(cRight));
  float gleam = pow(edge, 2.2) * clamp(diff * 4.2, 0.0, 1.0) * u_highlight;
  vec3 gleamTint = mix(ramp(0.95), vec3(1.0, 0.96, 0.92), 0.5);
  col += gleam * 0.32 * gleamTint * (0.4 + 0.8 * L);

  // Hairline pane separation (subtle dark seam groove)
  float seam = exp(-pow(min(local, 1.0 - local) * 36.0, 1.6));
  col *= 1.0 - 0.07 * seam;

  // Cylindrical glass rod face sheen
  float face = sqrt(max(0.25 - s * s, 0.0)) * 2.0;
  col *= 0.94 + 0.10 * face;

  // Banding-free micro film grain
  float g = hash(gl_FragCoord.xy + fract(t * 7.0) * 101.0);
  col += (g - 0.5) * (0.008 + u_grain * 0.20);
  col = clamp(col, 0.0, 1.0);

  // Alpha falloff: dark background remains 100% transparent black
  float alpha = clamp(L * 1.35 + gleam * 0.5, 0.0, 1.0);

  gl_FragColor = vec4(col, alpha);
}
`;

export function FlutedGlassBackground({
  colors = DEFAULT_BRAND_COLORS,
  flutes = 36,
  distortion = 0.85,
  highlight = 0.9,
  blur = 0.8,
  speed = 0.45,
  grain = 0.02,
  quality = 0.65,
  maxFps = 60,
  className = "",
}: FlutedGlassBackgroundProps) {
  const containerRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const container = containerRef.current;
    if (!container) return;

    // Create high-performance WebGL canvas
    const canvas = document.createElement("canvas");
    canvas.style.cssText =
      "position:absolute;inset:0;width:100%;height:100%;display:block;pointer-events:none;transform:translateZ(0);";
    container.appendChild(canvas);

    const gl =
      canvas.getContext("webgl", {
        alpha: true,
        antialias: false,
        depth: false,
        stencil: false,
        preserveDrawingBuffer: false,
        powerPreference: "low-power",
      }) ??
      (canvas.getContext("experimental-webgl", {
        alpha: true,
        antialias: false,
        depth: false,
        stencil: false,
        powerPreference: "low-power",
      }) as WebGLRenderingContext | null);

    if (!gl) {
      canvas.remove();
      return;
    }

    function createShader(type: number, src: string): WebGLShader | null {
      if (!gl) return null;
      const shader = gl.createShader(type);
      if (!shader) return null;
      gl.shaderSource(shader, src);
      gl.compileShader(shader);
      if (!gl.getShaderParameter(shader, gl.COMPILE_STATUS)) {
        console.warn("[FlutedGlass] Shader compile error:", gl.getShaderInfoLog(shader));
        gl.deleteShader(shader);
        return null;
      }
      return shader;
    }

    const vs = createShader(gl.VERTEX_SHADER, VERTEX_SHADER_SRC);
    const fs = createShader(gl.FRAGMENT_SHADER, FRAGMENT_SHADER_SRC);
    if (!vs || !fs) {
      canvas.remove();
      return;
    }

    const program = gl.createProgram();
    if (!program) {
      canvas.remove();
      return;
    }
    gl.attachShader(program, vs);
    gl.attachShader(program, fs);
    gl.linkProgram(program);

    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      console.warn("[FlutedGlass] Program link error:", gl.getProgramInfoLog(program));
      gl.deleteProgram(program);
      canvas.remove();
      return;
    }

    gl.useProgram(program);

    // Full-screen quad buffer
    const buffer = gl.createBuffer();
    gl.bindBuffer(gl.ARRAY_BUFFER, buffer);
    gl.bufferData(
      gl.ARRAY_BUFFER,
      new Float32Array([-1, -1, 3, -1, -1, 3]),
      gl.STATIC_DRAW,
    );

    const posAttr = gl.getAttribLocation(program, "a_pos");
    gl.enableVertexAttribArray(posAttr);
    gl.vertexAttribPointer(posAttr, 2, gl.FLOAT, false, 0, 0);

    gl.enable(gl.BLEND);
    gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

    // Uniform cache
    const uniformCache = new Map<string, WebGLUniformLocation | null>();
    function getLoc(name: string): WebGLUniformLocation | null {
      if (!gl || !program) return null;
      if (!uniformCache.has(name)) {
        uniformCache.set(name, gl.getUniformLocation(program, name));
      }
      return uniformCache.get(name) ?? null;
    }

    function setColor(name: string, hex: string) {
      if (!gl) return;
      const [r, g, b] = hexToRgb(hex);
      const loc = getLoc(name);
      if (loc) gl.uniform3f(loc, r, g, b);
    }

    function set1f(name: string, v: number) {
      if (!gl) return;
      const loc = getLoc(name);
      if (loc) gl.uniform1f(loc, v);
    }

    function set2f(name: string, x: number, y: number) {
      if (!gl) return;
      const loc = getLoc(name);
      if (loc) gl.uniform2f(loc, x, y);
    }

    // Apply uniforms (aware of light/dark theme)
    const isLightMode = typeof document !== "undefined" && document.documentElement.getAttribute("data-theme") === "light";
    const resolvedColors = colors ? colors : (isLightMode ? DEFAULT_LIGHT_COLORS : DEFAULT_BRAND_COLORS);
    const activeColors = resolvedColors.slice(0, 5);
    const uniformNames = ["u_c0", "u_c1", "u_c2", "u_c3", "u_c4"];
    function applyColorUniforms(cols: string[]) {
      uniformNames.forEach((name, i) => {
        setColor(name, cols[Math.min(i, cols.length - 1)]);
      });
    }
    applyColorUniforms(activeColors);

    // Watch for theme changes so the shader caustics transition seamlessly
    const themeObserver = new MutationObserver((mutations) => {
      for (const m of mutations) {
        if (m.attributeName === "data-theme") {
          const isLight = document.documentElement.getAttribute("data-theme") === "light";
          const next = colors ?? (isLight ? DEFAULT_LIGHT_COLORS : DEFAULT_BRAND_COLORS);
          applyColorUniforms(next);
        }
      }
    });
    themeObserver.observe(document.documentElement, {
      attributes: true,
      attributeFilter: ["data-theme"],
    });

    set1f("u_speed", speed);
    set1f("u_flutes", flutes);
    set1f("u_distortion", distortion);
    set1f("u_highlight", highlight);
    set1f("u_blur", blur);
    set1f("u_grain", grain);

    // Dynamic resolution scaling capped at optimal buffer size
    function resize() {
      if (!gl || !container) return;
      const dpr = Math.min(window.devicePixelRatio || 1, 1.5);
      const targetW = Math.min(container.clientWidth * dpr * quality, 960);
      const targetH = Math.min(container.clientHeight * dpr * quality, 640);
      const w = Math.max(1, Math.round(targetW));
      const h = Math.max(1, Math.round(targetH));
      if (canvas.width !== w || canvas.height !== h) {
        canvas.width = w;
        canvas.height = h;
        gl.viewport(0, 0, w, h);
        set2f("u_res", w, h);
        if (reduceMotion) {
          drawFrame(0);
        }
      }
    }

    const motionQuery = typeof window !== "undefined" ? window.matchMedia("(prefers-reduced-motion: reduce)") : null;
    let reduceMotion = motionQuery?.matches ?? false;

    function drawFrame(timeSec: number) {
      if (!gl || !program) return;
      gl.useProgram(program);
      set1f("u_time", timeSec);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
    }

    // Render loop with FPS throttle
    let animId = 0;
    let isVisible = true;
    let lastFrameTime = performance.now();
    const minFrameInterval = maxFps > 0 ? 1000 / maxFps - 1.5 : 0;
    const startTime = performance.now();

    function render(now: number) {
      if (!gl || !container) return;
      if (!isVisible) return;
      if (reduceMotion) {
        drawFrame(0);
        return;
      }

      const timeSinceLast = now - lastFrameTime;
      if (timeSinceLast < minFrameInterval) {
        animId = requestAnimationFrame(render);
        return;
      }
      lastFrameTime = now;

      drawFrame((now - startTime) / 1000);

      animId = requestAnimationFrame(render);
    }

    const onMotionChange = (e: MediaQueryListEvent) => {
      reduceMotion = e.matches;
      if (reduceMotion) {
        cancelAnimationFrame(animId);
        animId = 0;
        drawFrame(0);
      } else if (isVisible && !animId) {
        lastFrameTime = performance.now();
        animId = requestAnimationFrame(render);
      }
    };
    motionQuery?.addEventListener("change", onMotionChange);

    resize();

    // IntersectionObserver to pause loop completely when offscreen
    const io = new IntersectionObserver(
      ([entry]) => {
        isVisible = entry.isIntersecting;
        if (isVisible && !animId && !reduceMotion) {
          lastFrameTime = performance.now();
          animId = requestAnimationFrame(render);
        } else if (isVisible && reduceMotion) {
          drawFrame(0);
        }
      },
      { threshold: 0.02 },
    );
    io.observe(container);

    // ResizeObserver
    const ro = new ResizeObserver(() => resize());
    ro.observe(container);

    // Initial render trigger
    if (reduceMotion) {
      drawFrame(0);
    } else {
      animId = requestAnimationFrame(render);
    }

    // Cleanup
    return () => {
      cancelAnimationFrame(animId);
      motionQuery?.removeEventListener("change", onMotionChange);
      themeObserver.disconnect();
      io.disconnect();
      ro.disconnect();
      canvas.remove();
      try {
        const loseContext = gl.getExtension("WEBGL_lose_context");
        loseContext?.loseContext();
      } catch {
        // Ignored
      }
    };
  }, [
    colors,
    flutes,
    distortion,
    highlight,
    blur,
    speed,
    grain,
    quality,
    maxFps,
  ]);

  return (
    <div
      ref={containerRef}
      data-aifx="fluted-glass"
      data-aifx-colors={colors.join(",")}
      data-aifx-bg="#000000"
      className={`pointer-events-none absolute inset-0 -z-10 overflow-hidden ${className}`}
      aria-hidden="true"
    />
  );
}
