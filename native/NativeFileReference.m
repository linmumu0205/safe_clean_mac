#import "NativeFileReference.h"
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>
#include <stdlib.h>
#include <limits.h>
#include <string.h>
#include <stdio.h>

@interface SCMRestoreTarget ()
@property(nonatomic, readonly) int directoryFD;
@property(nonatomic, readonly) NSString *name;
@end

@implementation SCMRestoreTarget {
    int _directoryFD;
    NSString *_name;
}
- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _directoryFD = -1;
        _name = path.lastPathComponent;
        if (!_name.length || [_name isEqual:@"."] || [_name isEqual:@".."]) return nil;
        // Capture the currently validated parent as a handle, not a reusable path.
        _directoryFD = open(path.stringByDeletingLastPathComponent.fileSystemRepresentation,
                            O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
        if (_directoryFD < 0) return nil;
    }
    return self;
}
- (void)dealloc { if (_directoryFD >= 0) close(_directoryFD); }
- (int)directoryFD { return _directoryFD; }
- (NSString *)name { return _name; }
- (BOOL)matchesParent:(NSString *)path {
    struct stat pinned, current;
    return fstat(_directoryFD, &pinned) == 0 && lstat(path.fileSystemRepresentation, &current) == 0 &&
        S_ISDIR(current.st_mode) && current.st_dev == pinned.st_dev && current.st_ino == pinned.st_ino;
}
- (NSString *)actualPath {
    char parent[PATH_MAX];
    if (fcntl(_directoryFD, F_GETPATH, parent) < 0) return nil;
    return [[NSFileManager.defaultManager stringWithFileSystemRepresentation:parent length:strlen(parent)]
        stringByAppendingPathComponent:_name];
}
@end


@implementation SCMFileReference {
    NSURL *_reference;
    NSString *_initialPath;
    struct stat _verifiedIdentity;
    BOOL _verified;
}
- (instancetype)initWithPath:(NSString *)path {
    self = [super init];
    if (self) {
        _reference = [NSURL fileURLWithPath:path].fileReferenceURL;
        _initialPath = [path copy];
        if (!_reference.isFileReferenceURL) return nil;
    }
    return self;
}
- (BOOL)matchesIdentity:(SCMFileIdentity)identity {
    NSURL *resolved = _reference.filePathURL;
    if (!resolved) return NO;
    char actual[PATH_MAX], original[PATH_MAX];
    if (!realpath(resolved.fileSystemRepresentation, actual) ||
        !realpath(_initialPath.fileSystemRepresentation, original) || strcmp(actual, original)) return NO;
    int fd = open(actual, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC);
    if (fd < 0) return NO;
    struct stat value;
    int status = fstat(fd, &value);
    close(fd);
    BOOL matches = status == 0 && S_ISREG(value.st_mode) && value.st_dev == identity.device &&
        value.st_ino == identity.inode && value.st_size == identity.size &&
        value.st_mtimespec.tv_sec == identity.modifiedSeconds &&
        value.st_mtimespec.tv_nsec == identity.modifiedNanos &&
        value.st_ctimespec.tv_sec == identity.changedSeconds &&
        value.st_ctimespec.tv_nsec == identity.changedNanos;
    if (matches) { _verifiedIdentity = value; _verified = YES; }
    return matches;
}
- (NSString *)trashWithError:(NSError **)error {
    NSURL *destination = nil;
    if (![NSFileManager.defaultManager trashItemAtURL:_reference resultingItemURL:&destination error:error]) return nil;
    return destination.filePathURL.path;
}
- (BOOL)moveToPath:(NSString *)path error:(NSError **)error {
    return [NSFileManager.defaultManager moveItemAtURL:_reference
        toURL:[NSURL fileURLWithPath:path] error:error];
}
- (BOOL)moveToTarget:(SCMRestoreTarget *)target error:(NSError **)error {
    NSURL *current = _reference.filePathURL;
    int failure = ESTALE;
    // Do not enumerate or open the user's Trash directory. Check the exact file
    // reference immediately before an exclusive rename into the pinned parent.
    struct stat value;
    char original[PATH_MAX], resolved[PATH_MAX];
    if (_verified && current && realpath(current.fileSystemRepresentation, resolved) &&
        realpath(_initialPath.fileSystemRepresentation, original) && !strcmp(original, resolved) &&
        lstat(current.fileSystemRepresentation, &value) == 0 && S_ISREG(value.st_mode) &&
        value.st_dev == _verifiedIdentity.st_dev && value.st_ino == _verifiedIdentity.st_ino &&
        value.st_size == _verifiedIdentity.st_size &&
        value.st_mtimespec.tv_sec == _verifiedIdentity.st_mtimespec.tv_sec &&
        value.st_mtimespec.tv_nsec == _verifiedIdentity.st_mtimespec.tv_nsec &&
        value.st_ctimespec.tv_sec == _verifiedIdentity.st_ctimespec.tv_sec &&
        value.st_ctimespec.tv_nsec == _verifiedIdentity.st_ctimespec.tv_nsec) {
        if (renameatx_np(AT_FDCWD, current.fileSystemRepresentation,
                         target.directoryFD, target.name.fileSystemRepresentation, RENAME_EXCL) == 0) return YES;
        failure = errno;
    }
    if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:failure userInfo:nil];
    return NO;
}
@end
