// What the shims do inside or around the game itself: values the converter found for them, the picture, and pausing.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

/// Where one of the game's own variables is, by the name given to convert_app.py --game-variable. NULL if it wasn't.
void *ShimGameVariable(NSString *name);

/// Picks how many rows the game draws, for a window of this many pixels in a view that fills the screen (AppKit_Picture.m).
void ShimFitPicture(CGSize pixels, UIView *screen);

/// Holds the game's drawing thread while the app isn't on the screen (AppKit_Background.m). Main thread only.
void ShimPauseDrawing(void);
void ShimResumeDrawing(void);
BOOL ShimDrawingIsPaused(void);
