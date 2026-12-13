// Created by @Blazey485 — MacSide · https://github.com/Blazey485/MacSide
// SPDX-License-Identifier: MIT
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#import <ApplicationServices/ApplicationServices.h>
#import <CoreGraphics/CGWindow.h>
#import <unistd.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <ServiceManagement/ServiceManagement.h>
#import <UserNotifications/UserNotifications.h>
#import "appdelegate.h"

// Native MacSide control panel. The Python server and all project files live
// inside this app bundle under Resources/MacSide. User state lives in
// ~/Library/Application Support/MacSide/state so updates never erase it.

NSString *const MacSideMacThemeDefaultsKey = @"MacSideTheme";
NSString *const MacSidePhoneThemeDefaultsKey = @"MacSidePhoneTheme";
NSString *const MacSideSafeNetworksKey = @"MacSideSafeNetworks";
NSString *const MacSideAutoStartSafeWiFiKey = @"MacSideAutoStartSafeWiFi";
NSString *const MacSideAutomationGrantedKey = @"MacSideAutomationGranted";
NSString *const MacSideLocationGrantedKey = @"MacSideLocationGranted";
NSString *const MacSideBluetoothGrantedKey = @"MacSideBluetoothGranted";
// Views tagged with this identifier are themed as raised cards (see
// applyThemeToView:): control background, line border, rounded corners.
NSString *const MacSideCardIdentifier = @"MacSideCard";
// Scroll views tagged with this identifier are themed as sunken log panels.
NSString *const MacSideLogPanelIdentifier = @"MacSideLogPanel";
// Rows tagged with this identifier switch to a vertical layout at narrow widths.
NSString *const MacSideWrappableRowIdentifier = @"MacSideWrappableRow";








@implementation MacSideAppDelegate

+ (void)initialize {
    if (self != [MacSideAppDelegate class]) {
        return;
    }
    MacSideLoadThemeDefinitions();
}


- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    // Route SIGTERM/SIGINT through normal termination so stopServer runs.
    // Without this, `kill <MacSide pid>` (SIGTERM) kills the app process
    // outright and orphans the Python server (observed PPID 1, still
    // listening on the port). GCD signal sources deliver on the main
    // queue, so the handler can safely call [NSApp terminate:].
    self.signalSources = [NSMutableArray array];
    int signalsToHandle[] = {SIGTERM, SIGINT};
    for (NSUInteger signalIndex = 0; signalIndex < 2; signalIndex++) {
        int sig = signalsToHandle[signalIndex];
        signal(sig, SIG_IGN);
        dispatch_source_t source = dispatch_source_create(
            DISPATCH_SOURCE_TYPE_SIGNAL, (unsigned long)sig, 0,
            dispatch_get_main_queue());
        if (!source) {
            continue;
        }
        dispatch_source_set_event_handler(source, ^{
            [NSApp terminate:nil];
        });
        dispatch_resume(source);
        [self.signalSources addObject:source];
    }
    // Deliberate migration cleanup: releases before the checksum-verified
    // update revamp gated installs on a Developer Team ID preference and an
    // "allow unverified updates" toggle. Unsigned GitHub releases are now
    // verified by SHA-256 checksum instead, so drop the obsolete keys.
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"MacSideTeamID"];
    [[NSUserDefaults standardUserDefaults] removeObjectForKey:@"MacSideAllowUnverifiedUpdates"];
    [self applyPendingAppUpdate];
    [self buildMenu];
    [self installQuitShortcut];
    [self applyAppIcon];
    // The control center window is heavy (nine tab views, ~90 label/button
    // constructions plus hundreds of constraints) and is only shown from the
    // menu bar, so build it on first openControlCenter instead of here.
    // ensureControlCenterWindow replays the window-bound refreshes below once
    // it exists.
    [self buildStatusBar];
    self.logFollowTail = YES;
    self.lastPermissionStates = @{};
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self
                                                        selector:@selector(openControlCenter)
                                                            name:@"MacSideOpenControlCenter"
                                                          object:nil];
    [self refreshPermissionCheckmarks];
    // The 2 s permission poll only matters while the Permissions tab is on
    // screen; it starts when that tab is selected instead of for the whole
    // life of the app (see tabView:didSelectTabViewItem:).
    [self checkAutomationPermissionOnce];
    [self requestNotificationPermissionIfNeeded];
    [self applyMacTheme];
    [self refreshConnectionInfo];
    [self reloadDevices];
    [self updateVersionLabel];
    [self updateButtons];
    [self startWiFiMonitor];
    self.promptedPairRequests = [NSMutableSet set];
    [self startPairRequestWatcher];

    // Show the control center on launch so a freshly opened app is visible
    // instead of appearing to do nothing in the menu bar.
    [self openControlCenter];

    if ([[NSUserDefaults standardUserDefaults] boolForKey:@"MacSideAutoUpdate"]) {
        [self performSelector:@selector(autoUpdate) withObject:nil afterDelay:1.5];
    }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender {
    (void)sender;
    // Do not let the Wi-Fi watcher restart the server while we are quitting.
    self.manualStopSSID = self.currentSSID;
    [self.wifiTimer invalidate];
    self.wifiTimer = nil;
    [self stopWiFiPathMonitor];
    [self stopDevicesRefreshTimer];
    [self stopPairRequestWatcher];
    [self cancelPendingAuth];
    [self stopServer];
    return NSTerminateNow;
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    (void)notification;
    [self stopKeepAwake];
    [self.wifiTimer invalidate];
    self.wifiTimer = nil;
    [self stopWiFiPathMonitor];
    [self stopDevicesRefreshTimer];
    [self stopPairRequestWatcher];
    [self cancelPendingAuth];
    [self stopServer];
}

// A second launch (Finder, Spotlight, `open -n`) should bring back the control
// center when the optional window had been closed.
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flags {
    (void)sender;
    (void)flags;
    // Always bring the control center forward on a reopen (Finder icon,
    // Spotlight, second `open`): the window may be visible yet on another
    // Space or behind a fullscreen app, which is exactly the "launched but
    // nothing appeared" report.
    [self openControlCenter];
    return YES;
}

// MacSide is a menu bar app: closing the optional window must not quit it.
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return NO;
}

- (void)buildMenu {
    NSMenu *mainMenu = [[NSMenu alloc] init];

    NSMenuItem *appItem = [[NSMenuItem alloc] initWithTitle:@"MacSide" action:nil keyEquivalent:@""];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"MacSide"];
    NSMenuItem *about = [[NSMenuItem alloc] initWithTitle:@"About MacSide"
                                                   action:@selector(orderFrontStandardAboutPanel:)
                                            keyEquivalent:@""];
    about.target = NSApp;
    [appMenu addItem:about];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *hide = [[NSMenuItem alloc] initWithTitle:@"Hide MacSide"
                                                  action:@selector(hide:)
                                           keyEquivalent:@"h"];
    hide.target = NSApp;
    [appMenu addItem:hide];
    NSMenuItem *hideOthers = [[NSMenuItem alloc] initWithTitle:@"Hide Others"
                                                        action:@selector(hideOtherApplications:)
                                                 keyEquivalent:@"h"];
    hideOthers.keyEquivalentModifierMask = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    hideOthers.target = NSApp;
    [appMenu addItem:hideOthers];
    NSMenuItem *showAll = [[NSMenuItem alloc] initWithTitle:@"Show All"
                                                     action:@selector(unhideAllApplications:)
                                              keyEquivalent:@""];
    showAll.target = NSApp;
    [appMenu addItem:showAll];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit MacSide"
                                                  action:@selector(terminate:)
                                           keyEquivalent:@"q"];
    quit.target = NSApp;
    [appMenu addItem:quit];
    appItem.submenu = appMenu;
    [mainMenu addItem:appItem];

    NSMenuItem *editItem = [[NSMenuItem alloc] initWithTitle:@"Edit" action:nil keyEquivalent:@""];
    NSMenu *editMenu = [[NSMenu alloc] initWithTitle:@"Edit"];
    [editMenu addItemWithTitle:@"Undo" action:@selector(undo:) keyEquivalent:@"z"];
    [editMenu addItemWithTitle:@"Redo" action:@selector(redo:) keyEquivalent:@"Z"];
    [editMenu addItem:[NSMenuItem separatorItem]];
    [editMenu addItemWithTitle:@"Cut" action:@selector(cut:) keyEquivalent:@"x"];
    [editMenu addItemWithTitle:@"Copy" action:@selector(copy:) keyEquivalent:@"c"];
    [editMenu addItemWithTitle:@"Paste" action:@selector(paste:) keyEquivalent:@"v"];
    [editMenu addItemWithTitle:@"Select All" action:@selector(selectAll:) keyEquivalent:@"a"];
    editItem.submenu = editMenu;
    [mainMenu addItem:editItem];

    // Permission controls live in the Permissions tab only; duplicating them
    // in the main menu made the two paths drift apart.

    NSMenuItem *windowItem = [[NSMenuItem alloc] initWithTitle:@"Window" action:nil keyEquivalent:@""];
    NSMenu *windowMenu = [[NSMenu alloc] initWithTitle:@"Window"];
    [windowMenu addItemWithTitle:@"Minimize" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [windowMenu addItemWithTitle:@"Zoom" action:@selector(performZoom:) keyEquivalent:@""];
    windowItem.submenu = windowMenu;
    [mainMenu addItem:windowItem];

    [NSApp setMainMenu:mainMenu];
    [NSApp setWindowsMenu:windowMenu];
}































