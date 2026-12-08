/*
 * Ferry Notifications: the app that posts Mac notifications for Ferry's Wine engine
 *
 * Copyright 2026 Rhyvo
 *
 * This library is free software; you can redistribute it and/or
 * modify it under the terms of the GNU Lesser General Public
 * License as published by the Free Software Foundation; either
 * version 2.1 of the License, or (at your option) any later version.
 *
 * This library is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the GNU
 * Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public
 * License along with this library; if not, write to the Free Software
 * Foundation, Inc., 51 Franklin St, Fifth Floor, Boston, MA 02110-1301, USA
 */

/* macOS lets only an app bundle post notifications, and Wine's processes aren't one, so the Mac
 * driver (patch 0023, dlls/winemac.drv/cocoa_notify.m) has this app post them. It is
 * Ferry Wine.app/Contents/Helpers/Ferry Notifications.app, so macOS shows them, and asks for
 * permission, as "Ferry Notifications" (not "Ferry Wine": that is the name of the engine's own
 * bundle, and two apps of one name confused macOS's notification settings). See
 * docs/notifications.md.
 *
 *   Ferry Notifications --engine   started by a Wine process; reads requests on stdin and answers on stdout,
 *                         one JSON object per line:
 *       in:  {"post": id, "title": t, "text": s, "sound": b}   posts (or replaces) notification id
 *            {"remove": id}                                    takes it away
 *       out: {"posted": id, "ok": true}
 *            {"posted": id, "ok": false, "why": "denied" | "asking" | "error"}
 *            {"clicked": id}   {"dismissed": id}
 *     The first post while permission is undecided asks for it ("asking"); macOS takes a question
 *     left unanswered when the app quits as Don't Allow, so on end of input it quits only once the
 *     question is answered.
 *   Ferry Notifications --status   prints granted, denied or undecided (for tests/notify.sh)
 *   Ferry Notifications            started by macOS for a click on a notification whose notifier has quit:
 *                         passes the click on (below) and quits.
 *
 * A click goes to whichever copy of this app macOS picks; one that didn't post the notification
 * passes it on to the others through a distributed notification. After a click, the copy macOS
 * made active hands the activation to the Wine app that asks for it (Wine's own
 * WineAppWillActivateNotification), so the program comes forward.
 */

#import <Cocoa/Cocoa.h>
#import <UserNotifications/UserNotifications.h>

static NSString * const ResponseNotification = @"FerryWineNotifierResponse";
static NSString * const WineAppWillActivateNotification = @"WineAppWillActivateNotification";

@interface Notifier : NSObject <NSApplicationDelegate, UNUserNotificationCenterDelegate>
{
    BOOL engine;              /* started by a Wine process */
    BOOL inputEnded;
    BOOL asking;              /* macOS's permission question is on screen */
    NSMutableSet *mine;       /* identifiers of the notifications this copy posted */
    NSDate *yieldUntil;       /* after a click: hand the activation to the Wine app asking for it */
    NSRunningApplication *yieldTo;
}
@end

@implementation Notifier

- (instancetype)initForEngine:(BOOL)forEngine
{
    if ((self = [super init]))
    {
        engine = forEngine;
        mine = [NSMutableSet set];
    }
    return self;
}

- (void)send:(NSDictionary *)message
{
    NSMutableData *line = [[NSJSONSerialization dataWithJSONObject:message options:0 error:NULL] mutableCopy];
    [line appendBytes:"\n" length:1];
    fwrite(line.bytes, 1, line.length, stdout);
    fflush(stdout);
}

/* The delegate is set before launching ends, so a click that started this copy reaches it. */
- (void)applicationWillFinishLaunching:(NSNotification *)note
{
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    UNNotificationCategory *category =
        [UNNotificationCategory categoryWithIdentifier:@"balloon" actions:@[] intentIdentifiers:@[]
                                               options:UNNotificationCategoryOptionCustomDismissAction];

    center.delegate = self;
    [center setNotificationCategories:[NSSet setWithObject:category]];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(passedOn:)
                                                            name:ResponseNotification object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];
    [[NSDistributedNotificationCenter defaultCenter] addObserver:self selector:@selector(wineAppWillActivate:)
                                                            name:WineAppWillActivateNotification object:nil
                                              suspensionBehavior:NSNotificationSuspensionBehaviorDeliverImmediately];

    if (engine)
        [NSThread detachNewThreadSelector:@selector(readInput) toTarget:self withObject:nil];
    else  /* started for a click: it comes in shortly */
        [self performSelector:@selector(quit) withObject:nil afterDelay:10];
}

- (void)quit
{
    [NSApp terminate:nil];
}

/* after a moment, so a removal just asked for reaches macOS */
- (void)quitSoon
{
    [self performSelector:@selector(quit) withObject:nil afterDelay:1];
}

/* stdin, on its own thread; each request is handled on the main thread */
- (void)readInput
{
    char *line = NULL;
    size_t size = 0;

    while (getline(&line, &size, stdin) > 0)
    {
        NSData *data = [NSData dataWithBytes:line length:strlen(line)];
        NSDictionary *request = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if ([request isKindOfClass:[NSDictionary class]])
            dispatch_async(dispatch_get_main_queue(), ^{ [self handle:request]; });
    }
    free(line);
    dispatch_async(dispatch_get_main_queue(), ^{
        inputEnded = YES;
        if (!asking) [self quitSoon];
    });
}

