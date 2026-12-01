// Native Objective-C port of FishTaskLedger.cs — preserves exact file schema,
// per-chat completion deduplication, read receipts, and remote host metadata.
#import <Foundation/Foundation.h>

@interface FishNativeTaskLedger : NSObject
@property(nonatomic, copy, readonly) NSString *storagePath;
@property(nonatomic, assign, readonly) BOOL hasSnapshot;
@property(nonatomic, copy, readonly) NSArray<NSDictionary *> *activeTasks;
@property(nonatomic, copy, readonly) NSArray<NSDictionary *> *completedTasks;
@property(nonatomic, copy, readonly) NSString *jsonString;
- (instancetype)initWithStoragePath:(NSString *)storagePath;
- (BOOL)updateWithJSON:(NSString *)json now:(double)now;
- (BOOL)acknowledgeNotificationID:(NSString *)notificationID;
- (NSString *)chatIDForTaskID:(NSString *)taskID;
@end

static BOOL FishFiniteDouble(id val, double *outVal) {
    if (![val isKindOfClass:NSNumber.class]) return NO;
    double d = [val doubleValue];
    if (isnan(d) || isinf(d)) return NO;
    if (outVal) *outVal = d;
    return YES;
}

static NSString *FishCleanString(id raw, NSUInteger limit) {
    if (![raw isKindOfClass:NSString.class]) return @"";
    NSString *s = (NSString *)raw;
    if (s.length <= limit) return s;
    NSRange r = [s rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, limit)];
    if (r.length > limit && limit > 0) {
        unichar c = [s characterAtIndex:limit - 1];
        if (CFStringIsSurrogateHighCharacter(c)) return [s substringToIndex:limit - 1];
        return [s substringToIndex:limit];
    }
    return [s substringWithRange:r];
}

static NSString *FishCanonicalUUID(id raw) {
    if (![raw isKindOfClass:NSString.class]) return nil;
    NSUUID *u = [[NSUUID alloc] initWithUUIDString:(NSString *)raw];
    return u ? u.UUIDString.lowercaseString : nil;
}

static NSString *FishCompletionKey(NSDictionary *item) {
    NSString *sid = item[@"session_id"] ?: @"";
    NSString *turn = item[@"turn_id"] ?: @"";
    if (turn.length > 0) return [NSString stringWithFormat:@"%@\n%@", sid, turn];
    return [NSString stringWithFormat:@"%@\nlegacy:%.17g", sid, [item[@"updated_at"] doubleValue]];
}

static NSMutableDictionary *FishNormalizeTask(NSDictionary *src) {
    NSString *chat = FishCanonicalUUID(src[@"session_id"]);
    if (!chat) return nil;
    NSString *orig = FishCanonicalUUID(src[@"source_chat_id"]) ?: chat;
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"session_id"] = chat;
    d[@"chat_id"] = chat;
    d[@"turn_id"] = FishCleanString(src[@"turn_id"], 256);
    d[@"title"] = FishCleanString(src[@"title"], 160);
    d[@"summary"] = FishCleanString(src[@"summary"], 120);
    d[@"message"] = FishCleanString(src[@"message"], 600);
    d[@"host_id"] = FishCleanString(src[@"host_id"], 128);
    d[@"host_name"] = FishCleanString(src[@"host_name"], 80);
    d[@"source_chat_id"] = orig;
    d[@"project_id"] = FishCleanString(src[@"project_id"], 256);
    d[@"project_name"] = FishCleanString(src[@"project_name"], 80);
    d[@"state"] = [src[@"state"] isKindOfClass:NSString.class] ? src[@"state"] : @"";
    d[@"completion_key"] = [src[@"completion_key"] isKindOfClass:NSString.class] ? src[@"completion_key"] : @"";
    d[@"expires_at"] = @([src[@"expires_at"] doubleValue]);
    d[@"updated_at"] = @([src[@"updated_at"] doubleValue]);
    d[@"retained"] = @([src[@"retained"] boolValue]);
    return d;
}