- (void)applyAppIcon {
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
            [NSApp setApplicationIconImage:image];
            return;
        }
    }
}

#pragma mark - Menu bar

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
    if (_window && ![_window isKindOfClass:[NSWindow class]]) {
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

#pragma mark - Paths and process helpers

- (NSString *)runtimePath {
    NSString *resource = [[NSBundle mainBundle] resourcePath] ?: NSHomeDirectory();
    NSString *path = [resource stringByAppendingPathComponent:@"MacSide"];
    if ([[NSFileManager defaultManager] fileExistsAtPath:[path stringByAppendingPathComponent:@"macos/server.py"]]) {
        return path;
    }
    // Convenience for running the .m file from a local build directory.
    NSString *source = [[NSBundle mainBundle] bundlePath];
    NSString *parent = [[source stringByDeletingLastPathComponent] stringByDeletingLastPathComponent];
    return parent;
}

- (NSString *)supportPath {
    NSString *base = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Application Support/MacSide"];
    [[NSFileManager defaultManager] createDirectoryAtPath:base
                              withIntermediateDirectories:YES
                                               attributes:@{NSFilePosixPermissions: @0700}
                                                    error:nil];
    [self chmodPath:base mode:0700];
    return base;
}

- (NSString *)statePath {
    NSString *path = [[self supportPath] stringByAppendingPathComponent:@"state"];
    NSFileManager *files = [NSFileManager defaultManager];
    [files createDirectoryAtPath:path
        withIntermediateDirectories:YES
                         attributes:@{NSFilePosixPermissions: @0700}
                              error:nil];
    [self chmodPath:path mode:0700];

    // Import only this app's own bundled starter state. Walking up into the
    // bundle's parent directories could adopt an unrelated installation's
    // master token; if there is no token here, just start clean.
    BOOL hasToken = [files fileExistsAtPath:[path stringByAppendingPathComponent:@"token"]];
    BOOL hasDevices = [files fileExistsAtPath:[path stringByAppendingPathComponent:@"devices.json"]];
    if (!hasToken && !hasDevices) {
        NSString *legacy = [[self runtimePath] stringByAppendingPathComponent:@".state"];
        if ([files fileExistsAtPath:[legacy stringByAppendingPathComponent:@"token"]]) {
            for (NSString *name in @[@"token", @"devices.json", @"layout.json", @"allow_terminal"]) {
                NSString *source = [legacy stringByAppendingPathComponent:name];
                NSString *destination = [path stringByAppendingPathComponent:name];
                if ([files fileExistsAtPath:source] && ![files fileExistsAtPath:destination]) {
                    [files copyItemAtPath:source toPath:destination error:nil];
                    [self chmodPath:destination mode:0600];
                }
            }
        }
    }
    return path;
}

- (void)chmodPath:(NSString *)path mode:(mode_t)mode {
    NSDictionary *attrs = @{NSFilePosixPermissions: @(mode)};
    [[NSFileManager defaultManager] setAttributes:attrs ofItemAtPath:path error:nil];
}

// Update verification is checksum-based inside app-update.sh /
// verify-release.sh (the release SHA256SUMS must match the download), so no
// identity environment is passed: the plain app environment is enough.
- (NSDictionary *)updateEnvironment {
    return [self appEnvironment];
}

- (NSDictionary *)appEnvironment {
    NSMutableDictionary *env = [[[NSProcessInfo processInfo] environment] mutableCopy];
    env[@"MACSIDE_STATE_DIR"] = [self statePath];
    // Fail closed: the bundled server must never print the raw token, setup
    // URL, or ASCII QR into the log view. The app still builds its own QR
    // from the short-lived #p= pairing code, and redacts the log as a second layer.
    env[@"MACSIDE_QUIET"] = @"1";
    return env;
}

- (NSString *)trim:(NSString *)value {
    if (!value) {
        return @"";
    }
    return [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

- (NSString *)runCommand:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments {
    return [self runCommand:launchPath arguments:arguments environment:[self appEnvironment]];
}

- (NSString *)lastOutputLine:(NSString *)output {
    NSArray<NSString *> *lines = [output componentsSeparatedByCharactersInSet:
        [NSCharacterSet newlineCharacterSet]];
    for (NSString *line in [lines reverseObjectEnumerator]) {
        NSString *clean = [self trim:line];
        if (clean.length) {
            return clean;
        }
    }
    return @"";
}

- (NSString *)lastOutputLines:(NSString *)output count:(NSUInteger)count {
    NSArray<NSString *> *lines = [output componentsSeparatedByCharactersInSet:
        [NSCharacterSet newlineCharacterSet]];
    NSMutableArray *usable = [NSMutableArray array];
    for (NSString *line in lines) {
        NSString *clean = [self trim:line];
        if (clean.length) {
            [usable addObject:clean];
        }
    }
    NSUInteger from = usable.count > count ? usable.count - count : 0;
    return [[usable subarrayWithRange:NSMakeRange(from, usable.count - from)] componentsJoinedByString:@"\n"];
}

- (NSInteger)runCommand:(NSString *)launchPath
               arguments:(NSArray<NSString *> *)arguments
             environment:(NSDictionary *)environment
                  output:(NSString **)output {
    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:launchPath];
    [task setArguments:arguments];
    [task setEnvironment:environment];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];

    @try {
        [task launch];
    } @catch (NSException *exception) {
        if (output) {
            *output = [exception reason] ?: @"Could not launch command.";
        }
        return 1;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    [task waitUntilExit];
    NSString *text = [self trim:[[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @""];
    if (output) {
        *output = text;
    }
    return task.terminationStatus;
}

- (NSString *)runCommand:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments environment:(NSDictionary *)environment {
    NSString *output = nil;
    NSInteger status = [self runCommand:launchPath arguments:arguments environment:environment output:&output];
    if (status != 0) {
        NSString *line = [self lastOutputLine:output];
        [self appendServerLog:[NSString stringWithFormat:
            @"Command failed (%@): %@\n", [launchPath lastPathComponent], line.length ? line : @"unknown error"]];
    }
    return output ?: @"";
}

- (void)runCommandAsync:(NSString *)launchPath
              arguments:(NSArray<NSString *> *)arguments
             completion:(void (^)(NSString *output, NSInteger status))completion {
    [self runCommandAsync:launchPath arguments:arguments environment:[self appEnvironment] completion:completion];
}

- (void)runCommandAsync:(NSString *)launchPath
              arguments:(NSArray<NSString *> *)arguments
            environment:(NSDictionary *)environment
             completion:(void (^)(NSString *output, NSInteger status))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSTask *task = [[NSTask alloc] init];
        [task setLaunchPath:launchPath];
        [task setArguments:arguments];
        [task setEnvironment:environment];
        NSPipe *pipe = [NSPipe pipe];
        [task setStandardOutput:pipe];
        [task setStandardError:pipe];
        NSMutableData *output = [NSMutableData data];
        pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
            NSData *chunk = [handle availableData];
            if (chunk.length) {
                [output appendData:chunk];
            }
        };
        [task setTerminationHandler:^(NSTask *finished) {
            pipe.fileHandleForReading.readabilityHandler = nil;
            NSString *text = [[NSString alloc] initWithData:output encoding:NSUTF8StringEncoding] ?: @"";
            NSInteger status = [finished terminationStatus];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion([self trim:text], status);
            });
        }];
        @try {
            [task launch];
        } @catch (NSException *exception) {
            dispatch_async(dispatch_get_main_queue(), ^{
                completion([NSString stringWithFormat:@"Could not run %@", launchPath], 1);
            });
        }
    });
}

#pragma mark - Safe Wi-Fi



















#pragma mark - Launch at login










#pragma mark - Notifications

- (void)requestNotificationPermissionIfNeeded {
    if (@available(macOS 10.14, *)) {
        UNUserNotificationCenter *center =
            [UNUserNotificationCenter currentNotificationCenter];
        [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
            if (settings.authorizationStatus == UNAuthorizationStatusNotDetermined) {
                [center requestAuthorizationWithOptions:(UNAuthorizationOptionAlert |
                                                         UNAuthorizationOptionSound)
                                      completionHandler:^(BOOL granted, NSError *error) {
                    (void)granted;
                    (void)error;
                }];
            }
        }];
    }
}

- (void)notifyTrustedWiFi:(NSString *)ssid running:(BOOL)running {
    NSString *body = running
        ? [NSString stringWithFormat:@"Trusted Wi-Fi detected (%@) — MacSide is running.", ssid]
        : [NSString stringWithFormat:@"Trusted Wi-Fi detected (%@) — running MacSide.", ssid];
    if (@available(macOS 10.14, *)) {
        UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];
        content.title = @"MacSide";
        content.body = body;
        content.sound = [UNNotificationSound defaultSound];
        UNNotificationRequest *request = [UNNotificationRequest requestWithIdentifier:[[NSUUID UUID] UUIDString]
                                                                              content:content
                                                                              trigger:nil];
        [[UNUserNotificationCenter currentNotificationCenter]
            addNotificationRequest:request
                 withCompletionHandler:nil];
        return;
    }
    [self runCommandAsync:@"/usr/bin/osascript"
                arguments:@[@"-e", @"on run argv",
                            @"-e", @"display notification (item 1 of argv) with title \"MacSide\"",
                            @"-e", @"end run", body]
               completion:^(NSString *output, NSInteger status) {
        (void)output;
        (void)status;
    }];
}

