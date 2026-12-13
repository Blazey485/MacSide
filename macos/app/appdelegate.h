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

// Internal shared header for the MacSide app delegate split: every segment
// file imports this, the @interface carries all state properties, and the
// method declarations below are the selectors other files may call. This is
// not a public API — it only exists so the per-segment implementations can
// live in separate translation units.

// User-defaults keys and view identifiers (defined once in app.m).
extern NSString *const MacSideMacThemeDefaultsKey;
extern NSString *const MacSidePhoneThemeDefaultsKey;
extern NSString *const MacSideSafeNetworksKey;
extern NSString *const MacSideAutoStartSafeWiFiKey;
extern NSString *const MacSideAutomationGrantedKey;
extern NSString *const MacSideLocationGrantedKey;
extern NSString *const MacSideBluetoothGrantedKey;
// Views tagged with this identifier are themed as raised cards (see
// applyThemeToView:): control background, line border, rounded corners.
extern NSString *const MacSideCardIdentifier;
// Scroll views tagged with this identifier are themed as sunken log panels.
extern NSString *const MacSideLogPanelIdentifier;
// Rows tagged with this identifier switch to a vertical layout at narrow widths.
extern NSString *const MacSideWrappableRowIdentifier;

// Theme definitions live in tabs/themes.m behind these accessors; there is a
// single definition site for the palettes, order list, and swatch cache.
NSArray<NSString *> *MacSideThemeOrderList(void);
NSDictionary<NSString *, NSDictionary *> *MacSideThemesDictionary(void);
NSMutableDictionary<NSString *, NSImage *> *MacSideSwatchCacheDictionary(void);
void MacSideLoadThemeDefinitions(void);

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

@interface MacSideFlippedView : NSView
@end

@interface MacSidePopUpButton : NSPopUpButton
@end

@interface MacSideDropButton : MacSideButton <NSDraggingDestination>
@property (nonatomic, copy) void (^dropHandler)(NSArray<NSURL *> *urls);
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

// App core, lifecycle, paths and process helpers — implemented by the
// primary class (app.m), so these stay in the main @interface.
// --- App core, lifecycle, paths and process helpers ---
+ (void)initialize;
- (void)applicationDidFinishLaunching:(NSNotification *)notification;
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)sender;
- (void)applicationWillTerminate:(NSNotification *)notification;
- (BOOL)applicationShouldHandleReopen:(NSApplication *)sender hasVisibleWindows:(BOOL)flags;
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender;
- (void)buildMenu;
- (void)applyAppIcon;
- (NSString *)runtimePath;
- (NSString *)supportPath;
- (NSString *)statePath;
- (void)chmodPath:(NSString *)path mode:(mode_t)mode;
- (NSDictionary *)updateEnvironment;
- (NSDictionary *)appEnvironment;
- (NSString *)trim:(NSString *)value;
- (NSString *)runCommand:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments;
- (NSString *)lastOutputLine:(NSString *)output;
- (NSString *)lastOutputLines:(NSString *)output count:(NSUInteger)count;
- (NSInteger)runCommand:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments environment:(NSDictionary *)environment output:(NSString **)output;
- (NSString *)runCommand:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments environment:(NSDictionary *)environment;
- (void)runCommandAsync:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments completion:(void (^)(NSString *output, NSInteger status))completion;
- (void)runCommandAsync:(NSString *)launchPath arguments:(NSArray<NSString *> *)arguments environment:(NSDictionary *)environment completion:(void (^)(NSString *output, NSInteger status))completion;
- (void)requestNotificationPermissionIfNeeded;
- (void)notifyTrustedWiFi:(NSString *)ssid running:(BOOL)running;
- (void)dealloc;
@end

