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

constexpr uint64_t IS_PLAYER_FREE_AIMING = 0x2E397FD2ECD37C87;
constexpr uint64_t PLAYER_ID = 0x4F8644AF03D0E0D6;

uint64_t call_native(uint64_t hash, std::initializer_list<uint64_t> args) {
    if (!p_nativeInit || !p_nativePush64 || !p_nativeCall) return 0;
    p_nativeInit(hash);
    for (auto arg : args) p_nativePush64(arg);
    return *p_nativeCall();
}

static void (*orig_presentDrawable)(id, SEL, id<CAMetalDrawable>) = nullptr;
static void hook_presentDrawable(id self, SEL _cmd, id<CAMetalDrawable> d) {
    if (g_enabled.load() && p_nativeCall) {
        uint64_t aiming = call_native(IS_PLAYER_FREE_AIMING, {call_native(PLAYER_ID, {})});
        // Aim logic will go here in the next update
    }
    if (orig_presentDrawable) orig_presentDrawable(self, _cmd, d);
}

__attribute__((constructor))
static void bootstrap(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        void* handle = dlopen("@executable_path/Frameworks/ScriptHookV.dylib", RTLD_LAZY);
        if (handle) {
            p_nativeInit = (NativeInit_t)dlsym(handle, "_Z10nativeInitm");
            if (!p_nativeInit) p_nativeInit = (NativeInit_t)dlsym(handle, "nativeInit");
            p_nativePush64 = (NativePush64_t)dlsym(handle, "nativePush64");
            p_nativeCall = (NativeCall_t)dlsym(handle, "nativeCall");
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
    });
}
