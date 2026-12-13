// menubar.m — menu bar
// the status item/menu and the menu-bar popover.

#import "appdelegate.h"

@implementation MacSideAppDelegate (MenuBar)

// LSUIElement apps do not always show a main menu, so keep ⌘Q working when the
// optional window is focused as well as from the menu bar popover.
- (void)installQuitShortcut {
    self.eventMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown
        handler:^NSEvent *(NSEvent *event) {
            // Let sheets/alerts own the keyboard while a modal dialog is up.
            if ([NSApp modalWindow]) {
                return event;
            }
            BOOL command = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
            NSString *key = [event charactersIgnoringModifiers];
            if (command && key.length == 1 &&
                [key rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"1234567"]].location != NSNotFound) {
                NSInteger index = [key integerValue] - 1;
                if (index >= 0 && index < (NSInteger)self.tabs.tabViewItems.count) {
                    [self.tabs selectTabViewItem:self.tabs.tabViewItems[(NSUInteger)index]];
                    // Keep the permission poll in step even if a programmatic
                    // selection does not reach the tab delegate.
                    [self updatePermissionStatusPollingForTab:
                        [[self.tabs selectedTabViewItem].identifier description] ?: @""];
                }
                return nil;
            }
            if (command && [key isEqualToString:@"q"]) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (self.serverTask && ![self confirm:@"Quit MacSide?"
                                                   message:@"The MacSide server is running and will be stopped. Quit anyway?"
                                                        ok:@"Quit"]) {
                        return;
                    }
                    [NSApp terminate:nil];
                });
                return nil;
            }
            if (event.keyCode == 53 && !self.guideView.hidden) { // Escape closes the guide.
                [self dismissGuide];
                return nil;
            }
            if (event.keyCode == 53 && !self.noticeView.hidden) {
                [self dismissInAppNotice];
                return nil;
            }
            return event;
        }];
}

- (NSImage *)statusItemImage {
    // MacSide.icns is ~1.4 MB, and this used to decode it on every badge
    // update. Cache the decoded image once. Callers never draw onto the
    // returned image: statusItemBadgeImageFromImage: composes a separate
    // image, so the badge cannot accumulate across calls.
    static NSImage *cachedImage;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString *resource = [[NSBundle mainBundle] resourcePath] ?: @"";
        NSArray *candidates = @[
            [resource stringByAppendingPathComponent:@"MacSide.icns"],
            [resource stringByAppendingPathComponent:@"MacSide/macos/Logo.png"]
        ];
        for (NSString *path in candidates) {
            if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
                continue;
            }
            NSImage *image = [[NSImage alloc] initWithContentsOfFile:path];
            if (image) {
                // Keep the real MacSide colors. A template image flattens the
                // whole logo into a white square in the menu bar.
                image.size = NSMakeSize(20, 20);
                [image setTemplate:NO];
                cachedImage = image;
                break;
            }
        }
        if (!cachedImage) {
            NSImage *fallback = [NSImage imageNamed:NSImageNameApplicationIcon];
            fallback.size = NSMakeSize(20, 20);
            [fallback setTemplate:NO];
            cachedImage = fallback;
        }
    });
    return cachedImage;
}

// A small badge on the menu-bar icon makes running/pending state visible
// without opening the popover.
- (NSImage *)statusItemBadgeImageFromImage:(NSImage *)base {
    NSInteger pending = [self pendingDeviceCount];
    BOOL running = self.serverTask != nil && !self.serverStarting;
    if (!pending && !running) {
        return base;
    }
    NSImage *image = [NSImage imageWithSize:NSMakeSize(22, 22) flipped:NO drawingHandler:^BOOL(NSRect rect) {
        [base drawInRect:NSMakeRect(1, 1, 20, 20)];
        NSColor *color = pending > 0 ? [NSColor systemOrangeColor] : [NSColor systemGreenColor];
        NSRect dot = NSMakeRect(13, 12, 8, 8);
        [color setFill];
        [[NSBezierPath bezierPathWithOvalInRect:dot] fill];
        [[NSColor whiteColor] setStroke];
        NSBezierPath *ring = [NSBezierPath bezierPathWithOvalInRect:dot];
        ring.lineWidth = 1;
        [ring stroke];
        if (pending > 0) {
            NSString *count = [NSString stringWithFormat:@"%ld", (long)MIN(pending, 9L)];
            NSDictionary *attributes = @{
                NSFontAttributeName: [NSFont boldSystemFontOfSize:6],
                NSForegroundColorAttributeName: [NSColor whiteColor]
            };
            [count drawInRect:dot withAttributes:attributes];
        }
        return YES;
    }];
    [image setTemplate:NO];
    return image;
}

