#import <AppKit/AppKit.h>
#import "PulseEngine.h"
#import "PulseRenderer.h"

@interface AppDelegate : NSObject <NSApplicationDelegate>
@end

@implementation AppDelegate {
    NSStatusItem *_item;
    PulseEngine *_engine;
    NSPopover *_popover;
    NSSwitch *_switch;
    NSTextField *_detail;
    NSTextField *_value;
    NSSlider *_slider;
    NSButton *_help;
    PulseState _state;
    NSString *_message;
}

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    _item = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    _item.button.target = self;
    _item.button.action = @selector(clicked:);
    [_item.button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    [_item.button setAccessibilityLabel:@"Music Pulse"];
    __weak AppDelegate *weakSelf = self;
    _engine = [[PulseEngine alloc] initWithStatus:^(PulseState state, NSString *detail) {
        [weakSelf showState:state detail:detail];
    }];

    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    [defaults registerDefaults:@{@"PulseDepth": @(PULSE_DEFAULT_DEPTH)}];
    double depth = fmax(0, fmin(PULSE_MAX_DEPTH, [defaults doubleForKey:@"PulseDepth"]));
    [_engine setDepth:(float)depth];
    [self buildControls:depth];
    [self showState:PulseOff detail:@""];
    NSNotificationCenter *center = NSWorkspace.sharedWorkspace.notificationCenter;
    [center addObserver:self selector:@selector(willSleep:) name:NSWorkspaceWillSleepNotification object:nil];
    [center addObserver:self selector:@selector(didWake:) name:NSWorkspaceDidWakeNotification object:nil];
    if ([NSProcessInfo.processInfo.arguments containsObject:@"--enable"]) [_engine toggle];
}

- (void)buildControls:(double)depth {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 258, 160)];
    NSTextField *title = [NSTextField labelWithString:@"Music Pulse"];
    title.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    title.frame = NSMakeRect(16, 124, 174, 22);
    [view addSubview:title];

    _switch = [NSSwitch new];
    [_switch sizeToFit];
    [_switch setFrameOrigin:NSMakePoint(242 - _switch.frame.size.width, 126)];
    _switch.target = self;
    _switch.action = @selector(toggle:);
    [_switch setAccessibilityLabel:@"Enable Music Pulse"];
    [view addSubview:_switch];

    _detail = [NSTextField labelWithString:@""];
    _detail.frame = NSMakeRect(16, 102, 228, 17);
    _detail.font = [NSFont systemFontOfSize:12];
    _detail.textColor = NSColor.secondaryLabelColor;
    _detail.lineBreakMode = NSLineBreakByTruncatingTail;
    [view addSubview:_detail];

    NSTextField *strength = [NSTextField labelWithString:@"Strength"];
    strength.frame = NSMakeRect(16, 72, 120, 18);
    [view addSubview:strength];
    _value = [NSTextField labelWithString:@""];
    _value.frame = NSMakeRect(162, 72, 80, 18);
    _value.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    _value.alignment = NSTextAlignmentRight;
    _value.textColor = NSColor.secondaryLabelColor;
    [view addSubview:_value];

    _slider = [NSSlider sliderWithValue:round(depth * 100) minValue:0 maxValue:round(PULSE_MAX_DEPTH * 100)
                                   target:self action:@selector(strengthChanged:)];
    _slider.frame = NSMakeRect(14, 46, 230, 23);
    _slider.continuous = YES;
    [_slider setAccessibilityLabel:@"Pulse strength in percent"];
    [view addSubview:_slider];
    [self updateStrengthLabel];

    NSBox *line = [[NSBox alloc] initWithFrame:NSMakeRect(0, 38, 258, 1)];
    line.boxType = NSBoxSeparator;
    [view addSubview:line];
    _help = [NSButton buttonWithTitle:@"Audio Settings…" target:self action:@selector(help:)];
    _help.bezelStyle = NSBezelStyleAccessoryBarAction;
    _help.controlSize = NSControlSizeSmall;
    _help.frame = NSMakeRect(12, 6, 123, 26);
    [view addSubview:_help];
    NSButton *quit = [NSButton buttonWithTitle:@"Quit" target:self action:@selector(quit:)];
    quit.bezelStyle = NSBezelStyleAccessoryBarAction;
    quit.controlSize = NSControlSizeSmall;
    quit.frame = NSMakeRect(193, 6, 52, 26);
    [view addSubview:quit];

    NSViewController *controller = [NSViewController new];
    controller.view = view;
    controller.preferredContentSize = view.frame.size;
    _popover = [NSPopover new];
    _popover.behavior = NSPopoverBehaviorTransient;
    _popover.contentViewController = controller;
    _popover.contentSize = view.frame.size;
}