#pragma mark - Token, URL, and QR

- (NSString *)tokenFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"token"];
    NSString *token = [self trim:[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]];
    return token.length ? token : nil;
}

// The server writes a short-lived QR code. It is not the master token: it
// only proves the phone saw a fresh QR, and the Mac still approves the request.
- (NSString *)pairCodeFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"pair-code"];
    NSString *code = [self trim:[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]];
    return [code hasPrefix:@"p_"] ? code : nil;
}

- (NSString *)token {
    NSString *token = [self tokenFromFile];
    if (token) {
        self.cachedToken = token;
        return token;
    }
    if (self.cachedToken.length) {
        return self.cachedToken;
    }
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        return nil;
    }
    [self runCommand:@"/bin/zsh" arguments:@[script, @"--print-token"]];
    self.cachedToken = [self tokenFromFile];
    return self.cachedToken;
}

- (NSString *)lanIP {
    NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - self.cachedLANIPAt;
    if (self.cachedLANIP.length && age < 30.0) {
        return self.cachedLANIP;
    }
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/lan-ip.sh"];
    NSString *output = [self runCommand:@"/bin/zsh" arguments:@[script]];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        NSString *clean = [self trim:line];
        if ([clean rangeOfString:@"."].location != NSNotFound &&
            [clean rangeOfString:@"No LAN IP"].location == NSNotFound) {
            self.cachedLANIP = clean;
            self.cachedLANIPAt = [NSDate timeIntervalSinceReferenceDate];
            return clean;
        }
    }
    self.cachedLANIP = @"127.0.0.1";
    self.cachedLANIPAt = [NSDate timeIntervalSinceReferenceDate];
    return self.cachedLANIP;
}

- (NSString *)currentPortValue {
    NSString *port = [self trim:self.portField.stringValue];
    return port.length ? port : @"47829";
}

// The visible URL fields never expose the token until Reveal is pressed. The
// QR code and the Copy action still use the real URL.
- (NSString *)maskedSetupURL:(NSString *)url {
    if (self.tokenVisible) {
        return url;
    }
    for (NSString *marker in @[@"#t=", @"#p="]) {
        NSRange found = [url rangeOfString:marker];
        if (found.location == NSNotFound) {
            continue;
        }
        NSRange fragment = NSMakeRange(NSMaxRange(found), url.length - NSMaxRange(found));
        return [url stringByReplacingCharactersInRange:fragment withString:@"••••••••"];
    }
    return url;
}

- (void)updateSetupURLFields {
    self.setupURLField.stringValue = [self maskedSetupURL:self.lastConnectionURL ?: @""];
    self.popoverURLField.stringValue = [self maskedSetupURL:self.lastConnectionURL ?: @""];
    [self.setupURLField setAccessibilityValue:self.tokenVisible
        ? @"Setup URL with visible token" : @"Setup URL with hidden token"];
}

- (void)refreshConnectionInfo {
    NSString *token = [self token];
    if (!token) {
        [self updateServerStatus:@"Could not read or create the master token."];
        return;
    }
    NSString *host = [self lanIP];
    NSString *port = [self currentPortValue];
    self.currentHost = host;
    self.currentPort = port;
    NSString *pairCode = [self pairCodeFromFile];
    NSString *url = pairCode.length
        ? [NSString stringWithFormat:@"http://%@:%@/#p=%@", host, port, pairCode]
        : [NSString stringWithFormat:@"http://%@:%@/", host, port];
    BOOL connectionChanged = ![url isEqualToString:self.lastConnectionURL];
    if (connectionChanged) {
        self.lastConnectionURL = url;
    }
    // The QR view exists only once the window is built (lazily on first
    // open), so fill it when it is still empty even if the URL did not change.
    if (connectionChanged || (self.qrView && !self.qrView.image)) {
        self.qrView.image = [self qrImageForString:url];
    }
    [self updateSetupURLFields];
    [self updateTokenDisplay];

    NSString *detail = [host isEqualToString:@"127.0.0.1"]
        ? @"Token ready · no LAN IP found, phone cannot connect"
        : [NSString stringWithFormat:@"Token ready · LAN %@:%@", host, port];
    [self updateServerStatus:detail];
}

- (NSImage *)qrImageForString:(NSString *)value {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    if (!filter || !data) {
        return nil;
    }
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *image = filter.outputImage;
    if (!image) {
        return nil;
    }
    // Draw at native module size and upscale with interpolation disabled so
    // QR modules stay crisp instead of blurring into unreadable greys.
    NSCIImageRep *rep = [NSCIImageRep imageRepWithCIImage:image];
    NSImage *native = [[NSImage alloc] initWithSize:rep.size];
    [native addRepresentation:rep];
    NSSize size = NSMakeSize(160, 160);
    NSImage *result = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSGraphicsContext *context = [NSGraphicsContext currentContext];
        NSImageInterpolation previous = context.imageInterpolation;
        context.imageInterpolation = NSImageInterpolationNone;
        [native drawInRect:rect];
        context.imageInterpolation = previous;
        return YES;
    }];
    return result;
}

- (void)updateTokenDisplay {
    NSString *token = [self token];
    if (!token) {
        self.tokenField.stringValue = @"Unavailable";
        return;
    }
    if (self.tokenVisible) {
        self.tokenField.stringValue = token;
        self.revealButton.title = @"Hide";
    } else {
        self.tokenField.stringValue = @"•••••••••••••••••••• (master token)";
        self.revealButton.title = @"Reveal";
    }
}

// Explicit confirmation step before a destructive token rotation.
- (void)requestTokenRotation {
    BOOL confirmed = [self confirm:@"Change QR code & master token?"
                           message:@"This creates a new master token and QR code. Every paired phone must scan the new QR code again. The server restarts if it is running."
                                ok:@"Change token"];
    if (confirmed) {
        [self rotateToken];
    }
}

- (void)rotateToken {
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        [self showAlert:@"Could not change token" message:@"The MacSide runtime is missing from this app bundle."];
        return;
    }

    NSString *oldToken = [self tokenFromFile];
    BOOL wasRunning = self.serverTask != nil;
    if (wasRunning) {
        // Rotation is not a manual stop, so do not suppress Wi-Fi auto-start.
        [self stopServer];
        self.manualStopSSID = nil;
    }

    // --new-token writes a fresh token; --print-token exits without starting a server.
    // Run it off the main thread so the control center stays responsive.
    self.cachedToken = nil;
    __weak typeof(self) weakSelf = self;
    [self runCommandAsync:@"/bin/zsh" arguments:@[script, @"--new-token", @"--print-token"]
               completion:^(NSString *output, NSInteger status) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            NSString *line = [strongSelf lastOutputLine:output];
            NSString *newToken = [strongSelf tokenFromFile];
            if (status != 0 || !newToken.length || [newToken isEqualToString:oldToken]) {
                NSString *message = line.length
                    ? [NSString stringWithFormat:@"The master token was not updated (%@). Nothing was changed.", line]
                    : @"The master token was not updated. Nothing was changed.";
                [strongSelf showAlert:@"Could not change token" message:message];
                if (wasRunning) {
                    [strongSelf performSelector:@selector(startServer) withObject:nil afterDelay:1.0];
                }
                return;
            }

            // Force a fresh setup URL and QR image even when host and port are unchanged.
            strongSelf.lastConnectionURL = @"";
            strongSelf.tokenVisible = NO;
            strongSelf.cryptoInfo = nil;
            [strongSelf refreshConnectionInfo];
            [strongSelf appendServerLog:@"Master token and QR code changed. Paired phones must scan the new QR code.\n"];
            [strongSelf announceStatus:@"Master token changed"];
            if (wasRunning) {
                [strongSelf performSelector:@selector(startServer) withObject:nil afterDelay:1.0];
            }
        }];
}

- (BOOL)validPort:(NSString *)port {
    NSInteger value = [port integerValue];
    return value >= 1 && value <= 65535 && [port rangeOfString:@"^[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}

#pragma mark - Ping phone

// Best-effort: the phone only rings while MacSide is open in its browser and
// polling /status. The server keeps the ping fresh for ~20 seconds.
- (void)pingPhone:(id)sender {
    (void)sender;
    if (!self.serverTask) {
        [self showAlert:@"MacSide is not running"
                 message:@"Start the server before pinging the phone."];
        return;
    }
    [self announceStatus:@"Pinging the phone..."];
    [self apiPost:@"/ping-phone"
           body:@{@"message": @"Your Mac is looking for you."}
       completion:^(NSDictionary *json) {
        __strong typeof(self) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        if ([json[@"ok"] boolValue]) {
            [strongSelf announceStatus:@"Ping sent to the phone."];
            [strongSelf showInAppNoticeTitle:@"Ping phone"
                                     message:@"The phone vibrates and rings while MacSide is open in its browser. A closed or locked browser cannot be reached."];
        } else {
            [strongSelf announceStatus:json[@"message"] ?: @"Could not ping the phone."];
        }
    }];
}

#pragma mark - Send to phone

- (void)sendToPhone:(id)sender {
    (void)sender;
    [NSApp activateIgnoringOtherApps:YES];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"Send to phone";
    panel.message = @"Choose a file or folder to send to your phone. Folders are zipped before sending. 10 MB limit.";
    panel.level = NSFloatingWindowLevel;
    __weak typeof(self) weakSelf = self;
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK || panel.URLs.count == 0) {
            return;
        }
        [strongSelf stageTransferURLs:panel.URLs];
    }];
}

