// window.m — main window shell
// the window itself, tab-view container, bottom bar (Guide button,
// Quit & reopen, copyright), responsive layout, and the guide overlay slot.

#import "appdelegate.h"

@implementation MacSideAppDelegate (Window)

// The control center window is built on first open: the nine tab views cost
// ~90 label/button constructions plus hundreds of constraints, and most
// sessions only ever show the menu bar popover. The launch-time refreshes
// wrote into the not-yet-built window (their messages to nil controls were
// dropped), so replay the window-bound ones here — the first open must show
// current state instead of construction defaults.
- (void)ensureControlCenterWindow {
    // Defensive: a stale window pointer here crashed reopen twice
    // (2026-12-08 retain of a bogus pointer, 2026-12-13 setLevel: sent to an
    // NSStatusItemReplicantView held by self.window). If the cached object is
    // not a real NSWindow, drop it and rebuild instead of messaging it.
    if (self.window && ![self.window isKindOfClass:[NSWindow class]]) {
        self.window = nil;
    }
    if (self.window) {
        return;
    }
    [self buildWindow];
    [self applyMacTheme];
    [self refreshConnectionInfo];
    [self refreshPermissionCheckmarks];
    [self updateVersionLabel];
    [self updateButtons];
    [self reloadDevices];
    // Server output that arrived before the log view existed belongs in the log.
    if (self.serverLogBuffer.length) {
        [self setTextView:self.logView string:self.serverLogBuffer];
        self.serverLogBuffer = nil;
    }
    // An update check that finished with no window could not render its
    // results; check again (without auto-install) now that the Updates tab
    // exists.
    if (self.updateCheckFinishedWithoutWindow) {
        self.updateCheckFinishedWithoutWindow = NO;
        [self runUpdateCheckWithAutoInstall:NO];
    }
}

- (void)openControlCenter {
    // Switch to a regular app BEFORE building the window (verified on
    // macOS 27 against a fullscreen Terminal Space): a window first created
    // while the app is still an Accessory agent is placed on whichever Space
    // is active — a fullscreen app's Space, where a normal-level window sits
    // behind the fullscreen content and is invisible on Desktop 1. A Regular
    // app's first window is created on the normal desktop Space, and
    // activating the app then switches to that Space with the window front.
    [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
    [self ensureControlCenterWindow];
    [self.popover close];
    NSWindow *win = self.window;
    if (![win isKindOfClass:[NSWindow class]]) {
        return;
    }
    // An accessory app's windows do not reliably become key, so the first click
    // gets swallowed just to focus them. While the optional control center is
    // open, act like a normal app so every click reaches the control.
    //
    // Keep the control center a normal window-level app; elevated windows
    // covered system dialogs and sat above other apps' full-screen content.
    // Explicitly opening (Spotlight/Finder reopen, menubar, duplicate launch)
    // must come to the FRONT of the Space the user is on right now: with plain
    // Managed behavior the window stays on Desktop 1 while a fullscreen app's
    // Space stays displayed, so MacSide becomes frontmost yet nothing is
    // visible ("launched but nothing appeared"). MoveToActiveSpace for this
    // open only (restored to Managed below, once the window has moved) gives
    // that without pinning the window to every Space.
    win.level = NSNormalWindowLevel;
    win.collectionBehavior |= NSWindowCollectionBehaviorMoveToActiveSpace;
    if (win.isMiniaturized) {
        [win deminiaturize:nil];
    }
    BOOL frameOnScreen = NO;
    for (NSScreen *screen in [NSScreen screens]) {
        if (NSIntersectsRect(win.frame, screen.visibleFrame)) {
            frameOnScreen = YES;
            break;
        }
    }
    if (!frameOnScreen) {
        [win center];
    }
    [self refreshTabContent];
    [win makeKeyAndOrderFront:nil];
    [win orderFrontRegardless];
    [win makeKeyWindow];
    if (@available(macOS 14.0, *)) {
        [NSApp activate];
    } else {
        [NSApp activateIgnoringOtherApps:YES];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (@available(macOS 14.0, *)) {
            [NSApp activate];
        } else {
            [NSApp activateIgnoringOtherApps:YES];
        }
        [weakSelf.window makeKeyAndOrderFront:nil];
        [weakSelf.window orderFrontRegardless];
    });
    // Back to plain Managed once the move has happened: the window stays on
    // the Space it was brought to, but later activations (e.g. Dock clicks)
    // no longer yank it across Spaces. The next explicit open re-adds it.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        win.collectionBehavior &= ~NSWindowCollectionBehaviorMoveToActiveSpace;
    });
}

