// controls.m — shared controls
// widget classes (MacSideButton, MacSidePopUpButton, MacSideDropButton,
// MacSideFlippedView), label/button/text-field/text-view factories, the
// scrollable-tab wrapper, in-app notices/alerts, and log
// append/redaction helpers.

#import "appdelegate.h"

// Buttons and pickers show a pointing hand on hover so it is obvious they are
// clickable, including the borderless theme cards.

@implementation MacSideButton
// Let the first click on an inactive window both activate it and press the
// control instead of being swallowed as a focus-only click.
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (void)resetCursorRects {
    [super resetCursorRects];
    if (self.isEnabled) {
        [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
    }
}

// Button labels are white on the dark control backgrounds regardless of
// accent tinting or the current appearance; the light theme overrides via
// macSideTitleColor (set from the palette in applyThemeToView:).
- (void)setTitle:(NSString *)title {
    [super setTitle:title ?: @""];
    [self refreshWhiteTitle];
}

- (void)setFont:(NSFont *)font {
    [super setFont:font];
    [self refreshWhiteTitle];
}

- (void)setMacSideTitleColor:(NSColor *)color {
    _macSideTitleColor = color;
    [self refreshWhiteTitle];
}

- (void)setMacSideDisabledTitleColor:(NSColor *)color {
    _macSideDisabledTitleColor = color;
    [self refreshWhiteTitle];
}

// An attributed title overrides AppKit's automatic disabled dimming, leaving
// disabled buttons with full-strength white (or palette) titles — invisible
// on the light theme's pale bezels. Use the system disabled text color while
// disabled so the control still reads as a (greyed-out) button.
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    [self refreshWhiteTitle];
}

- (void)refreshWhiteTitle {
    NSString *title = [super title] ?: @"";
    NSFont *font = [super font] ?: [NSFont preferredFontForTextStyle:NSFontTextStyleBody options:@{}];
    NSColor *color = self.isEnabled
        ? (self.macSideTitleColor ?: [NSColor whiteColor])
        : (self.macSideDisabledTitleColor ?: [NSColor disabledControlTextColor]);
    NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:title attributes:@{
        NSForegroundColorAttributeName: color,
        NSFontAttributeName: font
    }];
    [super setAttributedTitle:attributed];
}
@end

// Flipped container used as the document view of tab scroll views. With a
// flipped document, Auto Layout growth adds content downward from a stable
// origin at (0, 0), so the scroll-to-top on tab selection cannot strand the
// first rows above the viewport (the clipped-top bug with unflipped docs).

@implementation MacSideFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

@implementation MacSidePopUpButton
- (BOOL)acceptsFirstMouse:(NSEvent *)event {
    (void)event;
    return YES;
}

- (void)resetCursorRects {
    [super resetCursorRects];
    if (self.isEnabled) {
        [self addCursorRect:self.bounds cursor:[NSCursor pointingHandCursor]];
    }
}
@end

@implementation MacSideDropButton

- (instancetype)initWithFrame:(NSRect)frameRect {
    self = [super initWithFrame:frameRect];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    self = [super initWithCoder:coder];
    if (self) {
        [self registerForDraggedTypes:@[NSPasteboardTypeFileURL]];
    }
    return self;
}

- (NSDragOperation)draggingEntered:(id<NSDraggingInfo>)sender {
    if (!self.isEnabled || !self.dropHandler) {
        return NSDragOperationNone;
    }
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    return urls.count > 0 ? NSDragOperationCopy : NSDragOperationNone;
}

- (BOOL)performDragOperation:(id<NSDraggingInfo>)sender {
    if (!self.dropHandler) {
        return NO;
    }
    NSPasteboard *pb = [sender draggingPasteboard];
    NSArray<NSURL *> *urls = [pb readObjectsForClasses:@[[NSURL class]]
                                               options:@{NSPasteboardURLReadingFileURLsOnlyKey: @YES}];
    if (urls.count == 0) {
        return NO;
    }
    self.dropHandler(urls);
    return YES;
}

@end

@implementation MacSideAppDelegate (Controls)

