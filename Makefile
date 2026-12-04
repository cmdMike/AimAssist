ARCH      := arm64
TARGET    := iphoneos
MIN_IOS   := 15.0
SDK       := $(shell xcrun --sdk $(TARGET) --show-sdk-path)
CXX       := xcrun --sdk $(TARGET) clang++
DYLIB     := ZaeAimAssist.dylib
CFLAGS    := -target $(ARCH)-apple-ios$(MIN_IOS) -isysroot $(SDK) -fobjc-arc -fmodules -O2 -Wall
LDFLAGS   := -target $(ARCH)-apple-ios$(MIN_IOS) -isysroot $(SDK) -dynamiclib -install_name @executable_path/Frameworks/$(DYLIB) -framework Foundation -framework UIKit -framework Metal -framework QuartzCore -lobjc -lc++

all: $(DYLIB)
$(DYLIB): src/main.mm
$(CXX) $(CFLAGS) $(LDFLAGS) -o $@ $<
clean:
rm -f $(DYLIB)
