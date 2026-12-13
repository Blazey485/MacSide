// wifi.m — Wi-Fi tab
// Wi-Fi tab view, safe-network handling, launch-at-login, and
// Wi-Fi/location status used by auto-start.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (WiFi)

- (NSString *)wifiScriptPath {
    return [[self runtimePath] stringByAppendingPathComponent:@"scripts/wifi-ssid.sh"];
}

// Read the SSID in-process. `networksetup` reports "not associated" and
// `system_profiler` omits the SSID on current macOS versions; CoreWLAN is the
// reliable source when Location Services is granted to MacSide.app.
- (NSString *)coreWLANSSID {
    static BOOL coreWLANLoaded = NO;
    if (!coreWLANLoaded) {
        dlopen("/System/Library/Frameworks/CoreWLAN.framework/CoreWLAN", RTLD_LAZY);
        coreWLANLoaded = YES;
    }
    Class clientClass = NSClassFromString(@"CWWiFiClient");
    if (!clientClass || ![clientClass respondsToSelector:@selector(sharedWiFiClient)]) {
        return nil;
    }
    id client = [clientClass performSelector:@selector(sharedWiFiClient)];
    if (![client respondsToSelector:@selector(interface)]) {
        return nil;
    }
    id interface = [client performSelector:@selector(interface)];
    if (![interface respondsToSelector:@selector(ssid)]) {
        return nil;
    }
    NSString *ssid = [self trim:[interface performSelector:@selector(ssid)]];
    return ssid.length && ![ssid isEqualToString:@"<redacted>"] ? ssid : nil;
}

- (NSArray<NSString *> *)safeNetworks {
    NSArray *saved = [[NSUserDefaults standardUserDefaults] stringArrayForKey:MacSideSafeNetworksKey] ?: @[];
    NSMutableArray *clean = [NSMutableArray array];
    for (NSString *name in saved) {
        NSString *trimmed = [self trim:name];
        if (trimmed.length && ![clean containsObject:trimmed]) {
            [clean addObject:trimmed];
        }
    }
    return clean;
}

- (void)saveSafeNetworks:(NSArray<NSString *> *)networks {
    [[NSUserDefaults standardUserDefaults] setObject:networks ?: @[] forKey:MacSideSafeNetworksKey];
}

- (BOOL)autoStartOnSafeWiFi {
    return [[NSUserDefaults standardUserDefaults] boolForKey:MacSideAutoStartSafeWiFiKey];
}

- (NSString *)safeWiFiSummary {
    if (!self.currentSSID.length) {
        return @"Not connected to Wi-Fi.";
    }
    BOOL safe = [[self safeNetworks] containsObject:self.currentSSID];
    if (!safe) {
        return [NSString stringWithFormat:@"%@ is not marked safe.", self.currentSSID];
    }
    if (![self autoStartOnSafeWiFi]) {
        return [NSString stringWithFormat:@"%@ is safe · auto-start is off.", self.currentSSID];
    }
    if ([self.currentSSID isEqualToString:self.manualStopSSID]) {
        return [NSString stringWithFormat:@"%@ is safe · you stopped it manually. Leave and rejoin to auto-start again.", self.currentSSID];
    }
    return [NSString stringWithFormat:@"%@ is safe · server auto-starts on this network.", self.currentSSID];
}

- (NSString *)selectedSafeNetwork:(NSPopUpButton *)popup {
    NSString *title = [self trim:popup.titleOfSelectedItem];
    return [[self safeNetworks] containsObject:title] ? title : nil;
}

