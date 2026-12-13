// updates.m — Updates tab
// Updates tab view and cards, update check/install flow, update status
// and log, and the pending-update swap on launch.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (Updates)

- (void)applyPendingAppUpdate {
    NSString *marker = [[self statePath] stringByAppendingPathComponent:@"update/app-update.json"];
    NSData *data = [NSData dataWithContentsOfFile:marker];
    if (!data) {
        return;
    }
    NSDictionary *info = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *newBundle = info[@"bundle"];
    if (!newBundle || ![[NSFileManager defaultManager] fileExistsAtPath:newBundle]) {
        return;
    }
    NSString *swap = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-swap.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:swap]) {
        return;
    }
    NSString *output = nil;
    NSInteger status = [self runCommand:@"/bin/zsh"
                               arguments:@[swap, [[NSBundle mainBundle] bundlePath], newBundle, [self statePath]]
                             environment:[self appEnvironment]
                                  output:&output];
    if (status != 0) {
        NSString *line = [self lastOutputLine:output];
        NSString *message = line.length
            ? [NSString stringWithFormat:@"Could not finish the pending app update: %@", line]
            : @"Could not finish the pending app update. The current app is still running.";
        [self showAlert:@"Update swap failed" message:message];
        return;
    }
    exit(0);
}

- (void)updateVersionLabel {
    NSString *version = self.installedVersionOverride
        ?: [[NSBundle mainBundle] objectForInfoDictionaryKey:@"CFBundleShortVersionString"]
        ?: @"?";
    self.currentVersionLabel.stringValue = [NSString stringWithFormat:@"Installed version: %@", version];
}

// Helper scripts print human-readable diagnostics to stderr and one JSON
// object to stdout; the app merges both streams into one pipe, so parsing
// the whole blob fails whenever a diagnostic precedes the JSON. Find the
// JSON object instead: try the full output, then each line from the end
// (the scripts always print their JSON last).
- (NSDictionary *)jsonFromOutput:(NSString *)output {
    if (!output.length) {
        return @{};
    }
    NSDictionary *(^parse)(NSString *) = ^NSDictionary *(NSString *text) {
        NSData *data = [text dataUsingEncoding:NSUTF8StringEncoding];
        NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
        return [json isKindOfClass:[NSDictionary class]] ? json : nil;
    };
    NSDictionary *json = parse(output);
    if (json) {
        return json;
    }
    NSArray<NSString *> *lines = [output componentsSeparatedByCharactersInSet:
        [NSCharacterSet newlineCharacterSet]];
    for (NSString *line in [lines reverseObjectEnumerator]) {
        NSString *trimmed = [self trim:line];
        NSRange brace = [trimmed rangeOfString:@"{"];
        if (brace.location == NSNotFound) {
            continue;
        }
        json = parse([trimmed substringFromIndex:brace.location]);
        if (json) {
            return json;
        }
    }
    return @{};
}

// Light markdown cleanup so release notes read as plain text in a label:
// drop code-fence lines, heading hashes, and inline backticks.
- (NSString *)readableReleaseNotes:(NSString *)notes {
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *line in [notes componentsSeparatedByCharactersInSet:
         [NSCharacterSet newlineCharacterSet]]) {
        NSString *trimmed = [self trim:line];
        if ([trimmed hasPrefix:@"```"]) {
            continue;
        }
        NSString *clean = [trimmed stringByReplacingOccurrencesOfString:@"`" withString:@""];
        clean = [clean stringByReplacingOccurrencesOfString:@"**" withString:@""];
        while ([clean hasPrefix:@"#"]) {
            clean = [[clean substringFromIndex:1] stringByTrimmingCharactersInSet:
                     [NSCharacterSet whitespaceCharacterSet]];
        }
        if (clean.length) {
            [kept addObject:clean];
        }
    }
    NSString *joined = [kept componentsJoinedByString:@"\n"];
    if (joined.length > 700) {
        joined = [NSString stringWithFormat:@"%@…", [joined substringToIndex:700]];
    }
    return joined;
}

