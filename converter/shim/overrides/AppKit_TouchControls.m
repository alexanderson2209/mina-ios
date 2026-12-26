// On-screen buttons, shown while no controller is connected. They drive the same virtual pad a real
// controller does (IOKit_Controller.m). Off without Info.plist SHIMTouchControls (convert_app.py
// --touch-controls). A touch that isn't on a control still reaches the game as a mouse click.
#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import "ShimPad.h"

static const CGFloat kStickRadius = 58, kDeadZone = 0.18;

@interface ShimTouchButton : NSObject {
@public
    ShimPadButton button;
    CGPoint center;
    CGSize size;
    CAShapeLayer *shape;
    CATextLayer *text;
}
@end
@implementation ShimTouchButton
@end

@interface ShimTouchControls : UIView
@end

@implementation ShimTouchControls {
    NSArray<ShimTouchButton *> *_buttons;
    NSMapTable<UITouch *, ShimTouchButton *> *_held;
    UITouch *_stickTouch;
    CGPoint _stickCenter, _stickHome, _thumb;
    CAShapeLayer *_stickBase, *_stickKnob;
    UIImpactFeedbackGenerator *_tap;
    ShimPadState _sent;
}

static CAShapeLayer *Circle(CALayer *in, CGFloat alpha) {
    CAShapeLayer *l = [CAShapeLayer layer];
    l.fillColor = [UIColor colorWithWhite:alpha > 0.2 ? 1 : 0 alpha:alpha > 0.2 ? 0.45 : 0.35].CGColor;  // dark, to show up on snow
    l.strokeColor = [UIColor colorWithWhite:1 alpha:0.5].CGColor;
    l.lineWidth = 1.5;
    l.actions = @{@"position": NSNull.null, @"fillColor": NSNull.null, @"path": NSNull.null};
    [in addSublayer:l];
    return l;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.multipleTouchEnabled = YES;
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _held = [NSMapTable strongToStrongObjectsMapTable];
    _tap = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    _stickBase = Circle(self.layer, 0.08);
    _stickKnob = Circle(self.layer, 0.25);
    static const struct { ShimPadButton button; const char *label; CGFloat w, h; } defs[] = {
        {ShimPadA, "A", 62, 62}, {ShimPadB, "B", 62, 62}, {ShimPadX, "X", 62, 62}, {ShimPadY, "Y", 62, 62},
        {ShimPadLB, "LB", 74, 40}, {ShimPadRB, "RB", 74, 40}, {ShimPadLT, "LT", 74, 40}, {ShimPadRT, "RT", 74, 40},
        {ShimPadBack, "BACK", 64, 30}, {ShimPadStart, "START", 64, 30},
    };
    NSMutableArray *all = [NSMutableArray new];
    for (size_t i = 0; i < sizeof defs / sizeof *defs; i++) {
        ShimTouchButton *b = [ShimTouchButton new];
        b->button = defs[i].button;
        b->size = CGSizeMake(defs[i].w, defs[i].h);
        b->shape = Circle(self.layer, 0.12);
        CGFloat corner = MIN(b->size.width, b->size.height) / 2, font = b->size.height > 50 ? 24 : b->size.height > 35 ? 16 : 12;
        b->shape.path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(-b->size.width / 2, -b->size.height / 2, b->size.width, b->size.height)
                                                   cornerRadius:corner].CGPath;
        b->text = [CATextLayer layer];
        b->text.string = @(defs[i].label);
        b->text.font = (__bridge CFTypeRef)[UIFont systemFontOfSize:font weight:UIFontWeightSemibold];
        b->text.fontSize = font;
        b->text.alignmentMode = kCAAlignmentCenter;
        b->text.foregroundColor = [UIColor colorWithWhite:1 alpha:0.85].CGColor;
        b->text.frame = CGRectMake(-b->size.width / 2, -font * 0.6, b->size.width, font * 1.25);
        [b->shape addSublayer:b->text];
        [all addObject:b];
    }
    _buttons = all;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat side = 24, left = safe.left + side, right = self.bounds.size.width - safe.right - side;
    // Games keep their status bar along the bottom edge; stay above it.
    CGFloat bottom = self.bounds.size.height - MAX(safe.bottom + 16, self.bounds.size.height * 0.16), top = MAX(safe.top, 8) + 18;
    CGPoint face = CGPointMake(right - 31 - 52, bottom - 31 - 52);  // middle of A, B, X and Y
    _stickHome = CGPointMake(left + kStickRadius + 14, bottom - kStickRadius - 20);
    for (ShimTouchButton *b in _buttons) {
        switch (b->button) {
            case ShimPadA: b->center = CGPointMake(face.x, face.y + 52); break;
            case ShimPadB: b->center = CGPointMake(face.x + 52, face.y); break;
            case ShimPadX: b->center = CGPointMake(face.x - 52, face.y); break;
            case ShimPadY: b->center = CGPointMake(face.x, face.y - 52); break;
            case ShimPadRB: b->center = CGPointMake(right - 37, face.y - 132); break;
            case ShimPadRT: b->center = CGPointMake(right - 37 - 86, face.y - 132); break;
            case ShimPadLB: b->center = CGPointMake(left + 37, face.y - 132); break;
            case ShimPadLT: b->center = CGPointMake(left + 37 + 86, face.y - 132); break;
            case ShimPadBack: b->center = CGPointMake(left + 32, top); break;
            case ShimPadStart: b->center = CGPointMake(right - 32, top); break;
            default: break;
        }
        b->shape.position = b->center;
        b->text.contentsScale = self.traitCollection.displayScale;
    }
    _stickBase.path = [UIBezierPath bezierPathWithArcCenter:CGPointZero radius:kStickRadius startAngle:0 endAngle:2 * M_PI clockwise:YES].CGPath;
    _stickKnob.path = [UIBezierPath bezierPathWithArcCenter:CGPointZero radius:26 startAngle:0 endAngle:2 * M_PI clockwise:YES].CGPath;
    if (!_stickTouch) _stickCenter = _thumb = _stickHome;
    [self draw];
}

