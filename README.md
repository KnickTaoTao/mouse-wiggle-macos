# 鼠标晃动

一个 macOS 菜单栏工具。它在你框选的矩形区域内随机移动光标，每次持续 2 秒。默认间隔为 60–180 秒，可在菜单栏中修改。两个间隔值相同时使用固定间隔。

## 下载

预编译包适用于 Apple 芯片和 macOS 14 或更高版本。解压后可把「鼠标晃动.app」移到「应用程序」。[下载最新版本](https://github.com/KnickTaoTao/mouse-wiggle-macos/releases/latest)

预编译包使用本地签名，未经过 Apple 公证。如果 macOS 拦截下载的应用，可以按下方说明从源码构建。

## 使用

1. 打开应用，点击菜单栏的光标图标并框选活动区域。
2. 点击「立即试晃 2 秒」。如果 macOS 请求权限，在「系统设置 → 隐私与安全性 → 辅助功能」中允许此应用，然后再试一次。
3. 点击「启动定时晃动」。区域和间隔会保留，定时晃动由菜单栏启停。

## 构建

需要 Apple 芯片、macOS 14 或更高版本，以及 Xcode 命令行工具。运行以下命令生成并打开本地应用。

```sh
app='build/鼠标晃动.app'
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
xcrun swiftc -target arm64-apple-macos14.0 \
  -o "$app/Contents/MacOS/MouseWiggle" MouseWiggle.swift
codesign --force --sign - "$app"
open "$app"
```

可以在打开应用前运行内置自检。

```sh
'build/鼠标晃动.app/Contents/MacOS/MouseWiggle' --self-test
```

## 许可证

[MIT 许可证](LICENSE)
