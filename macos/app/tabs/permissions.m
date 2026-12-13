// permissions.m — Permissions tab
// Permissions tab view, permission checkmarks, permission requests,
// and the permission output log.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (Permissions)

- (void)resetPermissionPrompts {
    NSString *bundleId = [[NSBundle mainBundle] bundleIdentifier] ?: @"local.macside.app";
    if (![self confirm:@"Reset permission prompts?"
               message:@"This clears macOS Screen Recording and Accessibility consent for MacSide, then starts the permission sequence again. You will need to approve the prompts again."
                    ok:@"Reset prompts"]) {
        return;
    }
    for (NSString *service in @[@"ScreenCapture", @"Accessibility"]) {
        [self runCommand:@"/usr/bin/tccutil" arguments:@[@"reset", service, bundleId]];
    }
    [self setPermissionLog:[NSString stringWithFormat:
        @"Reset macOS prompts for %@. Starting the permission sequence again.\n", bundleId]];
    [self requestAllPermissions];
}

- (void)requestAllPermissions {
    [self setPermissionLog:@"Permission setup starts now. Approve each macOS prompt, then press Continue to move to the next one.\n"];
    self.permissionFlowSteps = @[@"screenRecording", @"accessibility", @"automation", @"location"];
    self.permissionFlowIndex = 0;
    [self showNextPermissionPrompt];
}

- (void)requestScreenRecordingPermission {
    [self beginPermissionFlowForKind:@"screenRecording"];
}

- (void)requestAccessibilityPermission {
    [self beginPermissionFlowForKind:@"accessibility"];
}

- (void)requestAutomationPermission {
    [self beginPermissionFlowForKind:@"automation"];
}

- (void)requestBluetoothPermission {
    // blueutil is required for the Bluetooth toggle. If it is missing, install
    // the bundled Homebrew addons instead of crashing or opening a dead end.
    NSString *blueutilPath = @"/opt/homebrew/bin/blueutil";
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:blueutilPath]) {
        blueutilPath = @"/usr/local/bin/blueutil";
    }
    if (![[NSFileManager defaultManager] isExecutableFileAtPath:blueutilPath]) {
        blueutilPath = [self trim:[self runCommand:@"/bin/zsh" arguments:@[@"-c", @"command -v blueutil 2>/dev/null || true"]]];
    }
    if (!blueutilPath.length || ![[NSFileManager defaultManager] isExecutableFileAtPath:blueutilPath]) {
        [self appendPermissionLog:@"blueutil not found. Installing Homebrew addons...\n"];
        self.installAddonsButton.enabled = NO;
        self.uninstallAddonsButton.enabled = NO;
        [self showInAppNoticeTitle:@"Installing addons…"
                           message:@"Homebrew is checking the bundled Brewfile."];
        NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/install-helpers.sh"];
        NSString *command = [NSString stringWithFormat:@"%@ /bin/zsh %@ 2>&1",
            [self helperCommandPrefix], [self shellQuote:script]];
        __weak typeof(self) weakSelf = self;
        [self runCommandAsync:@"/bin/zsh" arguments:@[@"-c", command]
                   completion:^(NSString *output, NSInteger status) {
                       __strong typeof(weakSelf) strongSelf = weakSelf;
                       if (!strongSelf) {
                           return;
                       }
                       strongSelf.installAddonsButton.enabled = YES;
                       strongSelf.uninstallAddonsButton.enabled = YES;
                       NSString *lines = [strongSelf lastOutputLines:output count:2];
                       NSString *detail = lines.length ? lines : (status == 0
                           ? @"The optional addons are ready." : @"Homebrew or the bundled Brewfile could not be used.");
                       [strongSelf showInAppNoticeTitle:status == 0 ? @"Addons installed" : @"Addon install failed"
                                                message:detail];
                       [strongSelf appendPermissionLog:[NSString stringWithFormat:@"%@\n", detail]];
                       [strongSelf announceStatus:status == 0 ? @"Addons installed" : @"Addon install failed"];
                       if (status == 0) {
                           // Re-check Bluetooth now that blueutil is installed.
                           [strongSelf refreshPermissionCheckmarksAsync];
                       }
                   }];
        return;
    }
    [self beginPermissionFlowForKind:@"bluetooth"];
}

