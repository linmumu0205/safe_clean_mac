#import <Foundation/Foundation.h>

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *folder = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        if (![fm createDirectoryAtURL:folder withIntermediateDirectories:YES attributes:nil error:&error]) return 1;
        NSURL *original = [folder URLByAppendingPathComponent:@"original"];
        NSURL *renamed = [folder URLByAppendingPathComponent:@"renamed"];
        NSData *selected = [@"selected fixture" dataUsingEncoding:NSUTF8StringEncoding];
        NSData *replacement = [@"replacement fixture" dataUsingEncoding:NSUTF8StringEncoding];
        if (![selected writeToURL:original options:NSDataWritingAtomic error:&error]) return 2;
        NSURL *reference = original.fileReferenceURL;
        if (!reference.isFileReferenceURL) return 3;
        if (![fm moveItemAtURL:original toURL:renamed error:&error]) return 4;
        if (![replacement writeToURL:original options:NSDataWritingAtomic error:&error]) return 5;
        NSURL *trashed = nil;
        if (![fm trashItemAtURL:reference resultingItemURL:&trashed error:&error]) {
            NSLog(@"Native reference Trash failed: %@; fixture retained at %@", error, folder);
            return 6;
        }
        BOOL passed = [[NSData dataWithContentsOfURL:original] isEqual:replacement] &&
                      [[NSData dataWithContentsOfURL:trashed] isEqual:selected];
        // Return the test item from Trash before deleting this owned fixture tree.
        if (![fm moveItemAtURL:trashed toURL:[folder URLByAppendingPathComponent:@"returned"] error:&error]) {
            NSLog(@"Restore failed; test item retained at %@", trashed);
            return 7;
        }
        if (![fm removeItemAtURL:folder error:&error]) return 8;
        puts(passed ? "PASS: Objective-C reference preserves selected identity after path replacement" : "FAIL: identity was not preserved");
        return passed ? 0 : 9;
    }
}