// Use Dynamic Type's preferred fonts rather than fixed point sizes. The size
// argument is a floor so a tiny system setting never makes controls unreadable.
- (NSFont *)fontForSize:(CGFloat)size bold:(BOOL)bold {
    NSString *style = NSFontTextStyleBody;
    if (size <= 11) {
        style = NSFontTextStyleCaption2;
    } else if (size <= 12) {
        style = NSFontTextStyleCaption1;
    } else if (size >= 16) {
        style = NSFontTextStyleHeadline;
    }
    NSFont *font = [NSFont preferredFontForTextStyle:style options:@{}] ?: [NSFont systemFontOfSize:size];
    if (font.pointSize < size) {
        font = [font fontWithSize:size];
    }
    if (bold) {
        font = [[NSFontManager sharedFontManager] convertFont:font toHaveTrait:NSBoldFontMask];
    }
    return font;
}

- (NSTextField *)label:(NSString *)text size:(CGFloat)size bold:(BOOL)bold {
    NSTextField *label = [[NSTextField alloc] init];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.stringValue = NSLocalizedString(text ?: @"", nil);
    label.bordered = NO;
    label.drawsBackground = NO;
    label.editable = NO;
    label.selectable = YES;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    // Keep long explanations wrapping inside the control center.
    label.preferredMaxLayoutWidth = 380;
    label.font = [self fontForSize:size bold:bold];
    [label setAccessibilityLabel:label.stringValue];
    return label;
}

- (NSTextField *)field:(NSString *)text {
    NSTextField *field = [[NSTextField alloc] init];
    field.translatesAutoresizingMaskIntoConstraints = NO;
    field.stringValue = NSLocalizedString(text ?: @"", nil);
    field.editable = NO;
    field.selectable = YES;
    field.font = [self fontForSize:13 bold:NO];
    return field;
}

- (NSButton *)button:(NSString *)title action:(SEL)action {
    NSButton *button = [[MacSideButton alloc] init];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.title = NSLocalizedString(title ?: @"", nil);
    button.bezelStyle = NSBezelStyleRounded;
    button.target = self;
    button.action = action;
    button.font = [self fontForSize:13 bold:NO];
    [button setAccessibilityLabel:NSLocalizedString(title ?: @"", nil)];
    return button;
}

// Destructive actions use a red push button so they stand out from normal controls.
- (NSButton *)redButton:(NSString *)title action:(SEL)action {
    NSButton *button = [self button:title action:action];
    if (@available(macOS 11.0, *)) {
        button.bezelColor = [NSColor systemRedColor];
    }
    return button;
}