// Append a readable "what changed" section (the fetched release body,
// cleaned and truncated) to the update log, so the log itself explains the
// version being installed instead of only narrating download progress.
- (void)appendReleaseNotesSummaryToLog:(NSString *)versionText notes:(NSString *)notesText {
    NSString *readable = [self readableReleaseNotes:notesText ?: @""];
    if (!readable.length) {
        return;
    }
    NSString *heading = versionText.length
        ? [NSString stringWithFormat:@"What's new in %@:", versionText]
        : @"What's new:";
    [self appendUpdateLog:[NSString stringWithFormat:@"\n%@\n%@\n", heading, readable]];
}

// Status line at the top of the Updates tab. The kind drives the color
// (re-applied by applyMacTheme after every theme walk resets label colors).
- (void)setUpdateStatusText:(NSString *)text kind:(NSString *)kind {
    self.updateStatusKind = kind ?: @"idle";
    if (self.updateStatusLabel) {
        self.updateStatusLabel.stringValue = text ?: @"";
        [self applyUpdateStatusColor];
    }
}

- (void)applyUpdateStatusColor {
    if (!self.updateStatusLabel) {
        return;
    }
    NSDictionary *palette = MacSideThemesDictionary()[[self savedMacTheme]] ?: MacSideThemesDictionary()[@"standard"];
    if ([self.updateStatusKind isEqualToString:@"available"]) {
        self.updateStatusLabel.textColor = [self themeColor:@"accent" palette:palette];
    } else if ([self.updateStatusKind isEqualToString:@"error"]) {
        self.updateStatusLabel.textColor = [NSColor systemRedColor];
    } else {
        self.updateStatusLabel.textColor = [self themeColor:@"text" palette:palette];
    }
}

- (void)autoUpdate {
    [self runUpdateCheckWithAutoInstall:YES];
}

- (void)checkForUpdates {
    [self runUpdateCheckWithAutoInstall:NO];
}

- (void)runUpdateCheckWithAutoInstall:(BOOL)autoInstall {
    self.autoInstallAfterCheck = autoInstall;
    self.checkUpdateButton.enabled = NO;
    self.installUpdateButton.enabled = NO;
    self.autoUpdateButton.enabled = NO;
    [self setUpdateStatusText:@"Checking GitHub for updates…" kind:@"checking"];
    [self setUpdateLog:@"Checking GitHub for updates...\n"];
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-update.sh"];
    __weak typeof(self) weakSelf = self;
    [self runCommandAsync:@"/bin/zsh" arguments:@[script, @"check"]
              environment:[self updateEnvironment]
               completion:^(NSString *output, NSInteger status) {
                   __strong typeof(weakSelf) strongSelf = weakSelf;
                   if (!strongSelf) {
                       return;
                   }
                   // If the window does not exist yet (it is built on first
                   // open), the Updates tab cannot show this result; run a
                   // display-only check again from ensureControlCenterWindow.
                   if (!strongSelf.window) {
                       strongSelf.updateCheckFinishedWithoutWindow = YES;
                   }
                   NSDictionary *json = [strongSelf jsonFromOutput:output];
                   BOOL ok = [json[@"ok"] boolValue] && status == 0;
                   BOOL available = [json[@"available"] boolValue];
                   NSString *message = json[@"message"] ?: @"Update check failed.";
                   NSString *line = [strongSelf lastOutputLine:output];
                   [strongSelf appendUpdateLog:[NSString stringWithFormat:@"%@\n", message]];
                   if (!ok && line.length && ![line isEqualToString:message]) {
                       [strongSelf appendUpdateLog:[NSString stringWithFormat:@"Last output: %@\n", line]];
                   }
                   strongSelf.lastCheckedLabel.stringValue = [NSString stringWithFormat:@"Last checked: %@",
                       [NSDateFormatter localizedStringFromDate:[NSDate date]
                                                      dateStyle:NSDateFormatterShortStyle
                                                      timeStyle:NSDateFormatterShortStyle]];
                   if (json[@"latest"]) {
                       strongSelf.latestVersionLabel.stringValue = [NSString stringWithFormat:@"Latest version: %@", json[@"latest"]];
                   }
                   NSString *notes = json[@"notes"] ?: json[@"release_notes"];
                   NSString *readable = ([notes isKindOfClass:[NSString class]] && [notes length])
                       ? [strongSelf readableReleaseNotes:notes]
                       : @"";
                   strongSelf.releaseNotesLabel.stringValue = readable.length
                       ? readable
                       : @"No release notes were included with this release. Open the release page to read them on GitHub.";
                   if (ok) {
                       [strongSelf appendReleaseNotesSummaryToLog:json[@"latest"] notes:notes];
                   }
                   NSString *pageURL = json[@"url"];
                   strongSelf.releaseNotesURL = ([pageURL isKindOfClass:[NSString class]]
                                                  && [pageURL hasPrefix:@"https://"])
                       ? pageURL
                       : @"https://github.com/Blazey485/MacSide/releases";
                   strongSelf.checkUpdateButton.enabled = YES;
                   strongSelf.autoUpdateButton.enabled = YES;
                   if (!ok) {
                       [strongSelf setUpdateStatusText:message kind:@"error"];
                       strongSelf.installUpdateButton.enabled = NO;
                   } else if (available && strongSelf.autoInstallAfterCheck) {
                       // Automatic updates are on: install now. The script
                       // verifies the SHA-256 checksum before installing.
                       [strongSelf appendUpdateLog:@"New version found — installing automatically (checksum-verified).\n"];
                       [strongSelf installUpdateWithConfirmation:NO];
                   } else {
                       strongSelf.installUpdateButton.enabled = available;
                       if (available) {
                           [strongSelf setUpdateStatusText:[NSString stringWithFormat:@"Update available: version %@ — press Install update.", json[@"latest"] ?: @""] kind:@"available"];
                       } else {
                           [strongSelf setUpdateStatusText:[NSString stringWithFormat:@"You're up to date (version %@).", json[@"current"] ?: @""] kind:@"uptodate"];
                       }
                   }
               }];
}