// Remaining groups are declared in category interfaces matching the
// category implementation in each segment file.
// --- Controls (widget factories, notices/alerts, log helpers) ---
@interface MacSideAppDelegate (Controls)
- (NSFont *)fontForSize:(CGFloat)size bold:(BOOL)bold;
- (NSTextField *)label:(NSString *)text size:(CGFloat)size bold:(BOOL)bold;
- (NSTextField *)field:(NSString *)text;
- (NSButton *)button:(NSString *)title action:(SEL)action;
- (NSButton *)redButton:(NSString *)title action:(SEL)action;
- (void)ensureInAppNotice;
- (void)applyNoticeTheme:(NSDictionary *)palette;
- (void)showInAppNoticeTitle:(NSString *)title message:(NSString *)message;
- (void)dismissInAppNotice;
- (NSTextView *)textView:(NSString *)text editable:(BOOL)editable;
- (NSScrollView *)scrollForTextView:(NSTextView *)textView;
- (void)markWrappableRow:(NSStackView *)stack;
- (void)constrainLabelsToContentWidth:(NSView *)view content:(NSView *)content;
- (NSScrollView *)scrollableTabView:(NSView *)content;
- (NSString *)redactedLogString:(NSString *)string;
- (void)appendTextView:(NSTextView *)view string:(NSString *)string;
- (void)appendServerLog:(NSString *)string;
- (void)clearServerLog;
- (void)copyServerLog;
- (void)toggleLogFollow:(NSButton *)sender;
- (void)setTextView:(NSTextView *)view string:(NSString *)string;
- (void)announceStatus:(NSString *)message;
- (BOOL)confirm:(NSString *)title message:(NSString *)message ok:(NSString *)ok;
- (NSModalResponse)runModalAlert:(NSAlert *)alert;
- (void)showAlert:(NSString *)title message:(NSString *)message;
@end

// --- Top bar ---
@interface MacSideAppDelegate (TopBar)
- (NSStackView *)topBarWithHeading:(NSStackView *)heading;
- (void)controlTextDidChange:(NSNotification *)notification;
@end

// --- Guide ---
@interface MacSideAppDelegate (Guide)
- (NSAttributedString *)guideAttributedString;
- (void)showGuideTab;
- (void)dismissGuide;
- (NSView *)guideTabView;
@end

// --- Menu bar ---
@interface MacSideAppDelegate (MenuBar)
- (void)installQuitShortcut;
- (NSImage *)statusItemImage;
- (NSImage *)statusItemBadgeImageFromImage:(NSImage *)base;
- (void)updateStatusItemBadge;
- (void)buildStatusBar;
- (void)popoverDidClose:(NSNotification *)notification;
- (void)togglePopover:(id)sender;
- (NSView *)popoverView;
@end

// --- Window ---
@interface MacSideAppDelegate (Window)
- (void)ensureControlCenterWindow;
- (void)openControlCenter;
- (void)windowWillClose:(NSNotification *)notification;
- (void)quitAndReopen;
- (void)applyWrappableOrientation:(BOOL)vertical inView:(NSView *)view;
- (void)updateResponsiveLayout;
- (NSSize)windowWillResize:(NSWindow *)sender toSize:(NSSize)frameSize;
- (void)keepWindowOnScreen;
- (void)windowDidResize:(NSNotification *)notification;
- (void)windowDidChangeScreen:(NSNotification *)notification;
- (void)windowDidMove:(NSNotification *)notification;
- (void)buildWindow;
- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem;
- (void)refreshTabContent;
- (void)addTab:(NSString *)title view:(NSView *)view;
@end

// --- Server tab and server control ---
@interface MacSideAppDelegate (Server)
- (NSString *)tokenFromFile;
- (NSString *)pairCodeFromFile;
- (NSString *)token;
- (NSString *)lanIP;
- (NSString *)currentPortValue;
- (NSString *)maskedSetupURL:(NSString *)url;
- (void)updateSetupURLFields;
- (void)refreshConnectionInfo;
- (NSImage *)qrImageForString:(NSString *)value;
- (void)updateTokenDisplay;
- (void)requestTokenRotation;
- (void)rotateToken;
- (BOOL)validPort:(NSString *)port;
- (void)pingPhone:(id)sender;
- (void)sendToPhone:(id)sender;
- (void)stageTransferURLs:(NSArray<NSURL *> *)urls;
- (void)stageTransferFileAtURL:(NSURL *)url;
- (NSURL *)zipDirectoryAtURL:(NSURL *)dirURL error:(NSError **)error;
- (void)uploadTransferData:(NSData *)data name:(NSString *)name kind:(NSString *)kind;
- (void)uploadTransferBody:(NSData *)body name:(NSString *)name hosts:(NSArray<NSString *> *)hosts hostIndex:(NSUInteger)hostIndex port:(NSString *)port token:(NSString *)token;
- (void)keepAwakeForMinutes:(NSInteger)minutes;
- (void)keepAwake10m;
- (void)keepAwake20m;
- (void)keepAwake30m;
- (void)keepAwake1h;
- (void)keepAwake2h;
- (void)stopKeepAwake;
- (void)freePort:(NSString *)port;
- (void)startServer;
- (void)probeServerHealthForTask:(NSTask *)expected port:(NSString *)port attempt:(NSInteger)attempt;
- (void)stopServer;
- (void)updateButtons;
- (void)updateServerStatus:(NSString *)string;
- (void)copyString:(NSString *)value;
- (void)copySetupURL;
- (void)copyToken;
- (void)copyQRImage;
- (void)toggleToken;
- (void)openPanel;
- (NSView *)serverTabView;
@end

