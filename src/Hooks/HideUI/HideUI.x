#import "HideUI.h"

// The container builds its pages during initialization. Filter before it
// resolves the initial tab and hands the pages to the segmented controller.
%hook _TtC16XActivityHistory38ActivityHistoryContainerViewController

- (void)viewDidLoad {
    HideActivityHistoryTabs((UIViewController*)self);
    %orig;
}

%end

// MARK: - Hide Blue verified checkmark

// The author-row badge (SimpleBadgeable.init(statusViewModel:)) builds from the
// merged verified flag plus identityType and ignores isBlueVerified, so both
// getters must be silenced; brand/government badges survive via identityType.
// TFNTwitterUser and TFNTwitterCanonicalUser forward here and need no hooks.

%hook TFSTwitterUser

- (id)isBlueVerified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? nil : %orig;
}

- (BOOL)verified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? NO : %orig;
}

%end

// Reaches into the wrapped user's storage directly instead of through its
// getter.
%hook TFSTwitterUserSource

- (id)isBlueVerified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? nil : %orig;
}

- (BOOL)verified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? NO : %orig;
}

%end

%hook TFSTwitterTypeaheadUser

- (id)isBlueVerified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? nil : %orig;
}

- (BOOL)verified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? NO : %orig;
}

%end

// Status view models cache these flags at init, beyond the user model hooks;
// the author row badge reads isFromUserVerified, and other view models forward
// here.
%hook T1TwitterCoreStatusViewModelAdapter

- (BOOL)isFromUserBlueVerified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? NO : %orig;
}

- (BOOL)isFromUserVerified {
    return [BHTSettings boolForKey:@"hide_blue_verified"] ? NO : %orig;
}

%end

// MARK: - No search history

// Every recent-search write funnels through _tse_setRecentSearch: and every
// read through recentSearches; the separate saved-searches feature stays
// untouched.

%hook TTSRecentSearchesDatastore

- (void)_tse_setRecentSearch:(__unsafe_unretained id)item {
    if (![BHTSettings boolForKey:@"no_history"]) {
        %orig;
    }
}

- (NSArray*)recentSearches {
    return [BHTSettings boolForKey:@"no_history"] ? @[] : %orig;
}

%end

// MARK: - Hide trending content on the Explore tab

// Trending content lives in the child URT chrome view controller, whose
// property has no ObjC getter in 12.3, so find it among the children. The page
// tab strip arrives separately through tfn_navigationBarAccessoryView.

%hook _TtC14T1TwitterSwift28GuideContainerViewController

- (void)viewDidLoad {
    %orig;

    if ([BHTSettings boolForKey:@"hide_trends"]) {
        UIView* viewIfLoaded = [(UIViewController*)self viewIfLoaded];
        if (viewIfLoaded) {
            viewIfLoaded.hidden = YES;
            viewIfLoaded.userInteractionEnabled = NO;
        }
        for (UIViewController* child in
             [(UIViewController*)self childViewControllers]) {
            if ([child isKindOfClass:
                           %c(_TtC14T1TwitterSwift23URTChromeViewController)]) {
                child.view.hidden = YES;
            }
        }
    }
}

- (UIView*)tfn_navigationBarAccessoryView {
    return [BHTSettings boolForKey:@"hide_trends"] ? nil : %orig;
}

%end

%hook UIView
- (void)didMoveToWindow {
    %orig;
    if ([BHTSettings boolForKey:@"hide_trends"] && [self.accessibilityIdentifier isEqualToString:@"T1TwitterSwift.TrendsSidebarViewController"] && is_iPad()) {
        self.hidden = YES;
        self.userInteractionEnabled = NO;
        for (UIView* subview in self.subviews) {
            subview.hidden = YES;
        }
    }
    if ([BHTSettings boolForKey:@"hide_who_to_follow"] && [self.accessibilityIdentifier isEqualToString:@"T1UserRecommendationsViewController"] && is_iPad()) {
        self.hidden = YES;
        self.userInteractionEnabled = NO;
        for (UIView* subview in self.subviews) {
            subview.hidden = YES;
        }
    }
}

%end

