// Cuts pieces out of one of the game's images while it's uploaded, without changing the game's files.
// convert_app.py --crop-image 256x16:0-49,100-156x8,198-256 looks for the image of that size that has a single color, and
// makes everything outside those columns transparent (x8: only their top 8 rows stay). Mina draws a dark strip like that behind the whole status bar; it's
// only needed behind the items, the health and the numbers.
#import <Metal/Metal.h>
#import <objc/runtime.h>

static NSUInteger gWidth, gHeight;
static NSArray<NSArray<NSNumber *> *> *gKeep;  // first column, the one after the last, rows

static void Crop(uint8_t *pixels, NSUInteger bytesPerRow) {
    for (NSUInteger y = 0; y < gHeight; y++) for (NSUInteger x = 0; x < gWidth; x++)
        if (!pixels[0] || pixels[y * bytesPerRow + x] != pixels[0]) return;  // another image of the same size
    for (NSUInteger x = 0; x < gWidth; x++) {
        NSUInteger rows = 0;
        for (NSArray<NSNumber *> *piece in gKeep)
            if (x >= piece[0].unsignedIntegerValue && x < piece[1].unsignedIntegerValue) rows = piece[2].unsignedIntegerValue;
        for (NSUInteger y = rows; y < gHeight; y++) pixels[y * bytesPerRow + x] = 0;
    }
    NSLog(@"SHIM cropped the %lux%lu image to %lu pieces", gWidth, gHeight, gKeep.count);
}

typedef void (*Copy)(id, SEL, id<MTLBuffer>, NSUInteger, NSUInteger, NSUInteger, MTLSize, id<MTLTexture>, NSUInteger, NSUInteger, MTLOrigin);
static Copy gCopy;
static void ShimCopy(id self, SEL _cmd, id<MTLBuffer> buffer, NSUInteger offset, NSUInteger bytesPerRow, NSUInteger bytesPerImage,
                     MTLSize size, id<MTLTexture> texture, NSUInteger slice, NSUInteger level, MTLOrigin origin) {
    if (size.width == gWidth && size.height == gHeight && texture.pixelFormat == MTLPixelFormatR8Unorm && buffer.contents
        && bytesPerRow >= gWidth && offset + bytesPerRow * (gHeight - 1) + gWidth <= buffer.length)
        Crop((uint8_t *)buffer.contents + offset, bytesPerRow);
    gCopy(self, _cmd, buffer, offset, bytesPerRow, bytesPerImage, size, texture, slice, level, origin);
}

__attribute__((constructor)) static void ShimCropInit(void) {
    NSDictionary *crop = NSBundle.mainBundle.infoDictionary[@"SHIMCropImage"];
    if (!crop) return;
    gWidth = [crop[@"width"] unsignedIntegerValue];
    gHeight = [crop[@"height"] unsignedIntegerValue];
    gKeep = crop[@"keep"];
    // The class that does the copying is private, so ask a real one for it.
    id<MTLCommandBuffer> commands = [[MTLCreateSystemDefaultDevice() newCommandQueue] commandBuffer];
    id<MTLBlitCommandEncoder> blit = [commands blitCommandEncoder];
    Method copy = class_getInstanceMethod(object_getClass(blit), @selector(copyFromBuffer:sourceOffset:sourceBytesPerRow:sourceBytesPerImage:sourceSize:toTexture:destinationSlice:destinationLevel:destinationOrigin:));
    [blit endEncoding];
    if (copy && gWidth && gHeight) gCopy = (Copy)method_setImplementation(copy, (IMP)ShimCopy);
    else NSLog(@"SHIM can't crop the image");
}
