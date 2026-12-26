// The app's own picture filters, for the browser. A port of converter/shim/overrides/AppKit_FilterShaders.m, step by step:
// the same constants and the same order, in GLSL instead of Metal.
const HEAD = `#version 300 es
precision highp float; precision highp int; precision highp sampler2D; precision highp usampler2D;
uniform float scale, tall; uniform vec2 first, size; uniform sampler2D a, b; uniform usampler2D found;
vec3 at(sampler2D t, ivec2 p) { return texelFetch(t, clamp(p, ivec2(0), textureSize(t, 0) - 1), 0).rgb; }
// Where this screen pixel is, in game pixels. "first" is the game pixel in the upper left corner.
vec2 screen() { return vec2(gl_FragCoord.x, tall - gl_FragCoord.y); }
vec2 place() { return screen() / scale + first; }
vec4 show(vec3 c) { c = clamp(c, 0., 1.); return vec4(mix(c * 12.92, 1.055 * pow(c, vec3(1. / 2.4)) - .055, step(.0031308, c)), 1); }
`;
const BLUR = step => `out vec4 color;
void main() {
  vec3 sum = vec3(0); float all = 0.;
  for (int i = -6; i <= 6; i++) { float w = exp(-float(i * i) / 12.); sum += w * at(a, ivec2(gl_FragCoord.xy) + i * ${step}); all += w; }
  color = vec4(sum / all, 1);
}`;
const STEPS = {
  off: `out vec4 color; void main() { color = show(at(a, ivec2(place()))); }`,
  across: BLUR("ivec2(1, 0)"),
  down: BLUR("ivec2(0, 1)"),
  // Divided by 1.4, because this texture can't hold more than 1. "crt" takes it back.
  beam: `out vec4 color;
void main() {
  float x = gl_FragCoord.x / scale; int near = int(floor(x - .5));
  vec3 line = vec3(0); float all = 0.;
  for (int i = -1; i <= 2; i++) { float d = x - (float(near + i) + .5), w = exp(-d * d / .32); line += w * at(a, ivec2(near + i, gl_FragCoord.y)); all += w; }
  float stripe = gl_FragCoord.x / max(scale / 2., 3.);
  color = vec4(line / all * (1. + .32 * cos(6.283185 * (stripe - vec3(0, 1, 2) / 3.))) / 1.4, 1);
}`,
  crt: `out vec4 color;
void main() {
  vec2 p = place(); int near = int(floor(p.y - .5)), x = int(p.x * scale);
  vec3 sum = vec3(0);
  for (int i = 0; i <= 1; i++) {
    vec3 line = at(a, ivec2(x, near + i)) * 1.4; float d = p.y - (float(near + i) + .5);
    vec3 width = mix(vec3(.23), vec3(.36), sqrt(min(line, 1.)));
    sum += line * exp(-d * d / (2. * width * width));
  }
  sum = sum * 1.3 + texture(b, p / size).rgb * .16;
  vec2 c = p / size * 2. - 1.; c *= c;
  color = show(sum * (1. - .16 * dot(c, c)));
}`,
  lcd: `out vec4 color;
float bar(float x, float from, float to, float soft) { return clamp((x - from) / soft + .5, 0., 1.) - clamp((x - to) / soft + .5, 0., 1.); }
void main() {
  vec2 p = place(), f = fract(p); vec3 c = at(a, ivec2(p)); float soft = 1. / scale, third = .88 / 3.;
  vec3 bars = vec3(bar(f.x, .06, .06 + third, soft), bar(f.x, .06 + third, .06 + 2. * third, soft), bar(f.x, .06 + 2. * third, .94, soft));
  float inside = bar(f.x, .06, .94, soft) * bar(f.y, .06, .94, soft);
  color = show(mix(c * .3, c * (.66 + 1.2 * bars), inside) * 1.15);
}`,
  edges: `out uvec4 color;
float apart(vec3 p, vec3 q) { vec3 d = p - q; float y = dot(d, vec3(.299, .587, .114)); return abs(y) * .9 + abs(d.b - y) * .28 + abs(d.r - y) * .36; }
bool same(vec3 p, vec3 q) { return apart(p, q) < .03; }
ivec2 right, down;
vec3 look(int x, int y) { return at(a, ivec2(gl_FragCoord.xy) + right * x + down * y); }
void main() {
  uvec4 all_ = uvec4(0); right = ivec2(1, 0); vec3 e = at(a, ivec2(gl_FragCoord.xy));
  for (int turn = 0; turn < 4; turn++) {
    down = ivec2(-right.y, right.x);
    vec3 b = look(0, -1), c = look(1, -1), d = look(-1, 0), r = look(1, 0), g = look(-1, 1), h = look(0, 1), i = look(1, 1);
    float along = apart(e, c) + apart(e, g) + apart(i, look(0, 2)) + apart(i, look(2, 0)) + 4. * apart(h, r);
    float across = apart(h, d) + apart(h, look(1, 2)) + apart(r, look(2, 1)) + apart(r, b) + 4. * apart(e, i);
    bool square = (same(r, b) || same(r, c)) && (same(h, d) || same(h, g)) && !same(e, c) && !same(e, g);
    if (along < across && !square && !same(e, r) && !same(e, h)) {
      float flat_ = apart(r, g), steep = apart(h, c);
      all_[turn] = 1u | (apart(e, r) <= apart(e, h) ? 2u : 0u) | (2. * flat_ <= steep && !same(e, g) && !same(d, g) ? 4u : 0u)
        | (flat_ >= 2. * steep && !same(e, c) && !same(b, c) ? 8u : 0u);
    }
    right = down;
  }
  color = all_;
}`,
  hd: `out vec4 color;
void main() {
  vec2 p = place(), f = fract(p) - .5; ivec2 cell = ivec2(p), from = ivec2(0), right = ivec2(1, 0);
  vec3 e = at(a, cell); uvec4 k4 = texelFetch(found, cell, 0); float soft = .75 / scale, most = 0.;
  for (int turn = 0; turn < 4; turn++) {
    ivec2 down = ivec2(-right.y, right.x); uint k = k4[turn];
    if (k != 0u) {
      vec2 q = vec2(dot(f, vec2(right)), dot(f, vec2(down)));
      float cut = smoothstep(-soft, soft, (q.x + q.y - .5) * .7071);
      if ((k & 4u) != 0u) cut = max(cut, smoothstep(-soft, soft, (q.x * .5 + q.y - .25) * .8944));
      if ((k & 8u) != 0u) cut = max(cut, smoothstep(-soft, soft, (q.x + q.y * .5 - .25) * .8944));
      if (cut > most) { most = cut; from = (k & 2u) != 0u ? right : down; }
    }
    right = down;
  }
  color = show(most > 0. ? mix(e, at(a, cell + from), most) : e);
}`,
};