- (void)openLocationSettings {
    // Trigger the system prompt so macOS registers MacSide in the Location
    // Services list (it only appears there after an app requests access).
    [self requestLocationPermission];
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices"]];
}

// Ask macOS for Location access. Without this call the app never appears in
// System Settings -> Privacy & Security -> Location Services, because macOS only
// lists apps that have actually requested authorization.
- (void)requestLocationPermission {
    static BOOL loaded = NO;
    if (!loaded) {
        dlopen("/System/Library/Frameworks/CoreLocation.framework/CoreLocation", RTLD_LAZY);
        loaded = YES;
    }
    Class managerClass = NSClassFromString(@"CLLocationManager");
    if (!managerClass) {
        return;
    }
    if (!self.locationManager) {
        self.locationManager = [[managerClass alloc] init];
    }
    id manager = self.locationManager;
    // requestWhenInUseAuthorization is the instance method that triggers the
    // system prompt and registers the app in the Location Services list.
    SEL selector = NSSelectorFromString(@"requestWhenInUseAuthorization");
    if ([manager respondsToSelector:selector]) {
        [manager performSelector:selector];
    } else {
        SEL always = NSSelectorFromString(@"requestAlwaysAuthorization");
        if ([manager respondsToSelector:always]) {
            [manager performSelector:always];
        }
    }
    // Re-check shortly in case the user grants it from the prompt.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            return;
        }
        [strongSelf refreshSafeNetworkUI];
        [strongSelf refreshWiFiState];
    });
}

- (void)beginPermissionFlowForKind:(NSString *)kind {
    self.permissionFlowSteps = @[kind];
    self.permissionFlowIndex = 0;
    [self showNextPermissionPrompt];
}

- (NSString *)permissionKindForTag:(NSInteger)tag {
    NSArray<NSString *> *kinds = @[@"screenRecording", @"accessibility", @"automation", @"bluetooth", @"location"];
    return (tag >= 0 && tag < (NSInteger)kinds.count) ? kinds[(NSUInteger)tag] : nil;
}

- (NSString *)permissionBaseTitleForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"]) return @"Screen Recording";
    if ([kind isEqualToString:@"accessibility"]) return @"Accessibility";
    if ([kind isEqualToString:@"automation"]) return @"Automation";
    if ([kind isEqualToString:@"bluetooth"]) return @"Bluetooth";
    if ([kind isEqualToString:@"location"]) return @"Location Services";
    return @"Permission";
}

- (NSString *)permissionTitleForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"]) return @"Screen Recording";
    if ([kind isEqualToString:@"accessibility"]) return @"Accessibility";
    if ([kind isEqualToString:@"automation"]) return @"Automation";
    if ([kind isEqualToString:@"bluetooth"]) return @"Bluetooth";
    if ([kind isEqualToString:@"location"]) return @"Location Services";
    return @"Permission";
}

- (NSString *)permissionMessageForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"])
        return @"Lets the Screenshot button capture your screen. macOS will show its own prompt when you press Continue.";
    if ([kind isEqualToString:@"accessibility"])
        return @"Needed for Lock, Brightness, Sleep, and keyboard shortcuts. macOS will show its own Accessibility prompt when you press Continue.";
    if ([kind isEqualToString:@"automation"])
        return @"Needed to control System Events. Approve the automation prompt, or enable MacSide in Privacy & Security > Automation.";
    if ([kind isEqualToString:@"bluetooth"])
        return @"Needed by the Bluetooth toggle helper (blueutil). No macOS prompt appears; install blueutil via Homebrew if missing.";
    if ([kind isEqualToString:@"location"])
        return @"Needed for Wi-Fi name detection on newer macOS versions. Enable MacSide in Privacy & Security > Location Services.";
    return @"Approve this permission for MacSide.";
}

