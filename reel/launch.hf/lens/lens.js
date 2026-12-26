// A lens: flat pictures of a page's parts, hung in space and filmed. Nothing here keeps time, so any frame can be drawn alone.
// A panel is a rectangle in space with a picture on it; a camera is a place, a target and a point in focus.
// One unit is one pixel of the flat page, x right, y down, z away. A camera at `flat` sees z = 0 exactly as the page is.
const W = 1920, H = 1080, MAX = 6;
export const LENS = H / 2 / Math.tan(Math.PI / 12);  // 30 degrees, bottom to top
export const flat = { at: [W / 2, H / 2, 0], dist: LENS, yaw: 0, pitch: 0, roll: 0, open: 0, look: 0 };

const add = (a, b, k = 1) => a.map((v, i) => v + b[i] * k), sub = (a, b) => add(a, b, -1);
const dot = (a, b) => a.reduce((s, v, i) => s + v * b[i], 0);
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const unit = a => { const l = Math.hypot(...a); return a.map(v => v / l); };
const DEG = Math.PI / 180;
export const mix = (a, b, k) => Array.isArray(a) ? a.map((v, i) => mix(v, b[i], k)) : a + (b - a) * k;

// a panel's own right and down, from its turn (yaw) and tilt (pitch) in degrees
export const axes = ({ yaw = 0, pitch = 0 }) => {
  const cy = Math.cos(yaw * DEG), sy = Math.sin(yaw * DEG), cp = Math.cos(pitch * DEG), sp = Math.sin(pitch * DEG);
  return { u: [cy, 0, sy], v: [sy * sp, cp, -cy * sp] };
};
// where a point of a panel's picture is, in space; x and y in the picture's own points
export const spot = (p, x, y, lift = 0) => {
  const { u, v } = axes(p), n = cross(u, v);
  return add(add(add(p.at, u, (x / p.pts[0] - .5) * p.size[0]), v, (y / p.pts[1] - .5) * p.size[1]), n, -lift);
};
const eye = c => {
  const y = c.yaw * DEG, p = c.pitch * DEG;
  const fwd = [Math.sin(y) * Math.cos(p), Math.sin(p), Math.cos(y) * Math.cos(p)];
  let right = unit(cross([0, 1, 0], fwd)), down = cross(fwd, right);
  const r = (c.roll || 0) * DEG, R = add(right.map(v => v * Math.cos(r)), down, Math.sin(r));
  return { pos: add(c.at, fwd, -c.dist), fwd, right: R, down: cross(fwd, R) };
};

const VERT = `#version 300 es
void main() { gl_Position = vec4(vec2(gl_VertexID & 1, gl_VertexID >> 1) * 4. - 1., 0, 1); }`;
const HEAD = `#version 300 es
precision highp float; out vec4 o; const vec2 R = vec2(${W}., ${H}.);`;