- (void)windowWillClose:(NSNotification *)notification {
    (void)notification;
    // Back to a menu bar agent once the optional window is gone.
    if ([self.window isKindOfClass:[NSWindow class]]) {
        self.window.level = NSNormalWindowLevel;
    }
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    // Nothing is visible to refresh while the window is closed.
    [self stopPermissionStatusPolling];
}

- (void)quitAndReopen {
    NSString *appPath = [[NSBundle mainBundle] bundlePath];
    pid_t pid = getpid();
    NSString *quoted = [@"'" stringByAppendingString:[appPath stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"]];
    quoted = [quoted stringByAppendingString:@"'"];
    // Launch a fresh instance, then send a second open event. A menu bar agent
    // can start hidden, so the reopen is what brings the control center
    // forward even when the launch itself was not user-initiated.
    NSString *script = [NSString stringWithFormat:
        @"while kill -0 %d 2>/dev/null; do /bin/sleep 0.1; done; "
        @"/bin/sleep 0.2; /usr/bin/open -n %@ >/dev/null 2>&1; "
        @"/bin/sleep 1.2; /usr/bin/open %@ >/dev/null 2>&1",
        (int)pid, quoted, quoted];
    NSTask *relaunch = [[NSTask alloc] init];
    relaunch.launchPath = @"/bin/zsh";
    relaunch.arguments = @[@"-c", script];
    relaunch.environment = [[NSProcessInfo processInfo] environment];
    @try {
        [relaunch launch];
    } @catch (NSException *exception) {
        [self showAlert:@"Could not reopen" message:[exception reason] ?: @"Relaunch failed."];
        return;
    }
    [NSApp terminate:nil];
}

// Walk every tab, including the ones that are not currently selected.
- (void)applyWrappableOrientation:(BOOL)vertical inView:(NSView *)view {
    for (NSView *child in view.subviews) {
        if ([child isKindOfClass:[NSStackView class]] &&
            [child.identifier isEqualToString:MacSideWrappableRowIdentifier]) {
            NSStackView *stack = (NSStackView *)child;
            stack.orientation = vertical ? NSUserInterfaceLayoutOrientationVertical
                                         : NSUserInterfaceLayoutOrientationHorizontal;
            stack.alignment = vertical ? NSLayoutAttributeLeading : NSLayoutAttributeCenterY;
            stack.distribution = NSStackViewDistributionFill;
            stack.spacing = 8;
        }
        [self applyWrappableOrientation:vertical inView:child];
    }
}

- (void)updateResponsiveLayout {
    if (!self.window || !self.tabs) {
        return;
    }
    // Derive wrapping from the actual content width so resizing really changes
    // the layout (maxSize was a constant and never became narrow).
    CGFloat width = NSWidth(self.window.contentView.frame);
    BOOL narrow = width > 0.0 && width <= 520.0;
    // Skip the full recursive walk when the narrow/wide state did not change.
    if (self.hasResponsiveLayoutNarrow && narrow == self.lastResponsiveLayoutNarrow) {
        return;
    }
    self.hasResponsiveLayoutNarrow = YES;
    self.lastResponsiveLayoutNarrow = narrow;
    [self applyWrappableOrientation:narrow inView:self.window.contentView];
    for (NSTabViewItem *item in self.tabs.tabViewItems) {
        [self applyWrappableOrientation:narrow inView:item.view];
    }
}

// Resizing near a screen edge must not push the window off to the right where
// it disappears from view.
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)frameSize {
    if (sender != self.window) {
        return frameSize;
    }
    NSRect visible = (sender.screen ?: [NSScreen mainScreen]).visibleFrame;
    NSRect frame = sender.frame;
    NSSize size = frameSize;
    size.width = MIN(size.width, NSMaxX(visible) - NSMinX(frame) - 8.0);
    size.height = MIN(size.height, NSMaxY(visible) - NSMinY(frame) - 8.0);
    size.width = MAX(size.width, sender.minSize.width);
    size.height = MAX(size.height, sender.minSize.height);
    return size;
}

- (void)keepWindowOnScreen {
    if (self.clampingWindowFrame || !self.window) {
        return;
    }
    NSRect frame = self.window.frame;
    NSRect visible = (self.window.screen ?: [NSScreen mainScreen]).visibleFrame;
    NSRect adjusted = frame;
    if (NSMinX(adjusted) < NSMinX(visible) + 8.0) {
        adjusted.origin.x = NSMinX(visible) + 8.0;
    }
    if (NSMaxX(adjusted) > NSMaxX(visible) - 8.0) {
        adjusted.origin.x = NSMaxX(visible) - 8.0 - NSWidth(adjusted);
    }
    if (NSMinY(adjusted) < NSMinY(visible) + 8.0) {
        adjusted.origin.y = NSMinY(visible) + 8.0;
    }
    if (NSMaxY(adjusted) > NSMaxY(visible) - 8.0) {
        adjusted.origin.y = NSMaxY(visible) - 8.0 - NSHeight(adjusted);
    }
    if (!NSEqualRects(adjusted, frame)) {
        self.clampingWindowFrame = YES;
        [self.window setFrame:adjusted display:YES];
        self.clampingWindowFrame = NO;
    }
}

- (void)windowDidResize:(NSNotification *)notification {
    if (notification.object != self.window) {
        return;
    }
    if (self.responsiveLayoutPending) {
        return;
    }
    self.responsiveLayoutPending = YES;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        strongSelf.responsiveLayoutPending = NO;
        [strongSelf updateResponsiveLayout];
    });
}

