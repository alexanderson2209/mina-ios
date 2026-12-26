// Three looks for the game's picture, each drawn from the game's own pixels (256 x rows): the finished picture is first
// shrunk back to them. The code is our own.
//   CRT  one glowing line per row, wider where it's bright, with fine red, green and blue stripes and a soft glow
//   HD   finds the diagonal edges between pixels and cuts the corners along them. Comparing the two diagonals of a 5x5
//        neighborhood, and leaving square corners alone, are ideas of Hyllian's xBR
//   LCD  every pixel is three colored bars with a dark gap around it, as on a handheld's screen
// The open iPhone Duo has almost 6 million pixels and shows up to 120 pictures a second, so whatever depends only on the
// game's pixel, or only on the column, is worked out once in a small texture.
#import "ShimFilters.h"
#import <os/lock.h>

typedef struct { float originX, originY, scale, unused, columns, rows, width, unused2; } Input;

static NSString *const kSource = @"#include <metal_stdlib>\nusing namespace metal;\n" @R"(
struct Input { float2 origin; float scale; float unused; float2 size; float width; float unused2; };
struct Corner { float4 position [[position]]; };
typedef texture2d<half> Texture;

vertex Corner cover(uint i [[vertex_id]]) { return {float4(i == 1 ? 3.0 : -1.0, i == 2 ? 3.0 : -1.0, 0, 1)}; }

static half3 at(Texture t, int2 p) { return t.read(uint2(clamp(p, int2(0), int2(t.get_width(), t.get_height()) - 1))).rgb; }

// The middle of each game pixel, where no edge has been stretched.
fragment half4 shrink(Corner in [[stage_in]], Texture screen [[texture(0)]], constant Input &u [[buffer(0)]]) {
    return half4(at(screen, int2(u.origin + in.position.xy * u.scale)), 1);
}

// CRT, three small steps: the glow, across and down, and the beam's way along each row, as wide as the screen.
static half4 blur(Texture t, int2 p, int2 step) {
    half3 sum = 0;
    half all = 0;
    for (int i = -6; i <= 6; i++) {
        half w = exp(-half(i * i) / 12);
        sum += w * at(t, p + i * step);
        all += w;
    }
    return half4(sum / all, 1);
}
fragment half4 glow_across(Corner in [[stage_in]], Texture t [[texture(0)]]) { return blur(t, int2(in.position.xy), int2(1, 0)); }
fragment half4 glow_down(Corner in [[stage_in]], Texture t [[texture(0)]]) { return blur(t, int2(in.position.xy), int2(0, 1)); }

fragment half4 beam(Corner in [[stage_in]], Texture t [[texture(0)]], constant Input &u [[buffer(0)]]) {
    float x = in.position.x * u.size.x / u.width;
    int near = int(floor(x - 0.5));
    half3 line = 0;
    half all = 0;
    for (int i = -1; i <= 2; i++) {
        half d = half(x - (float(near + i) + 0.5));
        half w = exp(-d * d / 0.32h);
        line += w * at(t, int2(near + i, int(in.position.y)));
        all += w;
    }
    float stripe = in.position.x / max(u.scale / 2, 3.0);
    half3 mask = 1 + 0.32h * half3(cos(6.283185 * (stripe - float3(0, 1, 2) / 3)));
    return half4(line / all * mask, 1);
}

static bool outside(float2 p, constant Input &u) { return any(p < 0) || any(p >= u.size); }

fragment half4 crt(Corner in [[stage_in]], Texture beams [[texture(0)]], Texture glow [[texture(1)]], constant Input &u [[buffer(0)]]) {
    constexpr sampler soft(filter::linear, address::clamp_to_edge);
    float2 p = (in.position.xy - u.origin) / u.scale;
    if (outside(p, u)) return half4(0, 0, 0, 1);
    int near = int(floor(p.y - 0.5));
    int x = int(in.position.x - u.origin.x);
    half3 sum = 0;
    for (int i = 0; i <= 1; i++) {
        half3 line = at(beams, int2(x, near + i));
        half d = half(p.y - (float(near + i) + 0.5));
        half3 width = mix(0.23h, 0.36h, sqrt(min(line, 1.0h)));
        sum += line * exp(-d * d / (2 * width * width));
    }
    sum = sum * 1.3h + glow.sample(soft, p / u.size).rgb * 0.16h;
    half2 c = half2(p / u.size * 2 - 1);
    c *= c;
    return half4(sum * (1 - 0.16h * dot(c, c)), 1);
}

static half bar(half x, half from, half to, half soft) { return saturate((x - from) / soft + 0.5h) - saturate((x - to) / soft + 0.5h); }

