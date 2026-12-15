#import "Transfer.h"

@interface HBFixture : NSObject <NSDraggingInfo>
@property(nonatomic, strong) NSPasteboard *board;
@property(nonatomic) NSInteger sequence;
@end

@implementation HBFixture
- (id)draggingSource { return nil; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy; }
- (NSInteger)draggingSequenceNumber { return self.sequence; }
- (NSPasteboard *)draggingPasteboard { return self.board; }
- (NSPoint)draggingLocation { return NSMakePoint(122, 25); }
- (void)dealloc { [self.board releaseGlobally]; }
@end

id<NSDraggingInfo> HBFixtureDrag(NSURL *url, NSInteger sequence) {
    HBFixture *drag = [HBFixture new];
    drag.board = [NSPasteboard pasteboardWithUniqueName];
    drag.sequence = sequence;
    NSPasteboardItem *item = [NSPasteboardItem new];
    [item setString:url.absoluteString forType:NSPasteboardTypeFileURL];
    [drag.board writeObjects:@[item]];
    return drag;
}

BOOL HBRowDrop(NSView *row, id<NSDraggingInfo> drag) {
    return [row draggingEntered:drag] == NSDragOperationCopy && [row performDragOperation:drag];
}

static dispatch_semaphore_t receipt;
static NSInteger state;

BOOL HBSubmitWriter(NSFilePromiseProvider *provider, NSURL *destination) {
    id<NSFilePromiseProviderDelegate> writer = provider.delegate;
    if (state != 0 || !writer || ![writer respondsToSelector:@selector(operationQueueForFilePromiseProvider:)]) {
        return NO;
    }
    NSOperationQueue *queue = [writer operationQueueForFilePromiseProvider:provider];
    if (!queue || queue == NSOperationQueue.mainQueue) return NO;
    receipt = dispatch_semaphore_create(0);
    state = 1;
    [queue addOperationWithBlock:^{
        [writer filePromiseProvider:provider writePromiseToURL:destination completionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ state = error ? -1 : 2; });
            if (!error && dispatch_semaphore_wait(receipt, dispatch_time(DISPATCH_TIME_NOW, 30 * NSEC_PER_SEC))) {
                dispatch_async(dispatch_get_main_queue(), ^{ state = -2; });
            }
        }];
    }];
    return YES;
}

NSInteger HBWriterState(void) { return state; }
void HBReleaseReceipt(void) {
    if (state == 2) {
        state = 3;
        dispatch_semaphore_signal(receipt);
    }
}
