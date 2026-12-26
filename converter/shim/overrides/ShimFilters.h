// The picture filters. AppKit_FilterShaders.m draws them (it knows nothing about iOS, so tools/test_filters.sh can run it
// on a Mac), AppKit_Filters.m puts them into the game and into its menu.
#import <Foundation/Foundation.h>
#import <Metal/Metal.h>

typedef NS_ENUM(int, ShimFilter) { ShimFilterOff, ShimFilterCRT, ShimFilterHD, ShimFilterLCD, ShimFilterCount };

/// Gets a filter ready in the background. Does nothing the second time.
void ShimPrepareFilters(id<MTLDevice> device);

/// Adds a filter to a finished picture of `columns` x `rows` game pixels, which touches two edges of the texture and is
/// centered in it. NO, and nothing changes, if the filters aren't ready. One thread at a time.
BOOL ShimEncodeFilter(id<MTLCommandBuffer> commands, id<MTLTexture> picture, ShimFilter filter, int columns, int rows);