- (void)refreshSafeNetworkUI {
    NSArray *safe = [self safeNetworks];
    NSMutableArray *options = [safe mutableCopy];
    if (self.currentSSID.length && ![options containsObject:self.currentSSID]) {
        [options insertObject:self.currentSSID atIndex:0];
    }
    if (!options.count) {
        [options addObject:@"No networks marked safe"];
    }
    // NB: an @[...] literal containing a nil element throws, so filter first.
    // safeNetworksPopup only exists once the window is built.
    NSMutableArray<NSPopUpButton *> *popups = [NSMutableArray array];
    if (self.safeNetworksPopup) {
        [popups addObject:self.safeNetworksPopup];
    }
    if (self.popoverSafeNetworksPopup) {
        [popups addObject:self.popoverSafeNetworksPopup];
    }
    for (NSPopUpButton *popup in popups) {
        NSString *selected = [self trim:popup.titleOfSelectedItem];
        [popup removeAllItems];
        [popup addItemsWithTitles:options];
        if ([options containsObject:selected]) {
            [popup selectItemWithTitle:selected];
        } else if (self.currentSSID.length) {
            [popup selectItemWithTitle:self.currentSSID];
        }
    }
    // Forget is only meaningful for the currently connected safe network.
    BOOL canForget = self.currentSSID.length > 0 &&
        [[self safeNetworks] containsObject:self.currentSSID];
    self.forgetSafeNetworkButton.enabled = canForget;
    self.popoverForgetSafeNetworkButton.enabled = canForget;

    // Marking a network safe requires reading the current SSID, which needs
    // Location Services. Disable the button (and explain why) until granted.
    BOOL locationGranted = [self realLocationAuthorized];
    if (self.markCurrentNetworkSafeButton) {
        self.markCurrentNetworkSafeButton.enabled = locationGranted;
    }
    if (self.locationDisclaimerLabel) {
        self.locationDisclaimerLabel.hidden = locationGranted;
    }

    NSString *summary = [self safeWiFiSummary];
    if (self.wifiLastError.length) {
        summary = [summary stringByAppendingFormat:@" %@", self.wifiLastError];
    }
    self.safeWiFiStatus.stringValue = summary;
    self.popoverSafeWiFiStatus.stringValue = summary;
    self.currentSSIDLabel.stringValue = self.currentSSID.length
        ? [NSString stringWithFormat:@"Current Wi-Fi: %@", self.currentSSID]
        : @"Current Wi-Fi: none";
    self.popoverSSIDLabel.stringValue = self.currentSSID.length
        ? [NSString stringWithFormat:@"Wi-Fi: %@", self.currentSSID]
        : @"Wi-Fi: none";
    NSControlStateValue state = [self autoStartOnSafeWiFi] ? NSControlStateValueOn : NSControlStateValueOff;
    self.autoStartSafeWiFiButton.state = state;
}

- (void)toggleAutoStartSafeWiFi:(NSButton *)sender {
    (void)sender;
    BOOL enabled = ![self autoStartOnSafeWiFi];
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:MacSideAutoStartSafeWiFiKey];
    [self refreshSafeNetworkUI];
    if (enabled) {
        [self maybeAutoStartServer];
    }
}

- (void)markCurrentNetworkSafe {
    if (!self.currentSSID.length) {
        NSString *tip = [self realLocationAuthorized]
            ? @"Connect to a Wi-Fi network first, then mark it safe."
            : @"MacSide cannot read the Wi-Fi network name. Enable Location Services for MacSide in System Settings → Privacy & Security → Location Services, then try again.";
        [self showAlert:@"No Wi-Fi network" message:tip];
        return;
    }
    NSMutableArray *safe = [[self safeNetworks] mutableCopy];
    if (![safe containsObject:self.currentSSID]) {
        [safe addObject:self.currentSSID];
        [self saveSafeNetworks:safe];
    }
    [self refreshSafeNetworkUI];
    // Select the network just added so the next Forget targets it.
    [self.safeNetworksPopup selectItemWithTitle:self.currentSSID];
    [self.popoverSafeNetworksPopup selectItemWithTitle:self.currentSSID];
    [self maybeAutoStartServer];
}

- (void)removeSelectedSafeNetwork:(id)sender {
    // Use the popup owned by the clicked control; falling back to the other
    // popup could forget the wrong network from the menu-bar dashboard.
    NSPopUpButton *popup = self.safeNetworksPopup;
    if ([sender isKindOfClass:[NSPopUpButton class]]) {
        popup = (NSPopUpButton *)sender;
    } else if ([sender isKindOfClass:[NSControl class]] && [(NSControl *)sender tag] == 1) {
        popup = self.popoverSafeNetworksPopup;
    }
    NSString *name = [self selectedSafeNetwork:popup];
    if (!name) {
        return;
    }
    NSMutableArray *safe = [[self safeNetworks] mutableCopy];
    [safe removeObject:name];
    [self saveSafeNetworks:safe];
    self.manualStopSSID = nil;
    [self refreshSafeNetworkUI];
}

