#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block`. An Objective-C exception it raises is returned instead of ending the app; nil when none was raised.
/// Swift cannot catch these, and a framework may raise one for a call it refuses (the temporary sharing test,
/// `SharingProbe`). Keep the block to the one framework call.
FOUNDATION_EXPORT NSException * _Nullable TRCatchException(NS_NOESCAPE void (^block)(void));

NS_ASSUME_NONNULL_END
