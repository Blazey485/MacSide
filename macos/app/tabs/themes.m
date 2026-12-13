// themes.m — Themes tab view, theme palettes, applyMacTheme, theme
// swatches/cards, and the theme definition accessors.
#import "../appdelegate.h"

// Theme definitions: single definition site for the palette order, the
// palette dictionary, and the swatch image cache. +initialize (in app.m)
// calls MacSideLoadThemeDefinitions() to preserve the original timing, and
// the accessors below load lazily if they are ever reached first.
static NSArray<NSString *> *MacSideThemeOrder;
static NSDictionary<NSString *, NSDictionary *> *MacSideThemes;
static NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCache;

void MacSideLoadThemeDefinitions(void) {
    if (MacSideThemes) {
        return;
    }
    MacSideThemeOrder = @[
        @"standard", @"oled", @"contrast", @"ocean", @"sunset", @"forest",
        @"violet", @"dracula", @"nord", @"solarized", @"gruvbox",
        @"catppuccin", @"tokyonight", @"light"
    ];
    MacSideThemes = @{
        @"standard": @{
            @"label": @"Standard", @"dark": @YES,
            @"bg": @"#111820", @"surface": @"#1a232f", @"control": @"#24344a",
            @"accent": @"#6ee7b7", @"text": @"#e9f0f8", @"muted": @"#94a8bd",
            @"line": @"#4d6f96"
        },
        @"oled": @{
            @"label": @"OLED", @"dark": @YES,
            @"bg": @"#000000", @"surface": @"#0a0d0b", @"control": @"#1a201d",
            @"accent": @"#66ffc2", @"text": @"#f2fff9", @"muted": @"#8aa398",
            @"line": @"#557a68"
        },
        @"contrast": @{
            @"label": @"Contrast", @"dark": @YES,
            @"bg": @"#000000", @"surface": @"#0a0a02", @"control": @"#1f1f00",
            @"accent": @"#ffff4d", @"text": @"#ffffff", @"muted": @"#e6e6e6",
            @"line": @"#8a8a00"
        },
        @"ocean": @{
            @"label": @"Ocean", @"dark": @YES,
            @"bg": @"#07111c", @"surface": @"#0e2336", @"control": @"#173d5c",
            @"accent": @"#55c9ff", @"text": @"#e7f6ff", @"muted": @"#8fb7d4",
            @"line": @"#3d739e"
        },
        @"sunset": @{
            @"label": @"Sunset", @"dark": @YES,
            @"bg": @"#1a0d13", @"surface": @"#2d1723", @"control": @"#4a2436",
            @"accent": @"#ffa46b", @"text": @"#fff0e8", @"muted": @"#d9a9b2",
            @"line": @"#8a5a70"
        },
        @"forest": @{
            @"label": @"Forest", @"dark": @YES,
            @"bg": @"#08150f", @"surface": @"#11281c", @"control": @"#1b3f2a",
            @"accent": @"#8ee58f", @"text": @"#eaffea", @"muted": @"#9fcaab",
            @"line": @"#478156"
        },
        @"violet": @{
            @"label": @"Violet", @"dark": @YES,
            @"bg": @"#120c26", @"surface": @"#1f1845", @"control": @"#2f2364",
            @"accent": @"#a78bfa", @"text": @"#ece9ff", @"muted": @"#a79fd1",
            @"line": @"#6658ad"
        },
        @"dracula": @{
            @"label": @"Dracula", @"dark": @YES,
            @"bg": @"#262733", @"surface": @"#343746", @"control": @"#44475e",
            @"accent": @"#ff79c6", @"text": @"#f2f2f2", @"muted": @"#b8b9c9",
            @"line": @"#7583b8"
        },
        @"nord": @{
            @"label": @"Nord", @"dark": @YES,
            @"bg": @"#2e3440", @"surface": @"#3b4252", @"control": @"#434c5e",
            @"accent": @"#88c0d0", @"text": @"#eceff4", @"muted": @"#c6d2e4",
            @"line": @"#7587a3"
        },
        @"solarized": @{
            @"label": @"Solarized", @"dark": @YES,
            @"bg": @"#002b36", @"surface": @"#073642", @"control": @"#0d4457",
            @"accent": @"#268bd2", @"text": @"#b3c9cd", @"muted": @"#a7b8b8",
            @"line": @"#1d7f9c"
        },
        @"gruvbox": @{
            @"label": @"Gruvbox", @"dark": @YES,
            @"bg": @"#282828", @"surface": @"#32302f", @"control": @"#443f3a",
            @"accent": @"#fabd2f", @"text": @"#ebdbb2", @"muted": @"#bdae93",
            @"line": @"#8a7a68"
        },
        @"catppuccin": @{
            @"label": @"Catppuccin", @"dark": @YES,
            @"bg": @"#1e1e2e", @"surface": @"#313244", @"control": @"#45475a",
            @"accent": @"#cba6f7", @"text": @"#cdd6f4", @"muted": @"#bcc3da",
            @"line": @"#7d839e"
        },
        @"tokyonight": @{
            @"label": @"Tokyo Night", @"dark": @YES,
            @"bg": @"#1a1b26", @"surface": @"#24283b", @"control": @"#2f334d",
            @"accent": @"#7aa2f7", @"text": @"#c0caf5", @"muted": @"#9aa5ce",
            @"line": @"#6b739c"
        },
        // A light palette. It forces the Aqua appearance (see applyMacTheme)
        // so system-colored surfaces (tab strip, table cells, guide text,
        // placeholders) stay legible instead of flipping with a dark system.
        @"light": @{
            @"label": @"Light (for weirdos)", @"dark": @NO,
            @"bg": @"#f2f4f7", @"surface": @"#ffffff", @"control": @"#e6ebf2",
            @"accent": @"#0a7d5a", @"text": @"#14202c", @"muted": @"#5b6b7c",
            @"line": @"#93a9bf"
        }
    };
    MacSideSwatchCache = [NSMutableDictionary dictionary];
}

NSArray<NSString *> *MacSideThemeOrderList(void) {
    MacSideLoadThemeDefinitions();
    return MacSideThemeOrder;
}

NSDictionary<NSString *, NSDictionary *> *MacSideThemesDictionary(void) {
    MacSideLoadThemeDefinitions();
    return MacSideThemes;
}

NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCacheDictionary(void) {
    MacSideLoadThemeDefinitions();
    return MacSideSwatchCache;
}

@implementation MacSideAppDelegate (Themes)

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

@end