// --- Devices tab and crypto auth ---
@interface MacSideAppDelegate (Devices)
- (NSString *)maskedSecret:(NSString *)secret;
- (NSMutableDictionary *)readDevicesFile;
- (void)writeDevicesFile:(NSDictionary *)data;
- (NSInteger)pendingDeviceCount;
- (void)updateDeviceSummary;
- (void)reloadDevices;
- (void)startPairRequestWatcher;
- (void)stopPairRequestWatcher;
- (void)checkForPairingRequests;
- (void)promptForPairingRequest:(NSDictionary *)entry secret:(NSString *)secret;
- (void)startDevicesRefreshTimer;
- (void)stopDevicesRefreshTimer;
- (void)pollDevices;
- (void)approveFirstPendingDevice;
- (void)tableView:(NSTableView *)tableView sortDescriptorsDidChange:(NSArray<NSSortDescriptor *> *)oldDescriptors;
- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView;
- (id)tableView:(NSTableView *)tableView objectValueForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (void)tableView:(NSTableView *)tableView willDisplayCell:(id)cell forTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row;
- (void)tableViewSelectionDidChange:(NSNotification *)notification;
- (void)updateDeviceButtons;
- (NSDictionary *)validatedCryptoInfo:(id)object;
- (void)fetchCryptoInfo:(void (^)(NSDictionary *info, NSString *errorMessage))completion;
- (void)encryptAuthText:(NSString *)text crypto:(NSDictionary *)crypto completion:(void (^)(NSString *encoded, NSString *errorMessage))completion;
- (void)cancelPendingAuth;
- (void)apiPost:(NSString *)path body:(NSDictionary *)body completion:(void (^)(NSDictionary *json))completion;
- (void)approveSelectedDevice;
- (void)removeSelectedDevice;
- (void)deviceStatusPopupChanged:(NSPopUpButton *)sender;
- (void)updateDeviceStatus:(NSString *)string;
- (NSView *)devicesTabView;
@end

// --- Updates tab ---
@interface MacSideAppDelegate (Updates)
- (void)applyPendingAppUpdate;
- (void)updateVersionLabel;
- (NSDictionary *)jsonFromOutput:(NSString *)output;
- (NSString *)readableReleaseNotes:(NSString *)notes;
- (void)appendReleaseNotesSummaryToLog:(NSString *)versionText notes:(NSString *)notesText;
- (void)setUpdateStatusText:(NSString *)text kind:(NSString *)kind;
- (void)applyUpdateStatusColor;
- (void)autoUpdate;
- (void)checkForUpdates;
- (void)runUpdateCheckWithAutoInstall:(BOOL)autoInstall;
- (void)installUpdateButtonPressed;
- (void)openReleaseNotes;
- (void)installUpdateWithConfirmation:(BOOL)confirm;
- (void)refreshAutoUpdateDetail;
- (void)toggleAutoUpdate;
- (void)setUpdateLog:(NSString *)string;
- (void)appendUpdateLog:(NSString *)string;
- (NSView *)updatesCardWithViews:(NSArray<NSView *> *)views;
- (NSView *)updatesTabView;
@end

// --- Helpers tab ---
@interface MacSideAppDelegate (Helpers)
- (NSString *)shellQuote:(NSString *)value;
- (NSString *)helperCommandPrefix;
- (void)installAddons;
- (void)uninstallAddons;
- (NSView *)helpersTabView;
@end

