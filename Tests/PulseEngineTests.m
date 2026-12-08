#import <Foundation/Foundation.h>
#import "PulseEngine.h"
#import "PulseRoute.h"
#include <assert.h>
#include <stdatomic.h>

// Control-plane test. The real engine runs on its normal queues. The fake
// route lets us unplug a device or deny capture without changing Mac settings.
static atomic_uint defaultDevice = 1;
static atomic_bool playing, deny;
static atomic_uint opened, closed, live, ramped;
AudioDeviceID PulseDefaultOutput(void) { return atomic_load(&defaultDevice); }
double PulseSampleRate(AudioDeviceID device) { return 48000; }

@implementation PulseRoute {
    BOOL _open, _processing;
    unsigned _callbacks;
}
- (instancetype)initWithDevice:(AudioDeviceID)device {
    if ((self = [super init])) {
        _device = device;
        _deviceName = [NSString stringWithFormat:@"Output %u", device];
        _sampleRate = PulseSampleRate(device);
    }
    return self;
}
- (BOOL)listenWithDepth:(float)depth error:(NSError **)error {
    if (atomic_load(&deny)) {
        *error = [NSError errorWithDomain:@"test" code:kAudioDevicePermissionsError userInfo:nil];
        return NO;
    }
    assert(atomic_fetch_add(&live, 1) == 0);
    _open = YES;
    atomic_fetch_add(&opened, 1);
    return YES;
}
- (BOOL)startProcessing:(NSError **)error { _processing = YES; return YES; }
- (BOOL)hasSignal { return atomic_load(&playing); }
- (BOOL)hasRenderedSignal { return _processing && atomic_load(&playing); }
- (BOOL)isProcessing { return _processing; }
- (BOOL)hasInvalidLayout { return NO; }
- (unsigned)callbacks { return ++_callbacks; }
- (void)setDepth:(float)depth {}
- (void)closeWithRamp:(BOOL)ramp {
    if (!_open) return;
    if (ramp) atomic_fetch_add(&ramped, 1);
    _open = NO;
    atomic_fetch_sub(&live, 1);
    atomic_fetch_add(&closed, 1);
}
@end

static void waitFor(BOOL (^condition)(void)) {
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:4];
    while (!condition() && deadline.timeIntervalSinceNow > 0) {
        [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.015]];
    }
    assert(condition());
}

int main(void) {
    @autoreleasepool {
        __block PulseState state = PulseOff;
        __block NSString *detail = @"";
        PulseEngine *engine = [[PulseEngine alloc] initWithStatus:^(PulseState s, NSString *d) {
            state = s;
            detail = d;
        }];
        [engine toggle];
        waitFor(^BOOL{ return state == PulseListening; });
        atomic_store(&playing, true);
        waitFor(^BOOL{ return state == PulseOn; });
        [engine toggle];
        waitFor(^BOOL{ return state == PulseOff; });
        assert(atomic_load(&live) == 0 && atomic_load(&ramped) == 1);

        [engine toggle];
        waitFor(^BOOL{ return state == PulseOn; });
        atomic_store(&defaultDevice, 2);
        waitFor(^BOOL{ return state == PulseOn && [detail isEqualToString:@"Output 2"]; });
        [engine setSleeping:YES];
        waitFor(^BOOL{ return atomic_load(&live) == 0; });
        [engine setSleeping:NO];
        waitFor(^BOOL{ return state == PulseOn && atomic_load(&live) == 1; });
        atomic_store(&defaultDevice, 0);
        waitFor(^BOOL{ return state == PulseConnecting && atomic_load(&live) == 0; });
        atomic_store(&defaultDevice, 3);
        waitFor(^BOOL{ return state == PulseOn && [detail isEqualToString:@"Output 3"]; });
        [engine toggle];
        waitFor(^BOOL{ return state == PulseOff; });

        atomic_store(&deny, true);
        [engine toggle];
        waitFor(^BOOL{ return state == PulseError; });
        assert(atomic_load(&live) == 0);
        atomic_store(&deny, false);
        [engine toggle];
        waitFor(^BOOL{ return state == PulseOn; });
        [engine shutdown];
        assert(atomic_load(&live) == 0 && atomic_load(&opened) == atomic_load(&closed));
        puts("PASS: switch, ramped release, output disconnect/reconnect, sleep/wake, permission failure/retry and quit");
    }
    return 0;
}
