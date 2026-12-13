// topbar.m — top bar controls row
// Port label and port field, Start, Stop, Refresh devices, Send to phone,
// and the "Starting on a port kills any process..." disclaimer.
// (Title/status stay in window.m.)

#import "../appdelegate.h"

@implementation MacSideAppDelegate (TopBar)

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


- (NSStackView *)topBarWithHeading:(NSStackView *)heading {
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
    return top;
}
@end
