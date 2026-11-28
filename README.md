# 文件助手（luci-app-fileassistant）

简体中文 | [English](README.en.md)

一个面向 OpenWrt / LuCI 的文件助手：既能浏览、编辑、上传、下载和管理路由器上的文件，也内置了软件包安装器。前端使用 LuCI JavaScript 编写，后端使用 Lua 控制器，无需 Python，也不依赖外部服务。

插件入口位于 **系统 → 文件助手**（`admin/system/fileassistant`），页面分为「文件」和「安装」两个标签页。

## 功能

### 文件

- 浏览：面包屑导航、列表 / 网格两种视图、按名称 / 大小 / 时间排序、显示隐藏文件、单击或双击打开（可在设置中切换）。
- 搜索：在当前文件夹内递归搜索（最多 12 层、500 条结果），不跟随符号链接。
- 上传：点击上传或直接拖放文件到页面；分块传输、实时进度、可取消；重名文件自动添加 `_1`、`_2` 后缀而不是覆盖。
- 下载：单文件支持 HTTP Range 断点续传；多选后可打包为 `tar.gz` 下载（仅限同一文件夹中的项目）。
- 编辑与预览：文本文件可在线编辑（最大 96 KiB）；图片、视频、音频、PDF 和常见文本格式可直接预览。
- 文件操作：新建文件夹 / 文件、重命名、复制、移动、修改权限、创建符号链接、查看详情、压缩、解压（tar.gz / tgz / tar.bz2 / tar.xz / txz / tar / zip / gz / rar）。
- 多选：批量下载、压缩、复制、移动、删除；手机上长按条目可打开操作菜单。
- 回收站：删除的项目先进入回收站，可恢复、永久删除或一键清空。根分区和 `/overlay` 使用 `/tmp/.trash`，其他分区使用挂载点下的 `.trash` 目录。
- 存储：显示当前文件夹所在分区的使用率；可查看硬盘 / USB 存储的状态与 SMART 信息，以及 eMMC 的预计寿命。

### 安装

- 支持 `.ipk`、`.apk`、`.sh`、`.run` 四种文件。
- 可从本机选择文件，也可填写 URL 让路由器自行下载并运行。
- 安装日志实时显示，可随时取消（终止整个进程组）。
- 严格遵循系统版本：**OpenWrt 25.12+ 只能安装 apk，24.10 及更早只能安装 ipk**。不支持的格式在页面上会隐藏，后端也会拒绝，双重保证。`.sh` / `.run` 脚本在所有版本都可用。

### 界面

- 自动跟随 LuCI 亮色 / 暗色主题，不需要手动切换。
- 适配 `luci-theme-bootstrap`（OpenWrt 24.10 / 25.12 默认主题）与 `luci-theme-argon` 2.x / 3.x。
- 手机优先布局：窄屏下头部折叠、对话框变为底部抽屉、选择栏和提示条适配安全区域（刘海屏）。

## 安装

### 从 Releases 安装

