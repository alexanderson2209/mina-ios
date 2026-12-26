// The game draws a fixed number of rows and stretches them over the screen, which leaves bars on screens of another
// shape. With convert_app.py --picture 256x144-196 it draws as many rows as fit instead, from its own 144 up to 196.
// The world fills the whole screen and the status bar lies on top of it. The bar moves up where the screen's round corners
// would cut off its last digit, as on an open iPhone Duo. (The black bars in the intro were drawn for about 196 rows;
// above that, its background shows over them.)
// That never makes the picture smaller than the original. The game reads the number for every frame, after the patches
// in scripts/lib.sh, so folding the phone changes it while playing. The width stays 256: rooms, fades, the status bar
// and cutscenes are made for it, and the space beside it on a long iPhone is mostly needed for the camera and the thumbs.
#import "ShimGame.h"
#import <mach-o/dyld.h>

void *ShimGameVariable(NSString *name) {
    NSNumber *offset = NSBundle.mainBundle.infoDictionary[@"SHIMGameVariables"][name];
    return offset ? (uint8_t *)_dyld_get_image_header(0) + offset.unsignedLongLongValue : NULL;
}

static CGSize gPixels;     // the game's window
static CGFloat gCorner;    // radius of the screen's lower corners, in pixels

/// Whether the screen's rounding leaves the whole status bar visible when it sits `lift` rows above the picture's lower
/// edge. It starts one game pixel in from the side. The game draws at a whole-number size, then stretches the result until
/// it touches two edges of the window.
static BOOL ClearOfCorners(int width, int rows, int lift) {
    double scale = MIN(gPixels.width / width, gPixels.height / rows);
    double x = (gPixels.width - width * scale) / 2 + scale, y = (gPixels.height - rows * scale) / 2 + (1 + lift) * scale;
    return x >= gCorner || y >= gCorner - sqrt(gCorner * gCorner - (gCorner - x) * (gCorner - x));
}

static void Fit(void) {
    NSDictionary *picture = NSBundle.mainBundle.infoDictionary[@"SHIMPicture"];
    int32_t *rows = ShimGameVariable(@"rows");
    float *down = ShimGameVariable(@"rows-down");
    int width = [picture[@"width"] intValue], fewest = [picture[@"rows"] intValue], most = [picture[@"mostRows"] intValue];
    if (!rows || !down || width <= 0 || fewest <= 0 || gPixels.width < 1 || gPixels.height < 1) return;
    int scale = MAX(1, (int)MIN(gPixels.width / width, gPixels.height / fewest));
    int fill = 2 * (int)lround(gPixels.height * width / gPixels.width / 2);  // as many as fill the screen at full width
    int fit = MAX(fewest, MIN(most, MIN(fill, (int)(gPixels.height / scale)))) & ~1;  // even, or the menus would sit between two rows
    int lift = 0;
    while (lift < (fit - fewest) / 2 && !ClearOfCorners(width, fit, lift)) lift++;
    // Menus and the status bar are laid out for the original rows. This moves them down to where the bar is still
    // visible, in half screens.
    float move = (float)(fewest - fit + 2 * lift) / fit;
    if (*rows == fit && *down == move) return;
    *down = move;
    *rows = fit;
    NSLog(@"SHIM picture %dx%d, %d times, on %.0fx%.0f with corners of %.0f, status bar up %d", width, fit, scale, gPixels.width, gPixels.height, gCorner, lift);
}

/// An empty view as big as the screen. iOS works out its corners from the screen's, and lays it out again when they change.
API_AVAILABLE(ios(26.0)) @interface ShimCornerProbe : UIView
@end
@implementation ShimCornerProbe
- (void)layoutSubviews {
    [super layoutSubviews];
    gCorner = [self effectiveRadiusForCorner:UIRectCornerBottomLeft | UIRectCornerBottomRight] * self.traitCollection.displayScale;
    Fit();
}
@end

void ShimFitPicture(CGSize pixels, UIView *screen) {
    gPixels = pixels;
    if (@available(iOS 26.0, *)) {
        static ShimCornerProbe *probe;
        if (!probe && screen) {
            probe = [[ShimCornerProbe alloc] initWithFrame:screen.bounds];
            probe.userInteractionEnabled = NO;
            probe.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            probe.cornerConfiguration = [UICornerConfiguration configurationWithRadius:[UICornerRadius containerConcentricRadius]];
            [screen insertSubview:probe atIndex:0];
        }
        [probe setNeedsLayout];
        [probe layoutIfNeeded];
    }
    Fit();
}