- (void)stageTransferURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) {
        return;
    }
    NSURL *url = urls.firstObject;
    if (urls.count > 1) {
        [self announceStatus:@"Only one file or folder can be sent at a time."];
    }
    [self stageTransferFileAtURL:url];
}

- (void)stageTransferFileAtURL:(NSURL *)url {
    if (!url.isFileURL) {
        [self showAlert:@"Cannot send item" message:@"Only local files and folders can be sent to phone."];
        return;
    }
    NSString *path = url.path;
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir]) {
        [self showAlert:@"Cannot send item" message:@"The selected item could not be found."];
        return;
    }

    NSString *token = [self tokenFromFile] ?: self.cachedToken;
    if (!token.length) {
        [self showAlert:@"Cannot send to phone" message:@"The MacSide token is unavailable. Start or refresh MacSide first."];
        return;
    }
    NSString *port = [self currentPortValue];
    if (![self validPort:port]) {
        [self showAlert:@"Cannot send to phone" message:@"Set a valid MacSide port before sending."];
        return;
    }

    NSURL *uploadURL = url;
    NSString *name = url.lastPathComponent ?: @"transfer";
    NSString *kind = @"file";
    NSURL *tempZip = nil;

    if (isDir) {
        NSError *zipError = nil;
        tempZip = [self zipDirectoryAtURL:url error:&zipError];
        if (!tempZip) {
            NSString *msg = zipError.localizedDescription ?: @"Could not create a zip archive for this folder.";
            [self showAlert:@"Cannot send folder" message:[msg stringByAppendingString:@" For larger transfers, use AirDrop or LocalSend."]];
            return;
        }
        uploadURL = tempZip;
        name = [name stringByAppendingString:@".zip"];
        kind = @"folder";
    }

    NSError *attrError = nil;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:uploadURL.path error:&attrError];
    unsigned long long fileSize = [attrs fileSize];
    NSUInteger limit = 10 * 1024 * 1024;
    if (fileSize > limit) {
        if (tempZip) {
            [[NSFileManager defaultManager] removeItemAtURL:tempZip error:nil];
        }
        NSString *mb = [NSString stringWithFormat:@"%.1f MB", (double)fileSize / (1024.0 * 1024.0)];
        [self showAlert:@"File too large"
                message:[NSString stringWithFormat:@"%@ is %@. The Send to phone limit is 10 MB. For larger files, use AirDrop or LocalSend.", name, mb]];
        return;
    }

    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:uploadURL options:NSDataReadingMappedIfSafe error:&readError];
    if (tempZip) {
        [[NSFileManager defaultManager] removeItemAtURL:tempZip error:nil];
    }
    if (!data) {
        [self showAlert:@"Cannot send item" message:readError.localizedDescription ?: @"Could not read the selected item."];
        return;
    }
    if (data.length > limit) {
        NSString *mb = [NSString stringWithFormat:@"%.1f MB", (double)data.length / (1024.0 * 1024.0)];
        [self showAlert:@"File too large"
                message:[NSString stringWithFormat:@"%@ is %@. The Send to phone limit is 10 MB. For larger files, use AirDrop or LocalSend.", name, mb]];
        return;
    }

    [self uploadTransferData:data name:name kind:kind];
}

- (NSURL *)zipDirectoryAtURL:(NSURL *)dirURL error:(NSError **)error {
    NSString *base = dirURL.lastPathComponent ?: @"folder";
    NSString *tempDir = NSTemporaryDirectory() ?: @"/tmp";
    NSString *zipName = [NSString stringWithFormat:@"macside-transfer-%@-%@.zip",
                         [[NSProcessInfo processInfo] globallyUniqueString], base];
    NSString *zipPath = [tempDir stringByAppendingPathComponent:zipName];
    [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/ditto";
    task.arguments = @[@"-c", @"-k", @"--sequesterRsrc", @"--keepParent", dirURL.path, zipPath];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardError = errPipe;
    task.standardOutput = [NSPipe pipe];
    @try {
        [task launch];
        [task waitUntilExit];
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Could not run ditto to zip folder."}];
        }
        return nil;
    }
    if (task.terminationStatus != 0) {
        NSData *errData = [errPipe.fileHandleForReading readDataToEndOfFile];
        NSString *errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
        errText = [self trim:errText];
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:task.terminationStatus
                                     userInfo:@{NSLocalizedDescriptionKey: errText.length ? errText : @"ditto failed to zip the folder."}];
        }
        [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];
        return nil;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:zipPath]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"Zip file was not created."}];
        }
        return nil;
    }
    return [NSURL fileURLWithPath:zipPath];
}

- (void)uploadTransferData:(NSData *)data name:(NSString *)name kind:(NSString *)kind {
    NSString *token = [self tokenFromFile] ?: self.cachedToken;
    NSString *port = [self currentPortValue];
    if (!token.length || ![self validPort:port]) {
        [self showAlert:@"Cannot send to phone" message:@"MacSide token or port is unavailable."];
        return;
    }

    NSString *encoded = [data base64EncodedStringWithOptions:0];
    NSDictionary *payload = @{@"name": name ?: @"transfer", @"data": encoded ?: @"", @"kind": kind ?: @"file"};
    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!body) {
        [self showAlert:@"Cannot send to phone" message:jsonError.localizedDescription ?: @"Could not encode transfer request."];
        return;
    }

    NSString *lanIP = [self lanIP];
    NSMutableArray<NSString *> *hosts = [NSMutableArray arrayWithObject:@"127.0.0.1"];
    if (lanIP.length && ![lanIP isEqualToString:@"127.0.0.1"] && [lanIP rangeOfString:@"."].location != NSNotFound) {
        [hosts addObject:lanIP];
    }

    [self announceStatus:[NSString stringWithFormat:@"Sending %@ to phone...", name]];
    [self uploadTransferBody:body name:name hosts:hosts hostIndex:0 port:port token:token];
}

- (void)uploadTransferBody:(NSData *)body
                      name:(NSString *)name
                     hosts:(NSArray<NSString *> *)hosts
                 hostIndex:(NSUInteger)hostIndex
                      port:(NSString *)port
                     token:(NSString *)token {
    if (hostIndex >= hosts.count) {
        [self showAlert:@"Send to phone failed" message:@"Could not connect to the local MacSide server."];
        [self announceStatus:@"Send to phone failed"];
        return;
    }

    NSString *host = hosts[hostIndex];
    NSString *urlString = [NSString stringWithFormat:@"http://%@:%@/transfer", host, port];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"1" forHTTPHeaderField:@"X-MacSide-CLI"];
    request.HTTPBody = body;
    request.timeoutInterval = 30;

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *respData, NSURLResponse *response, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) {
                    return;
                }
                if (error) {
                    BOOL canRetry = hostIndex + 1 < hosts.count;
                    if (canRetry) {
                        [strongSelf uploadTransferBody:body name:name hosts:hosts hostIndex:hostIndex + 1 port:port token:token];
                        return;
                    }
                    [strongSelf showAlert:@"Send to phone failed" message:error.localizedDescription ?: @"Network error."];
                    [strongSelf announceStatus:@"Send to phone failed"];
                    return;
                }
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
                NSDictionary *json = nil;
                if (respData.length) {
                    json = [NSJSONSerialization JSONObjectWithData:respData options:0 error:nil];
                }
                if (http.statusCode >= 200 && http.statusCode < 300 && [json[@"ok"] boolValue]) {
                    NSString *msg = [NSString stringWithFormat:@"%@ is ready for your phone to download.", name];
                    [strongSelf announceStatus:[NSString stringWithFormat:@"Sent to phone: %@", name]];
                    [strongSelf showInAppNoticeTitle:@"Ready for phone" message:msg];
                    return;
                }
                NSString *serverMsg = [json isKindOfClass:[NSDictionary class]] ? json[@"message"] ?: json[@"error"] : nil;
                if (![serverMsg isKindOfClass:[NSString class]] || !serverMsg.length) {
                    serverMsg = [NSString stringWithFormat:@"Server returned HTTP %ld.", (long)http.statusCode];
                }
                if ([serverMsg containsString:@"10 MB"] || http.statusCode == 413) {
                    serverMsg = [serverMsg stringByAppendingString:@" For larger files, use AirDrop or LocalSend."];
                }
                [strongSelf showAlert:@"Send to phone failed" message:serverMsg];
                [strongSelf announceStatus:@"Send to phone failed"];
            });
        }];
    [task resume];
}

#pragma mark - Server control

- (void)keepAwakeForMinutes:(NSInteger)minutes {
    [self stopKeepAwake];
    NSInteger seconds = minutes * 60;
    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/usr/bin/caffeinate"];
    [task setArguments:@[@"-i", @"-d", @"-t", [NSString stringWithFormat:@"%ld", (long)seconds]]];
    @try {
        [task launch];
    } @catch (NSException *exception) {
        [self.keepAwakeStatus setStringValue:@"Could not start keep-awake."];
        return;
    }
    self.keepAwakeTask = task;
    [self.keepAwakeStatus setStringValue:[NSString stringWithFormat:@"Keeping awake for %ld min.", (long)minutes]];
    // Auto-clear status when the process exits.
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        [task waitUntilExit];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            if (strongSelf.keepAwakeTask == task) {
                strongSelf.keepAwakeTask = nil;
                [strongSelf.keepAwakeStatus setStringValue:@"Not keeping awake."];
            }
        });
    });
}

