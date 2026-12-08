#pragma once
#import <Foundation/Foundation.h>

typedef NS_ENUM(NSInteger, PulseState) {
    PulseOff, PulseConnecting, PulseListening, PulseOn, PulseError
};

@interface PulseEngine : NSObject
// All Core Audio operations are serialized. Status is delivered on the main queue.
- (instancetype)initWithStatus:(void (^)(PulseState state, NSString *detail))status;
- (void)toggle;
- (void)setDepth:(float)depth;
- (void)setSleeping:(BOOL)sleeping;
- (void)shutdown;
@end
