# MuMu Ad Guard

轻量级 MuMu 模拟器广告弹窗隐藏工具。通过接管 MuMu 快捷方式启动守护程序；模拟器关闭后，守护程序自动退出。

## 使用

1. 下载本仓库文件，解压到任意目录。
2. 双击 `安装.cmd`，脚本会查找并接管开始菜单、桌面或任务栏中指向 MuMu 主程序的快捷方式。
3. 以后照常从该快捷方式启动 MuMu。
4. 卸载时双击 `卸载.cmd`，脚本恢复原快捷方式。

如果快捷方式位于所有用户开始菜单，可能需要以管理员身份运行安装。

## 构建

需要 Windows PowerShell 5.1 和 .NET Framework 4.x 编译器。运行 `build.ps1` 即可从 `MuMuAdGuard.cs` 重新生成 `MuMuAdGuard.exe`。

## 工作原理

监视 MuMu 进程，仅在模拟器运行时检查 MuMuNxService 创建的 Qt 广告窗口，并调用 `ShowWindow(SW_HIDE)` 隐藏。不会结束 MuMu 进程或修改 MuMu 安装文件。

日志：`%LOCALAPPDATA%\MuMuAdGuard\guard.log`

适用范围受 MuMu 进程名、快捷方式形式及广告窗口特征影响；MuMu 大版本升级后可能需要调整源码中的窗口匹配条件。

## 项目文件

- `MuMuAdGuard.exe`：已编译程序
- `MuMuAdGuard.cs`：C# 源码
- `install.ps1` / `uninstall.ps1`：安装与还原快捷方式
- `build.ps1`：从源码构建
- `别人怎么用.txt`：面向使用者的中文说明

本仓库暂未附带开源许可证；公开可见不等于授予再发布或修改许可。