const STAGE = `${HEAD}
uniform vec3 eye, fwd, rt, dn, light; uniform float look; uniform vec2 drift; uniform sampler2D back; uniform int n;
uniform sampler2D pic[${MAX}]; uniform vec3 at[${MAX}], u[${MAX}], v[${MAX}]; uniform vec2 size[${MAX}], px[${MAX}];
uniform float round_[${MAX}], show[${MAX}], shade[${MAX}], edge[${MAX}];
float box(vec2 p, vec2 b, float r) { vec2 q = abs(p) - b + r; return length(max(q, 0.)) + min(max(q.x, q.y), 0.) - r; }
// the picture as a display shows it: near enough, each pixel is three lamps
vec4 screen(sampler2D s, vec2 uv, vec2 px, vec2 gx, vec2 gy) {
  vec4 c = textureGrad(s, uv, gx, gy);
  vec2 q = uv * px; float foot = max(length(gx * px), length(gy * px)), near = smoothstep(.5, .16, foot) * look;
  if (near > 0.) {
    vec4 hard = textureLod(s, (floor(q) + .5) / px, 0.);
    vec2 f = fract(q); vec3 lamp = 1. - smoothstep(.1, .2 + foot, abs(f.x - vec3(1, 3, 5) / 6.));
    float row = smoothstep(0., .06 + foot, f.y) * smoothstep(0., .06 + foot, 1. - f.y);
    c = mix(c, vec4(hard.rgb * mix(vec3(1), lamp * row * 3.1, .72), hard.a), near);
  }
  return c;
}
#define PANEL(i) { \\
  vec3 N = cross(u[i], v[i]); float t = dot(at[i] - eye, N) / dot(ray, N); vec3 hit = eye + ray * t; \\
  vec2 p = vec2(dot(hit - at[i], u[i]), dot(hit - at[i], v[i])), uv = p / size[i] + .5; \\
  vec2 gx = dFdx(uv), gy = dFdy(uv); \\
  if (i < n && t > 0.) { \\
    float d = box(p, size[i] * .5, round_[i]), aa = max(length(vec2(dFdx(d), dFdy(d))), 1e-4); \\
    float ds = box(p - vec2(0, shade[i] * .4), size[i] * .5, round_[i]); \\
    if (shade[i] > 0.) c *= 1. - .5 * show[i] * exp(-pow(max(ds + shade[i] * .3, 0.) / shade[i], 2.) * 2.) ; \\
    float in_ = smoothstep(.5, -.5, d / aa), rim = smoothstep(.5, -.5, (d - edge[i]) / aa); \\
    c = mix(c, vec3(.55, .58, .75), (rim - in_) * .16 * show[i]); \\
    vec4 s = in_ > 0. && show[i] > 0. ? screen(pic[i], clamp(uv, 0., 1.), px[i], gx, gy) : vec4(0); \\
    float facing = abs(dot(ray, N)) / length(ray); \\
    vec3 lit = s.rgb * mix(1., .68 + .3 * exp(-dot(hit - light, hit - light) / 360000.), look); \\
    lit += look * s.a * vec3(.5, .55, 1.) * .10 * pow(1. - facing, 3.); \\
    float a = in_ * show[i]; c = c * (1. - a * s.a) + lit * a; \\
    if (a * s.a > .5 || (edge[i] > 0. && rim * show[i] > .5)) z = t; \\
  } }
void main() {
  vec2 f = vec2(gl_FragCoord.x, R.y - gl_FragCoord.y);
  vec3 ray = fwd + (rt * (f.x - R.x * .5) + dn * (f.y - R.y * .5)) / ${LENS.toFixed(4)};
  vec3 c = texture(back, f / R + drift * look).rgb; float z = 9000.;
  ${Array.from({ length: MAX }, (_, i) => `PANEL(${i})`).join("\n  ")}
  o = vec4(c, z / 1000.);
}`;

// out of focus: a disc of light, gathered along a golden-angle spiral; the depth is in alpha
const FOCUS = `${HEAD}
uniform sampler2D src; uniform float far, open, most;
float disc(float z) { return min(open * abs(z - far) / z, most); }
void main() {
  vec2 uv = gl_FragCoord.xy / R; vec4 mid = texture(src, uv); vec3 sum = mid.rgb; float w = 1., own = disc(mid.a);
  if (most > .6) {
    float turn = fract(52.9829189 * fract(dot(gl_FragCoord.xy, vec2(.06711056, .00583715)))) * 6.2831853;
    for (int i = 1; i <= TAPS; i++) {
      float r = sqrt(float(i) / float(TAPS)) * most, a = float(i) * 2.39996323 + turn;
      vec4 s = texture(src, uv + vec2(cos(a), sin(a)) * r / R);
      float d = disc(s.a); if (s.a > mid.a) d = min(d, own * 2.);
      float m = smoothstep(r - 1., r + 1., d); sum += mix(sum / w, s.rgb, m); w += 1.;
    }
  }
  o = vec4(sum / w, 1);
}`;
const SMALL = `${HEAD}
uniform sampler2D src; uniform vec2 step_; uniform float cut;
void main() {
  vec2 uv = gl_FragCoord.xy / (R / 4.); vec3 c = vec3(0); float w = 0.;
  for (int i = -6; i <= 6; i++) { float g = exp(-float(i * i) / 14.); c += max(texture(src, uv + step_ * float(i)).rgb - cut, 0.) * g; w += g; }
  o = vec4(c / w, 1);
}`;
const PRINT = `${HEAD}
uniform sampler2D src, glow; uniform float look, grain;
float rnd(vec2 p) { vec3 q = fract(vec3(p.xyx) * .1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
void main() {
  vec2 uv = gl_FragCoord.xy / R; vec3 c = texture(src, uv).rgb;
  vec3 g = c + texture(glow, uv).rgb * .3; g = mix(g, .8 + .2 * (1. - exp(-(g - .8) * 3.)), step(.8, g));
  vec2 e = uv - .5; g *= 1. - .55 * dot(e, e);
  c = clamp(mix(c, g, look), 0., 1.);
  c = mix(c * 12.92, 1.055 * pow(c, vec3(1. / 2.4)) - .055, step(.0031308, c));
  o = vec4(c + (rnd(gl_FragCoord.xy + grain * 61.7) - .5) * mix(1., 5., look) / 255., 1);
}`;

