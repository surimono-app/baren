# WebAssembly runtime licenses

Unless otherwise noted, original Baren code is licensed under the MIT License at the repository root. A compiled WebAssembly executable also statically includes Swift 6.4.3 standard-library, Foundation, and WASI runtime components. The Swift compiler itself is not included in the source distribution.

The referenced link map identifies the Swift standard runtime, string processing and regular expressions, FoundationEssentials and FoundationCollections, libc++abi, compiler-rt builtins, and WASI libc including dlmalloc. The corresponding license and dependency notices are retained here. Fonts and font-derived data retain the licenses described in [THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md) and the font-specific notices.

The Swift source release is `swift-6.4.3-RELEASE`; its release configuration references WASI libc `wasi-sdk-31`. Preserve the applicable runtime notices with distributed WebAssembly executables. Recheck the linked components if the toolchain changes.

## Original notice sources

- Swift.txt — https://raw.githubusercontent.com/swiftlang/swift/swift-6.4.3-RELEASE/LICENSE.txt
- Swift-Unicode-Data.txt — https://raw.githubusercontent.com/swiftlang/swift/swift-6.4.3-RELEASE/utils/UnicodeData/COPYRIGHT.txt
- Foundation.txt — https://raw.githubusercontent.com/swiftlang/swift-foundation/swift-6.4.3-RELEASE/LICENSE.md
- Foundation-NOTICE.txt — https://raw.githubusercontent.com/swiftlang/swift-foundation/swift-6.4.3-RELEASE/NOTICE.txt
- Compiler-RT.txt — https://raw.githubusercontent.com/swiftlang/llvm-project/swift-6.4.3-RELEASE/compiler-rt/LICENSE.TXT
- libcxx.txt — https://raw.githubusercontent.com/swiftlang/llvm-project/swift-6.4.3-RELEASE/libcxx/LICENSE.TXT
- libcxxabi.txt — https://raw.githubusercontent.com/swiftlang/llvm-project/swift-6.4.3-RELEASE/libcxxabi/LICENSE.TXT
- WASI-libc.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/LICENSE
- WASI-Apache.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/LICENSE-APACHE
- WASI-Apache-LLVM.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/LICENSE-APACHE-LLVM
- WASI-MIT.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/LICENSE-MIT
- WASI-musl.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/libc-top-half/musl/COPYRIGHT
- WASI-cloudlibc.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/libc-bottom-half/cloudlibc/LICENSE
- WASI-fts.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/fts/musl-fts/COPYING
- WASI-fts-NOTICE.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/fts/musl-fts/NOTICE.wasi-libc.md
- WASI-allocator-dlmalloc.txt — https://raw.githubusercontent.com/WebAssembly/wasi-libc/wasi-sdk-31/dlmalloc/src/malloc.c
- Swift-StringProcessing.txt — https://raw.githubusercontent.com/swiftlang/swift-experimental-string-processing/swift-6.4.3-RELEASE/LICENSE.txt
- Swift-Collections.txt — https://raw.githubusercontent.com/apple/swift-collections/1.1.6/LICENSE.txt
