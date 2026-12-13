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

// Native MacSide control panel. The Python server and all project files live
// inside this app bundle under Resources/MacSide. User state lives in
// ~/Library/Application Support/MacSide/state so updates never erase it.

static NSString *const MacSideMacThemeDefaultsKey = @"MacSideTheme";
static NSString *const MacSidePhoneThemeDefaultsKey = @"MacSidePhoneTheme";
static NSString *const MacSideSafeNetworksKey = @"MacSideSafeNetworks";
static NSString *const MacSideAutoStartSafeWiFiKey = @"MacSideAutoStartSafeWiFi";
static NSString *const MacSideAutomationGrantedKey = @"MacSideAutomationGranted";
static NSString *const MacSideLocationGrantedKey = @"MacSideLocationGranted";
static NSString *const MacSideBluetoothGrantedKey = @"MacSideBluetoothGranted";
// Views tagged with this identifier are themed as raised cards (see
// applyThemeToView:): control background, line border, rounded corners.
static NSString *const MacSideCardIdentifier = @"MacSideCard";
// Scroll views tagged with this identifier are themed as sunken log panels.
static NSString *const MacSideLogPanelIdentifier = @"MacSideLogPanel";
// Rows tagged with this identifier switch to a vertical layout at narrow widths.
static NSString *const MacSideWrappableRowIdentifier = @"MacSideWrappableRow";
static NSArray<NSString *> *MacSideThemeOrder;
static NSDictionary<NSString *, NSDictionary *> *MacSideThemes;
static NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCache;

// Buttons and pickers show a pointing hand on hover so it is obvious they are
// clickable, including the borderless theme cards.
@interface MacSideButton : NSButton
// Title colors set by the theme walk: white on dark control backgrounds, the
// palette text color on the light theme (white on its pale control color
// would be invisible); disabled buttons use the palette muted color so they
// stay readable instead of ghosting out. Defaults before any theme applies.
@property (nonatomic, strong) NSColor *macSideTitleColor;
@property (nonatomic, strong) NSColor *macSideDisabledTitleColor;
@end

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
@interface MacSideFlippedView : NSView
@end

@implementation MacSideFlippedView
- (BOOL)isFlipped {
    return YES;
}
@end

@interface MacSidePopUpButton : NSPopUpButton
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

@interface MacSideDropButton : MacSideButton <NSDraggingDestination>
@property (nonatomic, copy) void (^dropHandler)(NSArray<NSURL *> *urls);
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

@interface MacSideAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTabViewDelegate, NSTableViewDataSource, NSTableViewDelegate, NSControlTextEditingDelegate, NSTextFieldDelegate, NSPopoverDelegate>

@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) NSTabView *tabs;
@property (nonatomic) BOOL clampingWindowFrame;
@property (nonatomic) BOOL didInitialClamp;

@property (nonatomic, strong) NSTextField *headerStatus;
@property (nonatomic, strong) NSTextField *portField;
@property (nonatomic, strong) NSButton *startButton;
@property (nonatomic, strong) NSButton *stopButton;
@property (nonatomic) BOOL serverStarting;

@property (nonatomic, strong) NSTextField *serverStatus;
@property (nonatomic, strong) NSTextField *serverStatusDetail;
@property (nonatomic, strong) NSTextField *setupURLField;
@property (nonatomic, strong) NSTextField *tokenField;
@property (nonatomic, strong) NSButton *revealButton;
@property (nonatomic, strong) NSImageView *qrView;
@property (nonatomic, strong) NSTextView *logView;
@property (nonatomic) BOOL logFollowTail;
@property (nonatomic, strong) NSButton *logFollowButton;
// Server output can arrive before the window (and its log view) is built on
// first open; this keeps the missed lines so the log can start out full.
@property (nonatomic, strong) NSMutableString *serverLogBuffer;

@property (nonatomic, strong) NSTableView *deviceTable;
@property (nonatomic, strong) NSButton *approveDeviceButton;
@property (nonatomic, strong) NSButton *removeDeviceButton;
@property (nonatomic, strong) NSPopUpButton *deviceStatusPopup;
@property (nonatomic, strong) NSTextField *deviceStatus;
@property (nonatomic, strong) NSTextField *deviceEmptyLabel;
@property (nonatomic, strong) NSArray *devices;
@property (nonatomic, strong) NSDictionary *selectedDevice;

// Public key material fetched once per server instance, plus the single
// in-flight authentication operation (encrypt + POST) so it can be cancelled.
@property (nonatomic, strong) NSDictionary *cryptoInfo;
@property (nonatomic, strong) NSMutableArray *cryptoCompletions;
@property (nonatomic, strong) NSURLSessionDataTask *cryptoTask;
@property (nonatomic, strong) NSTask *authEncryptTask;
@property (nonatomic, strong) NSURLSessionDataTask *authRequestTask;
@property (nonatomic, copy) void (^authCancel)(void);
@property (nonatomic) NSInteger authGeneration;

@property (nonatomic, strong) NSTextField *currentVersionLabel;
@property (nonatomic, strong) NSTextField *latestVersionLabel;
@property (nonatomic, strong) NSTextField *lastCheckedLabel;
@property (nonatomic, strong) NSTextField *updateStatusLabel;
// idle | checking | uptodate | available | installing | error — drives the
// status line color, re-applied after every theme walk (which resets label
// colors to the palette text color).
@property (nonatomic, copy) NSString *updateStatusKind;
@property (nonatomic, strong) NSTextField *autoUpdateDetailLabel;
@property (nonatomic, strong) NSTextField *releaseNotesLabel;
@property (nonatomic, copy) NSString *releaseNotesURL;
@property (nonatomic, strong) NSButton *checkUpdateButton;
@property (nonatomic, strong) NSTextView *updateLogView;
@property (nonatomic, strong) NSTextView *permissionLogView;
@property (nonatomic, strong) NSStackView *permissionButtons;
@property (nonatomic, strong) NSArray<NSString *> *permissionFlowSteps;
@property (nonatomic) NSInteger permissionFlowIndex;
@property (nonatomic, strong) NSTimer *permissionWaitTimer;
@property (nonatomic, copy) NSString *permissionWaitKind;
@property (nonatomic) NSInteger permissionWaitCount;
@property (nonatomic, strong) NSTimer *permissionStatusTimer;
@property (nonatomic, strong) id locationManager;
@property (nonatomic, strong) NSDictionary<NSString *, NSNumber *> *lastPermissionStates;
@property (nonatomic, strong) NSNumber *cachedBluetoothGranted;
@property (nonatomic) NSTimeInterval cachedBluetoothAt;
@property (nonatomic, strong) NSButton *installUpdateButton;
@property (nonatomic, strong) NSButton *autoUpdateButton;
// Set when an update check finished before the window existed, so the
// Updates tab can run a display-only check again when it is finally built.
@property (nonatomic) BOOL updateCheckFinishedWithoutWindow;
// Version written by a successful in-place update. The running process keeps
// reporting the Info.plist it was launched with until it restarts.
@property (nonatomic, copy) NSString *installedVersionOverride;
@property (nonatomic, strong) NSButton *installAddonsButton;
@property (nonatomic, strong) NSButton *uninstallAddonsButton;

@property (nonatomic, strong) NSTextView *guideTextView;
@property (nonatomic, strong) NSView *guideView;
@property (nonatomic, strong) NSTabViewItem *guideReturnTabItem;

@property (nonatomic, strong) NSView *noticeView;
@property (nonatomic, strong) NSTextField *noticeTitle;
@property (nonatomic, strong) NSTextField *noticeMessage;

@property (nonatomic, strong) NSStackView *topBar;
@property (nonatomic, strong) NSStackView *bottomBar;
@property (nonatomic, strong) NSArray<NSButton *> *macThemeButtons;
@property (nonatomic, strong) NSArray<NSButton *> *phoneThemeButtons;
@property (nonatomic, strong) NSTextField *themeStatus;

@property (nonatomic, strong) NSTextField *currentSSIDLabel;
@property (nonatomic, strong) NSTextField *popoverSSIDLabel;
@property (nonatomic, strong) NSPopUpButton *safeNetworksPopup;
@property (nonatomic, strong) NSButton *markCurrentNetworkSafeButton;
@property (nonatomic, strong) NSPopUpButton *popoverSafeNetworksPopup;
@property (nonatomic, strong) NSButton *forgetSafeNetworkButton;
@property (nonatomic, strong) NSButton *popoverForgetSafeNetworkButton;
@property (nonatomic, strong) NSButton *autoStartSafeWiFiButton;
@property (nonatomic, strong) NSTextField *safeWiFiStatus;
@property (nonatomic, strong) NSTextField *locationDisclaimerLabel;
@property (nonatomic, strong) NSTextField *popoverSafeWiFiStatus;
@property (nonatomic, strong) NSStackView *popoverWiFiBox;
@property (nonatomic, strong) NSButton *launchAtLoginButton;
@property (nonatomic, strong) NSTextField *launchAtLoginStatus;
@property (nonatomic, copy) NSString *currentSSID;
@property (nonatomic, copy) NSString *lastConnectionURL;
@property (nonatomic, copy) NSString *manualStopSSID;
@property (nonatomic, copy) NSString *wifiLastError;
@property (nonatomic, strong) NSTimer *wifiTimer;
@property (nonatomic) BOOL wifiRefreshInFlight;
// Event-driven network-change detection so auto-start fires promptly when the
// Mac joins a trusted network (instead of waiting up to the 10 s poll).
@property (nonatomic, strong) id wifiPathMonitor;
// Re-polls devices.json while the Devices tab is visible so a newly-pending
// pairing request (e.g. after scanning the QR) appears without a manual refresh.
@property (nonatomic, strong) NSTimer *devicesRefreshTimer;
// Watches devices.json even from the menu bar and asks on the Mac to approve
// or deny each new pairing request (QR scans now send one automatically).
@property (nonatomic, strong) NSTimer *pairRequestTimer;
@property (nonatomic, strong) NSMutableSet<NSString *> *promptedPairRequests;
@property (nonatomic) BOOL pairingPromptVisible;
// YES while any app-modal NSAlert is on screen (see runModalAlert:). The 2 s
// devices/pairing timers must not fire during a modal: reloadDevices during
// a modal runloop reloads the table mid-confirmation and does SMAppService
// IPC on the main thread, and the pairing watcher could stack a second
// modal alert on top of the first — both read as a frozen app with an
// invisible alert trapping every click.
@property (nonatomic) BOOL modalAlertVisible;
@property (nonatomic, strong) NSTask *keepAwakeTask;
@property (nonatomic, strong) NSTextField *keepAwakeStatus;
@property (nonatomic) BOOL responsiveLayoutPending;
@property (nonatomic) BOOL hasResponsiveLayoutNarrow;
@property (nonatomic) BOOL lastResponsiveLayoutNarrow;
@property (nonatomic, strong) NSStatusItem *statusItem;
// Last state rendered into the status item icon; identical updates skip the
// redraw entirely.
@property (nonatomic) NSInteger badgePendingCount;
@property (nonatomic) BOOL badgeRunning;
@property (nonatomic) BOOL badgeStarting;
@property (nonatomic) BOOL badgeStateKnown;
@property (nonatomic, strong) NSPopover *popover;
@property (nonatomic) id globalEventMonitor;
@property (nonatomic, strong) NSView *popoverRootView;
@property (nonatomic, strong) NSTextField *popoverStatus;
@property (nonatomic, strong) NSTextField *popoverURLField;
@property (nonatomic, strong) NSTextField *popoverPendingLabel;

@property (nonatomic, strong) NSButton *popoverStartButton;
@property (nonatomic, strong) NSButton *popoverStopButton;