@implementation FishNativeTaskLedger {
    NSMutableDictionary<NSString *, NSMutableDictionary *> *_completed;
    NSMutableSet<NSString *> *_acknowledged;
    NSMutableDictionary<NSString *, NSDictionary *> *_progress;
    NSArray<NSDictionary *> *_hosts;
    NSMutableArray<NSDictionary *> *_active;
    NSMutableArray<NSDictionary *> *_visibleCompleted;
    NSString *_lastSaved;
}

- (instancetype)initWithStoragePath:(NSString *)storagePath {
    if (!(self = [super init])) return nil;
    _storagePath = [storagePath copy];
    _completed = [NSMutableDictionary new];
    _acknowledged = [NSMutableSet new];
    _progress = [NSMutableDictionary new];
    _active = [NSMutableArray new];
    _visibleCompleted = [NSMutableArray new];
    _jsonString = @"{\"tasks\":[]}";

    if (_storagePath.length && [NSFileManager.defaultManager fileExistsAtPath:_storagePath]) {
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:_storagePath error:nil];
        if ([attrs fileSize] <= 16 * 1024 * 1024) {
            NSData *data = [NSData dataWithContentsOfFile:_storagePath];
            if (data) {
                _lastSaved = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
                NSDictionary *saved = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([saved isKindOfClass:NSDictionary.class] && [saved[@"version"] integerValue] == 1) {
                    NSArray *acks = [saved[@"acknowledged"] isKindOfClass:NSArray.class] ? saved[@"acknowledged"] : @[];
                    for (id key in acks) if ([key isKindOfClass:NSString.class] && [key length]) [_acknowledged addObject:key];

                    NSArray *progs = [saved[@"progress"] isKindOfClass:NSArray.class] ? saved[@"progress"] : @[];
                    for (NSDictionary *mark in progs) {
                        if (![mark isKindOfClass:NSDictionary.class]) continue;
                        NSString *cid = FishCanonicalUUID(mark[@"chat_id"]);
                        double u = 0;
                        if (cid && FishFiniteDouble(mark[@"updated_at"], &u)) {
                            _progress[cid] = @{
                                @"chat_id": cid,
                                @"turn_id": [mark[@"turn_id"] isKindOfClass:NSString.class] ? mark[@"turn_id"] : @"",
                                @"state": [mark[@"state"] isKindOfClass:NSString.class] ? mark[@"state"] : @"",
                                @"updated_at": @(u)
                            };
                        }
                    }

                    NSArray *comps = [saved[@"completed"] isKindOfClass:NSArray.class] ? saved[@"completed"] : @[];
                    for (NSDictionary *item in comps) {
                        if (![item isKindOfClass:NSDictionary.class]) continue;
                        NSString *sid = FishCanonicalUUID(item[@"session_id"]);
                        NSString *cid = FishCanonicalUUID(item[@"chat_id"]);
                        NSString *ckey = [item[@"completion_key"] isKindOfClass:NSString.class] ? item[@"completion_key"] : @"";
                        if (sid && cid && [item[@"retained"] boolValue] && [item[@"state"] isEqualToString:@"complete"] && ckey.length && ![_acknowledged containsObject:ckey]) {
                            NSMutableDictionary *m = [item mutableCopy];
                            m[@"session_id"] = sid;
                            m[@"chat_id"] = cid;
                            _completed[ckey] = m;
                        }
                    }
                }
            }
        }
    }

    // Migrate to at most one completion per chat
    NSMutableDictionary<NSString *, NSMutableArray<NSDictionary *> *> *byChat = [NSMutableDictionary new];
    for (NSDictionary *item in _completed.allValues) {
        NSString *cid = item[@"chat_id"];
        if (!byChat[cid]) byChat[cid] = [NSMutableArray new];
        [byChat[cid] addObject:item];
    }
    for (NSString *cid in byChat) {
        NSArray *sorted = [byChat[cid] sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            double ua = [a[@"updated_at"] doubleValue], ub = [b[@"updated_at"] doubleValue];
            if (ua != ub) return ua > ub ? NSOrderedAscending : NSOrderedDescending;
            return [b[@"completion_key"] compare:a[@"completion_key"]];
        }];
        NSDictionary *newest = sorted.firstObject;
        NSDictionary *mark = _progress[cid];
        double mu = [mark[@"updated_at"] doubleValue], nu = [newest[@"updated_at"] doubleValue];
        if (mark && (mu > nu || (mu == nu && ![mark[@"state"] isEqualToString:@"complete"]))) {
            [self retireChat:cid exceptKey:nil];
        } else {
            [self retireChat:cid exceptKey:newest[@"completion_key"]];
            _progress[cid] = @{@"chat_id": cid, @"turn_id": newest[@"turn_id"] ?: @"", @"state": @"complete", @"updated_at": @(nu)};
        }
    }
    [self rebuild];
    [self save];
    return self;
}

