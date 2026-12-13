// helpers.m — Helpers tab
// Helpers tab view and install/uninstall addons actions.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (Helpers)

- (NSString *)shellQuote:(NSString *)value {
    NSString *escaped = [value stringByReplacingOccurrencesOfString:@"'" withString:@"'\\''"];
    return [NSString stringWithFormat:@"'%@'", escaped];
}

- (NSString *)helperCommandPrefix {
    // Keep the original fixed helper PATH; quoting it only removes any shell
    // parsing ambiguity without changing which binaries are found.
    NSString *brewPaths = @"/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/local/sbin:/usr/bin:/bin:/usr/sbin:/sbin";
    return [NSString stringWithFormat:@"export PATH=%@;", [self shellQuote:brewPaths]];
}

// The Helpers tab only exposes two actions: install and uninstall addons.
// Their progress and results stay inside the window as a notice card.
- (void)installAddons {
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
                   [strongSelf announceStatus:status == 0 ? @"Addons installed" : @"Addon install failed"];
               }];
}

- (void)uninstallAddons {
    self.installAddonsButton.enabled = NO;
    self.uninstallAddonsButton.enabled = NO;
    [self showInAppNoticeTitle:@"Uninstalling addons…"
                       message:@"Removing MacSide's optional Homebrew packages."];
    NSString *command = [NSString stringWithFormat:
        @"%@ if ! command -v brew >/dev/null 2>&1; then "
        @"echo 'Homebrew is not installed.'; exit 1; fi; "
        @"for pkg in blueutil switchaudio-osx qrencode; do "
        @"if brew list --formula \"$pkg\" >/dev/null 2>&1; then "
        @"brew uninstall --ignore-dependencies \"$pkg\" || exit 1; "
        @"fi; done; echo 'MacSide addons uninstalled.'",
        [self helperCommandPrefix]];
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
                       ? @"The optional addons were removed." : @"Homebrew could not remove the addons.");
                   [strongSelf showInAppNoticeTitle:status == 0 ? @"Addons uninstalled" : @"Addon uninstall failed"
                                            message:detail];
                   [strongSelf announceStatus:status == 0 ? @"Addons uninstalled" : @"Addon uninstall failed"];
               }];
}

- (NSView *)helpersTabView {
    NSView *view = [[NSView alloc] init];

    self.installAddonsButton = [self button:@"Install addons" action:@selector(installAddons)];
    self.uninstallAddonsButton = [self button:@"Uninstall addons" action:@selector(uninstallAddons)];
    NSStackView *stack = [NSStackView stackViewWithViews:@[self.installAddonsButton, self.uninstallAddonsButton]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 12;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:20],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16]
    ]];
    return [self scrollableTabView:view];
}

@end