- (void)updateStatusItemBadge {
    NSStatusBarButton *button = self.statusItem.button;
    if (!button) {
        return;
    }
    NSInteger pending = [self pendingDeviceCount];
    BOOL running = self.serverTask != nil && !self.serverStarting;
    // The icon and the hint are fully derived from these three values, so
    // skip the redraw when nothing changed since the last render.
    if (self.badgeStateKnown && pending == self.badgePendingCount
        && running == self.badgeRunning && self.serverStarting == self.badgeStarting) {
        return;
    }
    self.badgeStateKnown = YES;
    self.badgePendingCount = pending;
    self.badgeRunning = running;
    self.badgeStarting = self.serverStarting;
    NSImage *base = [self statusItemImage];
    button.image = [self statusItemBadgeImageFromImage:base];
    NSString *hint = self.serverStarting ? @"MacSide — starting"
        : (self.serverTask ? @"MacSide — running" : @"MacSide — stopped");
    if (pending > 0) {
        hint = [hint stringByAppendingFormat:@" · %ld pending", (long)pending];
    }
    button.toolTip = hint;
    [button setAccessibilityValue:hint];
}

- (void)buildStatusBar {
    self.statusItem = [[NSStatusBar systemStatusBar] statusItemWithLength:NSVariableStatusItemLength];
    NSStatusBarButton *button = self.statusItem.button;
    button.image = [self statusItemImage];
    // Icon only in the menu bar (no text title): running/pending state is
    // already carried by the badge dot/count on the icon plus the
    // tooltip and accessibility value set in updateStatusItemBadge, and
    // the app name remains available to VoiceOver via the label below.
    button.toolTip = @"MacSide — click for controls";
    [button setAccessibilityLabel:@"MacSide"];
    [button setAccessibilityHelp:@"Show MacSide controls"];
    button.target = self;
    button.action = @selector(togglePopover:);

    NSViewController *controller = [[NSViewController alloc] init];
    controller.view = [self popoverView];

    self.popover = [[NSPopover alloc] init];
    self.popover.contentViewController = controller;
    self.popover.behavior = NSPopoverBehaviorTransient;
    self.popover.delegate = self;
    self.popover.contentSize = [controller.view fittingSize];
}

- (void)popoverDidClose:(NSNotification *)notification {
    (void)notification;
    if (self.globalEventMonitor) {
        [NSEvent removeMonitor:self.globalEventMonitor];
        self.globalEventMonitor = nil;
    }
}

- (void)togglePopover:(id)sender {
    (void)sender;
    // Toggle only on a popover that is genuinely on screen here and now.
    // isShown can be stale-true while the popover window sits on another
    // Space (or behind a fullscreen app): toggling then just closes that
    // invisible popover and the click appears to do nothing.
    NSWindow *popoverWindow = self.popover.contentViewController.view.window;
    if (self.popover.isShown && popoverWindow.isVisible) {
        [self.popover close];
        return;
    }
    if (self.popover.isShown) {
        [self.popover close];
    }
    NSButton *button = self.statusItem.button;
    if (!button.window || !button.window.isVisible) {
        // No on-screen menu bar to anchor to (e.g. menu bar hidden under a
        // fullscreen app): bring the control center to the front instead of
        // showing a popover nowhere.
        [self openControlCenter];
        return;
    }
    // Make sure the menu-bar click actually focuses MacSide; otherwise the
    // popover can appear but ignore the first click.
    [NSApp activateIgnoringOtherApps:YES];
    [self refreshConnectionInfo];
    [self reloadDevices];
    [self refreshSafeNetworkUI];
    [self updateStatusItemBadge];
    // Size the popover from the current content so it does not open as a
    // tiny/transparent sliver on the first click.
    NSViewController *controller = self.popover.contentViewController;
    [controller.view layoutSubtreeIfNeeded];
    self.popover.contentSize = [controller.view fittingSize];
    self.popover.animates = NO;
    [self.popover showRelativeToRect:button.bounds ofView:button preferredEdge:NSRectEdgeMinY];
    self.popover.animates = YES;

    // Close the popover when the user clicks anywhere outside of it.
    if (!self.globalEventMonitor) {
        __weak typeof(self) weakSelf = self;
        self.globalEventMonitor = [NSEvent addGlobalMonitorForEventsMatchingMask:
            (NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown)
            handler:^(NSEvent *event) {
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf || !strongSelf.popover.isShown) {
                    return;
                }
                (void)event;
                [strongSelf.popover close];
            }];
    }
}