- (void)windowDidChangeScreen:(NSNotification *)notification {
    if (notification.object == self.window) {
        [self keepWindowOnScreen];
    }
}

- (void)windowDidMove:(NSNotification *)notification {
    (void)notification;
    // Do not fight the user's dragging; clamp only on initial show and when
    // the window moves to a different screen.
}

- (void)buildWindow {
    NSWindow *window = [[NSWindow alloc] initWithContentRect:NSMakeRect(80, 80, 560, 620)
                                                   styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                     backing:NSBackingStoreBuffered
                                                       defer:NO];
    window.title = @"MacSide";
    // A genuinely resizable window; rows rewrap based on the content width.
    window.minSize = NSMakeSize(480, 420);
    window.maxSize = NSMakeSize(760, 760);
    window.delegate = self;
    // Keep the closed window alive for reopen (Spotlight/menubar): with the
    // default releasedWhenClosed=YES a closed window can go away under the
    // strong property, leaving a dangling pointer that crashes the next
    // reopen (2026-12-08 / 2026-12-13 crashes in ensureControlCenterWindow).
    window.releasedWhenClosed = NO;
    // Normal movable window (do not pin to a space).
    window.collectionBehavior = NSWindowCollectionBehaviorManaged;
    self.window = window;

    NSView *content = window.contentView;
    NSTextField *title = [self label:@"MacSide" size:24 bold:YES];
    self.headerStatus = [self label:@"Stopped" size:12 bold:NO];
    self.headerStatus.textColor = [NSColor secondaryLabelColor];
    NSStackView *heading = [NSStackView stackViewWithViews:@[title, self.headerStatus]];
    heading.translatesAutoresizingMaskIntoConstraints = NO;
    heading.orientation = NSUserInterfaceLayoutOrientationVertical;
    heading.alignment = NSLayoutAttributeLeading;
    heading.spacing = 2;

    NSStackView *top = [self topBarWithHeading:heading];
    __weak typeof(self) weakSelf = self;

    self.tabs = [[NSTabView alloc] init];
    self.tabs.translatesAutoresizingMaskIntoConstraints = NO;
    self.tabs.delegate = self;
    // Tab labels must not force the window wider than the content area.
    [self.tabs setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                           forOrientation:NSLayoutConstraintOrientationHorizontal];
    [self addTab:@"Server" view:[self serverTabView]];
    [self addTab:@"Devices" view:[self devicesTabView]];
    [self addTab:@"Updates" view:[self updatesTabView]];
    [self addTab:@"Helpers" view:[self helpersTabView]];
    [self addTab:@"Permissions" view:[self permissionsTabView]];
    [self addTab:@"Themes" view:[self themesTabView]];
    [self addTab:@"Wi-Fi" view:[self wifiTabView]];

    NSButton *guide = [self button:@"Guide" action:@selector(showGuideTab)];
    NSButton *reopen = [self button:@"Quit & reopen" action:@selector(quitAndReopen)];
    NSStackView *buttonRow = [NSStackView stackViewWithViews:@[guide, reopen]];
    buttonRow.translatesAutoresizingMaskIntoConstraints = NO;
    buttonRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttonRow.distribution = NSStackViewDistributionFillEqually;
    buttonRow.spacing = 8;

    NSTextField *copyright = [[NSTextField alloc] init];
    copyright.translatesAutoresizingMaskIntoConstraints = NO;
    copyright.stringValue = @"Copyright \u00A9 2026 Blazey485 \u00B7 Created by @Blazey485 \u00B7 AI-assisted development \u00B7 Discord: blaz3y__";
    copyright.bordered = NO;
    copyright.drawsBackground = NO;
    copyright.editable = NO;
    copyright.selectable = YES;
    copyright.alignment = NSTextAlignmentCenter;
    copyright.lineBreakMode = NSLineBreakByWordWrapping;
    copyright.font = [self fontForSize:10 bold:NO];
    copyright.textColor = [NSColor secondaryLabelColor];
    [copyright setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                        forOrientation:NSLayoutConstraintOrientationHorizontal];

    NSStackView *bottom = [NSStackView stackViewWithViews:@[buttonRow, copyright]];
    bottom.translatesAutoresizingMaskIntoConstraints = NO;
    bottom.orientation = NSUserInterfaceLayoutOrientationVertical;
    bottom.alignment = NSLayoutAttributeLeading;
    bottom.spacing = 6;
    self.bottomBar = bottom;
    [content addSubview:top];
    [content addSubview:self.tabs];
    [content addSubview:bottom];
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:content.topAnchor constant:16],
        [top.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [top.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.tabs.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:14],
        [self.tabs.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [self.tabs.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [self.tabs.bottomAnchor constraintEqualToAnchor:bottom.topAnchor constant:-12],
        [bottom.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:20],
        [bottom.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-20],
        [bottom.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-14],
        [buttonRow.leadingAnchor constraintEqualToAnchor:bottom.leadingAnchor],
        [buttonRow.trailingAnchor constraintEqualToAnchor:bottom.trailingAnchor],
        [copyright.leadingAnchor constraintEqualToAnchor:bottom.leadingAnchor],
        [copyright.trailingAnchor constraintEqualToAnchor:bottom.trailingAnchor]
    ]];

    self.autoUpdateButton.state = [[NSUserDefaults standardUserDefaults] boolForKey:@"MacSideAutoUpdate"] ? NSControlStateValueOn : NSControlStateValueOff;
    // Defer so the initial layout pass is not re-entered while constraints are
    // still being activated (which logs a layout-recursion warning and can
    // stall the UI).
    dispatch_async(dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf updateResponsiveLayout];
        if (!strongSelf.didInitialClamp) {
            strongSelf.didInitialClamp = YES;
            [strongSelf keepWindowOnScreen];
        }
    });
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    (void)tabView;
    NSString *identifier = [[tabViewItem identifier] description] ?: @"";
    if ([identifier isEqualToString:@"Devices"]) {
        [self reloadDevices];
        [self startDevicesRefreshTimer];
    } else if ([identifier isEqualToString:@"Permissions"]) {
        [self refreshPermissionCheckmarksAsync];
    } else if ([identifier isEqualToString:@"Wi-Fi"]) {
        [self refreshWiFiState];
    } else {
        [self stopDevicesRefreshTimer];
    }
    [self updatePermissionStatusPollingForTab:identifier];
    // Always show the top of the newly selected tab.
    NSView *content = tabViewItem.view;
    __block NSScrollView *foundScroll = nil;
    if ([content isKindOfClass:[NSScrollView class]]) {
        foundScroll = (NSScrollView *)content;
    } else {
        for (NSView *sub in content.subviews) {
            if ([sub isKindOfClass:[NSScrollView class]]) {
                foundScroll = (NSScrollView *)sub;
                break;
            }
        }
    }
    if (foundScroll) {
        NSScrollView *sv = foundScroll;
        dispatch_async(dispatch_get_main_queue(), ^{
            NSClipView *clip = sv.contentView;
            NSView *doc = sv.documentView;
            if (!doc) return;
            [doc layoutSubtreeIfNeeded];
            NSPoint top = NSMakePoint(0, 0);
            if (!doc.isFlipped) {
                CGFloat maxY = NSMaxY(doc.bounds) - NSHeight(clip.bounds);
                if (maxY < 0) maxY = 0;
                top = NSMakePoint(0, maxY);
            }
            [clip scrollToPoint:top];
            [sv reflectScrolledClipView:clip];
        });
    }
}

- (void)refreshTabContent {
    NSString *identifier = [[self.tabs selectedTabViewItem].identifier description] ?: @"";
    if ([identifier isEqualToString:@"Devices"]) {
        [self reloadDevices];
        [self startDevicesRefreshTimer];
    } else if ([identifier isEqualToString:@"Permissions"]) {
        [self refreshPermissionCheckmarksAsync];
    } else if ([identifier isEqualToString:@"Wi-Fi"]) {
        [self refreshWiFiState];
    } else {
        [self stopDevicesRefreshTimer];
    }
    [self updateStatusItemBadge];
    // The window may have been closed while the Permissions tab was selected;
    // make sure the poll matches the tab that is about to be shown.
    [self updatePermissionStatusPollingForTab:identifier];
}

- (void)addTab:(NSString *)title view:(NSView *)view {
    NSTabViewItem *item = [[NSTabViewItem alloc] initWithIdentifier:title];
    item.label = title;
    item.view = view;
    [self.tabs addTabViewItem:item];
}

@end