- (void)keepAwake10m { [self keepAwakeForMinutes:10]; }
- (void)keepAwake20m { [self keepAwakeForMinutes:20]; }
- (void)keepAwake30m { [self keepAwakeForMinutes:30]; }
- (void)keepAwake1h  { [self keepAwakeForMinutes:60]; }
- (void)keepAwake2h  { [self keepAwakeForMinutes:120]; }

- (void)stopKeepAwake {
    if (self.keepAwakeTask && self.keepAwakeTask.isRunning) {
        [self.keepAwakeTask terminate];
    }
    self.keepAwakeTask = nil;
    if (self.keepAwakeStatus) {
        [self.keepAwakeStatus setStringValue:@"Not keeping awake."];
    }
}

- (void)freePort:(NSString *)port {
    if (!port.length) {
        return;
    }
    // Find PIDs listening on the port (quietly, no log spam).
    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/usr/sbin/lsof"];
    [task setArguments:@[@"-ti", [NSString stringWithFormat:@"tcp:%@", port]]];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];
    @try {
        [task launch];
        [task waitUntilExit];
    } @catch (NSException *exception) {
        return;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    NSMutableArray *pids = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *pid = [self trim:line];
        if (pid.length && [pid integerValue] > 0 && [pid integerValue] != getpid()) {
            [pids addObject:pid];
        }
    }
    if (!pids.count) {
        return;
    }
    // Terminate them, then force-kill anything still alive.
    for (NSString *pid in pids) {
        NSTask *killTask = [[NSTask alloc] init];
        [killTask setLaunchPath:@"/bin/kill"];
        [killTask setArguments:@[pid]];
        @try { [killTask launch]; [killTask waitUntilExit]; } @catch (NSException *e) {}
    }
    [NSThread sleepForTimeInterval:0.4];
    NSTask *check = [[NSTask alloc] init];
    [check setLaunchPath:@"/usr/sbin/lsof"];
    [check setArguments:@[@"-ti", [NSString stringWithFormat:@"tcp:%@", port]]];
    NSPipe *checkPipe = [NSPipe pipe];
    [check setStandardOutput:checkPipe];
    [check setStandardError:checkPipe];
    @try {
        [check launch];
        [check waitUntilExit];
    } @catch (NSException *e) {
        return;
    }
    NSData *checkData = [[checkPipe fileHandleForReading] readDataToEndOfFile];
    NSString *checkOutput = [[NSString alloc] initWithData:checkData encoding:NSUTF8StringEncoding] ?: @"";
    for (NSString *line in [checkOutput componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *pid = [self trim:line];
        if (pid.length && [pid integerValue] > 0 && [pid integerValue] != getpid()) {
            NSTask *force = [[NSTask alloc] init];
            [force setLaunchPath:@"/bin/kill"];
            [force setArguments:@[@"-9", pid]];
            @try { [force launch]; [force waitUntilExit]; } @catch (NSException *e) {}
        }
    }
    [NSThread sleepForTimeInterval:0.2];
}

- (void)startServer {
    if (self.serverTask) {
        return;
    }
    NSString *port = [self currentPortValue];
    if (![self validPort:port]) {
        [self showAlert:@"Invalid port" message:@"Use a port number from 1 to 65535."];
        return;
    }
    // If something else is already bound to this port (e.g. a crashed previous
    // instance), free it before starting so the user does not get repeated
    // "port in use" popups.
    [self freePort:port];
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        [self showAlert:@"Missing bundled files" message:@"The MacSide runtime is missing from this app bundle."];
        return;
    }
    [self token];
    self.cryptoInfo = nil;

    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/bin/zsh"];
    [task setArguments:@[script, @"--port", port]];
    [task setEnvironment:[self appEnvironment]];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];

    __weak typeof(self) weakSelf = self;
    __block NSMutableString *taskOutput = [NSMutableString string];
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = [handle availableData];
        if (!data.length) {
            return;
        }
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        @synchronized(taskOutput) {
            [taskOutput appendString:text];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf appendServerLog:text];
        });
    };
    [task setTerminationHandler:^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            // A replacement server can already be running after a token rotation.
            // Ignore the stale notification so it does not clear the new task.
            if (strongSelf.serverTask && strongSelf.serverTask != finished) {
                return;
            }
            strongSelf.serverPipe.fileHandleForReading.readabilityHandler = nil;
            strongSelf.serverPipe = nil;
            strongSelf.serverTask = nil;
            strongSelf.serverStarting = NO;
            [strongSelf appendServerLog:@"\nMacSide server stopped.\n"];
            [strongSelf updateButtons];
            [strongSelf refreshConnectionInfo];

            NSString *output = nil;
            @synchronized(taskOutput) {
                output = [taskOutput copy];
            }
            BOOL portInUse = [output rangeOfString:@"already in use" options:NSCaseInsensitiveSearch].location != NSNotFound;
            if (portInUse) {
                NSString *message = [NSString stringWithFormat:
                    @"Port %@ is already in use. Stop the other server or use a different port.", port];
                [strongSelf appendServerLog:[@"\n" stringByAppendingString:message]];
                [strongSelf updateServerStatus:message];
                [strongSelf showAlert:@"Port in use" message:message];
            }
        });
    }];

    @try {
        [task launch];
    } @catch (NSException *exception) {
        [self showAlert:@"Could not start MacSide" message:[exception reason] ?: @"Unknown error."];
        return;
    }
    self.serverTask = task;
    self.serverPipe = pipe;
    self.serverStarting = YES;
    [self appendServerLog:@"Starting MacSide server...\n"];
    [self updateServerStatus:@"Waiting for the server to answer /health..."];
    [self updateButtons];
    [self probeServerHealthForTask:task port:port attempt:0];
}

// Do not claim "Running" just because the process launched. Only a successful
// /health probe flips the state; until then both Start and Stop stay disabled.
- (void)probeServerHealthForTask:(NSTask *)expected port:(NSString *)port attempt:(NSInteger)attempt {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // The server binds to the Mac's LAN IP, not loopback, so probe that
        // address. Probing 127.0.0.1 always failed and produced a spurious
        // "did not answer /health in time" popup.
        NSString *host = [self lanIP];
        if (!host.length || [host isEqualToString:@"No LAN IP found."]) {
            host = @"127.0.0.1";
        }
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@:%@/health", host, port]];
        NSURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:1.5];
        __block NSInteger code = 0;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        NSURLSessionDataTask *probe = [[NSURLSession sharedSession] dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)data;
            (void)error;
            code = [(NSHTTPURLResponse *)response statusCode];
            dispatch_semaphore_signal(done);
        }];
        [probe resume];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)));
        if (code != 200) {
            [probe cancel];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.serverTask != expected || !strongSelf.serverStarting) {
                return;
            }
            if (code == 200) {
                strongSelf.serverStarting = NO;
                [strongSelf updateServerStatus:[NSString stringWithFormat:@"Ready on port %@.", port]];
                [strongSelf updateButtons];
                [strongSelf refreshConnectionInfo];
                [strongSelf reloadDevices];
                [strongSelf announceStatus:@"MacSide server running"];
                return;
            }
            if (attempt < 8 && expected.isRunning) {
                __weak typeof(strongSelf) retrySelf = strongSelf;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [retrySelf probeServerHealthForTask:expected port:port attempt:attempt + 1];
                });
                return;
            }
            strongSelf.serverStarting = NO;
            [strongSelf updateServerStatus:@"Server did not become ready. Check the output below."];
            [strongSelf updateButtons];
            [strongSelf showAlert:@"Server did not start" message:[NSString stringWithFormat:
                @"MacSide did not answer /health on port %@ in time. Check the server output.", port]];
        });
    });
}

- (void)stopServer {
    if (!self.serverTask) {
        return;
    }
    // A manual stop wins over auto-start until the Wi-Fi network changes.
    self.manualStopSSID = self.currentSSID;
    self.serverPipe.fileHandleForReading.readabilityHandler = nil;
    NSTask *task = self.serverTask;
    self.serverTask = nil;
    self.serverPipe = nil;
    self.serverStarting = NO;
    self.cryptoInfo = nil;
    if (task.isRunning) {
        [task terminate];
    }
    [self updateServerStatus:@"Server stopped."];
    [self updateButtons];
    [self refreshConnectionInfo];
}

- (void)updateButtons {
    BOOL present = self.serverTask != nil;
    BOOL ready = present && !self.serverStarting;
    self.startButton.enabled = !present;
    self.stopButton.enabled = ready;
    self.popoverStartButton.enabled = !present;
    self.popoverStopButton.enabled = ready;
    [self updateStatusItemBadge];
}

#pragma mark - Devices





























#pragma mark - Updates and helpers






















#pragma mark - UI helpers



























- (void)updateServerStatus:(NSString *)string {
    NSString *state = self.serverStarting ? @"Starting…" : (self.serverTask ? @"Running" : @"Stopped");
    self.serverStatus.stringValue = state;
    self.serverStatusDetail.stringValue = string ?: @"";
    self.headerStatus.stringValue = state;
    self.popoverStatus.stringValue = state;
    self.popoverStatus.toolTip = string ?: @"";
    // NB: an @[...] literal containing a nil element throws. Before the
    // window is built serverStatus/headerStatus are nil, and this method is
    // called from applicationDidFinishLaunching before openControlCenter —
    // the exception aborted launch setup and the window never opened.
    NSMutableArray<NSTextField *> *statusFields = [NSMutableArray array];
    if (self.serverStatus) {
        [statusFields addObject:self.serverStatus];
    }
    if (self.headerStatus) {
        [statusFields addObject:self.headerStatus];
    }
    if (self.popoverStatus) {
        [statusFields addObject:self.popoverStatus];
    }
    for (NSTextField *field in statusFields) {
        [field setAccessibilityLabel:@"Server status"];
        [field setAccessibilityValue:state];
    }
    [self.serverStatusDetail setAccessibilityLabel:@"Server details"];
    [self updateStatusItemBadge];
}






