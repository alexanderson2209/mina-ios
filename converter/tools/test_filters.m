// Runs the picture filters (shim/overrides/AppKit_FilterShaders.m) on this Mac.
//   test_filters                                              checks them with made-up pictures
//   test_filters PICTURE.png COLUMNSxROWS WIDTHxHEIGHT OUT    draws a picture of the game with each, as OUT-crt.png, ...
#import "../shim/overrides/ShimFilters.h"
#import <AppKit/AppKit.h>

static id<MTLDevice> gDevice;
static id<MTLCommandQueue> gQueue;
static int gFailed, gChecks;
#define CHECK(what, ...) do { gChecks++; if (!(what)) { gFailed++; printf("FAILED line %d: ", __LINE__); printf(__VA_ARGS__); printf("\n"); } } while (0)

typedef struct { int width, height; NSMutableData *pixels; } Shot;  // BGRA
static uint8_t *At(Shot p, int x, int y) { return (uint8_t *)p.pixels.mutableBytes + 4 * ((long)y * p.width + x); }

/// The game's picture as it reaches the screen: every game pixel is a block, and the rest is black.
static Shot Screen(int columns, int rows, int width, int height, void (^color)(int x, int y, uint8_t *bgr)) {
    Shot p = {width, height, [NSMutableData dataWithLength:4L * width * height]};
    float scale = MIN((float)width / columns, (float)height / rows), left = (width - columns * scale) / 2, top = (height - rows * scale) / 2;
    for (int y = 0; y < height; y++) for (int x = 0; x < width; x++) {
        int gx = floorf((x + 0.5f - left) / scale), gy = floorf((y + 0.5f - top) / scale);
        At(p, x, y)[3] = 255;
        if (gx >= 0 && gy >= 0 && gx < columns && gy < rows) color(gx, gy, At(p, x, y));
    }
    return p;
}

static Shot Filtered(Shot in, ShimFilter filter, int columns, int rows, double *milliseconds) {
    MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:in.width height:in.height mipmapped:NO];
    d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;  // what the game's screen texture allows
    d.storageMode = MTLStorageModeShared;
    id<MTLTexture> texture = [gDevice newTextureWithDescriptor:d];
    MTLRegion all = MTLRegionMake2D(0, 0, in.width, in.height);
    double best = 1e9;
    for (int i = 0; i < (milliseconds ? 60 : 1); i++) {
        [texture replaceRegion:all mipmapLevel:0 withBytes:in.pixels.bytes bytesPerRow:4 * in.width];
        id<MTLCommandBuffer> commands = [gQueue commandBufferWithUnretainedReferences];
        BOOL drawn = ShimEncodeFilter(commands, texture, filter, columns, rows);
        [commands commit];
        [commands waitUntilCompleted];
        CHECK(drawn == (filter != ShimFilterOff), "filter %d didn't draw", filter);
        CHECK(!commands.error, "filter %d: %s", filter, commands.error.description.UTF8String);
        best = MIN(best, (commands.GPUEndTime - commands.GPUStartTime) * 1000);
    }
    if (milliseconds) *milliseconds = best;
    Shot out = {in.width, in.height, [NSMutableData dataWithLength:in.pixels.length]};
    [texture getBytes:out.pixels.mutableBytes bytesPerRow:4 * in.width fromRegion:all mipmapLevel:0];
    return out;
}

static double Light(Shot p, int c) {
    double sum = 0;
    for (long i = 0; i < (long)p.width * p.height; i++) sum += pow(((uint8_t *)p.pixels.bytes)[4 * i + c] / 255.0, 2.2);
    return sum / ((double)p.width * p.height);
}