@property (nonatomic, strong) id eventMonitor;
// GCD signal sources for SIGTERM/SIGINT, kept alive for the app's lifetime.
@property (nonatomic, strong) NSMutableArray *signalSources;
@property (nonatomic, strong) NSTask *serverTask;
@property (nonatomic, strong) NSPipe *serverPipe;
@property (nonatomic, assign) BOOL tokenVisible;
@property (nonatomic, assign) BOOL autoInstallAfterCheck;
@property (nonatomic, copy) NSString *currentHost;
@property (nonatomic, copy) NSString *currentPort;
@property (nonatomic, copy) NSString *cachedLANIP;
@property (nonatomic) NSTimeInterval cachedLANIPAt;
@property (nonatomic, copy) NSString *cachedToken;

@end

@implementation MacSideAppDelegate

+ (void)initialize {
    if (self != [MacSideAppDelegate class]) {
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

#pragma mark - Launch at login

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

- (NSString *)tokenFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"token"];
    NSString *token = [self trim:[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]];
    return token.length ? token : nil;
}

// The server writes a short-lived QR code. It is not the master token: it
// only proves the phone saw a fresh QR, and the Mac still approves the request.
- (NSString *)pairCodeFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"pair-code"];
    NSString *code = [self trim:[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil]];
    return [code hasPrefix:@"p_"] ? code : nil;
}

- (NSString *)token {
    NSString *token = [self tokenFromFile];
    if (token) {
        self.cachedToken = token;
        return token;
    }
    if (self.cachedToken.length) {
        return self.cachedToken;
    }
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        return nil;
    }
    [self runCommand:@"/bin/zsh" arguments:@[script, @"--print-token"]];
    self.cachedToken = [self tokenFromFile];
    return self.cachedToken;
}

- (NSString *)lanIP {
    NSTimeInterval age = [NSDate timeIntervalSinceReferenceDate] - self.cachedLANIPAt;
    if (self.cachedLANIP.length && age < 30.0) {
        return self.cachedLANIP;
    }
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/lan-ip.sh"];
    NSString *output = [self runCommand:@"/bin/zsh" arguments:@[script]];
    for (NSString *line in [output componentsSeparatedByString:@"\n"]) {
        NSString *clean = [self trim:line];
        if ([clean rangeOfString:@"."].location != NSNotFound &&
            [clean rangeOfString:@"No LAN IP"].location == NSNotFound) {
            self.cachedLANIP = clean;
            self.cachedLANIPAt = [NSDate timeIntervalSinceReferenceDate];
            return clean;
        }
    }
    self.cachedLANIP = @"127.0.0.1";
    self.cachedLANIPAt = [NSDate timeIntervalSinceReferenceDate];
    return self.cachedLANIP;
}

- (NSString *)currentPortValue {
    NSString *port = [self trim:self.portField.stringValue];
    return port.length ? port : @"47829";
}

// The visible URL fields never expose the token until Reveal is pressed. The
// QR code and the Copy action still use the real URL.
- (NSString *)maskedSetupURL:(NSString *)url {
    if (self.tokenVisible) {
        return url;
    }
    for (NSString *marker in @[@"#t=", @"#p="]) {
        NSRange found = [url rangeOfString:marker];
        if (found.location == NSNotFound) {
            continue;
        }
        NSRange fragment = NSMakeRange(NSMaxRange(found), url.length - NSMaxRange(found));
        return [url stringByReplacingCharactersInRange:fragment withString:@"••••••••"];
    }
    return url;
}

- (void)updateSetupURLFields {
    self.setupURLField.stringValue = [self maskedSetupURL:self.lastConnectionURL ?: @""];
    self.popoverURLField.stringValue = [self maskedSetupURL:self.lastConnectionURL ?: @""];
    [self.setupURLField setAccessibilityValue:self.tokenVisible
        ? @"Setup URL with visible token" : @"Setup URL with hidden token"];
}

- (void)refreshConnectionInfo {
    NSString *token = [self token];
    if (!token) {
        [self updateServerStatus:@"Could not read or create the master token."];
        return;
    }
    NSString *host = [self lanIP];
    NSString *port = [self currentPortValue];
    self.currentHost = host;
    self.currentPort = port;
    NSString *pairCode = [self pairCodeFromFile];
    NSString *url = pairCode.length
        ? [NSString stringWithFormat:@"http://%@:%@/#p=%@", host, port, pairCode]
        : [NSString stringWithFormat:@"http://%@:%@/", host, port];
    BOOL connectionChanged = ![url isEqualToString:self.lastConnectionURL];
    if (connectionChanged) {
        self.lastConnectionURL = url;
    }
    // The QR view exists only once the window is built (lazily on first
    // open), so fill it when it is still empty even if the URL did not change.
    if (connectionChanged || (self.qrView && !self.qrView.image)) {
        self.qrView.image = [self qrImageForString:url];
    }
    [self updateSetupURLFields];
    [self updateTokenDisplay];

    NSString *detail = [host isEqualToString:@"127.0.0.1"]
        ? @"Token ready · no LAN IP found, phone cannot connect"
        : [NSString stringWithFormat:@"Token ready · LAN %@:%@", host, port];
    [self updateServerStatus:detail];
}

- (NSImage *)qrImageForString:(NSString *)value {
    NSData *data = [value dataUsingEncoding:NSUTF8StringEncoding];
    CIFilter *filter = [CIFilter filterWithName:@"CIQRCodeGenerator"];
    if (!filter || !data) {
        return nil;
    }
    [filter setValue:data forKey:@"inputMessage"];
    [filter setValue:@"M" forKey:@"inputCorrectionLevel"];
    CIImage *image = filter.outputImage;
    if (!image) {
        return nil;
    }
    // Draw at native module size and upscale with interpolation disabled so
    // QR modules stay crisp instead of blurring into unreadable greys.
    NSCIImageRep *rep = [NSCIImageRep imageRepWithCIImage:image];
    NSImage *native = [[NSImage alloc] initWithSize:rep.size];
    [native addRepresentation:rep];
    NSSize size = NSMakeSize(160, 160);
    NSImage *result = [NSImage imageWithSize:size flipped:NO drawingHandler:^BOOL(NSRect rect) {
        NSGraphicsContext *context = [NSGraphicsContext currentContext];
        NSImageInterpolation previous = context.imageInterpolation;
        context.imageInterpolation = NSImageInterpolationNone;
        [native drawInRect:rect];
        context.imageInterpolation = previous;
        return YES;
    }];
    return result;
}

- (void)updateTokenDisplay {
    NSString *token = [self token];
    if (!token) {
        self.tokenField.stringValue = @"Unavailable";
        return;
    }
    if (self.tokenVisible) {
        self.tokenField.stringValue = token;
        self.revealButton.title = @"Hide";
    } else {
        self.tokenField.stringValue = @"•••••••••••••••••••• (master token)";
        self.revealButton.title = @"Reveal";
    }
}

// Explicit confirmation step before a destructive token rotation.
- (void)requestTokenRotation {
    BOOL confirmed = [self confirm:@"Change QR code & master token?"
                           message:@"This creates a new master token and QR code. Every paired phone must scan the new QR code again. The server restarts if it is running."
                                ok:@"Change token"];
    if (confirmed) {
        [self rotateToken];
    }
}

- (void)rotateToken {
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        [self showAlert:@"Could not change token" message:@"The MacSide runtime is missing from this app bundle."];
        return;
    }

    NSString *oldToken = [self tokenFromFile];
    BOOL wasRunning = self.serverTask != nil;
    if (wasRunning) {
        // Rotation is not a manual stop, so do not suppress Wi-Fi auto-start.
        [self stopServer];
        self.manualStopSSID = nil;
    }

    // --new-token writes a fresh token; --print-token exits without starting a server.
    // Run it off the main thread so the control center stays responsive.
    self.cachedToken = nil;
    __weak typeof(self) weakSelf = self;
    [self runCommandAsync:@"/bin/zsh" arguments:@[script, @"--new-token", @"--print-token"]
               completion:^(NSString *output, NSInteger status) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            NSString *line = [strongSelf lastOutputLine:output];
            NSString *newToken = [strongSelf tokenFromFile];
            if (status != 0 || !newToken.length || [newToken isEqualToString:oldToken]) {
                NSString *message = line.length
                    ? [NSString stringWithFormat:@"The master token was not updated (%@). Nothing was changed.", line]
                    : @"The master token was not updated. Nothing was changed.";
                [strongSelf showAlert:@"Could not change token" message:message];
                if (wasRunning) {
                    [strongSelf performSelector:@selector(startServer) withObject:nil afterDelay:1.0];
                }
                return;
            }

            // Force a fresh setup URL and QR image even when host and port are unchanged.
            strongSelf.lastConnectionURL = @"";
            strongSelf.tokenVisible = NO;
            strongSelf.cryptoInfo = nil;
            [strongSelf refreshConnectionInfo];
            [strongSelf appendServerLog:@"Master token and QR code changed. Paired phones must scan the new QR code.\n"];
            [strongSelf announceStatus:@"Master token changed"];
            if (wasRunning) {
                [strongSelf performSelector:@selector(startServer) withObject:nil afterDelay:1.0];
            }
        }];
}

- (BOOL)validPort:(NSString *)port {
    NSInteger value = [port integerValue];
    return value >= 1 && value <= 65535 && [port rangeOfString:@"^[0-9]+$" options:NSRegularExpressionSearch].location != NSNotFound;
}

#pragma mark - Ping phone

// Best-effort: the phone only rings while MacSide is open in its browser and
// polling /status. The server keeps the ping fresh for ~20 seconds.
- (void)pingPhone:(id)sender {
    (void)sender;
    if (!self.serverTask) {
        [self showAlert:@"MacSide is not running"
                 message:@"Start the server before pinging the phone."];
        return;
    }
    [self announceStatus:@"Pinging the phone..."];
    [self apiPost:@"/ping-phone"
           body:@{@"message": @"Your Mac is looking for you."}
       completion:^(NSDictionary *json) {
        __strong typeof(self) strongSelf = self;
        if (!strongSelf) {
            return;
        }
        if ([json[@"ok"] boolValue]) {
            [strongSelf announceStatus:@"Ping sent to the phone."];
            [strongSelf showInAppNoticeTitle:@"Ping phone"
                                     message:@"The phone vibrates and rings while MacSide is open in its browser. A closed or locked browser cannot be reached."];
        } else {
            [strongSelf announceStatus:json[@"message"] ?: @"Could not ping the phone."];
        }
    }];
}

#pragma mark - Send to phone

- (void)sendToPhone:(id)sender {
    (void)sender;
    [NSApp activateIgnoringOtherApps:YES];
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = YES;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.prompt = @"Send to phone";
    panel.message = @"Choose a file or folder to send to your phone. Folders are zipped before sending. 10 MB limit.";
    panel.level = NSFloatingWindowLevel;
    __weak typeof(self) weakSelf = self;
    [panel beginWithCompletionHandler:^(NSModalResponse result) {
        __strong typeof(weakSelf) strongSelf = weakSelf;
        if (!strongSelf || result != NSModalResponseOK || panel.URLs.count == 0) {
            return;
        }
        [strongSelf stageTransferURLs:panel.URLs];
    }];
}

- (void)stageTransferURLs:(NSArray<NSURL *> *)urls {
    if (urls.count == 0) {
        return;
    }
    NSURL *url = urls.firstObject;
    if (urls.count > 1) {
        [self announceStatus:@"Only one file or folder can be sent at a time."];
    }
    [self stageTransferFileAtURL:url];
}

