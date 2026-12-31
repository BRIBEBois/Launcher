#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The app ID in the signature, without its team. A signing service can make it differ from the app's own ID.
NSString *_Nullable L2SignedAppID(void);

/// iPhone's file picker ignores a tap on a file or folder when those two IDs differ. This tells it the signed one,
/// though a folder still can't be opened with every signature, so what it returns goes by the IDs alone:
/// whether things can be picked where they are. If not, ask for a copy instead.
BOOL L2FixFilePicker(void);

/// Whether the signature lets the launcher and its games share the keychain.
BOOL L2SharesKeychain(void);

NS_ASSUME_NONNULL_END