#pragma mark - Guide




- (void)copyString:(NSString *)value {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:value ?: @"" forType:NSPasteboardTypeString];
    [self announceStatus:@"Copied"];
}

- (void)copySetupURL {
    NSString *url = self.lastConnectionURL;
    if (!url.length && self.setupURLField) {
        url = self.setupURLField.stringValue;
    }
    if (!url.length) {
        [self refreshConnectionInfo];
        url = self.lastConnectionURL ?: (self.setupURLField ? self.setupURLField.stringValue : nil);
    }
    if (!url.length) {
        [self showAlert:@"Copy setup link" message:@"No setup URL is available yet. Start the server and try again."];
        return;
    }
    if (![self confirm:@"Copy setup link?"
               message:@"This link contains the master token. Anyone who gets it can control this Mac. Copy it only to a trusted place."
                    ok:@"Copy link"]) {
        return;
    }
    [self copyString:url];
}

- (void)copyToken {
    NSString *token = [self token];
    if (!token.length) {
        [self showAlert:@"Copy token" message:@"No token is available yet. Start setup and try again."];
        return;
    }
    if (![self confirm:@"Copy master token?"
               message:@"The master token grants full control of this Mac. Copy it only to a trusted place."
                    ok:@"Copy token"]) {
        return;
    }
    [self copyString:token];
}

- (void)copyQRImage {
    NSData *imageData = self.qrView.image ? [self.qrView.image TIFFRepresentation] : nil;
    if (!imageData) {
        return;
    }
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setData:imageData forType:NSPasteboardTypeTIFF];
    [self announceStatus:@"QR image copied"];
}

- (void)toggleToken {
    self.tokenVisible = !self.tokenVisible;
    [self updateTokenDisplay];
    [self updateSetupURLFields];
    [self announceStatus:self.tokenVisible ? @"Token revealed" : @"Token hidden"];
}

- (void)openPanel {
    NSURL *url = [NSURL URLWithString:self.setupURLField.stringValue];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

#pragma mark - Themes

- (NSColor *)colorWithHex:(NSString *)hex {
    NSString *clean = [[hex stringByReplacingOccurrencesOfString:@"#" withString:@""] uppercaseString];
    if (clean.length != 6) {
        return [NSColor controlBackgroundColor];
    }
    unsigned value = 0;
    [[NSScanner scannerWithString:clean] scanHexInt:&value];
    return [NSColor colorWithCalibratedRed:((value >> 16) & 0xFF) / 255.0
                                     green:((value >> 8) & 0xFF) / 255.0
                                      blue:(value & 0xFF) / 255.0
                                     alpha:1.0];
}

- (NSColor *)themeColor:(NSString *)key palette:(NSDictionary *)palette {
    NSString *hex = palette[key];
    return hex ? [self colorWithHex:hex] : [NSColor controlBackgroundColor];
}

- (CGColorRef)themeCGColor:(NSString *)key palette:(NSDictionary *)palette {
    NSColor *color = [[self themeColor:key palette:palette] colorUsingColorSpace:[NSColorSpace deviceRGBColorSpace]];
    return color ? color.CGColor : [NSColor controlBackgroundColor].CGColor;
}

- (NSString *)savedMacTheme {
    NSString *name = [[NSUserDefaults standardUserDefaults] stringForKey:MacSideMacThemeDefaultsKey];
    return [MacSideThemeOrderList() containsObject:name] ? name : @"standard";
}

- (NSString *)phoneThemeFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"ui.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSDictionary *json = data
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]
        : nil;
    NSString *name = [json isKindOfClass:[NSDictionary class]] ? json[@"phone_theme"] : nil;
    if (![MacSideThemeOrderList() containsObject:name]) {
        name = [[NSUserDefaults standardUserDefaults] stringForKey:MacSidePhoneThemeDefaultsKey];
    }
    return [MacSideThemeOrderList() containsObject:name] ? name : @"standard";
}

- (void)savePhoneTheme:(NSString *)name {
    if (![MacSideThemeOrderList() containsObject:name]) {
        return;
    }
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"ui.json"];
    NSDictionary *json = @{@"phone_theme": name};
    NSData *data = [NSJSONSerialization dataWithJSONObject:json
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:nil];
    [data writeToFile:path atomically:YES];
    [self chmodPath:path mode:0600];
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:MacSidePhoneThemeDefaultsKey];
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

- (void)applyThemeToView:(NSView *)view palette:(NSDictionary *)palette {
    NSColor *control = [self themeColor:@"control" palette:palette];
    NSColor *text = [self themeColor:@"text" palette:palette];
    NSColor *line = [self themeColor:@"line" palette:palette];
    BOOL dark = [palette[@"dark"] boolValue];
    // Surface recipe, applied consistently so nothing melts into its
    // surroundings in any theme: raised cards and buttons use the control
    // fill with a line border; sunken panels (log boxes, editable fields,
    // the device table) use the darker of bg/control with the same line
    // border. Button titles are white on dark themes and the palette text
    // color on light (white on the light control color would be invisible).
    NSColor *buttonTitleColor = dark ? [NSColor whiteColor] : text;
    NSColor *buttonTintColor = dark ? [NSColor whiteColor] : [self themeColor:@"accent" palette:palette];
    NSColor *sunken = dark ? [self themeColor:@"bg" palette:palette] : control;
    NSString *sunkenKey = dark ? @"bg" : @"control";

    for (NSView *child in view.subviews) {
        if ([child.identifier isEqualToString:MacSideCardIdentifier]) {
            child.wantsLayer = YES;
            child.layer.backgroundColor = [self themeCGColor:@"control" palette:palette];
            child.layer.borderColor = [self themeCGColor:@"line" palette:palette];
            child.layer.borderWidth = 1;
            child.layer.cornerRadius = 10;
        } else if ([child isKindOfClass:[NSButton class]]) {
            NSButton *button = (NSButton *)child;
            button.bezelColor = control;
            button.contentTintColor = buttonTintColor;
            if ([button isKindOfClass:[MacSideButton class]]) {
                [(MacSideButton *)button setMacSideTitleColor:buttonTitleColor];
                [(MacSideButton *)button setMacSideDisabledTitleColor:[self themeColor:@"muted" palette:palette]];
            }
        } else if ([child isKindOfClass:[NSTextField class]]) {
            NSTextField *field = (NSTextField *)child;
            field.textColor = text;
            field.drawsBackground = field.editable;
            if (field.editable) {
                // NOTE: do not layer-back editable fields for a rounded
                // border — a layer-backed NSTextField renders its text into
                // the layer and goes stale on frame changes (the port
                // digits sank/clipped after a window resize). The bezel
                // border plus the sunken fill is enough definition.
                field.backgroundColor = sunken;
            }
        } else if ([child isKindOfClass:[NSTextView class]]) {
            NSTextView *textView = (NSTextView *)child;
            textView.drawsBackground = YES;
            textView.backgroundColor = sunken;
            textView.textColor = text;
            textView.insertionPointColor = text;
            textView.textContainerInset = NSMakeSize(8, 8);
        } else if ([child isKindOfClass:[NSScrollView class]]) {
            // Every nested scroll view in a tab is a log/panel box: sunken
            // bg fill, line border, rounded corners. (The outer tab scroll
            // view is the walk's root, never a child, so it is not restyled.)
            NSScrollView *scroll = (NSScrollView *)child;
            scroll.drawsBackground = YES;
            scroll.backgroundColor = sunken;
            scroll.wantsLayer = YES;
            scroll.layer.backgroundColor = [self themeCGColor:sunkenKey palette:palette];
            scroll.layer.borderColor = [self themeCGColor:@"line" palette:palette];
            scroll.layer.borderWidth = 1;
            scroll.layer.cornerRadius = 8;
            scroll.layer.masksToBounds = YES;
        } else if ([child isKindOfClass:[NSTableView class]]) {
            NSTableView *table = (NSTableView *)child;
            table.backgroundColor = sunken;
            table.gridColor = line;
            // Cell text colors are set per-cell in willDisplayCell:; force a
            // redraw so the new palette applies to already-visible rows.
            [table reloadData];
        }
        [self applyThemeToView:child palette:palette];
    }
}