- (void)stageTransferFileAtURL:(NSURL *)url {
    if (!url.isFileURL) {
        [self showAlert:@"Cannot send item" message:@"Only local files and folders can be sent to phone."];
        return;
    }
    NSString *path = url.path;
    BOOL isDir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:path isDirectory:&isDir]) {
        [self showAlert:@"Cannot send item" message:@"The selected item could not be found."];
        return;
    }

    NSString *token = [self tokenFromFile] ?: self.cachedToken;
    if (!token.length) {
        [self showAlert:@"Cannot send to phone" message:@"The MacSide token is unavailable. Start or refresh MacSide first."];
        return;
    }
    NSString *port = [self currentPortValue];
    if (![self validPort:port]) {
        [self showAlert:@"Cannot send to phone" message:@"Set a valid MacSide port before sending."];
        return;
    }

    NSURL *uploadURL = url;
    NSString *name = url.lastPathComponent ?: @"transfer";
    NSString *kind = @"file";
    NSURL *tempZip = nil;

    if (isDir) {
        NSError *zipError = nil;
        tempZip = [self zipDirectoryAtURL:url error:&zipError];
        if (!tempZip) {
            NSString *msg = zipError.localizedDescription ?: @"Could not create a zip archive for this folder.";
            [self showAlert:@"Cannot send folder" message:[msg stringByAppendingString:@" For larger transfers, use AirDrop or LocalSend."]];
            return;
        }
        uploadURL = tempZip;
        name = [name stringByAppendingString:@".zip"];
        kind = @"folder";
    }

    NSError *attrError = nil;
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:uploadURL.path error:&attrError];
    unsigned long long fileSize = [attrs fileSize];
    NSUInteger limit = 10 * 1024 * 1024;
    if (fileSize > limit) {
        if (tempZip) {
            [[NSFileManager defaultManager] removeItemAtURL:tempZip error:nil];
        }
        NSString *mb = [NSString stringWithFormat:@"%.1f MB", (double)fileSize / (1024.0 * 1024.0)];
        [self showAlert:@"File too large"
                message:[NSString stringWithFormat:@"%@ is %@. The Send to phone limit is 10 MB. For larger files, use AirDrop or LocalSend.", name, mb]];
        return;
    }

    NSError *readError = nil;
    NSData *data = [NSData dataWithContentsOfURL:uploadURL options:NSDataReadingMappedIfSafe error:&readError];
    if (tempZip) {
        [[NSFileManager defaultManager] removeItemAtURL:tempZip error:nil];
    }
    if (!data) {
        [self showAlert:@"Cannot send item" message:readError.localizedDescription ?: @"Could not read the selected item."];
        return;
    }
    if (data.length > limit) {
        NSString *mb = [NSString stringWithFormat:@"%.1f MB", (double)data.length / (1024.0 * 1024.0)];
        [self showAlert:@"File too large"
                message:[NSString stringWithFormat:@"%@ is %@. The Send to phone limit is 10 MB. For larger files, use AirDrop or LocalSend.", name, mb]];
        return;
    }

    [self uploadTransferData:data name:name kind:kind];
}

- (NSURL *)zipDirectoryAtURL:(NSURL *)dirURL error:(NSError **)error {
    NSString *base = dirURL.lastPathComponent ?: @"folder";
    NSString *tempDir = NSTemporaryDirectory() ?: @"/tmp";
    NSString *zipName = [NSString stringWithFormat:@"macside-transfer-%@-%@.zip",
                         [[NSProcessInfo processInfo] globallyUniqueString], base];
    NSString *zipPath = [tempDir stringByAppendingPathComponent:zipName];
    [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/ditto";
    task.arguments = @[@"-c", @"-k", @"--sequesterRsrc", @"--keepParent", dirURL.path, zipPath];
    NSPipe *errPipe = [NSPipe pipe];
    task.standardError = errPipe;
    task.standardOutput = [NSPipe pipe];
    @try {
        [task launch];
        [task waitUntilExit];
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:1
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"Could not run ditto to zip folder."}];
        }
        return nil;
    }
    if (task.terminationStatus != 0) {
        NSData *errData = [errPipe.fileHandleForReading readDataToEndOfFile];
        NSString *errText = [[NSString alloc] initWithData:errData encoding:NSUTF8StringEncoding] ?: @"";
        errText = [self trim:errText];
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:task.terminationStatus
                                     userInfo:@{NSLocalizedDescriptionKey: errText.length ? errText : @"ditto failed to zip the folder."}];
        }
        [[NSFileManager defaultManager] removeItemAtPath:zipPath error:nil];
        return nil;
    }
    if (![[NSFileManager defaultManager] fileExistsAtPath:zipPath]) {
        if (error) {
            *error = [NSError errorWithDomain:@"MacSide" code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"Zip file was not created."}];
        }
        return nil;
    }
    return [NSURL fileURLWithPath:zipPath];
}

- (void)uploadTransferData:(NSData *)data name:(NSString *)name kind:(NSString *)kind {
    NSString *token = [self tokenFromFile] ?: self.cachedToken;
    NSString *port = [self currentPortValue];
    if (!token.length || ![self validPort:port]) {
        [self showAlert:@"Cannot send to phone" message:@"MacSide token or port is unavailable."];
        return;
    }

    NSString *encoded = [data base64EncodedStringWithOptions:0];
    NSDictionary *payload = @{@"name": name ?: @"transfer", @"data": encoded ?: @"", @"kind": kind ?: @"file"};
    NSError *jsonError = nil;
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:&jsonError];
    if (!body) {
        [self showAlert:@"Cannot send to phone" message:jsonError.localizedDescription ?: @"Could not encode transfer request."];
        return;
    }

    NSString *lanIP = [self lanIP];
    NSMutableArray<NSString *> *hosts = [NSMutableArray arrayWithObject:@"127.0.0.1"];
    if (lanIP.length && ![lanIP isEqualToString:@"127.0.0.1"] && [lanIP rangeOfString:@"."].location != NSNotFound) {
        [hosts addObject:lanIP];
    }

    [self announceStatus:[NSString stringWithFormat:@"Sending %@ to phone...", name]];
    [self uploadTransferBody:body name:name hosts:hosts hostIndex:0 port:port token:token];
}

- (void)uploadTransferBody:(NSData *)body
                      name:(NSString *)name
                     hosts:(NSArray<NSString *> *)hosts
                 hostIndex:(NSUInteger)hostIndex
                      port:(NSString *)port
                     token:(NSString *)token {
    if (hostIndex >= hosts.count) {
        [self showAlert:@"Send to phone failed" message:@"Could not connect to the local MacSide server."];
        [self announceStatus:@"Send to phone failed"];
        return;
    }

    NSString *host = hosts[hostIndex];
    NSString *urlString = [NSString stringWithFormat:@"http://%@:%@/transfer", host, port];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]];
    request.HTTPMethod = @"POST";
    [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
    [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    [request setValue:@"1" forHTTPHeaderField:@"X-MacSide-CLI"];
    request.HTTPBody = body;
    request.timeoutInterval = 30;

    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *respData, NSURLResponse *response, NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(weakSelf) strongSelf = weakSelf;
                if (!strongSelf) {
                    return;
                }
                if (error) {
                    BOOL canRetry = hostIndex + 1 < hosts.count;
                    if (canRetry) {
                        [strongSelf uploadTransferBody:body name:name hosts:hosts hostIndex:hostIndex + 1 port:port token:token];
                        return;
                    }
                    [strongSelf showAlert:@"Send to phone failed" message:error.localizedDescription ?: @"Network error."];
                    [strongSelf announceStatus:@"Send to phone failed"];
                    return;
                }
                NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
                NSDictionary *json = nil;
                if (respData.length) {
                    json = [NSJSONSerialization JSONObjectWithData:respData options:0 error:nil];
                }
                if (http.statusCode >= 200 && http.statusCode < 300 && [json[@"ok"] boolValue]) {
                    NSString *msg = [NSString stringWithFormat:@"%@ is ready for your phone to download.", name];
                    [strongSelf announceStatus:[NSString stringWithFormat:@"Sent to phone: %@", name]];
                    [strongSelf showInAppNoticeTitle:@"Ready for phone" message:msg];
                    return;
                }
                NSString *serverMsg = [json isKindOfClass:[NSDictionary class]] ? json[@"message"] ?: json[@"error"] : nil;
                if (![serverMsg isKindOfClass:[NSString class]] || !serverMsg.length) {
                    serverMsg = [NSString stringWithFormat:@"Server returned HTTP %ld.", (long)http.statusCode];
                }
                if ([serverMsg containsString:@"10 MB"] || http.statusCode == 413) {
                    serverMsg = [serverMsg stringByAppendingString:@" For larger files, use AirDrop or LocalSend."];
                }
                [strongSelf showAlert:@"Send to phone failed" message:serverMsg];
                [strongSelf announceStatus:@"Send to phone failed"];
            });
        }];
    [task resume];
}

#pragma mark - Server control

- (void)keepAwakeForMinutes:(NSInteger)minutes {
    [self stopKeepAwake];
    NSInteger seconds = minutes * 60;
    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/usr/bin/caffeinate"];
    [task setArguments:@[@"-i", @"-d", @"-t", [NSString stringWithFormat:@"%ld", (long)seconds]]];
    @try {
        [task launch];
    } @catch (NSException *exception) {
        [self.keepAwakeStatus setStringValue:@"Could not start keep-awake."];
        return;
    }
    self.keepAwakeTask = task;
    [self.keepAwakeStatus setStringValue:[NSString stringWithFormat:@"Keeping awake for %ld min.", (long)minutes]];
    // Auto-clear status when the process exits.
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_BACKGROUND, 0), ^{
        [task waitUntilExit];
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            if (strongSelf.keepAwakeTask == task) {
                strongSelf.keepAwakeTask = nil;
                [strongSelf.keepAwakeStatus setStringValue:@"Not keeping awake."];
            }
        });
    });
}

- (void)keepAwake10m { [self keepAwakeForMinutes:10]; }
- (void)keepAwake20m { [self keepAwakeForMinutes:20]; }
- (void)keepAwake30m { [self keepAwakeForMinutes:30]; }
- (void)keepAwake1h  { [self keepAwakeForMinutes:60]; }
- (void)keepAwake2h  { [self keepAwakeForMinutes:120]; }

- (void)stopKeepAwake {
    if (self.keepAwakeTask && self.keepAwakeTask.isRunning) {
        [self.keepAwakeTask terminate];
    }
    self.keepAwakeTask = nil;
    if (self.keepAwakeStatus) {
        [self.keepAwakeStatus setStringValue:@"Not keeping awake."];
    }
}