- (void)startWiFiMonitor {
    [self refreshWiFiState];
    [self startWiFiPathMonitor];
    __weak typeof(self) weakSelf = self;
    // Poll faster while the SSID is unknown (e.g. awaiting Location Services)
    // so it is picked up promptly once readable; fall back to 10 s otherwise.
    NSTimeInterval interval = self.currentSSID.length ? 10.0 : 2.0;
    self.wifiTimer = [NSTimer scheduledTimerWithTimeInterval:interval
                                                    repeats:YES
                                                      block:^(NSTimer *timer) {
        (void)timer;
        [weakSelf refreshWiFiState];
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        // Adapt interval: faster while SSID still unknown.
        s.wifiTimer.fireDate = [NSDate dateWithTimeIntervalSinceNow:
            s.currentSSID.length ? 10.0 : 2.0];
    }];
}

- (void)startWiFiPathMonitor {
    Class monitorClass = NSClassFromString(@"NWPathMonitor");
    if (!monitorClass) {
        return;
    }
    id monitor = [monitorClass new];
    if (!monitor) {
        return;
    }
    __weak typeof(self) weakSelf = self;
    void (^handler)(id) = ^(id path) {
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) {
            return;
        }
        // A path change (interface up/down, SSID change) means the current
        // network may have changed; re-read the SSID and re-evaluate auto-start.
        [s refreshWiFiState];
    };
    NSMethodSignature *sig = [monitorClass methodSignatureForSelector:@selector(setPathUpdateHandler:)];
    if (sig) {
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        inv.target = monitor;
        inv.selector = @selector(setPathUpdateHandler:);
        [inv setArgument:&handler atIndex:2];
        [inv invoke];
    }
    if ([monitor respondsToSelector:@selector(start)]) {
        [monitor performSelector:@selector(start)];
    }
    self.wifiPathMonitor = monitor;
}

- (void)stopWiFiPathMonitor {
    if (self.wifiPathMonitor && [self.wifiPathMonitor respondsToSelector:@selector(cancel)]) {
        [self.wifiPathMonitor performSelector:@selector(cancel)];
    }
    self.wifiPathMonitor = nil;
}

- (void)refreshWiFiState {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *liveSSID = [weakSelf coreWLANSSID];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            if (liveSSID.length) {
                strongSelf.wifiLastError = nil;
                [strongSelf handleWiFiSSID:liveSSID];
                return;
            }
            NSString *script = [strongSelf wifiScriptPath];
            if (strongSelf.wifiRefreshInFlight || ![[NSFileManager defaultManager] fileExistsAtPath:script]) {
                return;
            }
            strongSelf.wifiRefreshInFlight = YES;
            __weak typeof(strongSelf) weakInner = strongSelf;
            [strongSelf runCommandAsync:@"/bin/zsh" arguments:@[script] completion:^(NSString *output, NSInteger status) {
                __strong typeof(weakInner) s = weakInner;
                if (!s) {
                    return;
                }
                s.wifiRefreshInFlight = NO;
                if (status != 0) {
                    s.wifiLastError = [NSString stringWithFormat:@"Wi-Fi check failed: %@",
                        [s lastOutputLine:output] ?: @"unknown error"];
                    [s refreshSafeNetworkUI];
                    [s announceStatus:s.wifiLastError];
                    return;
                }
                s.wifiLastError = nil;
                NSString *firstLine = [[output componentsSeparatedByString:@"\n"] firstObject] ?: @"";
                NSString *ssid = [s trim:firstLine];
                if (!ssid.length && ![s realLocationAuthorized]) {
                    s.wifiLastError = @"Location Services is off for MacSide. Enable it in Privacy & Security → Location Services to read the Wi-Fi network name.";
                }
                [s handleWiFiSSID:ssid];
            }];
        });
    });
}