- (NSString *)permissionSettingsURLForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"])
        return @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture";
    if ([kind isEqualToString:@"accessibility"])
        return @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility";
    if ([kind isEqualToString:@"automation"])
        return @"x-apple.systempreferences:com.apple.preference.security?Privacy_Automation";
    if ([kind isEqualToString:@"bluetooth"])
        return @"x-apple.systempreferences:com.apple.preference.security?Privacy_Bluetooth";
    if ([kind isEqualToString:@"location"])
        return @"x-apple.systempreferences:com.apple.preference.security?Privacy_LocationServices";
    return @"x-apple.systempreferences:com.apple.preference.security";
}

- (void)showNextPermissionPrompt {
    if (!self.permissionFlowSteps.count || self.permissionFlowIndex >= (NSInteger)self.permissionFlowSteps.count) {
        self.permissionFlowSteps = nil;
        [self appendPermissionLog:@"Permission setup finished.\n"];
        [self refreshPermissionCheckmarks];
        return;
    }

    NSString *kind = self.permissionFlowSteps[(NSUInteger)self.permissionFlowIndex];
    NSString *name = [self permissionTitleForKind:kind];
    if ([self permissionGrantedForKind:kind]) {
        [self appendPermissionLog:[NSString stringWithFormat:@"%@ already granted.\n", name]];
        [self advancePermissionFlow];
        return;
    }

    NSString *title = [NSString stringWithFormat:@"%@ (%ld of %ld)",
        name, (long)(self.permissionFlowIndex + 1), (long)self.permissionFlowSteps.count];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = [self permissionMessageForKind:kind];
    [alert addButtonWithTitle:@"Continue"];
    [alert addButtonWithTitle:@"Skip"];
    NSModalResponse response = [self runModalAlert:alert];
    if (response == NSAlertFirstButtonReturn) {
        [self appendPermissionLog:[NSString stringWithFormat:@"Requesting %@...\n", name]];
        [self triggerPermissionForKind:kind];
        [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:[self permissionSettingsURLForKind:kind]]];
        if ([kind isEqualToString:@"screenRecording"] ||
            [kind isEqualToString:@"accessibility"] ||
            [kind isEqualToString:@"automation"]) {
            [self waitForPermissionKind:kind];
            return;
        }
    } else {
        [self appendPermissionLog:[NSString stringWithFormat:@"Skipped %@.\n", name]];
    }
    [self advancePermissionFlow];
}

- (void)advancePermissionFlow {
    self.permissionFlowIndex += 1;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [weakSelf showNextPermissionPrompt];
    });
}

- (void)waitForPermissionKind:(NSString *)kind {
    [self.permissionWaitTimer invalidate];
    self.permissionWaitKind = kind;
    self.permissionWaitCount = 0;
    __weak typeof(self) weakSelf = self;
    self.permissionWaitTimer = [NSTimer scheduledTimerWithTimeInterval:1.0
                                                               repeats:YES
                                                                 block:^(NSTimer *timer) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf) {
            [timer invalidate];
            return;
        }
        [strongSelf checkPermissionWait:timer];
    }];
}