- (void)freePort:(NSString *)port {
    if (!port.length) {
        return;
    }
    // Find PIDs listening on the port (quietly, no log spam).
    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/usr/sbin/lsof"];
    [task setArguments:@[@"-ti", [NSString stringWithFormat:@"tcp:%@", port]]];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];
    @try {
        [task launch];
        [task waitUntilExit];
    } @catch (NSException *exception) {
        return;
    }
    NSData *data = [[pipe fileHandleForReading] readDataToEndOfFile];
    NSString *output = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
    NSMutableArray *pids = [NSMutableArray array];
    for (NSString *line in [output componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *pid = [self trim:line];
        if (pid.length && [pid integerValue] > 0 && [pid integerValue] != getpid()) {
            [pids addObject:pid];
        }
    }
    if (!pids.count) {
        return;
    }
    // Terminate them, then force-kill anything still alive.
    for (NSString *pid in pids) {
        NSTask *killTask = [[NSTask alloc] init];
        [killTask setLaunchPath:@"/bin/kill"];
        [killTask setArguments:@[pid]];
        @try { [killTask launch]; [killTask waitUntilExit]; } @catch (NSException *e) {}
    }
    [NSThread sleepForTimeInterval:0.4];
    NSTask *check = [[NSTask alloc] init];
    [check setLaunchPath:@"/usr/sbin/lsof"];
    [check setArguments:@[@"-ti", [NSString stringWithFormat:@"tcp:%@", port]]];
    NSPipe *checkPipe = [NSPipe pipe];
    [check setStandardOutput:checkPipe];
    [check setStandardError:checkPipe];
    @try {
        [check launch];
        [check waitUntilExit];
    } @catch (NSException *e) {
        return;
    }
    NSData *checkData = [[checkPipe fileHandleForReading] readDataToEndOfFile];
    NSString *checkOutput = [[NSString alloc] initWithData:checkData encoding:NSUTF8StringEncoding] ?: @"";
    for (NSString *line in [checkOutput componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) {
        NSString *pid = [self trim:line];
        if (pid.length && [pid integerValue] > 0 && [pid integerValue] != getpid()) {
            NSTask *force = [[NSTask alloc] init];
            [force setLaunchPath:@"/bin/kill"];
            [force setArguments:@[@"-9", pid]];
            @try { [force launch]; [force waitUntilExit]; } @catch (NSException *e) {}
        }
    }
    [NSThread sleepForTimeInterval:0.2];
}

- (void)startServer {
    if (self.serverTask) {
        return;
    }
    NSString *port = [self currentPortValue];
    if (![self validPort:port]) {
        [self showAlert:@"Invalid port" message:@"Use a port number from 1 to 65535."];
        return;
    }
    // If something else is already bound to this port (e.g. a crashed previous
    // instance), free it before starting so the user does not get repeated
    // "port in use" popups.
    [self freePort:port];
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/app-server.sh"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        [self showAlert:@"Missing bundled files" message:@"The MacSide runtime is missing from this app bundle."];
        return;
    }
    [self token];
    self.cryptoInfo = nil;

    NSTask *task = [[NSTask alloc] init];
    [task setLaunchPath:@"/bin/zsh"];
    [task setArguments:@[script, @"--port", port]];
    [task setEnvironment:[self appEnvironment]];
    NSPipe *pipe = [NSPipe pipe];
    [task setStandardOutput:pipe];
    [task setStandardError:pipe];

    __weak typeof(self) weakSelf = self;
    __block NSMutableString *taskOutput = [NSMutableString string];
    pipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *data = [handle availableData];
        if (!data.length) {
            return;
        }
        NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] ?: @"";
        @synchronized(taskOutput) {
            [taskOutput appendString:text];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [weakSelf appendServerLog:text];
        });
    };
    [task setTerminationHandler:^(NSTask *finished) {
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf) {
                return;
            }
            // A replacement server can already be running after a token rotation.
            // Ignore the stale notification so it does not clear the new task.
            if (strongSelf.serverTask && strongSelf.serverTask != finished) {
                return;
            }
            strongSelf.serverPipe.fileHandleForReading.readabilityHandler = nil;
            strongSelf.serverPipe = nil;
            strongSelf.serverTask = nil;
            strongSelf.serverStarting = NO;
            [strongSelf appendServerLog:@"\nMacSide server stopped.\n"];
            [strongSelf updateButtons];
            [strongSelf refreshConnectionInfo];

            NSString *output = nil;
            @synchronized(taskOutput) {
                output = [taskOutput copy];
            }
            BOOL portInUse = [output rangeOfString:@"already in use" options:NSCaseInsensitiveSearch].location != NSNotFound;
            if (portInUse) {
                NSString *message = [NSString stringWithFormat:
                    @"Port %@ is already in use. Stop the other server or use a different port.", port];
                [strongSelf appendServerLog:[@"\n" stringByAppendingString:message]];
                [strongSelf updateServerStatus:message];
                [strongSelf showAlert:@"Port in use" message:message];
            }
        });
    }];

    @try {
        [task launch];
    } @catch (NSException *exception) {
        [self showAlert:@"Could not start MacSide" message:[exception reason] ?: @"Unknown error."];
        return;
    }
    self.serverTask = task;
    self.serverPipe = pipe;
    self.serverStarting = YES;
    [self appendServerLog:@"Starting MacSide server...\n"];
    [self updateServerStatus:@"Waiting for the server to answer /health..."];
    [self updateButtons];
    [self probeServerHealthForTask:task port:port attempt:0];
}

// Do not claim "Running" just because the process launched. Only a successful
// /health probe flips the state; until then both Start and Stop stay disabled.
- (void)probeServerHealthForTask:(NSTask *)expected port:(NSString *)port attempt:(NSInteger)attempt {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        // The server binds to the Mac's LAN IP, not loopback, so probe that
        // address. Probing 127.0.0.1 always failed and produced a spurious
        // "did not answer /health in time" popup.
        NSString *host = [self lanIP];
        if (!host.length || [host isEqualToString:@"No LAN IP found."]) {
            host = @"127.0.0.1";
        }
        NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@:%@/health", host, port]];
        NSURLRequest *request = [NSMutableURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:1.5];
        __block NSInteger code = 0;
        dispatch_semaphore_t done = dispatch_semaphore_create(0);
        NSURLSessionDataTask *probe = [[NSURLSession sharedSession] dataTaskWithRequest:request
            completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)data;
            (void)error;
            code = [(NSHTTPURLResponse *)response statusCode];
            dispatch_semaphore_signal(done);
        }];
        [probe resume];
        dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)));
        if (code != 200) {
            [probe cancel];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (!strongSelf || strongSelf.serverTask != expected || !strongSelf.serverStarting) {
                return;
            }
            if (code == 200) {
                strongSelf.serverStarting = NO;
                [strongSelf updateServerStatus:[NSString stringWithFormat:@"Ready on port %@.", port]];
                [strongSelf updateButtons];
                [strongSelf refreshConnectionInfo];
                [strongSelf reloadDevices];
                [strongSelf announceStatus:@"MacSide server running"];
                return;
            }
            if (attempt < 8 && expected.isRunning) {
                __weak typeof(strongSelf) retrySelf = strongSelf;
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [retrySelf probeServerHealthForTask:expected port:port attempt:attempt + 1];
                });
                return;
            }
            strongSelf.serverStarting = NO;
            [strongSelf updateServerStatus:@"Server did not become ready. Check the output below."];
            [strongSelf updateButtons];
            [strongSelf showAlert:@"Server did not start" message:[NSString stringWithFormat:
                @"MacSide did not answer /health on port %@ in time. Check the server output.", port]];
        });
    });
}

- (void)stopServer {
    if (!self.serverTask) {
        return;
    }
    // A manual stop wins over auto-start until the Wi-Fi network changes.
    self.manualStopSSID = self.currentSSID;
    self.serverPipe.fileHandleForReading.readabilityHandler = nil;
    NSTask *task = self.serverTask;
    self.serverTask = nil;
    self.serverPipe = nil;
    self.serverStarting = NO;
    self.cryptoInfo = nil;
    if (task.isRunning) {
        [task terminate];
    }
    [self updateServerStatus:@"Server stopped."];
    [self updateButtons];
    [self refreshConnectionInfo];
}

- (void)updateButtons {
    BOOL present = self.serverTask != nil;
    BOOL ready = present && !self.serverStarting;
    self.startButton.enabled = !present;
    self.stopButton.enabled = ready;
    self.popoverStartButton.enabled = !present;
    self.popoverStopButton.enabled = ready;
    [self updateStatusItemBadge];
}

#pragma mark - Devices

- (NSString *)maskedSecret:(NSString *)secret {
    NSUInteger length = secret.length;
    if (length == 0) {
        return @"";
    }
    if (length <= 4) {
        return [@"" stringByPaddingToLength:length withString:@"•" startingAtIndex:0];
    }
    NSUInteger edge = length >= 8 ? 2 : 1;
    return [NSString stringWithFormat:@"%@%@%@", [secret substringToIndex:edge],
            [@"" stringByPaddingToLength:MIN(6UL, length - edge * 2) withString:@"•" startingAtIndex:0],
            [secret substringFromIndex:length - edge]];
}

- (NSMutableDictionary *)readDevicesFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"devices.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSMutableDictionary *result = [@{@"pending": [NSMutableDictionary dictionary],
                                     @"approved": [NSMutableDictionary dictionary]} mutableCopy];
    if (!data) {
        return result;
    }
    NSDictionary *loaded = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil];
    if (![loaded isKindOfClass:[NSDictionary class]]) {
        return result;
    }
    for (NSString *bucket in @[@"pending", @"approved"]) {
        NSDictionary *values = loaded[bucket];
        if ([values isKindOfClass:[NSDictionary class]]) {
            result[bucket] = [values mutableCopy];
        }
    }
    return result;
}

- (void)writeDevicesFile:(NSDictionary *)data {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"devices.json"];
    NSData *json = [NSJSONSerialization dataWithJSONObject:data
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:nil];
    [json writeToFile:path atomically:YES];
    [self chmodPath:path mode:0600];
}

- (NSInteger)pendingDeviceCount {
    NSInteger count = 0;
    for (NSDictionary *device in self.devices ?: @[]) {
        if ([device[@"status"] isEqualToString:@"Pending"]) {
            count += 1;
        }
    }
    return count;
}

- (void)updateDeviceSummary {
    NSInteger pending = [self pendingDeviceCount];
    self.popoverPendingLabel.stringValue = pending == 0
        ? @"No pending devices"
        : [NSString stringWithFormat:@"%ld device%@ waiting", (long)pending, pending == 1 ? @"" : @"s"];
    self.deviceEmptyLabel.hidden = self.devices.count > 0;
    [self updateStatusItemBadge];
}

- (void)reloadDevices {
    // No table reloads (or SMAppService IPC via refreshLaunchAtLoginUI)
    // while a modal alert is running; timers are paused then anyway, and
    // runModalAlert refreshes the tab after the modal closes.
    if (self.modalAlertVisible) {
        return;
    }
    NSString *selectedSecret = self.selectedDevice[@"secret"];
    NSDictionary *data = [self readDevicesFile];
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *bucket in @[@"approved", @"pending"]) {
        NSDictionary *entries = data[bucket];
        for (NSString *secret in entries) {
            NSDictionary *entry = entries[secret];
            NSString *name = entry[@"name"] ?: @"Unnamed device";
            NSInteger at = [entry[@"at"] integerValue];
            // Mirror the server's normalization (status is the source of
            // truth; a legacy role=admin still counts): pending rows are
            // never trusted/spectate/admin whatever is stored.
            NSString *permission = @"pending";
            NSString *statusLabel = @"Pending";
            if ([bucket isEqualToString:@"approved"]) {
                NSString *stored = entry[@"status"];
                if ([stored isEqualToString:@"spectate"]) {
                    permission = @"spectate";
                    statusLabel = @"Spectate";
                } else if ([stored isEqualToString:@"admin"] ||
                           [entry[@"role"] isEqualToString:@"admin"]) {
                    permission = @"admin";
                    statusLabel = @"Admin";
                } else {
                    permission = @"trusted";
                    statusLabel = @"Trusted";
                }
            }
            [rows addObject:@{
                @"secret": secret,
                @"masked": [self maskedSecret:secret],
                @"name": name,
                @"at": @(at),
                @"permission": permission,
                @"status": statusLabel
            }];
        }
    }
    self.devices = [rows sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        BOOL aPending = [a[@"status"] isEqualToString:@"Pending"];
        BOOL bPending = [b[@"status"] isEqualToString:@"Pending"];
        if (aPending != bPending) {
            return aPending ? NSOrderedDescending : NSOrderedAscending;
        }
        return [a[@"name"] compare:b[@"name"] options:NSCaseInsensitiveSearch];
    }];
    [self.deviceTable reloadData];
    // Keep the same device selected across refreshes by its secret, not by
    // row index (new pending requests can shift the ordering).
    NSDictionary *restored = nil;
    NSInteger restoredRow = -1;
    for (NSDictionary *row in self.devices) {
        if (selectedSecret.length && [row[@"secret"] isEqualToString:selectedSecret]) {
            restored = row;
            restoredRow = [self.devices indexOfObjectIdenticalTo:row];
            break;
        }
    }
    self.selectedDevice = restored;
    if (restoredRow >= 0) {
        [self.deviceTable selectRowIndexes:[NSIndexSet indexSetWithIndex:(NSUInteger)restoredRow]
                      byExtendingSelection:NO];
    } else {
        [self.deviceTable deselectAll:nil];
    }
    [self updateDeviceButtons];
    [self updateDeviceSummary];
    [self refreshLaunchAtLoginUI];
}

