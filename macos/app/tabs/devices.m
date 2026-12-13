// devices.m — Devices tab
// Devices tab view and table, approve/remove actions, device status,
// and the crypto auth flow for pairing.

#import "../appdelegate.h"

@implementation MacSideAppDelegate (Devices)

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
        NSDictionary *palette = MacSideThemesDictionary()[[self savedMacTheme]] ?: MacSideThemesDictionary()[@"standard"];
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

- (void)updateDeviceStatus:(NSString *)string {
    self.deviceStatus.stringValue = string ?: @"";
    [self announceStatus:string];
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

@end
