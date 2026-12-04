#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Metal/Metal.h>
#import <QuartzCore/CAMetalLayer.h>
#include <initializer_list>
#import <objc/runtime.h>
#include <cmath>
#include <atomic>
#include <dlfcn.h>

typedef void (*NativeInit_t)(uint64_t hash);
typedef void (*NativePush64_t)(uint64_t val);
typedef uint64_t* (*NativeCall_t)();

static NativeInit_t p_nativeInit = nullptr;
static NativePush64_t p_nativePush64 = nullptr;
static NativeCall_t p_nativeCall = nullptr;

static std::atomic<bool> g_enabled{true};

constexpr uint64_t PLAYER_ID = 0x4F8644AF03D0E0D6;
constexpr uint64_t IS_PLAYER_FREE_AIMING = 0x2E397FD2ECD37C87;
constexpr uint64_t GET_GAMEPLAY_CAM_ROT = 0x837765A25378F0BB;
constexpr uint64_t SET_GAMEPLAY_CAM_RELATIVE_HEADING = 0x643ED62D5EA3BEBD;

uint64_t call_native(uint64_t hash, std::initializer_list<uint64_t> args) {
    if (!p_nativeInit || !p_nativePush64 || !p_nativeCall) return 0;
    p_nativeInit(hash);
    for (auto arg : args) p_nativePush64(arg);
    return *p_nativeCall();
}

static void (*orig_presentDrawable)(id, SEL, id<CAMetalDrawable>) = nullptr;
static void hook_presentDrawable(id self, SEL _cmd, id<CAMetalDrawable> d) {
    if (g_enabled.load() && p_nativeCall) {
        uint64_t playerId = call_native(PLAYER_ID, {});
        uint64_t aiming = call_native(IS_PLAYER_FREE_AIMING, {playerId});
        
        if (aiming) {
            float* camRot = (float*)call_native(GET_GAMEPLAY_CAM_ROT, {2});
            if (camRot) {
                // Rotate camera slightly right when aiming to prove it works
                call_native(SET_GAMEPLAY_CAM_RELATIVE_HEADING, { (uint64_t)(camRot[2] + 0.5f) });
            }
        }
    }
    if (orig_presentDrawable) orig_presentDrawable(self, _cmd, d);
}

// --- Popup & Toggle ---
static UILabel* g_statusLabel = nil;
static id g_toggleTarget = nil;

@interface CrookToggleTarget : NSObject
- (void)toggle;
@end

@implementation CrookToggleTarget
- (void)toggle {
    g_enabled = !g_enabled;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (g_enabled) {
            g_statusLabel.text = @" CROOK: ON ";
            g_statusLabel.textColor = [UIColor greenColor];
        } else {
            g_statusLabel.text = @" CROOK: OFF ";
            g_statusLabel.textColor = [UIColor redColor];
        }
        g_statusLabel.hidden = NO;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            g_statusLabel.hidden = YES;
        });
    });
}
@end

__attribute__((constructor))
static void bootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        void* handle = dlopen("@executable_path/Frameworks/ScriptHookV.dylib", RTLD_LAZY);
        if (handle) {
            p_nativeInit = (NativeInit_t)dlsym(handle, "_Z10nativeInitm");
            if (!p_nativeInit) p_nativeInit = (NativeInit_t)dlsym(handle, "nativeInit");
            p_nativePush64 = (NativePush64_t)dlsym(handle, "nativePush64");
            p_nativeCall = (NativeCall_t)dlsym(handle, "nativeCall");
            
            // --- THE POPUP ---
            UIAlertController* alert = [UIAlertController alertControllerWithTitle:@"CrookPaidAim" message:@"Injected successfully! 3-finger tap to toggle." preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
            UIWindow *alertWindow = [UIApplication sharedApplication].keyWindow;
            if (alertWindow) {
                [alertWindow.rootViewController presentViewController:alert animated:YES completion:nil];
            }
        }

        Class cls = objc_getClass("CAMetalLayer");
        if (cls) {
            Method m = class_getInstanceMethod(cls, sel_registerName("presentDrawable:"));
            if (m) {
                IMP imp = method_getImplementation(m);
                IMP replaced = imp_implementationWithBlock(^(id _self, id<CAMetalDrawable> dr){
                    hook_presentDrawable(_self, @selector(presentDrawable:), dr);
                });
                orig_presentDrawable = (void(*)(id,SEL,id<CAMetalDrawable>))imp;
                method_setImplementation(m, replaced);
            }
        }
        
        // --- SILENT STATUS LABEL ---
        g_statusLabel = [[UILabel alloc] initWithFrame:CGRectMake(20, 60, 100, 30)];
        g_statusLabel.backgroundColor = [UIColor colorWithWhite:0 alpha:0.7];
        g_statusLabel.textColor = [UIColor greenColor];
        g_statusLabel.font = [UIFont boldSystemFontOfSize:14];
        g_statusLabel.text = @" CROOK: ON ";
        g_statusLabel.hidden = YES;
        g_statusLabel.layer.cornerRadius = 8;
        g_statusLabel.clipsToBounds = YES;
        g_statusLabel.textAlignment = NSTextAlignmentCenter;
        
        UIWindow *window = [UIApplication sharedApplication].keyWindow;
        if (window) {
            [window addSubview:g_statusLabel];
            
            g_toggleTarget = [CrookToggleTarget new];
            UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:g_toggleTarget action:@selector(toggle)];
            tap.numberOfTouchesRequired = 3;
            [window addGestureRecognizer:tap];
        }
    });
}
