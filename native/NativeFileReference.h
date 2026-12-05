#import <Foundation/Foundation.h>
#include <stdint.h>

typedef struct {
    int32_t device;
    uint64_t inode;
    int64_t size;
    int64_t modifiedSeconds;
    int64_t modifiedNanos;
    int64_t changedSeconds;
    int64_t changedNanos;
} SCMFileIdentity;

NS_ASSUME_NONNULL_BEGIN
#ifdef SCM_EXPERIMENTAL_RESTORE
@interface SCMRestoreTarget : NSObject
- (nullable instancetype)initWithPath:(NSString *)path;
@property(nonatomic, readonly, nullable) NSString *actualPath;
@end
#endif

@interface SCMFileReference : NSObject
- (nullable instancetype)initWithPath:(NSString *)path;
- (BOOL)matchesIdentity:(SCMFileIdentity)identity;
- (nullable NSString *)trashWithError:(NSError **)error NS_SWIFT_NAME(trash());
- (BOOL)moveToPath:(NSString *)path error:(NSError **)error NS_SWIFT_NAME(move(to:));
#ifdef SCM_EXPERIMENTAL_RESTORE
- (BOOL)moveToTarget:(SCMRestoreTarget *)target error:(NSError **)error NS_SWIFT_NAME(move(toTarget:));
#endif
@end
NS_ASSUME_NONNULL_END
