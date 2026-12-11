# chopin 内核构建器

保留 [weak-sudo/kernel_mt6893](https://github.com/weak-sudo/kernel_mt6893) 的
GitHub Actions 工作流功能，但构建用的内核源码不再来自本仓库，而是在每次运行时从
[Hwhmi/kernel_xiaomi_mt6891chopin](https://github.com/Hwhmi/kernel_xiaomi_mt6891chopin)
拉取。

## 工作流

- `.github/workflows/chopin-ares-kernel.yml`
  基础构建：`stock` / `bakasu` / `sukisu` / `finasu`，独立 SUSFS 开关，可选
  Droidspaces / NoMount，上传 `Image.gz-dtb`。
- `.github/workflows/build-kernel-features.yml`
  完整构建：Re:Kernel、KPatch-Next（含 KPM 嵌入）、NoMount、AnyKernel3 打包并发布到
  `latest-ak3` release。

## 源码如何进入工作区

每个工作流都会：

1. 检出本仓库（只包含工作流和构建工具）。
2. 把 `Hwhmi/kernel_xiaomi_mt6891chopin` 的指定 ref（默认 `chopin_16`）浅克隆到
   `$GITHUB_WORKSPACE/kernel`，并初始化子模块（BakaSU）。
3. 把本仓库的构建工具覆盖到源码树：
   - `scripts/*.sh` → `kernel/scripts/`
   - `patches/` → `kernel/patches/`
   - `arch/arm64/configs/{droidspaces,rekernel,kpatch,nomount}.config` →
     `kernel/arch/arm64/configs/`
4. 在 `kernel/` 中执行原有的 `build-chopin-family.sh` 或
   `build-with-features.sh`。

defconfig、驱动、Binder 等内核代码始终来自 fork。

## 输入说明

| 输入 | 说明 |
| --- | --- |
| `device` | `chopin`（mt6891）。`ares` 仅在源码提供 `ares_defconfig` 时可构建。 |
| `manager` | 每次构建选择一个：`stock`（无 root）、`bakasu`、`sukisu`、`finasu`。 |
| `susfs` | 是否启用 SUSFS（默认开）；`stock` 忽略该开关。 |
| `integrations` | `rekernel`、`kpatch` 或两者。 |
| `droidspaces` | 合并 `droidspaces.config` 片段。 |
| `nomount` | 按官方非 GKI 方式把 NoMount 以 built-in 集成到 `fs/nomount`（默认开启）。 |
| `nomount_ref` | NoMount 分支 / 标签，留空使用 `v2.3.1`。 |
| `sukisu_ref` | SukiSU-Nova 分支 / 提交，留空使用锁定的 `builtin-new` 提交。 |
| `finasu_ref` | FinaSU 分支 / 标签，留空使用 `v2.0.2`。 |
| `manager_sign_size/hash` | 覆盖管理器证书大小 / SHA-256；FinaSU 默认从对应 release APK 自动解析。 |
| `kernel_ref` | 源码分支 / 标签，留空使用 `chopin_16`。 |
| `localversion` | 自定义内核名后缀。 |

## 管理器路线

| `manager` | 驱动 | SUSFS 配置 |
| --- | --- | --- |
| `bakasu` | fork 内置 BakaSU 子模块 | `CONFIG_KSU_SUSFS=y`（关闭时走 manual hook） |
| `sukisu` | `SukiSU-Nova/SukiSU-Nova` `builtin-new` | `CONFIG_KSU_SUSFS=y` + `KSU_SUSFS_INLINE_HOOK=y`；关闭 SUSFS 时用 `KSU_TAMPER_SYSCALL_TABLE=y` |
| `finasu` | `LyraVoid/FinaSU` | `CONFIG_KSU_SUSFS=y` + `KSU_HOOK_TRACEPOINT=y`；需要 5.7+ SELinux policy API |

- 三者的 `drivers/kernelsu`、`CONFIG_KSU` 命名空间互斥，因此**一次构建只能选一个管理器**。
- 多管理器支持使用各管理器自身机制：BakaSU 的 `KSU_MULTI_MANAGER_SUPPORT`、SukiSU 的
  dynamic manager、FinaSU 的 `KSU_DYNAMIC_MANAGER`，均为默认开启。
- **4.14 上的 KPM**：SukiSU-Nova 的内置 KPM 只在 5.10+ 编译，本树会强制
  `CONFIG_KPM=n`；KPM 统一由 `integrations` 中的 `kpatch`（KPatch-Next）提供，未勾选
  kpatch 时 sukisu 只会在日志里告警。
- **FinaSU**：构建时从对应 release APK 解析管理器证书并注入
  `KSU_EXPECTED_SIZE/HASH`（也可手动覆盖），并执行 `headers_install` +
  `KSU_REQUIRE_PREINIT=1`；取不到 release 且未提供覆盖值会直接失败。
- **FinaSU 与 4.14**：FinaSU v2.0.2 的 `selinux/rules.c` / `selinux_hide.c` 使用
  `struct selinux_policy`、`selinux_state.policy_mutex`、`status_page` 等 5.7+ API；
  本 4.14 厂商树仍是旧的 `selinux_ss` 布局。`manager=finasu` 会在准备阶段快速失败，
  不会产出管理器不可用的内核。

## NoMount

NoMount 是 VFS 路径重定向框架。本项目是 4.14 非 GKI 内核，因此按官方
[kernel/README.md](https://github.com/maxsteeel/nomount/blob/master/kernel/README.md)
的 “Automatic Built-in Integration” 方式集成：

1. `scripts/prepare-nomount.sh` 拉取指定 ref 的 `kernel/setup.sh` 并执行；脚本会
   克隆源码到 `kernel/NoMount`，建立 `fs/nomount` 符号链接，并写入
   `fs/Makefile` / `fs/Kconfig`。
2. 构建设置 `CONFIG_NOMOUNT=y`（`select KEYS`），由 `fs/nomount` 参与内核编译。
3. 用户态仍使用 NoMount 官方 Metamodule + `nm` 命令管理规则；内核只提供 VFS 支持。

## 说明

- fork 的 `chopin_defconfig` 默认启用 BakaSU + SUSFS；`stock` 模式会在构建时剥离
  `CONFIG_KSU` 并重新 `olddefconfig`。
- fork 已内置 BakaSU 子模块（`drivers/kernelsu` → `BakaSU/kernel`），构建时直接复用；
  `prepare-bakasu.sh` 只在源码没有内置 BakaSU 时才回退到上游拉取 + SUSFS 补丁。
- `ares` 属于 mt6893，该 fork 没有对应 defconfig，脚本会立即报错并给出提示。
- `bakasu_ref` 在复用 fork 内置 BakaSU 时不生效（保持 fork 锁定的子模块提交）。
