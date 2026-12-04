#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

__attribute__((constructor))
static void bootstrap_sound(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        NSString *docsDir = [NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES) firstObject];
        NSString *modsDir = [docsDir stringByAppendingPathComponent:@"mods/x64/audio/sfx"];
        [[NSFileManager defaultManager] createDirectoryAtPath:modsDir withIntermediateDirectories:YES attributes:nil error:nil];
        
        NSString *bundlePath = [[NSBundle mainBundle] pathForResource:@"WEAPONS_PLAYER" ofType:@"rpf"];
        if (bundlePath) {
            NSString *destPath = [modsDir stringByAppendingPathComponent:@"WEAPONS_PLAYER.rpf"];
            [[NSFileManager defaultManager] removeItemAtPath:destPath error:nil];
            [[NSFileManager defaultManager] copyItemAtPath:bundlePath toPath:destPath error:nil];
        }
    });
}