- (void)installUpdateButtonPressed {
    [self installUpdateWithConfirmation:YES];
}

- (void)openReleaseNotes {
    NSURL *url = [NSURL URLWithString:self.releaseNotesURL ?: @"https://github.com/Blazey485/MacSide/releases"];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

- (void)installUpdateWithConfirmation:(BOOL)confirm {
    if (confirm && ![self confirm:@"Install update" message:@"Download and install the newest MacSide app and runtime? Your devices and tokens stay on this Mac." ok:@"Install"]) {
        return;
    }
    BOOL wasRunning = self.serverTask != nil;
    self.checkUpdateButton.enabled = NO;
    self.installUpdateButton.enabled = NO;
    self.autoUpdateButton.enabled = NO;
    [self setUpdateStatusText:@"Downloading update — verified against the release SHA256SUMS before installing…" kind:@"installing"];
    [self setUpdateLog:@"Downloading and installing update...\n"];
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-update.sh"];
    __weak typeof(self) weakSelf = self;
    [self runCommandAsync:@"/bin/zsh" arguments:@[script, @"install"]
              environment:[self updateEnvironment]
               completion:^(NSString *output, NSInteger status) {
                   __strong typeof(weakSelf) strongSelf = weakSelf;
                   if (!strongSelf) {
                       return;
                   }
                   NSDictionary *json = [strongSelf jsonFromOutput:output];
                   BOOL ok = [json[@"ok"] boolValue] && status == 0;
                   NSString *message = json[@"message"] ?: @"Update failed.";
                   [strongSelf appendUpdateLog:[NSString stringWithFormat:@"%@\n", message]];
                   if (!ok) {
                       // app-update.sh and verify-release.sh print the exact
                       // checksum/safety failure to stderr; keep it visible
                       // instead of hiding it behind "update failed".
                       NSString *details = [strongSelf lastOutputLines:output count:4];
                       if (details.length) {
                           [strongSelf appendUpdateLog:[NSString stringWithFormat:@"Verification details:\n%@\n", details]];
                       }
                       [strongSelf setUpdateStatusText:message kind:@"error"];
                       strongSelf.checkUpdateButton.enabled = YES;
                       strongSelf.autoUpdateButton.enabled = YES;
                       NSString *alertMessage = details.length
                           ? [NSString stringWithFormat:@"%@\n\n%@", message, details]
                           : message;
                       [strongSelf showAlert:@"Update refused" message:alertMessage];
                       return;
                   }
                   if (json[@"version"]) {
                       // The bundle on disk was replaced, but this process
                       // still reports the Info.plist it was launched with;
                       // remember the real version until it restarts.
                       strongSelf.installedVersionOverride = json[@"version"];
                       strongSelf.currentVersionLabel.stringValue = [NSString stringWithFormat:@"Installed version: %@", json[@"version"]];
                       strongSelf.latestVersionLabel.stringValue = [NSString stringWithFormat:@"Latest version: %@", json[@"version"]];
                       [strongSelf setUpdateStatusText:[NSString stringWithFormat:@"Updated to version %@. Restart to finish updating the app shell.", json[@"version"]] kind:@"uptodate"];
                   } else {
                       [strongSelf setUpdateStatusText:@"Update installed. Restart to finish updating the app shell." kind:@"uptodate"];
                   }
                   [strongSelf appendReleaseNotesSummaryToLog:json[@"version"] notes:json[@"notes"]];
                   if (wasRunning) {
                       // An update restart is not a manual stop: do not let
                       // manualStopSSID suppress the restart or auto-start.
                       [strongSelf stopServer];
                       strongSelf.manualStopSSID = nil;
                       [strongSelf performSelector:@selector(startServer) withObject:nil afterDelay:1.0];
                   }
                   strongSelf.checkUpdateButton.enabled = YES;
                   strongSelf.autoUpdateButton.enabled = YES;
                   NSAlert *alert = [[NSAlert alloc] init];
                   alert.messageText = @"Update installed";
                   alert.informativeText = @"MacSide files were updated. Restart now to finish updating the app shell. Your devices and tokens are unchanged.";
                   [alert addButtonWithTitle:@"Restart now"];
                   [alert addButtonWithTitle:@"Later"];
                   if ([strongSelf runModalAlert:alert] == NSAlertFirstButtonReturn) {
                       [strongSelf quitAndReopen];
                   }
               }];
}

// What the opt-in automatic-update switch actually does, spelled out under
// the switch so it is unambiguous: check on open and install automatically.
- (void)refreshAutoUpdateDetail {
    if (!self.autoUpdateDetailLabel) {
        return;
    }
    BOOL enabled = [[NSUserDefaults standardUserDefaults] boolForKey:@"MacSideAutoUpdate"];
    self.autoUpdateDetailLabel.stringValue = enabled
        ? @"On: when MacSide opens, it checks GitHub and installs a new version automatically after verifying its SHA-256 checksum. You'll be prompted to restart to finish updating the app shell."
        : @"Off: MacSide still tells you when a new version is available here, but nothing downloads or installs until you press Check for updates, then Install update.";
}

- (void)toggleAutoUpdate {
    BOOL enabled = self.autoUpdateButton.state == NSControlStateValueOn;
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:@"MacSideAutoUpdate"];
    [[NSUserDefaults standardUserDefaults] synchronize];
    [self refreshAutoUpdateDetail];
    if (enabled) {
        [self autoUpdate];
    }
}