1. 打开 [Releases](https://github.com/Arthur97172/luci-app-fileassistant/releases) 页面，下载对应安装包。
2. 把安装包上传到设备（例如 `/tmp`），然后安装：

   **OpenWrt 24.10 及更早（opkg）**

   ```sh
   opkg install /tmp/luci-app-fileassistant_*.ipk

   # 可选，安装简体中文语言包：
   opkg install /tmp/luci-i18n-fileassistant-zh-cn_*.ipk
   ```

   **OpenWrt 25.12+（apk）**

   ```sh
   apk add --allow-untrusted /tmp/luci-app-fileassistant-*.apk

   # 可选，安装简体中文语言包：
   apk add --allow-untrusted /tmp/luci-i18n-fileassistant-zh-cn-*.apk
   ```

3. 刷新 LuCI，入口出现在「系统 → 文件助手」。

> 未安装语言包时界面显示英文。安装包架构为 `all`，ARM / x86 / MIPS 等平台通用。

### 从源码编译

```sh
cd openwrt
./scripts/feeds update -a
./scripts/feeds install -a
git clone https://github.com/Arthur97172/luci-app-fileassistant.git package/luci-app-fileassistant
make menuconfig     # LuCI → Applications → luci-app-fileassistant
make package/luci-app-fileassistant/compile V=s
```

编译产物位于 `bin/packages/<架构>/base/` 目录下。

## 使用方法

### 文件标签页

- 顶部工具栏：返回上一级、面包屑、刷新、新建、上传、搜索、排序、视图切换、多选。
- 点击文件夹进入；点击文件按「单击即打开」设置决定是否立即预览，也可用行尾的「⋯」或长按打开完整菜单。
- 多选模式下，底部浮动栏提供全选、下载、压缩、复制、移动、删除。
- 右上角的图标依次是：回收站、存储、关于、设置。

### 安装标签页

1. 页面顶部会显示当前 OpenWrt 版本与支持的软件包格式（`ipk` 或 `apk`）。
2. 把安装包拖到虚线框，或点击「选择文件」；也可以填写 URL 后点「下载并运行」，脚本还可以附加运行参数。
3. 安装开始后，下方「输出」区域实时显示命令输出；成功后按钮变为「清除记录」，失败时可以查看退出状态。
4. 同一时间只允许一个安装任务。安装器以 root 身份运行，**只安装你信任的文件**。

### 版本规则

| 系统 | 允许 | 禁止 |
| --- | --- | --- |
| OpenWrt 24.10 及更早 | `.ipk`、`.sh`、`.run` | `.apk` |
| OpenWrt 25.12+ | `.apk`、`.sh`、`.run` | `.ipk` |

判断依据是 `/etc/openwrt_release` 中的 `DISTRIB_RELEASE`，并把结果同时用于界面隐藏和后端校验，避免通过直接调用接口绕过限制。无法识别版本时，会退回到检测 `opkg` / `apk` 命令是否存在。

## 主题与兼容性

- 颜色取自主题暴露的 CSS 变量（Bootstrap 的 `--background-color-*`、`--text-color-*`，Argon 3 的 `--surface-*`、`--text-*`），没有变量时使用内置的亮色 / 暗色调色板。
- 暗色模式通过 `data-darkmode`、`data-argon-mode` 等主题标记判断；Argon 2 没有标记时，按页面背景亮度自动判断。
- 主题切换（包括跟随系统深色模式）会在页面打开期间自动生效，不需要刷新。
- 已在 Bootstrap（24.10 / 25.12）与 Argon 2.x / 3.x 的亮色、暗色模式下验证布局；其他继承这些变量的主题也能正常显示。

## 安全说明

- 本插件授予的管理员可以读取、修改、删除路由器上的任意文件，并安装软件包，权限等同于 root。请只在受信任的局域网内使用 LuCI，不要把管理页面暴露到公网。
- 所有接口都要求 LuCI 会话与 CSRF token；上传 CGI 还要求由后端创建的随机会话 token，未先通过认证接口创建会话的请求会被拒绝。
- 下载与预览通过需要认证的接口流式传输，不把文件复制到 `/www`，也不创建公开的符号链接。
- 文件名、路径、权限模式和安装参数在前后端都会校验；命令执行时统一做 shell 转义；页面输出全部经过 HTML 转义。
- 安装器和压缩 / 解压任务在后台以独立进程组运行，取消时终止整个进程组。

## 工作原理

- 前端是 `htdocs/luci-static/resources/view/fileassistant/fileassistant.js` 与同目录的 CSS，使用 `view.extend`、`ui`、`L.env.token` 等标准 LuCI JavaScript 接口。
- 后端是 `root/usr/lib/lua/luci/controller/fileassistant.lua`，通过 `luci-lua-runtime` 在 ucode 版 LuCI（24.10 与 25.12）中运行，注册 `admin/system/fileassistant/api/*` 接口。
- ucode 的 HTTP 层把请求体限制在 100 KiB，因此大文件上传使用独立的 CGI `/cgi-bin/fileassistant-upload` 逐块追加；CGI 不可用时自动回退到 56 KiB 的 LuCI 分块接口。
- 压缩、解压、删除到回收站等耗时操作在后台任务中进行，前端轮询进度；安装日志同样按偏移量增量读取。
- 只依赖 BusyBox 工具（`tar`、`gzip`、`mv`、`rm`、`wc` 等），不需要 Python。

### 后端实现选择

后端使用 Lua 控制器，通过 24.10 / 25.12 自带的 `luci-lua-runtime` 运行。它与 LuCI 的会话、CSRF 和 ACL 集成成熟，文件操作直接使用 `nixio.fs`，并且两个目标版本都已确认提供该运行时。

- **rpcd 脚本 / 守护进程**：rpcd 通过 ubus 提供 RPC，不能直接返回 HTTP 流，没有 Range 下载和分块上传能力，下载、预览仍需另建 HTTP 通道；常驻守护进程还会扩大 root 权限的攻击面。因此不适合作为本插件的文件 I/O 后端。
- **ucode**：是 LuCI 的原生运行时，可以去掉 `luci-lua-runtime` 依赖、降低每次请求的启动开销，也符合 LuCI 的长期方向；代价是重写整个控制器并做完整回归测试。
- **结论**：本版本保留 Lua 控制器，风险最低且依赖已确认可用。若后续 `luci-lua-runtime` 被移除，或性能测试显示启动开销明显，再整体移植到 ucode，并保持现有 API 契约不变。

## 文件结构

```
luci-app-fileassistant/
├── Makefile
├── htdocs/luci-static/resources/view/fileassistant/
│   ├── fileassistant.js          # LuCI JavaScript 视图
│   └── fileassistant.css         # 主题变量驱动的样式
├── root/
│   ├── usr/lib/lua/luci/controller/fileassistant.lua   # API 控制器
│   ├── usr/share/luci/menu.d/luci-app-fileassistant.json
│   ├── usr/share/rpcd/acl.d/luci-app-fileassistant.json
│   └── www/cgi-bin/fileassistant-upload                # 大文件分块接收器
├── po/
│   ├── templates/fileassistant.pot
│   └── zh_Hans/fileassistant.po
├── .github/workflows/build.yml
├── README.md / README.en.md
└── LICENSE
```

## 依赖

- 运行时：`luci-base`、`luci-lua-runtime`。
- 已内置：BusyBox 的 `tar`、`gzip`、`mv`、`rm` 等基础命令。
- 可选：`curl` 或 `wget`（从 URL 下载安装包）、`smartctl`（硬盘 SMART 信息）、`hdparm`（硬盘休眠状态）、`mmc-utils`（eMMC 寿命）。缺少时对应信息会显示为未知，不影响其他功能。

## 编译

GitHub Actions 会在每次推送到 `main` 时分别使用 OpenWrt 24.10.8 SDK（生成 `.ipk`）和 25.12.6 SDK（生成 `.apk`）编译，并同时生成 `luci-i18n-fileassistant-zh-cn`，最后创建同名 Release。工作流见 `.github/workflows/build.yml`。

## 许可证

[GPL-3.0-only](LICENSE)