- (void)startPairRequestWatcher {
    [self stopPairRequestWatcher];
    __weak typeof(self) weakSelf = self;
    self.pairRequestTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                             repeats:YES
                                                               block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        [weakSelf checkForPairingRequests];
    }];
}

- (void)stopPairRequestWatcher {
    [self.pairRequestTimer invalidate];
    self.pairRequestTimer = nil;
}

- (void)checkForPairingRequests {
    // Never prompt on top of another modal (checked before a secret is
    // marked as prompted, so the request is still offered afterwards).
    if (!self.serverTask || self.serverStarting || self.pairingPromptVisible || self.modalAlertVisible) {
        return;
    }
    NSDictionary *data = [self readDevicesFile];
    NSDictionary *pending = data[@"pending"];
    if (![pending isKindOfClass:[NSDictionary class]] || pending.count == 0) {
        return;
    }
    if (!self.promptedPairRequests) {
        self.promptedPairRequests = [NSMutableSet set];
    }
    for (NSString *secret in pending) {
        if ([self.promptedPairRequests containsObject:secret]) {
            continue;
        }
        [self.promptedPairRequests addObject:secret];
        [self promptForPairingRequest:pending[secret] secret:secret];
        return; // one dialog at a time
    }
}

- (void)promptForPairingRequest:(NSDictionary *)entry secret:(NSString *)secret {
    self.pairingPromptVisible = YES;
    NSString *name = entry[@"name"] ?: @"A phone";
    NSAlert *alert = [[NSAlert alloc] init];
    alert.alertStyle = NSAlertStyleInformational;
    alert.messageText = [NSString stringWithFormat:@"%@ wants to connect", name];
    alert.informativeText = [NSString stringWithFormat:
        @"Only approve this if it is your device on your trusted network.\n\nDevice code: %@",
        [self maskedSecret:secret]];
    [alert addButtonWithTitle:@"Approve"];
    [alert addButtonWithTitle:@"Deny"];
    [alert addButtonWithTitle:@"Not now"];
    // Ask from the menu bar too: bring the alert forward without forcing the
    // full control-center window open over whatever the user is doing.
    // Route through runModalAlert so timers pause and modals cannot stack
    // (it also closes the popover and activates the app).
    NSModalResponse response = [self runModalAlert:alert];
    self.pairingPromptVisible = NO;

    __weak typeof(self) weakSelf = self;
    if (response == NSAlertFirstButtonReturn) {
        [self apiPost:@"/pair/approve" body:@{@"secret": secret, @"name": name}
           completion:^(NSDictionary *json) {
               __strong typeof(weakSelf) strongSelf = weakSelf;
               if (!strongSelf) {
                   return;
               }
               [strongSelf updateDeviceStatus:[json[@"ok"] boolValue]
                   ? @"Device approved."
                   : (json[@"message"] ?: @"Could not approve device.")];
               [strongSelf reloadDevices];
           }];
    } else if (response == NSAlertSecondButtonReturn) {
        [self apiPost:@"/pair/deny" body:@{@"secret": secret}
           completion:^(NSDictionary *json) {
               __strong typeof(weakSelf) strongSelf = weakSelf;
               if (!strongSelf) {
                   return;
               }
               [strongSelf updateDeviceStatus:[json[@"ok"] boolValue]
                   ? @"Device denied."
                   : (json[@"message"] ?: @"Could not deny device.")];
               [strongSelf reloadDevices];
           }];
    }
    // "Not now" leaves the request pending and available in the Devices tab.
}

- (void)startDevicesRefreshTimer {
    [self stopDevicesRefreshTimer];
    self.devicesRefreshTimer = [NSTimer scheduledTimerWithTimeInterval:2.0
                                                                repeats:YES
                                                              block:^(NSTimer * _Nonnull timer) {
        (void)timer;
        [self pollDevices];
    }];
}

- (void)stopDevicesRefreshTimer {
    [self.devicesRefreshTimer invalidate];
    self.devicesRefreshTimer = nil;
}

- (void)pollDevices {
    if (self.modalAlertVisible) {
        return;
    }
    // Only refresh while the Devices tab is actually visible.
    if (!self.tabs) {
        return;
    }
    NSString *identifier = [[self.tabs selectedTabViewItem].identifier description] ?: @"";
    if (![identifier isEqualToString:@"Devices"]) {
        [self stopDevicesRefreshTimer];
        return;
    }
    [self reloadDevices];
}

- (void)approveFirstPendingDevice {
    for (NSDictionary *device in self.devices ?: @[]) {
        if ([device[@"status"] isEqualToString:@"Pending"]) {
            self.selectedDevice = device;
            [self approveSelectedDevice];
            return;
        }
    }
    [self updateDeviceStatus:@"There are no pending devices."];
}

- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors {
    (void)oldDescriptors;
    if (tableView != self.deviceTable) {
        return;
    }
    NSArray<NSSortDescriptor *> *sorts = tableView.sortDescriptors;
    self.devices = [self.devices sortedArrayUsingDescriptors:sorts ?: @[]];
    [self.deviceTable reloadData];
    [self updateDeviceButtons];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    (void)tableView;
    return (NSInteger)self.devices.count;
}

- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView;
    if (row < 0 || row >= (NSInteger)self.devices.count) {
        return @"";
    }
    NSDictionary *item = self.devices[(NSUInteger)row];
    NSString *key = tableColumn.identifier;
    if ([key isEqualToString:@"status"]) {
        NSString *status = item[@"status"] ?: @"";
        if ([status isEqualToString:@"Pending"]) {
            return [[NSAttributedString alloc] initWithString:@"Pending"
                attributes:@{
                    NSBackgroundColorAttributeName: [NSColor systemOrangeColor],
                    NSForegroundColorAttributeName: [NSColor whiteColor],
                    NSFontAttributeName: [NSFont boldSystemFontOfSize:11]
                }];
        }
        return status;
    }
    if ([key isEqualToString:@"name"]) {
        return item[@"name"];
    }
    if ([key isEqualToString:@"device"]) {
        return item[@"masked"];
    }
    if ([key isEqualToString:@"added"]) {
        NSInteger stamp = [item[@"at"] integerValue];
        if (stamp <= 0) {
            return @"-";
        }
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)stamp];
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.dateStyle = NSDateFormatterMediumStyle;
        formatter.timeStyle = NSDateFormatterShortStyle;
        return [formatter stringFromDate:date];
    }
    return @"";
}

- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    (void)tableView;
    if (row < 0 || row >= (NSInteger)self.devices.count) {
        return;
    }
    NSDictionary *item = self.devices[(NSUInteger)row];
    NSCell *tableCell = (NSCell *)cell;
    tableCell.accessibilityLabel = [NSString stringWithFormat:@"%@, %@, %@",
        item[@"status"] ?: @"", item[@"name"] ?: @"", item[@"masked"] ?: @""];
    tableCell.accessibilityValue = [tableCell stringValue] ?: @"";
    // The table uses the palette bg fill; system labelColor text would be
    // illegible on it when the system appearance differs from the theme.
    if ([tableCell isKindOfClass:[NSTextFieldCell class]]) {
        NSDictionary *palette = MacSideThemes[[self savedMacTheme]] ?: MacSideThemes[@"standard"];
        [(NSTextFieldCell *)tableCell setTextColor:[self themeColor:@"text" palette:palette]];
    }
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    if (notification.object != self.deviceTable) {
        return;
    }
    NSInteger row = self.deviceTable.selectedRow;
    self.selectedDevice = (row >= 0 && row < (NSInteger)self.devices.count) ? self.devices[(NSUInteger)row] : nil;
    [self updateDeviceButtons];
}

- (void)updateDeviceButtons {
    BOOL hasDevice = self.selectedDevice != nil;
    self.removeDeviceButton.enabled = hasDevice;
    BOOL pending = hasDevice && [self.selectedDevice[@"status"] isEqualToString:@"Pending"];
    self.approveDeviceButton.enabled = pending;
    self.approveDeviceButton.title = @"Approve device";
    // Permission dropdown follows the selection; pending devices have no
    // permission to change until approved (as Trusted).
    self.deviceStatusPopup.enabled = hasDevice && !pending;
    NSString *permission = self.selectedDevice[@"permission"] ?: @"trusted";
    NSString *title = [permission isEqualToString:@"spectate"] ? @"Spectate"
        : [permission isEqualToString:@"admin"] ? @"Admin/master"
        : @"Trusted";
    if (self.deviceStatusPopup) {
        // Programmatic selection does not fire the action.
        [self.deviceStatusPopup selectItemWithTitle:title];
    }
}

// The server publishes a fresh RSA key each time it starts. Only the public
// half is cached; the master token itself is never cached here.
- (NSDictionary *)validatedCryptoInfo:(id)object {
    NSDictionary *crypto = nil;
    if ([object isKindOfClass:[NSDictionary class]]) {
        NSDictionary *root = (NSDictionary *)object;
        crypto = [root[@"crypto"] isKindOfClass:[NSDictionary class]] ? root[@"crypto"] : root;
    }
    if (![crypto isKindOfClass:[NSDictionary class]]) {
        return nil;
    }
    NSString *scheme = crypto[@"scheme"];
    NSString *n = crypto[@"n"];
    NSString *e = crypto[@"e"];
    if (![scheme isKindOfClass:[NSString class]] ||
        ![scheme isEqualToString:@"rsa-oaep-sha256"] ||
        ![n isKindOfClass:[NSString class]] || !n.length ||
        ![e isKindOfClass:[NSString class]] || !e.length) {
        return nil;
    }
    return @{@"scheme": scheme, @"n": n, @"e": e};
}

- (void)fetchCryptoInfo:(void (^)(NSDictionary *info, NSString *errorMessage))completion {
    if (self.cryptoInfo) {
        completion(self.cryptoInfo, nil);
        return;
    }
    if (self.cryptoCompletions) {
        [self.cryptoCompletions addObject:[completion copy]];
        return;
    }
    self.cryptoCompletions = [NSMutableArray arrayWithObject:[completion copy]];

    NSString *host = self.currentHost ?: [self lanIP];
    NSString *port = self.currentPort ?: [self currentPortValue];
    NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@:%@/crypto", host, port]];
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                          cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                      timeoutInterval:8.0];
    __weak typeof(self) weakSelf = self;
    NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
        completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            NSDictionary *info = nil;
            NSString *message = nil;
            NSInteger status = [(NSHTTPURLResponse *)response statusCode];
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
            if (error) {
                message = error.localizedDescription ?: @"Could not contact the server.";
            } else if (status < 200 || status >= 300) {
                message = [NSString stringWithFormat:@"Server returned %ld.", (long)status];
            } else {
                info = [strongSelf validatedCryptoInfo:json];
                if (!info) {
                    message = @"The server does not advertise RSA-OAEP-SHA256 encryption.";
                }
            }
            if (info) {
                strongSelf.cryptoInfo = info;
            }
            NSArray *waiting = [strongSelf.cryptoCompletions copy] ?: @[];
            strongSelf.cryptoCompletions = nil;
            strongSelf.cryptoTask = nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                for (void (^pending)(NSDictionary *, NSString *) in waiting) {
                    pending(info, message);
                }
            });
        }];
    self.cryptoTask = task;
    [task resume];
}

