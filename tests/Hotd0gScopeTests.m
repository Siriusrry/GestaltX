// SPDX-License-Identifier: GPL-3.0-only
// Compiled and executed in GitHub Actions against the real patched Hotd0gShim.m.

#import <Foundation/Foundation.h>
#import <stdio.h>
#import <stdlib.h>
#import "Hotd0gShim.h"

static void require_true(BOOL cond, const char *msg) {
    if (!cond) {
        fprintf(stderr, "HOTD0G TEST FAILED: %s\n", msg);
        exit(1);
    }
}

int main(void) {
    @autoreleasepool {
        // Allowed Wallet Passes paths
        require_true(hd_is_allowed_wallet_path(@"/private/var/mobile/Library/Passes"), "allow /private/.../Passes");
        require_true(hd_is_allowed_wallet_path(@"/var/mobile/Library/Passes"), "allow /var/.../Passes");
        require_true(hd_is_allowed_wallet_path(@"/private/var/mobile/Library/Passes/Cards"), "allow Passes/Cards");
        require_true(hd_is_allowed_wallet_path(@"/private/var/mobile/Library/Passes/Cards/.facet-backups/Backups"), "allow in-place backups");
        require_true(hd_is_allowed_wallet_path(@"/var/mobile/Library/Passes/Cards/abc123.pkpass/cardBackgroundCombined@2x.png"), "allow pass artwork");

        // Disallowed out-of-scope and traversal paths
        require_true(!hd_is_allowed_wallet_path(@""), "reject empty");
        require_true(!hd_is_allowed_wallet_path(@"Passes/Cards"), "reject relative");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Library"), "reject bare Library");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Library/PassesOther"), "reject prefix lookalike");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Library/Preferences/com.apple.springboard.plist"), "reject Preferences");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Containers/Data/Application"), "reject Containers");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Media/DCIM"), "reject Media");
        require_true(!hd_is_allowed_wallet_path(@"/private/var/mobile/Library/Passes/../Preferences"), "reject traversal");
        require_true(!hd_is_allowed_wallet_path(@"/var/mobile/Library/Passes/Cards/../../SpringBoard"), "reject nested traversal");

        // Path redaction for logs
        NSString *redactedPass = hd_sanitize_path(@"/private/var/mobile/Library/Passes/Cards/SECRET_CARD_999.pkpass/cardBackgroundCombined@2x.png");
        require_true(![redactedPass containsString:@"SECRET_CARD_999"], "pkpass ID redacted");
        require_true([redactedPass containsString:@"<redacted>.pkpass"], "pkpass placeholder present");

        NSString *redactedBackup = hd_sanitize_path(@"/private/var/mobile/Library/Passes/Cards/.facet-backups/Backups/SECRET_CARD_999-20261220/manifest.json");
        require_true(![redactedBackup containsString:@"SECRET_CARD_999"], "backup ID redacted");
        require_true([redactedBackup containsString:@"<redacted-backup>"], "backup placeholder present");

        // Runtime scope rejection before XPC
        NSDictionary *grantRes = hd_grant_path(@"/private/var/mobile/Containers/Data/Application");
        require_true(![grantRes[@"ok"] boolValue] && [grantRes[@"stage"] isEqualToString:@"scope"], "hd_grant_path rejects Containers");

        NSDictionary *readRes = hd_read_file(@"/private/var/mobile/Library/Preferences/.GlobalPreferences.plist");
        require_true(![readRes[@"ok"] boolValue] && [readRes[@"stage"] isEqualToString:@"scope"], "hd_read_file rejects Preferences");

        NSDictionary *writeRes = hd_write_file(@"/private/var/mobile/Media/test.bin", [NSData data]);
        require_true(![writeRes[@"ok"] boolValue] && [writeRes[@"stage"] isEqualToString:@"scope"], "hd_write_file rejects Media");

        printf("ALL Hotd0gScopeTests PASSED\n");
    }
    return 0;
}