- (ShimTouchButton *)buttonAt:(CGPoint)p {
    ShimTouchButton *best;
    CGFloat bestDistance = CGFLOAT_MAX;
    for (ShimTouchButton *b in _buttons) {
        CGFloat dx = fabs(p.x - b->center.x), dy = fabs(p.y - b->center.y);
        if (dx > b->size.width / 2 + 10 || dy > b->size.height / 2 + 10) continue;  // a little larger than drawn
        if (hypot(dx, dy) < bestDistance) { bestDistance = hypot(dx, dy); best = b; }
    }
    return best;
}
// The stick starts wherever the thumb lands in the lower left.
- (BOOL)inStickArea:(CGPoint)p { return p.x < self.bounds.size.width * 0.36 && p.y > _stickHome.y - 110; }
- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)e { return !self.hidden && ([self buttonAt:p] || [self inStickArea:p]); }

- (void)draw {
    _stickBase.position = _stickCenter;
    _stickKnob.position = _thumb;
    for (ShimTouchButton *b in _buttons) {
        BOOL on = (_sent.buttons >> b->button) & 1;
        b->shape.fillColor = [UIColor colorWithWhite:on ? 1 : 0 alpha:on ? 0.45 : 0.35].CGColor;
    }
}

- (void)send {
    ShimPadState s = {0};
    for (ShimTouchButton *b in _held.objectEnumerator) s.buttons |= 1u << b->button;
    s.lt = (s.buttons >> ShimPadLT) & 1;
    s.rt = (s.buttons >> ShimPadRT) & 1;
    CGFloat x = (_thumb.x - _stickCenter.x) / kStickRadius, y = (_thumb.y - _stickCenter.y) / kStickRadius;
    if (hypot(x, y) > kDeadZone) { s.lx = x; s.ly = -y; }
    if (s.buttons & ~_sent.buttons) [_tap impactOccurred];
    _sent = s;
    static void (*set)(const ShimPadState *);
    if (!set) set = dlsym(RTLD_DEFAULT, "ShimPadSetTouch");
    if (set) set(&s);
    [self draw];
}

- (void)moveStick:(CGPoint)p {
    CGFloat dx = p.x - _stickCenter.x, dy = p.y - _stickCenter.y, d = hypot(dx, dy);
    if (d > kStickRadius) { dx *= kStickRadius / d; dy *= kStickRadius / d; }
    _thumb = CGPointMake(_stickCenter.x + dx, _stickCenter.y + dy);
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        ShimTouchButton *b = [self buttonAt:p];
        if (b) [_held setObject:b forKey:t];
        else if (!_stickTouch && [self inStickArea:p]) {
            _stickTouch = t;
            _stickCenter = _thumb = p;
        }
    }
    [self send];
}
- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    for (UITouch *t in touches) {
        CGPoint p = [t locationInView:self];
        if (t == _stickTouch) { [self moveStick:p]; continue; }
        ShimTouchButton *b = [self buttonAt:p];  // a thumb can slide from one button to the next
        if (b && [_held objectForKey:t]) [_held setObject:b forKey:t];
    }
    [self send];
}
- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)e {
    for (UITouch *t in touches) {
        [_held removeObjectForKey:t];
        if (t != _stickTouch) continue;
        _stickTouch = nil;
        _stickCenter = _thumb = _stickHome;
    }
    [self send];
}
- (void)touchesCancelled:(NSSet<UITouch *> *)t withEvent:(UIEvent *)e { [self touchesEnded:t withEvent:e]; }

- (void)releaseAll {
    [_held removeAllObjects];
    _stickTouch = nil;
    _stickCenter = _thumb = _stickHome;
    [self send];
}
- (void)updateForControllers:(GCController *)leaving {
    BOOL any = NO;
    for (GCController *c in GCController.controllers) any |= c != leaving && c.extendedGamepad;
    if (any == self.hidden) return;
    self.hidden = any;
    [self releaseAll];
    NSLog(@"SHIM touch controls %@", any ? @"hidden: a controller is connected" : @"shown");
}
@end

static ShimTouchControls *gControls;

// AppKit.m calls this once its window is up, and again after adding a game view on top.
void ShimShowTouchControls(UIView *root) {
    if (![NSBundle.mainBundle.infoDictionary[@"SHIMTouchControls"] boolValue]) return;
    if (gControls) { [root bringSubviewToFront:gControls]; return; }
    gControls = [[ShimTouchControls alloc] initWithFrame:root.bounds];
    [root addSubview:gControls];
    [gControls updateForControllers:nil];
    if (!gControls.hidden) NSLog(@"SHIM touch controls shown");
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    NSOperationQueue *main = NSOperationQueue.mainQueue;
    [nc addObserverForName:GCControllerDidConnectNotification object:nil queue:main usingBlock:^(NSNotification *n) { [gControls updateForControllers:nil]; }];
    [nc addObserverForName:GCControllerDidDisconnectNotification object:nil queue:main usingBlock:^(NSNotification *n) { [gControls updateForControllers:n.object]; }];
    [nc addObserverForName:UISceneWillDeactivateNotification object:nil queue:main usingBlock:^(NSNotification *n) { [gControls releaseAll]; }];
}