fragment half4 lcd(Corner in [[stage_in]], Texture t [[texture(0)]], constant Input &u [[buffer(0)]]) {
    float2 p = (in.position.xy - u.origin) / u.scale;
    if (outside(p, u)) return half4(0, 0, 0, 1);
    half3 c = at(t, int2(p));
    half2 f = half2(fract(p));
    half soft = half(1 / u.scale);
    half third = 0.88h / 3;
    half3 bars = half3(bar(f.x, 0.06h, 0.06h + third, soft), bar(f.x, 0.06h + third, 0.06h + 2 * third, soft), bar(f.x, 0.06h + 2 * third, 0.94h, soft));
    half inside = bar(f.x, 0.06h, 0.94h, soft) * bar(f.y, 0.06h, 0.94h, soft);
    return half4(mix(c * 0.3h, c * (0.66h + 1.2h * bars), inside) * 1.15h, 1);
}

static half apart(half3 a, half3 b) {
    half3 d = a - b;
    half y = dot(d, half3(0.299h, 0.587h, 0.114h));
    return abs(y) * 0.9h + abs(d.b - y) * 0.28h + abs(d.r - y) * 0.36h;
}
static bool same(half3 a, half3 b) { return apart(a, b) < 0.03h; }

// HD, per game pixel and corner: 1 an edge cuts it, 2 the color comes from the side, 4 and 8 the edge is flat or steep.
fragment uint4 edges(Corner in [[stage_in]], Texture t [[texture(0)]]) {
    int2 cell = int2(in.position.xy);
    half3 n[5][5];
    for (int y = 0; y < 5; y++) for (int x = 0; x < 5; x++) n[y][x] = at(t, cell + int2(x - 2, y - 2));
    half3 e = n[2][2];
    uint4 found = 0;
    int2 right = int2(1, 0);
    for (int turn = 0; turn < 4; turn++) {  // each turn looks at one corner as if it were the lower right one
        int2 down = int2(-right.y, right.x);
        auto look = [&](int x, int y) { int2 o = 2 + right * x + down * y; return n[o.y][o.x]; };
        half3 b = look(0, -1), c = look(1, -1), d = look(-1, 0), r = look(1, 0), g = look(-1, 1), h = look(0, 1), i = look(1, 1);
        half along = apart(e, c) + apart(e, g) + apart(i, look(0, 2)) + apart(i, look(2, 0)) + 4 * apart(h, r);
        half across = apart(h, d) + apart(h, look(1, 2)) + apart(r, look(2, 1)) + apart(r, b) + 4 * apart(e, i);
        // Both edges run straight on, and nothing of this color goes on diagonally: the end of a line or the corner of a
        // brick, which is meant to be square.
        bool square = (same(r, b) || same(r, c)) && (same(h, d) || same(h, g)) && !same(e, c) && !same(e, g);
        if (along < across && !square && !same(e, r) && !same(e, h)) {
            half flat = apart(r, g), steep = apart(h, c);
            found[turn] = 1 | (apart(e, r) <= apart(e, h) ? 2 : 0) | (2 * flat <= steep && !same(e, g) && !same(d, g) ? 4 : 0)
                | (flat >= 2 * steep && !same(e, c) && !same(b, c) ? 8 : 0);
        }
        right = down;
    }
    return found;
}

fragment half4 hd(Corner in [[stage_in]], Texture t [[texture(0)]], texture2d<uint> edge [[texture(1)]], constant Input &u [[buffer(0)]]) {
    float2 p = (in.position.xy - u.origin) / u.scale;
    if (outside(p, u)) return half4(0, 0, 0, 1);
    int2 cell = int2(p);
    half3 e = at(t, cell);
    uint4 found = edge.read(uint2(cell));
    if (all(found == 0)) return half4(e, 1);
    float2 f = fract(p) - 0.5;
    float soft = 0.75 / u.scale;
    float most = 0;
    int2 from = 0;
    int2 right = int2(1, 0);
    for (int turn = 0; turn < 4; turn++) {
        int2 down = int2(-right.y, right.x);
        uint k = found[turn];
        if (k) {
            float2 q = float2(dot(f, float2(right)), dot(f, float2(down)));
            float cut = smoothstep(-soft, soft, (q.x + q.y - 0.5) * 0.7071);
            if (k & 4) cut = max(cut, smoothstep(-soft, soft, (q.x * 0.5 + q.y - 0.25) * 0.8944));
            if (k & 8) cut = max(cut, smoothstep(-soft, soft, (q.x + q.y * 0.5 - 0.25) * 0.8944));
            if (cut > most) { most = cut; from = k & 2 ? right : down; }
        }
        right = down;
    }
    return half4(most > 0 ? mix(e, at(t, cell + from), half(most)) : e, 1);
}
)";

// All textures and passes work with light, not with screen values: reading and writing through the _sRGB format converts.
static const MTLPixelFormat kScreen = MTLPixelFormatBGRA8Unorm, kLight = MTLPixelFormatBGRA8Unorm_sRGB, kFine = MTLPixelFormatRGBA16Float;

static NSDictionary<NSString *, id<MTLRenderPipelineState>> *gPasses;  // set once, under the lock
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;