// Runs encrypt-auth.py with JSON on stdin. The token, the plaintext, and the
// public key never appear in argv; only the fixed script path does.
- (void)encryptAuthText:(NSString *)text
                 crypto:(NSDictionary *)crypto
             completion:(void (^)(NSString *encoded, NSString *errorMessage))completion {
    NSString *script = [[self runtimePath] stringByAppendingPathComponent:@"scripts/encrypt-auth.py"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:script]) {
        completion(nil, @"The bundled encryption helper is missing.");
        return;
    }
    NSError *jsonError = nil;
    NSData *input = [NSJSONSerialization dataWithJSONObject:@{
        @"n": crypto[@"n"], @"e": crypto[@"e"], @"text": text
    } options:0 error:&jsonError];
    if (!input || jsonError) {
        completion(nil, @"Could not prepare encrypted authentication.");
        return;
    }

    NSTask *task = [[NSTask alloc] init];
    task.launchPath = @"/usr/bin/python3";
    task.arguments = @[script];
    task.environment = [self appEnvironment];
    NSPipe *stdinPipe = [NSPipe pipe];
    NSPipe *stdoutPipe = [NSPipe pipe];
    NSPipe *stderrPipe = [NSPipe pipe];
    task.standardInput = stdinPipe;
    task.standardOutput = stdoutPipe;
    task.standardError = stderrPipe;

    NSMutableData *stdoutData = [NSMutableData data];
    NSMutableData *stderrData = [NSMutableData data];
    stdoutPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *chunk = [handle availableData];
        if (chunk.length) {
            [stdoutData appendData:chunk];
        }
    };
    stderrPipe.fileHandleForReading.readabilityHandler = ^(NSFileHandle *handle) {
        NSData *chunk = [handle availableData];
        if (chunk.length) {
            [stderrData appendData:chunk];
        }
    };
    [task setTerminationHandler:^(NSTask *finished) {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil;
        stderrPipe.fileHandleForReading.readabilityHandler = nil;
        NSString *base64 = [self trim:[[NSString alloc] initWithData:stdoutData encoding:NSUTF8StringEncoding] ?: @""];
        NSString *errorText = [self lastOutputLine:[[NSString alloc] initWithData:stderrData encoding:NSUTF8StringEncoding] ?: @""];
        if (finished.terminationStatus != 0 || !base64.length) {
            completion(nil, errorText.length ? errorText : @"Could not encrypt the master token.");
            return;
        }
        NSRegularExpression *base64Check = [NSRegularExpression regularExpressionWithPattern:@"^[A-Za-z0-9+/]+={0,2}$"
                                                                                     options:0 error:nil];
        if (base64.length % 4 != 0 ||
            [base64Check numberOfMatchesInString:base64 options:0 range:NSMakeRange(0, base64.length)] != 1) {
            completion(nil, @"The encryption helper returned invalid output.");
            return;
        }
        completion(base64, nil);
    }];

    @try {
        [task launch];
        [[stdinPipe fileHandleForWriting] writeData:input];
        [[stdinPipe fileHandleForWriting] closeFile];
    } @catch (NSException *exception) {
        stdoutPipe.fileHandleForReading.readabilityHandler = nil;
        stderrPipe.fileHandleForReading.readabilityHandler = nil;
        completion(nil, [exception reason] ?: @"Could not run the encryption helper.");
        return;
    }
    self.authEncryptTask = task;
}

- (void)cancelPendingAuth {
    // Invalidate the previous operation's cleanup block so a late completion
    // cannot clear the state of a newer request.
    self.authGeneration += 1;
    void (^cancel)(void) = self.authCancel;
    self.authCancel = nil;
    if (cancel) {
        cancel();
    }
}

- (void)apiPost:(NSString *)path body:(NSDictionary *)body completion:(void (^)(NSDictionary *json))completion {
    [self cancelPendingAuth];
    NSInteger generation = self.authGeneration;

    __block BOOL finished = NO;
    __weak typeof(self) weakSelf = self;
    void (^finish)(NSDictionary *) = ^(NSDictionary *result) {
        if (finished) {
            return;
        }
        finished = YES;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (weakSelf.authGeneration == generation) {
                weakSelf.authCancel = nil;
                weakSelf.authEncryptTask = nil;
                weakSelf.authRequestTask = nil;
            }
            completion(result);
        });
    };
    void (^cancelOperation)(void) = ^{
        if (finished) {
            return;
        }
        NSTask *encrypt = weakSelf.authEncryptTask;
        if (encrypt.isRunning) {
            [encrypt terminate];
        }
        [weakSelf.authRequestTask cancel];
        [weakSelf.cryptoTask cancel];
        finish(@{@"ok": @NO, @"message": @"Request timed out or was cancelled."});
    };
    self.authCancel = cancelOperation;
    // One deadline covers key fetch, local encryption, and the network call.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(8.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (!finished) {
            cancelOperation();
        }
    });

    [self fetchCryptoInfo:^(NSDictionary *crypto, NSString *keyError) {
        if (!crypto) {
            finish(@{@"ok": @NO, @"message": keyError ?: @"Could not get the server encryption key."});
            return;
        }
        NSString *token = [self token];
        if (!token.length) {
            finish(@{@"ok": @NO, @"message": @"The master token is unavailable."});
            return;
        }
        NSString *nonce = [self trim:[self runCommand:@"/usr/bin/openssl" arguments:@[@"rand", @"-hex", @"16"]]];
        if (nonce.length != 32) {
            nonce = [[[NSUUID UUID] UUIDString] stringByReplacingOccurrencesOfString:@"-" withString:@""];
        }
        NSString *payload = [NSString stringWithFormat:@"%@\n%ld\n%@",
            token, (long)[[NSDate date] timeIntervalSince1970], nonce];
        [self encryptAuthText:payload crypto:crypto completion:^(NSString *encoded, NSString *encryptError) {
            if (!encoded) {
                NSString *message = encryptError ?: @"Could not encrypt the master token.";
                dispatch_async(dispatch_get_main_queue(), ^{
                    [self showAlert:@"Cannot authenticate" message:[NSString stringWithFormat:@"%@ Nothing was sent.", message]];
                });
                finish(@{@"ok": @NO, @"message": message});
                return;
            }
            NSString *host = self.currentHost ?: [self lanIP];
            NSString *port = self.currentPort ?: [self currentPortValue];
            NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"http://%@:%@%@", host, port, path]];
            NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url
                                                                  cachePolicy:NSURLRequestReloadIgnoringLocalCacheData
                                                              timeoutInterval:8.0];
            request.HTTPMethod = @"POST";
            [request setValue:encoded forHTTPHeaderField:@"X-MacSide-Auth"];
            [request setValue:@"rsa-oaep-sha256" forHTTPHeaderField:@"X-MacSide-Enc"];
            [request setValue:@"application/json" forHTTPHeaderField:@"Content-Type"];
            request.HTTPBody = [NSJSONSerialization dataWithJSONObject:body options:0 error:nil];

            NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request
                completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
                    NSMutableDictionary *result = [NSMutableDictionary dictionary];
                    NSInteger status = [(NSHTTPURLResponse *)response statusCode];
                    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data ?: [NSData data] options:0 error:nil];
                    if (status == 401) {
                        // The server restarted: drop the cached public key so
                        // the next call fetches its new one.
                        NSDictionary *fresh = [self validatedCryptoInfo:json];
                        self.cryptoInfo = fresh;
                    }
                    if (error) {
                        result[@"ok"] = @NO;
                        result[@"message"] = error.localizedDescription ?: @"Network error.";
                    } else if (status >= 200 && status < 300 && [json isKindOfClass:[NSDictionary class]]) {
                        result[@"ok"] = @YES;
                        result[@"message"] = json[@"message"] ?: @"Done.";
                    } else {
                        result[@"ok"] = @NO;
                        result[@"message"] = json[@"message"] ?: [NSString stringWithFormat:@"Server returned %ld.", (long)status];
                    }
                    finish(result);
                }];
            self.authRequestTask = task;
            [task resume];
        }];
    }];
}

- (void)approveSelectedDevice {
    if (!self.selectedDevice) {
        return;
    }
    NSString *secret = self.selectedDevice[@"secret"];
    if (self.serverTask) {
        [self apiPost:@"/pair/approve" body:@{@"secret": secret, @"name": self.selectedDevice[@"name"]}
           completion:^(NSDictionary *json) {
               [self updateDeviceStatus:[json[@"ok"] boolValue] ? @"Device approved." : (json[@"message"] ?: @"Could not approve device.")];
               [self reloadDevices];
           }];
        return;
    }
    NSMutableDictionary *data = [self readDevicesFile];
    NSMutableDictionary *pending = data[@"pending"];
    NSMutableDictionary *approved = data[@"approved"];
    NSDictionary *loadedEntry = pending[secret];
    if (loadedEntry) {
        // Approval always lands at Trusted, whatever the pending entry held.
        NSMutableDictionary *entry = [loadedEntry mutableCopy];
        entry[@"status"] = @"trusted";
        entry[@"role"] = @"device";
        approved[secret] = entry;
        [pending removeObjectForKey:secret];
        [self writeDevicesFile:data];
        [self updateDeviceStatus:@"Device approved."];
        [self reloadDevices];
    } else {
        [self updateDeviceStatus:@"Pending request no longer exists."];
    }
}

- (void)removeSelectedDevice {
    if (!self.selectedDevice) {
        return;
    }
    // Capture the target BEFORE the confirmation modal: a devices refresh
    // during/after the modal must never retarget the removal at whatever
    // happens to be selected when the user clicks Remove.
    BOOL pending = [self.selectedDevice[@"status"] isEqualToString:@"Pending"];
    NSString *secret = self.selectedDevice[@"secret"];
    if (!secret.length) {
        return;
    }
    NSString *name = self.selectedDevice[@"name"] ?: @"this device";
    NSString *target = [NSString stringWithFormat:@"%@ (%@)", name, [self maskedSecret:secret]];
    NSString *message = pending
        ? [NSString stringWithFormat:@"Deny the pending request from %@?", target]
        : [NSString stringWithFormat:@"Remove %@ from trusted devices? It will need to pair again.", target];
    if (![self confirm:@"Remove device" message:message ok:@"Remove"]) {
        return;
    }
    NSString *path = pending ? @"/pair/deny" : @"/pair/revoke";

    if (self.serverTask) {
        [self apiPost:path body:@{@"secret": secret}
           completion:^(NSDictionary *json) {
               [self updateDeviceStatus:[json[@"ok"] boolValue] ? @"Device access removed." : (json[@"message"] ?: @"Could not remove device.")];
               [self reloadDevices];
           }];
        return;
    }
    NSMutableDictionary *data = [self readDevicesFile];
    NSMutableDictionary *bucket = data[pending ? @"pending" : @"approved"];
    if (bucket[secret]) {
        [bucket removeObjectForKey:secret];
        [self writeDevicesFile:data];
        [self updateDeviceStatus:@"Device access removed."];
        [self reloadDevices];
    } else {
        [self updateDeviceStatus:@"Device no longer exists."];
    }
}

