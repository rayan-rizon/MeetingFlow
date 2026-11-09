#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Runs `block` and returns YES, or returns NO with the raised Objective-C
/// exception wrapped in `error`. Swift cannot catch NSException, and several
/// system frameworks (AVAudioEngine above all) report ordinary failures by
/// raising one.
BOOL MFCatchObjCException(NS_NOESCAPE void (^block)(void), NSError *_Nullable *_Nullable error);

NS_ASSUME_NONNULL_END