- (void)checkPermissionWait:(NSTimer *)timer {
    NSString *kind = self.permissionWaitKind ?: @"";
    self.permissionWaitCount += 1;
    if ([self permissionGrantedForKind:kind]) {
        [timer invalidate];
        self.permissionWaitTimer = nil;
        [self appendPermissionLog:[NSString stringWithFormat:@"%@ granted.\n", [self permissionTitleForKind:kind]]];
        [self refreshPermissionCheckmarks];
        [self advancePermissionFlow];
        return;
    }
    if (self.permissionWaitCount < 15) {
        return;
    }

    [timer invalidate];
    self.permissionWaitTimer = nil;
    NSString *name = [self permissionTitleForKind:kind];
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"%@ not granted", name];
    alert.informativeText = [NSString stringWithFormat:
        @"macOS is still showing %@ as off. Enable it in Privacy & Security, then try again, or skip this permission.", name];
    [alert addButtonWithTitle:@"Try again"];
    [alert addButtonWithTitle:@"Skip"];
    NSModalResponse response = [self runModalAlert:alert];
    if (response == NSAlertFirstButtonReturn) {
        [self triggerPermissionForKind:kind];
        [self waitForPermissionKind:kind];
    } else {
        [self appendPermissionLog:[NSString stringWithFormat:@"Skipped %@.\n", name]];
        [self advancePermissionFlow];
    }
}

- (void)checkAutomationPermissionOnce {
    [self runCommandAsync:@"/usr/bin/osascript" arguments:@[@"-e", @"tell application \"System Events\" to get name of first application process"]
               completion:^(NSString *output, NSInteger status) {
        (void)output;
        [[NSUserDefaults standardUserDefaults] setBool:(status == 0) forKey:MacSideAutomationGrantedKey];
        dispatch_async(dispatch_get_main_queue(), ^{
            [self refreshPermissionCheckmarks];
        });
    }];
}

- (BOOL)permissionsTabSelected {
    NSTabView *tabs = self.tabs;
    if (!tabs) {
        return NO;
    }
    NSTabViewItem *item = tabs.selectedTabViewItem;
    if (!item) {
        return NO;
    }
    NSString *identifier = [item.identifier description];
    return identifier ? [identifier isEqualToString:@"Permissions"] : NO;
}

- (BOOL)permissionsTabIsVisible {
    NSWindow *window = self.window;
    return window != nil && window.isVisible && [self permissionsTabSelected];
}

- (void)startPermissionStatusPolling {
    [self.permissionStatusTimer invalidate];
    __weak typeof(self) weakSelf = self;
    self.permissionStatusTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                                  repeats:YES
                                                                    block:^(NSTimer *timer) {
        (void)timer;
        __strong typeof(weakSelf) strongSelf = weakSelf;
        // Only poll with the Permissions tab on screen, and do the slow
        // Bluetooth check off the main thread.
        if (!strongSelf || ![strongSelf permissionsTabIsVisible]) {
            return;
        }
        [strongSelf refreshPermissionCheckmarksAsync];
    }];
}

// The poll exists only to keep the Permissions tab live. Stop it for every
// other tab and while the window is closed so an idle menu bar app does not
// wake up every 2 s for the rest of its life. The visibility guard inside the
// timer block stays as the safety net for missed start/stop transitions.
- (void)stopPermissionStatusPolling {
    [self.permissionStatusTimer invalidate];
    self.permissionStatusTimer = nil;
}

- (void)updatePermissionStatusPollingForTab:(NSString *)identifier {
    if ([identifier isEqualToString:@"Permissions"]) {
        [self startPermissionStatusPolling];
    } else {
        [self stopPermissionStatusPolling];
    }
}

- (void)refreshPermissionCheckmarksAsync {
    NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - self.cachedBluetoothAt;
    if (self.cachedBluetoothAt <= 0 || age > 5.0) {
        __weak typeof(self) weakSelf = self;
        [self runCommandAsync:@"/usr/bin/blueutil" arguments:@[@"--power"]
                   completion:^(NSString *output, NSInteger status) {
            (void)output;
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            strongSelf.cachedBluetoothGranted = @(status == 0);
            strongSelf.cachedBluetoothAt = [NSDate timeIntervalSinceReferenceDate];
            if (status == 0) {
                [[NSUserDefaults standardUserDefaults] setBool:YES forKey:MacSideBluetoothGrantedKey];
            }
            [strongSelf refreshPermissionCheckmarks];
        }];
        return;
    }
    [self refreshPermissionCheckmarks];
}