- (void)showState:(PulseState)state detail:(NSString *)detail {
    _state = state;
    _message = [detail copy];
    BOOL enabled = state != PulseOff && state != PulseError;
    NSString *symbol = @"waveform.circle";
    NSString *status = @"Off";
    NSString *caption = @"16 Hz · Off";
    switch (state) {
        case PulseOff: break;
        case PulseConnecting:
            symbol = @"ellipsis.circle"; status = @"Connecting"; caption = detail; break;
        case PulseListening:
            symbol = @"waveform.badge.magnifyingglass"; status = @"Waiting for music";
            caption = [NSString stringWithFormat:@"%@ · %@", status, detail]; break;
        case PulseOn:
            symbol = @"waveform.circle.fill"; status = @"On";
            caption = [NSString stringWithFormat:@"16 Hz · %@", detail]; break;
        case PulseError:
            symbol = @"exclamationmark.circle"; caption = @"Audio unavailable"; break;
    }
    NSImage *image = [NSImage imageWithSystemSymbolName:symbol accessibilityDescription:status];
    if (!image) image = [NSImage imageWithSystemSymbolName:@"waveform" accessibilityDescription:status];
    image.template = YES;
    _item.button.image = image;
    NSString *hint = state == PulseError ? detail : @"Click to toggle · Right-click for strength";
    _item.button.toolTip = [NSString stringWithFormat:@"Music Pulse · %@\n%@", status, hint];
    [_item.button setAccessibilityValue:status];
    _switch.state = enabled ? NSControlStateValueOn : NSControlStateValueOff;
    _detail.stringValue = caption;
    _detail.toolTip = detail.length ? detail : nil;
    _help.title = state == PulseError ? @"Show Audio Error…" : @"Audio Settings…";
    _help.hidden = state != PulseError && state != PulseConnecting && state != PulseListening;
}

- (void)clicked:(id)sender {
    NSEvent *event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & (NSEventModifierFlagOption | NSEventModifierFlagControl))) {
        if (_popover.shown) [_popover performClose:nil];
        else [self showControls];
    } else {
        [_engine toggle];
    }
}

- (void)showControls {
    if (_popover.shown) return;
    [NSApp activate];
    [_popover showRelativeToRect:_item.button.bounds ofView:_item.button preferredEdge:NSRectEdgeMinY];
}

- (void)updateStrengthLabel {
    _value.stringValue = [NSString stringWithFormat:@"%ld%%", (long)lround(_slider.doubleValue)];
}

- (void)strengthChanged:(NSSlider *)sender {
    double depth = round(sender.doubleValue) / 100.0;
    [self updateStrengthLabel];
    [_engine setDepth:(float)depth];
    [NSUserDefaults.standardUserDefaults setDouble:depth forKey:@"PulseDepth"];
}

- (void)help:(id)sender {
    if (_state == PulseError) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Music Pulse is off";
        alert.informativeText = _message;
        [alert addButtonWithTitle:@"OK"];
        [alert addButtonWithTitle:@"Audio Settings…"];
        if ([alert runModal] != NSAlertSecondButtonReturn) return;
    }
    NSURL *url = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"];
    [NSWorkspace.sharedWorkspace openURL:url];
}

- (BOOL)applicationShouldHandleReopen:(NSApplication *)app hasVisibleWindows:(BOOL)flag {
    dispatch_async(dispatch_get_main_queue(), ^{ [self showControls]; });
    return YES;
}
- (void)toggle:(id)sender { [_engine toggle]; }
- (void)quit:(id)sender { [NSApp terminate:nil]; }
- (void)willSleep:(NSNotification *)notification { [_engine setSleeping:YES]; }
- (void)didWake:(NSNotification *)notification { [_engine setSleeping:NO]; }

- (void)applicationWillTerminate:(NSNotification *)notification {
    [NSWorkspace.sharedWorkspace.notificationCenter removeObserver:self];
    [_engine shutdown];
}
@end

int main(void) {
    @autoreleasepool {
        NSApplication *app = NSApplication.sharedApplication;
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        __attribute__((objc_precise_lifetime)) AppDelegate *delegate = [AppDelegate new];
        app.delegate = delegate;
        [app run];
    }
    return 0;
}