- (void)retireChat:(NSString *)chat exceptKey:(NSString *)exceptKey {
    for (NSString *key in [_completed.allKeys copy]) {
        NSDictionary *item = _completed[key];
        if ([item[@"chat_id"] isEqualToString:chat] && (!exceptKey || ![key isEqualToString:exceptKey])) {
            [_completed removeObjectForKey:key];
            [_acknowledged addObject:key];
        }
    }
}

- (NSString *)chatIDForTaskID:(NSString *)taskID {
    if (!taskID.length) return nil;
    NSString *lower = taskID.lowercaseString;
    for (NSDictionary *item in _active) if ([[item[@"session_id"] lowercaseString] isEqualToString:lower]) return item[@"chat_id"];
    for (NSDictionary *item in _visibleCompleted) {
        if ([[item[@"session_id"] lowercaseString] isEqualToString:lower] || [[item[@"chat_id"] lowercaseString] isEqualToString:lower]) return item[@"chat_id"];
    }
    return nil;
}

- (NSArray<NSDictionary *> *)activeTasks { return [_active copy]; }
- (NSArray<NSDictionary *> *)completedTasks { return [_visibleCompleted copy]; }

- (BOOL)updateWithJSON:(NSString *)json now:(double)now {
    NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
    if (!data) return NO;
    NSDictionary *snapshot = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![snapshot isKindOfClass:NSDictionary.class] || ![snapshot[@"tasks"] isKindOfClass:NSArray.class]) return NO;

    if ([snapshot[@"hosts"] isKindOfClass:NSArray.class]) {
        NSMutableArray *hList = [NSMutableArray new];
        for (NSDictionary *h in snapshot[@"hosts"]) {
            if (![h isKindOfClass:NSDictionary.class]) continue;
            NSString *hid = FishCleanString(h[@"host_id"], 128);
            if (!hid.length) continue;
            [hList addObject:@{
                @"host_id": hid,
                @"host_name": FishCleanString(h[@"host_name"], 80),
                @"status": FishCleanString(h[@"status"], 32)
            }];
            if (hList.count >= 16) break;
        }
        _hosts = [hList copy];
    }

    if ([snapshot[@"contexts"] isKindOfClass:NSArray.class]) {
        NSUInteger cCount = 0;
        for (NSDictionary *ctx in snapshot[@"contexts"]) {
            if (++cCount > 128) break;
            if (![ctx isKindOfClass:NSDictionary.class]) continue;
            NSDictionary *info = FishNormalizeTask(ctx);
            if (!info) continue;
            for (NSMutableDictionary *item in _completed.allValues) {
                if ([item[@"chat_id"] isEqualToString:info[@"chat_id"]]) {
                    item[@"host_id"] = info[@"host_id"];
                    item[@"host_name"] = info[@"host_name"];
                    item[@"source_chat_id"] = info[@"source_chat_id"];
                    item[@"project_id"] = info[@"project_id"];
                    item[@"project_name"] = info[@"project_name"];
                }
            }
        }
    }

    if ([snapshot[@"read_completions"] isKindOfClass:NSArray.class]) {
        NSUInteger rCount = 0;
        for (NSDictionary *rc in snapshot[@"read_completions"]) {
            if (++rCount > 64) break;
            if (![rc isKindOfClass:NSDictionary.class]) continue;
            NSString *chat = FishCanonicalUUID(rc[@"session_id"]);
            NSString *turn = [rc[@"turn_id"] isKindOfClass:NSString.class] ? rc[@"turn_id"] : @"";
            if (!chat || !turn.length || turn.length > 256) continue;
            NSString *readKey = [NSString stringWithFormat:@"%@\n%@", chat, turn];
            [_completed removeObjectForKey:readKey];
            [_acknowledged addObject:readKey];
        }
    }

    NSMutableArray<NSDictionary *> *next = [NSMutableArray new];
    NSMutableSet<NSString *> *seen = [NSMutableSet new];
    for (NSDictionary *source in snapshot[@"tasks"]) {
        if (seen.count >= 64) break;
        if (![source isKindOfClass:NSDictionary.class]) continue;
        double exp = 0, upd = 0;
        if (!FishFiniteDouble(source[@"expires_at"], &exp) || !FishFiniteDouble(source[@"updated_at"], &upd) || exp <= now) continue;
        NSString *st = [source[@"state"] isKindOfClass:NSString.class] ? source[@"state"] : @"";
        if (![st isEqualToString:@"working"] && ![st isEqualToString:@"waiting"] && ![st isEqualToString:@"complete"]) continue;
        NSMutableDictionary *item = FishNormalizeTask(source);
        if (!item || [seen containsObject:item[@"session_id"]]) continue;
        [seen addObject:item[@"session_id"]];

        NSString *key = FishCompletionKey(item);
        BOOL stale = [st isEqualToString:@"complete"] && [_acknowledged containsObject:key];
        NSDictionary *priorProgress = _progress[item[@"chat_id"]];
        if (priorProgress) {
            double pu = [priorProgress[@"updated_at"] doubleValue];
            NSString *pturn = priorProgress[@"turn_id"] ?: @"";
            NSString *iturn = item[@"turn_id"] ?: @"";
            if (upd < pu || (![st isEqualToString:@"complete"] && [priorProgress[@"state"] isEqualToString:@"complete"] && iturn.length > 0 && [iturn isEqualToString:pturn])) {
                stale = YES;
            }
        }
        if (stale) {
            for (NSDictionary *cur in _active) {
                if ([cur[@"chat_id"] isEqualToString:item[@"chat_id"]] && [cur[@"expires_at"] doubleValue] > now) {
                    [next addObject:cur];
                    break;
                }
            }
            continue;
        }
        _progress[item[@"chat_id"]] = @{@"chat_id": item[@"chat_id"], @"turn_id": item[@"turn_id"] ?: @"", @"state": st, @"updated_at": @(upd)};
        [self retireChat:item[@"chat_id"] exceptKey:[st isEqualToString:@"complete"] ? key : nil];
        if ([st isEqualToString:@"complete"]) {
            NSDictionary *prior = _completed[key];
            NSString *nid = prior ? prior[@"session_id"] : [NSUUID UUID].UUIDString.lowercaseString;
            item[@"chat_id"] = item[@"session_id"];
            item[@"session_id"] = nid;
            item[@"completion_key"] = key;
            item[@"retained"] = @YES;
            item[@"expires_at"] = @0;
            _completed[key] = item;
        } else {
            [next addObject:item];
        }
    }

    _active = next;
    _hasSnapshot = YES;
    [self rebuild];
    [self save];
    return YES;
}