// CLLocationManager is weak-linked: SystemConfiguration cannot report the
// real authorization, and clicking Continue in our UI does not grant it.
- (BOOL)realLocationAuthorized {
    static BOOL loaded = NO;
    if (!loaded) {
        dlopen("/System/Library/Frameworks/CoreLocation.framework/CoreLocation", RTLD_LAZY);
        loaded = YES;
    }
    Class managerClass = NSClassFromString(@"CLLocationManager");
    if (!managerClass) {
        return [[NSUserDefaults standardUserDefaults] boolForKey:MacSideLocationGrantedKey];
    }
    if (!self.locationManager) {
        self.locationManager = [[managerClass alloc] init];
    }
    id manager = self.locationManager;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
#pragma clang diagnostic ignored "-Wundeclared-selector"
    if ([manager respondsToSelector:@selector(authorizationStatus)]) {
        NSInteger status = (NSInteger)[manager performSelector:@selector(authorizationStatus)];
        BOOL granted = (status == 3 || status == 4);
        if (granted) {
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:MacSideLocationGrantedKey];
        } else if (status == 1 || status == 2) {
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:MacSideLocationGrantedKey];
        }
        return granted || [[NSUserDefaults standardUserDefaults] boolForKey:MacSideLocationGrantedKey];
    } else if ([managerClass respondsToSelector:@selector(authorizationStatus)]) {
        NSInteger status = (NSInteger)[managerClass performSelector:@selector(authorizationStatus)];
        BOOL granted = (status == 3 || status == 4);
        if (granted) {
            [[NSUserDefaults standardUserDefaults] setBool:YES forKey:MacSideLocationGrantedKey];
        } else if (status == 1 || status == 2) {
            [[NSUserDefaults standardUserDefaults] setBool:NO forKey:MacSideLocationGrantedKey];
        }
        return granted || [[NSUserDefaults standardUserDefaults] boolForKey:MacSideLocationGrantedKey];
    }
#pragma clang diagnostic pop
    return [[NSUserDefaults standardUserDefaults] boolForKey:MacSideLocationGrantedKey];
}

- (void)triggerPermissionForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"]) {
        CGRequestScreenCaptureAccess();
    } else if ([kind isEqualToString:@"accessibility"]) {
        NSDictionary *options = @{(__bridge id)kAXTrustedCheckOptionPrompt: @YES};
        AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    } else if ([kind isEqualToString:@"automation"]) {
        [self runCommandAsync:@"/usr/bin/osascript" arguments:@[@"-e", @"tell application \"System Events\" to get name of first application process"]
                   completion:^(NSString *output, NSInteger status) {
            (void)output;
            [[NSUserDefaults standardUserDefaults] setBool:(status == 0) forKey:MacSideAutomationGrantedKey];
        }];
    } else if ([kind isEqualToString:@"location"]) {
        Class managerClass = NSClassFromString(@"CLLocationManager");
        if (managerClass) {
            if (!self.locationManager) {
                self.locationManager = [[managerClass alloc] init];
            }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Warc-performSelector-leaks"
            if ([self.locationManager respondsToSelector:@selector(requestWhenInUseAuthorization)]) {
                [self.locationManager performSelector:@selector(requestWhenInUseAuthorization)];
            }
#pragma clang diagnostic pop
        }
        [self openLocationSettings];
        [self realLocationAuthorized];
    }
}