void ShimPrepareFilters(id<MTLDevice> device) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [device newLibraryWithSource:kSource options:nil completionHandler:^(id<MTLLibrary> library, NSError *error) {
            if (!library) { NSLog(@"SHIM can't build the filters: %@", error); return; }
            NSDictionary *formats = @{@"shrink": @(kScreen), @"glow_across": @(kFine), @"glow_down": @(kFine), @"beam": @(kFine), @"crt": @(kLight),
                                      @"edges": @(MTLPixelFormatRGBA8Uint), @"hd": @(kLight), @"lcd": @(kLight)};
            NSMutableDictionary *passes = [NSMutableDictionary dictionary];
            for (NSString *name in formats) {
                MTLRenderPipelineDescriptor *pass = [MTLRenderPipelineDescriptor new];
                pass.label = name;
                pass.vertexFunction = [library newFunctionWithName:@"cover"];
                pass.fragmentFunction = [library newFunctionWithName:name];
                pass.colorAttachments[0].pixelFormat = (MTLPixelFormat)[formats[name] unsignedIntegerValue];
                NSError *why;
                passes[name] = [device newRenderPipelineStateWithDescriptor:pass error:&why];
                if (!passes[name]) { NSLog(@"SHIM can't build the filter step %@: %@", name, why); return; }
            }
            os_unfair_lock_lock(&gLock);
            gPasses = passes;
            os_unfair_lock_unlock(&gLock);
        }];
    });
}

static id<MTLTexture> Texture(id<MTLDevice> device, NSUInteger width, NSUInteger height, MTLPixelFormat format) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:width height:height mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
    if (format == kScreen) d.usage |= MTLTextureUsagePixelFormatView;
    d.storageMode = MTLStorageModePrivate;
    return [device newTextureWithDescriptor:d];
}

BOOL ShimEncodeFilter(id<MTLCommandBuffer> commands, id<MTLTexture> picture, ShimFilter filter, int columns, int rows) {
    os_unfair_lock_lock(&gLock);
    NSDictionary<NSString *, id<MTLRenderPipelineState>> *passes = gPasses;
    os_unfair_lock_unlock(&gLock);
    if (!passes || filter <= ShimFilterOff || filter >= ShimFilterCount || columns <= 0 || rows <= 0 || picture.pixelFormat != kScreen) return NO;

    float width = picture.width, height = picture.height, scale = MIN(width / columns, height / rows);
    if (scale < 2) return NO;
    Input input = {(width - columns * scale) / 2, (height - rows * scale) / 2, scale, 0, columns, rows, roundf(columns * scale), 0};

    static id<MTLTexture> small, light, glowAcross, glow, beams, edges;  // the game's pixels, then what each filter needs
    if ((int)small.width != columns || (int)small.height != rows || beams.width != input.width) {
        id<MTLDevice> device = picture.device;
        small = Texture(device, columns, rows, kScreen);
        light = [small newTextureViewWithPixelFormat:kLight];
        glowAcross = Texture(device, columns, rows, kFine);
        glow = Texture(device, columns, rows, kFine);
        beams = Texture(device, input.width, rows, kFine);
        edges = Texture(device, columns, rows, MTLPixelFormatRGBA8Uint);
    }
    id<MTLTexture> screen = [picture newTextureViewWithPixelFormat:kLight];
    if (!light || !glowAcross || !glow || !beams || !edges || !screen) return NO;

    void (^draw)(NSString *, NSArray<id<MTLTexture>> *, id<MTLTexture>) = ^(NSString *name, NSArray<id<MTLTexture>> *from, id<MTLTexture> to) {
        MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
        pass.colorAttachments[0].texture = to;
        pass.colorAttachments[0].loadAction = MTLLoadActionDontCare;
        pass.colorAttachments[0].storeAction = MTLStoreActionStore;
        id<MTLRenderCommandEncoder> encoder = [commands renderCommandEncoderWithDescriptor:pass];
        [encoder setRenderPipelineState:passes[name]];
        for (NSUInteger i = 0; i < from.count; i++) [encoder setFragmentTexture:from[i] atIndex:i];
        [encoder setFragmentBytes:&input length:sizeof input atIndex:0];
        [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
        [encoder endEncoding];
    };
    draw(@"shrink", @[picture], small);
    if (filter == ShimFilterCRT) {
        draw(@"glow_across", @[light], glowAcross);
        draw(@"glow_down", @[glowAcross], glow);
        draw(@"beam", @[light], beams);
        draw(@"crt", @[beams, glow], screen);
    } else if (filter == ShimFilterHD) {
        draw(@"edges", @[small], edges);
        draw(@"hd", @[light, edges], screen);
    } else {
        draw(@"lcd", @[light], screen);
    }
    // The game's command buffers may not keep what they use, and a new size replaces the textures while one is running.
    NSArray *used = @[small, light, glowAcross, glow, beams, edges, screen];
    [commands addCompletedHandler:^(id<MTLCommandBuffer> done) { (void)used; }];
    return YES;
}
