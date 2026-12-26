// State of the pad the game is shown (IOKit_Controller.m), shared with the on-screen buttons.
#include <stdint.h>
typedef enum { ShimPadA, ShimPadB, ShimPadX, ShimPadY, ShimPadLB, ShimPadRB, ShimPadLT, ShimPadRT, ShimPadLS, ShimPadRS,
               ShimPadStart, ShimPadBack, ShimPadUp, ShimPadDown, ShimPadLeft, ShimPadRight, ShimPadNone } ShimPadButton;
typedef struct {
    uint32_t buttons;           // 1 << ShimPadButton
    float lx, ly, rx, ry;       // -1 to 1, up is positive
    float lt, rt;               // 0 to 1
} ShimPadState;