- (void)setUpdateLog:(NSString *)string {
    [self setTextView:self.updateLogView string:string];
}

- (void)appendUpdateLog:(NSString *)string {
    [self appendTextView:self.updateLogView string:string];
}

// A themed card (see MacSideCardIdentifier) with 12pt inset content.
- (NSView *)updatesCardWithViews:(NSArray<NSView *> *)views {
    NSView *card = [[NSView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.identifier = MacSideCardIdentifier;
    NSStackView *inner = [NSStackView stackViewWithViews:views];
    inner.translatesAutoresizingMaskIntoConstraints = NO;
    inner.orientation = NSUserInterfaceLayoutOrientationVertical;
    inner.alignment = NSLayoutAttributeLeading;
    inner.spacing = 6;
    [card addSubview:inner];
    [NSLayoutConstraint activateConstraints:@[
        [inner.topAnchor constraintEqualToAnchor:card.topAnchor constant:12],
        [inner.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
        [inner.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-12],
        [inner.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-12]
    ]];
    return card;
}

- (NSView *)updatesTabView {
    NSView *view = [[NSView alloc] init];

    // Card 1: installed vs latest at a glance, with the current status.
    NSTextField *versionTitle = [self label:@"Version" size:13 bold:YES];
    self.currentVersionLabel = [self label:@"Installed version: ?" size:15 bold:YES];
    self.latestVersionLabel = [self label:@"Latest version: not checked" size:13 bold:NO];
    self.updateStatusLabel = [self label:@"Not checked yet — press Check for updates." size:13 bold:YES];
    self.updateStatusLabel.maximumNumberOfLines = 0;
    self.updateStatusKind = @"idle";
    self.lastCheckedLabel = [self label:@"Last checked: never" size:11 bold:NO];
    NSView *versionCard = [self updatesCardWithViews:@[
        versionTitle, self.currentVersionLabel, self.latestVersionLabel,
        self.updateStatusLabel, self.lastCheckedLabel
    ]];

    // Card 2: readable release-notes summary.
    NSTextField *notesTitle = [self label:@"Release notes" size:13 bold:YES];
    self.releaseNotesLabel = [self label:@"Not checked yet. Press Check for updates to see what's new." size:12 bold:NO];
    self.releaseNotesLabel.maximumNumberOfLines = 0;
    NSButton *notes = [self button:@"Open release notes" action:@selector(openReleaseNotes)];
    NSView *notesCard = [self updatesCardWithViews:@[notesTitle, self.releaseNotesLabel, notes]];

    // Card 3: what automatic updating does, unambiguously.
    NSTextField *autoTitle = [self label:@"Automatic updates" size:13 bold:YES];
    self.autoUpdateButton = [[MacSideButton alloc] init];
    self.autoUpdateButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.autoUpdateButton.title = @"Update automatically when MacSide opens";
    self.autoUpdateButton.buttonType = NSButtonTypeSwitch;
    self.autoUpdateButton.target = self;
    self.autoUpdateButton.action = @selector(toggleAutoUpdate);
    self.autoUpdateButton.state = [[NSUserDefaults standardUserDefaults] boolForKey:@"MacSideAutoUpdate"] ? NSControlStateValueOn : NSControlStateValueOff;
    self.autoUpdateDetailLabel = [self label:@"" size:12 bold:NO];
    self.autoUpdateDetailLabel.maximumNumberOfLines = 0;
    [self refreshAutoUpdateDetail];
    NSTextField *integrityNote = [self label:@"Downloads are verified against the release's SHA256SUMS checksum before anything is installed; a mismatch refuses the update. Your devices and tokens always stay on this Mac." size:12 bold:NO];
    integrityNote.maximumNumberOfLines = 0;
    NSView *autoCard = [self updatesCardWithViews:@[
        autoTitle, self.autoUpdateButton, self.autoUpdateDetailLabel, integrityNote
    ]];

    // Primary actions.
    self.checkUpdateButton = [self button:@"Check for updates" action:@selector(checkForUpdates)];
    self.installUpdateButton = [self button:@"Install update" action:@selector(installUpdateButtonPressed)];
    self.installUpdateButton.enabled = NO;
    NSStackView *buttons = [NSStackView stackViewWithViews:@[self.checkUpdateButton, self.installUpdateButton]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.alignment = NSLayoutAttributeCenterY;
    buttons.spacing = 10;
    [self markWrappableRow:buttons];

    // Update log as an intentional sunken panel.
    NSTextField *logLabel = [self label:@"Update log" size:12 bold:YES];
    self.updateLogView = [self textView:@"" editable:NO];
    NSScrollView *logScroll = [self scrollForTextView:self.updateLogView];
    logScroll.identifier = MacSideLogPanelIdentifier;
    [logScroll.heightAnchor constraintGreaterThanOrEqualToConstant:240].active = YES;

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        versionCard, notesCard, autoCard, buttons, logLabel, logScroll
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
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-16]
    ]];
    // The outer stack is leading-aligned, so cards would otherwise hug their
    // content width; stretch them (and the log panel) to the full row width.
    for (NSView *fullWidthView in @[versionCard, notesCard, autoCard, logScroll]) {
        [fullWidthView.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }
    return [self scrollableTabView:view];
}

@end