// MARK: - Permanent topic snooze
//
// X 12.53 stores the snooze/filter choice in the account-scoped
// TFSAccountUserDefaults suite (NOT NSUserDefaults.standardUserDefaults):
//   topic_filtered_timeline_topic_id, country_filtered_timeline_country_code,
//   filtered_timeline_activated_at (NSDate), ranked_following_selected (BOOL).
// Expiry is not a date check in the provider. The pure-Swift
// HomeTimelineFilterAutoResetCoordinator clears those keys once
// activated_at + reset period (co_timeline_reset_period_minutes, default
// 1440 min = 24h) has passed, or on background/foreground if the
// background-reset switch is on. Making the period effectively infinite
// and disabling the background/start resets therefore makes a snooze
// permanent while the setting is on. Turning the setting off restores
// stock behaviour; we never rewrite the stored activation date.
//
// Three layers, so every read path is covered:
//   1. Feature-switch rules (FeatureSwitchRules.m): the three reset
//      switches are forced when the toggle is on. This covers every
//      boolForKey:/integerForKey: reader of those keys.
//   2. Direct getter overrides below: TwitterHomeFeatures and
//      THFHomeTimelineFilterStateProvider reset getters. This covers
//      Swift callers that bypass the feature-switch objects.
//   3. Storage-layer date override: filtered_timeline_activated_at /
//      topic_filtered_timeline_topic_id /
//      country_filtered_timeline_country_code reads on
//      TFSAccountUserDefaults return values that cannot be expired,
//      even if a reset still fired with the stock period.

// ~100 years in minutes. Int32-safe (2.1e9 max); 52,560,000 << limit.
// Even if the config later clamps, this dwarfs the stock 1440.
static const NSInteger kNFBPermaSnoozeResetMinutes = 52560000;

static BOOL NFBPermaSnoozeEnabled(void) {
    return [BHTSettings boolForKey:@"perma_snooze_topics"];
}

static BOOL NFBPermaSnoozeDebug(void) {
    return [BHTSettings boolForKey:@"perma_snooze_debug"];
}

static NSDate* NFBPermaSnoozeFarFuture(void) {
    return [NSDate dateWithTimeIntervalSinceNow:3155760000.0];
}

static BOOL NFBPermaSnoozeIsTopicKey(id key) {
    return [key isKindOfClass:[NSString class]] &&
           [(NSString*)key isEqualToString:@"topic_filtered_timeline_topic_id"];
}

static BOOL NFBPermaSnoozeIsCountryKey(id key) {
    return [key isKindOfClass:[NSString class]] &&
           [(NSString*)key isEqualToString:@"country_filtered_timeline_country_code"];
}

static BOOL NFBPermaSnoozeIsActivatedAtKey(id key) {
    return [key isKindOfClass:[NSString class]] &&
           [(NSString*)key isEqualToString:@"filtered_timeline_activated_at"];
}

// Layer 2a: feature getters.
%hook TwitterHomeFeatures

- (NSInteger)filteredTimelineResetPeriodMinutes {
    return NFBPermaSnoozeEnabled() ? kNFBPermaSnoozeResetMinutes : %orig;
}

- (BOOL)isFilteredTimelineResetOnAppBackgroundEnabled {
    return NFBPermaSnoozeEnabled() ? NO : %orig;
}

- (BOOL)isFilteredTimelineShowAutoResetTextEnabled {
    // Hide the "resets in …" countdown while permanent. Cosmetic only.
    return NFBPermaSnoozeEnabled() ? NO : %orig;
}

%end

// Layer 2b: provider getters (the coordinator is fed from here).
%hook THFHomeTimelineFilterStateProvider

- (NSInteger)resetPeriodMinutes {
    return NFBPermaSnoozeEnabled() ? kNFBPermaSnoozeResetMinutes : %orig;
}

- (void)handleDidEnterBackground {
    if (NFBPermaSnoozeEnabled()) {
        if (NFBPermaSnoozeDebug()) {
            NSLog(@"[NFBPermaSnooze] handleDidEnterBackground suppressed");
        }
        return;
    }
    %orig;
}

- (void)handleWillEnterForeground {
    if (NFBPermaSnoozeEnabled()) {
        if (NFBPermaSnoozeDebug()) {
            NSLog(@"[NFBPermaSnooze] handleWillEnterForeground suppressed");
        }
        return;
    }
    %orig;
}

%end

// Layer 3: account-defaults storage. The provider reads/writes the four
// keys above through this class. On read we return a far-future
// activation date (so activated_at + period is always in the future)
// and pass topic/country ids through unchanged. On write we still call
// %orig so stock state is preserved; the far-future date is only ever
// returned in-memory, never persisted.
%hook TFSAccountUserDefaults