static void Checks(void) {
    const char *names[] = {"off", "CRT", "HD", "LCD"};
    int sizes[][4] = {{256, 180, 2853, 2007}, {256, 176, 2034, 1398}, {256, 144, 2853, 2007}, {256, 192, 1280, 960}};
    for (int s = 0; s < 4; s++) for (ShimFilter f = ShimFilterOff; f < ShimFilterCount; f++) {
        int columns = sizes[s][0], rows = sizes[s][1], width = sizes[s][2], height = sizes[s][3];
        // One color: it must stay about as bright, and the bars around the picture black.
        Shot gray = Screen(columns, rows, width, height, ^(int x, int y, uint8_t *c) { c[0] = 120; c[1] = 130; c[2] = 140; });
        Shot out = Filtered(gray, f, columns, rows, NULL);
        for (int c = 0; c < 3; c++) {
            double change = Light(out, c) / Light(gray, c);
            CHECK(change > 0.75 && change < 1.25, "%s at %dx%d: color %d is %.2f times as bright", names[f], width, height, c, change);
        }
        float scale = MIN((float)width / columns, (float)height / rows);
        int bar = (height - rows * scale) / 2;
        for (int y = 0; y < bar - 1; y++) CHECK(At(out, width / 2, y)[1] == 0 && At(out, width / 2, height - 1 - y)[1] == 0, "%s: the bar isn't black", names[f]);
        if (f == ShimFilterOff || f == ShimFilterHD) CHECK([out.pixels isEqual:gray.pixels], "%s changed a flat picture", names[f]);
        // Every game pixel keeps its own color in its middle: nothing is shifted, not even in the last row and column.
        Shot marked = Screen(columns, rows, width, height, ^(int x, int y, uint8_t *c) { c[(x * 7 + y * 3) % 3] = 200; });
        out = Filtered(marked, f, columns, rows, NULL);
        int wrong = 0;
        for (int y = 0; y < rows; y++) for (int x = 0; x < columns; x++) {
            int sum[3] = {0}, left = (width - columns * scale) / 2 + x * scale, top = (height - rows * scale) / 2 + y * scale;
            for (int v = scale / 4; v < scale * 3 / 4; v++) for (int u = 0; u < (int)scale; u++) for (int c = 0; c < 3; c++) sum[c] += At(out, left + u, top + v)[c];
            int want = (x * 7 + y * 3) % 3;
            wrong += sum[want] <= sum[(want + 1) % 3] || sum[want] <= sum[(want + 2) % 3];
        }
        CHECK(!wrong, "%s at %dx%d: %d game pixels have another color", names[f], width, height, wrong);
    }
    // HD: the corner of a rectangle stays square, a staircase becomes a slope.
    Shot brick = Screen(256, 180, 2853, 2007, ^(int x, int y, uint8_t *c) { c[1] = x >= 20 && x < 60 && y >= 30 && y < 50 ? 200 : 20; });
    CHECK([Filtered(brick, ShimFilterHD, 256, 180, NULL).pixels isEqual:brick.pixels], "HD changed a rectangle");
    Shot stairs = Screen(256, 180, 2853, 2007, ^(int x, int y, uint8_t *c) { c[1] = x > y ? 200 : 20; });
    Shot slope = Filtered(stairs, ShimFilterHD, 256, 180, NULL);
    int uneven = 0;
    for (int y = 400; y < 1600; y++) {
        int x = 0;
        while (x < 2852 && At(slope, x, y)[1] < 110) x++;
        uneven = MAX(uneven, abs(x - y - 6));
    }
    CHECK(uneven <= 2, "HD left steps of %d pixels in a slope", uneven);
    CHECK(!ShimEncodeFilter([gQueue commandBuffer], nil, ShimFilterCRT, 256, 180), "drew without a picture");
}

static void Save(Shot p, NSString *path) {
    NSMutableData *rgba = [p.pixels mutableCopy];
    uint8_t *b = rgba.mutableBytes;
    for (long i = 0; i < (long)p.width * p.height; i++) { uint8_t t = b[4 * i]; b[4 * i] = b[4 * i + 2]; b[4 * i + 2] = t; }
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:&b pixelsWide:p.width pixelsHigh:p.height bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:4 * p.width bitsPerPixel:32];
    [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
}

int main(int argc, char **argv) {
    @autoreleasepool {
        gDevice = MTLCreateSystemDefaultDevice();
        gQueue = [gDevice newCommandQueue];
        ShimPrepareFilters(gDevice);
        MTLTextureDescriptor *d = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:512 height:288 mipmapped:NO];
        d.usage = MTLTextureUsageShaderRead | MTLTextureUsageRenderTarget;
        id<MTLTexture> texture = [gDevice newTextureWithDescriptor:d];
        int waited = 0;
        while (!ShimEncodeFilter([gQueue commandBuffer], texture, ShimFilterLCD, 256, 144)) {
            if (++waited > 100) { printf("FAILED: the filters don't build\n"); return 1; }
            usleep(100000);
        }
        if (argc < 5) {
            Checks();
            printf("%d checks, %d failed\n", gChecks, gFailed);
            return gFailed != 0;
        }
        int columns, rows, width, height;
        NSBitmapImageRep *in = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@(argv[1])]];
        if (!in || sscanf(argv[2], "%dx%d", &columns, &rows) != 2 || sscanf(argv[3], "%dx%d", &width, &height) != 2) { printf("can't read the picture or the sizes\n"); return 1; }
        double step = MIN((double)in.pixelsWide / columns, (double)in.pixelsHigh / rows), left = (in.pixelsWide - columns * step) / 2, top = (in.pixelsHigh - rows * step) / 2;
        long bytes = in.bitsPerPixel / 8;
        Shot game = Screen(columns, rows, width, height, ^(int x, int y, uint8_t *c) {
            unsigned char *from = in.bitmapData + (long)(top + (y + 0.5) * step) * in.bytesPerRow + (long)(left + (x + 0.5) * step) * bytes;
            c[0] = from[2]; c[1] = from[1]; c[2] = from[0];
        });
        NSArray *names = @[@"off", @"crt", @"hd", @"lcd"];
        for (ShimFilter f = ShimFilterOff; f < ShimFilterCount; f++) {
            double milliseconds;
            Save(Filtered(game, f, columns, rows, &milliseconds), [NSString stringWithFormat:@"%s-%@.png", argv[4], names[f]]);
            printf("%s: %.2f ms\n", [names[f] UTF8String], f ? milliseconds : 0);
        }
    }
    return gFailed != 0;
}