- (void)deviceStatusPopupChanged:(NSPopUpButton *)sender {
    if (!self.selectedDevice) {
        [self updateDeviceButtons];
        return;
    }
    BOOL pending = [self.selectedDevice[@"status"] isEqualToString:@"Pending"];
    if (pending) {
        [self updateDeviceButtons];
        return;
    }
    // Capture the target and current permission before any modal/async work.
    NSString *secret = self.selectedDevice[@"secret"];
    NSString *name = self.selectedDevice[@"name"] ?: @"this device";
    NSString *current = self.selectedDevice[@"permission"] ?: @"trusted";
    NSString *title = [sender titleOfSelectedItem] ?: @"Trusted";
    NSString *status = [title isEqualToString:@"Spectate"] ? @"spectate"
        : [title isEqualToString:@"Admin/master"] ? @"admin"
        : @"trusted";
    if (!secret.length || [status isEqualToString:current]) {
        [self updateDeviceButtons];
        return;
    }
    if ([status isEqualToString:@"admin"] &&
        ![self confirm:@"Make this device Admin/master?"
                message:[NSString stringWithFormat:@"%@ will get full master-equivalent control of this Mac, including admin-only actions and device management. Only do this for your own device.", name]
                     ok:@"Make admin"]) {
        [self updateDeviceButtons];
        return;
    }
    NSString *doneMessage = [NSString stringWithFormat:@"%@ is now %@.",
        name, [status isEqualToString:@"admin"] ? @"Admin/master"
            : [status isEqualToString:@"spectate"] ? @"Spectate (view only)"
            : @"Trusted"];
    if (self.serverTask) {
        [self apiPost:@"/devices/status" body:@{@"secret": secret, @"status": status}
           completion:^(NSDictionary *json) {
               [self updateDeviceStatus:[json[@"ok"] boolValue] ? doneMessage : (json[@"message"] ?: @"Could not change device permission.")];
               [self reloadDevices];
           }];
        return;
    }
    // Server stopped: edit devices.json directly, mirroring approve/remove.
    NSMutableDictionary *data = [self readDevicesFile];
    NSMutableDictionary *approved = data[@"approved"];
    NSDictionary *existing = approved[secret];
    if (![existing isKindOfClass:[NSDictionary class]]) {
        [self updateDeviceStatus:@"Device no longer exists."];
        [self reloadDevices];
        return;
    }
    NSMutableDictionary *entry = [existing mutableCopy];
    approved[secret] = entry;
    entry[@"status"] = status;
    entry[@"role"] = [status isEqualToString:@"admin"] ? @"admin" : @"device";
    [self writeDevicesFile:data];
    [self updateDeviceStatus:doneMessage];
    [self reloadDevices];
}

#pragma mark - Updates and helpers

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
    NSDictionary *palette = MacSideThemes[[self savedMacTheme]] ?: MacSideThemes[@"standard"];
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




#pragma mark - UI helpers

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
    NSDictionary *palette = MacSideThemes[[self savedMacTheme]] ?: MacSideThemes[@"standard"];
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

- (void)setUpdateLog:(NSString *)string {
    [self setTextView:self.updateLogView string:string];
}

- (void)appendUpdateLog:(NSString *)string {
    [self appendTextView:self.updateLogView string:string];
}

- (void)updateServerStatus:(NSString *)string {
    NSString *state = self.serverStarting ? @"Starting…" : (self.serverTask ? @"Running" : @"Stopped");
    self.serverStatus.stringValue = state;
    self.serverStatusDetail.stringValue = string ?: @"";
    self.headerStatus.stringValue = state;
    self.popoverStatus.stringValue = state;
    self.popoverStatus.toolTip = string ?: @"";
    // NB: an @[...] literal containing a nil element throws. Before the
    // window is built serverStatus/headerStatus are nil, and this method is
    // called from applicationDidFinishLaunching before openControlCenter —
    // the exception aborted launch setup and the window never opened.
    NSMutableArray<NSTextField *> *statusFields = [NSMutableArray array];
    if (self.serverStatus) {
        [statusFields addObject:self.serverStatus];
    }
    if (self.headerStatus) {
        [statusFields addObject:self.headerStatus];
    }
    if (self.popoverStatus) {
        [statusFields addObject:self.popoverStatus];
    }
    for (NSTextField *field in statusFields) {
        [field setAccessibilityLabel:@"Server status"];
        [field setAccessibilityValue:state];
    }
    [self.serverStatusDetail setAccessibilityLabel:@"Server details"];
    [self updateStatusItemBadge];
}

- (void)updateDeviceStatus:(NSString *)string {
    self.deviceStatus.stringValue = string ?: @"";
    [self announceStatus:string];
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

#pragma mark - Guide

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
        NSDictionary *palette = MacSideThemes[[self savedMacTheme]] ?: MacSideThemes[@"standard"];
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

- (void)copyString:(NSString *)value {
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setString:value ?: @"" forType:NSPasteboardTypeString];
    [self announceStatus:@"Copied"];
}

- (void)copySetupURL {
    NSString *url = self.lastConnectionURL;
    if (!url.length && self.setupURLField) {
        url = self.setupURLField.stringValue;
    }
    if (!url.length) {
        [self refreshConnectionInfo];
        url = self.lastConnectionURL ?: (self.setupURLField ? self.setupURLField.stringValue : nil);
    }
    if (!url.length) {
        [self showAlert:@"Copy setup link" message:@"No setup URL is available yet. Start the server and try again."];
        return;
    }
    if (![self confirm:@"Copy setup link?"
               message:@"This link contains the master token. Anyone who gets it can control this Mac. Copy it only to a trusted place."
                    ok:@"Copy link"]) {
        return;
    }
    [self copyString:url];
}

- (void)copyToken {
    NSString *token = [self token];
    if (!token.length) {
        [self showAlert:@"Copy token" message:@"No token is available yet. Start setup and try again."];
        return;
    }
    if (![self confirm:@"Copy master token?"
               message:@"The master token grants full control of this Mac. Copy it only to a trusted place."
                    ok:@"Copy token"]) {
        return;
    }
    [self copyString:token];
}

- (void)copyQRImage {
    NSData *imageData = self.qrView.image ? [self.qrView.image TIFFRepresentation] : nil;
    if (!imageData) {
        return;
    }
    NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
    [pasteboard clearContents];
    [pasteboard setData:imageData forType:NSPasteboardTypeTIFF];
    [self announceStatus:@"QR image copied"];
}

- (void)toggleToken {
    self.tokenVisible = !self.tokenVisible;
    [self updateTokenDisplay];
    [self updateSetupURLFields];
    [self announceStatus:self.tokenVisible ? @"Token revealed" : @"Token hidden"];
}

- (void)openPanel {
    NSURL *url = [NSURL URLWithString:self.setupURLField.stringValue];
    if (url) {
        [[NSWorkspace sharedWorkspace] openURL:url];
    }
}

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
    return [MacSideThemeOrder containsObject:name] ? name : @"standard";
}

- (NSString *)phoneThemeFromFile {
    NSString *path = [[self statePath] stringByAppendingPathComponent:@"ui.json"];
    NSData *data = [NSData dataWithContentsOfFile:path];
    NSDictionary *json = data
        ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil]
        : nil;
    NSString *name = [json isKindOfClass:[NSDictionary class]] ? json[@"phone_theme"] : nil;
    if (![MacSideThemeOrder containsObject:name]) {
        name = [[NSUserDefaults standardUserDefaults] stringForKey:MacSidePhoneThemeDefaultsKey];
    }
    return [MacSideThemeOrder containsObject:name] ? name : @"standard";
}

