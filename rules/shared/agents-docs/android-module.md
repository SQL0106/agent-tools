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

## 2. 启用：寄生管理器 + 用户本人操作

- APK 装好后是**停用态**；启用/作用域/重启全部由用户本人完成。
- **不要安装 LSPosed 管理器 APK**。自 1.6.x 起 LSPosed 就没有「实体管理器」：manager 是**寄生**的，由 daemon 通过 Shell（`app_process`，伪装系统应用）拉起，`manager.apk` 留在模块目录里是被寄生加载用的，`pm install` 成普通应用属于早已弃用的做法，且会干扰寄生入口。
- 用户侧入口（按设备现况选）：拨号盘 `*#*#5776733#*#*`、常驻通知、桌面快捷方式、KernelSU/Magisk 模块动作（`action.sh` 广播 `android_secret_code://5776733`）。
- `lspctl`（`/data/adb/modules/zygisk_lsposed/lspctl`）依赖 Android runtime 与开发者模式，realme/Android 17 实测不可用；它自述也「不是稳定控制协议，别拿来做无人值守集成」。不要把它当常规入口，更不要拿它代用户启用。
- agent **禁止**改 `/data/adb/lspd/config/modules_config.db`，禁止任何「自动启用」手段；禁止擅自 `pm install`/`pm uninstall` 任何应用（包括管理器、依赖、调试工具）。
- 交付时只写「用户自己怎么打开管理器」，不替用户点、不替用户装。
- 真机验证：需要用户点一下时**只提示一次**（如「启用一下模块」）；禁止自动轮询等启用，禁止用 `am start`/`force-stop` 替用户拉起或强停 App，也不替用户点 UI。用户会配合，不要把「他没马上点」当成阻塞去绕。

## 3. 禁止本地编译

- **先抄再改**：新模块不得从零手搓 CI/构建/签名。以 `~/projects/melody-unlock-xposed/` 为模板整份复制 —— `.github/workflows/dynaudio.yml`（含 `actions/cache` 固定 key 缓存 keystore）、`dynaudio/build.sh`（keystore 缺失才 `keytool -genkeypair`，私有仓库明文 alias/口令）、`module/META-INF/`；只改模块名/路径/artifact 名，差异逐条写进 handoff。
- 签名必须跨构建固定（cache 或仓库内 keystore）；每次 CI 新建密钥 = 换签名 = 必须卸载重装 = 用户要重新启用模块，视为严重缺陷。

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