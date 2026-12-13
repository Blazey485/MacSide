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














#pragma mark - Ping phone


#pragma mark - Send to phone







#pragma mark - Server control









#pragma mark - Devices





























#pragma mark - Updates and helpers






















#pragma mark - UI helpers

































#pragma mark - Guide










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
