#import <Foundation/Foundation.h>

int main(void) {
    @autoreleasepool {
        NSFileManager *fm = NSFileManager.defaultManager;
        NSURL *root = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];
        NSError *error = nil;
        NSURL *parent = [root URLByAppendingPathComponent:@"parent"];
        NSURL *renamed = [root URLByAppendingPathComponent:@"renamed"];
        if (![fm createDirectoryAtURL:parent withIntermediateDirectories:YES attributes:nil error:&error]) return 1;
        NSURL *source = [root URLByAppendingPathComponent:@"source"];
        NSData *bytes = [@"fixture" dataUsingEncoding:NSUTF8StringEncoding];
        if (![bytes writeToURL:source options:0 error:&error]) return 2;
        NSURL *target = [parent.fileReferenceURL URLByAppendingPathComponent:@"restored"];
        BOOL retainedReference = target.isFileReferenceURL;
        if (![fm moveItemAtURL:parent toURL:renamed error:&error]) return 3;
        if (![fm createDirectoryAtURL:parent withIntermediateDirectories:NO attributes:nil error:&error]) return 4;
        BOOL moved = [fm moveItemAtURL:source.fileReferenceURL toURL:target error:&error];
        BOOL pinned = [[NSData dataWithContentsOfURL:[renamed URLByAppendingPathComponent:@"restored"]] isEqual:bytes];
        printf("retainedReference=%d moved=%d originalParent=%d\n", retainedReference, moved, pinned);
        if (![fm removeItemAtURL:root error:&error]) return 5;
        return pinned ? 0 : 6;
    }
}