- (BOOL)permissionGrantedForKind:(NSString *)kind {
    if ([kind isEqualToString:@"screenRecording"]) {
        return CGPreflightScreenCaptureAccess();
    }
    if ([kind isEqualToString:@"accessibility"]) {
        return AXIsProcessTrustedWithOptions(NULL);
    }
    if ([kind isEqualToString:@"automation"]) {
        return [[NSUserDefaults standardUserDefaults] boolForKey:MacSideAutomationGrantedKey];
    }
    if ([kind isEqualToString:@"bluetooth"]) {
        BOOL persisted = [[NSUserDefaults standardUserDefaults] boolForKey:MacSideBluetoothGrantedKey];
        BOOL current = self.cachedBluetoothGranted.boolValue;
        // blueutil must be present for Bluetooth to actually work.
        NSString *path = @"/opt/homebrew/bin/blueutil";
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            path = @"/usr/local/bin/blueutil";
        }
        if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) {
            path = [self trim:[self runCommand:@"/bin/zsh" arguments:@[@"-c", @"command -v blueutil 2>/dev/null || true"]]];
        }
        BOOL available = path.length > 0 && [[NSFileManager defaultManager] isExecutableFileAtPath:path];
        return available && (persisted || current);
    }
    if ([kind isEqualToString:@"location"]) {
        BOOL persisted = [[NSUserDefaults standardUserDefaults] boolForKey:MacSideLocationGrantedKey];
        BOOL current = [self realLocationAuthorized];
        return persisted || current;
    }
    return NO;
}