/** Returns draw(image, filter, canvas, view), which paints an image of the game's own pixels onto a 2D canvas through a
 *  filter ("off", "crt", "hd", "lcd"). view = {x, y, columns} picks a part. Returns null where there's no WebGL 2. */
export function makeFilters() {
  const gl = document.createElement("canvas").getContext("webgl2", { antialias: false, preserveDrawingBuffer: true });
  if (!gl) return null;
  const programs = {};
  const build = name => {
    const p = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, `#version 300 es
void main() { gl_Position = vec4(gl_VertexID == 1 ? 3. : -1., gl_VertexID == 2 ? 3. : -1., 0, 1); }`], [gl.FRAGMENT_SHADER, HEAD + STEPS[name]]]) {
      const s = gl.createShader(kind);
      gl.shaderSource(s, source); gl.compileShader(s); gl.attachShader(p, s);
      if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(name + ": " + gl.getShaderInfoLog(s));
    }
    gl.linkProgram(p);
    return programs[name] = { p, at: Object.fromEntries(["scale", "tall", "first", "size", "a", "b", "found"].map(u => [u, gl.getUniformLocation(p, u)])) };
  };
  const texture = (format, w, h, image) => {
    const t = gl.createTexture(), whole = format === gl.RGBA8UI;
    gl.bindTexture(gl.TEXTURE_2D, t);
    if (image) gl.texImage2D(gl.TEXTURE_2D, 0, format, gl.RGBA, gl.UNSIGNED_BYTE, image);
    else gl.texStorage2D(gl.TEXTURE_2D, 1, format, w, h);
    for (const side of [gl.TEXTURE_WRAP_S, gl.TEXTURE_WRAP_T]) gl.texParameteri(gl.TEXTURE_2D, side, gl.CLAMP_TO_EDGE);
    for (const side of [gl.TEXTURE_MIN_FILTER, gl.TEXTURE_MAG_FILTER]) gl.texParameteri(gl.TEXTURE_2D, side, whole ? gl.NEAREST : gl.LINEAR);
    return Object.assign(t, { w: w ?? image.width, h: h ?? image.height });
  };
  gl.pixelStorei(gl.UNPACK_COLORSPACE_CONVERSION_WEBGL, gl.NONE);
  gl.bindVertexArray(gl.createVertexArray());
  const frame = gl.createFramebuffer(), kept = new Map();
  let values;
  const pass = (name, sources, to) => {
    const { p, at } = programs[name] ?? build(name);
    gl.useProgram(p);
    gl.bindFramebuffer(gl.FRAMEBUFFER, to ? frame : null);
    if (to) gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, to, 0);
    gl.viewport(0, 0, to?.w ?? gl.canvas.width, to?.h ?? gl.canvas.height);
    ["a", "b", "found"].forEach((u, i) => { gl.activeTexture(gl.TEXTURE0 + i); gl.bindTexture(gl.TEXTURE_2D, sources[u] ?? null); gl.uniform1i(at[u], i); });
    gl.uniform1f(at.scale, values.scale); gl.uniform1f(at.tall, gl.canvas.height);
    gl.uniform2f(at.first, ...values.first); gl.uniform2f(at.size, ...values.size);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  };
  return (image, filter, canvas, { x = 0, y = 0, columns = image.width } = {}) => {
    let k = kept.get(image);
    if (!k) {  // what doesn't depend on the size of the canvas is made once per picture
      const { width: w, height: h } = image, LIGHT = gl.SRGB8_ALPHA8;
      kept.set(image, k = { plain: texture(gl.RGBA8, null, null, image), light: texture(LIGHT, null, null, image), half: texture(LIGHT, w, h), glow: texture(LIGHT, w, h), edges: texture(gl.RGBA8UI, w, h) });
      values = { scale: 1, first: [0, 0], size: [w, h] };
      pass("across", { a: k.light }, k.half); pass("down", { a: k.half }, k.glow); pass("edges", { a: k.plain }, k.edges);
    }
    gl.canvas.width = canvas.width; gl.canvas.height = canvas.height;
    const scale = canvas.width / columns;
    values = { scale, first: [x, y], size: [image.width, image.height] };
    if (filter === "crt") {
      const wide = Math.min(Math.round(image.width * scale), gl.getParameter(gl.MAX_TEXTURE_SIZE));
      if (k.beams?.w !== wide) { gl.deleteTexture(k.beams ?? null); k.beams = texture(gl.SRGB8_ALPHA8, wide, image.height); }
      pass("beam", { a: k.light }, k.beams); pass("crt", { a: k.beams, b: k.glow });
    } else if (filter === "hd") pass("hd", { a: k.light, found: k.edges });
    else pass(filter, { a: k.light });
    canvas.getContext("2d").drawImage(gl.canvas, 0, 0);
  };
}