- (void)handleWiFiSSID:(NSString *)ssid {
    NSString *previous = self.currentSSID;
    self.currentSSID = ssid.length ? ssid : nil;
    BOOL changed = !((previous == nil && self.currentSSID == nil) ||
                     [previous isEqualToString:self.currentSSID]);
    if (changed) {
        // Leaving and rejoining a network re-arms auto-start after a manual stop.
        self.manualStopSSID = nil;
    }
    [self refreshSafeNetworkUI];
    if (changed && self.currentSSID.length) {
        [self handleJoinedWiFi:self.currentSSID];
    } else {
        [self maybeAutoStartServer];
    }
}

- (void)handleJoinedWiFi:(NSString *)ssid {
    if (![self autoStartOnSafeWiFi] ||
        ![[self safeNetworks] containsObject:ssid] ||
        [ssid isEqualToString:self.manualStopSSID]) {
        [self maybeAutoStartServer];
        return;
    }
    BOOL wasRunning = self.serverTask != nil || self.serverStarting;
    NSString *message = wasRunning
        ? [NSString stringWithFormat:@"Trusted Wi-Fi detected (%@) — MacSide is already running.", ssid]
        : [NSString stringWithFormat:@"Trusted Wi-Fi detected (%@) — running MacSide.", ssid];
    [self announceStatus:message];
    [self notifyTrustedWiFi:ssid running:wasRunning];
    // The user asked for the control center to come forward on a trusted
    // network. This also makes the in-app notice visible.
    [self openControlCenter];
    [self showInAppNoticeTitle:@"Trusted Wi-Fi" message:message];
    if (!wasRunning) {
        [self startServer];
    }
}

- (void)maybeAutoStartServer {
    if (![self autoStartOnSafeWiFi] || self.serverTask || self.serverStarting ||
        ![self validPort:[self currentPortValue]]) {
        return;
    }
    NSString *ssid = self.currentSSID;
    if (!ssid.length || ![[self safeNetworks] containsObject:ssid]) {
        return;
    }
    if ([ssid isEqualToString:self.manualStopSSID]) {
        return;
    }
    NSString *message = [NSString stringWithFormat:@"Auto-starting MacSide on %@.", ssid];
    [self announceStatus:message];
    if (self.window.isVisible) {
        [self showInAppNoticeTitle:@"Auto-start" message:message];
    }
    [self startServer];
}

- (NSString *)launchAgentPath {
    return [@"~/Library/LaunchAgents/local.macside.app.plist" stringByExpandingTildeInPath];
}

- (BOOL)launchAgentInstalled {
    return [[NSFileManager defaultManager] fileExistsAtPath:[self launchAgentPath]];
}

- (BOOL)writeLaunchAgent:(NSString **)errorMessage {
    NSString *path = [self launchAgentPath];
    NSString *directory = [path stringByDeletingLastPathComponent];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtPath:directory
                                   withIntermediateDirectories:YES
                                                    attributes:nil
                                                         error:&error]) {
        if (errorMessage) {
            *errorMessage = error.localizedDescription;
        }
        return NO;
    }
    // A LaunchAgent is the fallback for macOS builds or ad-hoc signatures that
    // SMAppService refuses. It runs `open -a` at login, so the menu-bar app
    // starts without a Dock icon and can watch Wi-Fi.
    NSDictionary *plist = @{
        @"Label": @"local.macside.app",
        @"ProgramArguments": @[@"/usr/bin/open", @"-a", [[NSBundle mainBundle] bundlePath]],
        @"RunAtLoad": @YES,
        @"LimitLoadToSessionType": @"Aqua",
        @"ProcessType": @"Interactive"
    };
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:&error];
    if (!data) {
        if (errorMessage) {
            *errorMessage = error.localizedDescription;
        }
        return NO;
    }
    if (![data writeToFile:path options:NSDataWritingAtomic error:&error]) {
        if (errorMessage) {
            *errorMessage = error.localizedDescription;
        }
        return NO;
    }
    return YES;
}