- (void)openPrivacySettings {
    NSArray<NSString *> *urls = @[
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        @"x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture",
        @"x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility"
    ];
    for (NSString *value in urls) {
        NSURL *url = [NSURL URLWithString:value];
        if (url && [[NSWorkspace sharedWorkspace] openURL:url]) {
            return;
        }
    }
    [[NSWorkspace sharedWorkspace] openURL:[NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security"]];
}

- (void)resetAppToDefault {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Reset MacSide to default?";
    alert.informativeText = @"This removes all settings, paired devices, tokens, custom apps, scripts, scenes, clips, and resets every macOS permission for MacSide. The app will quit; reopen it to start fresh.";
    [alert addButtonWithTitle:@"Reset everything"];
    [alert addButtonWithTitle:@"Cancel"];
    if ([self runModalAlert:alert] != NSAlertFirstButtonReturn) {
        return;
    }

    [self stopServer];

    // Reset all TCC permissions for this bundle.
    [self runCommand:@"/usr/bin/tccutil" arguments:@[@"reset", @"All", @"local.macside.app"]];

    // Remove app state (token, devices, layout, etc.).
    NSFileManager *files = [NSFileManager defaultManager];
    NSString *state = [self statePath];
    [files removeItemAtPath:state error:nil];

    // Remove user scripts, backups, and saved data.
    NSString *macside = [NSHomeDirectory() stringByAppendingPathComponent:@".macside"];
    [files removeItemAtPath:macside error:nil];

    // Reset preferences.
    [[NSUserDefaults standardUserDefaults] removePersistentDomainForName:@"local.macside.app"];
    [[NSUserDefaults standardUserDefaults] synchronize];

    NSAlert *done = [[NSAlert alloc] init];
    done.messageText = @"Reset complete";
    done.informativeText = @"MacSide has been reset to a fresh state. The app will now quit; reopen it to start over.";
    [done addButtonWithTitle:@"Quit"];
    [self runModalAlert:done];
    [NSApp terminate:nil];
}

- (void)setPermissionLog:(NSString *)string {
    [self setTextView:self.permissionLogView string:string];
}

- (void)appendPermissionLog:(NSString *)string {
    [self appendTextView:self.permissionLogView string:string];
}

- (void)refreshPermissionCheckmarks {
    NSMutableDictionary<NSString *, NSNumber *> *states = [NSMutableDictionary dictionary];
    NSMutableArray<NSString *> *changes = [NSMutableArray array];

    for (NSView *child in self.permissionButtons.arrangedSubviews) {
        if (![child isKindOfClass:[NSButton class]]) {
            continue;
        }
        NSButton *button = (NSButton *)child;
        if (button.tag < 0) {
            continue; // Request all / Reset / Open Privacy are not permission rows.
        }
        NSString *kind = [self permissionKindForTag:button.tag];
        if (!kind.length) {
            continue;
        }
        BOOL granted = [self permissionGrantedForKind:kind];
        states[kind] = @(granted);
        button.title = [NSString stringWithFormat:@"%@ %@",
            [self permissionBaseTitleForKind:kind], granted ? @"✅" : @"❌"];
        NSNumber *previous = self.lastPermissionStates[kind];
        if (!previous || previous.boolValue != granted) {
            [changes addObject:[NSString stringWithFormat:@"%@: %@\n",
                [self permissionBaseTitleForKind:kind], granted ? @"granted ✅" : @"not granted ❌"]];
        }
    }

    self.lastPermissionStates = states;
    if (changes.count) {
        [self appendPermissionLog:[changes componentsJoinedByString:@""]];
    }
}

- (NSView *)permissionsTabView {
    NSView *view = [[NSView alloc] init];

    NSTextField *intro = [self label:@"Approve only what you want MacSide to use. macOS requires you to click Allow; apps cannot grant permissions to themselves." size:13 bold:NO];
    NSTextField *disclaimer = [self label:@"Disclaimer: macOS permission popups can appear behind this window. If no prompt shows up, move the control center aside and look behind it before clicking again." size:12 bold:NO];
    disclaimer.textColor = [NSColor systemOrangeColor];
    NSMutableArray<NSButton *> *buttons = [NSMutableArray array];
    [buttons addObject:[self button:@"Request all permissions" action:@selector(requestAllPermissions)]];
    [buttons addObject:[self button:@"Reset prompts & start over" action:@selector(resetPermissionPrompts)]];
    [buttons addObject:[self button:@"Screen Recording" action:@selector(requestScreenRecordingPermission)]];
    [buttons addObject:[self button:@"Accessibility" action:@selector(requestAccessibilityPermission)]];
    [buttons addObject:[self button:@"Automation" action:@selector(requestAutomationPermission)]];
    [buttons addObject:[self button:@"Location Services" action:@selector(openLocationSettings)]];
    [buttons addObject:[self button:@"Open Privacy & Security" action:@selector(openPrivacySettings)]];
    // Only the five permission rows are checked; the three action buttons use
    // tag -1 so a refresh cannot rewrite their titles.
    for (NSUInteger i = 0; i < buttons.count; i++) {
        buttons[i].tag = -1;
    }
    NSArray<NSString *> *permissionKinds = @[@"screenRecording", @"accessibility", @"automation", @"location"];
    for (NSUInteger i = 0; i < permissionKinds.count && i + 2 < buttons.count; i++) {
        buttons[i + 2].tag = (NSInteger)i;
    }

    self.permissionButtons = [NSStackView stackViewWithViews:buttons];
    self.permissionButtons.translatesAutoresizingMaskIntoConstraints = NO;
    self.permissionButtons.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.permissionButtons.alignment = NSLayoutAttributeLeading;
    self.permissionButtons.spacing = 8;

    NSTextField *logLabel = [self label:@"Permission output" size:12 bold:YES];
    self.permissionLogView = [self textView:@"Choose one permission at a time, or request all. Approve macOS prompts.\n" editable:NO];
    NSScrollView *logScroll = [self scrollForTextView:self.permissionLogView];
    [logScroll.heightAnchor constraintGreaterThanOrEqualToConstant:150].active = YES;

    NSButton *resetButton = [self redButton:@"Reset app to default" action:@selector(resetAppToDefault)];
    NSTextField *resetNote = [self label:@"Removes all settings, devices, tokens, scripts, and resets every permission. The app quits; reopen it fresh." size:11 bold:NO];
    resetNote.textColor = [NSColor systemOrangeColor];
    NSStackView *resetRow = [NSStackView stackViewWithViews:@[resetButton, resetNote]];
    resetRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    resetRow.alignment = NSLayoutAttributeCenterY;
    resetRow.spacing = 8;
    [self markWrappableRow:resetRow];

    NSStackView *stack = [NSStackView stackViewWithViews:@[intro, disclaimer, self.permissionButtons, logLabel, logScroll, resetRow]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 8;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-12],
        [self.permissionButtons.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor]
    ]];
    return [self scrollableTabView:view];
}

@end
