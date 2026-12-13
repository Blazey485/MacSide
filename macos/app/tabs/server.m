// server.m — Server tab
// Server tab view, server start/stop control, token, setup URL and QR
// handling, ping phone, and send-to-phone actions.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (Server)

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

@end