- (BOOL)removeLaunchAgent:(NSString **)errorMessage {
    NSString *path = [self launchAgentPath];
    if (![[NSFileManager defaultManager] fileExistsAtPath:path]) {
        return YES;
    }
    NSError *error = nil;
    if (![[NSFileManager defaultManager] removeItemAtPath:path error:&error]) {
        if (errorMessage) {
            *errorMessage = error.localizedDescription;
        }
        return NO;
    }
    return YES;
}

- (BOOL)launchAtLoginEnabled {
    if (@available(macOS 13.0, *)) {
        SMAppServiceStatus status = [SMAppService mainAppService].status;
        if (status == SMAppServiceStatusEnabled ||
            status == SMAppServiceStatusRequiresApproval) {
            return YES;
        }
    }
    return [self launchAgentInstalled];
}

- (NSString *)launchAtLoginStatusText {
    if (@available(macOS 13.0, *)) {
        SMAppServiceStatus status = [SMAppService mainAppService].status;
        if (status == SMAppServiceStatusEnabled) {
            return @"On — MacSide starts in the menu bar at login so it can watch Wi-Fi.";
        }
        if (status == SMAppServiceStatusRequiresApproval) {
            return @"Waiting for approval in System Settings → General → Login Items.";
        }
    }
    if ([self launchAgentInstalled]) {
        return @"On — MacSide starts in the menu bar at login so it can watch Wi-Fi.";
    }
    return @"Off — turn this on so a trusted Wi-Fi can wake MacSide.";
}

- (void)refreshLaunchAtLoginUI {
    if (!self.launchAtLoginButton) {
        return;
    }
    self.launchAtLoginButton.state = [self launchAtLoginEnabled]
        ? NSControlStateValueOn
        : NSControlStateValueOff;
    self.launchAtLoginStatus.stringValue = [self launchAtLoginStatusText];
}

- (BOOL)registerLaunchAtLogin:(BOOL)enabled errorMessage:(NSString **)errorMessage {
    if (@available(macOS 13.0, *)) {
        SMAppService *service = [SMAppService mainAppService];
        SMAppServiceStatus status = service.status;
        if (enabled &&
            (status == SMAppServiceStatusEnabled ||
             status == SMAppServiceStatusRequiresApproval)) {
            return YES;
        }
        NSError *error = nil;
        BOOL ok = enabled
            ? [service registerAndReturnError:&error]
            : [service unregisterAndReturnError:&error];
        if (ok) {
            return YES;
        }
        // Ad-hoc builds outside /Applications can be refused here. A user
        // LaunchAgent gives the same login-time behaviour without a team ID.
    }
    return enabled
        ? [self writeLaunchAgent:errorMessage]
        : [self removeLaunchAgent:errorMessage];
}

- (void)toggleLaunchAtLogin:(NSButton *)sender {
    BOOL enable = sender.state == NSControlStateValueOn;
    if (enable) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.alertStyle = NSAlertStyleInformational;
        alert.messageText = @"Start MacSide at login?";
        alert.informativeText = @"MacSide will open in the menu bar when you log in, without a Dock icon. That lets it watch Wi-Fi and start the server automatically on networks you marked safe. You can turn this off here or in System Settings → General → Login Items.";
        [alert addButtonWithTitle:@"Start at login"];
        [alert addButtonWithTitle:@"Cancel"];
        if ([self runModalAlert:alert] != NSAlertFirstButtonReturn) {
            [self refreshLaunchAtLoginUI];
            return;
        }
    }
    NSString *errorMessage = nil;
    if (![self registerLaunchAtLogin:enable errorMessage:&errorMessage]) {
        [self showAlert:@"Could not change login item"
                 message:errorMessage ?: @"macOS refused the change."];
    } else {
        [self announceStatus:enable
            ? @"MacSide will start at login."
            : @"MacSide will not start at login."];
    }
    [self refreshLaunchAtLoginUI];
}