- (BOOL)acknowledgeNotificationID:(NSString *)notificationID {
    if (!notificationID.length) return NO;
    NSString *foundKey = nil;
    for (NSString *key in _completed) {
        if ([[_completed[key][@"session_id"] lowercaseString] isEqualToString:notificationID.lowercaseString]) {
            foundKey = key;
            break;
        }
    }
    if (!foundKey) return NO;
    [_completed removeObjectForKey:foundKey];
    [_acknowledged addObject:foundKey];
    [self rebuild];
    [self save];
    return YES;
}

- (void)rebuild {
    NSArray *sortedComp = [_completed.allValues sortedArrayUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        double ua = [a[@"updated_at"] doubleValue], ub = [b[@"updated_at"] doubleValue];
        if (ua != ub) return ua > ub ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"session_id"] compare:b[@"session_id"]];
    }];
    _visibleCompleted = [[sortedComp subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)64, sortedComp.count))] mutableCopy];
    while (YES) {
        NSMutableArray *all = [_active mutableCopy];
        [all addObjectsFromArray:_visibleCompleted];
        NSMutableDictionary *snap = [NSMutableDictionary dictionaryWithObject:all forKey:@"tasks"];
        if (_hosts) snap[@"hosts"] = _hosts;
        NSData *d = [NSJSONSerialization dataWithJSONObject:snap options:0 error:nil];
        if (d.length <= 256 * 1024) {
            _jsonString = [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"{\"tasks\":[]}";
            break;
        }
        if (_visibleCompleted.count > 0) {
            [_visibleCompleted removeLastObject];
        } else {
            NSMutableArray *trimmed = [NSMutableArray new];
            for (NSDictionary *t in _active) {
                NSMutableDictionary *m = [t mutableCopy];
                m[@"message"] = @"";
                [trimmed addObject:m];
            }
            snap[@"tasks"] = trimmed;
            NSData *d2 = [NSJSONSerialization dataWithJSONObject:snap options:0 error:nil];
            _jsonString = [[NSString alloc] initWithData:d2 encoding:NSUTF8StringEncoding] ?: @"{\"tasks\":[]}";
            break;
        }
    }
}

