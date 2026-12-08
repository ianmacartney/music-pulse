#pragma once
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>

AudioDeviceID PulseDefaultOutput(void);
double PulseSampleRate(AudioDeviceID device);

// Owned exclusively by the engine's serial queue, except for its C render callback.
@interface PulseRoute : NSObject
@property(nonatomic, readonly) AudioDeviceID device;
@property(nonatomic, readonly) NSString *deviceName;
@property(nonatomic, readonly) double sampleRate;
@property(nonatomic, readonly) BOOL hasSignal;
@property(nonatomic, readonly) BOOL hasRenderedSignal;
@property(nonatomic, readonly) BOOL isProcessing;
@property(nonatomic, readonly) BOOL hasInvalidLayout;
@property(nonatomic, readonly) unsigned callbacks;
- (instancetype)initWithDevice:(AudioDeviceID)device;
- (BOOL)listenWithDepth:(float)depth error:(NSError **)error;
- (BOOL)startProcessing:(NSError **)error;
- (void)setDepth:(float)depth;
- (void)closeWithRamp:(BOOL)ramp;
@end