// In-app notice card. It replaces system popups for helper results so nothing
// appears outside the control center window.
- (void)ensureInAppNotice {
    if (self.noticeView || !self.window) {
        return;
    }
    NSView *card = [[NSView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 10;
    card.layer.borderWidth = 1;

    NSTextField *title = [self label:@"" size:14 bold:YES];
    NSTextField *message = [self label:@"" size:12 bold:NO];
    message.preferredMaxLayoutWidth = 340;
    NSButton *ok = [self button:@"OK" action:@selector(dismissInAppNotice)];
    card.accessibilityLabel = @"MacSide notice";
    title.accessibilityLabel = @"Notice title";
    message.accessibilityLabel = @"Notice message";
    [ok setKeyEquivalent:@"\r"];

    [card addSubview:title];
    [card addSubview:message];
    [card addSubview:ok];
    [NSLayoutConstraint activateConstraints:@[
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [message.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:6],
        [message.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [message.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [ok.topAnchor constraintEqualToAnchor:message.bottomAnchor constant:12],
        [ok.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [ok.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
        [ok.widthAnchor constraintEqualToConstant:64]
    ]];

    NSView *content = self.window.contentView;
    [content addSubview:card];
    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:content.centerXAnchor],
        [card.widthAnchor constraintLessThanOrEqualToAnchor:content.widthAnchor constant:-40],
        [card.widthAnchor constraintGreaterThanOrEqualToConstant:280],
        [card.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-64]
    ]];
    card.hidden = YES;

    self.noticeView = card;
    self.noticeTitle = title;
    self.noticeMessage = message;
    NSDictionary *palette = MacSideThemesDictionary()[[self savedMacTheme]] ?: MacSideThemesDictionary()[@"standard"];
    [self applyNoticeTheme:palette];
}

- (void)applyNoticeTheme:(NSDictionary *)palette {
    if (!self.noticeView) {
        return;
    }
    self.noticeView.layer.backgroundColor = [self themeCGColor:@"control" palette:palette];
    self.noticeView.layer.borderColor = [self themeCGColor:@"line" palette:palette];
    self.noticeTitle.textColor = [self themeColor:@"text" palette:palette];
    self.noticeMessage.textColor = [self themeColor:@"muted" palette:palette];
}

- (void)showInAppNoticeTitle:(NSString *)title message:(NSString *)message {
    [self ensureInAppNotice];
    if (!self.noticeView) {
        return;
    }
    self.noticeTitle.stringValue = title ?: @"";
    self.noticeMessage.stringValue = message ?: @"";
    // Bring the card in front of tab content and the guide overlay.
    [self.noticeView.superview addSubview:self.noticeView];
    self.noticeView.hidden = NO;
}

- (void)dismissInAppNotice {
    self.noticeView.hidden = YES;
}

- (NSTextView *)textView:(NSString *)text editable:(BOOL)editable {
    NSTextView *view = [[NSTextView alloc] init];
    view.translatesAutoresizingMaskIntoConstraints = NO;
    view.editable = editable;
    view.selectable = YES;
    view.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    view.string = text ?: @"";
    // Long command lines must wrap instead of forcing the window wider.
    view.textContainer.widthTracksTextView = YES;
    return view;
}

- (NSScrollView *)scrollForTextView:(NSTextView *)textView {
    NSScrollView *scroll = [[NSScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.hasVerticalScroller = YES;
    scroll.hasHorizontalScroller = NO;
    scroll.horizontalScrollElasticity = NSScrollElasticityNone;
    scroll.borderType = NSBezelBorder;
    scroll.documentView = textView;
    return scroll;
}

// Horizontal rows collapse into a vertical list when the window is narrow.
- (void)markWrappableRow:(NSStackView *)stack {
    stack.identifier = MacSideWrappableRowIdentifier;
}

// Wrapping labels must not impose their unwrapped width on the tab.
- (void)constrainLabelsToContentWidth:(NSView *)view content:(NSView *)content {
    for (NSView *child in view.subviews) {
        if ([child isKindOfClass:[NSTextField class]]) {
            [child.widthAnchor constraintLessThanOrEqualToAnchor:content.widthAnchor constant:-32].active = YES;
        }
        [self constrainLabelsToContentWidth:child content:content];
    }
}

// Tab content scrolls instead of compressing labels when the window is short.
// The caller's content view is wrapped in a flipped container used as the
// scroll document view: growth then extends downward from origin (0, 0), so
// selecting the tab always shows the top instead of stranding the first
// rows above the clip view (the clipped-at-top bug with unflipped docs).
- (NSScrollView *)scrollableTabView:(NSView *)content {
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self constrainLabelsToContentWidth:content content:content];
    MacSideFlippedView *flipped = [[MacSideFlippedView alloc] init];
    flipped.translatesAutoresizingMaskIntoConstraints = NO;
    [flipped addSubview:content];
    NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 460, 360)];
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    scroll.hasVerticalScroller = YES;
    scroll.drawsBackground = NO;
    scroll.documentView = flipped;
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:flipped.topAnchor],
        [content.leadingAnchor constraintEqualToAnchor:flipped.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:flipped.trailingAnchor],
        [content.bottomAnchor constraintEqualToAnchor:flipped.bottomAnchor],
        [flipped.widthAnchor constraintEqualToAnchor:scroll.widthAnchor],
        [flipped.heightAnchor constraintGreaterThanOrEqualToAnchor:scroll.heightAnchor]
    ]];
    return scroll;
}

// Server output can contain setup URLs or a token printed by a helper. Never
// let a secret reach the visible log, even if a script prints it verbatim.
- (NSString *)redactedLogString:(NSString *)string {
    NSString *result = string ?: @"";
    NSString *token = [self tokenFromFile] ?: self.cachedToken;
    if (token.length) {
        result = [result stringByReplacingOccurrencesOfString:[NSString stringWithFormat:@"#t=%@", token]
                                                   withString:@"#t=••••••••"];
        result = [result stringByReplacingOccurrencesOfString:token withString:@"[redacted token]"];
    }
    NSRegularExpression *fragment = [NSRegularExpression regularExpressionWithPattern:@"#[tp]=[A-Za-z0-9._~+/-]+"
                                                                             options:0 error:nil];
    result = [fragment stringByReplacingMatchesInString:result options:0
                                                 range:NSMakeRange(0, result.length)
                                          withTemplate:@"#p=••••••••"];
    return result;
}

- (void)appendTextView:(NSTextView *)view string:(NSString *)string {
    if (!view || !string) {
        return;
    }
    NSTextStorage *storage = view.textStorage;
    [storage appendAttributedString:[[NSAttributedString alloc] initWithString:[self redactedLogString:string]]];
    // Cap retained output so a chatty server cannot grow the log forever.
    if (storage.length > 200000) {
        [storage deleteCharactersInRange:NSMakeRange(0, storage.length - 160000)];
    }
    if (view == self.logView && !self.logFollowTail) {
        return;
    }
    [view scrollToEndOfDocument:nil];
}

