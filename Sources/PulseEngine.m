#import "PulseEngine.h"
#import "PulseRoute.h"
#import "PulseRenderer.h"
#import <os/log.h>

@implementation PulseEngine {
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    void (^_status)(PulseState, NSString *);
    PulseRoute *_route;
    BOOL _wanted;
    BOOL _sleeping;
    float _depth;
    NSUInteger _failures;
    unsigned _lastCallbacks;
    NSTimeInterval _lastProgress;
    PulseState _lastState;
    NSString *_lastDetail;
}

- (instancetype)initWithStatus:(void (^)(PulseState, NSString *))status {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("local.musicpulse.audio", DISPATCH_QUEUE_SERIAL);
        _status = [status copy];
        _depth = PULSE_DEFAULT_DEPTH;
    }
    return self;
}

- (void)publish:(PulseState)state detail:(NSString *)detail {
    if (_lastState == state && [_lastDetail isEqualToString:detail]) return;
    _lastState = state;
    _lastDetail = [detail copy];
    os_log(OS_LOG_DEFAULT, "Music Pulse state %ld: %{public}@", (long)state, detail);
    dispatch_async(dispatch_get_main_queue(), ^{ self->_status(state, detail); });
}

- (void)releaseRoute:(BOOL)ramp {
    [_route closeWithRamp:ramp];
    _route = nil;
}

- (void)stopMonitoring {
    if (_timer) {
        dispatch_source_cancel(_timer);
        _timer = nil;
    }
}

- (void)routeFailed:(NSError *)error {
    [self releaseRoute:NO];
    // Let a Bluetooth device finish publishing its streams after a reconnect.
    if (++_failures < 3 && error.code != kAudioDevicePermissionsError) {
        [self publish:PulseConnecting detail:@"Connecting to the audio output…"];
        return;
    }
    _wanted = NO;
    [self stopMonitoring];
    [self publish:PulseError detail:error.localizedDescription];
}

- (void)checkOutput {
    if (!_wanted || _sleeping) return;
    AudioDeviceID device = PulseDefaultOutput();
    if (_route && (device != _route.device || PulseSampleRate(device) != _route.sampleRate)) {
        [self releaseRoute:NO];
        _failures = 0;
    }
    if (!device) {
        [self publish:PulseConnecting detail:@"Waiting for an audio output…"];
        return;
    }
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    if (!_route) {
        _route = [[PulseRoute alloc] initWithDevice:device];
        NSError *error = nil;
        if (![_route listenWithDepth:_depth error:&error]) {
            [self routeFailed:error];
            return;
        }
        _lastCallbacks = _route.callbacks;
        _lastProgress = now;
        [self publish:PulseListening detail:_route.deviceName];
    }
    if (_route.hasInvalidLayout) {
        NSError *error = [NSError errorWithDomain:@"MusicPulse.Audio" code:0 userInfo:@{
            NSLocalizedDescriptionKey: @"The output’s channel layout changed. Click the waveform to reconnect."
        }];
        [self routeFailed:error];
        return;
    }
    if (!_route.isProcessing && _route.hasSignal) {
        NSError *error = nil;
        if (![_route startProcessing:&error]) {
            [self routeFailed:error];
            return;
        }
        _lastCallbacks = _route.callbacks;
        _lastProgress = NSProcessInfo.processInfo.systemUptime;
        return;
    }
    unsigned callbacks = _route.callbacks;
    if (callbacks != _lastCallbacks) {
        _lastCallbacks = callbacks;
        _lastProgress = now;
        if (_route.hasRenderedSignal) {
            _failures = 0;
            [self publish:PulseOn detail:_route.deviceName];
        }
    } else if (_route.isProcessing && now - _lastProgress > 2.0) {
        NSError *error = [NSError errorWithDomain:@"MusicPulse.Audio" code:0 userInfo:@{
            NSLocalizedDescriptionKey: @"The audio output stopped responding. Click the waveform to reconnect."
        }];
        [self routeFailed:error];
    }
}

- (void)startMonitoring {
    if (_timer || _sleeping) return;
    [self publish:PulseConnecting detail:@"Connecting to the audio output…"];
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, NSEC_PER_MSEC * 350, NSEC_PER_MSEC * 40);
    __weak PulseEngine *weakSelf = self;
    dispatch_source_set_event_handler(_timer, ^{ [weakSelf checkOutput]; });
    dispatch_resume(_timer);
}

- (void)toggle {
    dispatch_async(_queue, ^{
        self->_wanted = !self->_wanted;
        self->_failures = 0;
        if (self->_wanted) {
            [self startMonitoring];
        } else {
            [self stopMonitoring];
            [self releaseRoute:YES];
            [self publish:PulseOff detail:@""];
        }
    });
}

- (void)setDepth:(float)depth {
    dispatch_async(_queue, ^{
        self->_depth = fmaxf(0, fminf(PULSE_MAX_DEPTH, depth));
        [self->_route setDepth:self->_depth];
    });
}

- (void)setSleeping:(BOOL)sleeping {
    dispatch_async(_queue, ^{
        self->_sleeping = sleeping;
        if (sleeping) {
            [self stopMonitoring];
            [self releaseRoute:NO];
        } else if (self->_wanted) {
            self->_failures = 0;
            [self startMonitoring];
        }
    });
}

- (void)shutdown {
    dispatch_sync(_queue, ^{
        self->_wanted = NO;
        [self stopMonitoring];
        [self releaseRoute:YES];
    });
}
@end
