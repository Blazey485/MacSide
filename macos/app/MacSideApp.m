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























#pragma mark - Window construction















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