- (id)objectForKey:(id)key {
    id value = %orig;
    if (!NFBPermaSnoozeEnabled()) {
        return value;
    }
    if (NFBPermaSnoozeIsActivatedAtKey(key)) {
        if (NFBPermaSnoozeDebug()) {
            NSLog(@"[NFBPermaSnooze] objectForKey activated_at -> far-future (was %@)", value);
        }
        // Only override when a filter is actually active. When nothing
        // is snoozed the stored value is nil/equal-to-epoch and the
        // coordinator must still see "inactive".
        if (value == nil) {
            return value;
        }
        return NFBPermaSnoozeFarFuture();
    }
    if ((NFBPermaSnoozeIsTopicKey(key) || NFBPermaSnoozeIsCountryKey(key)) &&
        NFBPermaSnoozeDebug()) {
        NSLog(@"[NFBPermaSnooze] objectForKey %@ = %@", key, value);
    }
    return value;
}

- (void)setObject:(id)value forKey:(id)key {
    if (NFBPermaSnoozeDebug() &&
        (NFBPermaSnoozeIsTopicKey(key) || NFBPermaSnoozeIsCountryKey(key) ||
         NFBPermaSnoozeIsActivatedAtKey(key))) {
        NSLog(@"[NFBPermaSnooze] setObject %@ = %@", key, value);
    }
    %orig;
}

%end

// MARK: - No Subscribe button

// Every Subscribe surface — the profile button provider (and its answers that
// demote or hide the Follow button) and the tweet author row — shows only when
// the relationship's eligible state is 1, so reporting "not eligible" (2) is
// enough to keep the plain Follow button everywhere. Relationships that are
// actively super-following stay genuine, so a real subscription keeps its
// Subscribed button and subscriber timeline.

%hook TFSTwitterRelationship

- (NSInteger)superFollowEligibleState {
    if ([BHTSettings boolForKey:@"restore_follow_button"] &&
        self.superFollowingState != 1) {
        return 2;
    }
    return %orig;
}

%end

// MARK: - Hide Follow and Message buttons on Tweets

// The conversation focal tweet and the immersive player both render their
// author row through TTAStatusAuthorView, so applying the settings here covers
// both surfaces.

%hook TTAStatusAuthorView

- (void)setFollowControlHidden:(BOOL)hidden {
    %orig([BHTSettings boolForKey:@"hide_follow_button"] ? YES : hidden);
}

// Both content updates and layout use this setter, so later frame-based
// visibility updates cannot undo the preference. Native visibility is retained
// when the preference is off, including for cached and reused author rows.
- (void)_t1_screenshots_modified_setHidden:(BOOL)hidden view:(UIView*)view {
    if (view && view == self.messageButton &&
        [BHTSettings boolForKey:@"hide_message_button"]) {
        hidden = YES;
        view.userInteractionEnabled = NO;
    }
    %orig(hidden, view);
}

%end

// Hiding views also requires hooking the footer, and X is being weird and making it
// more complicated than it should be.
%hook T1ConversationFooterTextView

- (void)updateFooterTextView {
    if (![BHTSettings boolForKey:@"hide_view_count"]) {
        %orig;
        return;
    }

    T1ConversationFooterItem* footerItem = self.footerItem;
    NSNumber* viewCount = footerItem.viewCount;
    footerItem.viewCount = nil;
    @try {
        %orig;
    } @finally {
        footerItem.viewCount = viewCount;
    }
}

+ (CGSize)sizeForViewModel:(id)model
                          footerItem:(T1ConversationFooterItem*)footerItem
                        maximumWidth:(CGFloat)width
    grokEditImageButtonConfiguration:(id)configuration {
    if (![BHTSettings boolForKey:@"hide_view_count"] || !footerItem) {
        return %orig;
    }

    NSNumber* viewCount = footerItem.viewCount;
    footerItem.viewCount = nil;
    CGSize size;
    @try {
        size = %orig;
    } @finally {
        footerItem.viewCount = viewCount;
    }
    return size;
}

%end

// MARK: - Hide inline action buttons

%hook TTAStatusInlineActionsView