- (void)savePhoneTheme:(NSString *)name {
    if (![MacSideThemeOrder containsObject:name]) {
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
    NSDictionary *palette = MacSideThemes[name] ?: MacSideThemes[@"standard"];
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
    NSImage *cached = MacSideSwatchCache[cacheKey];
    if (cached) {
        return cached;
    }
    NSDictionary *palette = MacSideThemes[name] ?: MacSideThemes[@"standard"];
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
    MacSideSwatchCache[cacheKey] = image;
    return image;
}

- (NSButton *)themeButtonForTheme:(NSString *)name action:(SEL)action {
    NSButton *button = [[MacSideButton alloc] init];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    button.bezelStyle = NSBezelStyleRounded;
    button.target = self;
    button.action = action;
    button.font = [self fontForSize:11 bold:NO];
    button.tag = (NSInteger)[MacSideThemeOrder indexOfObject:name];
    NSString *label = MacSideThemes[name][@"label"] ?: name;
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
    NSString *name = (sender.tag >= 0 && sender.tag < (NSInteger)MacSideThemeOrder.count)
        ? MacSideThemeOrder[(NSUInteger)sender.tag] : @"standard";
    [[NSUserDefaults standardUserDefaults] setObject:name forKey:MacSideMacThemeDefaultsKey];
    [self applyMacTheme];
}

- (void)choosePhoneTheme:(NSButton *)sender {
    NSString *name = (sender.tag >= 0 && sender.tag < (NSInteger)MacSideThemeOrder.count)
        ? MacSideThemeOrder[(NSUInteger)sender.tag] : @"standard";
    [self savePhoneTheme:name];
    [self refreshThemeButtons];
    [self updateThemeStatus];
}

- (void)refreshThemeButtons {
    NSString *mac = [self savedMacTheme];
    NSString *phone = [self phoneThemeFromFile];
    for (NSButton *button in self.macThemeButtons) {
        NSString *name = MacSideThemeOrder[button.tag];
        BOOL selected = [name isEqualToString:mac];
        button.state = selected ? NSControlStateValueOn : NSControlStateValueOff;
        button.accessibilityValue = selected ? @"Selected" : @"Not selected";
        button.image = [self swatchImageForTheme:name selected:selected];
    }
    for (NSButton *button in self.phoneThemeButtons) {
        NSString *name = MacSideThemeOrder[button.tag];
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
    NSString *mac = MacSideThemes[[self savedMacTheme]][@"label"] ?: @"Standard";
    NSString *phone = MacSideThemes[[self phoneThemeFromFile]][@"label"] ?: @"Standard";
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

    NSTextField *portLabel = [self label:@"Port" size:12 bold:NO];
    self.portField = [[NSTextField alloc] init];
    self.portField.translatesAutoresizingMaskIntoConstraints = NO;
    self.portField.stringValue = @"47829";
    self.portField.font = [self fontForSize:13 bold:NO];
    self.portField.delegate = self;
    [self.portField.widthAnchor constraintEqualToConstant:70].active = YES;
    // Match the button row height so the digits sit centered in the box
    // instead of hugging its bottom edge.
    [self.portField.heightAnchor constraintGreaterThanOrEqualToConstant:26].active = YES;
    self.startButton = [self button:@"Start" action:@selector(startServer)];
    self.stopButton = [self button:@"Stop" action:@selector(stopServer)];
    NSButton *refreshButton = [self button:@"Refresh devices" action:@selector(reloadDevices)];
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
    NSStackView *controls = [NSStackView stackViewWithViews:@[portLabel, self.portField, self.startButton, self.stopButton, refreshButton, sendToPhoneButton]];
    controls.translatesAutoresizingMaskIntoConstraints = NO;
    controls.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    controls.alignment = NSLayoutAttributeCenterY;
    controls.spacing = 8;

    NSTextField *portDisclaimer = [self label:@"Starting on a port kills any process already using it. Use a free port if you do not want that." size:10 bold:NO];
    portDisclaimer.textColor = [NSColor secondaryLabelColor];

    // Keep the header stacked: its two horizontal groups need ~670 px, which
    // is wider than the window's 500 px limit and forced text to overlap.
    NSStackView *top = [NSStackView stackViewWithViews:@[heading, controls, portDisclaimer]];
    top.translatesAutoresizingMaskIntoConstraints = NO;
    top.orientation = NSUserInterfaceLayoutOrientationVertical;
    top.alignment = NSLayoutAttributeLeading;
    top.distribution = NSStackViewDistributionFill;
    top.spacing = 6;
    self.topBar = top;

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

- (void)controlTextDidChange:(NSNotification *)notification {
    if (notification.object == self.portField) {
        // Refresh the setup URL and QR shortly after the port is edited.
        [NSObject cancelPreviousPerformRequestsWithTarget:self
                                                 selector:@selector(refreshConnectionInfo)
                                                   object:nil];
        [self performSelector:@selector(refreshConnectionInfo) withObject:nil afterDelay:0.5];
        return;
    }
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

- (NSView *)serverTabView {
    NSView *view = [[NSView alloc] init];

    self.serverStatus = [self label:@"Stopped" size:14 bold:YES];
    self.serverStatusDetail = [self label:@"Preparing token..." size:12 bold:NO];
    self.serverStatusDetail.textColor = [NSColor secondaryLabelColor];
    NSTextField *urlLabel = [self label:@"Setup URL" size:12 bold:YES];
    self.setupURLField = [self field:@""];
    NSButton *copyURL = [self button:@"Copy URL" action:@selector(copySetupURL)];
    NSButton *open = [self button:@"Open" action:@selector(openPanel)];
    NSStackView *urlRow = [NSStackView stackViewWithViews:@[urlLabel, self.setupURLField, copyURL, open]];
    urlRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    urlRow.alignment = NSLayoutAttributeCenterY;
    urlRow.spacing = 8;
    [self markWrappableRow:urlRow];
    [urlLabel.widthAnchor constraintEqualToConstant:72].active = YES;

    NSTextField *tokenLabel = [self label:@"Master token" size:12 bold:YES];
    self.tokenField = [self field:@""];
    self.revealButton = [self button:@"Reveal" action:@selector(toggleToken)];
    NSButton *copyToken = [self button:@"Copy token" action:@selector(copyToken)];
    NSStackView *tokenRow = [NSStackView stackViewWithViews:@[tokenLabel, self.tokenField, self.revealButton, copyToken]];
    tokenRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    tokenRow.alignment = NSLayoutAttributeCenterY;
    tokenRow.spacing = 8;
    [self markWrappableRow:tokenRow];
    [tokenLabel.widthAnchor constraintEqualToConstant:72].active = YES;

    NSButton *rotate = [self redButton:@"Change QR & master token" action:@selector(requestTokenRotation)];
    NSStackView *rotateRow = [NSStackView stackViewWithViews:@[rotate]];
    rotateRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    rotateRow.alignment = NSLayoutAttributeLeading;

    self.qrView = [[NSImageView alloc] init];
    self.qrView.translatesAutoresizingMaskIntoConstraints = NO;
    self.qrView.imageScaling = NSImageScaleProportionallyUpOrDown;
    [self.qrView.widthAnchor constraintEqualToConstant:160].active = YES;
    [self.qrView.heightAnchor constraintEqualToConstant:160].active = YES;
    [self.qrView setAccessibilityLabel:@"Pairing QR code"];
    [self.qrView setAccessibilityHelp:@"Scan this with the phone camera to pair."];

    NSTextField *qrNote = [self label:@"Scan with the phone camera. Keep this on a trusted Wi-Fi only." size:12 bold:NO];
    qrNote.textColor = [NSColor secondaryLabelColor];
    NSButton *copyQR = [self button:@"Copy QR image" action:@selector(copyQRImage)];
    NSButton *pingPhone = [self button:@"Ping phone" action:@selector(pingPhone:)];
    pingPhone.toolTip = @"Vibrates and rings the phone while MacSide is open in its browser.";
    NSStackView *qrButtons = [NSStackView stackViewWithViews:@[copyQR, pingPhone]];
    qrButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    qrButtons.spacing = 8;
    NSStackView *qrColumn = [NSStackView stackViewWithViews:@[self.qrView, qrNote, qrButtons]];
    qrColumn.orientation = NSUserInterfaceLayoutOrientationVertical;
    qrColumn.alignment = NSLayoutAttributeCenterX;
    qrColumn.spacing = 8;

    NSTextField *logLabel = [self label:@"Server output" size:12 bold:YES];
    NSTextField *logHint = [self label:@"Shown here when actions run from your phone. If something fails, scroll up for the error line." size:11 bold:NO];
    logHint.textColor = [NSColor secondaryLabelColor];
    self.logView = [self textView:@"" editable:NO];
    NSScrollView *logScroll = [self scrollForTextView:self.logView];
    [logScroll.heightAnchor constraintGreaterThanOrEqualToConstant:110].active = YES;
    self.logFollowButton = [self button:@"Following tail" action:@selector(toggleLogFollow:)];
    NSButton *clearLog = [self button:@"Clear" action:@selector(clearServerLog)];
    NSButton *copyLog = [self button:@"Copy" action:@selector(copyServerLog)];
    NSStackView *logButtons = [NSStackView stackViewWithViews:@[self.logFollowButton, clearLog, copyLog]];
    logButtons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    logButtons.spacing = 8;
    [self markWrappableRow:logButtons];

    NSStackView *stack = [NSStackView stackViewWithViews:@[
        self.serverStatus, self.serverStatusDetail, urlRow, tokenRow, rotateRow,
        qrColumn, logLabel, logHint, logButtons, logScroll
    ]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 8;
    [view addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:12],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-12]
    ]];
    return [self scrollableTabView:view];
}

- (NSView *)devicesTabView {
    NSView *view = [[NSView alloc] init];

    NSTextField *intro = [self label:@"Devices with approved access can control this Mac. Pending requests wait here. Devices are read from ~/Library/Application Support/MacSide/state/devices.json. If a phone was just paired, check Server tab → Server output for a pairing request." size:12 bold:NO];
    self.approveDeviceButton = [self button:@"Approve device" action:@selector(approveSelectedDevice)];
    self.removeDeviceButton = [self button:@"Remove device" action:@selector(removeSelectedDevice)];
    NSButton *refresh = [self button:@"Refresh" action:@selector(reloadDevices)];
    NSStackView *buttons = [NSStackView stackViewWithViews:@[refresh, self.approveDeviceButton, self.removeDeviceButton]];
    buttons.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    buttons.spacing = 8;
    [self markWrappableRow:buttons];

    // Selected-device permission: the table's Status column shows the same
    // value; this dropdown changes it for the selected approved device.
    NSTextField *permissionLabel = [self label:@"Device permission:" size:12 bold:YES];
    self.deviceStatusPopup = [[MacSidePopUpButton alloc] init];
    self.deviceStatusPopup.translatesAutoresizingMaskIntoConstraints = NO;
    [self.deviceStatusPopup addItemsWithTitles:@[@"Trusted", @"Spectate", @"Admin/master"]];
    [self.deviceStatusPopup selectItemWithTitle:@"Trusted"];
    self.deviceStatusPopup.target = self;
    self.deviceStatusPopup.action = @selector(deviceStatusPopupChanged:);
    self.deviceStatusPopup.toolTip = @"Trusted: normal approved device. Spectate: view only, cannot run anything. Admin/master: full control, including admin actions.";
    self.deviceStatusPopup.enabled = NO;
    NSTextField *permissionHint = [self label:@"Spectate can only view; Admin/master gets full control." size:11 bold:NO];
    permissionHint.textColor = [NSColor secondaryLabelColor];
    NSStackView *permissionRow = [NSStackView stackViewWithViews:@[permissionLabel, self.deviceStatusPopup, permissionHint]];
    permissionRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    permissionRow.alignment = NSLayoutAttributeCenterY;
    permissionRow.spacing = 8;
    [self markWrappableRow:permissionRow];

    self.deviceTable = [[NSTableView alloc] init];
    self.deviceTable.translatesAutoresizingMaskIntoConstraints = NO;
    self.deviceTable.rowHeight = 28;
    // Alternating system row colors do not follow the selected palette.
    self.deviceTable.usesAlternatingRowBackgroundColors = NO;
    self.deviceTable.dataSource = self;
    self.deviceTable.delegate = self;
    for (NSString *identifier in @[@"status", @"name", @"device", @"added"]) {
        NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
        column.title = [identifier capitalizedString];
        NSDictionary<NSString *, NSNumber *> *widths = @{
            @"status": @80, @"name": @160, @"device": @110, @"added": @180
        };
        column.width = widths[identifier].unsignedIntegerValue;
        column.sortDescriptorPrototype = [NSSortDescriptor sortDescriptorWithKey:identifier ascending:YES];
        [self.deviceTable addTableColumn:column];
    }
    NSScrollView *tableScroll = [[NSScrollView alloc] init];
    tableScroll.translatesAutoresizingMaskIntoConstraints = NO;
    tableScroll.hasVerticalScroller = YES;
    tableScroll.hasHorizontalScroller = YES;
    tableScroll.borderType = NSBezelBorder;
    tableScroll.documentView = self.deviceTable;
    [tableScroll.heightAnchor constraintGreaterThanOrEqualToConstant:280].active = YES;

    self.deviceEmptyLabel = [self label:@"No devices yet. Pair a phone and its request will appear here." size:13 bold:NO];
    self.deviceEmptyLabel.alignment = NSTextAlignmentCenter;
    self.deviceEmptyLabel.hidden = YES;

    self.deviceStatus = [self label:@"" size:12 bold:NO];
    self.deviceStatus.textColor = [NSColor secondaryLabelColor];

    NSTextField *loginTitle = [self label:@"Launch at login" size:13 bold:YES];
    self.launchAtLoginButton = [self button:@"Start MacSide at login"
                                     action:@selector(toggleLaunchAtLogin:)];
    [self.launchAtLoginButton setButtonType:NSButtonTypeSwitch];
    self.launchAtLoginButton.toolTip = @"Opens MacSide in the menu bar at login so a trusted Wi-Fi can start the server automatically.";
    self.launchAtLoginStatus = [self label:@"" size:12 bold:NO];
    self.launchAtLoginStatus.textColor = [NSColor secondaryLabelColor];
    self.launchAtLoginStatus.maximumNumberOfLines = 0;
    self.launchAtLoginStatus.lineBreakMode = NSLineBreakByWordWrapping;
    NSStackView *loginBox = [NSStackView stackViewWithViews:@[
        loginTitle, self.launchAtLoginButton, self.launchAtLoginStatus
    ]];
    loginBox.orientation = NSUserInterfaceLayoutOrientationVertical;
    loginBox.alignment = NSLayoutAttributeLeading;
    loginBox.spacing = 6;
    [self markWrappableRow:loginBox];

    NSStackView *stack = [NSStackView stackViewWithViews:@[intro, buttons, permissionRow, tableScroll, self.deviceStatus, loginBox]];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.spacing = 12;
    [view addSubview:stack];
    // The empty-state label is centered on the table's scroll view, so it must
    // join the hierarchy after the stack puts that scroll view in the tree.
    [view addSubview:self.deviceEmptyLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.deviceEmptyLabel.centerXAnchor constraintEqualToAnchor:tableScroll.centerXAnchor],
        [self.deviceEmptyLabel.centerYAnchor constraintEqualToAnchor:tableScroll.centerYAnchor],
        [self.deviceEmptyLabel.widthAnchor constraintLessThanOrEqualToAnchor:tableScroll.widthAnchor constant:-24]
    ]];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:view.topAnchor constant:16],
        [stack.leadingAnchor constraintEqualToAnchor:view.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:view.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:view.bottomAnchor constant:-16]
    ]];
    return [self scrollableTabView:view];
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

- (NSView *)themesTabView {
    NSView *view = [[NSView alloc] init];

    NSTextField *intro = [self label:@"Pick a theme card for this Mac app and for phones that have not chosen yet." size:12 bold:NO];

    NSTextField *macTitle = [self label:@"Mac window colors" size:13 bold:YES];
    NSTextField *macNote = [self label:@"Highlighted card is active (this app only)." size:11 bold:NO];
    macNote.textColor = [NSColor secondaryLabelColor];
    NSMutableArray *macButtons = [NSMutableArray array];
    for (NSString *name in MacSideThemeOrder) {
        [macButtons addObject:[self themeButtonForTheme:name action:@selector(chooseMacTheme:)]];
    }
    self.macThemeButtons = macButtons;
    NSGridView *macGrid = [self themeGridForButtons:macButtons];

    NSTextField *phoneTitle = [self label:@"Phone color for new phones" size:13 bold:YES];
    NSTextField *phoneNote = [self label:@"Default for phones with no saved color." size:11 bold:NO];
    phoneNote.textColor = [NSColor secondaryLabelColor];
    NSMutableArray *phoneButtons = [NSMutableArray array];
    for (NSString *name in MacSideThemeOrder) {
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