// --- Permissions tab ---
@interface MacSideAppDelegate (Permissions)
- (void)resetPermissionPrompts;
- (void)requestAllPermissions;
- (void)requestScreenRecordingPermission;
- (void)requestAccessibilityPermission;
- (void)requestAutomationPermission;
- (void)requestBluetoothPermission;
- (void)openLocationSettings;
- (void)requestLocationPermission;
- (void)beginPermissionFlowForKind:(NSString *)kind;
- (NSString *)permissionKindForTag:(NSInteger)tag;
- (NSString *)permissionBaseTitleForKind:(NSString *)kind;
- (NSString *)permissionTitleForKind:(NSString *)kind;
- (NSString *)permissionMessageForKind:(NSString *)kind;
- (NSString *)permissionSettingsURLForKind:(NSString *)kind;
- (void)showNextPermissionPrompt;
- (void)advancePermissionFlow;
- (void)waitForPermissionKind:(NSString *)kind;
- (void)checkPermissionWait:(NSTimer *)timer;
- (void)checkAutomationPermissionOnce;
- (BOOL)permissionsTabSelected;
- (BOOL)permissionsTabIsVisible;
- (void)startPermissionStatusPolling;
- (void)stopPermissionStatusPolling;
- (void)updatePermissionStatusPollingForTab:(NSString *)identifier;
- (void)refreshPermissionCheckmarksAsync;
- (BOOL)realLocationAuthorized;
- (void)triggerPermissionForKind:(NSString *)kind;
- (BOOL)permissionGrantedForKind:(NSString *)kind;
- (void)openPrivacySettings;
- (void)resetAppToDefault;
- (void)setPermissionLog:(NSString *)string;
- (void)appendPermissionLog:(NSString *)string;
- (void)refreshPermissionCheckmarks;
- (NSView *)permissionsTabView;
@end

// --- Themes ---
@interface MacSideAppDelegate (Themes)
- (NSColor *)colorWithHex:(NSString *)hex;
- (NSColor *)themeColor:(NSString *)key palette:(NSDictionary *)palette;
- (CGColorRef)themeCGColor:(NSString *)key palette:(NSDictionary *)palette;
- (NSString *)savedMacTheme;
- (NSString *)phoneThemeFromFile;
- (void)savePhoneTheme:(NSString *)name;
- (void)applyThemeToView:(NSView *)view palette:(NSDictionary *)palette;
- (void)applyMacTheme;
- (NSImage *)swatchImageForTheme:(NSString *)name selected:(BOOL)selected;
- (NSButton *)themeButtonForTheme:(NSString *)name action:(SEL)action;
- (NSGridView *)themeGridForButtons:(NSArray<NSButton *> *)buttons;
- (void)chooseMacTheme:(NSButton *)sender;
- (void)choosePhoneTheme:(NSButton *)sender;
- (void)refreshThemeButtons;
- (void)updateThemeStatus;
- (NSView *)themesTabView;
@end

// --- Wi-Fi tab ---
@interface MacSideAppDelegate (WiFi)
- (NSString *)wifiScriptPath;
- (NSString *)coreWLANSSID;
- (NSArray<NSString *> *)safeNetworks;
- (void)saveSafeNetworks:(NSArray<NSString *> *)networks;
- (BOOL)autoStartOnSafeWiFi;
- (NSString *)safeWiFiSummary;
- (NSString *)selectedSafeNetwork:(NSPopUpButton *)popup;
- (void)refreshSafeNetworkUI;
- (void)toggleAutoStartSafeWiFi:(NSButton *)sender;
- (void)markCurrentNetworkSafe;
- (void)removeSelectedSafeNetwork:(id)sender;
- (void)startWiFiMonitor;
- (void)startWiFiPathMonitor;
- (void)stopWiFiPathMonitor;
- (void)refreshWiFiState;
- (void)handleWiFiSSID:(NSString *)ssid;
- (void)handleJoinedWiFi:(NSString *)ssid;
- (void)maybeAutoStartServer;
- (NSString *)launchAgentPath;
- (BOOL)launchAgentInstalled;
- (BOOL)writeLaunchAgent:(NSString **)errorMessage;
- (BOOL)removeLaunchAgent:(NSString **)errorMessage;
- (BOOL)launchAtLoginEnabled;
- (NSString *)launchAtLoginStatusText;
- (void)refreshLaunchAtLoginUI;
- (BOOL)registerLaunchAtLogin:(BOOL)enabled errorMessage:(NSString **)errorMessage;
- (void)toggleLaunchAtLogin:(NSButton *)sender;
- (NSView *)wifiTabView;
@end