export const lens = canvas => {
  canvas.width = W; canvas.height = H;
  const gl = canvas.getContext("webgl2", { antialias: false, preserveDrawingBuffer: true, alpha: false });
  gl.getExtension("EXT_color_buffer_float"); const aniso = gl.getExtension("EXT_texture_filter_anisotropic");
  const build = frag => {
    const p = gl.createProgram();
    for (const [k, s] of [[gl.VERTEX_SHADER, VERT], [gl.FRAGMENT_SHADER, frag]]) {
      const x = gl.createShader(k); gl.shaderSource(x, s); gl.compileShader(x);
      if (!gl.getShaderParameter(x, gl.COMPILE_STATUS)) throw Error(gl.getShaderInfoLog(x)); gl.attachShader(p, x);
    }
    gl.linkProgram(p); const at = {}; return { p, at: k => at[k] ??= gl.getUniformLocation(p, k) };
  };
  const stage = build(STAGE), small = build(SMALL), print = build(PRINT), focus = {};
  const target = (w, h) => {
    const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t); gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA16F, w, h);
    for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
    const f = gl.createFramebuffer(); gl.bindFramebuffer(gl.FRAMEBUFFER, f); gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, t, 0);
    return { t, f, w, h };
  };
  const seen = target(W, H), sharp = target(W, H), a = target(W / 4, H / 4), b = target(W / 4, H / 4);
  const pass = (prog, to, pics, nums) => {
    gl.useProgram(prog.p); gl.bindFramebuffer(gl.FRAMEBUFFER, to ? to.f : null); gl.viewport(0, 0, to ? to.w : W, to ? to.h : H);
    Object.entries(pics).forEach(([k, t], i) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, t); gl.uniform1i(prog.at(k), i); });
    for (const k in nums) { const v = [nums[k]].flat(); gl["uniform" + v.length + "fv"](prog.at(k), v); }
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  return {
    picture(img) {
      const t = gl.createTexture(); gl.bindTexture(gl.TEXTURE_2D, t);
      gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, false);
      gl.texImage2D(gl.TEXTURE_2D, 0, gl.SRGB8_ALPHA8, gl.RGBA, gl.UNSIGNED_BYTE, img); gl.generateMipmap(gl.TEXTURE_2D);
      for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
      if (aniso) gl.texParameterf(gl.TEXTURE_2D, aniso.TEXTURE_MAX_ANISOTROPY_EXT, 4);
      return { t, px: [img.width, img.height] };
    },
    drop(p) { gl.deleteTexture(p.t); },
    // back: a picture behind everything; panels: back to front; cam: see flat, plus focus, a point in space
    draw({ back, panels, cam, frame = 0 }) {
      const e = eye(cam), on = panels.filter(p => p.show !== 0), ax = on.map(axes);
      const all = (k, f) => gl[k](stage.at(f[0]), f[1]);
      gl.useProgram(stage.p); gl.uniform1i(stage.at("n"), on.length);
      gl.uniform1iv(stage.at("pic"), Array.from({ length: MAX }, (_, i) => i + 1));
      if (on.length) {
        all("uniform3fv", ["at", on.flatMap(p => p.at)]); all("uniform3fv", ["u", ax.flatMap(x => x.u)]); all("uniform3fv", ["v", ax.flatMap(x => x.v)]);
        all("uniform2fv", ["size", on.flatMap(p => p.size)]); all("uniform2fv", ["px", on.flatMap(p => p.pic.px)]);
        for (const [k, name, d] of [["round_", "round", 0], ["show", "show", 1], ["shade", "shade", 0], ["edge", "edge", 0]]) all("uniform1fv", [k, on.map(p => p[name] ?? d)]);
      }
      for (let i = 0; i < MAX; i++) { gl.activeTexture(gl.TEXTURE1 + i); gl.bindTexture(gl.TEXTURE_2D, (on[i]?.pic || back).t); }
      const light = cam.focus || cam.at;
      pass(stage, seen, { back: back.t }, { eye: e.pos, fwd: e.fwd, rt: e.right, dn: e.down, light, look: cam.look, drift: [cam.yaw * .004, cam.pitch * .004] });
      const most = Math.min(cam.open, 34), taps = most < 6 ? 48 : most < 14 ? 96 : 144;
      focus[taps] ??= build(FOCUS.replaceAll("TAPS", taps));
      pass(focus[taps], sharp, { src: seen.t }, { far: dot(sub(cam.focus || cam.at, e.pos), e.fwd) / 1000, open: cam.open, most });
      let from = sharp;
      for (let i = 0; i < 3; i++) { pass(small, a, { src: from.t }, { step_: [(i + 1) / (W / 4), 0], cut: i ? 0 : .5 }); pass(small, b, { src: a.t }, { step_: [0, (i + 1) / (H / 4)], cut: 0 }); from = b; }
      pass(print, null, { src: sharp.t, glow: b.t }, { look: cam.look, grain: frame % 97 });
    },
  };
};
