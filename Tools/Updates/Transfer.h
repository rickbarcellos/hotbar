#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN
id<NSDraggingInfo> HBFixtureDrag(NSURL *url, NSInteger sequence);
BOOL HBRowDrop(NSView *row, id<NSDraggingInfo> drag);
BOOL HBSubmitWriter(NSFilePromiseProvider *provider, NSURL *destination);
NSInteger HBWriterState(void);
void HBReleaseReceipt(void);
NS_ASSUME_NONNULL_END