- (NSView *)popoverView {
    NSView *view = [[NSView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view.widthAnchor constraintEqualToConstant:320].active = YES;
    self.popoverRootView = view;

    NSTextField *title = [self label:@"MacSide" size:16 bold:YES];
    self.popoverStatus = [self label:@"Stopped" size:12 bold:NO];
    [self.popoverStatus setAccessibilityLabel:@"Server status"];

    self.popoverStartButton = [self button:@"Start" action:@selector(startServer)];
    self.popoverStopButton = [self button:@"Stop" action:@selector(stopServer)];
    NSStackView *serverRow = [NSStackView stackViewWithViews:@[self.popoverStartButton, self.popoverStopButton]];
    serverRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    serverRow.distribution = NSStackViewDistributionFillEqually;
    serverRow.spacing = 8;

    // Compact dashboard: one pending count and one Approve action instead of
    // the full device table. Wi-Fi keeps one popup + Forget, not the whole tab.
    self.popoverPendingLabel = [self label:@"No pending devices" size:12 bold:NO];
    NSButton *approve = [self button:@"Approve" action:@selector(approveFirstPendingDevice)];
    NSStackView *pendingRow = [NSStackView stackViewWithViews:@[self.popoverPendingLabel, approve]];
    pendingRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    pendingRow.alignment = NSLayoutAttributeCenterY;
    pendingRow.spacing = 8;
    [approve.widthAnchor constraintEqualToConstant:84].active = YES;

    self.popoverSSIDLabel = [self label:@"Wi-Fi: none" size:11 bold:NO];
    self.popoverSafeNetworksPopup = [[MacSidePopUpButton alloc] init];
    self.popoverSafeNetworksPopup.translatesAutoresizingMaskIntoConstraints = NO;
    self.popoverSafeNetworksPopup.font = [self fontForSize:11 bold:NO];
    [self.popoverSafeNetworksPopup addItemsWithTitles:@[@"No networks marked safe"]];
    self.popoverForgetSafeNetworkButton = [self button:@"Forget" action:@selector(removeSelectedSafeNetwork:)];
    // The sender's tag identifies which popup owns this Forget button.
    self.popoverForgetSafeNetworkButton.tag = 1;
    NSStackView *wifiRow = [NSStackView stackViewWithViews:@[
        self.popoverSafeNetworksPopup, self.popoverForgetSafeNetworkButton
    ]];
    wifiRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    wifiRow.spacing = 6;
    self.popoverSafeWiFiStatus = [self label:@"" size:11 bold:NO];
    self.popoverSafeWiFiStatus.textColor = [NSColor secondaryLabelColor];
    NSStackView *wifi = [NSStackView stackViewWithViews:@[
        self.popoverSSIDLabel, wifiRow, self.popoverSafeWiFiStatus
    ]];
    wifi.translatesAutoresizingMaskIntoConstraints = NO;
    wifi.orientation = NSUserInterfaceLayoutOrientationVertical;
    wifi.spacing = 4;
    wifi.wantsLayer = YES;
    wifi.layer.backgroundColor = NSColor.clearColor.CGColor;
    self.popoverWiFiBox = wifi;

    // Always masked in the popover; Reveal lives in the Server tab.
    self.popoverURLField = [self field:@""];
    self.popoverURLField.cell.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [self.popoverURLField setAccessibilityLabel:@"Setup URL with hidden token"];

    MacSideDropButton *sendToPhoneButton = [[MacSideDropButton alloc] init];
    sendToPhoneButton.translatesAutoresizingMaskIntoConstraints = NO;
    sendToPhoneButton.title = NSLocalizedString(@"Send to phone", nil);
    sendToPhoneButton.bezelStyle = NSBezelStyleRounded;
    sendToPhoneButton.target = self;
    sendToPhoneButton.action = @selector(sendToPhone:);
    sendToPhoneButton.font = [self fontForSize:13 bold:NO];
    [sendToPhoneButton setAccessibilityLabel:NSLocalizedString(@"Send to phone", nil)];
    sendToPhoneButton.toolTip = @"Send a file or folder to your phone (10 MB limit). For larger files, use AirDrop or LocalSend.";
    __weak typeof(self) weakSelf = self;
    sendToPhoneButton.dropHandler = ^(NSArray<NSURL *> *urls) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (strongSelf) {
            [strongSelf stageTransferURLs:urls];
        }
    };

    NSButton *openWindow = [self button:@"Open MacSide" action:@selector(openControlCenter)];
    NSButton *pingPhone = [self button:@"Ping phone" action:@selector(pingPhone:)];
    pingPhone.toolTip = @"Vibrates and rings the phone while MacSide is open in its browser.";
    NSStackView *phoneActions = [NSStackView stackViewWithViews:@[sendToPhoneButton, pingPhone]];
    phoneActions.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    phoneActions.distribution = NSStackViewDistributionFillEqually;
    phoneActions.spacing = 8;
    NSStackView *actions = [NSStackView stackViewWithViews:@[phoneActions, openWindow]];
    actions.orientation = NSUserInterfaceLayoutOrientationVertical;
    actions.spacing = 8;

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        title, self.popoverStatus, serverRow, pendingRow, wifi, self.popoverURLField, actions
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 10;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:14],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-14]
    ]];
    return view;
}

@end