- (void)handle:(NSDictionary *)request
{
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    NSString *ident;

    if ((ident = request[@"remove"]))
    {
        [mine removeObject:ident];
        [center removePendingNotificationRequestsWithIdentifiers:@[ident]];
        [center removeDeliveredNotificationsWithIdentifiers:@[ident]];
        return;
    }
    if (!(ident = request[@"post"])) return;

    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        dispatch_async(dispatch_get_main_queue(), ^{
            switch (settings.authorizationStatus)
            {
            case UNAuthorizationStatusNotDetermined:
                [self ask];
                [self send:@{@"posted": ident, @"ok": @NO, @"why": @"asking"}];
                return;
            case UNAuthorizationStatusDenied:
                [self send:@{@"posted": ident, @"ok": @NO, @"why": @"denied"}];
                return;
            default:
                [self post:request as:ident];
            }
        });
    }];
}

- (void)ask
{
    if (asking) return;
    asking = YES;
    [[UNUserNotificationCenter currentNotificationCenter]
        requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound
                      completionHandler:^(BOOL granted, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            asking = NO;
            if (inputEnded) [self quitSoon];
        });
    }];
}

- (void)post:(NSDictionary *)request as:(NSString *)ident
{
    UNMutableNotificationContent *content = [[UNMutableNotificationContent alloc] init];

    content.title = [request[@"title"] isKindOfClass:[NSString class]] ? request[@"title"] : @"";
    content.body = [request[@"text"] isKindOfClass:[NSString class]] ? request[@"text"] : @"";
    content.categoryIdentifier = @"balloon";
    if ([request[@"sound"] boolValue]) content.sound = [UNNotificationSound defaultSound];
    [mine addObject:ident];
    [[UNUserNotificationCenter currentNotificationCenter]
        addNotificationRequest:[UNNotificationRequest requestWithIdentifier:ident content:content trigger:nil]
         withCompletionHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (error)
            {
                NSLog(@"Ferry Notifications: couldn't post a notification: %@", error);
                [self send:@{@"posted": ident, @"ok": @NO, @"why": @"error"}];
            }
            else [self send:@{@"posted": ident, @"ok": @YES}];
        });
    }];
}

/* a click or a close, for this copy's notification or passed on from another copy */
- (void)respond:(NSString *)action to:(NSString *)ident
{
    if (!engine || ![mine containsObject:ident]) return;
    [mine removeObject:ident];
    [self send:@{action: ident}];
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
    didReceiveNotificationResponse:(UNNotificationResponse *)response
             withCompletionHandler:(void (^)(void))completionHandler
{
    NSString *ident = response.notification.request.identifier, *action;

    if ([response.actionIdentifier isEqualToString:UNNotificationDismissActionIdentifier])
        action = @"dismissed";
    else
    {
        action = @"clicked";
        yieldUntil = [NSDate dateWithTimeIntervalSinceNow:5];
        yieldTo = nil;
    }
    if ([mine containsObject:ident]) [self respond:action to:ident];
    else
        [[NSDistributedNotificationCenter defaultCenter] postNotificationName:ResponseNotification object:nil
                                                                     userInfo:@{@"id": ident, @"action": action}
                                                           deliverImmediately:YES];
    completionHandler();
}

- (void)passedOn:(NSNotification *)note
{
    NSString *ident = note.userInfo[@"id"], *action = note.userInfo[@"action"];
    if ([ident isKindOfClass:[NSString class]] && [action isKindOfClass:[NSString class]])
        [self respond:action to:ident];
}

/* A Wine app asks the active app to let it come forward: the program whose notification was clicked.
   macOS makes this app active after the click, often only after the program asked, so the
   activation is handed over when both have happened. */
- (void)wineAppWillActivate:(NSNotification *)note
{
    if (!yieldUntil || [yieldUntil timeIntervalSinceNow] < 0) return;
    yieldTo = [NSRunningApplication runningApplicationWithProcessIdentifier:[note.userInfo[@"ActivatingAppPID"] intValue]];
    if (NSApp.isActive) [self yield];
}

- (void)applicationDidBecomeActive:(NSNotification *)note
{
    if (yieldTo && [yieldUntil timeIntervalSinceNow] >= 0) [self yield];
}

- (void)yield
{
    [NSApp yieldActivationToApplication:yieldTo];
    [yieldTo activateFromApplication:[NSRunningApplication currentApplication] options:0];
    yieldTo = nil;
    yieldUntil = nil;
}

- (void)userNotificationCenter:(UNUserNotificationCenter *)center
       willPresentNotification:(UNNotification *)notification
         withCompletionHandler:(void (^)(UNNotificationPresentationOptions))completionHandler
{
    completionHandler(UNNotificationPresentationOptionBanner | UNNotificationPresentationOptionList |
                      UNNotificationPresentationOptionSound);
}

@end

static int print_status(void)
{
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    __block const char *status = "undecided";

    [[UNUserNotificationCenter currentNotificationCenter]
        getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
        if (settings.authorizationStatus == UNAuthorizationStatusDenied) status = "denied";
        else if (settings.authorizationStatus != UNAuthorizationStatusNotDetermined) status = "granted";
        dispatch_semaphore_signal(done);
    }];
    if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC))) return 1;
    printf("%s\n", status);
    return 0;
}

int main(int argc, char **argv)
{
    @autoreleasepool
    {
        Notifier *notifier;

        if (argc > 1 && !strcmp(argv[1], "--status")) return print_status();
        notifier = [[Notifier alloc] initForEngine:argc > 1 && !strcmp(argv[1], "--engine")];
        [NSApplication sharedApplication].delegate = notifier;
        [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [NSApp run];
    }
    return 0;
}
