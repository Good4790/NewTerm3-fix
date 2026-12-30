#!/bin/sh
# 只编译注入用的 dylib（Linux 版 theos 工具链 + iPhoneOS16.x SDK）
# 打包成 deb 还需要官方 ws.hbang.newterm33 原始包，见 README「五、编译与打包」
set -e
SDK=${SDK:-$HOME/theos/sdks/iPhoneOS16.5.sdk}
CC=${CC:-$HOME/theos/toolchain/linux/iphone/bin/clang}
"$CC" -target arm64-apple-ios15.0 -isysroot "$SDK" -dynamiclib -fobjc-arc -O2 \
      -Wno-deprecated-declarations -Wno-unused-parameter \
      -install_name @executable_path/NewTermGlobeFix.dylib \
      -framework UIKit -framework Foundation -framework CoreGraphics \
      -framework CoreText -framework QuartzCore \
      -o src/NewTermGlobeFix.dylib src/NewTermGlobeFix.m
echo "built src/NewTermGlobeFix.dylib"