+ (NSArray*)_t1_inlineActionViewClassesForViewModel:(id)arg1
                                            options:(NSUInteger)arg2
                                        displayType:(NSUInteger)arg3
                                            account:(id)arg4 {
    NSArray* origClasses = %orig;
    if (![origClasses isKindOfClass:NSArray.class]) {
        return origClasses;
    }

    NSMutableArray* newClasses = [origClasses mutableCopy];

    Class analyticsButtonClass = %c(TTAStatusInlineAnalyticsButton);
    if (analyticsButtonClass && [BHTSettings boolForKey:@"hide_view_count"]) {
        [newClasses removeObject:analyticsButtonClass];
    }

    Class bookmarkButtonClass = %c(TTAStatusInlineBookmarkButton);
    if (bookmarkButtonClass && [BHTSettings boolForKey:@"hide_bookmark_button"]) {
        [newClasses removeObject:bookmarkButtonClass];
    }

    Class downvoteButtonClass = %c(TTAStatusInlineDownvoteButton);
    if (downvoteButtonClass && [BHTSettings boolForKey:@"hide_downvote_button"]) {
        [newClasses removeObject:downvoteButtonClass];
    }

    return [newClasses copy];
}

%end

%hook T1StandardStatusAskGrokButtonView

- (void)didMoveToWindow {
    %orig;
    if ([BHTSettings boolForKey:@"hide_grok_create"]) {
        self.hidden = YES;
        self.userInteractionEnabled = NO;
        for (UIView* subview in self.subviews) {
            subview.hidden = YES;
        }
        [self.superview setNeedsLayout];
        [self.superview layoutSubviews];
    }
}
%end

%hook XDSButton

- (void)didMoveToWindow {
    %orig;
    if ([self respondsToSelector:@selector(allTargets)]) {
        NSSet* allTargets = [self performSelector:@selector(allTargets)];
        for (id target in allTargets) {
            if ([target isKindOfClass:%c(PaymentsButtonViewModel)]) {
                self.hidden = YES;
                self.userInteractionEnabled = NO;
            }
        }
    }
}

%end

%hook _TtC13QuickComposer21QuickComposerSlotView
- (void)didMoveToWindow {
    %orig;
    if ([BHTSettings boolForKey:@"hide_quick_compose"]) {
        self.hidden = YES;
        self.userInteractionEnabled = NO;
        for (UIView* subview in self.subviews) {
            subview.hidden = YES;
        }
    }
}

%end

%hook T1StatusEditedOnXLabelAdapter

- (BOOL)shouldBeVisibleForViewModel:(id)viewModel {
    return [BHTSettings boolForKey:@"hide_made_on_x"] ? NO : %orig;
}

%end

// MARK: - Hide the Spaces bar

// The bar is still the repurposed Fleets line. The legacy controller uses this
// visibility gate; Liquid Glass uses the accessory controller below.
%hook T1FleetLineHeaderController

- (BOOL)_t1_shouldShowFleetLine {
    if ([BHTSettings boolForKey:@"hide_spaces"]) {
        return NO;
    }

    return %orig;
}

%end

%hook _TtC14T1TwitterSwift28FleetLineAccessoryController

- (BOOL)isHidden {
    return [BHTSettings boolForKey:@"hide_spaces"] ? YES : %orig;
}

- (UIView*)accessoryView {
    return [BHTSettings boolForKey:@"hide_spaces"] ? nil : %orig;
}

%end

%hook T1FleetLineView

- (CGSize)intrinsicContentSize {
    CGSize size = %orig;
    if ([BHTSettings boolForKey:@"hide_spaces"]) {
        size.height = 0;
    }
    return size;
}

- (CGSize)sizeThatFits:(CGSize)size {
    CGSize fittedSize = %orig;
    if ([BHTSettings boolForKey:@"hide_spaces"]) {
        fittedSize.height = 0;
    }
    return fittedSize;
}

%end

%hook TUIFollowControlCustomScreenshot
- (void)didMoveToWindow {
    %orig;
    self.hidden = true;
    self.alpha = 0.0;
    self.userInteractionEnabled = false;
}
%end

// MARK: Hide the refresh pill at the top of the page that appears when new tweets are available
%hook TFNPillControl
- (void)didMoveToWindow {
    %orig;

    if ([BHTSettings boolForKey:@"hide_timeline_prompts"]) {
        self.userInteractionEnabled = NO;
        self.hidden = YES;
        self.alpha = 0.0;
    }
}

%end

%hook TFNFloatingActionButton
- (void)didMoveToWindow {
    %orig;

    if ([BHTSettings boolForKey:@"hide_tweet_button"]) {
        self.userInteractionEnabled = NO;
        self.hidden = YES;
        self.alpha = 0.0;
    }
}

%end