- (void)applyMacTheme {
    NSString *name = [self savedMacTheme];
    NSDictionary *palette = MacSideThemesDictionary()[name] ?: MacSideThemesDictionary()[@"standard"];
    BOOL dark = [palette[@"dark"] boolValue];
    // The light palette forces Aqua: following a dark system appearance made
    // every system-colored surface (tab strip, table text, guide text,
    // placeholders) render dark-mode colors on the light surfaces.
    NSAppearance *appearance = dark
        ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
        : [NSAppearance appearanceNamed:NSAppearanceNameAqua];
    NSString *appearanceName = appearance.name;

    // Reassigning an identical appearance makes AppKit redraw the whole view
    // tree, so only change it when it really differs.
    if (![self.window.appearance.name isEqualToString:appearanceName]) {
        self.window.appearance = appearance;
        self.popoverRootView.appearance = appearance;
    }
    self.window.backgroundColor = [self themeColor:@"bg" palette:palette];

    NSView *content = self.window.contentView;
    content.wantsLayer = YES;
    content.layer.backgroundColor = [self themeCGColor:@"bg" palette:palette];
    self.tabs.wantsLayer = YES;
    self.tabs.layer.backgroundColor = [self themeCGColor:@"bg" palette:palette];

    for (NSTabViewItem *item in self.tabs.tabViewItems) {
        NSView *root = item.view;
        root.wantsLayer = YES;
        root.layer.backgroundColor = [self themeCGColor:@"surface" palette:palette];
        // A line-colored edge defines the tab page against the window halo
        // (bg) in themes where bg and surface are close (oled/contrast).
        root.layer.borderColor = [self themeCGColor:@"line" palette:palette];
        root.layer.borderWidth = 1;
        [self applyThemeToView:root palette:palette];
    }
    if (self.guideView) {
        self.guideView.wantsLayer = YES;
        self.guideView.layer.backgroundColor = [self themeCGColor:@"surface" palette:palette];
        [self applyThemeToView:self.guideView palette:palette];
    }
    [self applyNoticeTheme:palette];
    // Theme application sets a flat text color; restore the guide's heading styles.
    if (self.guideTextView) {
        [self.guideTextView.textStorage setAttributedString:[self guideAttributedString]];
    }
    if (self.topBar) {
        [self applyThemeToView:self.topBar palette:palette];
    }
    if (self.bottomBar) {
        [self applyThemeToView:self.bottomBar palette:palette];
    }
    if (self.popoverRootView) {
        // The popover is not inside self.window, so it needs its own palette
        // background. Its appearance is set above only when it changes.
        self.popoverRootView.wantsLayer = YES;
        self.popoverRootView.layer.backgroundColor = [self themeCGColor:@"bg" palette:palette];
        [self applyThemeToView:self.popoverRootView palette:palette];
        NSColor *muted = [self themeColor:@"muted" palette:palette];
        self.popoverStatus.textColor = muted;
        self.popoverSafeWiFiStatus.textColor = muted;
        if (self.popoverWiFiBox) {
            // The walk does not style plain stack views; give the popover's
            // Wi-Fi panel the same card treatment (surface fill is too close
            // to the popover bg in oled/contrast to read as a panel without
            // the line border and corners).
            self.popoverWiFiBox.wantsLayer = YES;
            self.popoverWiFiBox.layer.backgroundColor = [self themeCGColor:@"surface" palette:palette];
            self.popoverWiFiBox.layer.borderColor = [self themeCGColor:@"line" palette:palette];
            self.popoverWiFiBox.layer.borderWidth = 1;
            self.popoverWiFiBox.layer.cornerRadius = 8;
        }
    }
    self.headerStatus.textColor = [self themeColor:@"muted" palette:palette];
    self.deviceStatus.textColor = [self themeColor:@"muted" palette:palette];
    // The walk reset every label to the palette text color; restore the
    // Updates status line's semantic color (accent when available, red on
    // error) so it survives theme switches.
    [self applyUpdateStatusColor];
    [self refreshThemeButtons];
    [self updateThemeStatus];
}

// A small "window preview" so each card shows the whole palette, not just one
// color. The selected card gets an accent frame and a check badge.
- (NSImage *)swatchImageForTheme:(NSString *)name selected:(BOOL)selected {
    NSString *cacheKey = [NSString stringWithFormat:@"%@|%@", name, selected ? @"on" : @"off"];
    NSImage *cached = MacSideSwatchCacheDictionary()[cacheKey];
    if (cached) {
        return cached;
    }
    NSDictionary *palette = MacSideThemesDictionary()[name] ?: MacSideThemesDictionary()[@"standard"];
    NSColor *background = [self themeColor:@"bg" palette:palette];
    NSColor *surface = [self themeColor:@"surface" palette:palette];
    NSColor *control = [self themeColor:@"control" palette:palette];
    NSColor *accent = [self themeColor:@"accent" palette:palette];
    NSColor *text = [self themeColor:@"text" palette:palette];
    NSColor *muted = [self themeColor:@"muted" palette:palette];
    NSColor *line = [self themeColor:@"line" palette:palette];
    NSSize size = NSMakeSize(64, 32);
    NSImage *image = [NSImage imageWithSize:size flipped:YES drawingHandler:^BOOL(NSRect rect) {
        NSBezierPath *outer = [NSBezierPath bezierPathWithRoundedRect:rect xRadius:5 yRadius:5];
        [background setFill];
        [outer fill];

        [NSGraphicsContext saveGraphicsState];
        [outer addClip];
        CGFloat header = rect.size.height * 0.28;
        [control setFill];
        NSRectFill(NSMakeRect(rect.origin.x, rect.origin.y, rect.size.width, header));
        [accent setFill];
        NSRectFill(NSMakeRect(rect.origin.x + 5, rect.origin.y + 4, 12, 3));
        [surface setFill];
        NSRectFill(NSMakeRect(rect.origin.x + 6, rect.origin.y + header + 4,
                              rect.size.width - 12, 9));
        [text setFill];
        NSRectFill(NSMakeRect(rect.origin.x + 9, rect.origin.y + header + 6,
                              (rect.size.width - 18) * 0.62, 2));
        [muted setFill];
        NSRectFill(NSMakeRect(rect.origin.x + 9, rect.origin.y + header + 10,
                              (rect.size.width - 18) * 0.45, 2));
        [NSGraphicsContext restoreGraphicsState];

        [line setStroke];
        outer.lineWidth = 1;
        [outer stroke];

        if (selected) {
            [accent setStroke];
            outer.lineWidth = 2;
            [outer stroke];
            NSRect badge = NSMakeRect(NSMaxX(rect) - 15, NSMinY(rect) + 3, 11, 11);
            [accent setFill];
            [[NSBezierPath bezierPathWithOvalInRect:badge] fill];
            NSBezierPath *check = [NSBezierPath bezierPath];
            [check moveToPoint:NSMakePoint(NSMinX(badge) + 3, NSMidY(badge))];
            [check lineToPoint:NSMakePoint(NSMinX(badge) + 5, NSMaxY(badge) - 3)];
            [check lineToPoint:NSMakePoint(NSMaxX(badge) - 3, NSMinY(badge) + 3)];
            [background setStroke];
            check.lineWidth = 2;
            check.lineCapStyle = NSLineCapStyleRound;
            [check stroke];
        }
        return YES;
    }];
    MacSideSwatchCacheDictionary()[cacheKey] = image;
    return image;
}

- (NSButton *)themeButtonForTheme:(NSString *)name action:(SEL)action {
    NSButton *button = [[MacSideButton alloc] init];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bezelStyle = NSBezelStyleRounded;
    button.target = self;
    button.action = action;
    button.font = [self fontForSize:11 bold:NO];
    button.tag = (NSInteger)[MacSideThemeOrderList() indexOfObject:name];
    NSString *label = MacSideThemesDictionary()[name][@"label"] ?: name;
    button.title = label;
    button.toolTip = [NSString stringWithFormat:@"%@ — preview the colors on this card", label];
    // Momentary buttons always send their action on every click. Selection is
    // shown by the preview frame and check badge, not by button state.
    [button setButtonType:NSButtonTypeMomentaryPushIn];
    button.image = [self swatchImageForTheme:name selected:NO];
    button.imagePosition = NSImageAbove;
    button.imageScaling = NSImageScaleProportionallyUpOrDown;
    button.bordered = NO;
    button.focusRingType = NSFocusRingTypeDefault;
    button.accessibilityLabel = [NSString stringWithFormat:@"%@ theme", label];
    button.accessibilityValue = @"Not selected";
    // Compact cards fit a 3-column grid without scrolling.
    [button.widthAnchor constraintGreaterThanOrEqualToConstant:72].active = YES;
    [button.heightAnchor constraintEqualToConstant:48].active = YES;
    return button;
}

// Theme cards use a 3-column grid; the tab itself is scrollable.
- (NSGridView *)themeGridForButtons:(NSArray<NSButton *> *)buttons {
    NSMutableArray *rows = [NSMutableArray array];
    NSMutableArray *row = [NSMutableArray array];
    for (NSButton *button in buttons) {
        [row addObject:button];
        if (row.count == 3) {
            [rows addObject:[row copy]];
            [row removeAllObjects];
        }
    }
    if (row.count) {
        while (row.count < 3) {
            [row addObject:[[NSView alloc] init]];
        }
        [rows addObject:[row copy]];
    }

    NSGridView *grid = [NSGridView gridViewWithViews:rows];
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    grid.columnSpacing = 6;
    grid.rowSpacing = 6;
    grid.xPlacement = NSGridCellPlacementFill;
    grid.yPlacement = NSGridCellPlacementFill;
    return grid;
}

- (void)chooseMacTheme:(NSButton *)sender {
    NSString *name = (sender.tag >= 0 && sender.tag < (NSInteger)MacSideThemeOrderList().count)
        ? MacSideThemeOrderList()[(NSUInteger)sender.tag] : @"standard";
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:MacSideMacThemeDefaultsKey];
    [self applyMacTheme];
}

- (void)choosePhoneTheme:(NSButton *)sender {
    NSString *name = (sender.tag >= 0 && sender.tag < (NSInteger)MacSideThemeOrderList().count)
        ? MacSideThemeOrderList()[(NSUInteger)sender.tag] : @"standard";
    [self savePhoneTheme:name];
    [self refreshThemeButtons];
    [self updateThemeStatus];
}

