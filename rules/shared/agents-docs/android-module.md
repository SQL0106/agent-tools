# 通法细节：Android / LSPosed 模块开发

> 2026-12-05 定稿。来源：realme 上写 aiunit-asr 模块（给录音机进程注入本地 ASR），因格式、作用域、编译方式、启用方式连返三次工。
> 触发词：LSPosed / Xposed / hook 安卓应用 / APK 打包 / 模块开发。

## 1. 模块格式：libxposed API 102

不要用老式 Xposed API（`IXposedHookLoadPackage` + `assets/xposed_init`）。现行格式：

- 入口类 `extends io.github.libxposed.api.XposedModule`，实现 `onModuleLoaded(ModuleLoadedParam)` / `onPackageLoaded(PackageLoadedParam)`；目标进程里用 `param.getDefaultClassLoader()` 取类。
- 元数据三件套放 `META-INF/xposed/`，由打包脚本 `cp -r module/META-INF build/pkg/` 带进 APK：
  - `scope.list`：每行一个目标包名——**作用域必须写在这里**；漏写 = 管理器里没有作用域。
  - `java_init.list`：入口类全名。
  - `module.prop`：
    ```
    minApiVersion=102
    targetApiVersion=102
    staticScope=true
    exceptionMode=protective
    autoHotReload=false
    ```
- 参考实现（可直接抄骨架）：`~/projects/melody-unlock-xposed/` —— `build.sh`、`ci.sh`、`.github/workflows/build.yml`、`module/META-INF/`。
- API stub：`~/projects/*/libs/libxposed-api-102.jar`。

## 2. 启用只能用户手动

- APK 装好后是**停用态**；必须用户本人在 LSPosed 管理器里启用。
- agent **禁止**改 `/data/adb/lspd/config/modules_config.db`，也禁止任何「自动启用」手段：会破坏已有模块配置。
- 交付时必须给出精确点击路径（管理器包名 → 模块 → 启用 → 保存），并说明是否需要重启应用/手机。
- `scope.list` + `staticScope=true` 能让管理器预填作用域，用户只需点启用。

## 3. 禁止本地编译

- APK 一律 **GitHub Actions 出包**（私有仓库）；本地只写源码 + `build.sh` + workflow。
- 流程：`git push` → `gh run watch`（或 `ci.sh`）→ `gh run download` 取 artifact → `rsh host-android 'cat > /data/local/tmp/x.apk'` → `pm install -r --user 0`。
- 本地只允许校验类命令：`apksigner verify`、`unzip -l`、`aapt dump badging` 读取已有 APK。
- 禁在本机跑 `javac`/`d8`/`r8`/`aapt`/`aapt2`/`apksigner`/`zipalign`/`keytool` 生成产物。

## 4. 命名

- 通用工具/模块用**功能名**（如 `aiunit-asr`），不要绑定具体项目名（eva 之类）。包名、label、入口类、仓库名、产物名保持一致。

## 5. 逆向与调用面

- 先用 `dexsql` 拆 APK 拿到精确签名、参数语义、回调契约、完成判定，再写模块；smali 证据写进 handoff。
- 混淆名会随应用版本变：按类/方法签名定位，记录目标应用版本号（如录音机 17.9.6）。

## 6. 失败判据

- 同一路径连败 2 次停手报告，不盲目换版本/换方案。
- 环境类失败（注入、SELinux、权限）先定位根因（日志/avc/kernel 报错）再决定下一步；不要用「关 SELinux」当默认手段，需用户单独批准。