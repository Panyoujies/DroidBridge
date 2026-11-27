# Vendor

DroidBridge 静态链接的 arm64 预编译库：

| 库 | 版本 | 来源 |
| --- | --- | --- |
| libmtp | 1.1.23 | Homebrew `libmtp` bottle（arm64_tahoe） |
| libusb | 1.0.30 | Homebrew `libusb` bottle（arm64_tahoe） |

包含文件：

- `include/libmtp.h`
- `include/libusb-1.0/libusb.h`
- `lib/libmtp.a`
- `lib/libusb-1.0.a`
- `LICENSE-libmtp.txt`、`LICENSE-libusb.txt`（LGPL-2.1）

这两个库的 minimum macOS 版本为 26.0，仅包含 arm64 架构。工程通过
`HEADER_SEARCH_PATHS` / `LIBRARY_SEARCH_PATHS` 引用它们，并在 target 中固定
`ARCHS = arm64`。

如需支持 Intel 或较低系统版本，请从源码分别构建对应架构/部署目标的静态库并替换。
静态链接 LGPL 库的分发注意事项见仓库根目录 README。