- (void)refreshThemeButtons {
    NSString *mac = [self savedMacTheme];
    NSString *phone = [self phoneThemeFromFile];
    for (NSButton *button in self.macThemeButtons) {
        NSString *name = MacSideThemeOrderList()[button.tag];
        BOOL selected = [name isEqualToString:mac];
        button.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        button.accessibilityValue = selected ? @"Selected" : @"Not selected";
        button.image = [self swatchImageForTheme:name selected:selected];
    }
    for (NSButton *button in self.phoneThemeButtons) {
        NSString *name = MacSideThemeOrderList()[button.tag];
        BOOL selected = [name isEqualToString:phone];
        button.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        button.accessibilityValue = selected ? @"Selected" : @"Not selected";
        button.image = [self swatchImageForTheme:name selected:selected];
    }
}

- (void)updateThemeStatus {
    if (!self.themeStatus) {
        return;
    }
    NSString *mac = MacSideThemesDictionary()[[self savedMacTheme]][@"label"] ?: @"Standard";
    NSString *phone = MacSideThemesDictionary()[[self phoneThemeFromFile]][@"label"] ?: @"Standard";
    self.themeStatus.stringValue = [NSString stringWithFormat:
        @"Mac: %@ · New phones: %@. Phones that already picked a color keep theirs.", mac, phone];
}

#pragma mark - Window construction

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

- (NSView *)serverTabView {
    NSView *view = [[NSView alloc] init];

    self.serverStatus = [self label:@"Stopped" size:14 bold:YES];
    self.serverStatusDetail = [self label:@"Preparing token..." size:12 bold:NO];
    self.serverStatusDetail.textColor = [NSColor secondaryLabelColor];
    NSTextField *urlLabel = [self label:@"Setup URL" size:12 bold:YES];
    self.setupURLField = [self field:@""];
    NSButton *copyURL = [self button:@"Copy URL" action:@selector(copySetupURL)];
    NSButton *open = [self button:@"Open" action:@selector(openPanel)];
    NSStackView *urlRow = [NSStackView stackViewWithViews:@[urlLabel, self.setupURLField, copyURL, open]];
    urlRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    urlRow.alignment = NSLayoutAttributeCenterY;
    urlRow.spacing = 8;
    [self markWrappableRow:urlRow];
    [urlLabel.widthAnchor constraintEqualToConstant:72].active = YES;

    NSTextField *tokenLabel = [self label:@"Master token" size:12 bold:YES];
    self.tokenField = [self field:@""];
    self.revealButton = [self button:@"Reveal" action:@selector(toggleToken)];
    NSButton *copyToken = [self button:@"Copy token" action:@selector(copyToken)];
    NSStackView *tokenRow = [NSStackView stackViewWithViews:@[tokenLabel, self.tokenField, self.revealButton, copyToken]];
    tokenRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    tokenRow.alignment = NSLayoutAttributeCenterY;
    tokenRow.spacing = 8;
    [self markWrappableRow:tokenRow];
    [tokenLabel.widthAnchor constraintEqualToConstant:72].active = YES;

    NSButton *rotate = [self redButton:@"Change QR & master token" action:@selector(requestTokenRotation)];
    NSStackView *rotateRow = [NSStackView stackViewWithViews:@[rotate]];
    rotateRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    rotateRow.alignment = NSLayoutAttributeLeading;

    self.qrView = [[NSImageView alloc] init];
    self.qrView.translatesAutoresizingMaskIntoConstraints = NO;
    self.qrView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self.qrView.widthAnchor constraintEqualToConstant:160].active = YES;
    [self.qrView.heightAnchor constraintEqualToConstant:160].active = YES;
    [self.qrView setAccessibilityLabel:@"Pairing QR code"];
    [self.qrView setAccessibilityHelp:@"Scan this with the phone camera to pair."];

    NSTextField *qrNote = [self label:@"Scan with the phone camera. Keep this on a trusted Wi-Fi only." size:12 bold:NO];
    qrNote.textColor = [NSColor secondaryLabelColor];
    NSButton *copyQR = [self button:@"Copy QR image" action:@selector(copyQRImage)];
    NSButton *pingPhone = [self button:@"Ping phone" action:@selector(pingPhone:)];
    pingPhone.toolTip = @"Vibrates and rings the phone while MacSide is open in its browser.";
    NSStackView *qrButtons = [NSStackView stackViewWithViews:@[copyQR, pingPhone]];
    qrButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    qrButtons.spacing = 8;
    NSStackView *qrColumn = [NSStackView stackViewWithViews:@[self.qrView, qrNote, qrButtons]];
    qrColumn.orientation = NSUserInterfaceLayoutOrientationVertical;
    qrColumn.alignment = NSLayoutAttributeCenterX;
    qrColumn.spacing = 8;

    NSTextField *logLabel = [self label:@"Server output" size:12 bold:YES];
    NSTextField *logHint = [self label:@"Shown here when actions run from your phone. If something fails, scroll up for the error line." size:11 bold:NO];
    logHint.textColor = [NSColor secondaryLabelColor];
    self.logView = [self textView:@"" editable:NO];
    NSScrollView *logScroll = [self scrollForTextView:self.logView];
    [logScroll.heightAnchor constraintGreaterThanOrEqualToConstant:110].active = YES;
    self.logFollowButton = [self button:@"Following tail" action:@selector(toggleLogFollow:)];
    NSButton *clearLog = [self button:@"Clear" action:@selector(clearServerLog)];
    NSButton *copyLog = [self button:@"Copy" action:@selector(copyServerLog)];
    NSStackView *logButtons = [NSStackView stackViewWithViews:@[self.logFollowButton, clearLog, copyLog]];
    logButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    logButtons.spacing = 8;
    [self markWrappableRow:logButtons];

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        self.serverStatus, self.serverStatusDetail, urlRow, tokenRow, rotateRow,
        qrColumn, logLabel, logHint, logButtons, logScroll
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 8;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-12]
    ]];
    return [self scrollableTabView:view];
}






- (NSView *)themesTabView {
    NSView *view = [[NSView alloc] init];

    NSTextField *intro = [self label:@"Pick a theme card for this Mac app and for phones that have not chosen yet." size:12 bold:NO];

    NSTextField *macTitle = [self label:@"Mac window colors" size:13 bold:YES];
    NSTextField *macNote = [self label:@"Highlighted card is active (this app only)." size:11 bold:NO];
    macNote.textColor = [NSColor secondaryLabelColor];
    NSMutableArray *macButtons = [NSMutableArray array];
    for (NSString *name in MacSideThemeOrderList()) {
        [macButtons addObject:[self themeButtonForTheme:name action:@selector(chooseMacTheme:)]];
    }
    self.macThemeButtons = macButtons;
    NSGridView *macGrid = [self themeGridForButtons:macButtons];

    NSTextField *phoneTitle = [self label:@"Phone color for new phones" size:13 bold:YES];
    NSTextField *phoneNote = [self label:@"Default for phones with no saved color." size:11 bold:NO];
    phoneNote.textColor = [NSColor secondaryLabelColor];
    NSMutableArray *phoneButtons = [NSMutableArray array];
    for (NSString *name in MacSideThemeOrderList()) {
        [phoneButtons addObject:[self themeButtonForTheme:name action:@selector(choosePhoneTheme:)]];
    }
    self.phoneThemeButtons = phoneButtons;
    NSGridView *phoneGrid = [self themeGridForButtons:phoneButtons];

    self.themeStatus = [self label:@"" size:11 bold:NO];
    self.themeStatus.textColor = [NSColor secondaryLabelColor];

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        intro, macTitle, macNote, macGrid, phoneTitle, phoneNote, phoneGrid, self.themeStatus
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 6;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-12],
        [macGrid.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor],
        [phoneGrid.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor]
    ]];
    return [self scrollableTabView:view];
}



- (void)dealloc {
    [[NSDistributedNotificationCenter defaultCenter] removeObserver:self];
    if (self.eventMonitor) {
        [NSEvent removeMonitor:self.eventMonitor];
    }
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *app = [NSApplication sharedApplication];

        // Spotlight can ask for another `open -n` while MacSide is already a
        // menu bar agent. Do not create a second status item; just activate the
        // existing instance and leave this short-lived duplicate.
        NSString *bundleIdentifier = [[NSBundle mainBundle] bundleIdentifier] ?: @"local.macside.app";
        NSRunningApplication *current = [NSRunningApplication currentApplication];
        NSArray<NSRunningApplication *> *running = [NSRunningApplication runningApplicationsWithBundleIdentifier:bundleIdentifier];
        for (NSRunningApplication *other in running) {
            if (other.processIdentifier == current.processIdentifier || other.isTerminated) {
                continue;
            }
            if (![other.bundleIdentifier isEqualToString:bundleIdentifier]) {
                continue;
            }
            [other activateWithOptions:NSApplicationActivateIgnoringOtherApps];
            // The running instance owns the status item; ask it (not this
            // short-lived duplicate) to open the control center.
            [[NSDistributedNotificationCenter defaultCenter]
                postNotificationName:@"MacSideOpenControlCenter" object:nil];
            return 0;
        }

        MacSideAppDelegate *delegate = [[MacSideAppDelegate alloc] init];
        app.delegate = delegate;
        // A menu bar agent: no Dock tile and no window until it is opened.
        [app setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [app run];
        return 0;
    }
}