- (void)save {
    if (!_storagePath.length) return;
    NSArray *compKeys = [_completed.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *compArr = [NSMutableArray new];
    for (NSString *k in compKeys) [compArr addObject:_completed[k]];

    NSArray *ackArr = [[_acknowledged allObjects] sortedArrayUsingSelector:@selector(compare:)];

    NSArray *progKeys = [_progress.allKeys sortedArrayUsingSelector:@selector(compare:)];
    NSMutableArray *progArr = [NSMutableArray new];
    for (NSString *k in progKeys) [progArr addObject:_progress[k]];

    NSDictionary *saved = @{
        @"version": @1,
        @"completed": compArr,
        @"acknowledged": ackArr,
        @"progress": progArr
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:saved options:0 error:nil];
    if (!data) return;
    NSString *json = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if ([json isEqualToString:_lastSaved]) return;

    NSString *dir = [_storagePath stringByDeletingLastPathComponent];
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *tmp = [NSString stringWithFormat:@"%@.%@.tmp", _storagePath, [NSUUID UUID].UUIDString];
    if ([data writeToFile:tmp options:0 error:nil]) {
        NSURL *dstURL = [NSURL fileURLWithPath:_storagePath];
        NSURL *tmpURL = [NSURL fileURLWithPath:tmp];
        if ([NSFileManager.defaultManager fileExistsAtPath:_storagePath]) {
            [NSFileManager.defaultManager replaceItemAtURL:dstURL withItemAtURL:tmpURL backupItemName:nil options:0 resultingItemURL:nil error:nil];
        } else {
            [NSFileManager.defaultManager moveItemAtURL:tmpURL toURL:dstURL error:nil];
        }
        _lastSaved = json;
    }
    [NSFileManager.defaultManager removeItemAtPath:tmp error:nil];
}
@end
