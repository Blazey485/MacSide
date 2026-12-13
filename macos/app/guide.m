// guide.m — Guide
// guide content/text, show/dismiss guide overlay, and the guide overlay view.

#import "appdelegate.h"

@implementation MacSideAppDelegate (Guide)

- (NSAttributedString *)guideAttributedString {
    NSMutableAttributedString *text = [[NSMutableAttributedString alloc] init];
    NSDictionary *titleStyle = @{
        NSFontAttributeName: [NSFont systemFontOfSize:20 weight:NSFontWeightBold],
        NSForegroundColorAttributeName: [NSColor labelColor]
    };
    NSDictionary *headingStyle = @{
        NSFontAttributeName: [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
        NSForegroundColorAttributeName: [NSColor labelColor]
    };
    NSDictionary *bodyStyle = @{
        NSFontAttributeName: [NSFont systemFontOfSize:13],
        NSForegroundColorAttributeName: [NSColor secondaryLabelColor]
    };
    [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"MacSide quick guide\n\n" attributes:titleStyle]];

    NSArray *sections = @[
        @{@"h": @"1. Start the server",
          @"b": @"Click the MacSide icon in the menu bar and open the control center. Set a port (default 47829) and press Start. The Server tab shows live status and output. If you only want it on trusted networks, use Auto-start on safe Wi-Fi instead."},
        @{@"h": @"2. Pair your phone",
          @"b": @"Join the same trusted Wi-Fi on both devices. Open the setup URL or scan the QR code in the Server tab with the phone camera. The QR link carries the master token, so the phone stores it automatically. Approve the new device in the Devices tab if it does not appear as approved already."},
        @{@"h": @"3. Master token and QR",
          @"b": @"The master token is hidden by default. Use Reveal to see it or Copy token to copy it. Change QR & master token generates a new token and QR code, restarts a running server, and requires every phone to scan the new QR code. Keep the token private."},
        @{@"h": @"4. Permissions",
          @"b": @"Use the Permissions tab to grant Screen Recording, Accessibility, Automation, Bluetooth, and Location one at a time. macOS prompts can appear behind the control center window — if you do not see a prompt, move the window aside and look behind it. Live checkmarks show what is granted."},
        @{@"h": @"5. Optional addons",
          @"b": @"Addons add Bluetooth switching, audio output switching, and QR in the terminal. In the Helpers tab, Install addons installs them from the bundled Brewfile and Uninstall addons removes them. Homebrew is required."},
        @{@"h": @"6. Safe Wi-Fi auto-start",
          @"b": @"In the Wi-Fi tab, mark your trusted networks safe and enable Auto-start on safe Wi-Fi. The server starts when you join a safe network. A manual Stop is respected until the network changes."},
        @{@"h": @"7. Themes and updates",
          @"b": @"Themes changes this Mac app's colors and the default color for phones that have not picked one. Updates shows the current and latest version, with an optional automatic update setting."},
        @{@"h": @"8. Stay safe",
          @"b": @"Use MacSide only on a trusted LAN. Terminal commands require the master token and their text is never logged. Quit & reopen cleanly restarts the app if a change needs a fresh start."}
    ];
    for (NSDictionary *section in sections) {
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:[section[@"h"] stringByAppendingString:@"\n"] attributes:headingStyle]];
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:[section[@"b"] stringByAppendingString:@"\n\n"] attributes:bodyStyle]];
    }
    return text;
}

// The guide is an in-app overlay, not a tab, so it has no tab-bar button.
// The bottom Guide button toggles it and returns to the previous tab.
- (void)showGuideTab {
    [self openControlCenter];
    [self dismissInAppNotice];
    if (!self.guideView) {
        self.guideView = [self guideTabView];
        self.guideView.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
        [self.tabs addSubview:self.guideView];
        self.guideView.hidden = YES;
        NSDictionary *palette = MacSideThemesDictionary()[[self savedMacTheme]] ?: MacSideThemesDictionary()[@"standard"];
        self.guideView.wantsLayer = YES;
        self.guideView.layer.backgroundColor = [self themeCGColor:@"surface" palette:palette];
        [self applyThemeToView:self.guideView palette:palette];
        [self.guideTextView.textStorage setAttributedString:[self guideAttributedString]];
    }
    NSRect bounds = self.tabs.bounds;
    self.guideView.frame = NSMakeRect(10, 33,
                                      MAX(1.0, NSWidth(bounds) - 20.0),
                                      MAX(1.0, NSHeight(bounds) - 43.0));
    if (!self.guideView.hidden) {
        [self dismissGuide];
        return;
    }
    self.guideReturnTabItem = self.tabs.selectedTabViewItem;
    self.guideView.hidden = NO;
}

- (void)dismissGuide {
    self.guideView.hidden = YES;
    if (self.guideReturnTabItem) {
        [self.tabs selectTabViewItem:self.guideReturnTabItem];
    }
    [self.window makeFirstResponder:nil];
}

- (NSView *)guideTabView {
    NSView *view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 460, 360)];

    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:view.bounds];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.drawsBackground = NO;

    NSTextView *text = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 460, 360)];
    text.autoresizingMask = NSViewWidthSizable;
    text.editable = NO;
    text.selectable = YES;
    text.font = [NSFont systemFontOfSize:13];
    text.textContainerInset = NSMakeSize(8, 8);
    [text.textStorage setAttributedString:[self guideAttributedString]];
    self.guideTextView = text;
    scroll.documentView = text;

    NSButton *done = [self button:@"Done" action:@selector(dismissGuide)];
    [done setKeyEquivalent:@"\r"];
    [view addSubview:done];
    [NSLayoutConstraint activateConstraints:@[
        [done.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-12],
        [done.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-8],
        [done.widthAnchor constraintGreaterThanOrEqualToConstant:72]
    ]];
    return view;
}

@end