- (NSView *)wifiTabView {
    NSView *view = [[NSView alloc] init];

    NSTextField *intro = [self label:@"Mark the Wi-Fi networks you trust. When this Mac joins one, MacSide starts the server automatically." size:13 bold:NO];
    self.currentSSIDLabel = [self label:@"Current Wi-Fi: none" size:14 bold:YES];

    self.safeNetworksPopup = [[MacSidePopUpButton alloc] init];
    self.safeNetworksPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [self.safeNetworksPopup addItemsWithTitles:@[@"No networks marked safe"]];
    [self.safeNetworksPopup.widthAnchor constraintGreaterThanOrEqualToConstant:240].active = YES;

    NSButton *mark = [self button:@"Mark current network safe" action:@selector(markCurrentNetworkSafe)];
    self.markCurrentNetworkSafeButton = mark;
    self.forgetSafeNetworkButton = [self button:@"Forget selected network" action:@selector(removeSelectedSafeNetwork:)];
    NSButton *refresh = [self button:@"Refresh Wi-Fi" action:@selector(refreshWiFiState)];
    NSButton *grantLocation = [self button:@"Grant Location Services" action:@selector(openLocationSettings)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[mark, self.forgetSafeNetworkButton, refresh, grantLocation]];
    buttons.translatesAutoresizingMaskIntoConstraints = NO;
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.spacing = 8;
    [self markWrappableRow:buttons];

    self.autoStartSafeWiFiButton = [self button:@"Auto-start the server on safe Wi-Fi" action:@selector(toggleAutoStartSafeWiFi:)];
    self.autoStartSafeWiFiButton.buttonType = NSButtonTypeSwitch;
    self.safeWiFiStatus = [self label:@"" size:12 bold:NO];
    self.locationDisclaimerLabel = [self label:@"Grant Location Services to MacSide before marking a network safe. Open Privacy & Security -> Location Services and enable MacSide, then click Refresh Wi-Fi." size:11 bold:NO];
    self.locationDisclaimerLabel.textColor = [NSColor systemOrangeColor];
    NSTextField *note = [self label:@"If you press Stop, the server stays stopped until you leave and rejoin that network." size:11 bold:NO];
    note.textColor = [NSColor secondaryLabelColor];

    // Keep-awake controls: prevent idle/display sleep for a chosen duration.
    NSTextField *keepAwakeLabel = [self label:@"Keep Mac awake" size:12 bold:YES];
    NSButton *ka10 = [self button:@"10m" action:@selector(keepAwake10m)];
    NSButton *ka20 = [self button:@"20m" action:@selector(keepAwake20m)];
    NSButton *ka30 = [self button:@"30m" action:@selector(keepAwake30m)];
    NSButton *ka1h = [self button:@"1h" action:@selector(keepAwake1h)];
    NSButton *ka2h = [self button:@"2h" action:@selector(keepAwake2h)];
    NSButton *kaStop = [self button:@"Stop" action:@selector(stopKeepAwake)];
    NSStackView *keepAwakeButtons = [NSStackView stackViewWithViews:@[ka10, ka20, ka30, ka1h, ka2h, kaStop]];
    keepAwakeButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    keepAwakeButtons.spacing = 6;
    [self markWrappableRow:keepAwakeButtons];
    self.keepAwakeStatus = [self label:@"Not keeping awake." size:11 bold:NO];
    self.keepAwakeStatus.textColor = [NSColor secondaryLabelColor];
    NSTextField *keepAwakeDisclaimer = [self label:@"Note: keep-awake prevents idle/display sleep only. It cannot keep the Mac awake with the lid closed (use clamshell mode or 'Prevent sleeping when the display is off' for that)." size:10 bold:NO];
    keepAwakeDisclaimer.textColor = [NSColor secondaryLabelColor];

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        intro, self.currentSSIDLabel, self.safeNetworksPopup, buttons,
        self.autoStartSafeWiFiButton, self.locationDisclaimerLabel, self.safeWiFiStatus, note,
        keepAwakeLabel, keepAwakeButtons, self.keepAwakeStatus, keepAwakeDisclaimer
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [buttons.widthAnchor constraintEqualToAnchor:stack.widthAnchor]
    ]];
    return [self scrollableTabView:view];
}

@end