// Route server log lines through here: the window (and its log view) is
// built on first open, so lines that arrive earlier are kept in a buffer
// instead of being dropped, and ensureControlCenterWindow replays them.
- (void)appendServerLog:(NSString *)string {
    if (!string) {
        return;
    }
    if (self.logView) {
        [self appendTextView:self.logView string:string];
        return;
    }
    if (!self.serverLogBuffer) {
        self.serverLogBuffer = [NSMutableString string];
    }
    [self.serverLogBuffer appendString:[self redactedLogString:string]];
    // Mirror the view's cap so a chatty server cannot grow it forever.
    if (self.serverLogBuffer.length > 200000) {
        [self.serverLogBuffer deleteCharactersInRange:NSMakeRange(0, self.serverLogBuffer.length - 160000)];
    }
}

- (void)clearServerLog {
    [self setTextView:self.logView string:@""];
    [self announceStatus:@"Server log cleared"];
}

- (void)copyServerLog {
    [self copyString:self.logView.string ?: @""];
}

- (void)toggleLogFollow:(NSButton *)sender {
    self.logFollowTail = !self.logFollowTail;
    sender.title = self.logFollowTail ? @"Following tail" : @"Follow tail";
    if (self.logFollowTail) {
        [self.logView scrollToEndOfDocument:nil];
    }
}

- (void)setTextView:(NSTextView *)view string:(NSString *)string {
    if (!view) {
        return;
    }
    view.string = string ?: @"";
    [view setNeedsDisplay:YES];
    // Keep the view at the top instead of jumping to the bottom.
    [view scrollToBeginningOfDocument:nil];
}

- (void)announceStatus:(NSString *)message {
    if (!message.length) {
        return;
    }
    self.deviceStatus.stringValue = message;
    NSAccessibilityPostNotificationWithUserInfo(NSApp,
        NSAccessibilityAnnouncementRequestedNotification,
        @{ NSAccessibilityAnnouncementKey: message,
           NSAccessibilityPriorityKey: @(NSAccessibilityPriorityMedium) });
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if ([weakSelf.deviceStatus.stringValue isEqualToString:message]) {
            weakSelf.deviceStatus.stringValue = @"";
        }
    });
}

- (BOOL)confirm:(NSString *)title message:(NSString *)message ok:(NSString *)ok {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:ok];
    [alert addButtonWithTitle:@"Cancel"];
    return [self runModalAlert:alert] == NSAlertFirstButtonReturn;
}

- (NSModalResponse)runModalAlert:(NSAlert *)alert {
    // Never stack a second app-modal alert on top of the first (e.g. a
    // pairing prompt or a Wi-Fi alert firing while a confirmation is up):
    // the user then sees one alert while the other traps every click and
    // Cmd+Q, which reads as a frozen app. Safe default: act as Cancel;
    // showAlert callers ignore the return value and the underlying state
    // (server auto-start, logs) has already happened before the alert.
    if (self.modalAlertVisible) {
        return NSAlertSecondButtonReturn;
    }
    self.modalAlertVisible = YES;
    BOOL devicesTimerWasRunning = self.devicesRefreshTimer != nil;
    BOOL pairTimerWasRunning = self.pairRequestTimer != nil;
    [self stopDevicesRefreshTimer];
    [self stopPairRequestWatcher];
    // Popovers float above normal windows; if one is open while a modal alert
    // runs, the alert can be hidden behind it. Close it first.
    if (self.popover && self.popover.isShown) {
        [self.popover close];
    }
    [NSApp activateIgnoringOtherApps:YES];
    if (self.window) {
        [self.window makeKeyAndOrderFront:nil];
    }
    NSModalResponse response = [alert runModal];
    self.modalAlertVisible = NO;
    if (pairTimerWasRunning) {
        [self startPairRequestWatcher];
    }
    if (devicesTimerWasRunning && self.window.isVisible) {
        // Also reloads devices, so anything a timer would have shown during
        // the modal appears now that the modal is gone.
        [self refreshTabContent];
    }
    return response;
}

- (void)showAlert:(NSString *)title message:(NSString *)message {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = title;
    alert.informativeText = message;
    [alert addButtonWithTitle:@"OK"];
    [self runModalAlert:alert];
}

@end
