// The lag test (IOKit_LagTest.m) and what it needs from the game pad (IOKit_Controller.m).
#import <GameController/GameController.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdint.h>

extern bool gLagTest;                   // SHIM_LAG_TEST is set
extern _Atomic uint32_t gTestButtons;   // buttons held by a test: 1 << ShimPadButton

/// The game has just read that this button went down. `controller` is nil when none is connected.
void ShimLagButtonRead(int button, GCController *controller);
