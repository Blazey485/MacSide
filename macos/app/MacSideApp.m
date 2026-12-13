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
